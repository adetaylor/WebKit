// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2016-2020 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1.  Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
// ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import Synchronization
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeInput
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.ConvolverNode
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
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

/// A reverb, with the length and channel count of the buffer it was made from.
private struct ConvolverReverb {
    var reverb: Reverb
    let bufferChannels: UInt32
    let impulseResponseLength: Int
}

/// The active reverb, and the one the main thread made outside the active one's Mutex until it installs it.
final class ConvolverState: Sendable {
    fileprivate let active = Mutex<ConvolverReverb?>(nil)
    fileprivate let pending = Mutex<ConvolverReverb?>(nil)
}

// Reflection would read the reverb without the lock.
extension ConvolverState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// This synchronizes dynamic changes to the convolution impulse response with process().
@_expose(Cxx)
public struct ConvolverKernel {
    fileprivate let state = ConvolverState()
}

/// A ConvolverNode's kernel, with no reverb.
@_expose(Cxx)
public func makeConvolverKernel() -> ConvolverKernel {
    ConvolverKernel()
}

/// setBufferForBindings with a null buffer: the reverb is released under the Mutex.
@_expose(Cxx)
public func convolverClearBuffer(_ kernel: borrowing ConvolverKernel) {
    kernel.state.active.withLock { $0 = nil }
}

/// Makes the reverb for an impulse response, outside the Mutex process() tries.
///
/// The alignments are the channels' offsets in floats from 16-byte alignment, for the normalization.
@_expose(Cxx)
public func convolverPrepareBuffer(
    _ kernel: borrowing ConvolverKernel,
    _ impulseResponse: WebCore.AudioBus,
    _ alignment0: Int,
    _ alignment1: Int,
    _ alignment2: Int,
    _ alignment3: Int,
    _ renderSliceSize: UInt,
    _ maxFFTSize: UInt,
    _ useBackgroundThreads: Bool,
    _ normalize: Bool
) {
    let scale = normalize ? Reverb.normalizationScale(impulseResponse, [alignment0, alignment1, alignment2, alignment3]) : 1
    let prepared = ConvolverReverb(
        reverb: Reverb(
            impulseResponse: impulseResponse,
            renderSliceSize: Int(renderSliceSize),
            maxFFTSize: Int(maxFFTSize),
            useBackgroundThreads: useBackgroundThreads,
            scale: scale
        ),
        bufferChannels: impulseResponse.numberOfChannels(),
        impulseResponseLength: impulseResponse.length()
    )
    kernel.state.pending.withLock { $0 = prepared }
}

/// The locked part of setBufferForBindings, called with the graph lock held.
@_expose(Cxx)
public func convolverInstallBuffer(_ kernel: borrowing ConvolverKernel) {
    guard let prepared = kernel.state.pending.withLock({ $0.take() }) else {
        return
    }
    kernel.state.active.withLock { $0 = prepared }
}

/// Renders through the active reverb: false, for silence, when the Mutex is busy or there is no reverb.
@_expose(Cxx)
public func convolverProcess(
    _ kernel: borrowing ConvolverKernel,
    _ sourceBus: WebCore.AudioBus,
    _ destinationBus: WebCore.AudioBus,
    _ framesToProcess: UInt
) -> Bool {
    // Synchronize with possible dynamic changes to the impulse response.
    let rendered = kernel.state.active.withLockIfAvailable { active -> Bool in
        guard active != nil else {
            return false
        }
        let frames = Int(framesToProcess)
        assert(frames <= sourceBus.length())
        assert(frames <= destinationBus.length())
        let sourceChannels = Int(sourceBus.numberOfChannels())
        let destinationChannels = Int(destinationBus.numberOfChannels())
        active?.reverb.process(sourceBus, channels: sourceChannels, into: destinationBus, channels: destinationChannels, frames: frames)
        return true
    }
    // Too bad - tryLock() failed. We must be in the middle of setting a new impulse response.
    return rendered ?? false
}

/// The impulse response's length in seconds: infinity when the Mutex is busy, 0 when there is no reverb.
@_expose(Cxx)
public func convolverTailTime(_ kernel: borrowing ConvolverKernel, _ sampleRate: Float) -> Double {
    let tailTime = kernel.state.active.withLockIfAvailable { active -> Double in
        guard let impulseResponseLength = active?.impulseResponseLength else {
            return 0
        }
        return Double(impulseResponseLength) / Double(sampleRate)
    }
    return tailTime ?? .infinity
}

/// The reverb's latency in seconds: infinity when the Mutex is busy, 0 when there is no reverb.
@_expose(Cxx)
public func convolverLatencyTime(_ kernel: borrowing ConvolverKernel, _ sampleRate: Float) -> Double {
    let latencyTime = kernel.state.active.withLockIfAvailable { active -> Double in
        guard let latencyFrames = active?.reverb.latencyFrames else {
            return 0
        }
        return Double(latencyFrames) / Double(sampleRate)
    }
    return latencyTime ?? .infinity
}

/// The channel count of the active reverb's buffer: 0 when there is none or the Mutex is busy.
private func convolverBufferChannels(_ kernel: borrowing ConvolverKernel) -> UInt32 {
    kernel.state.active.withLockIfAvailable { $0?.bufferChannels ?? 0 } ?? 0
}

extension WebCore.ConvolverNode {
    // Always return true even if the tail time and latency might both be zero.
    @cxx
    @implementation
    public override func requiresTailProcessing() -> Bool {
        true
    }

    /// ConvolverNode::setChannelCount(): at most two channels, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCount(_ count: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if count > 2 {
            return audioNodeException(.NotSupportedError, "ConvolverNode's channel count cannot be greater than 2")
        }

        return super.setChannelCount(count)
    }

    /// ConvolverNode::setChannelCountMode(): any mode but max, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode == .Max {
            return audioNodeException(.NotSupportedError, "ConvolverNode's channel count mode cannot be 'max'")
        }

        return super.setChannelCountMode(mode)
    }

    /// ConvolverNode::setNormalizeForBindings(): the flag is only used on the main thread.
    @cxx
    @implementation
    public func setNormalizeForBindings(_ normalize: Bool) {
        assert(WTF.isMainThread())
        m_normalize = normalize
    }

    /// ConvolverNode::setBufferForBindings()'s checks of a buffer that is not null.
    @cxx
    @implementation
    public static func checkBuffer(
        _ bufferSampleRate: Float,
        _ contextSampleRate: Float,
        _ numberOfChannels: UInt32
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if bufferSampleRate != contextSampleRate {
            return audioNodeException(.NotSupportedError, "Buffer sample rate does not match the context's sample rate")
        }

        // The current implementation supports only 1-, 2-, or 4-channel impulse responses, with the 4-channel response being interpreted as true-stereo (see Reverb class).
        if numberOfChannels != 1 && numberOfChannels != 2 && numberOfChannels != 4 {
            return audioNodeException(.NotSupportedError, "Buffer should have 1, 2 or 4 channels")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// The number of output channels for a Convolver must be one or two.
    ///
    /// And can only be one if there's a mono source and a mono response buffer.
    @cxx
    @implementation
    public static func outputChannelsFor(_ inputChannels: UInt32, _ responseChannels: UInt32) -> UInt32 {
        (inputChannels == 1 && responseChannels == 1) ? 1 : 2
    }
}

/// ConvolverNode::checkNumberOfChannelsForInput(), on the audio thread with the graph lock held, before AudioNode's.
@_expose(Cxx)
public func convolverNodeCheckNumberOfChannelsForInput(
    _ kernel: borrowing ConvolverKernel,
    _ node: WebCore.ConvolverNode,
    _ input: WebCore.AudioNodeInput
) {
    let context = node.context()
    precondition(context.isAudioThread() && context.isGraphOwner())

    guard let output = node.output(0) else {
        assertionFailure("a ConvolverNode has its output")
        return
    }

    let numberOfBufferChannels = convolverBufferChannels(kernel)
    if numberOfBufferChannels != 0 {
        let (inputChannels, outputChannels) =
            unsafe (input.numberOfChannels(), output.numberOfChannels()) // U5(graph lock): asserted above
        let numberOfOutputChannels = WebCore.ConvolverNode.outputChannelsFor(inputChannels, numberOfBufferChannels)

        if node.isInitialized() && numberOfOutputChannels != outputChannels {
            // We're already initialized but the channel count has changed.
            audioNodeUninitialize(node)
        }

        if !node.isInitialized() {
            // This will propagate the channel count to any nodes connected further downstream in the graph.
            unsafe output.setNumberOfChannels(numberOfOutputChannels) // U5(graph lock): asserted above, on the audio thread
            audioNodeInitialize(node)
        }
    }

    // Update the input's internal bus if needed.
    checkNumberOfChannelsForInputOnBase(node, input)
}
