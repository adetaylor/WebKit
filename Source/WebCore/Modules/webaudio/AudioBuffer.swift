// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2017-2024 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.AudioBuffer
internal import WebCore_Private.Core.AudioUtilities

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
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import wtf.Core.text.WTFString

extension WebCore.AudioBuffer {
    /// AudioBuffer::checkOptions(): refuses the options of a buffer that cannot exist, first failure first.
    @cxx
    @implementation
    public static func checkOptions(
        _ numberOfChannels: UInt32,
        _ length: UInt32,
        _ sampleRate: Float
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if numberOfChannels == 0 {
            return audioNodeException(.NotSupportedError, "Number of channels cannot be 0.")
        }
        if numberOfChannels > maxNumberOfChannels {
            return audioNodeException(.NotSupportedError, "Number of channels cannot be more than max supported.")
        }
        if length == 0 {
            return audioNodeException(.NotSupportedError, "Length must be at least 1.")
        }
        if !WebCore.BaseAudioContext.isSupportedSampleRate(sampleRate) {
            return audioNodeException(.NotSupportedError, "Sample rate is not in the supported range.")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioBuffer::zero(): zero-fills every channel and clears the noise injection multiplier.
    @cxx
    @implementation
    public func zero() {
        for channel in m_channels {
            channel.get().zeroFill()
        }

        m_noiseInjectionMultiplier = 0
    }

    /// AudioBuffer::copyTo(): copies this buffer's samples and noise multiplier into a buffer of the same shape.
    @cxx
    @implementation
    public func copyTo(_ other: borrowing WebCore.AudioBuffer) -> Bool {
        if !topologyMatches(other) {
            return false
        }

        if hasDetachedChannelBuffer() || other.hasDetachedChannelBuffer() {
            return false
        }

        let count = length()
        var channelIndex: UInt32 = 0
        for channel in m_channels {
            other.moveSamplesToChannel(channelIndex, 0, channel.get(), count)
            channelIndex += 1
        }

        other.m_noiseInjectionMultiplier = m_noiseInjectionMultiplier
        return true
    }

    /// AudioBuffer::topologyMatches(): whether the other buffer has the same channel count, length and sample rate.
    @cxx
    @implementation
    public func topologyMatches(_ other: borrowing WebCore.AudioBuffer) -> Bool {
        numberOfChannels() == other.numberOfChannels() && length() == other.length() && sampleRate() == other.sampleRate()
    }

    /// AudioBuffer::applyNoiseIfNeeded(): applies the pending noise to every channel, once.
    @cxx
    @implementation
    public func applyNoiseIfNeeded() {
        if m_noiseInjectionMultiplier == 0 {
            return
        }

        for channel in m_channels {
            // C++: Source/WebCore/Modules/webaudio/AudioBuffer.cpp:362 (the buffer owns the channel, so its span stays valid for the call)
            unsafe WebCore.AudioUtilities.applyNoise(channel.get().typedMutableSpan(), m_noiseInjectionMultiplier)
        }

        m_noiseInjectionMultiplier = 0
    }

    /// AudioBuffer::markBuffersAsNonDetachableWithLock(): makes every channel's Float32Array non-detachable.
    @cxx
    @implementation
    public func markBuffersAsNonDetachableWithLock() {
        for channel in m_channels {
            channel.get().setDetachable(false)
        }
    }

    /// AudioBuffer::copyFromChannel()'s body: copies a channel's samples from bufferOffset on into the destination array.
    @cxx
    @implementation
    public func copyFromChannelTo(
        _ destination: JSC.Float32Array,
        _ channelNumber: UInt32,
        _ bufferOffset: UInt32
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if destination.isShared() {
            return audioNodeException(.TypeError, "Destination may not be a shared buffer.")
        }

        if channelNumber >= numberOfChannels() {
            return audioNodeException(.IndexSizeError, "Not a valid channelNumber.")
        }

        let dataLength = channelLength(channelNumber)
        if Int(bufferOffset) >= dataLength {
            return WebCore.AudioNodeExceptionOrVoid()
        }

        applyNoiseIfNeeded()

        let count = min(destination.length(), dataLength - Int(bufferOffset))
        moveSamplesFromChannel(channelNumber, Int(bufferOffset), destination, count)
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioBuffer::copyToChannel()'s body: copies the source array's samples into a channel from bufferOffset on.
    @cxx
    @implementation
    public func copyToChannelFrom(
        _ source: JSC.Float32Array,
        _ channelNumber: UInt32,
        _ bufferOffset: UInt32
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if source.isShared() {
            return audioNodeException(.TypeError, "Source may not be a shared buffer.")
        }

        if channelNumber >= numberOfChannels() {
            return audioNodeException(.IndexSizeError, "Not a valid channelNumber.")
        }

        let dataLength = channelLength(channelNumber)
        if Int(bufferOffset) >= dataLength {
            return WebCore.AudioNodeExceptionOrVoid()
        }

        // This only overwrites one channel from bufferOffset onwards, so noise the rest of the buffer
        // first; otherwise a single-sample write would negate noise injection for everything it misses.
        applyNoiseIfNeeded()

        let count = min(source.length(), dataLength - Int(bufferOffset))
        moveSamplesToChannel(channelNumber, Int(bufferOffset), source, count)
        return WebCore.AudioNodeExceptionOrVoid()
    }
}
