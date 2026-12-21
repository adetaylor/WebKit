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

#if ENABLE_WEBCORE_SWIFT

internal import CoreVideo
internal import CxxStdlib
internal import Foundation
internal import os
public import WebCore_Private.Core.CMParsingTypes
internal import WebCore_Private.Core.Logging
internal import wtf

private typealias SampleFormat = WebCore.PlanarImageConverter.SampleFormat
private typealias ChromaSubsampling = WebCore.PlanarImageConverter.ChromaSubsampling

/// The CoreVideo pixel formats WebKit converts and shares between processes, and the Y'CbCr formats of the planar image
/// converter.
///
/// Swift callers use these functions, and the C++ declarations below them are implemented by calling them.
public enum PixelFormats {
    /// A bi-planar or tri-planar Y'CbCr format: its subsampling, color samples, range and optional alpha samples.
    public struct YUVDescription {
        /// The CoreVideo format.
        public var pixelFormat: OSType
        /// How the chroma planes are subsampled.
        public var subsampling: WebCore.PlanarImageConverter.ChromaSubsampling
        /// The samples of the luma and chroma planes.
        public var color: WebCore.PlanarImageConverter.SampleFormat
        /// Whether the samples use the full range.
        public var isFullRange: Bool
        /// The samples of the alpha plane, or nil for a format without one.
        public var alpha: WebCore.PlanarImageConverter.SampleFormat?
    }

    // MARK: ShareableCVPixelFormat

    /// The ShareableCVPixelFormat of a CoreVideo format.
    ///
    /// Traps on a format with none.
    @inline(always)
    static func shareableFormat(_ format: OSType) -> WebCore.ShareableCVPixelFormat {
        let entry = shareableFormatTable[Int((format &* 0x43FE7F) >> 23)]
        guard OSType(truncatingIfNeeded: entry) == format,
            let result = WebCore.ShareableCVPixelFormat(rawValue: UInt8(truncatingIfNeeded: entry >> 32))
        else {
            fatalError("No ShareableCVPixelFormat for a pixel format")
        }
        return result
    }

    // A perfect hash: (format &* 0x43FE7F) >> 23 differs for each format coreVideoFormat(_:) returns. A slot holds a
    // format in its low 32 bits and its ShareableCVPixelFormat above them; every other slot holds Type_1Monochrome's entry,
    // which only slot 0 matches. A new format needs a multiplier that keeps the slots distinct, and the table made again.
    private static let shareableFormatTable: [UInt64] = [
        0x00_00000001, 0x01_00000002, 0x02_00000004, 0x00_00000001,
        0x03_00000008, 0x61_2D787630, 0x62_2D787632, 0x43_68646973,
        0x08_00000010, 0x00_00000001, 0x00_00000001, 0x44_66646973,
        0x0D_00000018, 0x00_00000001, 0x00_00000001, 0x4E_62703136,
        0x0F_00000020, 0x04_00000021, 0x05_00000022, 0x06_00000024,
        0x1B_76343038, 0x07_00000028, 0x00_00000001, 0x20_76333038,
        0x00_00000001, 0x00_00000001, 0x24_79343230, 0x00_00000001,
        0x1C_72343038, 0x00_00000001, 0x56_26526841, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x4D_76306138, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x49_78343434, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x0E_32344247, 0x00_00000001, 0x00_00000001, 0x0A_35353531,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x60_2D386630, 0x00_00000001, 0x54_62336138,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x32_6C313072, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x10_42475241, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x14_6C363472, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x13_62363461, 0x00_00000001, 0x00_00000001, 0x30_32433038,
        0x00_00000001, 0x00_00000001, 0x52_73763434, 0x00_00000001,
        0x2F_4C303038, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x18_5231306B, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x4A_78663230, 0x4B_78663232,
        0x3C_32433066, 0x3B_32433068, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x3A_4C303066, 0x39_4C303068, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x5B_26786630,
        0x00_00000001, 0x00_00000001, 0x26_61327679, 0x00_00000001,
        0x23_76343130, 0x00_00000001, 0x00_00000001, 0x15_62343872,
        0x00_00000001, 0x00_00000001, 0x22_76323130, 0x1A_32767579,
        0x00_00000001, 0x21_76323136, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x19_72323130, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x50_62703634, 0x28_34323066,
        0x40_72676734, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x27_34323076,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x5F_2D387630, 0x00_00000001, 0x55_26424741,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x2C_34343466, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x3E_52476641,
        0x41_62676734, 0x2B_34343476, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x1F_7234666C,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x38_32433136, 0x00_00000001,
        0x35_4C303130, 0x36_4C303132, 0x00_00000001, 0x37_4C303136,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x3F_67726234, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x09_4C353535, 0x00_00000001, 0x1D_79343038, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x59_26787630,
        0x5A_26787632, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x47_78343230, 0x48_78343232, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x33_77343061, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x34_7734306D, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x31_77333072, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x25_66343230, 0x53_73346173, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x58_26386630,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x51_73763232, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x16_62333261, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x4F_62747032, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x17_62313667, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x2E_79757666, 0x00_00000001,
        0x0C_4C353635, 0x1E_79343136, 0x00_00000001, 0x00_00000001,
        0x4C_78663434, 0x2D_79757673, 0x11_41424752, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x5D_26773372, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x0B_42353635, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x42_67627234, 0x00_00000001, 0x00_00000001,
        0x12_52474241, 0x5E_2D424741, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x5C_26623338, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x2A_34323266,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x29_34323276,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x57_26387630,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x45_68646570, 0x00_00000001, 0x3D_52476841,
        0x00_00000001, 0x46_66646570, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
        0x00_00000001, 0x00_00000001, 0x00_00000001, 0x00_00000001,
    ]

    /// The CoreVideo format of a ShareableCVPixelFormat, or 0 for a value outside the enumeration.
    public static func coreVideoFormat(_ format: WebCore.ShareableCVPixelFormat) -> OSType {
        switch format {
        case .Type_1Monochrome: return OSType(kCVPixelFormatType_1Monochrome)
        case .Type_2Indexed: return OSType(kCVPixelFormatType_2Indexed)
        case .Type_4Indexed: return OSType(kCVPixelFormatType_4Indexed)
        case .Type_8Indexed: return OSType(kCVPixelFormatType_8Indexed)
        case .Type_1IndexedGray_WhiteIsZero: return OSType(kCVPixelFormatType_1IndexedGray_WhiteIsZero)
        case .Type_2IndexedGray_WhiteIsZero: return OSType(kCVPixelFormatType_2IndexedGray_WhiteIsZero)
        case .Type_4IndexedGray_WhiteIsZero: return OSType(kCVPixelFormatType_4IndexedGray_WhiteIsZero)
        case .Type_8IndexedGray_WhiteIsZero: return OSType(kCVPixelFormatType_8IndexedGray_WhiteIsZero)
        case .Type_16BE555: return OSType(kCVPixelFormatType_16BE555)
        case .Type_16LE555: return OSType(kCVPixelFormatType_16LE555)
        case .Type_16LE5551: return OSType(kCVPixelFormatType_16LE5551)
        case .Type_16BE565: return OSType(kCVPixelFormatType_16BE565)
        case .Type_16LE565: return OSType(kCVPixelFormatType_16LE565)
        case .Type_24RGB: return OSType(kCVPixelFormatType_24RGB)
        case .Type_24BGR: return OSType(kCVPixelFormatType_24BGR)
        case .Type_32ARGB: return OSType(kCVPixelFormatType_32ARGB)
        case .Type_32BGRA: return OSType(kCVPixelFormatType_32BGRA)
        case .Type_32ABGR: return OSType(kCVPixelFormatType_32ABGR)
        case .Type_32RGBA: return OSType(kCVPixelFormatType_32RGBA)
        case .Type_64ARGB: return OSType(kCVPixelFormatType_64ARGB)
        case .Type_64RGBALE: return OSType(kCVPixelFormatType_64RGBALE)
        case .Type_48RGB: return OSType(kCVPixelFormatType_48RGB)
        case .Type_32AlphaGray: return OSType(kCVPixelFormatType_32AlphaGray)
        case .Type_16Gray: return OSType(kCVPixelFormatType_16Gray)
        case .Type_30RGB: return OSType(kCVPixelFormatType_30RGB)
        case .Type_30RGB_r210: return OSType(kCVPixelFormatType_30RGB_r210)
        case .Type_422YpCbCr8: return OSType(kCVPixelFormatType_422YpCbCr8)
        case .Type_4444YpCbCrA8: return OSType(kCVPixelFormatType_4444YpCbCrA8)
        case .Type_4444YpCbCrA8R: return OSType(kCVPixelFormatType_4444YpCbCrA8R)
        case .Type_4444AYpCbCr8: return OSType(kCVPixelFormatType_4444AYpCbCr8)
        case .Type_4444AYpCbCr16: return OSType(kCVPixelFormatType_4444AYpCbCr16)
        case .Type_4444AYpCbCrFloat: return OSType(kCVPixelFormatType_4444AYpCbCrFloat)
        case .Type_444YpCbCr8: return OSType(kCVPixelFormatType_444YpCbCr8)
        case .Type_422YpCbCr16: return OSType(kCVPixelFormatType_422YpCbCr16)
        case .Type_422YpCbCr10: return OSType(kCVPixelFormatType_422YpCbCr10)
        case .Type_444YpCbCr10: return OSType(kCVPixelFormatType_444YpCbCr10)
        case .Type_420YpCbCr8Planar: return OSType(kCVPixelFormatType_420YpCbCr8Planar)
        case .Type_420YpCbCr8PlanarFullRange: return OSType(kCVPixelFormatType_420YpCbCr8PlanarFullRange)
        case .Type_422YpCbCr_4A_8BiPlanar: return OSType(kCVPixelFormatType_422YpCbCr_4A_8BiPlanar)
        case .Type_420YpCbCr8BiPlanarVideoRange: return OSType(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        case .Type_420YpCbCr8BiPlanarFullRange: return OSType(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        case .Type_422YpCbCr8BiPlanarVideoRange: return OSType(kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange)
        case .Type_422YpCbCr8BiPlanarFullRange: return OSType(kCVPixelFormatType_422YpCbCr8BiPlanarFullRange)
        case .Type_444YpCbCr8BiPlanarVideoRange: return OSType(kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange)
        case .Type_444YpCbCr8BiPlanarFullRange: return OSType(kCVPixelFormatType_444YpCbCr8BiPlanarFullRange)
        case .Type_422YpCbCr8_yuvs: return OSType(kCVPixelFormatType_422YpCbCr8_yuvs)
        case .Type_422YpCbCr8FullRange: return OSType(kCVPixelFormatType_422YpCbCr8FullRange)
        case .Type_OneComponent8: return OSType(kCVPixelFormatType_OneComponent8)
        case .Type_TwoComponent8: return OSType(kCVPixelFormatType_TwoComponent8)
        case .Type_30RGBLEPackedWideGamut: return OSType(kCVPixelFormatType_30RGBLEPackedWideGamut)
        case .Type_ARGB2101010LEPacked: return OSType(kCVPixelFormatType_ARGB2101010LEPacked)
        case .Type_40ARGBLEWideGamut: return OSType(kCVPixelFormatType_40ARGBLEWideGamut)
        case .Type_40ARGBLEWideGamutPremultiplied: return OSType(kCVPixelFormatType_40ARGBLEWideGamutPremultiplied)
        case .Type_OneComponent10: return OSType(kCVPixelFormatType_OneComponent10)
        case .Type_OneComponent12: return OSType(kCVPixelFormatType_OneComponent12)
        case .Type_OneComponent16: return OSType(kCVPixelFormatType_OneComponent16)
        case .Type_TwoComponent16: return OSType(kCVPixelFormatType_TwoComponent16)
        case .Type_OneComponent16Half: return OSType(kCVPixelFormatType_OneComponent16Half)
        case .Type_OneComponent32Float: return OSType(kCVPixelFormatType_OneComponent32Float)
        case .Type_TwoComponent16Half: return OSType(kCVPixelFormatType_TwoComponent16Half)
        case .Type_TwoComponent32Float: return OSType(kCVPixelFormatType_TwoComponent32Float)
        case .Type_64RGBAHalf: return OSType(kCVPixelFormatType_64RGBAHalf)
        case .Type_128RGBAFloat: return OSType(kCVPixelFormatType_128RGBAFloat)
        case .Type_14Bayer_GRBG: return OSType(kCVPixelFormatType_14Bayer_GRBG)
        case .Type_14Bayer_RGGB: return OSType(kCVPixelFormatType_14Bayer_RGGB)
        case .Type_14Bayer_BGGR: return OSType(kCVPixelFormatType_14Bayer_BGGR)
        case .Type_14Bayer_GBRG: return OSType(kCVPixelFormatType_14Bayer_GBRG)
        case .Type_DisparityFloat16: return OSType(kCVPixelFormatType_DisparityFloat16)
        case .Type_DisparityFloat32: return OSType(kCVPixelFormatType_DisparityFloat32)
        case .Type_DepthFloat16: return OSType(kCVPixelFormatType_DepthFloat16)
        case .Type_DepthFloat32: return OSType(kCVPixelFormatType_DepthFloat32)
        case .Type_420YpCbCr10BiPlanarVideoRange: return OSType(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        case .Type_422YpCbCr10BiPlanarVideoRange: return OSType(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
        case .Type_444YpCbCr10BiPlanarVideoRange: return OSType(kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange)
        case .Type_420YpCbCr10BiPlanarFullRange: return OSType(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
        case .Type_422YpCbCr10BiPlanarFullRange: return OSType(kCVPixelFormatType_422YpCbCr10BiPlanarFullRange)
        case .Type_444YpCbCr10BiPlanarFullRange: return OSType(kCVPixelFormatType_444YpCbCr10BiPlanarFullRange)
        case .Type_420YpCbCr8VideoRange_8A_TriPlanar: return OSType(kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar)
        case .Type_16VersatileBayer: return OSType(kCVPixelFormatType_16VersatileBayer)
        case .Type_96VersatileBayerPacked12: return OSType(kCVPixelFormatType_96VersatileBayerPacked12)
        case .Type_64RGBA_DownscaledProResRAW: return OSType(kCVPixelFormatType_64RGBA_DownscaledProResRAW)
        case .Type_422YpCbCr16BiPlanarVideoRange: return OSType(kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange)
        case .Type_444YpCbCr16BiPlanarVideoRange: return OSType(kCVPixelFormatType_444YpCbCr16BiPlanarVideoRange)
        case .Type_444YpCbCr16VideoRange_16A_TriPlanar: return OSType(kCVPixelFormatType_444YpCbCr16VideoRange_16A_TriPlanar)
        case .Type_30RGBLE_8A_BiPlanar: return OSType(kCVPixelFormatType_30RGBLE_8A_BiPlanar)
        case .Type_Lossless_32BGRA: return OSType(kCVPixelFormatType_Lossless_32BGRA)
        case .Type_Lossless_64RGBAHalf: return OSType(kCVPixelFormatType_Lossless_64RGBAHalf)
        case .Type_Lossless_420YpCbCr8BiPlanarVideoRange: return OSType(kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarVideoRange)
        case .Type_Lossless_420YpCbCr8BiPlanarFullRange: return OSType(kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarFullRange)
        case .Type_Lossless_420YpCbCr10PackedBiPlanarVideoRange:
            return OSType(kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarVideoRange)
        case .Type_Lossless_422YpCbCr10PackedBiPlanarVideoRange:
            return OSType(kCVPixelFormatType_Lossless_422YpCbCr10PackedBiPlanarVideoRange)
        case .Type_Lossless_420YpCbCr10PackedBiPlanarFullRange:
            return OSType(kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarFullRange)
        case .Type_Lossless_30RGBLE_8A_BiPlanar: return OSType(kCVPixelFormatType_Lossless_30RGBLE_8A_BiPlanar)
        case .Type_Lossless_30RGBLEPackedWideGamut: return OSType(kCVPixelFormatType_Lossless_30RGBLEPackedWideGamut)
        case .Type_Lossy_32BGRA: return OSType(kCVPixelFormatType_Lossy_32BGRA)
        case .Type_Lossy_420YpCbCr8BiPlanarVideoRange: return OSType(kCVPixelFormatType_Lossy_420YpCbCr8BiPlanarVideoRange)
        case .Type_Lossy_420YpCbCr8BiPlanarFullRange: return OSType(kCVPixelFormatType_Lossy_420YpCbCr8BiPlanarFullRange)
        case .Type_Lossy_420YpCbCr10PackedBiPlanarVideoRange: return OSType(kCVPixelFormatType_Lossy_420YpCbCr10PackedBiPlanarVideoRange)
        case .Type_Lossy_422YpCbCr10PackedBiPlanarVideoRange: return OSType(kCVPixelFormatType_Lossy_422YpCbCr10PackedBiPlanarVideoRange)
        default:
            assertionFailure()
            return 0
        }
    }

    // MARK: Planar image converter formats

    // Computed, so that no use checks a lazy initializer.
    private static var eightBit: SampleFormat { SampleFormat(bitDepth: 8, isMSBAligned: false) }
    private static var tenBitMSB: SampleFormat { SampleFormat(bitDepth: 10, isMSBAligned: true) }
    private static var sixteenBit: SampleFormat { SampleFormat(bitDepth: 16, isMSBAligned: true) }

    private static func isSame(_ first: SampleFormat, _ second: SampleFormat) -> Bool {
        first.bitDepth == second.bitDepth && first.isMSBAligned == second.isMSBAligned
    }

    // A sample format as one of the three the entries use, so a lookup by fields is a switch.
    private enum Samples {
        case eight, tenMSB, sixteen, absent, unknown
    }

    @inline(always)
    private static func samples(_ format: SampleFormat) -> Samples {
        switch (format.bitDepth, format.isMSBAligned) {
        case (8, false): return .eight
        case (10, true): return .tenMSB
        case (16, true): return .sixteen
        default: return .unknown
        }
    }

    @inline(always)
    private static func alphaSamples(_ format: SampleFormat?) -> Samples {
        guard let format else {
            return .absent
        }
        return samples(format)
    }

    @inline(always)
    private static func makeEntry(
        _ pixelFormat: OSType,
        _ subsampling: ChromaSubsampling,
        _ color: SampleFormat,
        _ isFullRange: Bool,
        _ alpha: SampleFormat?
    ) -> YUVDescription {
        YUVDescription(pixelFormat: pixelFormat, subsampling: subsampling, color: color, isFullRange: isFullRange, alpha: alpha)
    }

    // Bi-planar Y'CbCr formats, and the tri-planar ones that add a full size alpha plane, by format.
    @inline(always)
    private static func definedEntry(_ format: OSType) -> YUVDescription? {
        switch format {
        case OSType(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange):
            return makeEntry(format, .HorizontalAndVertical, eightBit, false, nil)
        case OSType(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange):
            return makeEntry(format, .HorizontalAndVertical, eightBit, true, nil)
        case OSType(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange):
            return makeEntry(format, .HorizontalAndVertical, tenBitMSB, false, nil)
        case OSType(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange):
            return makeEntry(format, .HorizontalAndVertical, tenBitMSB, true, nil)
        case OSType(kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange):
            return makeEntry(format, .Horizontal, eightBit, false, nil)
        case OSType(kCVPixelFormatType_422YpCbCr8BiPlanarFullRange):
            return makeEntry(format, .Horizontal, eightBit, true, nil)
        case OSType(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange):
            return makeEntry(format, .Horizontal, tenBitMSB, false, nil)
        case OSType(kCVPixelFormatType_422YpCbCr10BiPlanarFullRange):
            return makeEntry(format, .Horizontal, tenBitMSB, true, nil)
        case OSType(kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange):
            return makeEntry(format, .None, eightBit, false, nil)
        case OSType(kCVPixelFormatType_444YpCbCr8BiPlanarFullRange):
            return makeEntry(format, .None, eightBit, true, nil)
        case OSType(kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange):
            return makeEntry(format, .None, tenBitMSB, false, nil)
        case OSType(kCVPixelFormatType_444YpCbCr10BiPlanarFullRange):
            return makeEntry(format, .None, tenBitMSB, true, nil)
        case OSType(kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar):
            return makeEntry(format, .HorizontalAndVertical, eightBit, false, eightBit)
        case OSType(kCVPixelFormatType_422YpCbCr8VideoRange_8A_TriPlanar):
            return makeEntry(format, .Horizontal, eightBit, false, eightBit)
        case OSType(kCVPixelFormatType_444YpCbCr8VideoRange_8A_TriPlanar):
            return makeEntry(format, .None, eightBit, false, eightBit)
        case OSType(kCVPixelFormatType_420YpCbCr10VideoRange_8A_TriPlanar):
            return makeEntry(format, .HorizontalAndVertical, tenBitMSB, false, eightBit)
        case OSType(kCVPixelFormatType_422YpCbCr10VideoRange_8A_TriPlanar):
            return makeEntry(format, .Horizontal, tenBitMSB, false, eightBit)
        case OSType(kCVPixelFormatType_444YpCbCr10VideoRange_8A_TriPlanar):
            return makeEntry(format, .None, tenBitMSB, false, eightBit)
        case OSType(kCVPixelFormatType_422YpCbCr10VideoRange_16A_TriPlanar):
            return makeEntry(format, .Horizontal, tenBitMSB, false, sixteenBit)
        case OSType(kCVPixelFormatType_444YpCbCr10VideoRange_16A_TriPlanar):
            return makeEntry(format, .None, tenBitMSB, false, sixteenBit)
        default:
            return nil
        }
    }

    // The same entries, by fields. Each combination is in one entry.
    @inline(always)
    private static func definedFormat(
        _ subsampling: ChromaSubsampling,
        _ color: Samples,
        _ isFullRange: Bool,
        _ alpha: Samples
    ) -> OSType? {
        switch (subsampling, color, isFullRange, alpha) {
        case (.HorizontalAndVertical, .eight, false, .absent): return OSType(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        case (.HorizontalAndVertical, .eight, true, .absent): return OSType(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        case (.HorizontalAndVertical, .tenMSB, false, .absent): return OSType(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        case (.HorizontalAndVertical, .tenMSB, true, .absent): return OSType(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
        case (.Horizontal, .eight, false, .absent): return OSType(kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange)
        case (.Horizontal, .eight, true, .absent): return OSType(kCVPixelFormatType_422YpCbCr8BiPlanarFullRange)
        case (.Horizontal, .tenMSB, false, .absent): return OSType(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
        case (.Horizontal, .tenMSB, true, .absent): return OSType(kCVPixelFormatType_422YpCbCr10BiPlanarFullRange)
        case (.None, .eight, false, .absent): return OSType(kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange)
        case (.None, .eight, true, .absent): return OSType(kCVPixelFormatType_444YpCbCr8BiPlanarFullRange)
        case (.None, .tenMSB, false, .absent): return OSType(kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange)
        case (.None, .tenMSB, true, .absent): return OSType(kCVPixelFormatType_444YpCbCr10BiPlanarFullRange)
        case (.HorizontalAndVertical, .eight, false, .eight): return OSType(kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar)
        case (.Horizontal, .eight, false, .eight): return OSType(kCVPixelFormatType_422YpCbCr8VideoRange_8A_TriPlanar)
        case (.None, .eight, false, .eight): return OSType(kCVPixelFormatType_444YpCbCr8VideoRange_8A_TriPlanar)
        case (.HorizontalAndVertical, .tenMSB, false, .eight): return OSType(kCVPixelFormatType_420YpCbCr10VideoRange_8A_TriPlanar)
        case (.Horizontal, .tenMSB, false, .eight): return OSType(kCVPixelFormatType_422YpCbCr10VideoRange_8A_TriPlanar)
        case (.None, .tenMSB, false, .eight): return OSType(kCVPixelFormatType_444YpCbCr10VideoRange_8A_TriPlanar)
        case (.Horizontal, .tenMSB, false, .sixteen): return OSType(kCVPixelFormatType_422YpCbCr10VideoRange_16A_TriPlanar)
        case (.None, .tenMSB, false, .sixteen): return OSType(kCVPixelFormatType_444YpCbCr10VideoRange_16A_TriPlanar)
        default: return nil
        }
    }

    // Tri-planar formats CoreVideo doesn't define, registered by WebKit: 'W', then 'f' or 'v' for full or video range, '0',
    // '2' or '4' for 4:2:0, 4:2:2 or 4:4:4, and '8' or 's' for 8-bit alpha or 16-bit alpha. They are numbered 0 to 6:
    // Wf08, Wf28, Wf48, Wv0s, Wf0s, Wf2s, Wf4s.
    //
    // These tables must agree on the number of each format: registeredEntry (index to entry), registeredIndex(of:) (FourCC
    // to index) and registeredIndex(_:_:_:_:) (subsampling, samples and range to index), registeredCount, the list of
    // names above, and the pixelFormatWK... constants of PlanarImageConverterCV.h, which Swift names here. A new
    // format is added to all of them.
    private static let registeredCount = 7

    @inline(always)
    private static func registeredEntry(_ index: Int) -> YUVDescription {
        switch index {
        case 0:
            return makeEntry(
                WebCore.pixelFormatWK420YpCbCr8FullRange8ATriPlanar,
                .HorizontalAndVertical,
                eightBit,
                true,
                eightBit
            )
        case 1:
            return makeEntry(
                WebCore.pixelFormatWK422YpCbCr8FullRange8ATriPlanar,
                .Horizontal,
                eightBit,
                true,
                eightBit
            )
        case 2:
            return makeEntry(
                WebCore.pixelFormatWK444YpCbCr8FullRange8ATriPlanar,
                .None,
                eightBit,
                true,
                eightBit
            )
        case 3:
            return makeEntry(
                WebCore.pixelFormatWK420YpCbCr10VideoRange16ATriPlanar,
                .HorizontalAndVertical,
                tenBitMSB,
                false,
                tenBitMSB
            )
        case 4:
            return makeEntry(
                WebCore.pixelFormatWK420YpCbCr10FullRange16ATriPlanar,
                .HorizontalAndVertical,
                tenBitMSB,
                true,
                tenBitMSB
            )
        case 5:
            return makeEntry(
                WebCore.pixelFormatWK422YpCbCr10FullRange16ATriPlanar,
                .Horizontal,
                tenBitMSB,
                true,
                tenBitMSB
            )
        default:
            return makeEntry(
                WebCore.pixelFormatWK444YpCbCr10FullRange16ATriPlanar,
                .None,
                tenBitMSB,
                true,
                tenBitMSB
            )
        }
    }

    @inline(always)
    private static func registeredIndex(of format: OSType) -> Int? {
        switch format {
        case WebCore.pixelFormatWK420YpCbCr8FullRange8ATriPlanar: return 0
        case WebCore.pixelFormatWK422YpCbCr8FullRange8ATriPlanar: return 1
        case WebCore.pixelFormatWK444YpCbCr8FullRange8ATriPlanar: return 2
        case WebCore.pixelFormatWK420YpCbCr10VideoRange16ATriPlanar: return 3
        case WebCore.pixelFormatWK420YpCbCr10FullRange16ATriPlanar: return 4
        case WebCore.pixelFormatWK422YpCbCr10FullRange16ATriPlanar: return 5
        case WebCore.pixelFormatWK444YpCbCr10FullRange16ATriPlanar: return 6
        default: return nil
        }
    }

    @inline(always)
    private static func registeredIndex(
        _ subsampling: ChromaSubsampling,
        _ color: Samples,
        _ isFullRange: Bool,
        _ alpha: Samples
    ) -> Int? {
        switch (subsampling, color, isFullRange, alpha) {
        case (.HorizontalAndVertical, .eight, true, .eight): return 0
        case (.Horizontal, .eight, true, .eight): return 1
        case (.None, .eight, true, .eight): return 2
        case (.HorizontalAndVertical, .tenMSB, false, .tenMSB): return 3
        case (.HorizontalAndVertical, .tenMSB, true, .tenMSB): return 4
        case (.Horizontal, .tenMSB, true, .tenMSB): return 5
        case (.None, .tenMSB, true, .tenMSB): return 6
        default: return nil
        }
    }

    // A sample of the format holding eightBitValue scaled to its bit depth.
    private static func sampleValue(_ format: SampleFormat, _ eightBitValue: UInt32) -> UInt16 {
        var value = eightBitValue << (UInt32(format.bitDepth) - 8)
        if format.isMSBAligned {
            value <<= 16 - UInt32(format.bitDepth)
        }
        return UInt16(truncatingIfNeeded: value)
    }

    private static func maximumSampleValue(_ format: SampleFormat) -> UInt16 {
        var value = (UInt32(1) << UInt32(format.bitDepth)) - 1
        if format.isMSBAligned {
            value <<= 16 - UInt32(format.bitDepth)
        }
        return UInt16(truncatingIfNeeded: value)
    }

    private static func planeDescription(
        _ format: SampleFormat,
        _ blackSamples: [UInt16],
        _ horizontalSubsampling: Int,
        _ verticalSubsampling: Int
    ) -> [Swift.String: Any] {
        let sampleSize = format.bitDepth > 8 ? 2 : 1
        var blackBlock = Data()
        for sample in blackSamples {
            blackBlock.append(UInt8(truncatingIfNeeded: sample))
            if sampleSize > 1 {
                blackBlock.append(UInt8(truncatingIfNeeded: sample >> 8))
            }
        }
        return [
            kCVPixelFormatBitsPerBlock as Swift.String: NSNumber(value: 8 * sampleSize * blackSamples.count),
            kCVPixelFormatBlackBlock as Swift.String: blackBlock as NSData,
            kCVPixelFormatHorizontalSubsampling as Swift.String: NSNumber(value: horizontalSubsampling),
            kCVPixelFormatVerticalSubsampling as Swift.String: NSNumber(value: verticalSubsampling),
        ]
    }

    private static func coreVideoDescription(_ entry: YUVDescription) -> CFDictionary? {
        guard let alpha = entry.alpha else {
            return nil
        }
        let lumaBlack = [sampleValue(entry.color, entry.isFullRange ? 0 : 16)]
        let chromaBlack = [sampleValue(entry.color, 128), sampleValue(entry.color, 128)]
        let opaqueAlpha = [maximumSampleValue(alpha)]
        let horizontalChromaFactor = entry.subsampling == .None ? 1 : 2
        let verticalChromaFactor = entry.subsampling == .HorizontalAndVertical ? 2 : 1
        let description: [Swift.String: Any] = [
            kCVPixelFormatConstant as Swift.String: NSNumber(value: entry.pixelFormat),
            kCVPixelFormatComponentRange as Swift.String:
                (entry.isFullRange ? kCVPixelFormatComponentRange_FullRange : kCVPixelFormatComponentRange_VideoRange) as Swift.String,
            kCVPixelFormatContainsYCbCr as Swift.String: true,
            kCVPixelFormatContainsRGB as Swift.String: false,
            kCVPixelFormatContainsAlpha as Swift.String: true,
            kCVPixelFormatBitsPerComponent as Swift.String: NSNumber(value: entry.color.bitDepth),
            kCVPixelFormatPlanes as Swift.String: [
                planeDescription(entry.color, lumaBlack, 1, 1),
                planeDescription(entry.color, chromaBlack, horizontalChromaFactor, verticalChromaFactor),
                planeDescription(alpha, opaqueAlpha, 1, 1),
            ],
        ]
        return description as CFDictionary
    }

    // Registration only applies to the calling process, and a FourCC CoreVideo already knows keeps its description. A
    // format whose registered description isn't ours is not used. Bit i is set where registered format i is ours. A static
    // let runs once, on the first use, in any thread, and is read only after a lookup misses the defined formats.
    private static let registeredAvailability: UInt32 = {
        var availability: UInt32 = 0
        for index in 0..<registeredCount {
            let entry = registeredEntry(index)
            guard let description = coreVideoDescription(entry) else {
                continue
            }
            CVPixelFormatDescriptionRegisterDescriptionWithPixelFormatType(description, entry.pixelFormat)
            let registered = CVPixelFormatDescriptionCreateWithPixelFormatType(kCFAllocatorDefault, entry.pixelFormat)
            let isAvailable = registered.map { CFEqual($0, description) } ?? false
            if isAvailable {
                availability |= UInt32(1) &<< UInt32(index)
            } else {
                WebCore.LogChannel.Media().releaseLog
                    .error(
                        "PlanarImageConverter: pixel format '\(fourCCString(entry.pixelFormat), privacy: .public)' is already registered with another description"
                    )
            }
        }
        return availability
    }()

    // The defined entry that has the format, then the registered one whose description is ours.
    @inline(always)
    private static func findEntry(_ format: OSType) -> YUVDescription? {
        if let entry = definedEntry(format) {
            return entry
        }
        let availability = registeredAvailability
        guard let index = registeredIndex(of: format), availability & (UInt32(1) &<< UInt32(index)) != 0 else {
            return nil
        }
        return registeredEntry(index)
    }

    @inline(always)
    fileprivate static func findFormat(
        _ subsampling: ChromaSubsampling,
        _ color: SampleFormat,
        _ isFullRange: Bool,
        _ alpha: SampleFormat?
    ) -> OSType? {
        let colorSamples = samples(color)
        let alphaCode = alphaSamples(alpha)
        if let format = definedFormat(subsampling, colorSamples, isFullRange, alphaCode) {
            return format
        }
        let availability = registeredAvailability
        guard let index = registeredIndex(subsampling, colorSamples, isFullRange, alphaCode),
            availability & (UInt32(1) &<< UInt32(index)) != 0
        else {
            return nil
        }
        return registeredEntry(index).pixelFormat
    }

    /// The description of a Y'CbCr format, or nil for one the converter doesn't know.
    public static func yuvDescription(of format: OSType) -> YUVDescription? {
        findEntry(format)
    }

    /// The description of a Y'CbCr format, for C++.
    @inline(always)
    static func lookupDescription(_ format: OSType) -> WebCore.PlanarImageConverter.YUVPixelFormatLookup {
        var lookup = WebCore.PlanarImageConverter.YUVPixelFormatLookup()
        guard let entry = findEntry(format) else {
            return lookup
        }
        lookup.found = true
        lookup.description.pixelFormat = entry.pixelFormat
        lookup.description.subsampling = entry.subsampling
        lookup.description.color = entry.color
        lookup.description.isFullRange = entry.isFullRange
        if let alpha = entry.alpha {
            lookup.description.alpha = WebCore.PlanarImageConverter.OptionalSampleFormat(alpha)
        }
        return lookup
    }

    /// The format with the subsampling, color samples, range and alpha, or nil.
    public static func pixelFormat(
        subsampling: WebCore.PlanarImageConverter.ChromaSubsampling,
        color: WebCore.PlanarImageConverter.SampleFormat,
        isFullRange: Bool,
        alpha: WebCore.PlanarImageConverter.SampleFormat? = nil
    ) -> OSType? {
        findFormat(subsampling, color, isFullRange, alpha)
    }

    /// Whether the format is one WebKit registers with CoreVideo.
    ///
    /// VideoToolbox and AVFoundation don't support them.
    public static func isRegistered(_ format: OSType) -> Bool {
        registeredIndex(of: format) != nil
    }

    /// The color sample format of the pixel buffer formats that hold samples of the format without loss. 12-bit samples
    /// use the 10-bit formats: stored MSB aligned, all 12 bits are kept.
    public static func pixelBufferSampleFormat(
        for format: WebCore.PlanarImageConverter.SampleFormat
    ) -> WebCore.PlanarImageConverter.SampleFormat? {
        switch format.bitDepth {
        case 8: return eightBit
        case 10, 12: return tenBitMSB
        default: return nil
        }
    }

    /// The nearest Y'CbCr format with alpha that VideoToolbox reads and handles properly; formats without alpha map to
    /// themselves.
    public static func nearestCVPixelFormat(_ format: OSType) -> OSType {
        guard let description = yuvDescription(of: format), description.alpha != nil,
            !(isSame(description.color, eightBit) && !description.isFullRange)
        else {
            return format
        }
        // CoreVideo has no 4:2:0 format with > 8-bit alpha.
        let subsampling: WebCore.PlanarImageConverter.ChromaSubsampling =
            description.subsampling == .HorizontalAndVertical ? .Horizontal : description.subsampling
        let nearest = pixelFormat(subsampling: subsampling, color: tenBitMSB, isFullRange: false, alpha: sixteenBit)
        assert(nearest != nil)
        return nearest ?? format
    }

    /// The Y'CbCr format with the subsampling, bit depth and range of the format and an alpha plane.
    ///
    /// The alpha plane has the format's bit depth, or 16-bit where there is none; formats with alpha map to themselves. It
    /// can be a format WebKit registers with CoreVideo.
    public static func pixelFormatWithAlpha(_ format: OSType) -> OSType? {
        guard let description = yuvDescription(of: format) else {
            return nil
        }
        if description.alpha != nil {
            return format
        }
        let subsampling = description.subsampling
        let color = description.color
        let isFullRange = description.isFullRange
        return pixelFormat(subsampling: subsampling, color: color, isFullRange: isFullRange, alpha: color)
            ?? pixelFormat(subsampling: subsampling, color: color, isFullRange: isFullRange, alpha: sixteenBit)
    }

    /// The Y'CbCr format with the subsampling, bit depth and range of the format and no alpha plane.
    public static func pixelFormatWithoutAlpha(_ format: OSType) -> OSType? {
        guard let description = yuvDescription(of: format) else {
            return nil
        }
        return pixelFormat(
            subsampling: description.subsampling,
            color: description.color,
            isFullRange: description.isFullRange
        )
    }
}

/// The four characters of a FourCC, for a log message.
func fourCCString(_ value: OSType) -> Swift.String {
    Swift.String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }, as: Unicode.UTF8.self)
}

// MARK: C++ entry points

extension WebCore {
    /// The C++ ShareableCVPixelFormat of a CoreVideo format.
    @cxx
    @implementation
    public static func fromCVPixelFormat(_ format: OSType) -> WebCore.ShareableCVPixelFormat {
        PixelFormats.shareableFormat(format)
    }

    /// The CoreVideo format of a C++ ShareableCVPixelFormat.
    @cxx
    @implementation
    public static func toCVPixelFormat(_ format: WebCore.ShareableCVPixelFormat) -> OSType {
        PixelFormats.coreVideoFormat(format)
    }
}

extension WebCore.PlanarImageConverter {
    /// The description of a Y'CbCr format, for C++.
    @cxx
    @implementation
    public static func lookupYUVPixelFormatDescription(_ format: OSType) -> YUVPixelFormatLookup {
        PixelFormats.lookupDescription(format)
    }

    /// The Y'CbCr format with the subsampling, samples, range and alpha, for C++.
    @cxx
    @implementation
    public static func pixelFormat(
        _ subsampling: ChromaSubsampling,
        _ color: SampleFormat,
        _ isFullRange: Bool,
        _ alpha: OptionalSampleFormat
    ) -> OptionalPixelFormat {
        guard let format = PixelFormats.findFormat(subsampling, color, isFullRange, Optional(fromCxx: alpha)) else {
            return OptionalPixelFormat()
        }
        return OptionalPixelFormat(format)
    }

    /// Whether WebKit registers the format with CoreVideo, for C++.
    @cxx
    @implementation
    public static func isRegisteredPixelFormat(_ format: OSType) -> Bool {
        PixelFormats.isRegistered(format)
    }

    /// The pixel buffer sample format that holds the samples without loss, for C++.
    @cxx
    @implementation
    public static func pixelBufferSampleFormat(_ format: SampleFormat) -> OptionalSampleFormat {
        guard let sampleFormat = PixelFormats.pixelBufferSampleFormat(for: format) else {
            return OptionalSampleFormat()
        }
        return OptionalSampleFormat(sampleFormat)
    }
}

extension WebCore.PixelBufferConverter {
    /// The nearest Y'CbCr format with alpha that VideoToolbox handles properly, for C++.
    @cxx
    @implementation
    public static func nearestCVPixelFormat(_ format: OSType) -> OSType {
        PixelFormats.nearestCVPixelFormat(format)
    }

    /// The Y'CbCr format with an alpha plane, for C++.
    @cxx
    @implementation
    public static func pixelFormatWithAlpha(_ format: OSType) -> WebCore.PlanarImageConverter.OptionalPixelFormat {
        guard let result = PixelFormats.pixelFormatWithAlpha(format) else {
            return WebCore.PlanarImageConverter.OptionalPixelFormat()
        }
        return WebCore.PlanarImageConverter.OptionalPixelFormat(result)
    }

    /// The Y'CbCr format without an alpha plane, for C++.
    @cxx
    @implementation
    public static func pixelFormatWithoutAlpha(_ format: OSType) -> WebCore.PlanarImageConverter.OptionalPixelFormat {
        guard let result = PixelFormats.pixelFormatWithoutAlpha(format) else {
            return WebCore.PlanarImageConverter.OptionalPixelFormat()
        }
        return WebCore.PlanarImageConverter.OptionalPixelFormat(result)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
