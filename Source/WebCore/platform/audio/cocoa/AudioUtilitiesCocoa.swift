// Copyright (C) 2022 Apple Inc. All rights reserved.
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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

import CoreAudioTypes
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.AudioUtilitiesCocoa

extension WebCore {
    /// Returns the stream format of a bus.
    ///
    /// Non-interleaved native float samples, one channel per buffer, at the audio session's sample rate.
    @cxx
    @implementation
    public static func audioStreamBasicDescriptionForAudioBus(_ bus: WebCore.AudioBus) -> AudioStreamBasicDescription {
        let bytesPerFloat = UInt32(MemoryLayout<Float32>.size)
        var streamFormat = AudioStreamBasicDescription()
        streamFormat.mSampleRate = Float64(WebCore.AudioSession.singleton().sampleRate())
        streamFormat.mFormatID = kAudioFormatLinearPCM
        streamFormat.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved
        streamFormat.mBytesPerPacket = bytesPerFloat
        streamFormat.mFramesPerPacket = 1
        streamFormat.mBytesPerFrame = bytesPerFloat
        streamFormat.mChannelsPerFrame = bus.numberOfChannels()
        streamFormat.mBitsPerChannel = 8 * bytesPerFloat
        return streamFormat
    }
}
