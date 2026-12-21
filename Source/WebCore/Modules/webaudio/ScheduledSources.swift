// Copyright (C) 2012 Google Inc. All rights reserved.
// Copyright 2016 The Chromium Authors. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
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

// The rendering of the scheduled source nodes, on the audio thread.

internal import Synchronization
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.AudioScheduledSourceNode
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.ConstantSourceNode
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.OscillatorNode
internal import WebCore_Private.Core.PeriodicWave
internal import wtf.Core.text.WTFString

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

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

extension WebCore.AudioScheduledSourceNode {
    /// AudioScheduledSourceNode::updateSchedulingInfo(): the frames of this render quantum the source renders, with the
    /// transitions into the playing and finished states, and the frames outside them zeroed in `outputBus`.
    @cxx
    @implementation
    public func schedulingInfo(_ quantumFrameSize: Int, _ outputBus: WebCore.AudioBus) -> WebCore.SchedulingResult {
        var result = WebCore.SchedulingResult(quantumFrameOffset: 0, nonSilentFramesToProcess: 0, startFrameOffset: 0)

        assert(quantumFrameSize == WebCore.AudioUtilities.renderQuantumSize)
        if quantumFrameSize != WebCore.AudioUtilities.renderQuantumSize {
            return result
        }

        let sampleRate = Double(self.sampleRate())

        // quantumStartFrame     : Start frame of the current time quantum.
        // quantumEndFrame       : End frame of the current time quantum.
        // startFrame            : Start frame for this source.
        // endFrame              : End frame for this source.
        let quantumStartFrame = UInt(bitPattern: context().currentSampleFrame())
        let quantumEndFrame = quantumStartFrame &+ UInt(quantumFrameSize)

        // Round up if the start time isn't on a frame boundary so we don't start too early.
        let startFrame = UInt(bitPattern: WebCore.AudioUtilities.timeToSampleFrame(m_startTime, sampleRate, .Up))
        let endTime = loadEndTime().value
        var endFrame: UInt = 0
        if let endTime {
            // The end frame is the end time rounded up because it is an exclusive upper bound of the end time. We also
            // need to take care to handle huge end times and clamp the corresponding frame to the largest size_t value.
            endFrame = UInt(bitPattern: WebCore.AudioUtilities.timeToSampleFrame(endTime, sampleRate, .Up))
        }

        // If we know the end time and it's already passed, then don't bother doing any more rendering this cycle.
        if endTime != nil && endFrame <= quantumStartFrame {
            finishPlayback()
        }

        if loadPlaybackState() == WebCore.AudioScheduledSourceNode.UNSCHEDULED_STATE
            || loadPlaybackState() == WebCore.AudioScheduledSourceNode.FINISHED_STATE
            || startFrame >= quantumEndFrame
        {
            // Output silence.
            outputBus.zero()
            return result
        }

        // Check if it's time to start playing.
        if loadPlaybackState() == WebCore.AudioScheduledSourceNode.SCHEDULED_STATE {
            // Increment the active source count only if we're transitioning from SCHEDULED_STATE to PLAYING_STATE.
            storePlaybackState(WebCore.AudioScheduledSourceNode.PLAYING_STATE)
            // NOTE: startFrameOffset is usually negative, but may not be because of the rounding that may happen in
            // computing |startFrame| above. One fused multiply-subtract (fnmsub), as Clang contracts it.
            result.startFrameOffset = (-Double(startFrame)).addingProduct(m_startTime, sampleRate)
        }

        let unclampedFrameOffset = startFrame > quantumStartFrame ? startFrame - quantumStartFrame : 0
        let quantumFrameOffset = Int(min(unclampedFrameOffset, UInt(quantumFrameSize))) // clamp to valid range
        result.quantumFrameOffset = quantumFrameOffset
        result.nonSilentFramesToProcess = quantumFrameSize - quantumFrameOffset

        if result.nonSilentFramesToProcess == 0 {
            // Output silence.
            outputBus.zero()
            return result
        }

        // Handle silence before we start playing.
        // Zero any initial frames representing silence leading up to a rendering start time in the middle of the quantum.
        if quantumFrameOffset != 0 {
            for i in 0..<Int(outputBus.numberOfChannels()) {
                outputBus.withWritableChannel(i) { destination in
                    zeroSpan(&destination, at: 0, count: quantumFrameOffset)
                }
            }
        }

        // Handle silence after we're done playing.
        // If the end time is somewhere in the middle of this time quantum, then zero out the frames from the end time
        // to the very end of the quantum.
        if endTime != nil && endFrame >= quantumStartFrame && endFrame < quantumEndFrame {
            let zeroStartFrame = Int(endFrame - quantumStartFrame)
            let framesToZero = quantumFrameSize - zeroStartFrame

            if framesToZero > result.nonSilentFramesToProcess {
                result.nonSilentFramesToProcess = 0
            } else {
                result.nonSilentFramesToProcess -= framesToZero
            }

            for i in 0..<Int(outputBus.numberOfChannels()) {
                outputBus.withWritableChannel(i) { destination in
                    zeroSpan(&destination, at: zeroStartFrame, count: framesToZero)
                }
            }

            finishPlayback()
        }

        return result
    }
}

extension WebCore.AudioScheduledSourceNode {
    /// AudioScheduledSourceNode::startLater(), on the main thread.
    @cxx
    @implementation
    public func startLater(_ when: Double) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())
        logStartLater(when)
        if loadPlaybackState() != WebCore.AudioScheduledSourceNode.UNSCHEDULED_STATE {
            return audioNodeException(.InvalidStateError, "Cannot call start() more than once")
        }

        if !when.isFinite || when < 0 {
            return audioNodeException(.RangeError, "when value should be positive")
        }

        unsafe context().sourceNodeWillBeginPlayback(self) // U5(main thread): startLater, which asserts it

        m_startTime = when
        storePlaybackState(WebCore.AudioScheduledSourceNode.SCHEDULED_STATE)

        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioScheduledSourceNode::stopLater(), on the main thread.
    @cxx
    @implementation
    public func stopLater(_ when: Double) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())
        logStopLater(when)
        if loadPlaybackState() == WebCore.AudioScheduledSourceNode.UNSCHEDULED_STATE {
            return audioNodeException(.InvalidStateError, "cannot call stop without calling start first.")
        }

        if !when.isFinite || when < 0 {
            return audioNodeException(.RangeError, "when value should be positive")
        }

        m_endTime = .init(when)

        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioScheduledSourceNode::finish(), on the audio thread.
    ///
    /// Called when there is no more sound to play or the stop time has been reached. The context dereferences the
    /// node, and the ended event follows on the main thread.
    @cxx
    @implementation
    public func finish() {
        finishPlayback()
    }

    // FIXME: Swift cannot call finish(), which it implements, so the render calls this.
    fileprivate func finishPlayback() {
        assert(!hasFinished())
        unsafe context().sourceNodeDidFinishPlayback(self) // U5(audio thread): finish, whose callers run on it
        storePlaybackState(WebCore.AudioScheduledSourceNode.FINISHED_STATE)
        dispatchEndedEventLater()
    }

    /// ActiveDOMObject::virtualHasPendingActivity(), on the main thread: while an ended listener waits for the end.
    ///
    /// Not marked override: the virtual belongs to ActiveDOMObject, a base Swift does not import.
    @cxx
    @implementation
    public func virtualHasPendingActivity() -> Bool {
        if !m_hasEndedEventListener || loadPlaybackState() == WebCore.AudioScheduledSourceNode.FINISHED_STATE {
            return false
        }
        let isMarked = unsafe isMarkedForDeletion() // U5(main thread): read without a lock
        return !isMarked && !context().isClosed()
    }
}

extension WebCore.ConstantSourceNode {
    /// ConstantSourceNode::process(): the offset's values in the frames the schedule leaves non-silent.
    ///
    /// Audio thread: the render quantum's process().
    @cxx
    @implementation
    public override func process(_ framesToProcess: Int) {
        let outputBus = unsafe outputBus(0) // U5(audio thread): the render quantum's process

        if !isInitialized() || outputBus.numberOfChannels() == 0 {
            outputBus.zero()
            return
        }

        let schedule = schedulingInfo(framesToProcess, outputBus)
        let quantumFrameOffset = schedule.quantumFrameOffset
        let nonSilentFramesToProcess = schedule.nonSilentFramesToProcess

        if nonSilentFramesToProcess == 0 {
            outputBus.zero()
            return
        }

        if let value = staticOffset().value {
            if value == 0 {
                outputBus.zero()
            } else {
                outputBus.withWritableChannel(0) { destination in
                    for i in quantumFrameOffset..<quantumFrameOffset + nonSilentFramesToProcess {
                        destination[i] = value
                    }
                }
                outputBus.clearSilentFlag()
            }
        } else {
            var offsets = RenderQuantumValues(repeating: 0)
            var computedOffsets = offsets.mutableSpan
            assert(computedOffsets.count == framesToProcess)
            offsetParam(self).calculateSampleAccurateValues(&computedOffsets, framesToProcess)
            // FIXME: MutableSpan has no public sub-span or bulk copy from a Span (rdar://162375123).
            let frames = quantumFrameOffset..<quantumFrameOffset + nonSilentFramesToProcess
            let source = computedOffsets.span.extracting(frames)
            outputBus.withWritableChannel(0) { destination in
                copySpan(from: source, at: 0, to: &destination, at: frames.lowerBound, count: source.count)
            }
            outputBus.clearSilentFlag()
        }
    }

    /// ConstantSourceNode::propagatesSilence(): when the node is no longer playing.
    @cxx
    @implementation
    public override func propagatesSilence() -> Bool {
        !isPlayingOrScheduled() || hasFinished()
    }
}

// The node's AudioParams. Each getter is LIFETIME_BOUND to the node, and the reference it returns is retained here as
// soon as it is read: the param is the node's for the node's lifetime, and the caller holds the node.
private func offsetParam(_ node: WebCore.ConstantSourceNode) -> WebCore.AudioParam {
    unsafe node.offset()
}

private func oscillatorFrequency(_ node: WebCore.OscillatorNode) -> WebCore.AudioParam {
    // The param is the node's for the node's lifetime, and the caller holds the node.
    unsafe node.frequency()
}

private func oscillatorDetune(_ node: WebCore.OscillatorNode) -> WebCore.AudioParam {
    // The param is the node's for the node's lifetime, and the caller holds the node.
    unsafe node.detune()
}

// Breakpoints where we deicde to do linear interoplation, 3-point interpolation or 5-point interpolation. See
// interpolateWaveData().
private let interpolate2Point: Float = 0.3
private let interpolate3Point: Float = 0.16

// Convert the detune value (in cents) to a frequency scale multiplier: 2^(d/1200).
private func detuneToFrequencyMultiplier(_ detuneValue: Float) -> Float {
    exp2(detuneValue / 1200)
}

// Clamp the frequency value to lie within Nyquist frequency. For NaN, arbitrarily clamp to +Nyquist.
private func clampFrequency(_ frequency: Float, _ nyquist: Float) -> Float {
    if frequency.isNaN || frequency >= nyquist {
        return nyquist
    }
    return frequency <= -nyquist ? -nyquist : frequency
}

// One sample of the wave at `virtualReadIndex`, interpolated within each table and then between the two. clang contracts
// each sum of products into one fused multiply-add of its left product, so the sums here are addingProduct.
@inline(always)
private func interpolateWaveData(
    _ virtualReadIndex: Double,
    _ incr: Float,
    _ readIndexMask: UInt32,
    _ tableInterpolationFactor: Float,
    _ allWaveData: Span<Float>,
    _ lowerOffset: Int,
    _ higherOffset: Int
) -> Float {
    assert(incr >= 0)
    assert(virtualReadIndex.isFinite)

    // Every index below is masked by readIndexMask, which is the table size less one, so each read is at its table's
    // offset plus an index within the table, and traps where a read would be out of bounds.
    @inline(always)
    func lower(_ index: UInt32) -> Double { Double(allWaveData[lowerOffset &+ Int(index)]) }
    @inline(always)
    func higher(_ index: UInt32) -> Double { Double(allWaveData[higherOffset &+ Int(index)]) }

    var sampleLower = 0.0
    var sampleHigher = 0.0

    var readIndex0 = WebCore.AudioUtilities.truncatedToUnsigned(virtualReadIndex)

    // Consider a typical sample rate of 44100 Hz and max periodic wave size of 4096. The relationship between |incr| and
    // the frequency of the oscillator is |incr| = freq * 4096/44100. Or freq = |incr|*44100/4096 = 10.8*|incr|.
    //
    // For the |incr| thresholds below, this means that we use linear interpolation for all freq >= 3.2 Hz, 3-point
    // Lagrange for freq >= 1.7 Hz and 5-point Lagrange for every thing else.
    //
    // We use Lagrange interpolation because it's relatively simple to implement and fairly inexpensive, and the
    // interpolator always passes through known points.
    if incr >= interpolate2Point {
        // Increment is fairly large, so we're doing no more than about 3 points between each wave table entry. Assume
        // linear interpolation between points is good enough.
        var readIndex2 = readIndex0 &+ 1

        // Contain within valid range.
        readIndex0 &= readIndexMask
        readIndex2 &= readIndexMask

        let sample1Lower = lower(readIndex0)
        let sample2Lower = lower(readIndex2)
        let sample1Higher = higher(readIndex0)
        let sample2Higher = higher(readIndex2)

        // Linearly interpolate within each table (lower and higher).
        let interpolationFactor = Double(Float(virtualReadIndex) - Float(readIndex0))
        sampleHigher = (interpolationFactor * sample2Higher).addingProduct(1 - interpolationFactor, sample1Higher)
        sampleLower = (interpolationFactor * sample2Lower).addingProduct(1 - interpolationFactor, sample1Lower)
    } else if incr >= interpolate3Point {
        // We're doing about 6 interpolation values between each wave table sample. Just use a 3-point Lagrange
        // interpolator to get a better estimate than just linear.
        //
        // See 3-point formula in http://dlmf.nist.gov/3.3#ii
        let t = virtualReadIndex - Double(readIndex0)
        let a: InlineArray<3, Double> = [0.5 * t * (t - 1), 1.0.addingProduct(-t, t), 0.5 * t * (t + 1)]

        for k in -1...1 {
            let readIndex = (readIndex0 &+ UInt32(bitPattern: Int32(k))) & readIndexMask
            sampleLower = sampleLower.addingProduct(a[k + 1], lower(readIndex))
            sampleHigher = sampleHigher.addingProduct(a[k + 1], higher(readIndex))
        }
    } else {
        // For everything else (more than 6 points per entry), we'll do a 5-point Lagrange interpolator. This is a
        // trade-off between quality and speed.
        //
        // See 5-point formula in http://dlmf.nist.gov/3.3#ii
        let t = virtualReadIndex - Double(readIndex0)
        let t2 = t * t
        let a: InlineArray<5, Double> = [
            t * (t2 - 1) * (t - 2) / 24,
            -t * (t - 1) * (t2 - 4) / 6,
            (t2 - 1) * (t2 - 4) / 4,
            -t * (t + 1) * (t2 - 4) / 6,
            t * (t2 - 1) * (t + 2) / 24,
        ]

        for k in -2...2 {
            let readIndex = (readIndex0 &+ UInt32(bitPattern: Int32(k))) & readIndexMask
            sampleLower = sampleLower.addingProduct(a[k + 2], lower(readIndex))
            sampleHigher = sampleHigher.addingProduct(a[k + 2], higher(readIndex))
        }
    }

    // Then interpolate between the two tables.
    let lowerPart = Double(tableInterpolationFactor) * sampleLower
    return Float(lowerPart.addingProduct(Double(1 - tableInterpolationFactor), sampleHigher))
}

// Increment virtual read index and wrap virtualReadIndex into the range
// 0 -> periodicWaveSize. The product is exact, as the size is a power of two, so contracting this difference does not
// change it.
private func wrapReadIndex(_ virtualReadIndex: Double, _ periodicWaveSize: Int) -> Double {
    let size = Double(periodicWaveSize)
    return virtualReadIndex - floor(virtualReadIndex * (1.0 / size)) * size
}

/// OscillatorNode's audio-thread state, and its wave, which the main thread replaces.
private struct OscillatorRender {
    var wave: PeriodicWaveTables?
    var firstRender = true
    var phaseIncrements = RenderQuantumValues(repeating: 0)
    var detuneValues = RenderQuantumValues(repeating: 0)
    // A sample-frame index into the wave representing the current playback position. Since it's floating-point, it
    // has sub-sample accuracy.
    var virtualReadIndex = 0.0
}

/// What OscillatorNode's main thread and audio thread share, under the lock that synchronizes setPeriodicWave with
/// process().
final class OscillatorState: Sendable {
    fileprivate let render = Mutex(OscillatorRender())
}

// Reflection would read the wave without the lock.
extension OscillatorState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// OscillatorNode's wave and render state.
@_expose(Cxx)
public struct OscillatorKernel {
    fileprivate let state = OscillatorState()
}

/// An OscillatorNode's kernel, with no wave.
@_expose(Cxx)
public func makeOscillatorKernel() -> OscillatorKernel {
    OscillatorKernel()
}

/// OscillatorNode::setPeriodicWave(), on the main thread: the wave's tables replace the oscillator's, under the lock.
@_expose(Cxx)
public func oscillatorSetPeriodicWave(_ kernel: borrowing OscillatorKernel, _ wave: borrowing PeriodicWaveKernel) {
    let tables = periodicWaveTables(wave)
    kernel.state.render.withLock { $0.wave = tables }
}

/// Whether the oscillator has no wave: false when the lock is busy, as one is assumed then.
@_expose(Cxx)
public func oscillatorHasNoWave(_ kernel: borrowing OscillatorKernel) -> Bool {
    kernel.state.render.withLockIfAvailable { $0.wave == nil } ?? false
}

extension WebCore.OscillatorNode {
    /// OscillatorNode::create()'s check of the options: the custom type needs a periodic wave.
    @cxx
    @implementation
    public static func checkOptions(_ type: WebCore.OscillatorType, _ hasPeriodicWave: Bool) -> WebCore.AudioNodeExceptionOrVoid {
        if type == .Custom && !hasPeriodicWave {
            return audioNodeException(.InvalidStateError, "Must provide periodicWave when using custom type.")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// OscillatorNode::setTypeForBindings(), on the main thread, after its C++ helper logs: the context's wave for a
    /// built-in type; custom only when the type already is.
    @cxx
    @implementation
    public func setTypeForBindings(_ type: WebCore.OscillatorType) -> WebCore.AudioNodeExceptionOrVoid {
        logSetType(type)
        assert(WTF.isMainThread())
        if type == .Custom {
            if m_type != .Custom {
                return audioNodeException(.InvalidStateError, "OscillatorNode.type cannot be changed to 'custom'")
            }
            return WebCore.AudioNodeExceptionOrVoid()
        }

        setPeriodicWave(context().periodicWave(type))
        m_type = type

        return WebCore.AudioNodeExceptionOrVoid()
    }
}

// OscillatorNode::calculateSampleAccuratePhaseIncrements(): true, with the phase increments of the frames, if there
// are sample-accurate timeline parameter changes.
private func calculateSampleAccuratePhaseIncrements(
    _ frequencyParam: WebCore.AudioParam,
    _ detuneParam: WebCore.AudioParam,
    _ firstRender: inout Bool,
    _ wave: PeriodicWaveTables,
    _ nyquist: Float,
    _ phaseIncrements: inout MutableSpan<Float>,
    _ detuneValues: inout MutableSpan<Float>
) -> Bool {
    if firstRender {
        firstRender = false
        frequencyParam.resetSmoothedValue()
        detuneParam.resetSmoothedValue()
    }

    var hasSampleAccurateValues = false
    var hasFrequencyChanges = false
    let framesToProcess = phaseIncrements.count

    var finalScale = wave.rateScale

    if frequencyParam.hasSampleAccurateValues() && frequencyParam.automationRate() == .ARate {
        hasSampleAccurateValues = true
        hasFrequencyChanges = true

        // Get the sample-accurate frequency values. They will be converted to phase increments below.
        frequencyParam.calculateSampleAccurateValues(&phaseIncrements, framesToProcess)
    } else {
        let frequency = frequencyParam.finalValue()
        finalScale *= frequency
    }

    if detuneParam.hasSampleAccurateValues() && detuneParam.automationRate() == .ARate {
        hasSampleAccurateValues = true

        // Get the sample-accurate detune values, into the phase increments when the frequency has none, and convert
        // them from cents to rate scalars.
        let centsScale = Float(1.0 / 1200)
        if hasFrequencyChanges {
            detuneParam.calculateSampleAccurateValues(&detuneValues, framesToProcess)
            for i in 0..<framesToProcess {
                detuneValues[i] = exp2(detuneValues[i] * centsScale)
            }

            // Multiply frequencies by detune scalings.
            for i in 0..<framesToProcess {
                phaseIncrements[i] = detuneValues[i] * phaseIncrements[i]
            }
        } else {
            detuneParam.calculateSampleAccurateValues(&phaseIncrements, framesToProcess)
            for i in 0..<framesToProcess {
                phaseIncrements[i] = exp2(phaseIncrements[i] * centsScale)
            }
        }
    } else {
        let detune = detuneParam.finalValue()
        let detuneScale = detuneToFrequencyMultiplier(detune)
        finalScale *= detuneScale
    }

    if hasSampleAccurateValues {
        // Clamp to Nyquist, then convert from frequency to wave increment.
        for i in 0..<framesToProcess {
            phaseIncrements[i] = clampFrequency(phaseIncrements[i], nyquist) * finalScale
        }
    }

    return hasSampleAccurateValues
}

// OscillatorNode::processARate(): `n` frames into `destination` from `offset`, each at its own phase increment.
private func renderARate(
    _ n: Int,
    _ destination: inout MutableSpan<Float>,
    _ offset: Int,
    _ virtualReadIndex: Double,
    _ phaseIncrements: Span<Float>,
    _ wave: PeriodicWaveTables
) -> Double {
    let invRateScale = 1 / wave.rateScale
    let readIndexMask = UInt32(wave.size - 1)

    var virtualReadIndex = virtualReadIndex
    precondition(n <= 0 || (offset >= 0 && offset <= destination.count - n))
    for k in 0..<n {
        let increment = phaseIncrements[k]

        let frequency = invRateScale * increment
        let index = virtualReadIndex
        destination[offset &+ k] = wave.waveData(frequency) { all, lowerOffset, higherOffset, factor in
            interpolateWaveData(index, abs(increment), readIndexMask, factor, all, lowerOffset, higherOffset)
        }

        virtualReadIndex = wrapReadIndex(virtualReadIndex + Double(increment), wave.size)
    }

    return virtualReadIndex
}

// OscillatorNode::processKRate(): `n` frames into `destination` from `offset`, at the parameters' final values.
private func renderKRate(
    _ n: Int,
    _ destination: inout MutableSpan<Float>,
    _ offset: Int,
    _ virtualReadIndex: Double,
    _ frequencyParam: WebCore.AudioParam,
    _ detuneParam: WebCore.AudioParam,
    _ wave: PeriodicWaveTables,
    _ nyquist: Float
) -> Double {
    let readIndexMask = UInt32(wave.size - 1)

    var frequency = frequencyParam.finalValue()
    let detune = detuneParam.finalValue()
    let detuneScale = detuneToFrequencyMultiplier(detune)
    frequency *= detuneScale
    frequency = clampFrequency(frequency, nyquist)

    let increment = frequency * wave.rateScale

    return wave.waveData(frequency) { all, lowerOffset, higherOffset, factor in
        var virtualReadIndex = virtualReadIndex
        for k in 0..<n {
            destination[offset + k] = interpolateWaveData(
                virtualReadIndex,
                abs(increment),
                readIndexMask,
                factor,
                all,
                lowerOffset,
                higherOffset
            )
            virtualReadIndex = wrapReadIndex(virtualReadIndex + Double(increment), wave.size)
        }
        return virtualReadIndex
    }
}

/// OscillatorNode::process(): the wave in the frames the schedule leaves non-silent.
///
/// Silence when the lock is busy (the wave is being changed) or there is no wave. Audio thread: the node's process() calls
/// it in the render quantum.
@_expose(Cxx)
public func oscillatorProcess(_ kernel: borrowing OscillatorKernel, _ node: WebCore.OscillatorNode, _ framesToProcess: Int) {
    let outputBus = unsafe node.outputBus(0) // U5(audio thread): the render quantum's process

    if !node.isInitialized() || outputBus.numberOfChannels() == 0 {
        outputBus.zero()
        return
    }

    assert(framesToProcess <= WebCore.AudioUtilities.renderQuantumSize)
    if framesToProcess > WebCore.AudioUtilities.renderQuantumSize {
        return
    }

    // The audio thread can't block on this lock, so we use withLockIfAvailable() instead.
    let rendered: Void? = kernel.state.render.withLockIfAvailable { render in
        // We must access wave only inside the lock.
        guard let wave = render.wave else {
            outputBus.zero()
            return
        }

        let schedule = node.schedulingInfo(framesToProcess, outputBus)
        if schedule.nonSilentFramesToProcess == 0 {
            outputBus.zero()
            return
        }
        assert(schedule.quantumFrameOffset <= framesToProcess)

        let nyquist = node.context().sampleRate() / 2

        // schedulingInfo left nonSilentFramesToProcess 0 unless framesToProcess is the render quantum's size, so the
        // whole of each quantum's storage is the frames to process.
        var phaseIncrements = render.phaseIncrements.mutableSpan
        var detuneValues = render.detuneValues.mutableSpan
        assert(phaseIncrements.count == framesToProcess)

        // We keep virtualReadIndex double-precision since we're accumulating values.
        var virtualReadIndex = render.virtualReadIndex

        // The parameters are fetched once; each fetch retains.
        let frequencyParam = oscillatorFrequency(node)
        let detuneParam = oscillatorDetune(node)

        let hasSampleAccurateValues = calculateSampleAccuratePhaseIncrements(
            frequencyParam,
            detuneParam,
            &render.firstRender,
            wave,
            nyquist,
            &phaseIncrements,
            &detuneValues
        )

        var frequency: Float = 0
        if !hasSampleAccurateValues {
            frequency = frequencyParam.finalValue()
            let detune = detuneParam.finalValue()
            let detuneScale = detuneToFrequencyMultiplier(detune)
            frequency *= detuneScale
            frequency = clampFrequency(frequency, nyquist)
        }

        // Start rendering at the correct offset.
        var offset = schedule.quantumFrameOffset
        var n = schedule.nonSilentFramesToProcess

        // If startFrameOffset is not 0, that means the oscillator doesn't actually
        // start at quantumFrameOffset, but just past that time. Adjust offset and n
        // to reflect that, and adjust virtualReadIndex to start the value at
        // startFrameOffset.
        // The phase increment for the first rendered frame is phaseIncrements[0]
        // when we have sample-accurate values; otherwise frequency stays 0 (it is
        // only assigned in the !hasSampleAccurateValues branch above), so fall back
        // to frequency * rateScale for the k-rate case.
        let firstPhaseIncrement = hasSampleAccurateValues ? Double(phaseIncrements[0]) : Double(frequency * wave.rateScale)
        let startFrameOffset = schedule.startFrameOffset
        if startFrameOffset > 0 {
            offset += 1
            n -= 1
            virtualReadIndex = virtualReadIndex.addingProduct(1 - startFrameOffset, firstPhaseIncrement)
            assert(virtualReadIndex < Double(wave.size))
        } else if startFrameOffset < 0 {
            virtualReadIndex = -startFrameOffset * firstPhaseIncrement
        }

        let readIndex = virtualReadIndex
        let frames = n
        let frameOffset = offset
        render.virtualReadIndex = outputBus.withWritableChannel(0) { destination in
            if hasSampleAccurateValues {
                return renderARate(frames, &destination, frameOffset, readIndex, phaseIncrements.span, wave)
            }
            return renderKRate(frames, &destination, frameOffset, readIndex, frequencyParam, detuneParam, wave, nyquist)
        }

        outputBus.clearSilentFlag()
    }
    if rendered == nil {
        // Too bad - withLockIfAvailable() failed. We must be in the middle of changing wave-tables.
        outputBus.zero()
    }
}
