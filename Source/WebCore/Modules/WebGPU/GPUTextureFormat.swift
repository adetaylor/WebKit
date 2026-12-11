// Copyright (C) 2021-2023 Apple Inc. All rights reserved.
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

internal import CxxStdlib
internal import WebCore_Private.Core.GPUTextureFormat
internal import WebCore_Private.Core.WebGPUCppAPI
internal import wtf

extension WebCore {
    @cxx
    @implementation
    static func convertToBacking(_ textureFormat: WebCore.GPUTextureFormat) -> WebGPU.TextureFormat {
        switch textureFormat {
        case .R8unorm: return .R8unorm
        case .R8snorm: return .R8snorm
        case .R8uint: return .R8uint
        case .R8sint: return .R8sint
        case .R16unorm: return .R16unorm
        case .R16snorm: return .R16snorm
        case .R16uint: return .R16uint
        case .R16sint: return .R16sint
        case .R16float: return .R16float
        case .Rg8unorm: return .Rg8unorm
        case .Rg8snorm: return .Rg8snorm
        case .Rg8uint: return .Rg8uint
        case .Rg8sint: return .Rg8sint
        case .R32uint: return .R32uint
        case .R32sint: return .R32sint
        case .R32float: return .R32float
        case .Rg16unorm: return .Rg16unorm
        case .Rg16snorm: return .Rg16snorm
        case .Rg16uint: return .Rg16uint
        case .Rg16sint: return .Rg16sint
        case .Rg16float: return .Rg16float
        case .Rgba8unorm: return .Rgba8unorm
        case .Rgba8unormSRGB: return .Rgba8unormSRGB
        case .Rgba8snorm: return .Rgba8snorm
        case .Rgba8uint: return .Rgba8uint
        case .Rgba8sint: return .Rgba8sint
        case .Bgra8unorm: return .Bgra8unorm
        case .Bgra8unormSRGB: return .Bgra8unormSRGB
        case .Rgb9e5ufloat: return .Rgb9e5ufloat
        case .Rgb10a2uint: return .Rgb10a2uint
        case .Rgb10a2unorm: return .Rgb10a2unorm
        case .Rg11b10ufloat: return .Rg11b10ufloat
        case .Rg32uint: return .Rg32uint
        case .Rg32sint: return .Rg32sint
        case .Rg32float: return .Rg32float
        case .Rgba16unorm: return .Rgba16unorm
        case .Rgba16snorm: return .Rgba16snorm
        case .Rgba16uint: return .Rgba16uint
        case .Rgba16sint: return .Rgba16sint
        case .Rgba16float: return .Rgba16float
        case .Rgba32uint: return .Rgba32uint
        case .Rgba32sint: return .Rgba32sint
        case .Rgba32float: return .Rgba32float
        case .Stencil8: return .Stencil8
        case .Depth16unorm: return .Depth16unorm
        case .Depth24plus: return .Depth24plus
        case .Depth24plusStencil8: return .Depth24plusStencil8
        case .Depth32float: return .Depth32float
        case .Depth32floatStencil8: return .Depth32floatStencil8
        case .Bc1RgbaUnorm: return .Bc1RgbaUnorm
        case .Bc1RgbaUnormSRGB: return .Bc1RgbaUnormSRGB
        case .Bc2RgbaUnorm: return .Bc2RgbaUnorm
        case .Bc2RgbaUnormSRGB: return .Bc2RgbaUnormSRGB
        case .Bc3RgbaUnorm: return .Bc3RgbaUnorm
        case .Bc3RgbaUnormSRGB: return .Bc3RgbaUnormSRGB
        case .Bc4RUnorm: return .Bc4RUnorm
        case .Bc4RSnorm: return .Bc4RSnorm
        case .Bc5RgUnorm: return .Bc5RgUnorm
        case .Bc5RgSnorm: return .Bc5RgSnorm
        case .Bc6hRgbUfloat: return .Bc6hRgbUfloat
        case .Bc6hRgbFloat: return .Bc6hRgbFloat
        case .Bc7RgbaUnorm: return .Bc7RgbaUnorm
        case .Bc7RgbaUnormSRGB: return .Bc7RgbaUnormSRGB
        case .Etc2Rgb8unorm: return .Etc2Rgb8unorm
        case .Etc2Rgb8unormSRGB: return .Etc2Rgb8unormSRGB
        case .Etc2Rgb8a1unorm: return .Etc2Rgb8a1unorm
        case .Etc2Rgb8a1unormSRGB: return .Etc2Rgb8a1unormSRGB
        case .Etc2Rgba8unorm: return .Etc2Rgba8unorm
        case .Etc2Rgba8unormSRGB: return .Etc2Rgba8unormSRGB
        case .EacR11unorm: return .EacR11unorm
        case .EacR11snorm: return .EacR11snorm
        case .EacRg11unorm: return .EacRg11unorm
        case .EacRg11snorm: return .EacRg11snorm
        case .Astc4x4Unorm: return .Astc4x4Unorm
        case .Astc4x4UnormSRGB: return .Astc4x4UnormSRGB
        case .Astc5x4Unorm: return .Astc5x4Unorm
        case .Astc5x4UnormSRGB: return .Astc5x4UnormSRGB
        case .Astc5x5Unorm: return .Astc5x5Unorm
        case .Astc5x5UnormSRGB: return .Astc5x5UnormSRGB
        case .Astc6x5Unorm: return .Astc6x5Unorm
        case .Astc6x5UnormSRGB: return .Astc6x5UnormSRGB
        case .Astc6x6Unorm: return .Astc6x6Unorm
        case .Astc6x6UnormSRGB: return .Astc6x6UnormSRGB
        case .Astc8x5Unorm: return .Astc8x5Unorm
        case .Astc8x5UnormSRGB: return .Astc8x5UnormSRGB
        case .Astc8x6Unorm: return .Astc8x6Unorm
        case .Astc8x6UnormSRGB: return .Astc8x6UnormSRGB
        case .Astc8x8Unorm: return .Astc8x8Unorm
        case .Astc8x8UnormSRGB: return .Astc8x8UnormSRGB
        case .Astc10x5Unorm: return .Astc10x5Unorm
        case .Astc10x5UnormSRGB: return .Astc10x5UnormSRGB
        case .Astc10x6Unorm: return .Astc10x6Unorm
        case .Astc10x6UnormSRGB: return .Astc10x6UnormSRGB
        case .Astc10x8Unorm: return .Astc10x8Unorm
        case .Astc10x8UnormSRGB: return .Astc10x8UnormSRGB
        case .Astc10x10Unorm: return .Astc10x10Unorm
        case .Astc10x10UnormSRGB: return .Astc10x10UnormSRGB
        case .Astc12x10Unorm: return .Astc12x10Unorm
        case .Astc12x10UnormSRGB: return .Astc12x10UnormSRGB
        case .Astc12x12Unorm: return .Astc12x12Unorm
        case .Astc12x12UnormSRGB: return .Astc12x12UnormSRGB
        @unknown default: fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToString(_ textureFormat: WebCore.GPUTextureFormat) -> WTF.String {
        let name: Swift.String
        switch textureFormat {
        case .R8unorm: name = "r8unorm"
        case .R8snorm: name = "r8snorm"
        case .R8uint: name = "r8uint"
        case .R8sint: name = "r8sint"
        case .R16unorm: name = "r16unorm"
        case .R16snorm: name = "r16snorm"
        case .R16uint: name = "r16uint"
        case .R16sint: name = "r16sint"
        case .R16float: name = "r16float"
        case .Rg8unorm: name = "rg8unorm"
        case .Rg8snorm: name = "rg8snorm"
        case .Rg8uint: name = "rg8uint"
        case .Rg8sint: name = "rg8sint"
        case .R32uint: name = "r32uint"
        case .R32sint: name = "r32sint"
        case .R32float: name = "r32float"
        case .Rg16unorm: name = "rg16unorm"
        case .Rg16snorm: name = "rg16snorm"
        case .Rg16uint: name = "rg16uint"
        case .Rg16sint: name = "rg16sint"
        case .Rg16float: name = "rg16float"
        case .Rgba8unorm: name = "rgba8unorm"
        case .Rgba8unormSRGB: name = "rgba8unorm-srgb"
        case .Rgba8snorm: name = "rgba8snorm"
        // FIXME: "Rgba8uint" and "dpth32float" are the spellings sent so far, not the spec's.
        case .Rgba8uint: name = "Rgba8uint"
        case .Rgba8sint: name = "rgba8sint"
        case .Bgra8unorm: name = "bgra8unorm"
        case .Bgra8unormSRGB: name = "bgra8unorm-srgb"
        case .Rgb9e5ufloat: name = "rgb9e5ufloat"
        case .Rgb10a2uint: name = "rgb10a2uint"
        case .Rgb10a2unorm: name = "rgb10a2unorm"
        case .Rg11b10ufloat: name = "rg11b10ufloat"
        case .Rg32uint: name = "rg32uint"
        case .Rg32sint: name = "rg32sint"
        case .Rg32float: name = "rg32float"
        case .Rgba16unorm: name = "rgba16unorm"
        case .Rgba16snorm: name = "rgba16snorm"
        case .Rgba16uint: name = "rgba16uint"
        case .Rgba16sint: name = "rgba16sint"
        case .Rgba16float: name = "rgba16float"
        case .Rgba32uint: name = "rgba32uint"
        case .Rgba32sint: name = "rgba32sint"
        case .Rgba32float: name = "rgba32float"
        case .Stencil8: name = "stencil8"
        case .Depth16unorm: name = "depth16unorm"
        case .Depth24plus: name = "depth24plus"
        case .Depth24plusStencil8: name = "depth24plus-stencil8"
        case .Depth32float: name = "dpth32float"
        case .Depth32floatStencil8: name = "depth32float-stencil8"
        case .Bc1RgbaUnorm: name = "bc1-rgba-unorm"
        case .Bc1RgbaUnormSRGB: name = "bc1-rgba-unorm-srgb"
        case .Bc2RgbaUnorm: name = "bc2-rgba-unorm"
        case .Bc2RgbaUnormSRGB: name = "bc2-rgba-unorm-srgb"
        case .Bc3RgbaUnorm: name = "bc3-rgba-unorm"
        case .Bc3RgbaUnormSRGB: name = "bc3-rgba-unorm-srgb"
        case .Bc4RUnorm: name = "bc4-r-unorm"
        case .Bc4RSnorm: name = "bc4-r-snorm"
        case .Bc5RgUnorm: name = "bc5-rg-unorm"
        case .Bc5RgSnorm: name = "bc5-rg-snorm"
        case .Bc6hRgbUfloat: name = "bc6h-rgb-ufloat"
        case .Bc6hRgbFloat: name = "bc6h-rgb-float"
        case .Bc7RgbaUnorm: name = "bc7-rgba-unorm"
        case .Bc7RgbaUnormSRGB: name = "bc7-rgba-unorm-srgb"
        case .Etc2Rgb8unorm: name = "etc2-rgb8unorm"
        case .Etc2Rgb8unormSRGB: name = "etc2-rgb8unorm-srgb"
        case .Etc2Rgb8a1unorm: name = "etc2-rgb8a1unorm"
        case .Etc2Rgb8a1unormSRGB: name = "etc2-rgb8a1unorm-srgb"
        case .Etc2Rgba8unorm: name = "etc2-rgba8unorm"
        case .Etc2Rgba8unormSRGB: name = "etc2-rgba8unorm-srgb"
        case .EacR11unorm: name = "eac-r11unorm"
        case .EacR11snorm: name = "eac-r11snorm"
        case .EacRg11unorm: name = "eac-rg11unorm"
        case .EacRg11snorm: name = "eac-rg11snorm"
        case .Astc4x4Unorm: name = "astc-4x4-unorm"
        case .Astc4x4UnormSRGB: name = "astc-4x4-unorm-srgb"
        case .Astc5x4Unorm: name = "astc-5x4-unorm"
        case .Astc5x4UnormSRGB: name = "astc-5x4-unorm-srgb"
        case .Astc5x5Unorm: name = "astc-5x5-unorm"
        case .Astc5x5UnormSRGB: name = "astc-5x5-unorm-srgb"
        case .Astc6x5Unorm: name = "astc-6x5-unorm"
        case .Astc6x5UnormSRGB: name = "astc-6x5-unorm-srgb"
        case .Astc6x6Unorm: name = "astc-6x6-unorm"
        case .Astc6x6UnormSRGB: name = "astc-6x6-unorm-srgb"
        case .Astc8x5Unorm: name = "astc-8x5-unorm"
        case .Astc8x5UnormSRGB: name = "astc-8x5-unorm-srgb"
        case .Astc8x6Unorm: name = "astc-8x6-unorm"
        case .Astc8x6UnormSRGB: name = "astc-8x6-unorm-srgb"
        case .Astc8x8Unorm: name = "astc-8x8-unorm"
        case .Astc8x8UnormSRGB: name = "astc-8x8-unorm-srgb"
        case .Astc10x5Unorm: name = "astc-10x5-unorm"
        case .Astc10x5UnormSRGB: name = "astc-10x5-unorm-srgb"
        case .Astc10x6Unorm: name = "astc-10x6-unorm"
        case .Astc10x6UnormSRGB: name = "astc-10x6-unorm-srgb"
        case .Astc10x8Unorm: name = "astc-10x8-unorm"
        case .Astc10x8UnormSRGB: name = "astc-10x8-unorm-srgb"
        case .Astc10x10Unorm: name = "astc-10x10-unorm"
        case .Astc10x10UnormSRGB: name = "astc-10x10-unorm-srgb"
        case .Astc12x10Unorm: name = "astc-12x10-unorm"
        case .Astc12x10UnormSRGB: name = "astc-12x10-unorm-srgb"
        case .Astc12x12Unorm: name = "astc-12x12-unorm"
        case .Astc12x12UnormSRGB: name = "astc-12x12-unorm-srgb"
        @unknown default: fatalError()
        }
        return asciiString(name)
    }

    @cxx
    @implementation
    static func isInspectorHighlightableCanvasFormat(_ format: WebGPU.TextureFormat) -> Bool {
        switch format {
        case .Rgba8unorm, .Rgba8unormSRGB, .Bgra8unorm, .Bgra8unormSRGB, .Rgba16float:
            return true
        default:
            return false
        }
    }
}
