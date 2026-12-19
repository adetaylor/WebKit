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

import AudioToolbox
import CoreMedia
import Foundation
private import TestWebKitAPILibrary
import Testing
private import WebCore_Private.Core.FormatDescriptionUtilities
import wtf

// Tests of codecFromFormatDescription(), which they call as WebCore.codecFromFormatDescription().
// formatDescriptionIsProtected() is not exported: the protected content test reaches it through the original format.

private let sampleDescriptionExtensionAtoms = kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as Swift.String

private func codecString(_ subtype: FourCharCode, _ extensions: [Swift.String: Any]? = nil) throws -> Swift.String {
    var created: CMFormatDescription?
    let status = unsafe CMVideoFormatDescriptionCreate(
        allocator: kCFAllocatorDefault,
        codecType: subtype,
        width: 640,
        height: 480,
        extensions: extensions.map { $0 as CFDictionary },
        formatDescriptionOut: &created
    )
    try #require(status == noErr)
    let description = try #require(created)
    return WebCore.codecFromFormatDescription(description).description
}

private func codecString(_ subtype: FourCharCode, _ atomKey: Swift.String, _ atom: Any) throws -> Swift.String {
    try codecString(subtype, [sampleDescriptionExtensionAtoms: [atomKey: atom]])
}

private func data(_ bytes: [UInt8], size: Int) -> Data {
    Data(bytes + Array(repeating: 0, count: size - bytes.count))
}

private func fourCC(_ code: StaticString) -> FourCharCode {
    code.description.utf8.reduce(FourCharCode(0)) { ($0 << 8) | FourCharCode($1) }
}

// The configuration records give "avc1.64001F", "hvc1.1.6.L93.90", "dvh1.05.06" and "av01.0.04M.08".
private let avcC = data([0x01, 0x64, 0x00, 0x1F], size: 24)
private let hvcC = data([0x01, 0x01, 0x60, 0x00, 0x00, 0x00, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00, 0x5D], size: 23)
private let dvcC = data([0x01, 0x00, 0x0A, 0x30], size: 24)
private let av1C = data([0x81, 0x04, 0x0C, 0x00], size: 4)

@Suite("FormatDescriptionUtilities")
struct FormatDescriptionUtilitiesTests {
    @Test
    func codecStringsWithoutConfigurationRecords() throws {
        #expect(WebCore.codecFromFormatDescription(nil).description == "")

        let expectations: [(FourCharCode, Swift.String)] = [
            (kCMVideoCodecType_H264, "avc1"), (fourCC("cavc"), "avc1"), (kCMVideoCodecType_HEVC, "hvc1"),
            (kCMVideoCodecType_HEVCWithAlpha, "hvc1"), (fourCC("chvc"), "hvc1"), (kCMVideoCodecType_DolbyVisionHEVC, "dvh1"),
            (fourCC("cdh1"), "dvh1"), (kCMVideoCodecType_MPEG4Video, "mp4v"), (kCMVideoCodecType_VP9, "vp09"),
            (kAudioFormatAC3, "ac-3"), (kAudioFormatMPEG4AAC, "mp4a.40.2"), (kAudioFormatMPEG4AAC_HE, "mp4a.40.5"),
            (kAudioFormatMPEG4AAC_HE_V2, "mp4a.40.29"), (kAudioFormatMPEG4AAC_LD, "mp4a.40.23"),
            (kAudioFormatMPEG4AAC_ELD, "mp4a.40.39"), (kAudioFormatFLAC, "flac"), (kAudioFormatOpus, "opus"),
            (kAudioFormatEnhancedAC3, "ec-3"), (fourCC("ec+3"), "ec-3"), (fourCC("qec3"), "ec-3"), (fourCC("ce-3"), "ec-3"),
            (fourCC("dts "), "dts"),
            (kCMVideoCodecType_AV1, "av01"),
        ]
        for (subtype, expected) in expectations {
            #expect(try codecString(subtype) == expected, "subtype \(subtype)")
        }

        let unknown = try codecString(fourCC("apch"))
        #expect(unknown.isEmpty)
    }

    @Test
    func codecStringsFromConfigurationRecords() throws {
        #expect(try codecString(kCMVideoCodecType_H264, "avcC", avcC) == "avc1.64001F")
        #expect(try codecString(fourCC("cavc"), "avcC", avcC) == "avc1.64001F")
        #expect(try codecString(kCMVideoCodecType_HEVC, "hvcC", hvcC) == "hvc1.1.6.L93.90")
        #expect(try codecString(kCMVideoCodecType_HEVCWithAlpha, "hvcC", hvcC) == "hvc1.1.6.L93.90")
        #expect(try codecString(kCMVideoCodecType_DolbyVisionHEVC, "dvcC", dvcC) == "dvh1.05.06")
        #expect(try codecString(kCMVideoCodecType_AV1, "av1C", av1C) == "av01.0.04M.08")
    }

    // Without a record that parses, the codec string is the codec name.
    @Test
    func codecStringsFromUnusableConfigurationRecords() throws {
        #expect(try codecString(kCMVideoCodecType_H264, "hvcC", avcC) == "avc1")
        #expect(try codecString(kCMVideoCodecType_H264, "avcC", Data(avcC.prefix(23))) == "avc1")
        #expect(try codecString(kCMVideoCodecType_H264, "avcC", Data()) == "avc1")
        #expect(try codecString(kCMVideoCodecType_H264, "avcC", [avcC]) == "avc1")
        #expect(try codecString(kCMVideoCodecType_HEVC, "hvcC", Data()) == "hvc1")
        #expect(try codecString(kCMVideoCodecType_DolbyVisionHEVC, "dvcC", "dvcC") == "dvh1")
        #expect(try codecString(kCMVideoCodecType_AV1, "av1C", data([0x80, 0x04, 0x0C, 0x00], size: 4)) == "av01")
        #expect(try codecString(kCMVideoCodecType_H264, [sampleDescriptionExtensionAtoms: "atoms"]) == "avc1")
    }

    @Test
    func codecStringOfProtectedContentComesFromItsOriginalFormat() throws {
        // The key the code under test uses where CoreMedia does not load its constant.
        let originalFormatKey = "CommonEncryptionOriginalFormat"
        let extensions: [Swift.String: Any] = [
            sampleDescriptionExtensionAtoms: ["avcC": avcC],
            originalFormatKey: NSNumber(value: kCMVideoCodecType_H264),
        ]
        #expect(try codecString(fourCC("encv"), extensions) == "avc1.64001F")
    }

    // An original format extension that is not a number is not an original format: the content is not protected and the
    // media subtype stays.
    @Test
    func originalFormatOfAnotherTypeIsIgnored() throws {
        let originalFormatKey = "CommonEncryptionOriginalFormat"
        let notNumbers: [Any] = ["avc1" as CFString, Data([0x61, 0x76, 0x63, 0x31]) as CFData, kCFBooleanTrue as Any]
        for value in notNumbers {
            let extensions: [Swift.String: Any] = [
                sampleDescriptionExtensionAtoms: ["avcC": avcC],
                originalFormatKey: value,
            ]
            #expect(try codecString(kCMVideoCodecType_H264, extensions) == "avc1.64001F", "\(value)")
        }
    }

    // The original format is read as a 32 bit integer the way CFNumberGetValue(kCFNumberSInt32Type) reads it, whatever the
    // number's own type: a floating point number converts, and an out of range one gives the value CoreFoundation leaves.
    @Test
    func originalFormatIsReadAsA32BitInteger() throws {
        let originalFormatKey = "CommonEncryptionOriginalFormat"
        let avc1 = UInt64(kCMVideoCodecType_H264)
        let numbers: [(NSNumber, Swift.String)] = [
            (NSNumber(value: Double(avc1)), "avc1.64001F"),
            (NSNumber(value: Double(avc1) + 0.5), "avc1.64001F"),
            (NSNumber(value: Double(avc1 + (1 << 40))), "avc1.64001F"),
            (NSNumber(value: Float(3.7)), ""),
            (NSNumber(value: Double(3.7)), ""),
            (NSNumber(value: Double(3_000_000_000.5)), ""),
            (NSNumber(value: Double(1e20)), ""),
            (NSNumber(value: Double.nan), ""),
            (NSNumber(value: Int64(avc1) + (1 << 32)), "avc1.64001F"),
            (NSNumber(value: avc1 + (1 << 63)), "avc1.64001F"),
            (NSNumber(value: Int64(1) << 40), ""),
            (NSNumber(value: Int64(1) << 62), ""),
        ]
        for (number, expected) in numbers {
            let extensions: [Swift.String: Any] = [
                sampleDescriptionExtensionAtoms: ["avcC": avcC],
                originalFormatKey: number,
            ]
            #expect(try codecString(fourCC("encv"), extensions) == expected, "\(number)")
        }
    }
}
