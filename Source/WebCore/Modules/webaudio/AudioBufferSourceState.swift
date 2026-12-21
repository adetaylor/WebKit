// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2020-2026 Apple Inc. All rights reserved.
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

// AudioBufferSourceNode's render, grain and loop state, under the lock that synchronizes process() with setBuffer(),
// start() and the loop setters (the process lock).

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
internal import WebCore_Private.Core.AudioBufferSourceNode
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.AudioScheduledSourceNode
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.BufferSourceIO
internal import WebCore_Private.Core.OscillatorScheduling

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// Arbitrary upper limit on playback rate.
// Higher than expected rates can be useful when playing back oversampled buffers
// to minimize linear interpolation aliasing.
private let maxRate = 1024.0

// Each loop of the buffer adds this much to its noise injection multiplier.
private let noiseMultiplierPerLoop = 0.005

// std::min, std::max and std::clamp as libc++ defines them. Swift's max differs from std::max for a signed zero, so the
// C++'s choices are kept for every comparison the render makes.
private func cxxMin<T: Comparable>(_ a: T, _ b: T) -> T {
    b < a ? b : a
}

private func cxxMax<T: Comparable>(_ a: T, _ b: T) -> T {
    a < b ? b : a
}

private func cxxClamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    value < low ? low : (high < value ? high : value)
}

// The C++'s static_cast<unsigned> of a double, as arm64's fcvtzu makes it: truncated toward zero, 0 for NaN and anything
// below 1, the largest value for anything at or past 2^32.
private func saturatingUInt32(_ value: Double) -> UInt32 {
    if !(value > 0) {
        return 0
    }
    return value >= 4_294_967_296 ? .max : UInt32(value)
}

// The C++'s static_cast<int> of a double, as arm64's fcvtzs makes it: truncated toward zero, 0 for NaN, the nearest
// bound for anything out of range.
private func saturatingInt32(_ value: Double) -> Int32 {
    if value.isNaN {
        return 0
    }
    if value >= 2_147_483_648 {
        return .max
    }
    if value <= -2_147_483_649 {
        return .min
    }
    return Int32(value)
}

// Converts a time to a sample frame, keeping any genuine sub-sample position but snapping values
// that are only off by floating-point round-off (sampleRate * (k / sampleRate) != k for integer k).
private func timeToFractionalSampleFrame(_ time: Double, _ sampleRate: Double) -> Double {
    let oversampleFactor = 1024.0
    return (time * sampleRate * oversampleFactor).rounded() / oversampleFactor
}

// duration is seconds of buffer content. pitch is signed buffer samples per output frame.
// The budget is spent at abs(pitch). A spent budget stops playback even at pitch 0.
// A zero pitch with budget remaining does not spend it.
private func framesBeforeSourceBudget(_ elapsed: Double, _ budget: Double, _ pitch: Double, _ maxFrames: Int) -> Int {
    if !(elapsed < budget) {
        return 0
    }
    let rate = abs(pitch)
    if !(rate > 0) {
        return maxFrames
    }

    let ratio = (budget - elapsed) / rate
    if !(ratio > 0) {
        return 0
    }
    if ratio >= Double(maxFrames) {
        return maxFrames
    }
    // ratio is in (0, maxFrames) here, so the conversion is exact after the ceiling.
    return Int(ceil(ratio))
}

/// The state the process lock guards.
///
/// The main thread writes it in setBuffer(), start() and the loop setters; the
/// audio thread reads and writes it in process().
struct BufferSourceGuarded {
    // If isLooping is false, then this node will be done playing and become inactive after it reaches the end of the
    // sample data in the buffer. If true, it will wrap around to the start of the buffer each time it reaches the end.
    var isLooping = false
    // Loop times in seconds.
    var loopStart = 0.0
    var loopEnd = 0.0

    // Granular playback.
    var isGrain = false
    var grainOffset = 0.0 // in seconds
    var grainDuration = 0.020 // in seconds; 20ms until start() sets it
    var wasGrainDurationGiven = false
    // Buffer samples consumed toward start()'s duration, including reverse playback.
    var sourceFramesElapsed = 0.0

    // Whether a non-null buffer was ever set: a second one is the AlreadySet exception.
    var wasBufferSet = false

    // A sample-frame index into the buffer representing the current playback position. Since it's floating-point, it
    // has sub-sample accuracy.
    var virtualReadIndex = 0.0
}

/// What AudioBufferSourceNode's main thread and audio thread share.
///
/// That is the guarded state under the process lock, and the C++ IO that holds the buffer and the channel spans.
/// `guarded` and `io` are private, so only this class and its LockedIO reach them; the IO's members that read
/// process-lock state are reached only through a LockedIO, which exists only inside the lock. The params are read on
/// the audio thread only, as the C++ read them.
final class AudioBufferSourceState {
    private let guarded = Mutex<BufferSourceGuarded>(BufferSourceGuarded())
    let detune: WebCore.AudioParam
    let playbackRate: WebCore.AudioParam
    private let io: WebCore.BufferSourceIO

    init(detune: WebCore.AudioParam, playbackRate: WebCore.AudioParam, io: WebCore.BufferSourceIO) {
        self.detune = detune
        self.playbackRate = playbackRate
        self.io = io
    }

    // The members of BufferSourceIO that read no process-lock state (atomics and constants), forwarded.
    func outputChannels() -> UInt32 { io.outputChannels() }
    func hasFinished() -> Bool { io.hasFinished() }
    func isPlayingOrScheduled() -> Bool { io.isPlayingOrScheduled() }
    func contextSampleRate() -> Double { io.contextSampleRate() }

    func withProcessLock<R: Sendable>(_ body: (inout BufferSourceGuarded, borrowing LockedIO) -> R) -> R {
        LockedIO.run(self, body)
    }

    func withProcessLockIfAvailable<R: Sendable>(_ body: (inout BufferSourceGuarded, borrowing LockedIO) -> R) -> R? {
        LockedIO.runIfAvailable(self, body)
    }

    /// The witness that the process lock is held.
    ///
    /// It is made only inside the Mutex's closure, by run and runIfAvailable, and lent to the caller's closure as a
    /// borrow that cannot be copied or kept past the call. Each U5 site below is one of its members, so each is inside
    /// the lock by construction.
    struct LockedIO: ~Copyable, ~Escapable {
        private let io: WebCore.BufferSourceIO

        @_lifetime(borrow io)
        private init(_ io: borrowing WebCore.BufferSourceIO) {
            self.io = copy io
        }

        fileprivate static func run<R: Sendable>(
            _ state: AudioBufferSourceState,
            _ body: (inout BufferSourceGuarded, borrowing LockedIO) -> R
        ) -> R {
            state.guarded.withLock { guarded in
                let lockedIO = LockedIO(state.io)
                return body(&guarded, lockedIO)
            }
        }

        fileprivate static func runIfAvailable<R: Sendable>(
            _ state: AudioBufferSourceState,
            _ body: (inout BufferSourceGuarded, borrowing LockedIO) -> R
        ) -> R? {
            state.guarded.withLockIfAvailable { guarded in
                let lockedIO = LockedIO(state.io)
                return body(&guarded, lockedIO)
            }
        }

        func hasBuffer() -> Bool { unsafe io.hasBuffer() } // U5(processLock): a LockedIO holds it
        func bufferLength() -> Int { unsafe io.bufferLength() } // U5(processLock): a LockedIO holds it
        func bufferSampleRate() -> Double { unsafe io.bufferSampleRate() } // U5(processLock): a LockedIO holds it
        func bufferDuration() -> Double { unsafe io.bufferDuration() } // U5(processLock): a LockedIO holds it
        func bufferChannels() -> UInt32 { unsafe io.bufferChannels() } // U5(processLock): a LockedIO holds it
        func bufferNoiseInjectionMultiplier() -> Float {
            unsafe io.bufferNoiseInjectionMultiplier() // U5(processLock): a LockedIO holds it
        }
        func update(_ framesToProcess: Int, _ outputBus: WebCore.AudioBus) -> WebCore.SchedulingResult {
            unsafe io.update(framesToProcess, outputBus) // U5(processLock): a LockedIO holds it
        }
        func finish() { unsafe io.finish() } // U5(processLock): a LockedIO holds it
        func setStartTime(_ when: Double) { unsafe io.setStartTime(when) } // U5(processLock): a LockedIO holds it
        func markScheduled() { unsafe io.markScheduled() } // U5(processLock): a LockedIO holds it
        fileprivate func bindDestination(_ bus: WebCore.AudioBus) {
            unsafe io.bindDestination(bus) // U5(processLock): a LockedIO holds it
        }
        fileprivate func unbindDestination() { unsafe io.unbindDestination() } // U5(processLock): a LockedIO holds it

        // The only way to bind the destination: the spans exist for the body's call and no longer, so no binding crosses
        // a lock region. The C++ keeps the bus alive while it is bound.
        func withDestination<R>(_ bus: WebCore.AudioBus, _ body: (borrowing LockedIO) -> R) -> R {
            bindDestination(bus)
            defer { unbindDestination() }
            return body(self)
        }

        // The C++ checks the channel and every index of the six accessors below, and of copySample().
        func sourceSample(_ channel: UInt32, _ index: Int) -> Float {
            unsafe io.sourceSample(channel, index) // U5(processLock): a LockedIO holds it
        }
        func writeDestination(_ channel: UInt32, _ index: Int, _ value: Float) {
            unsafe io.writeDestination(channel, index, value) // U5(processLock): a LockedIO holds it
        }
        func zeroDestination(_ channel: UInt32, _ index: Int, _ count: Int) { fillDestination(channel, index, count, 0) }
        func copyToDestination(_ channel: UInt32, _ writeIndex: Int, _ readIndex: Int, _ count: Int) {
            unsafe io.copyToDestination(channel, writeIndex, readIndex, count) // U5(processLock): a LockedIO holds it
        }
        func fillDestination(_ channel: UInt32, _ index: Int, _ count: Int, _ value: Float) {
            unsafe io.fillDestination(channel, index, count, value) // U5(processLock): a LockedIO holds it
        }
        func copySample(_ channel: UInt32, _ writeIndex: Int, _ readIndex: Int) {
            unsafe io.copySample(channel, writeIndex, readIndex) // U5(processLock): a LockedIO holds it
        }
        func writeInterpolated(
            _ channel: UInt32,
            _ writeIndex: Int,
            _ readIndex: UInt32,
            _ readIndex2: UInt32,
            _ interpolationFactor: Float
        ) {
            unsafe io.writeInterpolated(channel, writeIndex, readIndex, readIndex2, interpolationFactor) // U5(processLock): a LockedIO exists only inside the lock
        }
        func installBuffer() { unsafe io.installBuffer() } // U5(processLock): a LockedIO holds it
        // The C++ takes the graph lock, nested in the process lock, and asserts isGraphOwner.
        func updateOutputChannelCount() {
            unsafe io.updateOutputChannelCountUnderGraphLock() // U5(processLock): a LockedIO holds it
        }
        func acquireBufferContent() { unsafe io.acquireBufferContent() } // U5(processLock): a LockedIO holds it
    }
}

// Reflection would read the guarded state without the lock.
extension AudioBufferSourceState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

// MARK: The render

extension AudioBufferSourceState {
    // The instantaneous pitch rate (non-time preserving). It incorporates the base pitch rate, any sample-rate
    // conversion factor from the buffer, and the detune.
    fileprivate func totalPitchRate(_ io: borrowing LockedIO) -> Double {
        // Incorporate buffer's sample-rate versus AudioContext's sample-rate.
        // Normally it's not an issue because buffers are loaded at the AudioContext's sample-rate, but we can handle it in any case.
        var sampleRateFactor = 1.0
        if io.hasBuffer() {
            sampleRateFactor = io.bufferSampleRate() / contextSampleRate()
        }

        let basePitchRate = Double(playbackRate.finalValue())
        let detune = pow(2, Double(self.detune.finalValue() / 1200))

        var totalRate = sampleRateFactor * basePitchRate * detune

        totalRate = cxxClamp(totalRate, -maxRate, maxRate)

        let isTotalRateValid = totalRate.isFinite
        assert(isTotalRateValid)
        if !isTotalRateValid {
            totalRate = 1.0
        }

        return totalRate
    }

    // Clamps the grain parameters to the buffer and puts the playhead at the grain's offset.
    fileprivate func adjustGrainParameters(_ guarded: inout BufferSourceGuarded, _ io: borrowing LockedIO) {
        if !io.hasBuffer() {
            return
        }

        // Do sanity checking of grain parameters versus buffer size.
        let bufferDuration = io.bufferDuration()

        guarded.grainOffset = cxxMin(bufferDuration, guarded.grainOffset)

        if !guarded.wasGrainDurationGiven {
            guarded.grainDuration = bufferDuration - guarded.grainOffset
        } else {
            guarded.grainDuration = cxxMax(0.0, guarded.grainDuration)
        }

        // The playhead starts at offset, whatever the sign of the playback rate.
        // https://webaudio.github.io/web-audio-api/#playback-AudioBufferSourceNode
        // A whole-frame offset stays whole so that playback at |rate| == 1 is a straight copy of the
        // PCM data rather than a quality-degrading interpolation at a sub-sample position.
        guarded.virtualReadIndex = timeToFractionalSampleFrame(guarded.grainOffset, io.bufferSampleRate())
    }

    // Renders silence from frame `index` of the destination when not looping, and finishes. Returns true if we're
    // finished.
    private func renderSilenceAndFinishIfNotLooping(
        _ isLooping: Bool,
        _ io: borrowing LockedIO,
        _ index: UInt32,
        _ framesToProcess: Int
    ) -> Bool {
        if !isLooping {
            // If we're not looping, then stop playing when we get to the end.

            if framesToProcess > 0 {
                // We're not looping and we've reached the end of the sample data, but we still need to provide more output,
                // so generate silence for the remaining.
                for channel in 0..<outputChannels() {
                    io.zeroDestination(channel, Int(index), framesToProcess)
                }
            }

            if !hasFinished() {
                io.finish()
            }
            return true
        }
        return false
    }

    // Renders numberOfFrames frames from the buffer into the bound destination from destinationFrameOffset. Returns true
    // on success.
    private func renderFromBuffer(
        _ guarded: inout BufferSourceGuarded,
        _ io: borrowing LockedIO,
        _ bus: WebCore.AudioBus,
        _ destinationFrameOffset: UInt32,
        _ numberOfFrames: Int,
        _ startFrameOffset: Double
    ) -> Bool {
        // Basic sanity checking
        assert(io.hasBuffer())
        if !io.hasBuffer() {
            return false
        }

        let numberOfChannels = outputChannels()
        let busNumberOfChannels = bus.numberOfChannels()

        let channelCountGood = numberOfChannels != 0 && numberOfChannels == busNumberOfChannels
        assert(channelCountGood)
        if !channelCountGood {
            return false
        }

        // Sanity check destinationFrameOffset, numberOfFrames.
        let destinationLength = bus.length()

        let isLengthGood = destinationLength <= 4096 && numberOfFrames <= 4096
        assert(isLengthGood)
        if !isLengthGood {
            return false
        }

        let isOffsetGood =
            Int(destinationFrameOffset) <= destinationLength
            && Int(destinationFrameOffset) + numberOfFrames <= destinationLength
        assert(isOffsetGood)
        if !isOffsetGood {
            return false
        }

        // Potentially zero out initial frames leading up to the offset.
        if destinationFrameOffset != 0 {
            for channel in 0..<numberOfChannels {
                io.zeroDestination(channel, 0, Int(destinationFrameOffset))
            }
        }

        // Offset the pointers to the correct offset frame.
        var writeIndex = destinationFrameOffset

        let bufferLength = io.bufferLength()
        let bufferSampleRate = io.bufferSampleRate()
        let pitchRate = totalPitchRate(io)
        let reverse = pitchRate < 0

        if bufferLength == 0 {
            return false
        }

        // Avoid converting from time to sample-frames twice by computing
        // the grain end time first before computing the sample frame.
        // When looping, the loop points bound the playhead. The grain duration must
        // not clamp maxFrame here; otherwise a loopStart past the grain end collapses
        // the loop range. Clamp to the buffer length before narrowing: a huge duration
        // does not fit in an unsigned frame index. Both are size_t in the C++, so they are compared unsigned:
        // timeToSampleFrame's largest value is -1 as an Int.
        var maxFrame = bufferLength
        if guarded.isGrain && !guarded.isLooping {
            let grainEndFrame = WebCore.AudioUtilities.timeToSampleFrame(
                guarded.grainOffset + guarded.grainDuration,
                bufferSampleRate,
                .Nearest
            )
            maxFrame = Int(bitPattern: cxxMin(UInt(bitPattern: grainEndFrame), UInt(bitPattern: bufferLength)))
        }

        // Defaults to the entire buffer, which is also the fallback when the loop points below do not
        // describe a usable range.
        var virtualMaxFrame = Double(maxFrame)
        var virtualMinFrame = 0.0
        var virtualDeltaFrames = Double(maxFrame)

        // Compute the effective loop points by clamping both endpoints into the buffer, then falling
        // back to looping the entire buffer unless what is left is a range of positive length. Clamping
        // before validating keeps an out-of-range endpoint from producing an inverted range.
        // https://webaudio.github.io/web-audio-api/#playback-AudioBufferSourceNode
        if guarded.isLooping {
            let bufferDuration = io.bufferDuration()
            let loopStart = cxxClamp(guarded.loopStart, 0.0, bufferDuration)
            let loopEnd = guarded.loopEnd <= 0 ? 0 : cxxMin(guarded.loopEnd, bufferDuration)

            if loopStart < loopEnd {
                virtualMinFrame = loopStart * bufferSampleRate
                virtualMaxFrame = cxxMin(loopEnd * bufferSampleRate, virtualMaxFrame)
                virtualDeltaFrames = virtualMaxFrame - virtualMinFrame
            }
        }

        if !reverse {
            if guarded.virtualReadIndex >= virtualMaxFrame {
                // Early exit to avoid going past the end of the source buffer.
                if !guarded.isLooping {
                    return false
                }

                // Wrap back to the beginning of the loop.
                guarded.virtualReadIndex = virtualMinFrame
            }
        } else if guarded.isLooping && guarded.virtualReadIndex < virtualMinFrame {
            // https://webaudio.github.io/web-audio-api/#playback-AudioBufferSourceNode
            // For a negative playback rate, only an offset before the loop start is clamped, to the
            // loop start. An offset past the loop end is left alone so playback descends into the loop.
            guarded.virtualReadIndex = virtualMinFrame
        }

        // Sanity check that our playback rate isn't larger than the loop size.
        if abs(pitchRate) > virtualDeltaFrames {
            return false
        }

        // Get local copy.
        var virtualReadIndex = guarded.virtualReadIndex

        // At most 4096, checked above, as the C++'s int.
        var framesToProcess = Int32(numberOfFrames)

        // Adjust the read index by the startFrameOffset (compensated by the pitch rate) because
        // we always start output on a frame boundary with interpolation if necessary.
        if startFrameOffset < 0 && pitchRate != 0 {
            let skippedFrames = abs(startFrameOffset * pitchRate)
            virtualReadIndex += reverse ? -skippedFrames : skippedFrames
        }

        // With a negative playback rate the playhead can start at or past the end of the buffer, since
        // offset is only clamped to [0, duration]. Those frames are outside the buffer and so are
        // silent; playback picks up once the playhead descends into the buffer.
        // https://webaudio.github.io/web-audio-api/#playback-AudioBufferSourceNode
        if reverse {
            while framesToProcess > 0 && virtualReadIndex >= Double(bufferLength) {
                for channel in 0..<numberOfChannels {
                    io.writeDestination(channel, Int(writeIndex), 0)
                }
                writeIndex &+= 1 // As the C++'s unsigned; at most 4096 here.
                framesToProcess -= 1
                virtualReadIndex += pitchRate
            }
        }

        let needsInterpolation =
            virtualReadIndex != floor(virtualReadIndex)
            || virtualDeltaFrames != floor(virtualDeltaFrames)
            || virtualMaxFrame != floor(virtualMaxFrame)
            || virtualMinFrame != floor(virtualMinFrame)

        // Render loop - reading from the source buffer to the destination using linear interpolation.

        // Optimize for the very common case of playing back with pitchRate == 1.
        // We can avoid the linear interpolation.
        if pitchRate == 1 && !needsInterpolation {
            var readIndex = saturatingUInt32(virtualReadIndex)
            let deltaFrames = saturatingUInt32(virtualDeltaFrames)
            let maxFrame = saturatingUInt32(virtualMaxFrame)
            while framesToProcess > 0 {
                // The C++ subtracts as size_t and narrows to int: the low 32 bits of the difference.
                let framesToEnd = Int32(bitPattern: maxFrame &- readIndex)
                var framesThisTime = cxxMin(framesToProcess, framesToEnd)
                framesThisTime = cxxMax(0, framesThisTime)

                for channel in 0..<numberOfChannels {
                    io.copyToDestination(channel, Int(writeIndex), Int(readIndex), Int(framesThisTime))
                }

                // The C++'s unsigned arithmetic; framesThisTime is not negative.
                writeIndex &+= UInt32(bitPattern: framesThisTime)
                readIndex &+= UInt32(bitPattern: framesThisTime)
                framesToProcess -= framesThisTime

                // Wrap-around.
                if readIndex >= maxFrame {
                    readIndex &-= deltaFrames
                    if renderSilenceAndFinishIfNotLooping(guarded.isLooping, io, writeIndex, Int(framesToProcess)) {
                        break
                    }
                }
            }
            virtualReadIndex = Double(readIndex)
        } else if pitchRate == -1 && !needsInterpolation {
            var readIndex = saturatingInt32(virtualReadIndex)
            let deltaFrames = saturatingInt32(virtualDeltaFrames)
            // The C++ narrows the size_t length to int, and its int arithmetic is taken to wrap.
            readIndex = cxxMin(readIndex, Int32(truncatingIfNeeded: bufferLength) &- 1)

            let minFrame = saturatingInt32(virtualMinFrame) &- 1
            while framesToProcess > 0 {
                let framesToEnd = readIndex &- minFrame
                var framesThisTime = cxxMin(framesToProcess, framesToEnd)
                framesThisTime = cxxMax(0, framesThisTime)

                while framesThisTime > 0 {
                    framesThisTime -= 1
                    for channel in 0..<numberOfChannels {
                        // A negative readIndex arrives as a huge size_t and traps, as the C++'s index did.
                        io.copySample(channel, Int(writeIndex), Int(readIndex))
                    }

                    writeIndex &+= 1 // As the C++'s unsigned; at most 4096 here.
                    readIndex &-= 1
                    framesToProcess -= 1
                }

                // Wrap-around.
                if readIndex <= minFrame {
                    readIndex &+= deltaFrames
                    if renderSilenceAndFinishIfNotLooping(guarded.isLooping, io, writeIndex, Int(framesToProcess)) {
                        break
                    }
                }
            }
            virtualReadIndex = Double(readIndex)
        } else if pitchRate == 0 {
            var readIndex = saturatingUInt32(virtualReadIndex)
            let deltaFrames = saturatingInt32(virtualDeltaFrames)
            let maxFrame = saturatingUInt32(virtualMaxFrame)

            // The C++'s unsigned -= int: deltaFrames converted to unsigned, wrapping.
            if readIndex >= maxFrame {
                readIndex &-= UInt32(bitPattern: deltaFrames)
            }

            if Int(readIndex) >= bufferLength {
                return false
            }

            for channel in 0..<numberOfChannels {
                let sample = io.sourceSample(channel, Int(readIndex))
                io.fillDestination(channel, Int(writeIndex), Int(framesToProcess), sample)
            }

            virtualReadIndex = Double(readIndex)
        } else if reverse {
            let maxFrame = saturatingUInt32(virtualMaxFrame)
            let minFrame = saturatingUInt32(floor(virtualMinFrame))

            while framesToProcess != 0 {
                framesToProcess -= 1
                let readIndex = saturatingUInt32(floor(virtualReadIndex))
                let interpolationFactor = Float(virtualReadIndex - Double(readIndex))

                var readIndex2 = readIndex &+ 1 // As the C++'s unsigned.
                if readIndex2 >= maxFrame {
                    readIndex2 = guarded.isLooping ? minFrame : readIndex
                }

                // Final sanity check on buffer access.
                // FIXME: as an optimization, try to get rid of this inner-loop check and
                // put assertions and guards before the loop.
                if Int(readIndex) >= bufferLength || Int(readIndex2) >= bufferLength {
                    break
                }

                // Linear interpolation.
                for channel in 0..<numberOfChannels {
                    io.writeInterpolated(channel, Int(writeIndex), readIndex, readIndex2, interpolationFactor)
                }

                writeIndex &+= 1 // As the C++'s unsigned; at most 4096 here.

                virtualReadIndex += pitchRate

                // Wrap-around, retaining sub-sample position since virtualReadIndex is floating-point.
                if virtualReadIndex < virtualMinFrame {
                    virtualReadIndex += virtualDeltaFrames
                    if renderSilenceAndFinishIfNotLooping(guarded.isLooping, io, writeIndex, Int(framesToProcess)) {
                        break
                    }
                }
            }
        } else {
            while framesToProcess != 0 {
                framesToProcess -= 1
                let readIndex = saturatingUInt32(virtualReadIndex)
                let interpolationFactor = Float(virtualReadIndex - Double(readIndex))

                // For linear interpolation we need the next sample-frame too.
                var readIndex2 = readIndex &+ 1 // As the C++'s unsigned.
                if Int(readIndex2) >= bufferLength {
                    if guarded.isLooping {
                        // Make sure to wrap around at the end of the buffer.
                        readIndex2 = saturatingUInt32(virtualReadIndex + 1 - virtualDeltaFrames)
                    } else {
                        readIndex2 = readIndex
                    }
                }

                // Final sanity check on buffer access.
                // FIXME: as an optimization, try to get rid of this inner-loop check and put assertions and guards before the loop.
                if Int(readIndex) >= bufferLength || Int(readIndex2) >= bufferLength {
                    break
                }

                // Linear interpolation.
                for channel in 0..<numberOfChannels {
                    io.writeInterpolated(channel, Int(writeIndex), readIndex, readIndex2, interpolationFactor)
                }
                writeIndex &+= 1 // As the C++'s unsigned; at most 4096 here.

                virtualReadIndex += pitchRate

                // Wrap-around, retaining sub-sample position since virtualReadIndex is floating-point.
                if virtualReadIndex >= virtualMaxFrame {
                    virtualReadIndex -= virtualDeltaFrames
                    if renderSilenceAndFinishIfNotLooping(guarded.isLooping, io, writeIndex, Int(framesToProcess)) {
                        break
                    }
                }
            }
        }

        bus.clearSilentFlag()

        guarded.virtualReadIndex = virtualReadIndex

        return true
    }

    // AudioBufferSourceNode::process()'s body inside the process lock.
    fileprivate func process(
        _ guarded: inout BufferSourceGuarded,
        _ io: borrowing LockedIO,
        _ outputBus: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        if !io.hasBuffer() {
            outputBus.zero()
            // The playback algorithm sets stop to the current time when buffer is null,
            // so a source started without a buffer ends instead of staying silent until
            // the context does. Scheduled or playing is the C++'s "not unscheduled and not finished".
            if isPlayingOrScheduled() {
                io.finish()
            }
            return
        }

        // After calling setBuffer() with a buffer having a different number of channels, there can in rare cases be a slight delay
        // before the output bus is updated to the new number of channels because of use of tryLocks() in the context's updating system.
        // In this case, if the buffer has just been changed and we're not quite ready yet, then just output silence.
        if outputChannels() != io.bufferChannels() {
            outputBus.zero()
            return
        }

        let scheduling = io.update(framesToProcess, outputBus)
        let quantumFrameOffset = scheduling.quantumFrameOffset
        let bufferFramesToProcess = scheduling.nonSilentFramesToProcess
        let startFrameOffset = scheduling.startFrameOffset

        if bufferFramesToProcess == 0 {
            outputBus.zero()
            return
        }

        io.withDestination(outputBus) { io in
            var framesToRender = bufferFramesToProcess
            var grainStopsPlayback = false
            var pitch = 0.0
            if guarded.wasGrainDurationGiven {
                pitch = totalPitchRate(io)
                let budget = guarded.grainDuration * io.bufferSampleRate()
                framesToRender = framesBeforeSourceBudget(guarded.sourceFramesElapsed, budget, pitch, bufferFramesToProcess)
                grainStopsPlayback = framesToRender < bufferFramesToProcess
            }

            if framesToRender != 0 {
                // The C++ passed the size_t offset as an unsigned.
                let destinationFrameOffset = UInt32(truncatingIfNeeded: quantumFrameOffset)
                if !renderFromBuffer(&guarded, io, outputBus, destinationFrameOffset, framesToRender, startFrameOffset) {
                    outputBus.zero()
                    return
                }
                // Contracted as Clang contracts the C++'s +=.
                guarded.sourceFramesElapsed = guarded.sourceFramesElapsed.addingContractedProduct(Double(framesToRender), abs(pitch))
                outputBus.clearSilentFlag()
            }

            if !grainStopsPlayback {
                return
            }

            let zeroStart = quantumFrameOffset + framesToRender
            let framesToZero = bufferFramesToProcess - framesToRender
            for channel in 0..<outputBus.numberOfChannels() {
                io.zeroDestination(channel, zeroStart, framesToZero)
            }
            if !hasFinished() {
                io.finish()
            }
        }
    }
}

// MARK: The node's entries

/// The handle the node holds in AudioDSPSwiftState<AudioBufferSourceKernel>: no Swift class crosses the boundary.
@_expose(Cxx)
public struct AudioBufferSourceKernel {
    fileprivate let state: AudioBufferSourceState
}

/// An AudioBufferSourceNode's kernel, over its params and its IO, with no buffer.
@_expose(Cxx)
public func makeAudioBufferSourceKernel(
    _ detune: WebCore.AudioParam,
    _ playbackRate: WebCore.AudioParam,
    _ io: WebCore.BufferSourceIO
) -> AudioBufferSourceKernel {
    AudioBufferSourceKernel(state: AudioBufferSourceState(detune: detune, playbackRate: playbackRate, io: io))
}

/// AudioBufferSourceNode::process(), after its C++ forwarder's initialized check and the GC lock: the buffer in the
/// frames the schedule leaves non-silent, and silence when the process lock is busy (the buffer is being changed).
@_expose(Cxx)
public func audioBufferSourceProcess(_ kernel: borrowing AudioBufferSourceKernel, _ outputBus: WebCore.AudioBus, _ framesToProcess: Int) {
    let state = kernel.state
    // The audio thread can't block on this lock.
    let rendered: Void? = state.withProcessLockIfAvailable { guarded, io in
        state.process(&guarded, io, outputBus, framesToProcess)
    }
    if rendered == nil {
        // We must be in the middle of changing buffers and were already outputting silence anyway.
        outputBus.zero()
    }
}

/// AudioBufferSourceNode::setBufferForBindings(), on the main thread, after its C++ forwarder staged the buffer: false is
/// the AlreadySet exception, which the forwarder raises with its message.
@_expose(Cxx)
public func audioBufferSourceSetBuffer(_ kernel: borrowing AudioBufferSourceKernel, _ hasBuffer: Bool) -> Bool {
    let state = kernel.state
    return state.withProcessLock { guarded, io in
        if hasBuffer && guarded.wasBufferSet {
            return false
        }

        if hasBuffer {
            guarded.wasBufferSet = true
        }

        // The staged buffer and its channels, or none.
        io.installBuffer()
        guarded.virtualReadIndex = 0

        io.updateOutputChannelCount()

        // In case the buffer gets set after playback has started, we need to clamp the grain parameters now.
        if guarded.isGrain {
            state.adjustGrainParameters(&guarded, io)
        }

        io.acquireBufferContent()

        return true
    }
}

/// AudioBufferSourceNode::startLater(), on the main thread, after its C++ forwarder's checks and
/// sourceNodeWillBeginPlayback.
@_expose(Cxx)
public func audioBufferSourceStartPlaying(
    _ kernel: borrowing AudioBufferSourceKernel,
    _ when: Double,
    _ grainOffset: Double,
    _ wasGrainDurationGiven: Bool,
    _ grainDuration: Double
) {
    let state = kernel.state
    state.withProcessLock { guarded, io in
        guarded.isGrain = true
        guarded.grainOffset = grainOffset
        guarded.grainDuration = grainDuration
        guarded.wasGrainDurationGiven = wasGrainDurationGiven
        guarded.sourceFramesElapsed = 0

        // If 0 is passed in for |when| or if the value is less than currentTime, then the sound will start playing immediately.
        io.setStartTime(when)

        state.adjustGrainParameters(&guarded, io)

        io.acquireBufferContent()
        io.markScheduled()

        // The node is now playing, so the output takes the buffer's channel count.
        io.updateOutputChannelCount()
    }
}

/// The loop setters, on the main thread: the node's copies of the loop state, under the process lock for the render.
@_expose(Cxx)
public func audioBufferSourceSetLoop(_ kernel: borrowing AudioBufferSourceKernel, _ isLooping: Bool, _ loopStart: Double, _ loopEnd: Double)
{
    kernel.state.withProcessLock { guarded, _ in
        guarded.isLooping = isLooping
        guarded.loopStart = loopStart
        guarded.loopEnd = loopEnd
    }
}

/// AudioBufferSourceNode::noiseInjectionMultiplier(): the buffer's, raised for each loop of it.
@_expose(Cxx)
public func audioBufferSourceNoiseInjectionMultiplier(_ kernel: borrowing AudioBufferSourceKernel) -> Float {
    kernel.state.withProcessLock { guarded, io in
        if !io.hasBuffer() {
            return 0
        }

        var multiplier = io.bufferNoiseInjectionMultiplier()
        if guarded.isLooping && guarded.loopStart < guarded.loopEnd {
            let loopCount = io.bufferDuration() / (guarded.loopEnd - guarded.loopStart)
            // The C++'s float *= double: the product in double, then narrowed.
            multiplier = Float(Double(multiplier) * cxxMax(1.0, noiseMultiplierPerLoop * loopCount))
        }
        return multiplier
    }
}

extension WebCore.AudioBufferSourceNode {
    /// AudioBufferSourceNode::propagatesSilence(): when the node is no longer playing.
    ///
    /// A playing source with a null
    /// buffer must still be processed so it can finish.
    @cxx
    @implementation
    public override func propagatesSilence() -> Bool {
        assert(context().isAudioThread())
        return !isPlayingOrScheduled() || hasFinished()
    }
}
