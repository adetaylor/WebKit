// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT

private import Cxx
internal import CoreMedia
internal import Foundation
import WebCore_Private.Core.AV1CodecConfigurationRecord
import WebCore_Private.Core.FormatDescriptionUtilities
import WebCore_Private.Core.MediaParsersCxxBridging
import WebCore_Private.Core.VideoCodecParameterTypes
import wtf

private enum CodecFourCC {
    static let avc1: UInt32 = 0x6176_6331 // kCMVideoCodecType_H264
    static let cavc: UInt32 = 0x6361_7663
    static let hvc1: UInt32 = 0x6876_6331 // kCMVideoCodecType_HEVC
    static let muxa: UInt32 = 0x6D75_7861 // kCMVideoCodecType_HEVCWithAlpha
    static let chvc: UInt32 = 0x6368_7663
    static let dvh1: UInt32 = 0x6476_6831 // kCMVideoCodecType_DolbyVisionHEVC
    static let cdh1: UInt32 = 0x6364_6831
    static let mp4v: UInt32 = 0x6D70_3476 // kCMVideoCodecType_MPEG4Video
    static let vp09: UInt32 = 0x7670_3039 // kCMVideoCodecType_VP9
    static let av01: UInt32 = 0x6176_3031 // kCMVideoCodecType_AV1
    static let ac3: UInt32 = 0x6163_2D33 // kAudioFormatAC3
    static let aac: UInt32 = 0x6161_6320 // kAudioFormatMPEG4AAC
    static let aach: UInt32 = 0x6161_6368 // kAudioFormatMPEG4AAC_HE
    static let aacp: UInt32 = 0x6161_6370 // kAudioFormatMPEG4AAC_HE_V2
    static let aacl: UInt32 = 0x6161_636C // kAudioFormatMPEG4AAC_LD
    static let aace: UInt32 = 0x6161_6365 // kAudioFormatMPEG4AAC_ELD
    static let flac: UInt32 = 0x666C_6163 // kAudioFormatFLAC
    static let opus: UInt32 = 0x6F70_7573 // kAudioFormatOpus
    static let ec3: UInt32 = 0x6563_2D33 // kAudioFormatEnhancedAC3
    static let ecPlus3: UInt32 = 0x6563_2B33
    static let qec3: UInt32 = 0x7165_6333
    static let ce3: UInt32 = 0x6365_2D33
    static let dts: UInt32 = 0x6474_7320
}

// The key of the decoder configuration record, in the SampleDescriptionExtensionAtoms of a format description, that the
// subtype's codec string comes from.
private func codecConfigurationAtomKey(_ subtype: UInt32) -> Swift.String? {
    switch subtype {
    case CodecFourCC.avc1, CodecFourCC.cavc:
        return "avcC"
    case CodecFourCC.hvc1, CodecFourCC.muxa, CodecFourCC.chvc:
        return "hvcC"
    case CodecFourCC.dvh1, CodecFourCC.cdh1:
        return "dvcC"
    #if ENABLE_AV1
    case CodecFourCC.av01:
        return "av1C"
    #endif
    default:
        return nil
    }
}

// The number of the extension that protected content keeps its unprotected media subtype in.
private func originalFormat(of formatDescription: CMFormatDescription) -> CFNumber? {
    let key = CoreMediaSoftLink.kCMFormatDescriptionExtension_ProtectedContentOriginalFormat ?? "CommonEncryptionOriginalFormat" as CFString
    // An extension of another type is not an original format: as? CFNumber succeeds for any CoreFoundation object, so the
    // type is checked first.
    guard let value = CMFormatDescriptionGetExtension(formatDescription, extensionKey: key), CFGetTypeID(value) == CFNumberGetTypeID(),
        let number = value as? CFNumber
    else {
        return nil
    }
    return number
}

// What CFNumberGetValue(number, kCFNumberSInt32Type, &value) stores in value, with or without the lossy conversion it reports
// (CFNumberGetValue takes a pointer, which is unsafe). An integer keeps its low 32 bits. A floating point number with a
// fraction is truncated and saturates, and a whole one wraps through its 64 bit integer, up to the magnitude below, past
// which it saturates. NaN is zero.
private func int32Value(_ number: CFNumber) -> Int32 {
    let wrappingLimit = 0x1p55
    let integer = number as NSNumber
    guard CFNumberIsFloatType(number) else {
        return Int32(truncatingIfNeeded: integer.int64Value)
    }
    let value = integer.doubleValue
    if value.isNaN {
        return 0
    }
    let truncated = value.rounded(.towardZero)
    if truncated == value, abs(value) < wrappingLimit {
        return Int32(truncatingIfNeeded: Int64(value))
    }
    if truncated >= Double(Int32.max) {
        return Int32.max
    }
    if truncated <= Double(Int32.min) {
        return Int32.min
    }
    return Int32(truncated)
}

func formatDescriptionIsProtected(_ formatDescription: CMFormatDescription?) -> Bool {
    guard let formatDescription else {
        return false
    }
    // Only protected content has the original format key.
    return originalFormat(of: formatDescription) != nil
}

extension WebCore {
    /// The codec string of the format description's media subtype, or of its original format if it is protected.
    @cxx
    @implementation
    public static func codecFromFormatDescription(_ formatDescription: CMFormatDescription?) -> WTF.String {
        guard let formatDescription else {
            return WTF.String("")
        }

        var subtype = CMFormatDescriptionGetMediaSubType(formatDescription)
        if let originalFormat = originalFormat(of: formatDescription) {
            subtype = UInt32(bitPattern: int32Value(originalFormat))
        }

        var atom: Data?
        if let atomKey = codecConfigurationAtomKey(subtype),
            let atoms = CMFormatDescriptionGetExtension(
                formatDescription,
                extensionKey: CoreMediaSoftLink.kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
            ) as? NSDictionary
        {
            atom = atoms[atomKey] as? Data
        }
        return codecString(subtype, atom)
    }
}

// Without the atom, or when it doesn't parse, the codec string is the bare codec name.
private func codecString(_ subtype: UInt32, _ atom: Data?) -> WTF.String {
    switch subtype {
    case CodecFourCC.avc1, CodecFourCC.cavc:
        guard let atom, case let record = parseAVCDecoderConfigurationRecord(atom.span), record.parsed else {
            return WTF.String(ASCIILiteral("avc1"))
        }
        let parameters = WebCore.AVCParameters(
            profileIDC: record.profileIDC,
            constraintsFlags: record.constraintsFlags,
            levelIDC: record.levelIDC
        )
        return WebCore.makeStringFromShortString(createAVCCodecParametersStringImpl(parameters))
    case CodecFourCC.hvc1, CodecFourCC.muxa, CodecFourCC.chvc:
        guard let atom, let fields = parseHEVCDecoderConfigurationRecord(CodecFourCC.hvc1, atom.span) else {
            return WTF.String(ASCIILiteral("hvc1"))
        }
        return WebCore.makeStringFromShortString(hevcCodecParametersShortString(fields))
    case CodecFourCC.dvh1, CodecFourCC.cdh1:
        guard let atom, case let record = parseDoViDecoderConfigurationRecord(atom.span), record.parsed else {
            return WTF.String(ASCIILiteral("dvh1"))
        }
        return WebCore.makeStringFromShortString(createDoViCodecParametersStringImpl(record.parameters))
    case CodecFourCC.mp4v:
        return WTF.String(ASCIILiteral("mp4v"))
    case CodecFourCC.vp09:
        return WTF.String(ASCIILiteral("vp09"))
    case CodecFourCC.ac3:
        return WTF.String(ASCIILiteral("ac-3"))
    case CodecFourCC.aac:
        return WTF.String(ASCIILiteral("mp4a.40.2"))
    case CodecFourCC.aach:
        return WTF.String(ASCIILiteral("mp4a.40.5"))
    case CodecFourCC.aacp:
        return WTF.String(ASCIILiteral("mp4a.40.29"))
    case CodecFourCC.aacl:
        return WTF.String(ASCIILiteral("mp4a.40.23"))
    case CodecFourCC.aace:
        return WTF.String(ASCIILiteral("mp4a.40.39"))
    case CodecFourCC.flac:
        return WTF.String(ASCIILiteral("flac"))
    case CodecFourCC.opus:
        return WTF.String(ASCIILiteral("opus"))
    case CodecFourCC.ec3, CodecFourCC.ecPlus3, CodecFourCC.qec3, CodecFourCC.ce3:
        return WTF.String(ASCIILiteral("ec-3"))
    case CodecFourCC.dts:
        return WTF.String(ASCIILiteral("dts"))
    #if ENABLE_AV1
    case CodecFourCC.av01:
        var fields = WebCore.AV1CodecFields()
        guard let atom, parseAV1DecoderConfigurationRecord(atom.span, into: &fields) else {
            return WTF.String(ASCIILiteral("av01"))
        }
        return WebCore.makeStringFromShortString(av1CodecParametersString(fields))
    #endif
    default:
        return WTF.String("")
    }
}

#endif // ENABLE_WEBCORE_SWIFT
