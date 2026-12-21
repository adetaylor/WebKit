// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2011-2026 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT

import AudioToolbox
import Foundation
import os
internal import wtf

private let webAudioLog = Logger(subsystem: "com.apple.WebKit", category: "WebAudio")

// The MIME type of an AudioFile type, or a null String for a type the reader does not support.
@_expose(Cxx)
func audioFileTypeMIMEType(_ typeID: UInt32) -> WTF.String {
    switch typeID {
    // AudioFileStream
    case kAudioFileAMRType:
        return wtfStringFromSwift("audio/amr")
    case kAudioFileMP1Type, kAudioFileMP2Type, kAudioFileMP3Type:
        return wtfStringFromSwift("audio/mpeg")
    case kAudioFileLATMInLOASType:
        return wtfStringFromSwift("audio/aac")
    case kAudioFileFLACType:
        return wtfStringFromSwift("audio/flac")
    case kAudioFileAC3Type:
        return wtfStringFromSwift("audio/ac3")
    case kAudioFileAAC_ADTSType:
        return wtfStringFromSwift("audio/aac")
    // Audio Files
    case kAudioFileAIFFType, kAudioFileAIFCType:
        return wtfStringFromSwift("audio/aiff")
    case kAudioFileWAVEType, kAudioFileRF64Type, kAudioFileBW64Type, kAudioFileWave64Type:
        return wtfStringFromSwift("audio/wav")
    case kAudioFileCAFType:
        return wtfStringFromSwift("audio/x-caf")
    // ISO-BMFF containers. MIMESniffer::getMIMETypeFromContent() only recognizes an MP4 file
    // when a compatible brand begins with "mp4", so files carrying other valid brands (such as
    // an M4A whose brands are "M4A "/"isom"/"iso2") reach here and must be handled.
    case kAudioFileMPEG4Type, kAudioFileM4AType, kAudioFileM4BType:
        return wtfStringFromSwift("audio/mp4")
    case kAudioFile3GPType:
        return wtfStringFromSwift("audio/3gpp")
    case kAudioFile3GP2Type:
        return wtfStringFromSwift("audio/3gpp2")
    case 0x4D6F_6F56: // 'MooV', kAudioFileQTMovieType
        return wtfStringFromSwift("video/quicktime")
    case 0x6563_2D33: // 'ec-3', kAudioFileEAC3Type
        return wtfStringFromSwift("audio/eac3")
    case 0x4F67_6766: // 'Oggf', kAudioFileOggType
        return wtfStringFromSwift("audio/ogg")
    default: // Also kAudioFileNextType.
        webAudioLog.fault("mimeTypeFor typeID: \(typeID) unsupported")
        return WTF.String()
    }
}

@_expose(Cxx)
func isOggLayout(_ layoutTag: UInt32) -> Bool {
    switch layoutTag {
    case kAudioChannelLayoutTag_Ogg_3_0, kAudioChannelLayoutTag_Ogg_4_0, kAudioChannelLayoutTag_Ogg_5_0,
        kAudioChannelLayoutTag_Ogg_5_1, kAudioChannelLayoutTag_Ogg_6_1, kAudioChannelLayoutTag_Ogg_7_1:
        return true
    default:
        return false
    }
}

@_expose(Cxx)
func audioFileClientDataFormat(_ inFormat: AudioStreamBasicDescription, sampleRate: Float) -> AudioStreamBasicDescription {
    // Make client format same number of channels as file format, but tweak a few things.
    // Client format will be linear PCM (canonical), and potentially change sample-rate.
    var outFormat = inFormat
    let bytesPerFloat = UInt32(MemoryLayout<Float32>.size)
    outFormat.mFormatID = kAudioFormatLinearPCM
    outFormat.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved
    outFormat.mBytesPerPacket = bytesPerFloat
    outFormat.mBytesPerFrame = bytesPerFloat
    outFormat.mFramesPerPacket = 1
    outFormat.mBitsPerChannel = 8 * bytesPerFloat
    if sampleRate != 0 {
        outFormat.mSampleRate = Float64(sampleRate)
    }
    return outFormat
}

#endif
