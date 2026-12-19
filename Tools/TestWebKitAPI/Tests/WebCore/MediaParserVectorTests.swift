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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

private import TestWebKitAPILibrary
import Testing
private import WebCore_Private.Core.MediaParsersTesting
private import WebCore_Private.Core.VideoCodecParameterTypes
import wtf

// Test vectors for the H.264 SPS parser, the AVC and Dolby Vision decoder configuration record parsers and the AVC codec
// string builder, read through MediaParsersTesting.h.

/// The weighted prediction stream of H264UtilitiesTests: SPS, PPS and the start of a slice.
private let h264BitstreamWeightedPred: [UInt8] = [
    0x00, 0x00, 0x00, 0x01, 0x67, 0x64, 0x00, 0x28, 0xac, 0xb4, 0x03, 0xc0,
    0x11, 0x3f, 0x2e, 0x02, 0xd4, 0x04, 0x04, 0x05, 0x00, 0x00, 0x03, 0x00,
    0x01, 0x00, 0x00, 0x03, 0x00, 0x30, 0x8f, 0x18, 0x32, 0xa0, 0x00, 0x00,
    0x00, 0x04, 0x00, 0x00, 0x00, 0x01, 0x68, 0xef, 0x3c, 0xb0, 0x00, 0x00,
    0x00, 0xc0, 0x00, 0x00, 0x00, 0x01, 0x41, 0x9a, 0x26, 0x21, 0xf7, 0xff,
    0xfe, 0x9e, 0x10, 0x00, 0x00, 0x08, 0x78, 0x00, 0x00, 0x00, 0x12,
]

/// The SPS and PPS of H264UtilitiesTests' chunk.
private let h264SpsPps: [UInt8] = [
    0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x80, 0x20, 0xda,
    0x01, 0x40, 0x16, 0xe8, 0x06, 0xd0, 0xa1, 0x35, 0x00,
    0x00, 0x00, 0x01, 0x68, 0xce, 0x06, 0xe2,
]

private func vector(_ bytes: [UInt8]) -> WebCore.MediaParserByteVector {
    var result = WebCore.MediaParserByteVector()
    WebCore.appendBytes(&result, bytes.span)
    return result
}

/// A configuration record of `size` bytes that starts with `bytes`.
private func record(_ bytes: [UInt8], size: Int) -> [UInt8] {
    bytes + Array(repeating: 0, count: size - bytes.count)
}

@Suite("H264Utilities")
struct H264SpsReorderFramesTests {
    // h264SpsPps's SPS (bytes [4, 17)) has pic_order_cnt_type == 2, which per the H.264 spec means frames are never
    // reordered.
    @Test
    func computesZeroMaxNumReorderFramesWhenPicOrderCntTypeIsTwo() throws {
        let sps = Array(h264SpsPps[4..<17])
        let maxNumReorderFrames = WebCore.parseH264SpsMaxNumReorderFramesForTesting(vector(sps))
        try #require(maxNumReorderFrames.has_value())
        #expect(maxNumReorderFrames.value == 0)
    }

    // h264BitstreamWeightedPred's SPS (High profile, with VUI timing info) has two emulation prevention bytes.
    @Test
    func computesMaxNumReorderFramesOfSpsWithEmulationPreventionBytes() throws {
        let sps = Array(h264BitstreamWeightedPred[4..<38])
        let maxNumReorderFrames = WebCore.parseH264SpsMaxNumReorderFramesForTesting(vector(sps))
        try #require(maxNumReorderFrames.has_value())
        #expect(maxNumReorderFrames.value == 0)
    }

    @Test
    func emptyInput() {
        #expect(!WebCore.parseH264SpsMaxNumReorderFramesForTesting(vector([])).has_value())
        // A header byte alone.
        #expect(!WebCore.parseH264SpsMaxNumReorderFramesForTesting(vector([0x67])).has_value())
    }
}

@Suite("HEVCUtilities")
struct DecoderConfigurationRecordTests {
    @Test
    func emptyInput() {
        #expect(!WebCore.parseAVCDecoderConfigurationRecordForTesting(vector([])).parsed)
        #expect(!WebCore.parseDoViDecoderConfigurationRecordForTesting(vector([])).parsed)
    }

    @Test
    func parseAVCDecoderConfigurationRecord() {
        let avcC = record([0x01, 0x64, 0x00, 0x1F, 0xFF, 0xE1], size: 24)
        let avc = WebCore.parseAVCDecoderConfigurationRecordForTesting(vector(avcC))
        #expect(avc.parsed)
        #expect(avc.profileIDC == 0x64)
        #expect(avc.constraintsFlags == 0x00)
        #expect(avc.levelIDC == 0x1F)
        #expect(!WebCore.parseAVCDecoderConfigurationRecordForTesting(vector(Array(avcC[0..<23]))).parsed)
    }

    // dv_profile 5, dv_level 6, then the rpu, el and bl flags.
    @Test
    func parseDoViDecoderConfigurationRecord() {
        let dvcC = record([0x01, 0x00, 0x0A, 0x35], size: 24)
        let dovi = WebCore.parseDoViDecoderConfigurationRecordForTesting(vector(dvcC))
        #expect(dovi.parsed)
        #expect(dovi.parameters.codec == .HVC1)
        #expect(dovi.parameters.bitstreamProfileID == 5)
        #expect(dovi.parameters.bitstreamLevelID == 6)
        #expect(!WebCore.parseDoViDecoderConfigurationRecordForTesting(vector(Array(dvcC[0..<23]))).parsed)
    }

    @Test
    func createAVCCodecParametersString() {
        #expect(
            WebCore.createAVCCodecParametersStringForTesting(.init(profileIDC: 0x42, constraintsFlags: 0xE0, levelIDC: 0x1E)).description
                == "avc1.42E01E"
        )
        #expect(
            WebCore.createAVCCodecParametersStringForTesting(.init(profileIDC: 0, constraintsFlags: 0, levelIDC: 0)).description
                == "avc1.000000"
        )
    }
}
