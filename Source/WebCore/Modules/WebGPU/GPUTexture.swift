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

internal import WebCore_Private.Core.GPUDevice
internal import WebCore_Private.Core.GPUTexture
internal import wtf

private func texelBlockCount(_ size: UInt32, _ blockSize: UInt32) -> UInt32 {
    size / blockSize + (size % blockSize == 0 ? 0 : 1)
}

/// The most mip levels a texture this size can have.
private func maxMipLevelCount(
    _ dimension: WebCore.GPUTextureDimension,
    _ width: UInt32,
    _ height: UInt32,
    _ depthOrArrayLayers: UInt32
) -> UInt32 {
    switch dimension {
    case ._1d:
        return 1
    case ._2d:
        return UInt32(UInt32.bitWidth - max(width, height).leadingZeroBitCount)
    case ._3d:
        return UInt32(UInt32.bitWidth - max(width, height, depthOrArrayLayers).leadingZeroBitCount)
    @unknown default:
        return 0
    }
}

extension WebCore.GPUTexture {
    @cxx
    @implementation
    func label() -> WTF.String {
        m_label
    }

    @cxx
    @implementation
    func destroy() {
        if isDestroyed() {
            return
        }
        m_isDestroyed = true
        setMemoryCost(0)
        m_backing.get().destroy()
        m_device.get().didChangeTextureMemoryCost(self)
    }

    @cxx
    @implementation
    func width() -> UInt32 {
        m_width
    }

    @cxx
    @implementation
    func height() -> UInt32 {
        m_height
    }

    @cxx
    @implementation
    func depthOrArrayLayers() -> UInt32 {
        m_depthOrArrayLayers
    }

    @cxx
    @implementation
    func mipLevelCount() -> UInt32 {
        m_mipLevelCount
    }

    @cxx
    @implementation
    func sampleCount() -> UInt32 {
        m_sampleCount
    }

    @cxx
    @implementation
    func dimension() -> WebCore.GPUTextureDimension {
        m_dimension
    }

    @cxx
    @implementation
    func usage() -> UInt32 {
        m_usage
    }

    @cxx
    @implementation
    static func aspectSpecificFormat(
        _ format: WebCore.GPUTextureFormat,
        _ aspect: WebCore.GPUTextureAspect
    ) -> WebCore.GPUTextureFormat {
        // https://gpuweb.github.io/gpuweb/#aspect-specific-format
        switch (aspect, format) {
        case (.StencilOnly, .Depth24plusStencil8), (.StencilOnly, .Depth32floatStencil8):
            return .Stencil8
        case (.DepthOnly, .Depth24plusStencil8):
            return .Depth24plus
        case (.DepthOnly, .Depth32floatStencil8):
            return .Depth32float
        default:
            return format
        }
    }

    @cxx
    @implementation
    static func texelBlockSize(_ format: WebCore.GPUTextureFormat) -> UInt32 {
        switch format {
        case .R8unorm, .R8snorm, .R8uint, .R8sint, .Stencil8:
            return 1
        case .R16unorm, .R16snorm, .R16uint, .R16sint, .R16float, .Rg8unorm, .Rg8snorm, .Rg8uint, .Rg8sint,
            .Depth16unorm:
            return 2
        case .R32float, .R32uint, .R32sint, .Rg16unorm, .Rg16snorm, .Rg16uint, .Rg16sint, .Rg16float,
            .Rgba8unorm, .Rgba8unormSRGB, .Rgba8snorm, .Rgba8uint, .Rgba8sint, .Bgra8unorm, .Bgra8unormSRGB,
            .Rgb10a2unorm, .Rg11b10ufloat, .Rgb9e5ufloat, .Rgb10a2uint, .Depth24plus, .Depth32float:
            return 4
        case .Rg32float, .Rg32uint, .Rg32sint, .Rgba16unorm, .Rgba16snorm, .Rgba16uint, .Rgba16sint,
            .Rgba16float, .Bc1RgbaUnorm, .Bc1RgbaUnormSRGB, .Bc4RUnorm, .Bc4RSnorm, .Etc2Rgb8unorm,
            .Etc2Rgb8unormSRGB, .Etc2Rgb8a1unorm, .Etc2Rgb8a1unormSRGB, .EacR11unorm, .EacR11snorm:
            return 8
        case .Rgba32float, .Rgba32uint, .Rgba32sint, .Bc2RgbaUnorm, .Bc2RgbaUnormSRGB, .Bc3RgbaUnorm,
            .Bc3RgbaUnormSRGB, .Bc5RgUnorm, .Bc5RgSnorm, .Bc6hRgbUfloat, .Bc6hRgbFloat, .Bc7RgbaUnorm,
            .Bc7RgbaUnormSRGB, .Etc2Rgba8unorm, .Etc2Rgba8unormSRGB, .EacRg11unorm, .EacRg11snorm,
            .Astc4x4Unorm, .Astc4x4UnormSRGB, .Astc5x4Unorm, .Astc5x4UnormSRGB, .Astc5x5Unorm,
            .Astc5x5UnormSRGB, .Astc6x5Unorm, .Astc6x5UnormSRGB, .Astc6x6Unorm, .Astc6x6UnormSRGB,
            .Astc8x5Unorm, .Astc8x5UnormSRGB, .Astc8x6Unorm, .Astc8x6UnormSRGB, .Astc8x8Unorm,
            .Astc8x8UnormSRGB, .Astc10x5Unorm, .Astc10x5UnormSRGB, .Astc10x6Unorm, .Astc10x6UnormSRGB,
            .Astc10x8Unorm, .Astc10x8UnormSRGB, .Astc10x10Unorm, .Astc10x10UnormSRGB, .Astc12x10Unorm,
            .Astc12x10UnormSRGB, .Astc12x12Unorm, .Astc12x12UnormSRGB:
            return 16
        default:
            return 0
        }
    }

    @cxx
    @implementation
    static func texelBlockWidth(_ format: WebCore.GPUTextureFormat) -> UInt32 {
        switch format {
        case .Bc1RgbaUnorm, .Bc1RgbaUnormSRGB, .Bc2RgbaUnorm, .Bc2RgbaUnormSRGB, .Bc3RgbaUnorm,
            .Bc3RgbaUnormSRGB, .Bc4RUnorm, .Bc4RSnorm, .Bc5RgUnorm, .Bc5RgSnorm, .Bc6hRgbUfloat, .Bc6hRgbFloat,
            .Bc7RgbaUnorm, .Bc7RgbaUnormSRGB, .Etc2Rgb8unorm, .Etc2Rgb8unormSRGB, .Etc2Rgb8a1unorm,
            .Etc2Rgb8a1unormSRGB, .Etc2Rgba8unorm, .Etc2Rgba8unormSRGB, .EacR11unorm, .EacR11snorm,
            .EacRg11unorm, .EacRg11snorm, .Astc4x4Unorm, .Astc4x4UnormSRGB:
            return 4
        case .Astc5x4Unorm, .Astc5x4UnormSRGB, .Astc5x5Unorm, .Astc5x5UnormSRGB:
            return 5
        case .Astc6x5Unorm, .Astc6x5UnormSRGB, .Astc6x6Unorm, .Astc6x6UnormSRGB:
            return 6
        case .Astc8x5Unorm, .Astc8x5UnormSRGB, .Astc8x6Unorm, .Astc8x6UnormSRGB, .Astc8x8Unorm,
            .Astc8x8UnormSRGB:
            return 8
        case .Astc10x5Unorm, .Astc10x5UnormSRGB, .Astc10x6Unorm, .Astc10x6UnormSRGB, .Astc10x8Unorm,
            .Astc10x8UnormSRGB, .Astc10x10Unorm, .Astc10x10UnormSRGB:
            return 10
        case .Astc12x10Unorm, .Astc12x10UnormSRGB, .Astc12x12Unorm, .Astc12x12UnormSRGB:
            return 12
        case .R8unorm, .R8snorm, .R8uint, .R8sint, .R16unorm, .R16snorm, .R16uint, .R16sint, .R16float,
            .Rg8unorm, .Rg8snorm, .Rg8uint, .Rg8sint, .R32float, .R32uint, .R32sint, .Rg16unorm, .Rg16snorm,
            .Rg16uint, .Rg16sint, .Rg16float, .Rgba8unorm, .Rgba8unormSRGB, .Rgba8snorm, .Rgba8uint,
            .Rgba8sint, .Bgra8unorm, .Bgra8unormSRGB, .Rgb10a2unorm, .Rg11b10ufloat, .Rgb9e5ufloat,
            .Rgb10a2uint, .Rg32float, .Rg32uint, .Rg32sint, .Rgba16unorm, .Rgba16snorm, .Rgba16uint,
            .Rgba16sint, .Rgba16float, .Rgba32float, .Rgba32uint, .Rgba32sint, .Stencil8, .Depth16unorm,
            .Depth24plus, .Depth24plusStencil8, .Depth32float, .Depth32floatStencil8:
            return 1
        default:
            return 0
        }
    }

    @cxx
    @implementation
    static func texelBlockHeight(_ format: WebCore.GPUTextureFormat) -> UInt32 {
        switch format {
        case .Bc1RgbaUnorm, .Bc1RgbaUnormSRGB, .Bc2RgbaUnorm, .Bc2RgbaUnormSRGB, .Bc3RgbaUnorm,
            .Bc3RgbaUnormSRGB, .Bc4RUnorm, .Bc4RSnorm, .Bc5RgUnorm, .Bc5RgSnorm, .Bc6hRgbUfloat, .Bc6hRgbFloat,
            .Bc7RgbaUnorm, .Bc7RgbaUnormSRGB, .Etc2Rgb8unorm, .Etc2Rgb8unormSRGB, .Etc2Rgb8a1unorm,
            .Etc2Rgb8a1unormSRGB, .Etc2Rgba8unorm, .Etc2Rgba8unormSRGB, .EacR11unorm, .EacR11snorm,
            .EacRg11unorm, .EacRg11snorm, .Astc4x4Unorm, .Astc4x4UnormSRGB, .Astc5x4Unorm, .Astc5x4UnormSRGB:
            return 4
        case .Astc5x5Unorm, .Astc5x5UnormSRGB, .Astc6x5Unorm, .Astc6x5UnormSRGB, .Astc8x5Unorm,
            .Astc8x5UnormSRGB, .Astc10x5Unorm, .Astc10x5UnormSRGB:
            return 5
        case .Astc6x6Unorm, .Astc6x6UnormSRGB, .Astc8x6Unorm, .Astc8x6UnormSRGB, .Astc10x6Unorm,
            .Astc10x6UnormSRGB:
            return 6
        case .Astc8x8Unorm, .Astc8x8UnormSRGB, .Astc10x8Unorm, .Astc10x8UnormSRGB:
            return 8
        case .Astc10x10Unorm, .Astc10x10UnormSRGB, .Astc12x10Unorm, .Astc12x10UnormSRGB:
            return 10
        case .Astc12x12Unorm, .Astc12x12UnormSRGB:
            return 12
        case .R8unorm, .R8snorm, .R8uint, .R8sint, .R16unorm, .R16snorm, .R16uint, .R16sint, .R16float,
            .Rg8unorm, .Rg8snorm, .Rg8uint, .Rg8sint, .R32float, .R32uint, .R32sint, .Rg16unorm, .Rg16snorm,
            .Rg16uint, .Rg16sint, .Rg16float, .Rgba8unorm, .Rgba8unormSRGB, .Rgba8snorm, .Rgba8uint,
            .Rgba8sint, .Bgra8unorm, .Bgra8unormSRGB, .Rgb10a2unorm, .Rg11b10ufloat, .Rgb9e5ufloat,
            .Rgb10a2uint, .Rg32float, .Rg32uint, .Rg32sint, .Rgba16unorm, .Rgba16snorm, .Rgba16uint,
            .Rgba16sint, .Rgba16float, .Rgba32float, .Rgba32uint, .Rgba32sint, .Stencil8, .Depth16unorm,
            .Depth24plus, .Depth24plusStencil8, .Depth32float, .Depth32floatStencil8:
            return 1
        default:
            return 0
        }
    }

    @cxx
    @implementation
    func estimatedMemoryCost() -> Int {
        if isDestroyed() {
            return 0
        }

        // A texture with impossible mip levels or samples is invalid, so it holds no memory. Checking this also bounds the loop below.
        if m_mipLevelCount > maxMipLevelCount(m_dimension, m_width, m_height, m_depthOrArrayLayers)
            || (m_sampleCount != 1 && m_sampleCount != 4)
        {
            return 0
        }

        // WebGPU does not expose allocation sizes, so estimate from its texture layout rules.
        let formatBytesPerBlock = Self.texelBlockSize(m_format)
        let bytesPerBlock =
            if formatBytesPerBlock != 0 {
                formatBytesPerBlock
            } else {
                Self.texelBlockSize(Self.aspectSpecificFormat(m_format, .DepthOnly))
                    + Self.texelBlockSize(Self.aspectSpecificFormat(m_format, .StencilOnly))
            }

        let blockWidth = Self.texelBlockWidth(m_format)
        let blockHeight = Self.texelBlockHeight(m_format)
        if bytesPerBlock == 0 || blockWidth == 0 || blockHeight == 0 {
            return 0
        }

        var result: UInt = 0
        var width = m_width
        var height = m_height
        var depthOrArrayLayers = m_depthOrArrayLayers
        for _ in 0..<m_mipLevelCount {
            let blockCount = checkedMultiply(UInt(texelBlockCount(width, blockWidth)), UInt(texelBlockCount(height, blockHeight)))
            let levelMemoryCost = checkedMultiply(
                checkedMultiply(checkedMultiply(blockCount, UInt(depthOrArrayLayers)), UInt(bytesPerBlock)),
                UInt(m_sampleCount)
            )
            guard let sum = checkedAdd(result, levelMemoryCost) else {
                return 0
            }
            result = sum

            width = width > 1 ? width / 2 : 1
            height = height > 1 ? height / 2 : 1
            if m_dimension == ._3d {
                depthOrArrayLayers = depthOrArrayLayers > 1 ? depthOrArrayLayers / 2 : 1
            }
        }

        return Int(bitPattern: result)
    }
}
