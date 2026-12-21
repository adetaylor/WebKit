// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.AudioBus
internal import wtf
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// MARK: Channel views

extension WebCore.AudioBus {
    /// Calls body with the samples of one channel, read only.
    ///
    /// Off the rendering thread, the bus is one this thread owns until it hands it over (an impulse response, a loaded
    /// HRTF response).
    func withChannel<R>(_ channel: Int, _ body: (Span<Float>) -> R) -> R {
        withChannelSpan(channel, body)
    }

    /// Calls body with one channel of this bus and one channel of destination, for rendering into destination.
    func withChannel<R>(
        _ channel: Int,
        writingTo destination: WebCore.AudioBus,
        channel destinationChannel: Int,
        _ body: (Span<Float>, inout MutableSpan<Float>) -> R
    ) -> R {
        precondition(!isSameBus(destination))
        return withChannelSpan(channel) { source in
            destination.lendForWriting {
                destination.withMutableChannelSpan(destinationChannel) { body(source, &$0) }
            }
        }
    }

    /// Calls body with the left and right channels of this bus (both the mono channel when it has one) and of
    /// destination, which has two channels, for rendering into destination.
    func withStereoChannels<R>(
        writingTo destination: WebCore.AudioBus,
        _ body: (Span<Float>, Span<Float>, inout MutableSpan<Float>, inout MutableSpan<Float>) -> R
    ) -> R {
        precondition(!isSameBus(destination) && destination.numberOfChannels() == 2)
        let rightChannel = numberOfChannels() > 1 ? 1 : 0
        return withChannelSpan(0) { sourceLeft in
            withChannelSpan(rightChannel) { sourceRight in
                destination.lendForWriting {
                    destination.withMutableChannelSpan(0) { destinationLeft in
                        destination.withMutableChannelSpan(1) { body(sourceLeft, sourceRight, &destinationLeft, &$0) }
                    }
                }
            }
        }
    }

    /// Calls body for channels 0..<channels in order, as a processor renders the first `frames` of one bus into another.
    ///
    /// Body gets this bus's channel, its first `frames` samples, and the same channel of destination, written, which
    /// holds at least `frames` samples. When destination is this bus, the source is nil and body renders the channel in
    /// place, as the C++'s inputUnlessOutput did.
    func forEachChannel(
        _ channels: Int,
        frames: Int,
        processingInto destination: WebCore.AudioBus,
        _ body: (Int, Span<Float>?, inout MutableSpan<Float>) -> Void
    ) {
        forEachChannel(0..<channels, frames: frames, processingInto: destination, body)
    }

    /// As above for the given channels only, with the lends held for the call alone.
    func forEachChannel(
        _ channels: Range<Int>,
        frames: Int,
        processingInto destination: WebCore.AudioBus,
        _ body: (Int, Span<Float>?, inout MutableSpan<Float>) -> Void
    ) {
        if isSameBus(destination) {
            lendForWriting {
                for channel in channels {
                    withMutableChannelSpan(channel) { output in
                        precondition(frames >= 0 && frames <= output.count)
                        body(channel, nil, &output)
                    }
                }
            }
            return
        }
        destination.withLendsFor(sourceBus: self) {
            for channel in channels {
                withLentChannel(channel) { source in
                    destination.withMutableChannelSpan(channel) { output in
                        precondition(frames <= output.count)
                        body(channel, source.extracting(0..<frames), &output)
                    }
                }
            }
        }
    }

    // A bus lends any number of read-only views, or the views of one call that writes it, never both. The writing
    // members of AudioBus trap while it lends either. A bus several threads read lends its views to code in this file
    // that cannot write it, uncounted (withSharedChannel).
    private func lendForWriting<R>(_ body: () -> R) -> R {
        precondition(!m_isLentForWriting && m_lentReaders == 0)
        m_isLentForWriting = true
        defer { m_isLentForWriting = false }
        return body()
    }

    private func withChannelSpan<R>(_ channel: Int, _ body: (Span<Float>) -> R) -> R {
        withReadLend { withLentChannel(channel, body) }
    }

    // One read lend for the body: the bus is not lent for writing, and counts one reader for the whole call. The
    // views of withLentChannel are valid only inside it.
    @inline(always)
    private func withReadLend<R>(_ body: () -> R) -> R {
        precondition(!m_isLentForWriting)
        m_lentReaders += 1
        defer { m_lentReaders -= 1 }
        return body()
    }

    // One lend each for the call of a bus summing or copying another's channels: this bus for writing, the source
    // for reading, which also checks that they are not the same bus.
    @inline(always)
    private func withLendsFor<R>(sourceBus: WebCore.AudioBus, _ body: () -> R) -> R {
        precondition(!isSameBus(sourceBus))
        return lendForWriting { sourceBus.withReadLend(body) }
    }

    // A channel of this bus, read, inside the call's read lend.
    @inline(always)
    private func withLentChannel<R>(_ channel: Int, _ body: (Span<Float>) -> R) -> R {
        precondition(m_lentReaders > 0)
        return withViewOfChannel(channel, body)
    }

    // A channel of a bus that other threads may be reading at the same time, read without counting a lend, since a
    // count is a write: the cached HRTF responses, which every database loader copies from. The body is code in this
    // file that writes only another bus, lent for writing, so no writer of this one runs while the view lives.
    @inline(always)
    private func withSharedChannel<R>(_ channel: Int, _ body: (Span<Float>) -> R) -> R {
        precondition(!m_isLentForWriting)
        return withViewOfChannel(channel, body)
    }

    // The left and right channels of this bus, read, inside the call's read lend.
    @inline(always)
    private func withLentChannels<R>(_ first: Int, _ second: Int, _ body: (Span<Float>, Span<Float>) -> R) -> R {
        withLentChannel(first) { firstSamples in
            withLentChannel(second) { body(firstSamples, $0) }
        }
    }

    // The length of a channel read by the call that lends this bus for writing, before it makes the channel's write
    // view: the read view ends here, so no two views of the channel exist at once.
    @inline(always)
    private func lentChannelLength(_ channel: Int) -> Int {
        precondition(m_isLentForWriting)
        return withViewOfChannel(channel) { $0.count }
    }

    // Only for a caller inside a lend of this bus: a read lend, a shared view, or the write lend before the channel's
    // write view.
    @inline(always)
    private func withViewOfChannel<R>(_ channel: Int, _ body: (Span<Float>) -> R) -> R {
        // The caller holds the bus for the call and the channel index is checked. While the bus lends this view, no
        // view writes it and its writing members trap, or, for a shared view, its body cannot reach them. Its writers
        // on other threads are a contract: the rendering thread is the only writer of the buses it renders, and a bus
        // off that thread is written only by the thread that owns it, except an impulse response over an AudioBuffer's
        // arrays, which a ScriptProcessorNode's rendering can write while the main thread reads it. That changes only
        // the sample values read.
        let samples = unsafe Span<Float>(_unsafeCxxSpan: channelSpan(UInt32(channel)))
        return body(samples)
    }

    private func withMutableChannelSpan<R>(_ channel: Int, _ body: (inout MutableSpan<Float>) -> R) -> R {
        precondition(m_isLentForWriting)
        // The caller holds the bus for the call, the channel index is checked, and the bus is lent for writing, so no
        // other view of it exists and its writing members trap. The views of one lend are of different channels. The
        // rendering thread is the only reader and writer of the destination it renders into, a contract.
        var samples = unsafe MutableSpan<Float>(_unsafeCxxSpan: mutableChannelSpan(UInt32(channel)))
        return body(&samples)
    }

    /// Calls body with the samples of one channel, for writing: the bus is lent for writing for the call.
    func withWritableChannel<R>(_ channel: Int, _ body: (inout MutableSpan<Float>) -> R) -> R {
        lendForWriting { withMutableChannelSpan(channel, body) }
    }

    // Two channels of this bus, written, inside the call's write lend.
    @inline(always)
    private func withMutableChannelSpans<R>(
        _ first: Int,
        _ second: Int,
        _ body: (inout MutableSpan<Float>, inout MutableSpan<Float>) -> R
    ) -> R {
        precondition(first != second)
        return withMutableChannelSpan(first) { firstSamples in
            withMutableChannelSpan(second) { body(&firstSamples, &$0) }
        }
    }

    private func channelLength(_ channel: Int) -> Int {
        withChannelSpan(channel) { $0.count }
    }

    private func checkNoViewIsLent() {
        precondition(m_lentReaders == 0 && !m_isLentForWriting)
    }
}

// MARK: Writers

private func multiplyThenAdd(
    _ source: Span<Float>,
    _ scalar: Float,
    _ destination: inout MutableSpan<Float>,
    _ frames: Int
) {
    VectorMathPlatform.multiplyByScalarThenAddToOutput(source.extracting(0..<frames), frames, scalar, &destination)
}

private func addFrames(_ source: Span<Float>, _ destination: inout MutableSpan<Float>, _ frames: Int) {
    VectorMathPlatform.add(source.extracting(0..<frames), frames, nil, frames, &destination)
}

private func resampleChannel(
    _ channel: UInt32,
    of source: WebCore.AudioBus,
    into destination: WebCore.AudioBus,
    _ sampleRateRatio: Double
) {
    // Safety: the caller holds both buses and a new destination; the channel is below both counts; the spans end here.
    unsafe sincResamplerProcessBuffer(
        source.channelSpan(channel),
        destination.mutableChannelSpan(channel),
        sampleRateRatio
    )
}

extension WebCore.AudioBus {
    @cxx
    @implementation
    func zero() {
        for i in 0..<Int(numberOfChannels()) {
            zeroChannel(UInt32(i))
        }
    }

    // Reduces the number of frames available without changing the allocated memory size.
    @cxx
    @implementation
    func setLength(_ newLength: Int) {
        precondition(UInt(bitPattern: newLength) <= UInt(bitPattern: m_length))
        if newLength == m_length {
            return
        }
        for i in 0..<numberOfChannels() {
            setChannelLength(i, newLength)
        }
        m_length = newLength
    }

    // The index of the channel of the given type in the canonical layout, or -1 when this bus has none: any other layout,
    // or a type its channel count does not have. Only the canonical layouts of one, two, four, five and six channels exist.
    @cxx
    @implementation
    func channelIndexByType(_ channelType: UInt32) -> Int32 {
        // For now we only support canonical channel layouts...
        if m_layout != Int32(Self.LayoutCanonical) {
            return -1
        }

        let left = UInt32(Self.ChannelLeft)
        let right = UInt32(Self.ChannelRight)
        let center = UInt32(Self.ChannelCenter)
        let lfe = UInt32(Self.ChannelLFE)
        let surroundLeft = UInt32(Self.ChannelSurroundLeft)
        let surroundRight = UInt32(Self.ChannelSurroundRight)

        switch numberOfChannels() {
        case 1: // mono
            return channelType == UInt32(Self.ChannelMono) || channelType == left ? 0 : -1
        case 2: // stereo
            switch channelType {
            case left: return 0
            case right: return 1
            default: return -1
            }
        case 4: // quad
            switch channelType {
            case left: return 0
            case right: return 1
            case surroundLeft: return 2
            case surroundRight: return 3
            default: return -1
            }
        case 5: // 5.0
            switch channelType {
            case left: return 0
            case right: return 1
            case center: return 2
            case surroundLeft: return 3
            case surroundRight: return 4
            default: return -1
            }
        case 6: // 5.1
            switch channelType {
            case left: return 0
            case right: return 1
            case center: return 2
            case lfe: return 3
            case surroundLeft: return 4
            case surroundRight: return 5
            default: return -1
            }
        default:
            assertionFailure()
            return -1
        }
    }

    // Returns true if the channel count and frame-size match.
    @cxx
    @implementation
    func topologyMatches(_ bus: borrowing WebCore.AudioBus) -> Bool {
        // Make sure source bus has enough frames.
        numberOfChannels() == bus.numberOfChannels() && length() <= bus.length()
    }

    // Returns true if the silent bit is set on all channels.
    @cxx
    @implementation
    func isSilent() -> Bool {
        (0..<numberOfChannels()).allSatisfy { channelIsSilent($0) }
    }

    // Clears the silent flag on all channels, which a write view of each channel does.
    @cxx
    @implementation
    func clearSilentFlag() {
        for i in 0..<Int(numberOfChannels()) {
            withWritableChannel(i) { _ in }
        }
    }

    @cxx
    @implementation
    func maxAbsValue() -> Float {
        var max: Float = 0
        for i in 0..<Int(numberOfChannels()) {
            let value = channelIsSilent(UInt32(i)) ? 0 : withChannel(i) { VectorMathPlatform.maximumMagnitude($0, 0) }
            if max < value {
                max = value
            }
        }
        return max
    }

    @cxx
    @implementation
    func normalize() {
        checkNoViewIsLent()
        let max = maxAbsValue()
        if max != 0 {
            scale(1 / max)
        }
    }

    @cxx
    @implementation
    func scale(_ scale: Float) {
        checkNoViewIsLent()
        for i in 0..<Int(numberOfChannels()) {
            if channelIsSilent(UInt32(i)) {
                continue
            }
            let frames = channelLength(i)
            withWritableChannel(i) { VectorMathPlatform.multiplyByScalar(nil, frames, scale, &$0) }
        }
    }

    @cxx
    @implementation
    func copyFromRange(_ sourceBus: borrowing WebCore.AudioBus, _ startFrame: UInt32, _ endFrame: UInt32) {
        checkNoViewIsLent()
        if !topologyMatches(sourceBus) {
            assertionFailure()
            zero()
            return
        }

        let numberOfSourceFrames = sourceBus.length()
        let isRangeSafe = startFrame < endFrame && Int(endFrame) <= numberOfSourceFrames
        guard isRangeSafe else {
            assertionFailure()
            zero()
            return
        }

        for i in 0..<Int(numberOfChannels()) {
            copyChannelRange(i, from: sourceBus, Int(startFrame), Int(endFrame))
        }
    }

    /// Copies sourceBus into this bus, mixing its channels by channelInterpretation.
    ///
    /// Public: AudioBus.h exports it (WEBCORE_EXPORT) to WebKit.
    @cxx
    @implementation
    public func copyFrom(
        _ sourceBus: borrowing WebCore.AudioBus,
        _ channelInterpretation: WebCore.ChannelInterpretation
    ) {
        if isSameBus(sourceBus) {
            return
        }
        checkNoViewIsLent()

        // Copying bus is equivalent to zeroing and then summing.
        zero()
        sumFrom(sourceBus, channelInterpretation)
    }

    @cxx
    @implementation
    func sumFrom(_ sourceBus: borrowing WebCore.AudioBus, _ channelInterpretation: WebCore.ChannelInterpretation) {
        if isSameBus(sourceBus) {
            return
        }
        checkNoViewIsLent()

        let numberOfSourceChannels = Int(sourceBus.numberOfChannels())
        let numberOfDestinationChannels = Int(numberOfChannels())

        if numberOfDestinationChannels == numberOfSourceChannels {
            sumEqualChannels(sourceBus)
        } else if channelInterpretation == .Speakers {
            if numberOfSourceChannels < numberOfDestinationChannels {
                speakersSumFromByUpMixing(sourceBus)
            } else {
                speakersSumFromByDownMixing(sourceBus)
            }
        } else if channelInterpretation == .Discrete {
            discreteSumFrom(sourceBus)
        } else {
            assertionFailure()
        }
    }

    private func speakersSumFromByUpMixing(_ sourceBus: WebCore.AudioBus) {
        let numberOfSourceChannels = sourceBus.numberOfChannels()
        let numberOfDestinationChannels = numberOfChannels()

        withLendsFor(sourceBus: sourceBus) {
            if (numberOfSourceChannels == 1 && numberOfDestinationChannels == 2)
                || (numberOfSourceChannels == 1 && numberOfDestinationChannels == 4)
            {
                // Handle mono -> stereo case (summing mono channel into both left and right).
                sumChannelLent(0, from: sourceBus, channel: 0)
                sumChannelLent(1, from: sourceBus, channel: 0)
            } else if numberOfSourceChannels == 1 && numberOfDestinationChannels == 6 {
                // Handle mono -> 5.1 case, sum mono channel into center.
                sumChannelLent(2, from: sourceBus, channel: 0)
            } else if (numberOfSourceChannels == 2 && numberOfDestinationChannels == 4)
                || (numberOfSourceChannels == 2 && numberOfDestinationChannels == 6)
            {
                // Up-mixing: 2 -> 4, 2 -> 5.1
                sumChannelLent(0, from: sourceBus, channel: 0)
                sumChannelLent(1, from: sourceBus, channel: 1)
            } else if numberOfSourceChannels == 4 && numberOfDestinationChannels == 6 {
                // Up-mixing: 4 -> 5.1
                sumChannelLent(0, from: sourceBus, channel: 0)
                sumChannelLent(1, from: sourceBus, channel: 1)
                sumChannelLent(4, from: sourceBus, channel: 2)
                sumChannelLent(5, from: sourceBus, channel: 3)
            } else {
                // Fallback for unknown combinations.
                discreteSumLent(sourceBus)
            }
        }
    }

    // Channels by speaker: stereo L 0, R 1; quad L 0, R 1, SL 2, SR 3; 5.1 L 0, R 1, C 2, LFE 3, SL 4, SR 5.
    private func speakersSumFromByDownMixing(_ sourceBus: WebCore.AudioBus) {
        let numberOfSourceChannels = sourceBus.numberOfChannels()
        let numberOfDestinationChannels = numberOfChannels()
        let frames = length()
        let scaleSqrtHalf = Float(0.5).squareRoot()

        withLendsFor(sourceBus: sourceBus) {
            if numberOfSourceChannels == 2 && numberOfDestinationChannels == 1 {
                // Handle stereo -> mono case. output += 0.5 * (input.L + input.R).
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    withMutableChannelSpan(0) { destination in
                        multiplyThenAdd(sourceL, 0.5, &destination, frames)
                        multiplyThenAdd(sourceR, 0.5, &destination, frames)
                    }
                }
            } else if numberOfSourceChannels == 4 && numberOfDestinationChannels == 1 {
                // Down-mixing: 4 -> 1
                // output = 0.25 * (input.L + input.R + input.SL + input.SR)
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    sourceBus.withLentChannels(2, 3) { sourceSL, sourceSR in
                        withMutableChannelSpan(0) { destination in
                            multiplyThenAdd(sourceL, 0.25, &destination, frames)
                            multiplyThenAdd(sourceR, 0.25, &destination, frames)
                            multiplyThenAdd(sourceSL, 0.25, &destination, frames)
                            multiplyThenAdd(sourceSR, 0.25, &destination, frames)
                        }
                    }
                }
            } else if numberOfSourceChannels == 6 && numberOfDestinationChannels == 1 {
                // Down-mixing: 5.1 -> 1
                // output = sqrt(1/2) * (input.L + input.R) + input.C + 0.5 * (input.SL + input.SR)
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    sourceBus.withLentChannel(2) { sourceC in
                        sourceBus.withLentChannels(4, 5) { sourceSL, sourceSR in
                            withMutableChannelSpan(0) { destination in
                                multiplyThenAdd(sourceL, scaleSqrtHalf, &destination, frames)
                                multiplyThenAdd(sourceR, scaleSqrtHalf, &destination, frames)
                                addFrames(sourceC, &destination, frames)
                                multiplyThenAdd(sourceSL, 0.5, &destination, frames)
                                multiplyThenAdd(sourceSR, 0.5, &destination, frames)
                            }
                        }
                    }
                }
            } else if numberOfSourceChannels == 4 && numberOfDestinationChannels == 2 {
                // Down-mixing: 4 -> 2
                // output.L = 0.5 * (input.L + input.SL)
                // output.R = 0.5 * (input.R + input.SR)
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    sourceBus.withLentChannels(2, 3) { sourceSL, sourceSR in
                        withMutableChannelSpans(0, 1) { destinationL, destinationR in
                            multiplyThenAdd(sourceL, 0.5, &destinationL, frames)
                            multiplyThenAdd(sourceSL, 0.5, &destinationL, frames)
                            multiplyThenAdd(sourceR, 0.5, &destinationR, frames)
                            multiplyThenAdd(sourceSR, 0.5, &destinationR, frames)
                        }
                    }
                }
            } else if numberOfSourceChannels == 6 && numberOfDestinationChannels == 2 {
                // Down-mixing: 5.1 -> 2
                // output.L = input.L + sqrt(1/2) * (input.C + input.SL)
                // output.R = input.R + sqrt(1/2) * (input.C + input.SR)
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    sourceBus.withLentChannel(2) { sourceC in
                        sourceBus.withLentChannels(4, 5) { sourceSL, sourceSR in
                            withMutableChannelSpans(0, 1) { destinationL, destinationR in
                                addFrames(sourceL, &destinationL, frames)
                                multiplyThenAdd(sourceC, scaleSqrtHalf, &destinationL, frames)
                                multiplyThenAdd(sourceSL, scaleSqrtHalf, &destinationL, frames)
                                addFrames(sourceR, &destinationR, frames)
                                multiplyThenAdd(sourceC, scaleSqrtHalf, &destinationR, frames)
                                multiplyThenAdd(sourceSR, scaleSqrtHalf, &destinationR, frames)
                            }
                        }
                    }
                }
            } else if numberOfSourceChannels == 6 && numberOfDestinationChannels == 4 {
                // Down-mixing: 5.1 -> 4
                // output.L = input.L + sqrt(1/2) * input.C
                // output.R = input.R + sqrt(1/2) * input.C
                // output.SL = input.SL
                // output.SR = input.SR
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    sourceBus.withLentChannel(2) { sourceC in
                        withMutableChannelSpans(0, 1) { destinationL, destinationR in
                            addFrames(sourceL, &destinationL, frames)
                            multiplyThenAdd(sourceC, scaleSqrtHalf, &destinationL, frames)
                            addFrames(sourceR, &destinationR, frames)
                            multiplyThenAdd(sourceC, scaleSqrtHalf, &destinationR, frames)
                        }
                    }
                }
                sumChannelLent(2, from: sourceBus, channel: 4)
                sumChannelLent(3, from: sourceBus, channel: 5)
            } else {
                // Fallback for unknown combinations.
                discreteSumLent(sourceBus)
            }
        }
    }

    private func discreteSumFrom(_ sourceBus: WebCore.AudioBus) {
        withLendsFor(sourceBus: sourceBus) { discreteSumLent(sourceBus) }
    }

    // discreteSumFrom within the call's lends.
    @inline(always)
    private func discreteSumLent(_ sourceBus: WebCore.AudioBus) {
        let numberOfSourceChannels = Int(sourceBus.numberOfChannels())
        let numberOfDestinationChannels = Int(numberOfChannels())

        if numberOfDestinationChannels < numberOfSourceChannels {
            // Down-mix by summing channels and dropping the remaining.
            for i in 0..<numberOfDestinationChannels {
                sumChannelLent(i, from: sourceBus, channel: i)
            }
        } else if numberOfDestinationChannels > numberOfSourceChannels {
            // Up-mix by summing as many channels as we have.
            for i in 0..<numberOfSourceChannels {
                sumChannelLent(i, from: sourceBus, channel: i)
            }
        }
    }

    @cxx
    @implementation
    func copyWithGainFrom(_ sourceBus: borrowing WebCore.AudioBus, _ gain: Float) {
        checkNoViewIsLent()
        if !topologyMatches(sourceBus) {
            assertionFailure()
            zero()
            return
        }

        if sourceBus.isSilent() {
            zero()
            return
        }

        let isCopyingInPlace = isSameBus(sourceBus)

        // If it is copying from the same bus and no need to change gain, just return.
        if isCopyingInPlace && gain == 1 {
            return
        }

        let framesToProcess = length()

        if isCopyingInPlace {
            lendForWriting {
                for channel in 0..<Int(numberOfChannels()) {
                    withMutableChannelSpan(channel) { samples in
                        if gain == 0 {
                            zeroSpan(&samples, at: 0, count: framesToProcess)
                        } else {
                            VectorMathPlatform.multiplyByScalar(nil, framesToProcess, gain, &samples)
                        }
                    }
                }
            }
            return
        }

        copyChannelsWithGain(sourceBus, gain, framesToProcess)
    }

    // The channels of another bus into this one's, one write lend and one read lend for the call.
    private func copyChannelsWithGain(_ sourceBus: WebCore.AudioBus, _ gain: Float, _ framesToProcess: Int) {
        withLendsFor(sourceBus: sourceBus) {
            for channel in 0..<Int(numberOfChannels()) {
                sourceBus.withLentChannel(channel) { source in
                    withMutableChannelSpan(channel) { destination in
                        // Handle gains of 0 and 1 (exactly) specially.
                        if gain == 1 {
                            copySpan(from: source, at: 0, to: &destination, at: 0, count: framesToProcess)
                        } else if gain == 0 {
                            zeroSpan(&destination, at: 0, count: framesToProcess)
                        } else {
                            let source = source.extracting(0..<framesToProcess)
                            VectorMathPlatform.multiplyByScalar(source, framesToProcess, gain, &destination)
                        }
                    }
                }
            }
        }
    }

    /// Copies the first frames of sourceBus into this bus, each sample times the gain of its frame.
    ///
    /// The source has this bus's channels or one, which every channel then reads. It may be this bus, which a single
    /// write lend multiplies in place. This is the Span form of AudioBus::copyWithSampleAccurateGainValuesFrom(), which
    /// takes a std::span<float>; the rendering thread's Swift callers use this one.
    func copyWithSampleAccurateGainValuesFrom(_ sourceBus: WebCore.AudioBus, gains: Span<Float>, _ frames: Int) {
        checkNoViewIsLent()

        // Make sure we're processing from the same type of bus.
        // We *are* able to process from mono -> stereo
        if sourceBus.numberOfChannels() != 1 && !topologyMatches(sourceBus) {
            assertionFailure()
            return
        }

        if frames == 0 || frames > sourceBus.length() {
            assertionFailure()
            return
        }

        if sourceBus.length() == frames && sourceBus.length() == length() && sourceBus.isSilent() {
            zero()
            return
        }

        let gains = gains.extracting(0..<frames)
        let numberOfDestinationChannels = Int(numberOfChannels())

        if isSameBus(sourceBus) {
            lendForWriting {
                for channel in 0..<numberOfDestinationChannels {
                    withMutableChannelSpan(channel) { VectorMathPlatform.multiply(nil, frames, gains, frames, &$0) }
                }
            }
            return
        }

        // We handle both the 1 -> N and N -> N case here.
        let isOneToN = Int(sourceBus.numberOfChannels()) != numberOfDestinationChannels
        withLendsFor(sourceBus: sourceBus) {
            for channel in 0..<numberOfDestinationChannels {
                sourceBus.withLentChannel(isOneToN ? 0 : channel) { source in
                    withMutableChannelSpan(channel) {
                        VectorMathPlatform.multiply(source.extracting(0..<frames), frames, gains, frames, &$0)
                    }
                }
            }
        }
    }

    @cxx
    @implementation
    static func createCopy(_ sourceBuffer: borrowing WebCore.AudioBus) -> WebCore.RefAudioBus {
        let numberOfSourceFrames = sourceBuffer.length()
        let audioBus = create(sourceBuffer.numberOfChannels(), numberOfSourceFrames, true)
        audioBus.get().setSampleRate(sourceBuffer.sampleRate())
        // copyFromRange takes the frame count as unsigned: its low 32 bits, as a C++ caller converts it.
        audioBus.get().copyFromRange(sourceBuffer, 0, UInt32(truncatingIfNeeded: numberOfSourceFrames))
        return audioBus
    }

    @cxx
    @implementation
    static func createBufferFromRange(
        _ sourceBuffer: borrowing WebCore.AudioBus,
        _ startFrame: UInt32,
        _ endFrame: UInt32
    ) -> WebCore.RefPtrAudioBus {
        let numberOfSourceFrames = sourceBuffer.length()
        let numberOfChannels = sourceBuffer.numberOfChannels()

        // Sanity checking
        let isRangeSafe = startFrame < endFrame && Int(endFrame) <= numberOfSourceFrames
        guard isRangeSafe else {
            assertionFailure()
            return WebCore.RefPtrAudioBus()
        }

        let rangeLength = Int(endFrame - startFrame)

        let audioBus = create(numberOfChannels, rangeLength, true).get()
        audioBus.setSampleRate(sourceBuffer.sampleRate())

        audioBus.copyFromRange(sourceBuffer, startFrame, endFrame)

        return WebCore.RefPtrAudioBus(audioBus)
    }

    @cxx
    @implementation
    static func createBySampleRateConverting(
        _ sourceBus: borrowing WebCore.AudioBus,
        _ mixToMono: Bool,
        _ newSampleRate: Double
    ) -> WebCore.RefPtrAudioBus {
        // sourceBus's sample-rate must be known.
        guard sourceBus.sampleRate() != 0 else {
            assertionFailure()
            return WebCore.RefPtrAudioBus()
        }

        let sourceSampleRate = Double(sourceBus.sampleRate())
        let destinationSampleRate = newSampleRate
        let sampleRateRatio = sourceSampleRate / destinationSampleRate
        let numberOfSourceChannels = sourceBus.numberOfChannels()

        let mixToMono = mixToMono && numberOfSourceChannels != 1 // already mono

        if sourceSampleRate == destinationSampleRate {
            // No sample-rate conversion is necessary.
            if mixToMono {
                return WebCore.RefPtrAudioBus(createByMixingToMono(sourceBus).get())
            }

            // Return exact copy.
            return createBufferFromRange(sourceBus, 0, UInt32(truncatingIfNeeded: sourceBus.length()))
        }

        if sourceBus.isSilent() {
            let silentBus = create(
                numberOfSourceChannels,
                saturatingFrameCount(Double(sourceBus.length()) / sampleRateRatio),
                true
            )
            .get()
            silentBus.setSampleRate(Float(newSampleRate))
            return WebCore.RefPtrAudioBus(silentBus)
        }

        // First, mix to mono (if necessary) then sample-rate convert.
        if mixToMono {
            return resampled(createByMixingToMono(sourceBus).get(), sampleRateRatio, newSampleRate)
        }
        // Directly resample without down-mixing.
        return resampled(sourceBus, sampleRateRatio, newSampleRate)
    }

    // createBySampleRateConverting's conversion of resamplerSourceBus into a new bus.
    private static func resampled(
        _ resamplerSourceBus: WebCore.AudioBus,
        _ sampleRateRatio: Double,
        _ newSampleRate: Double
    ) -> WebCore.RefPtrAudioBus {
        // Calculate destination length based on the sample-rates.
        let sourceLength = resamplerSourceBus.length()
        let destinationLength = saturatingFrameCount(Double(sourceLength) / sampleRateRatio)

        // Create destination bus with same number of channels.
        let numberOfDestinationChannels = resamplerSourceBus.numberOfChannels()
        let destinationBus = create(numberOfDestinationChannels, destinationLength, true).get()

        // Sample-rate convert each channel.
        for i in 0..<numberOfDestinationChannels {
            resampleChannel(i, of: resamplerSourceBus, into: destinationBus, sampleRateRatio)
        }

        destinationBus.clearSilentFlag()
        destinationBus.setSampleRate(Float(newSampleRate))
        return WebCore.RefPtrAudioBus(destinationBus)
    }

    // Mixes the channels of sourceBus down into this new mono bus: their average.
    @cxx
    @implementation
    func mixToMonoFrom(_ sourceBus: borrowing WebCore.AudioBus) {
        let channelCount = Int(sourceBus.numberOfChannels())
        withLendsFor(sourceBus: sourceBus) {
            if channelCount == 2 {
                sourceBus.withLentChannels(0, 1) { sourceL, sourceR in
                    withMutableChannelSpan(0) { destination in
                        VectorMathPlatform.addVectorsThenMultiplyByScalar(
                            sourceL,
                            sourceL.count,
                            sourceR,
                            sourceR.count,
                            0.5,
                            &destination
                        )
                    }
                }
            } else {
                // Divides in double, then rounds the quotient to float.
                let scalar = Float(1.0 / Double(channelCount))
                for i in 0..<channelCount {
                    sourceBus.withLentChannel(i) { source in
                        withMutableChannelSpan(0) { destination in
                            VectorMathPlatform.multiplyByScalarThenAddToOutput(source, source.count, scalar, &destination)
                        }
                    }
                }
            }
        }
        clearSilentFlag()
        setSampleRate(sourceBus.sampleRate())
    }

    // AudioChannel::sumFrom over each channel of a bus with this one's number of channels, one write lend and one read
    // lend for the call.
    private func sumEqualChannels(_ sourceBus: WebCore.AudioBus) {
        withLendsFor(sourceBus: sourceBus) {
            for i in 0..<Int(numberOfChannels()) {
                sumChannelLent(i, from: sourceBus, channel: i)
            }
        }
    }

    // AudioChannel::sumFrom within this bus's write lend and the source's read lend, in the C++'s order: the lengths,
    // the source's silent flag, the destination's, then the write view, which clears the destination's.
    @inline(always)
    private func sumChannelLent(_ channel: Int, from sourceBus: WebCore.AudioBus, channel sourceChannel: Int) {
        let frames = lentChannelLength(channel)
        let isSafe = sourceBus.withLentChannel(sourceChannel) { $0.count } >= frames
        assert(isSafe)
        if !isSafe || sourceBus.channelIsSilent(UInt32(sourceChannel)) {
            return
        }

        let isSilent = channelIsSilent(UInt32(channel))
        sourceBus.withLentChannel(sourceChannel) { source in
            withMutableChannelSpan(channel) { destination in
                if isSilent {
                    copySpan(from: source, at: 0, to: &destination, at: 0, count: frames)
                } else {
                    VectorMathPlatform.add(nil, frames, source.extracting(0..<frames), frames, &destination)
                }
            }
        }
    }

    private func copyChannelRange(
        _ channel: Int,
        from sourceBus: WebCore.AudioBus,
        _ startFrame: Int,
        _ endFrame: Int
    ) {
        // The source is only read, as the C++ read it: several HRTF database loaders copy from one cached bus at once.
        let isRangeSafe = startFrame < endFrame && endFrame <= sourceBus.withSharedChannel(channel) { $0.count }
        guard isRangeSafe else {
            assertionFailure()
            return
        }

        let sourceIsSilent = sourceBus.channelIsSilent(UInt32(channel))
        if sourceIsSilent && channelIsSilent(UInt32(channel)) {
            return
        }

        let rangeLength = endFrame - startFrame
        let frames = channelLength(channel)
        let isRangeLengthSafe = rangeLength <= frames
        guard isRangeLengthSafe else {
            assertionFailure()
            return
        }

        if sourceIsSilent {
            if rangeLength == frames {
                zeroChannel(UInt32(channel))
            } else {
                withWritableChannel(channel) { zeroSpan(&$0, at: 0, count: rangeLength) }
            }
        } else if isSameBus(sourceBus) {
            // The range moves down within the channel, as memmove would.
            withWritableChannel(channel) { moveWithin(&$0, from: startFrame, to: 0, count: rangeLength) }
        } else {
            sourceBus.withSharedChannel(channel) { source in
                withWritableChannel(channel) { destination in
                    copySpan(from: source, at: startFrame, to: &destination, at: 0, count: rangeLength)
                }
            }
        }
    }
}
