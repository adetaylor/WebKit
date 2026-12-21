// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2015 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1.  Redistributions of source code must retain the above copyright
//     notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
// 3.  Neither the name of Apple Inc. ("Apple") nor the names of
//     its contributors may be used to endorse or promote products derived
//     from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import Dispatch
internal import Foundation
internal import Synchronization

private let reverbInputBufferSize = 8 * 16384

// We only process the leading portion of the impulse response in the real-time thread.  We don't exceed this length.
// It turns out then, that the background thread has about 278msec of scheduling slop.
// Empirically, this has been found to be a good compromise between giving enough time for scheduling slop,
// while still minimizing the amount of processing done in the primary (high-priority) thread.
// This was found to be a good value on macOS, and may work well on other platforms as well, assuming
// the very rough scheduling latencies are similar on these time-scales.  Of course, this code may need to be
// tuned for individual platforms if this assumption is found to be incorrect.
private let reverbRealtimeFrameLimit = 8192 + 4096 // ~278msec @ 44.1KHz

private let reverbMinFFTSize = 128
// But don't exceed this size in the real-time thread (if we're doing background processing).
private let reverbMaxRealtimeFFTSize = 2048

// The ReverbConvolverStages need to process in amounts which evenly divide half the FFT size
private let reverbBackgroundSliceSize = reverbMinFFTSize / 2

// MARK: - ReverbInputBuffer

// ReverbInputBuffer is used to buffer input samples for deferred processing by the background threads.
struct ReverbInputBuffer {
    private var buffer: [Float]
    private(set) var writeIndex = 0

    init(length: Int) {
        buffer = [Float](repeating: 0, count: length)
    }

    // The realtime audio thread keeps writing samples here.
    // The assumption is that the buffer's length is evenly divisible by source.count (for nearly all cases this will be fine).
    // FIXME: remove source.count restriction...
    mutating func write(_ source: Span<Float>) {
        let bufferLength = buffer.count
        let isCopySafe = writeIndex + source.count <= bufferLength
        guard isCopySafe else {
            assertionFailure()
            return
        }

        var destination = buffer.mutableSpan
        copySpan(from: source, at: 0, to: &destination, at: writeIndex, count: source.count)

        writeIndex += source.count
        assert(writeIndex <= bufferLength)

        if writeIndex >= bufferLength {
            writeIndex = 0
        }
    }

    // The individual background threads read here (and hope that they can keep up with the buffer writing).
    // Returns the next readIndex to read from...
    // The assumption is that the buffer's length is evenly divisible by numberOfFrames.
    // FIXME: remove numberOfFrames restriction...
    func read(from readIndex: Int, _ numberOfFrames: Int, into destination: inout MutableSpan<Float>) -> Int {
        let bufferLength = buffer.count
        let source = buffer.span
        let isPointerGood = readIndex >= 0 && readIndex + numberOfFrames <= bufferLength
        guard isPointerGood else {
            assertionFailure()
            // Should never happen in practice but read from the start of buffer (avoid crash)
            copySpan(from: source, at: 0, to: &destination, at: 0, count: numberOfFrames)
            return 0
        }

        copySpan(from: source, at: readIndex, to: &destination, at: 0, count: numberOfFrames)

        // Update readIndex
        return (readIndex + numberOfFrames) % bufferLength
    }

    /// Copies the frames other wrote from start up to its write index, and takes its write index.
    mutating func copyWrittenFrames(of other: borrowing ReverbInputBuffer, from start: Int) {
        let source = other.buffer.span
        var destination = buffer.mutableSpan
        let end = other.writeIndex
        if start <= end {
            copySpan(from: source, at: start, to: &destination, at: start, count: end - start)
        } else {
            copySpan(from: source, at: start, to: &destination, at: start, count: source.count - start)
            copySpan(from: source, at: 0, to: &destination, at: 0, count: end)
        }
        writeIndex = end
    }

    mutating func reset() {
        var destination = buffer.mutableSpan
        destination.update(repeating: 0)
        writeIndex = 0
    }
}

// MARK: - ReverbAccumulationBuffer

// ReverbAccumulationBuffer is a circular delay buffer with one client reading from it and multiple clients
// writing/accumulating to it at different delay offsets from the read position.  The read operation will zero the memory
// just read from the buffer, so it will be ready for accumulation the next time around.
struct ReverbAccumulationBuffer {
    private var buffer: [Float]
    private var readIndex = 0

    init(length: Int) {
        buffer = [Float](repeating: 0, count: length)
    }

    var count: Int { buffer.count }

    // This will read from, then clear-out numberOfFrames
    mutating func readAndClear(_ destination: inout MutableSpan<Float>, _ numberOfFrames: Int) {
        let bufferLength = buffer.count
        let isCopySafe = readIndex <= bufferLength && numberOfFrames <= bufferLength
        guard isCopySafe else {
            assertionFailure()
            return
        }

        let framesAvailable = bufferLength - readIndex
        let numberOfFrames1 = min(numberOfFrames, framesAvailable)
        let numberOfFrames2 = numberOfFrames - numberOfFrames1

        var source = buffer.mutableSpan
        copySpan(from: source.span, at: readIndex, to: &destination, at: 0, count: numberOfFrames1)
        zeroSpan(&source, at: readIndex, count: numberOfFrames1)

        // Handle wrap-around if necessary
        copySpan(from: source.span, at: 0, to: &destination, at: numberOfFrames1, count: numberOfFrames2)
        zeroSpan(&source, at: 0, count: numberOfFrames2)

        readIndex = (readIndex + numberOfFrames) % bufferLength
    }

    /// readIndex advanced by numberOfFrames, wrapping.
    func advanced(_ readIndex: Int, by numberOfFrames: Int) -> Int {
        (readIndex + numberOfFrames) % buffer.count
    }

    // Each ReverbConvolverStage will accumulate its output at the appropriate delay from the read position.
    // The caller advances its readIndex with advanced(_:by:), since each ReverbConvolverStage may be running in
    // a different thread than the realtime thread calling readAndClear() and maintaining readIndex
    // Returns the writeIndex where the accumulation took place
    mutating func accumulate(
        _ source: Span<Float>,
        frames numberOfFrames: Int,
        from readIndex: Int,
        delay delayFrames: Int
    ) -> Int {
        let bufferLength = buffer.count

        let writeIndex = (readIndex + delayFrames) % bufferLength

        let framesAvailable = bufferLength - writeIndex
        let numberOfFrames1 = min(numberOfFrames, framesAvailable)
        let numberOfFrames2 = numberOfFrames - numberOfFrames1

        let isSafe = writeIndex <= bufferLength && numberOfFrames1 + writeIndex <= bufferLength && numberOfFrames2 <= bufferLength
        guard isSafe else {
            assertionFailure()
            return 0
        }

        var destination = buffer.mutableSpan
        VectorMathPlatform.add(
            source.extracting(0..<numberOfFrames1),
            numberOfFrames1,
            nil,
            numberOfFrames1,
            &destination,
            outputOffset: writeIndex
        )

        // Handle wrap-around if necessary
        if numberOfFrames2 > 0 {
            VectorMathPlatform.add(source.extracting(numberOfFrames1..<numberOfFrames), numberOfFrames2, nil, numberOfFrames2, &destination)
        }

        return writeIndex
    }

    /// Adds other's count frames from start, wrapping, into the same frames here, and zeroes them in other.
    mutating func take(from other: inout ReverbAccumulationBuffer, start: Int, count: Int) {
        let bufferLength = buffer.count
        precondition(other.buffer.count == bufferLength && count <= bufferLength)
        if count == 0 { return }
        precondition(start >= 0 && start < bufferLength)
        let count1 = min(count, bufferLength - start)
        let count2 = count - count1
        var destination = buffer.mutableSpan
        do {
            let source = other.buffer.span
            VectorMathPlatform.add(nil, count1, source.extracting(start..<start + count1), count1, &destination, outputOffset: start)
            if count2 > 0 {
                VectorMathPlatform.add(nil, count2, source.extracting(0..<count2), count2, &destination)
            }
        }
        var source = other.buffer.mutableSpan
        zeroSpan(&source, at: start, count: count1)
        zeroSpan(&source, at: 0, count: count2)
    }

    mutating func reset() {
        var destination = buffer.mutableSpan
        destination.update(repeating: 0)
        readIndex = 0
    }
}

// MARK: - ReverbConvolverStage

// A ReverbConvolverStage represents the convolution associated with a sub-section of a large impulse response.
// It incorporates a delay line to account for the offset of the sub-section within the larger impulse response.
struct ReverbConvolverStage {
    private struct FFTStage {
        var kernel: FFTFrame
        var convolver: FFTConvolver

        mutating func process(_ source: Span<Float>, _ destination: inout MutableSpan<Float>) {
            convolver.process(kernel, source, &destination)
        }
    }

    private struct DirectStage {
        var kernel: [Float]
        var convolver: DirectConvolver

        mutating func process(_ source: Span<Float>, _ destination: inout MutableSpan<Float>) {
            convolver.process(kernel.span, source, &destination)
        }
    }

    /// What convolve leaves for accumulate: the frames it took, and whether it ran the convolver.
    struct Convolution {
        enum Outcome {
            case preDelayed
            case convolved
        }

        let numberOfFrames: Int
        let outcome: Outcome
    }

    /// How the stage convolves: by FFT, or directly for the leading segment.
    private enum Convolver {
        case fft(FFTStage)
        case direct(DirectStage)

        mutating func process(_ source: Span<Float>, _ destination: inout MutableSpan<Float>) {
            // The payload moves out and back in, so its arrays stay uniquely referenced.
            switch consume self {
            case .fft(var stage):
                stage.process(source, &destination)
                self = .fft(stage)
            case .direct(var stage):
                stage.process(source, &destination)
                self = .direct(stage)
            }
        }

        mutating func reset() {
            switch consume self {
            case .fft(var stage):
                stage.convolver.reset()
                self = .fft(stage)
            case .direct(var stage):
                stage.convolver.reset()
                self = .direct(stage)
            }
        }
    }

    private var convolver: Convolver
    private var preDelayBuffer: [Float]
    private var temporaryBuffer: [Float]
    private var accumulationReadIndex = 0
    private(set) var inputReadIndex = 0
    private let preDelayLength: Int
    private let postDelayLength: Int
    private var preReadWriteIndex = 0
    private var framesProcessed = 0

    // renderPhase is useful to know so that we can manipulate the pre versus post delay so that stages will perform
    // their heavy work (FFT processing) on different slices to balance the load in a real-time thread.
    init(
        impulseResponse: Span<Float>,
        reverbTotalLatency: Int,
        stageOffset: Int,
        stageLength: Int,
        fftSize: Int,
        renderPhase: Int,
        renderSliceSize: Int,
        scale: Float,
        directMode: Bool
    ) {
        temporaryBuffer = [Float](repeating: 0, count: renderSliceSize)

        if !directMode {
            var kernel = FFTFrame(fftSize: fftSize)
            kernel.doPaddedFFT(impulseResponse.extracting(stageOffset..<stageOffset + stageLength))
            // Account for the normalization (if any) of the convolver. By linearity,
            // we can scale the FFT by the factor instead of the input. We do it this
            // way so we don't need to create a temporary for the scaled result before
            // computing the FFT.
            if scale != 1 {
                kernel.scaleFFT(scale)
            }
            convolver = .fft(FFTStage(kernel: kernel, convolver: FFTConvolver(fftSize: fftSize)))
        } else {
            assert(stageOffset == 0)
            assert(stageLength <= fftSize / 2)

            var kernel = [Float](repeating: 0, count: fftSize / 2)
            var kernelSpan = kernel.mutableSpan
            copySpan(from: impulseResponse, at: 0, to: &kernelSpan, at: 0, count: stageLength)
            // Account for the normalization (if any) of the convolver node.
            if scale != 1 {
                VectorMathPlatform.multiplyByScalar(nil, stageLength, scale, &kernelSpan)
            }
            convolver = .direct(DirectStage(kernel: kernel, convolver: DirectConvolver(inputBlockSize: renderSliceSize)))
        }

        // The convolution stage at offset stageOffset needs to have a corresponding delay to cancel out the offset.
        var totalDelay = stageOffset + reverbTotalLatency

        // But, the FFT convolution itself incurs fftSize / 2 latency, so subtract this out...
        let halfSize = fftSize / 2
        if !directMode {
            assert(totalDelay >= halfSize)
            if totalDelay >= halfSize {
                totalDelay -= halfSize
            }
        }

        // We divide up the total delay, into pre and post delay sections so that we can schedule at exactly the moment when the FFT will happen.
        // This is coordinated with the other stages, so they don't all do their FFTs at the same time...
        let maxPreDelayLength = min(halfSize, totalDelay)
        var preDelayLength = totalDelay > 0 ? renderPhase % maxPreDelayLength : 0
        if preDelayLength > totalDelay {
            preDelayLength = 0
        }
        self.preDelayLength = preDelayLength

        postDelayLength = totalDelay - preDelayLength

        let delayBufferSize = max(preDelayLength, fftSize, renderSliceSize)
        preDelayBuffer = [Float](repeating: 0, count: delayBufferSize)
    }

    // WARNING: source.count must be such that it evenly divides the delay buffer size (stage_offset).
    mutating func process(_ source: Span<Float>, _ accumulationBuffer: inout ReverbAccumulationBuffer) {
        guard let convolution = convolve(source) else {
            return
        }
        _ = accumulate(convolution, &accumulationBuffer)
    }

    /// The next numberOfFrames frames of input, into destination, for a background stage.
    mutating func readInput(_ input: borrowing ReverbInputBuffer, _ numberOfFrames: Int, into destination: inout MutableSpan<Float>) {
        inputReadIndex = input.read(from: inputReadIndex, numberOfFrames, into: &destination)
    }

    /// Runs the convolver and the pre-delay for source; accumulate adds the result to the accumulation buffer.
    mutating func convolve(_ source: Span<Float>) -> Convolution? {
        // Deal with pre-delay stream : note special handling of zero delay.

        let isTemporaryBufferSafe: Bool
        if preDelayLength > 0 {
            // Handles both the read case (call to process() ) and the write case (the copy below)
            let isPreDelaySafe = preReadWriteIndex + source.count <= preDelayBuffer.count
            guard isPreDelaySafe else {
                assertionFailure()
                return nil
            }

            isTemporaryBufferSafe = source.count <= temporaryBuffer.count
        } else {
            // Zero delay
            isTemporaryBufferSafe = source.count <= preDelayBuffer.count
        }

        guard isTemporaryBufferSafe else {
            assertionFailure()
            return nil
        }

        // For the first preDelayLength frames don't process the convolver, instead simply buffer in the pre-delay.
        let outcome: Convolution.Outcome = framesProcessed >= preDelayLength ? .convolved : .preDelayed
        if outcome == .convolved {
            // Now, run the convolution (into the delay buffer).
            // An expensive FFT will happen every fftSize / 2 frames.
            if preDelayLength > 0 {
                let preDelayedSource = preDelayBuffer.span.extracting(preReadWriteIndex..<preReadWriteIndex + source.count)
                var temporary = temporaryBuffer.mutableSpan
                convolver.process(preDelayedSource, &temporary)
            } else {
                // We process in-place here...
                var temporary = preDelayBuffer.mutableSpan
                convolver.process(source, &temporary)
            }
        }

        // Finally copy input to pre-delay.
        if preDelayLength > 0 {
            var preDelayedDestination = preDelayBuffer.mutableSpan
            copySpan(from: source, at: 0, to: &preDelayedDestination, at: preReadWriteIndex, count: source.count)
            preReadWriteIndex += source.count

            assert(preReadWriteIndex <= preDelayLength)
            if preReadWriteIndex >= preDelayLength {
                preReadWriteIndex = 0
            }
        }

        framesProcessed += source.count

        return Convolution(numberOfFrames: source.count, outcome: outcome)
    }

    /// Accumulates what convolve left into accumulationBuffer, and returns the index it wrote from, or nil when it
    /// wrote nothing.
    mutating func accumulate(_ convolution: Convolution, _ accumulationBuffer: inout ReverbAccumulationBuffer) -> Int? {
        let readIndex = accumulationReadIndex
        accumulationReadIndex = accumulationBuffer.advanced(readIndex, by: convolution.numberOfFrames)
        if convolution.outcome == .preDelayed {
            // But while buffering the pre-delay, we still need to update our index.
            return nil
        }

        // Now accumulate into reverb's accumulation buffer.
        if preDelayLength > 0 {
            return accumulationBuffer.accumulate(
                temporaryBuffer.span,
                frames: convolution.numberOfFrames,
                from: readIndex,
                delay: postDelayLength
            )
        }
        return accumulationBuffer.accumulate(
            preDelayBuffer.span,
            frames: convolution.numberOfFrames,
            from: readIndex,
            delay: postDelayLength
        )
    }

    mutating func reset() {
        convolver.reset()
        var preDelay = preDelayBuffer.mutableSpan
        preDelay.update(repeating: 0)
        accumulationReadIndex = 0
        inputReadIndex = 0
        framesProcessed = 0
    }
}

// MARK: - ReverbConvolver

struct ReverbConvolver {
    private var stages: [ReverbConvolverStage]
    private var accumulationBuffer: ReverbAccumulationBuffer
    private var background: ReverbBackground?

    // maxFFTSize can be adjusted (from say 2048 to 32768) depending on how much precision is necessary.
    // For certain tweaky de-convolving applications the phase errors add up quickly and lead to non-sensical results with
    // larger FFT sizes and single-precision floats.  In these cases 2048 is a good size.
    // If not doing multi-threaded convolution, then should not go > 8192.
    init(
        impulseResponse response: Span<Float>,
        renderSliceSize: Int,
        maxFFTSize: Int,
        convolverRenderPhase: Int,
        useBackgroundThreads: Bool,
        scale: Float
    ) {
        accumulationBuffer = ReverbAccumulationBuffer(length: response.count + renderSliceSize)

        // First stage will have this size - successive stages will double in size each time until we hit maxFFTSize.
        let minFFTSize = reverbMinFFTSize

        // If we are using background threads then don't exceed this FFT size for the
        // stages which run in the real-time thread.  This avoids having only one or two
        // large stages (size 16384 or so) at the end which take a lot of time every several
        // processing slices.  This way we amortize the cost over more processing slices.
        let maxRealtimeFFTSize = reverbMaxRealtimeFFTSize

        // For the moment, a good way to know if we have real-time constraint is to check if we're using background threads.
        // Otherwise, assume we're being run from a command-line tool.
        let hasRealtimeConstraint = useBackgroundThreads

        let totalResponseLength = response.count

        // The total latency is zero because the direct-convolution is used in the leading portion.
        let reverbTotalLatency = 0

        var stages: [ReverbConvolverStage] = []
        var backgroundStages: [ReverbConvolverStage] = []
        var stageOffset = 0
        var stageIndex = 0
        var fftSize = minFFTSize
        while stageOffset < totalResponseLength {
            var stageSize = fftSize / 2

            // For the last stage, it's possible that stageOffset is such that we're straddling the end
            // of the impulse response buffer (if we use stageSize), so reduce the last stage's length...
            if stageSize + stageOffset > totalResponseLength {
                stageSize = totalResponseLength - stageOffset
            }

            // This "staggers" the time when each FFT happens so they don't all happen at the same time
            let renderPhase = convolverRenderPhase + stageIndex * renderSliceSize

            let useDirectConvolver = stageOffset == 0

            let stage = ReverbConvolverStage(
                impulseResponse: response,
                reverbTotalLatency: reverbTotalLatency,
                stageOffset: stageOffset,
                stageLength: stageSize,
                fftSize: fftSize,
                renderPhase: renderPhase,
                renderSliceSize: renderSliceSize,
                scale: scale,
                directMode: useDirectConvolver
            )

            let isBackgroundStage = useBackgroundThreads && stageOffset > reverbRealtimeFrameLimit
            if isBackgroundStage {
                backgroundStages.append(stage)
            } else {
                stages.append(stage)
            }

            stageOffset += stageSize
            stageIndex += 1

            if !useDirectConvolver {
                // Figure out next FFT size
                fftSize *= 2
            }

            if hasRealtimeConstraint && !isBackgroundStage && fftSize > maxRealtimeFFTSize {
                fftSize = maxRealtimeFFTSize
            }
            if fftSize > maxFFTSize {
                fftSize = maxFFTSize
            }
        }
        self.stages = stages

        // Start up background thread
        // FIXME: would be better to up the thread priority here.  It doesn't need to be real-time, but higher than the default...
        if useBackgroundThreads && !backgroundStages.isEmpty {
            background = ReverbBackground(stages: backgroundStages, accumulationLength: accumulationBuffer.count)
        }
    }

    mutating func process(_ source: Span<Float>, into destination: inout MutableSpan<Float>, frames framesToProcess: Int) {
        let isSafe = source.count >= framesToProcess && destination.count >= framesToProcess
        guard isSafe else {
            assertionFailure()
            return
        }

        let source = source.extracting(0..<framesToProcess)

        // Feed input buffer (read by all threads)
        background?.write(source)

        // Accumulate contributions from each stage
        for i in stages.indices {
            stages[i].process(source, &accumulationBuffer)
        }

        // Take the background stages' contributions, if their lock is free.
        let exchanged = background?.exchange(&accumulationBuffer) ?? false

        // Finally read from accumulation buffer
        accumulationBuffer.readAndClear(&destination, framesToProcess)

        // Now that we've buffered more input, wake up our background thread.
        if exchanged {
            background?.wake()
        }
    }

    mutating func reset() {
        for i in stages.indices {
            stages[i].reset()
        }

        background?.reset()

        accumulationBuffer.reset()
    }

    var latencyFrames: Int { 0 }
}

// MARK: - The background thread

/// What the background thread shares with the audio thread.
///
/// The thread captures this, not the convolver.
private final class ReverbBackgroundState: Sendable {
    /// The frames a background stage accumulated since the audio thread last took them.
    struct PendingFrames {
        var start = 0
        var count = 0
    }

    struct Shared {
        /// The background stages, until the thread takes them.
        var stages: [ReverbConvolverStage]
        /// The input the background stages read, as far as the audio thread published it.
        var input: ReverbInputBuffer
        /// What the background stages accumulate, until the audio thread takes it.
        var accumulationBuffer: ReverbAccumulationBuffer
        var pendingFrames: [PendingFrames]
        /// Counts the audio thread's resets: the thread resets its stages when it changes.
        var resetCount = 0
    }

    let shared: Mutex<Shared>
    let moreInputBuffered = Atomic<Bool>(false)
    let wantsToExit = Atomic<Bool>(false)
    let wakeSemaphore = DispatchSemaphore(value: 0)
    let exitedSemaphore = DispatchSemaphore(value: 0)

    init(stages: [ReverbConvolverStage], accumulationLength: Int) {
        shared = Mutex(
            Shared(
                stages: stages,
                input: ReverbInputBuffer(length: reverbInputBufferSize),
                accumulationBuffer: ReverbAccumulationBuffer(length: accumulationLength),
                pendingFrames: [PendingFrames](repeating: PendingFrames(), count: stages.count)
            )
        )
    }
}

// Reflection would read the shared state without the lock.
extension ReverbBackgroundState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The background thread's handle: started on creation, stopped and joined by its last owner's release.
private final class ReverbBackgroundThread: Sendable {
    let state: ReverbBackgroundState

    init(stages: [ReverbConvolverStage], accumulationLength: Int) {
        state = ReverbBackgroundState(stages: stages, accumulationLength: accumulationLength)
        let thread = Thread { [state] in
            ReverbBackground.run(state)
        }
        thread.name = "convolution background thread"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// Waits for the background thread to stop.
    deinit {
        state.wantsToExit.store(true, ordering: .sequentiallyConsistent)

        // Wake up thread so it can return
        state.wakeSemaphore.signal()
        state.exitedSemaphore.wait()
    }
}

/// The background thread and the audio thread's side of it: the input as the audio thread writes it, and how much of
/// it the thread has.
private struct ReverbBackground {
    private let thread: ReverbBackgroundThread
    private var state: ReverbBackgroundState { thread.state }
    // One or more background threads read from this input buffer which is fed from the realtime thread.
    private var inputBuffer = ReverbInputBuffer(length: reverbInputBufferSize)
    private var publishedIndex = 0
    private var resetPending = false

    init(stages: [ReverbConvolverStage], accumulationLength: Int) {
        thread = ReverbBackgroundThread(stages: stages, accumulationLength: accumulationLength)
    }

    mutating func write(_ source: Span<Float>) {
        inputBuffer.write(source)
    }

    /// Publishes the input written since the last exchange, and takes the background stages' accumulated frames into
    /// accumulationBuffer, when the lock is free: false when it isn't.
    ///
    /// The audio thread doesn't wait for the lock: it is a disaster for the lock to be contended (causes audio
    /// glitching). It's OK if we fail from time to time, since we'll get to it the next time we're called. We're called
    /// repeatedly and frequently (around every 3ms). The background thread is processing well into the future and has a
    /// considerable amount of leeway here...
    mutating func exchange(_ accumulationBuffer: inout ReverbAccumulationBuffer) -> Bool {
        let exchanged: Void? = state.shared.withLockIfAvailable { shared in
            if resetPending {
                shared.input.reset()
                shared.accumulationBuffer.reset()
                for i in shared.pendingFrames.indices {
                    shared.pendingFrames[i] = ReverbBackgroundState.PendingFrames()
                }
                shared.resetCount &+= 1
                resetPending = false
            }

            shared.input.copyWrittenFrames(of: inputBuffer, from: publishedIndex)

            for i in shared.pendingFrames.indices where shared.pendingFrames[i].count > 0 {
                accumulationBuffer.take(
                    from: &shared.accumulationBuffer,
                    start: shared.pendingFrames[i].start,
                    count: shared.pendingFrames[i].count
                )
                shared.pendingFrames[i].count = 0
            }
        }
        guard exchanged != nil else {
            return false
        }
        publishedIndex = inputBuffer.writeIndex
        return true
    }

    /// Wakes the thread, without blocking.
    func wake() {
        if !state.moreInputBuffered.exchange(true, ordering: .sequentiallyConsistent) {
            state.wakeSemaphore.signal()
        }
    }

    /// The audio thread's reset: the next exchange resets the shared state, and the thread then resets its stages.
    mutating func reset() {
        inputBuffer.reset()
        publishedIndex = 0
        resetPending = true
    }

    fileprivate static func run(_ state: ReverbBackgroundState) {
        var stages = state.shared.withLock { Swift.exchange(&$0.stages, with: []) }
        var slice = [Float](repeating: 0, count: reverbBackgroundSliceSize)
        var resetCount = 0

        while !state.wantsToExit.load(ordering: .sequentiallyConsistent) {
            // Wait for realtime thread to give us more input
            state.wakeSemaphore.wait()
            state.moreInputBuffered.store(false, ordering: .sequentiallyConsistent)
            if state.wantsToExit.load(ordering: .sequentiallyConsistent) {
                break
            }

            let (writeIndex, currentResetCount) = state.shared.withLock { shared in
                (shared.input.writeIndex, shared.resetCount)
            }
            if currentResetCount != resetCount {
                for i in stages.indices {
                    stages[i].reset()
                }
                resetCount = currentResetCount
            }

            // Process all of the stages until their read indices reach the input buffer's write index
            processing: while stages[0].inputReadIndex != writeIndex { // FIXME: do better to detect buffer overrun...
                // Accumulate contributions from each stage
                for i in stages.indices {
                    // Copy only this stage's slice under the lock.
                    let readResetCount = state.shared.withLock { shared in
                        if shared.resetCount == resetCount {
                            var destination = slice.mutableSpan
                            stages[i].readInput(shared.input, reverbBackgroundSliceSize, into: &destination)
                        }
                        return shared.resetCount
                    }
                    if readResetCount != resetCount {
                        break processing
                    }

                    let convolution = stages[i].convolve(slice.span)

                    let accumulateResetCount = state.shared.withLock { shared in
                        if shared.resetCount == resetCount, let convolution,
                            let writeIndex = stages[i].accumulate(convolution, &shared.accumulationBuffer)
                        {
                            let bufferLength = shared.accumulationBuffer.count
                            if shared.pendingFrames[i].count == 0 {
                                shared.pendingFrames[i].start = writeIndex
                            }
                            shared.pendingFrames[i].count = min(shared.pendingFrames[i].count + convolution.numberOfFrames, bufferLength)
                        }
                        return shared.resetCount
                    }
                    if accumulateResetCount != resetCount {
                        break processing
                    }
                }
            }
        }

        state.exitedSemaphore.signal()
    }
}
