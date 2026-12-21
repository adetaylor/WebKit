// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.

// AudioParamTimeline's event list, its insertion and cancellation on the main thread, and the computation of its values
// on the audio thread, under the lock that synchronizes them (the events lock). The main thread takes the lock; the
// audio thread only tries it, and renders the default value when it is busy.
//
// Each sum of a product is addingContractedProduct where Clang contracts the C++'s expression into a fused multiply-add,
// and is left unfused where the C++ splits it into statements or a division or conversion comes between.
//
// FIXME: (rdar://186723514) Receiving a std::span safely.
// Each @_expose(Cxx) function views its std::span parameters through Span(_unsafeCxxSpan:). The C++ caller owns every
// buffer, allocated at its length for the call; nothing else writes one during it or reads an output; the elements
// have no invalid bit patterns; and no input overlaps an output.

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
// These imports make the operators JavaScriptCore declares visible before WebCore's C++ operators are
// (rdar://192229293).
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif
internal import Synchronization
public import WebCore_Private.AudioDSPBoundaryTypes
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.BaseAudioContext

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// MARK: The events

enum ParamEventType: UInt8 {
    case setValue
    case linearRampToValue
    case exponentialRampToValue
    case setTarget
    case setValueCurve
    case cancelValues
    case lastType
}

struct SavedParamEvent {
    var type: ParamEventType
    var value: Float
    var time: Double
}

struct ParamEvent {
    var type: ParamEventType
    var value: Float = 0
    var time: Double

    // Only used for SetTarget events.
    var timeConstant: Float = 0

    // The duration of the curve.
    var duration: Double = 0

    // The array of curve points.
    var curve: [Float] = []

    // The number of curve points per second. it is used to compute
    // the curve index step when running the automation.
    var curvePointsPerSecond: Double = 0

    // The default value to use at the end of the curve. Normally
    // it's the last entry in curve, but cancelling a SetValueCurve
    // will set this to a new value.
    var curveEndValue: Float = 0

    // For CancelValues. If CancelValues is in the middle of an event, this
    // holds the event that is being cancelled, so that processing can
    // continue as if the event still existed up until we reach the actual
    // scheduled cancel time.
    var savedEvent: SavedParamEvent?

    // True if a default value has been assigned to the CancelValues event.
    var hasDefaultCancelledValue = false

    static func setValue(_ value: Float, _ time: Double) -> ParamEvent {
        ParamEvent(type: .setValue, value: value, time: time)
    }

    static func linearRamp(_ value: Float, _ time: Double) -> ParamEvent {
        ParamEvent(type: .linearRampToValue, value: value, time: time)
    }

    static func exponentialRamp(_ value: Float, _ time: Double) -> ParamEvent {
        ParamEvent(type: .exponentialRampToValue, value: value, time: time)
    }

    static func setTarget(_ target: Float, _ time: Double, _ timeConstant: Float) -> ParamEvent {
        // The time line code does not expect a timeConstant of 0. (It returns NaN or Infinity due to division by zero. The caller
        // should have converted this to a SetValueEvent.
        assert(timeConstant != 0)
        return ParamEvent(type: .setTarget, value: target, time: time, timeConstant: timeConstant)
    }

    static func setValueCurve(_ curve: [Float], _ time: Double, _ duration: Double) -> ParamEvent {
        // The C++'s size_t: a curve is never empty here, as setValueCurveAtTime read its last value first.
        let curvePointsPerSecond = Double(UInt(curve.count) &- 1) / duration
        let curveEndValue = curve[curve.count - 1]
        return ParamEvent(
            type: .setValueCurve,
            time: time,
            duration: duration,
            curve: curve,
            curvePointsPerSecond: curvePointsPerSecond,
            curveEndValue: curveEndValue
        )
    }

    static func cancelValues(_ cancelTime: Double, _ savedEvent: SavedParamEvent?) -> ParamEvent {
        if let savedEvent {
            // The savedEvent can only have certain event types. Verify that.
            assert(savedEvent.type != .lastType)
            assert(
                savedEvent.type == .linearRampToValue
                    || savedEvent.type == .exponentialRampToValue
                    || savedEvent.type == .setValueCurve
            )
        }
        return ParamEvent(type: .cancelValues, time: cancelTime, savedEvent: savedEvent)
    }

    mutating func setCancelledValue(_ cancelledValue: Float) {
        assert(type == .cancelValues)
        value = cancelledValue
        hasDefaultCancelledValue = true
    }
}

// MARK: Arithmetic as the C++ does it

// std::min as libc++ defines it.
private func cxxMin<T: Comparable>(_ a: T, _ b: T) -> T {
    b < a ? b : a
}

// The C++'s static_cast<unsigned> of a double, as arm64's fcvtzu makes it: truncated toward zero, 0 for NaN and anything
// below 1, the largest value for anything at or past 2^32.
private func saturatingUInt32(_ value: Double) -> UInt32 {
    if !(value > 0) {
        return 0
    }
    return value >= 4_294_967_296 ? .max : UInt32(value)
}

// The C++'s conversion of a double to size_t, as arm64's fcvtzu makes it: truncated toward zero, 0 for NaN and anything
// below 1, the largest value for anything at or past 2^64.
private func saturatingSize(_ value: Double) -> UInt {
    if !(value > 0) {
        return 0
    }
    return value >= 18_446_744_073_709_551_616 ? .max : UInt(value)
}

private func discreteTimeConstant(_ timeConstant: Float, _ controlRate: Double) -> Float {
    Float(WebCore.AudioUtilities.discreteTimeConstantForSampleRate(Double(timeConstant), controlRate))
}

// Writes value from writeIndex up to endFrame, the C++'s unsigned, and moves writeIndex there.
private func fillWithValue(_ values: inout MutableSpan<Float>, _ value: Float, _ endFrame: UInt32, _ writeIndex: inout UInt32) {
    if writeIndex < endFrame {
        // The C++'s subspan(writeIndex).first(endFrame - writeIndex) traps before it fills anything.
        precondition(Int(endFrame) <= values.count)
        for i in Int(writeIndex)..<Int(endFrame) {
            values[i] = value
        }
        writeIndex = endFrame
    }
}

private func fillAll(_ values: inout MutableSpan<Float>, _ value: Float) {
    for i in 0..<values.count {
        values[i] = value
    }
}

// Test that for a SetTarget event, the current value is close enough to the target value that
// we can consider the event to have converged to the target.
private func hasSetTargetConverged(
    _ value: Float,
    _ target: Float,
    _ currentTime: Double,
    _ startTime: Double,
    _ timeConstant: Double
) -> Bool {
    // For a SetTarget event, we want the event to terminate eventually so that we can stop using
    // the timeline to compute the values.
    let timeConstantsToConverge: Float = 10
    // The C++'s double literal, converted to float.
    let setTargetThreshold = Float(4.539992976248485e-05 as Double)

    // Converged if enough time constants (|timeConstantsToConverge|) have passed since the start
    // of the event.
    if currentTime > startTime.addingContractedProduct(Double(timeConstantsToConverge), timeConstant) {
        return true
    }

    // If |target| is 0, converged if |value| is less than |setTargetThreshold|.
    if target == 0 && abs(value) < setTargetThreshold {
        return true
    }

    // If |target| is not zero, converged if relative difference between |value|
    // and |target| is small. That is |target - value| / |target| < |setTargetThreshold|.
    if target != 0 && abs(target - value) < setTargetThreshold * abs(value) {
        return true
    }

    return false
}

private func linearRampAtTime(_ t: Double, _ value1: Float, _ time1: Double, _ value2: Float, _ time2: Double) -> Float {
    Float(Double(value1) + Double(value2 - value1) * (t - time1) / (time2 - time1))
}

// See : https://webaudio.github.io/web-audio-api/#dom-audioparam-exponentialramptovalueattime
private func exponentialRampAtTime(_ t: Double, _ value1: Float, _ time1: Double, _ value2: Float, _ time2: Double) -> Float {
    assert(value1.isFinite)
    assert(value2.isFinite)
    assert(time2 > time1)

    if value1 == 0 || (value2 != 0 && value1.sign != value2.sign) {
        return value1
    }
    return Float(Double(value1) * pow(Double(value2 / value1), (t - time1) / (time2 - time1)))
}

private func valueCurveAtTime(_ t: Double, _ time1: Double, _ duration: Double, _ curveData: [Float], _ curveLength: UInt) -> Float {
    // The C++'s size_t arithmetic on the length.
    let lastIndex = curveLength &- 1
    let curveIndex = Double(lastIndex) / duration * (t - time1)
    let k = cxxMin(saturatingSize(curveIndex), lastIndex)
    let k1 = cxxMin(k &+ 1, lastIndex)
    let c0 = curveData[Int(k)]
    let c1 = curveData[Int(k1)]
    let delta = Float(cxxMin(curveIndex - Double(k), 1.0))

    return c0.addingContractedProduct(c1 - c0, delta)
}

// MARK: Inserting and removing events

// Returns false if the event overlaps a SetValueCurve event (the NotSupportedError). An event with an invalid number is
// dropped, and that is not an error.
private func insertEvent(_ events: inout [ParamEvent], _ event: ParamEvent) -> Bool {
    // Sanity check the event. Be super careful we're not getting infected with NaN or Inf.
    let isValid =
        event.type.rawValue < ParamEventType.lastType.rawValue
        && event.value.isFinite
        && event.time.isFinite
        && event.timeConstant.isFinite
        && event.duration.isFinite
        && event.duration >= 0

    if !isValid {
        return true
    }

    var i = 0
    let insertTime = event.time

    for paramEvent in events {
        if event.type == .setValueCurve {
            if paramEvent.type != .cancelValues {
                // If this event is a SetValueCurve, make sure it doesn't overlap any existing event.
                // It's ok if the SetValueCurve starts at the same time as the end of some other duration.
                let endTime = event.time + event.duration
                if paramEvent.type == .setValueCurve {
                    let paramEventEndTime = paramEvent.time + paramEvent.duration
                    if (paramEvent.time >= event.time && paramEvent.time < endTime)
                        || (paramEventEndTime > event.time && paramEventEndTime < endTime)
                        || (event.time >= paramEvent.time && event.time < paramEventEndTime)
                        || (endTime >= paramEvent.time && endTime < paramEventEndTime)
                    {
                        return false
                    }
                } else if paramEvent.time > event.time && paramEvent.time < endTime {
                    return false
                }
            }
        } else if paramEvent.type == .setValueCurve {
            // Otherwise, make sure this event doesn't overlap any existing SetValueCurve event.
            let parentEventEndTime = paramEvent.time + paramEvent.duration
            if event.time >= paramEvent.time && event.time < parentEventEndTime {
                return false
            }
        }

        if paramEvent.time > insertTime {
            break
        }

        i += 1
    }

    // Array.insert(at:) grows the storage to the new count each time, one reallocation per event: double it, as an
    // append does.
    if events.count == events.capacity {
        events.reserveCapacity(max(16, 2 * events.count))
    }
    events.insert(event, at: i)
    return true
}

private func removeCancelledEvents(_ events: inout [ParamEvent], _ firstEventToRemove: Int) {
    events.removeSubrange(firstEventToRemove...)
}

private func removeOldEvents(_ events: inout [ParamEvent], _ eventCount: Int) {
    assert(eventCount <= events.count)
    if events.isEmpty {
        return
    }

    // Always leave at least one event in the list.
    events.removeFirst(cxxMin(eventCount, events.count - 1))
}

// MARK: Computing the values

// State of the timeline for the current event.
private struct AutomationState {
    // Parameters for the current automation request. Number of
    // values to be computed for the automation request
    let numberOfValues: UInt
    // Start and end frames for this automation request
    let startFrame: UInt
    let endFrame: UInt

    // Sample rate and control rate for this request
    let sampleRate: Double
    let controlRate: Double
    let samplingPeriod: Double

    // Parameters needed for processing the current event.
    let fillToFrame: UInt
    let fillToEndFrame: UInt

    // Time for the current event, and for the next event, if any.
    let time1: Double
    let time2: Double

    // The current event's index in the event list.
    let eventIndex: Int

    // Value for the current event, and for the next event, if any.
    let value1: Float
    let value2: Float
}

private func isEventCurrent(_ events: inout [ParamEvent], _ index: Int, _ currentFrame: UInt, _ sampleRate: Double) -> Bool {
    // WARNING: due to round-off it might happen that nextEvent's time is
    // just larger than currentFrame/sampleRate. This means that we will end
    // up running the |event| again. The code below had better be prepared
    // for this case! What should happen is the fillToFrame should be 0 so
    // that while the event is actually run again, nothing actually gets
    // computed, and we move on to the next event.
    //
    // An example of this case is setValueCurveAtTime. The time at which
    // setValueCurveAtTime ends (and the setValueAtTime begins) might be
    // just past currentTime/sampleRate. Then setValueCurveAtTime will be
    // processed again before advancing to setValueAtTime. The number of
    // frames to be processed should be zero in this case.
    if index + 1 < events.count && events[index + 1].time < Double(currentFrame) / sampleRate {
        // But if the current event is a SetValue event and the event time is
        // between currentFrame - 1 and curentFrame (in time). we don't want to
        // skip it. If we do skip it, the SetValue event is completely skipped
        // and not applied, which is wrong. Other events don't have this problem.
        // (Because currentFrame is unsigned, we do the time check in this funny,
        // but equivalent way.)
        let eventFrame = events[index].time * sampleRate

        // Condition is currentFrame - 1 < eventFrame <= currentFrame, but
        // currentFrame is unsigned and could be 0, so use
        // currentFrame < eventFrame + 1 instead.
        if !(events[index].type == .setValue && eventFrame <= Double(currentFrame) && Double(currentFrame) < eventFrame + 1) {
            // This is not the special SetValue event case, and nextEvent is
            // in the past. We can skip processing of this event since it's
            // in past.
            return false
        }
    }
    return true
}

private func processSetTargetFollowedByRamp(
    _ events: inout [ParamEvent],
    _ index: Int,
    _ nextEventType: ParamEventType,
    _ currentFrame: UInt,
    _ sampleRate: Double,
    _ controlRate: Double,
    _ value: inout Float
) {
    // If the current event is SetTarget and the next event is a LinearRampToValue or ExponentialRampToValue,
    // special handling is needed. In this case, the linear and exponential ramp should start at wherever
    // the SetTarget processing has reached.
    if events[index].type != .setTarget {
        return
    }

    if nextEventType != .linearRampToValue && nextEventType != .exponentialRampToValue {
        return
    }

    let eventValue = events[index].value
    let eventTime = events[index].time
    let eventTimeConstant = events[index].timeConstant

    // Replace the SetTarget with a SetValue to set the starting time and value for the ramp using the
    // current frame. We need to update |value| appropriately depending on whether the ramp has started
    // or not.
    //
    // If SetTarget starts somewhere between currentFrame - 1 and currentFrame, we directly compute the
    // value it would have at currentFrame. If not, we update the value from the value from currentFrame - 1.
    //
    // Can't use the condition currentFrame - 1 <= t0 * sampleRate <= currentFrame because currentFrame
    // is unsigned and could be 0. Instead, compute the condition this way, where f = currentFrame and
    // Fs = sampleRate:
    //
    //    f - 1 <= t0 * Fs <= f
    //    2 * f - 2 <= 2 * Fs * t0 <= 2 * f
    //    -2 <= 2 * Fs * t0 - 2 * f <= 0
    //    -1 <= 2 * Fs * t0 - 2 * f + 1 <= 1
    //     std::abs(2 * Fs * t0 - 2 * f + 1) <= 1
    //
    // The C++ doubles the frame in size_t, and Clang contracts the first product with the subtraction.
    let twiceCurrentFrame = Double(2 &* currentFrame)
    if abs((-twiceCurrentFrame).addingContractedProduct(2 * sampleRate, eventTime) + 1) <= 1 {
        // SetTarget is starting somewhere between currentFrame - 1 and currentFrame. Compute the value
        // the SetTarget would have at the currentFrame.
        let decay = exp(-(Double(currentFrame) / sampleRate - eventTime) / Double(eventTimeConstant))
        value = Float(Double(eventValue).addingContractedProduct(Double(value - eventValue), decay))
    } else {
        // SetTarget has already started. Update |value| one frame because it's the value from the previous frame.
        let discreteTimeConstant = discreteTimeConstant(eventTimeConstant, controlRate)
        value = value.addingContractedProduct(eventValue - value, discreteTimeConstant)
    }
    // Insert a SetValueEvent to mark the starting value and time.
    // Clear the clamp check because this doesn't need it.
    events[index] = .setValue(value, Double(currentFrame) / sampleRate)
}

private func handleCancelValues(
    _ events: inout [ParamEvent],
    _ index: Int,
    _ value2: inout Float,
    _ time2: inout Double,
    _ nextEventType: inout ParamEventType
) {
    let nextIndex = index + 1
    guard nextIndex < events.count, events[nextIndex].type == .cancelValues, let savedEvent = events[nextIndex].savedEvent else {
        return
    }

    let value1 = events[index].value
    let time1 = events[index].time

    switch events[index].type {
    case .cancelValues, .linearRampToValue, .exponentialRampToValue, .setValue:
        // These three events potentially establish a starting value for
        // the following event, so we need to examine the cancelled
        // event to see what to do.

        // Update the end time and type to pretend that we're running
        // this saved event type.
        time2 = events[nextIndex].time
        nextEventType = savedEvent.type

        if events[nextIndex].hasDefaultCancelledValue {
            // We've already established a value for the cancelled
            // event, so just return it.
            value2 = events[nextIndex].value
        } else {
            // If the next event would have been a LinearRamp or
            // ExponentialRamp, we need to compute a new end value for
            // the event so that the curve works continues as if it were
            // not cancelled.
            switch savedEvent.type {
            case .linearRampToValue:
                value2 = linearRampAtTime(events[nextIndex].time, value1, time1, savedEvent.value, savedEvent.time)
            case .exponentialRampToValue:
                value2 = exponentialRampAtTime(events[nextIndex].time, value1, time1, savedEvent.value, savedEvent.time)
            case .setValueCurve, .setValue, .setTarget, .cancelValues:
                // These cannot be possible types for the saved event because they can't be created.
                // ParamEvent.cancelValues doesn't allow them (SetValue, SetTarget, CancelValues) or
                // cancelScheduledValues() doesn't create such an event (SetValueCurve).
                assertionFailure()
            case .lastType:
                assertionFailure()
            }

            // Cache the new value so we don't keep computing it over and over.
            events[nextIndex].setCancelledValue(value2)
        }
    case .setValueCurve:
        // Everything needed for this was handled when cancelling was
        // done.
        break
    case .setTarget:
        // Nothing special needs to be done for SetTarget
        // followed by CancelValues.
        break
    case .lastType:
        assertionFailure()
    }
}

private func processLinearRamp(
    _ currentState: AutomationState,
    _ values: inout MutableSpan<Float>,
    _ currentFrame: inout UInt,
    _ value: inout Float,
    _ writeIndex: inout UInt32
) {
    let deltaTime = currentState.time2 - currentState.time1
    let valueDelta = currentState.value2 - currentState.value1

    // Since deltaTime is a double, 1/deltaTime can easily overflow a float. Thus, if deltaTime
    // is close enough to zero (less than float min), treat it as zero.
    let k: Float = deltaTime <= Double(Float.leastNormalMagnitude) ? 0 : Float(1 / deltaTime)

    // Truncate loop steps to multiple of 4.
    // The C++ computes this in size_t and stores it as unsigned, with no check that fillToFrame is past writeIndex: the
    // difference wraps, and the sum is truncated.
    let stepsOfFour = ((currentState.fillToFrame &- UInt(writeIndex)) / 4) &* 4
    let fillToFrameTrunc = UInt32(truncatingIfNeeded: UInt(writeIndex) &+ stepsOfFour)
    if fillToFrameTrunc > writeIndex {
        // Minimize in-loop operations. Calculate starting value and increment.
        // Next step: value += inc.
        //  value = value1 + (currentFrame/sampleRate - time1) * k * (value2 - value1);
        //  inc = 4 / sampleRate * k * (value2 - value1);
        // Resolve recursion by expanding constants to achieve a 4-step loop unrolling.
        //  value = value1 + ((currentFrame/sampleRate - time1) + i * sampleFrameTimeIncr) * k * (value2 - value1), i in 0..3
        //
        // The C++ writes 0, 1, 2 and 3 at writeIndex and applies VectorMath to those four values in place; they are
        // staged here, as a MutableSpan has no sub-span to pass.
        var block: InlineArray<4, Float> = [0, 1, 2, 3]
        var blockValues = block.mutableSpan
        let offset = Float((-currentState.time1).addingContractedProduct(Double(currentFrame), currentState.samplingPeriod))
        VectorMathPlatform.multiplyByScalar(nil, 4, Float(currentState.samplingPeriod), &blockValues)
        VectorMathPlatform.addScalar(nil, 4, offset, &blockValues)
        VectorMathPlatform.multiplyByScalar(nil, 4, k * valueDelta, &blockValues)
        VectorMathPlatform.addScalar(nil, 4, currentState.value1, &blockValues)
        for j in 0..<4 {
            values[Int(writeIndex) + j] = blockValues[j]
        }

        let inc = Float(4 * currentState.samplingPeriod * Double(k) * Double(valueDelta))

        // Compute final frame.
        // The C++'s unsigned difference, added to the size_t frame.
        currentFrame &+= UInt(fillToFrameTrunc &- writeIndex)

        // Process 4 loop steps.
        writeIndex &+= 4
        while writeIndex < fillToFrameTrunc {
            // The C++ adds inc to the four values before writeIndex into the four at it; staged as above.
            let previous = Int(writeIndex) - 4
            var step = InlineArray<4, Float>(repeating: 0)
            var stepValues = step.mutableSpan
            for j in 0..<4 {
                stepValues[j] = values[previous + j]
            }
            VectorMathPlatform.addScalar(nil, 4, inc, &stepValues)
            for j in 0..<4 {
                values[Int(writeIndex) + j] = stepValues[j]
            }
            writeIndex &+= 4
        }
    }
    // Update |value| with the last value computed so that the .value attribute of the AudioParam gets
    // the correct linear ramp value, in case the following loop doesn't execute.
    if writeIndex >= 1 {
        value = values[Int(writeIndex) - 1]
    }

    // Serially process remaining values. Compute (currentFrame / sampleRate - time1) * k first so
    // the product stays bounded even when 1 / deltaTime is huge (very close event times), then
    // apply valueDelta and value1 as separate statements. Splitting the multiply and add prevents
    // fused multiply-add contraction, which would otherwise make single-value k-rate reads (which
    // land here) diverge from the vectorized VectorMath multi-value path whenever valueDelta != 1.
    while UInt(writeIndex) < currentState.fillToFrame {
        let elapsed = (-currentState.time1).addingContractedProduct(Double(currentFrame), currentState.samplingPeriod)
        let x = Float(elapsed * Double(k))
        let scaledDelta = valueDelta * x
        value = currentState.value1 + scaledDelta
        values[Int(writeIndex)] = value
        currentFrame &+= 1
        writeIndex &+= 1
    }
}

private func processExponentialRamp(
    _ currentState: AutomationState,
    _ values: inout MutableSpan<Float>,
    _ currentFrame: inout UInt,
    _ value: inout Float,
    _ writeIndex: inout UInt32
) {
    if currentState.value1 == 0 || currentState.value1 * currentState.value2 < 0 {
        // Per the specification:
        // If value1 and value2 have opposite signs or if value1 is zero, then v(t) = value1 for T0 <= t < T1.
        value = currentState.value1
        fillWithValue(&values, value, UInt32(truncatingIfNeeded: currentState.fillToFrame), &writeIndex)
        return
    }

    let deltaTime = currentState.time2 - currentState.time1

    // Coincident event times are legal, so deltaTime can be zero. Guard against it the way
    // processLinearRamp() does, before it can poison the recurrence below: 1 / numSampleFrames
    // would be infinite, making |multiplier| infinite, and the exponent computed for
    // |currentValue| would be 0 / 0. Such a ramp has no duration, so every frame we could write
    // here is already at or past its end time and the value is simply value2.
    if deltaTime <= Double(Float.leastNormalMagnitude) {
        value = currentState.value2
        fillWithValue(&values, value, UInt32(truncatingIfNeeded: currentState.fillToFrame), &writeIndex)
        return
    }

    let numSampleFrames = deltaTime * currentState.sampleRate
    let ratio = Double(currentState.value2) / Double(currentState.value1)
    // The value goes exponentially from value1 to value2 in a duration of deltaTime seconds (corresponding to numSampleFrames).
    // Compute the per-sample multiplier. This is accumulated in double precision because a single precision recurrence
    // relation would lose several bits of precision over the course of a rendering quantum.
    let multiplier = pow(ratio, 1 / numSampleFrames)

    // Set the starting value of the exponential ramp.
    let elapsed = (-currentState.time1).addingContractedProduct(Double(currentFrame), currentState.samplingPeriod)
    var currentValue = Double(currentState.value1) * pow(ratio, elapsed / deltaTime)

    while UInt(writeIndex) < currentState.fillToFrame {
        values[Int(writeIndex)] = Float(currentValue)
        currentValue *= multiplier
        currentFrame &+= 1
        writeIndex &+= 1
    }

    // |currentValue| got updated one extra time in the above loop. Restore it to the last computed value.
    if writeIndex >= 1 {
        currentValue /= multiplier
    }

    value = Float(currentValue)
}

private func processCancelValues(
    _ event: ParamEvent,
    _ previousEvent: ParamEvent?,
    _ currentState: AutomationState,
    _ values: inout MutableSpan<Float>,
    _ currentFrame: inout UInt,
    _ value: inout Float,
    _ writeIndex: inout UInt32
) {
    // If the previous event was a SetTarget or ExponentialRamp
    // event, the current value is one sample behind. Update
    // the sample value by one sample, but only at the start of
    // this CancelValues event.
    if event.hasDefaultCancelledValue {
        value = event.value
    } else {
        let cancelFrame = currentState.time1 * currentState.sampleRate
        if let previousEvent, cancelFrame <= Double(currentFrame) && Double(currentFrame) < cancelFrame + 1 {
            if previousEvent.type == .setTarget {
                let target = previousEvent.value
                let discreteTimeConstant = discreteTimeConstant(previousEvent.timeConstant, currentState.controlRate)
                value = value.addingContractedProduct(target - value, discreteTimeConstant)
            }
        }
    }

    fillWithValue(&values, value, UInt32(truncatingIfNeeded: currentState.fillToFrame), &writeIndex)

    currentFrame = currentState.fillToEndFrame
}

private func processSetTarget(
    _ event: ParamEvent,
    _ currentState: AutomationState,
    _ values: inout MutableSpan<Float>,
    _ currentFrame: inout UInt,
    _ value: inout Float,
    _ writeIndex: inout UInt32
) {
    // Exponential approach to target value with given time constant.
    let target = event.value
    let timeConstant = event.timeConstant
    let discreteTimeConstant = discreteTimeConstant(timeConstant, currentState.controlRate)

    // Set the starting value correctly. This is only needed when the
    // current time is "equal" to the start time of this event. This is
    // to get the sampling correct if the start time of this automation
    // isn't on a frame boundary. Otherwise, we can just continue from
    // where we left off from the previous rendering quantum.
    let rampStartFrame = currentState.time1 * currentState.sampleRate
    // Condition is c - 1 < r <= c where c = currentFrame and r =
    // rampStartFrame. Compute it this way because currentFrame is
    // unsigned and could be 0.
    if rampStartFrame <= Double(currentFrame) && Double(currentFrame) < rampStartFrame + 1 {
        let elapsed = (-currentState.time1).addingContractedProduct(Double(currentFrame), currentState.samplingPeriod)
        let decay = exp(-elapsed / Double(timeConstant))
        value = Float(Double(target).addingContractedProduct(Double(value - target), decay))
    } else {
        // Otherwise, need to compute a new value because |value| is the
        // last computed value of SetTarget. Time has progressed by one
        // frame, so we need to update the value for the new frame.
        value = value.addingContractedProduct(target - value, discreteTimeConstant)
    }

    // If the value is close enough to the target, just fill in the data
    // with the target value.
    let currentTime = Double(currentFrame) * currentState.samplingPeriod
    if hasSetTargetConverged(value, target, currentTime, currentState.time1, Double(timeConstant)) {
        // The C++'s size_t difference.
        currentFrame &+= currentState.fillToFrame &- UInt(writeIndex)
        fillWithValue(&values, target, UInt32(truncatingIfNeeded: currentState.fillToFrame), &writeIndex)
        value = target
        return
    }

    if currentState.fillToFrame > UInt(writeIndex) {
        // Resolve recursion by expanding constants to achieve a 4-step loop unrolling.
        //
        // v1 = v0 + (t - v0) * c
        // v2 = v1 + (t - v1) * c
        // v2 = v0 + (t - v0) * c + (t - (v0 + (t - v0) * c)) * c
        // v2 = v0 + (t - v0) * c + (t - v0) * c - (t - v0) * c * c
        // v2 = v0 + (t - v0) * c * (2 - c)
        // Thus c0 = c, c1 = c*(2-c). The same logic applies to c2 and c3.
        let c0 = discreteTimeConstant
        let c1 = c0 * (2 - c0)
        let c2 = c0 * Float(3).addingContractedProduct(c0 - 3, c0)
        let c3 = c0 * Float(4).addingContractedProduct(c0, Float(-6).addingContractedProduct(4 - c0, c0))
        var delta: Float

        // Process 4 loop steps.
        // fillToFrame is past writeIndex here, so the C++'s size_t arithmetic does not wrap; the sum is truncated to
        // its unsigned.
        let stepsOfFour = ((currentState.fillToFrame - UInt(writeIndex)) / 4) &* 4
        let fillToFrameTrunc = UInt32(truncatingIfNeeded: UInt(writeIndex) &+ stepsOfFour)
        let cArray: InlineArray<4, Float> = [0, c0, c1, c2]

        while writeIndex < fillToFrameTrunc {
            delta = target - value

            // The C++ multiplies cArray by delta into the four values at writeIndex and adds value to them there; staged,
            // as a MutableSpan has no sub-span to pass.
            var block = InlineArray<4, Float>(repeating: 0)
            var blockValues = block.mutableSpan
            VectorMathPlatform.multiplyByScalar(cArray.span, 4, delta, &blockValues)
            VectorMathPlatform.addScalar(nil, 4, value, &blockValues)
            for j in 0..<4 {
                values[Int(writeIndex) + j] = blockValues[j]
            }

            value = value.addingContractedProduct(delta, c3)
            writeIndex &+= 4
        }
    }

    // Serially process remaining values.
    while UInt(writeIndex) < currentState.fillToFrame {
        values[Int(writeIndex)] = value
        value = value.addingContractedProduct(target - value, discreteTimeConstant)
        writeIndex &+= 1
    }

    // The previous loops may have updated |value| one extra time.
    // Reset it to the last computed value.
    if writeIndex >= 1 {
        value = values[Int(writeIndex) - 1]
    }

    currentFrame = currentState.fillToEndFrame
}

private func processSetValueCurve(
    _ event: ParamEvent,
    _ currentState: AutomationState,
    _ values: inout MutableSpan<Float>,
    _ currentFrame: inout UInt,
    _ value: inout Float,
    _ writeIndex: inout UInt32
) {
    let curveData = event.curve
    // The C++'s unsigned of the curve's size.
    let numberOfCurvePoints = UInt32(truncatingIfNeeded: curveData.count)
    let curveEndValue = event.curveEndValue
    var fillToEndFrame = currentState.fillToEndFrame
    var fillToFrame = currentState.fillToFrame

    // Curve events have duration, so don't just use next event time.
    let duration = event.duration
    let curvePointsPerFrame = event.curvePointsPerSecond * currentState.samplingPeriod

    // An empty curve is the C++'s null data.
    if curveData.isEmpty || numberOfCurvePoints == 0 || duration <= 0 || currentState.sampleRate <= 0 {
        // Error condition - simply propagate previous value.
        currentFrame = fillToEndFrame
        fillWithValue(&values, value, UInt32(truncatingIfNeeded: fillToFrame), &writeIndex)
        return
    }

    // Save old values and recalculate information based on the curve's duration
    // instead of the next event time.
    let nextEventFillToFrame = UInt32(truncatingIfNeeded: fillToFrame)

    let curveEndFrame = ceil(currentState.sampleRate * (currentState.time1 + duration))
    if Double(currentState.endFrame) > curveEndFrame {
        fillToEndFrame = saturatingSize(curveEndFrame)
    } else {
        fillToEndFrame = currentState.endFrame
    }

    fillToFrame = (fillToEndFrame < currentState.startFrame) ? 0 : fillToEndFrame - currentState.startFrame
    fillToFrame = cxxMin(fillToFrame, currentState.numberOfValues)

    // Index into the curve data using a floating-point value.
    // We're scaling the number of curve points by the duration (see curvePointsPerFrame).
    var curveVirtualIndex = 0.0
    if currentState.time1 < Double(currentFrame) * currentState.samplingPeriod {
        // Index somewhere in the middle of the curve data.
        // Don't use timeToSampleFrame() since we want the exact floating-point frame.
        let frameOffset = Double(currentFrame).addingContractedProduct(-currentState.time1, currentState.sampleRate)
        curveVirtualIndex = curvePointsPerFrame * frameOffset
    }

    // Set the default value in case fillToFrame is 0.
    value = curveEndValue

    // Render the stretched curve data using nearest neighbor sampling.
    // Oversampled curve data can be provided if smoothness is desired.
    var k: Int32 = 0
    while UInt(writeIndex) < fillToFrame {
        // Compute current index this way to minimize round-off that would
        // have occurred by incrementing the index by curvePointsPerFrame.
        let currentVirtualIndex = curveVirtualIndex.addingContractedProduct(Double(k), curvePointsPerFrame)
        let curveIndex0: UInt32

        // Clamp index to the last element of the array.
        if currentVirtualIndex < Double(numberOfCurvePoints) {
            curveIndex0 = saturatingUInt32(currentVirtualIndex)
        } else {
            curveIndex0 = numberOfCurvePoints - 1
        }

        // The C++'s unsigned sum; curveIndex0 is below the number of points.
        let curveIndex1 = cxxMin(curveIndex0 &+ 1, numberOfCurvePoints - 1)

        // Linearly interpolate between the two nearest curve points.
        // |delta| is clamped to 1 because currentVirtualIndex can exceed
        // curveIndex0 by more than one. This can happen when we reached
        // the end of the curve but still need values to fill out the
        // current rendering quantum.
        assert(curveIndex0 < numberOfCurvePoints)
        assert(curveIndex1 < numberOfCurvePoints)
        let c0 = curveData[Int(curveIndex0)]
        let c1 = curveData[Int(curveIndex1)]
        let delta = cxxMin(currentVirtualIndex - Double(curveIndex0), 1.0)

        value = Float(Double(c0).addingContractedProduct(Double(c1 - c0), delta))

        values[Int(writeIndex)] = value

        writeIndex &+= 1
        k &+= 1 // At most the number of values, as the C++'s int.
    }

    // If there's any time left after the duration of this event and the start
    // of the next, then just propagate the last value.
    if writeIndex < nextEventFillToFrame {
        value = curveEndValue
        fillWithValue(&values, value, nextEventFillToFrame, &writeIndex)
    }

    // Re-adjust current time
    currentFrame &+= UInt(nextEventFillToFrame)
}

// Calculates the values from startFrame to endFrame into values, and returns the last value calculated, or the default
// value if none were. An empty span renders nothing and returns the default value, as the C++'s null one did.
private func valuesForFrameRangeImpl(
    _ events: inout [ParamEvent],
    _ startFrame: UInt,
    _ endFrame: UInt,
    _ defaultValue: Float,
    _ values: inout MutableSpan<Float>,
    _ sampleRate: Double,
    _ controlRate: Double
) -> Float {
    let numberOfValues = UInt(values.count)
    let samplingPeriod = 1.0 / sampleRate

    // Return default value if there are no events matching the desired time range.
    if events.isEmpty || Double(endFrame) * samplingPeriod <= events[0].time {
        fillAll(&values, defaultValue)
        return defaultValue
    }

    // Maintain a running time and index for writing the values buffer.
    var currentFrame = startFrame
    var writeIndex: UInt32 = 0

    // If first event is after startTime then fill initial part of values buffer with defaultValue
    // until we reach the first event time.
    let firstEventTime = events[0].time
    if firstEventTime > Double(startFrame) * samplingPeriod {
        var fillToEndFrame = endFrame
        let firstEventFrame = ceil(firstEventTime * sampleRate)
        if Double(endFrame) > firstEventFrame {
            fillToEndFrame = saturatingSize(firstEventFrame)
        }
        assert(fillToEndFrame >= startFrame)

        // The C++'s size_t arithmetic.
        var fillToFrame = fillToEndFrame &- startFrame
        fillToFrame = cxxMin(fillToFrame, numberOfValues)
        fillWithValue(&values, defaultValue, UInt32(truncatingIfNeeded: fillToFrame), &writeIndex)

        currentFrame &+= fillToFrame
    }

    var value = defaultValue
    var numberOfSkippedEvents = 0

    // Go through each event and render the value buffer where the times overlap,
    // stopping when we've rendered all the requested values.
    // FIXME: could try to optimize by avoiding having to iterate starting from the very first event
    // and keeping track of a "current" event index.
    let n = events.count
    for i in 0..<n {
        if UInt(writeIndex) >= numberOfValues {
            break
        }

        // Wait until we get a more recent event.
        if !isEventCurrent(&events, i, currentFrame, sampleRate) {
            numberOfSkippedEvents += 1
            continue
        }

        let hasNextEvent = i + 1 < n
        var nextEventType = hasNextEvent ? events[i + 1].type : .lastType // unknown

        processSetTargetFollowedByRamp(&events, i, nextEventType, currentFrame, sampleRate, controlRate, &value)

        let value1 = events[i].value
        let time1 = events[i].time
        var value2 = hasNextEvent ? events[i + 1].value : value1
        var time2 = hasNextEvent ? events[i + 1].time : 1.0.addingContractedProduct(Double(endFrame), samplingPeriod)

        assert(time2 >= time1)

        handleCancelValues(&events, i, &value2, &time2, &nextEventType)

        var fillToEndFrame = endFrame
        if Double(endFrame) > time2 * sampleRate {
            fillToEndFrame = saturatingSize(ceil(time2 * sampleRate))
        }

        assert(fillToEndFrame >= startFrame)
        // The C++'s size_t arithmetic.
        var fillToFrame = fillToEndFrame &- startFrame
        fillToFrame = cxxMin(fillToFrame, numberOfValues)

        let currentState = AutomationState(
            numberOfValues: numberOfValues,
            startFrame: startFrame,
            endFrame: endFrame,
            sampleRate: sampleRate,
            controlRate: controlRate,
            samplingPeriod: samplingPeriod,
            fillToFrame: fillToFrame,
            fillToEndFrame: fillToEndFrame,
            time1: time1,
            time2: time2,
            eventIndex: i,
            value1: value1,
            value2: value2
        )

        // First handle linear and exponential ramps which require looking ahead to the next event.
        if nextEventType == .linearRampToValue {
            processLinearRamp(currentState, &values, &currentFrame, &value, &writeIndex)
        } else if nextEventType == .exponentialRampToValue {
            processExponentialRamp(currentState, &values, &currentFrame, &value, &writeIndex)
        } else {
            // Handle event types not requiring looking ahead to the next event.
            switch events[i].type {
            case .setValue, .linearRampToValue, .exponentialRampToValue:
                currentFrame = fillToEndFrame

                // Simply stay at a constant value.
                value = events[i].value
                fillWithValue(&values, value, UInt32(truncatingIfNeeded: fillToFrame), &writeIndex)
            case .cancelValues:
                let previousEvent: ParamEvent? = i >= 1 ? events[i - 1] : nil
                processCancelValues(events[i], previousEvent, currentState, &values, &currentFrame, &value, &writeIndex)
            case .setTarget:
                processSetTarget(events[i], currentState, &values, &currentFrame, &value, &writeIndex)
            case .setValueCurve:
                processSetValueCurve(events[i], currentState, &values, &currentFrame, &value, &writeIndex)
            case .lastType:
                assertionFailure()
            }
        }
    }

    // Drop outdated events that we skipped so we don't have to go through them again in the future.
    if numberOfSkippedEvents > 0 {
        removeOldEvents(&events, numberOfSkippedEvents)
    }

    // If there's any time left after processing the last event then just propagate the last value
    // to the end of the values buffer.
    fillWithValue(&values, value, UInt32(truncatingIfNeeded: numberOfValues), &writeIndex)

    return value
}

private func hasValues(_ events: borrowing [ParamEvent], _ startFrame: UInt, _ sampleRate: Double) -> Bool {
    if events.isEmpty {
        return false
    }

    // The C++'s size_t sum.
    let renderQuantumEnd = Double(startFrame &+ UInt(WebCore.AudioUtilities.renderQuantumSize)) / sampleRate
    let first = events[0]

    if first.time > renderQuantumEnd {
        // The first event starts after the end of this rendering quantum so no automation is needed.
        let eventType = first.type
        if eventType == .setTarget || eventType == .setValue || eventType == .setValueCurve {
            return false
        }
    }

    // Don't try and optimize when there is more than one event in the timeline as it gets complicated.
    if events.count > 1 {
        return true
    }

    switch first.type {
    case .setTarget:
        // Need automation if the event starts somewhere before the end of the current render quantum.
        return first.time <= renderQuantumEnd
    case .setValue, .linearRampToValue, .exponentialRampToValue, .cancelValues:
        // If these events are in the past, we don't need any automation; the value is a constant.
        return first.time >= Double(startFrame) / sampleRate
    case .setValueCurve:
        let curveEndTime = first.time + first.duration
        let startTime = Double(startFrame) / sampleRate
        return first.time <= startTime && startTime < curveEndTime
    case .lastType:
        assertionFailure()
    }

    return true
}

// MARK: The timeline

/// What AudioParamTimeline's main thread and audio thread share: the events, under the events lock.
final class AudioParamTimelineState: Sendable {
    fileprivate let events = Mutex<[ParamEvent]>([])
    // events.count, stored after every change made under the lock, so that the audio thread's k-rate lookups can
    // skip the lock when a param has no events (an os_unfair_lock trylock is a call into the system library).
    fileprivate let eventCount = Atomic<Int>(0)

    /// Changes the events under the lock, and records their count.
    fileprivate func modifyEvents<Result>(_ body: (inout [ParamEvent]) -> Result) -> Result {
        events.withLock { events in
            let result = body(&events)
            eventCount.store(events.count, ordering: .releasing)
            return result
        }
    }
}

// Reflection would read the events without the lock.
extension AudioParamTimelineState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The handle AudioParamTimeline holds in AudioDSPSwiftState<AudioParamTimelineKernel>: no Swift class crosses the
/// boundary.
@_expose(Cxx)
public struct AudioParamTimelineKernel {
    fileprivate let state = AudioParamTimelineState()
}

/// An AudioParamTimeline's kernel, with no events.
@_expose(Cxx)
public func makeAudioParamTimelineKernel() -> AudioParamTimelineKernel {
    AudioParamTimelineKernel()
}

// The main thread's entries. Each takes the events lock. False is the "Events are overlapping" NotSupportedError, which
// the C++ forwarder raises with its message.

/// AudioParamTimeline::setValueAtTime().
@_expose(Cxx)
public func audioParamTimelineSetValueAtTime(_ kernel: borrowing AudioParamTimelineKernel, _ value: Float, _ time: Double) -> Bool {
    kernel.state.modifyEvents { events in
        insertEvent(&events, .setValue(value, time))
    }
}

/// AudioParamTimeline::linearRampToValueAtTime().
@_expose(Cxx)
public func audioParamTimelineLinearRampToValueAtTime(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ targetValue: Float,
    _ endTime: Double,
    _ currentValue: Float,
    _ currentTime: Double
) -> Bool {
    kernel.state.modifyEvents { events in
        // Linear ramp events need a preceding event so that they have an initial value.
        if events.isEmpty {
            _ = insertEvent(&events, .setValue(currentValue, currentTime))
        }

        return insertEvent(&events, .linearRamp(targetValue, endTime))
    }
}

/// AudioParamTimeline::exponentialRampToValueAtTime().
@_expose(Cxx)
public func audioParamTimelineExponentialRampToValueAtTime(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ targetValue: Float,
    _ endTime: Double,
    _ currentValue: Float,
    _ currentTime: Double
) -> Bool {
    kernel.state.modifyEvents { events in
        // Exponential ramp events need a preceding event so that they have an initial value.
        if events.isEmpty {
            _ = insertEvent(&events, .setValue(currentValue, currentTime))
        }

        return insertEvent(&events, .exponentialRamp(targetValue, endTime))
    }
}

/// AudioParamTimeline::setTargetAtTime().
@_expose(Cxx)
public func audioParamTimelineSetTargetAtTime(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ target: Float,
    _ time: Double,
    _ timeConstant: Float
) -> Bool {
    kernel.state.modifyEvents { events in
        // If timeConstant is 0, we instantly jump to the target value, so insert a SetValueEvent instead of SetTargetEvent.
        if timeConstant == 0 {
            return insertEvent(&events, .setValue(target, time))
        }
        return insertEvent(&events, .setTarget(target, time, timeConstant))
    }
}

/// AudioParamTimeline::setValueCurveAtTime(): the curve is copied into the event.
@_expose(Cxx)
public func audioParamTimelineSetValueCurveAtTime(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ curve: AudioDSPSpanConstFloat,
    _ time: Double,
    _ duration: Double
) -> Bool {
    let curveSpan = unsafe Span<Float>(_unsafeCxxSpan: curve)
    var curveValues: [Float] = []
    curveValues.reserveCapacity(curveSpan.count)
    for i in curveSpan.indices {
        curveValues.append(curveSpan[i])
    }

    return kernel.state.modifyEvents { events in
        // The C++'s Vector::last() traps on an empty curve.
        precondition(!curveValues.isEmpty)
        let curveEndValue = curveValues[curveValues.count - 1]
        if !insertEvent(&events, .setValueCurve(curveValues, time, duration)) {
            return false
        }

        // The specification says an implicit call to setValueAtTime() is made at time T0+TD with value V[N-1]
        // so that following automations will start from the end of the setValueCurveAtTime() event.
        return insertEvent(&events, .setValue(curveEndValue, time + duration))
    }
}

/// AudioParamTimeline::cancelScheduledValues().
@_expose(Cxx)
public func audioParamTimelineCancelScheduledValues(_ kernel: borrowing AudioParamTimelineKernel, _ cancelTime: Double) {
    kernel.state.modifyEvents { events in
        // Remove all events whose start time is greater than or equal to the cancel time.
        // Also handle the special case where the cancel time lies in the middle of a
        // SetValueCurve event.
        //
        // This critically depends on the fact that no event can be scheduled in the middle
        // of the curve or at the same start time. Then removing the SetValueCurve doesn't
        // remove any events that shouldn't have been.
        func isAfter(_ event: ParamEvent, _ cancelTime: Double) -> Bool {
            let eventTime = event.time
            if eventTime >= cancelTime {
                return true
            }
            return event.type == .setValueCurve
                && eventTime <= cancelTime
                && (eventTime + event.duration > cancelTime)
        }

        // Remove all events starting at cancelTime.
        for i in 0..<events.count where isAfter(events[i], cancelTime) {
            events.removeSubrange(i...)
            break
        }
    }
}

/// AudioParamTimeline::cancelAndHoldAtTime().
@_expose(Cxx)
public func audioParamTimelineCancelAndHoldAtTime(_ kernel: borrowing AudioParamTimelineKernel, _ cancelTime: Double) -> Bool {
    kernel.state.modifyEvents { events in
        // Find the first event at or just past cancelTime.
        let i = events.firstIndex { $0.time > cancelTime } ?? events.count

        // The event that is being cancelled. This is the event just past cancelTime, if any.
        var cancelledEventIndex = i

        // If the event just before cancelTime is a SetTarget or SetValueCurve event, we need
        // to handle that event specially instead of the event after.
        if i > 0 && ((events[i - 1].type == .setTarget) || (events[i - 1].type == .setValueCurve)) {
            cancelledEventIndex = i - 1
        } else if i >= events.count {
            // If there were no events occurring after |cancelTime| (and the
            // previous event is not SetTarget or SetValueCurve, we're done.
            return true
        }

        // New event to be inserted, if any, and a SetValueEvent if needed.
        var newEvent: ParamEvent?
        var newSetValueEvent: ParamEvent?

        // cancelledEvent is the event that is being cancelled.
        let cancelledEvent = events[cancelledEventIndex]
        let eventType = cancelledEvent.type

        switch eventType {
        case .linearRampToValue, .exponentialRampToValue:
            // For these events we need to remember the parameters of the event
            // for a CancelValues event so that we can properly cancel the event
            // and hold the value.
            let savedEvent = SavedParamEvent(type: eventType, value: cancelledEvent.value, time: cancelledEvent.time)
            newEvent = .cancelValues(cancelTime, savedEvent)
        case .setTarget:
            if cancelledEvent.time < cancelTime {
                // Don't want to remove the SetTarget event if it started before the
                // cancel time, so bump the index. But we do want to insert a
                // cancelEvent so that we stop this automation and hold the value when
                // we get there.
                cancelledEventIndex += 1

                newEvent = .cancelValues(cancelTime, nil)
            }
        case .setValueCurve:
            // If the setValueCurve event started strictly before the cancel time,
            // there might be something to do....
            if cancelledEvent.time < cancelTime {
                if cancelTime > cancelledEvent.time + cancelledEvent.duration {
                    // If the cancellation time is past the end of the curve there's
                    // nothing to do except remove the following events.
                    cancelledEventIndex += 1
                } else {
                    // Cancellation time is in the middle of the curve. Therefore,
                    // create a new SetValueCurve event with the appropriate new
                    // parameters to cancel this event properly. Since it's illegal
                    // to insert any event within a SetValueCurve event, we can
                    // compute the new end value now instead of doing when running
                    // the timeline.
                    let newDuration = cancelTime - cancelledEvent.time
                    let endValue = valueCurveAtTime(
                        cancelTime,
                        cancelledEvent.time,
                        cancelledEvent.duration,
                        cancelledEvent.curve,
                        UInt(cancelledEvent.curve.count)
                    )

                    // Replace the existing SetValueCurve with this new one that is identical except for the duration.
                    newEvent = ParamEvent(
                        type: eventType,
                        value: cancelledEvent.value,
                        time: cancelledEvent.time,
                        timeConstant: cancelledEvent.timeConstant,
                        duration: newDuration,
                        curve: cancelledEvent.curve,
                        curvePointsPerSecond: cancelledEvent.curvePointsPerSecond,
                        curveEndValue: endValue
                    )
                    newSetValueEvent = .setValue(endValue, cancelledEvent.time + newDuration)
                }
            }
        case .setValue, .cancelValues:
            // Nothing needs to be done for a SetValue or CancelValues event.
            break
        case .lastType:
            assertionFailure()
        }

        // Now remove all the following events from the timeline.
        if cancelledEventIndex < events.count {
            removeCancelledEvents(&events, cancelledEventIndex)
        }

        // Insert the new event, if any.
        if let newEvent {
            if !insertEvent(&events, newEvent) {
                return false
            }
            if let newSetValueEvent {
                if !insertEvent(&events, newSetValueEvent) {
                    return false
                }
            }
        }

        return true
    }
}

// The audio thread's entries. Each only tries the events lock: the realtime audio thread can't contend it.

/// AudioParamTimeline::valuesForFrameRange(): the values from startFrame to endFrame.
///
/// They are clamped to the param's range, and the last value calculated is returned (the default value when none were, or when the lock is busy).
/// controlRate is the rate (number per second) at which parameter values will be calculated.
/// It should equal sampleRate for sample-accurate parameter changes, and otherwise will usually match
/// the render quantum size such that the parameter value changes once per render quantum.
@_expose(Cxx)
public func audioParamTimelineValuesForFrameRange(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ startFrame: Int,
    _ endFrame: Int,
    _ defaultValue: Float,
    _ minValue: Float,
    _ maxValue: Float,
    _ values: AudioDSPSpanFloat,
    _ sampleRate: Double,
    _ controlRate: Double
) -> Float {
    var valuesSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: values)
    return valuesForFrameRange(
        kernel.state,
        UInt(bitPattern: startFrame),
        UInt(bitPattern: endFrame),
        defaultValue,
        minValue,
        maxValue,
        &valuesSpan,
        sampleRate,
        controlRate
    )
}

private func valuesForFrameRange(
    _ state: AudioParamTimelineState,
    _ startFrame: UInt,
    _ endFrame: UInt,
    _ defaultValue: Float,
    _ minValue: Float,
    _ maxValue: Float,
    _ values: inout MutableSpan<Float>,
    _ sampleRate: Double,
    _ controlRate: Double
) -> Float {
    let rendered: Float? = state.events.withLockIfAvailable { events in
        let value = valuesForFrameRangeImpl(&events, startFrame, endFrame, defaultValue, &values, sampleRate, controlRate)
        // The call removes the events that are over, so the count is stored again.
        state.eventCount.store(events.count, ordering: .releasing)

        // Clamp values based on range allowed by AudioParam's min and max values.
        VectorMathPlatform.clamp(nil, values.count, minValue, maxValue, &values)

        return value
    }
    if let rendered {
        return rendered
    }

    // We can't contend the lock in the realtime audio thread.
    fillAll(&values, defaultValue)
    return defaultValue
}

/// AudioParamTimeline::valueForContextTime(): false when the lock is busy or no event has started by the context's
/// current time; otherwise true, with one value at the context's current frame in `value`.
@_expose(Cxx)
public func audioParamTimelineValueForContextTime(
    _ kernel: borrowing AudioParamTimelineKernel,
    _ context: WebCore.BaseAudioContext,
    _ defaultValue: Float,
    _ minValue: Float,
    _ maxValue: Float,
    _ value: inout Float
) -> Bool {
    let state = kernel.state
    // No events: nothing has started, and there is no need for the lock or for the context.
    if state.eventCount.load(ordering: .acquiring) == 0 {
        return false
    }
    return valueForStartedContextTime(state, context, defaultValue, minValue, maxValue, &value)
}

// The events' part of audioParamTimelineValueForContextTime(), apart from it so that the context is copied only when there
// are events.
@inline(never)
private func valueForStartedContextTime(
    _ state: AudioParamTimelineState,
    _ context: borrowing WebCore.BaseAudioContext,
    _ defaultValue: Float,
    _ minValue: Float,
    _ maxValue: Float,
    _ value: inout Float
) -> Bool {
    let hasStarted: Bool? = state.events.withLockIfAvailable { events in
        !(events.isEmpty || context.currentTime() < events[0].time)
    }
    if hasStarted != true {
        return false
    }

    // Ask for just a single value.
    let sampleRate = Double(context.sampleRate())
    let startFrame = UInt(bitPattern: context.currentSampleFrame())
    let endFrame = startFrame &+ 1 // The C++'s size_t.
    let controlRate = sampleRate / Double(WebCore.AudioUtilities.renderQuantumSize) // one parameter change per render quantum
    var storage = InlineArray<1, Float>(repeating: 0)
    var singleValue = storage.mutableSpan
    value = valuesForFrameRange(state, startFrame, endFrame, defaultValue, minValue, maxValue, &singleValue, sampleRate, controlRate)
    return true
}

/// AudioParamTimeline::hasValues(): whether the quantum from startFrame needs automation.
///
/// False when there are no events (a first insert still in progress counts as none); otherwise true when the lock is busy.
@_expose(Cxx)
public func audioParamTimelineHasValues(_ kernel: borrowing AudioParamTimelineKernel, _ startFrame: Int, _ sampleRate: Double) -> Bool {
    // No events: no automation, and no need for the lock.
    if kernel.state.eventCount.load(ordering: .acquiring) == 0 {
        return false
    }
    return kernel.state.events.withLockIfAvailable { events in
        hasValues(events, UInt(bitPattern: startFrame), sampleRate)
    } ?? true
}

/// AudioParamTimeline::exponentialRampAtTime(): the value at t of an exponential ramp from value1 at time1 to value2 at
/// time2.
@_expose(Cxx)
public func audioParamTimelineExponentialRampAtTime(
    _ t: Double,
    _ value1: Float,
    _ time1: Double,
    _ value2: Float,
    _ time2: Double
) -> Float {
    exponentialRampAtTime(t, value1, time1, value2, time2)
}
