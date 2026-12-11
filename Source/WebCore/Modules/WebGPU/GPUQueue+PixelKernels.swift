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

// FIXME: Remove this import, which the views' safe Span overloads need, when WebKit no longer builds its Swift with Swift 6.3.
private import Cxx
internal import WebCore_Private.Core.GPUQueue
internal import WebCore_Private.Core.GPUTextureFormat
internal import WebCore_Private.Core.PixelBufferSwiftBridge
internal import wtf.Assertions

extension WebCore {
    @cxx
    @implementation
    static func clipTo8bitsPerChannel(_ data: WebCore.PixelBytes, _ bitsPerComponent: Int) -> WebCore.GPUQueueImageBytes {
        let bytes: Span<UInt8> = data.span()
        return clippedTo8bitsPerChannel(bytes, bitsPerComponent: bitsPerComponent)
    }

    @cxx
    @implementation
    static func copyToDestinationFormat(
        _ rgbaBytes: WebCore.PixelBytes,
        _ format: WebCore.GPUTextureFormat,
        _ rows: Int,
        _ flipY: Bool,
        _ premultiplyAlpha: Bool,
        _ sourceX: UInt32,
        _ sourceY: UInt32
    ) -> WebCore.GPUQueueImageBytes {
        let bytes: Span<UInt8> = rgbaBytes.span()
        let layout = ImageLayout(rows: rows, sourceX: sourceX, sourceY: sourceY)
        return convertedToDestinationFormat(bytes, format, layout, flipY: flipY, premultiplyAlpha: premultiplyAlpha)
    }
}

private func clippedTo8bitsPerChannel(_ data: Span<UInt8>, bitsPerComponent: Int) -> WebCore.GPUQueueImageBytes {
    if bitsPerComponent == 8 {
        WTFCrash()
    }

    var result = WebCore.GPUQueueImageBytes()
    let componentSize: Int
    switch bitsPerComponent {
    case 16:
        componentSize = 2
    case 32:
        componentSize = 4
    default:
        result.supported = false
        return result
    }

    let count = data.count / componentSize
    result.bytes.grow(count)
    var bytes: MutableSpan<UInt8> = result.bytes.mutableSpan()
    for i in 0..<count {
        bytes[i] = data[i * componentSize]
    }
    return result
}

private struct ImageLayout {
    let rows: Int
    let sourceX: UInt32
    let sourceY: UInt32
}

private enum ComponentType {
    case unorm8
    case float16
    case float32

    var size: Int {
        switch self {
        case .unorm8:
            1
        case .float16:
            2
        case .float32:
            4
        }
    }
}

// FIXME: https://bugs.webkit.org/show_bug.cgi?id=263692 - this code should be removed, it is to unblock
// compiler <-> pipeline dependencies
@inline(always)
private func convertRGBA8888ToRGB10A2(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> UInt32 {
    let r0 = UInt32(r) << 2 | UInt32(r) >> 6
    let g0 = UInt32(g) << 2 | UInt32(g) >> 6
    let b0 = UInt32(b) << 2 | UInt32(b) >> 6
    let a0 = UInt32(a) >> 6
    return r0 | g0 << 10 | b0 << 20 | a0 << 30
}

#if arch(arm64)
// Converts with fcvt: round to nearest even, NaN quieted. Float16 lowers to the same instruction.
@inline(always)
private func halfBits(_ value: Float) -> UInt16 {
    Swift.Float16(value).bitPattern
}

@inline(always)
private func float(halfBits bits: UInt16) -> Float {
    Float(Swift.Float16(bitPattern: bits))
}
#else
// Float16 does not exist on x86_64: the software conversion, which matches fcvt except that it leaves a signalling
// NaN half unquieted.
@inline(always)
private func halfBits(_ value: Float) -> UInt16 {
    let bits = value.bitPattern
    let sign = UInt16(truncatingIfNeeded: bits >> 16) & 0x8000
    let exponent = Int((bits >> 23) & 0xFF)
    let mantissa = bits & 0x7F_FFFF
    if exponent == 0xFF {
        return sign | 0x7C00 | (mantissa != 0 ? 0x200 | UInt16(truncatingIfNeeded: mantissa >> 13) : 0)
    }

    let halfExponent = exponent - 127 + 15
    if halfExponent >= 0x1F {
        return sign | 0x7C00
    }

    let significand: UInt32
    let shift: UInt32
    if halfExponent > 0 {
        significand = UInt32(halfExponent) << 23 | mantissa
        shift = 13
    } else {
        if halfExponent < -10 {
            return sign
        }
        significand = mantissa | 0x80_0000
        shift = UInt32(14 - halfExponent)
    }
    var result = significand >> shift
    let remainder = significand & ((1 << shift) - 1)
    let halfway: UInt32 = 1 << (shift - 1)
    if remainder > halfway || (remainder == halfway && result & 1 != 0) {
        result += 1
    }
    return sign | UInt16(truncatingIfNeeded: result)
}

@inline(always)
private func float(halfBits bits: UInt16) -> Float {
    let sign = UInt32(bits & 0x8000) << 16
    let exponent = UInt32(bits >> 10) & 0x1F
    let mantissa = UInt32(bits & 0x3FF)
    switch exponent {
    case 0x1F:
        return Float(bitPattern: sign | 0x7F80_0000 | mantissa << 13)
    case 0:
        return Float(bitPattern: sign | (Float(mantissa) * 0x1p-24).bitPattern)
    default:
        return Float(bitPattern: sign | (exponent + 112) << 23 | mantissa << 13)
    }
}
#endif

@inline(always)
private func storeFloat16(_ value: Float, atByte offset: Int, in data: inout MutableSpan<UInt8>) {
    let bits = halfBits(value)
    data[offset] = UInt8(truncatingIfNeeded: bits)
    data[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
}

@inline(always)
private func loadFloat16(atByte offset: Int, in data: borrowing MutableSpan<UInt8>) -> Float {
    float(halfBits: UInt16(data[offset]) | UInt16(data[offset + 1]) << 8)
}

@inline(always)
private func storeUInt32(_ value: UInt32, at index: Int, in data: inout MutableSpan<UInt8>) {
    data[4 * index] = UInt8(truncatingIfNeeded: value)
    data[4 * index + 1] = UInt8(truncatingIfNeeded: value >> 8)
    data[4 * index + 2] = UInt8(truncatingIfNeeded: value >> 16)
    data[4 * index + 3] = UInt8(truncatingIfNeeded: value >> 24)
}

@inline(always)
private func storeFloat32(_ value: Float, at index: Int, in data: inout MutableSpan<UInt8>) {
    storeUInt32(value.bitPattern, at: index, in: &data)
}

@inline(always)
private func loadFloat32(at index: Int, in data: borrowing MutableSpan<UInt8>) -> Float {
    Float(
        bitPattern: UInt32(data[4 * index]) | UInt32(data[4 * index + 1]) << 8 | UInt32(data[4 * index + 2]) << 16
            | UInt32(data[4 * index + 3]) << 24
    )
}

@inline(always)
private func normalized(_ byte: UInt8) -> Float {
    Float(byte) / 255
}

@inline(always)
private func premultiplied(_ color: UInt8, _ alpha: UInt8) -> UInt8 {
    UInt8(truncatingIfNeeded: UInt32(color) * UInt32(alpha) / 255)
}

// Truncates toward zero with no range trap, like static_cast<uint8_t>(float). The input is a color times an
// alpha times 1/255, in [0, 255.0001]: finite and non-negative, below 2^23.
// Adding 2^23 to the truncated value puts the integer in the low 23 mantissa bits, so the low byte of the bit pattern
// is the result.
@inline(always)
private func truncatedToUInt8(_ x: Float) -> UInt8 {
    UInt8(truncatingIfNeeded: (x.rounded(.towardZero) + 0x1p23).bitPattern)
}

private func premultiply(_ data: inout MutableSpan<UInt8>, _ type: ComponentType, sizeInBytes: Int) {
    // sizeInBytes is also the element count: every call site passes the byte count of the RGBA8 source, one element
    // per source byte. The one check below covers whole pixels (4 elements each) and
    // every element inside data, counted in the element type's unit: bytes for unorm8, and for float16 the halves,
    // data.count / 2, so data.count / 2 / 4 pixels, which is data.count / 8.
    let pixels = sizeInBytes / 4
    switch type {
    case .unorm8:
        if pixels * 4 != sizeInBytes || pixels > data.count / 4 {
            WTFCrash()
        }
        let inverseOneValue: Float = 1 / 255
        // The offset is a running wrapping sum, not 4 * pixel: the check above bounds it, and a bound the compiler can
        // follow through the loop leaves no per-access check.
        var i = 0
        for _ in 0..<pixels {
            let alpha = Float(data[i &+ 3])
            data[i] = truncatedToUInt8(Float(data[i]) * alpha * inverseOneValue)
            data[i &+ 1] = truncatedToUInt8(Float(data[i &+ 1]) * alpha * inverseOneValue)
            data[i &+ 2] = truncatedToUInt8(Float(data[i &+ 2]) * alpha * inverseOneValue)
            i &+= 4
        }
    case .float16:
        if pixels * 4 != sizeInBytes || pixels > data.count / 8 {
            WTFCrash()
        }
        var offset = 0
        for _ in 0..<pixels {
            let alpha = loadFloat16(atByte: offset &+ 6, in: data)
            storeFloat16(loadFloat16(atByte: offset, in: data) * alpha, atByte: offset, in: &data)
            storeFloat16(loadFloat16(atByte: offset &+ 2, in: data) * alpha, atByte: offset &+ 2, in: &data)
            storeFloat16(loadFloat16(atByte: offset &+ 4, in: data) * alpha, atByte: offset &+ 4, in: &data)
            offset &+= 8
        }
    case .float32:
        // No whole-pixel check covers this loop, so each access keeps its own.
        for i in stride(from: 0, to: sizeInBytes, by: 4) {
            let alpha = loadFloat32(at: i + 3, in: data)
            storeFloat32(loadFloat32(at: i, in: data) * alpha, at: i, in: &data)
            storeFloat32(loadFloat32(at: i + 1, in: data) * alpha, at: i + 1, in: &data)
            storeFloat32(loadFloat32(at: i + 2, in: data) * alpha, at: i + 2, in: &data)
        }
    }
}

private func flipAndPremultiply(
    _ data: inout MutableSpan<UInt8>,
    _ type: ComponentType,
    _ layout: ImageLayout,
    sizeInBytes: Int,
    flipY: Bool,
    premultiplyAlpha: Bool
) {
    if layout.rows == 0 || (!flipY && !premultiplyAlpha) {
        return
    }

    let widthInElements = data.count / type.size / layout.rows
    if premultiplyAlpha {
        if !widthInElements.isMultiple(of: 4) {
            WTFCrash()
        }
        premultiply(&data, type, sizeInBytes: sizeInBytes)
    }

    if flipY && layout.sourceX == 0 && layout.sourceY == 0 {
        let rowSize = widthInElements * type.size
        for y in 0..<layout.rows / 2 {
            let y0 = layout.rows - 1 - y
            for x in 0..<rowSize {
                data.swapAt(y0 * rowSize + x, y * rowSize + x)
            }
        }
    }
}

private func copyBytes(_ source: Span<UInt8>, into data: inout MutableSpan<UInt8>) {
    for i in 0..<source.count {
        data[i] = source[i]
    }
}

private func convertedToDestinationFormat(
    _ rgbaBytes: Span<UInt8>,
    _ format: WebCore.GPUTextureFormat,
    _ layout: ImageLayout,
    flipY: Bool,
    premultiplyAlpha: Bool
) -> WebCore.GPUQueueImageBytes {
    let sizeInBytes = rgbaBytes.count
    var result = WebCore.GPUQueueImageBytes()
    switch format {
    case .R8unorm:
        result.bytes.grow(sizeInBytes / 4)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            if premultiplyAlpha {
                data[pixel] = premultiplied(rgbaBytes[i], rgbaBytes[i + 3])
            } else {
                data[pixel] = rgbaBytes[i]
            }
        }

        flipAndPremultiply(&data, .unorm8, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    // 16-bit formats
    case .R16float:
        result.bytes.grow(sizeInBytes / 4 * 2)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            if premultiplyAlpha {
                storeFloat16(normalized(rgbaBytes[i]) * normalized(rgbaBytes[i + 3]), atByte: 2 * pixel, in: &data)
            } else {
                storeFloat16(normalized(rgbaBytes[i]), atByte: 2 * pixel, in: &data)
            }
        }

        flipAndPremultiply(&data, .float16, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    case .Rg8unorm:
        result.bytes.grow(sizeInBytes / 2)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            let o = 2 * pixel
            if premultiplyAlpha {
                data[o] = premultiplied(rgbaBytes[i], rgbaBytes[i + 3])
                data[o + 1] = premultiplied(rgbaBytes[i + 1], rgbaBytes[i + 3])
            } else {
                data[o] = rgbaBytes[i]
                data[o + 1] = rgbaBytes[i + 1]
            }
        }

        flipAndPremultiply(&data, .unorm8, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    // 32-bit formats
    case .R32float:
        if !sizeInBytes.isMultiple(of: 4) {
            WTFCrash()
        }
        result.bytes.grow(sizeInBytes)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            if premultiplyAlpha {
                storeFloat32(normalized(rgbaBytes[i]) * normalized(rgbaBytes[i + 3]), at: pixel, in: &data)
            } else {
                storeFloat32(normalized(rgbaBytes[i]), at: pixel, in: &data)
            }
        }

        flipAndPremultiply(&data, .float32, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    case .Rg16float:
        if !sizeInBytes.isMultiple(of: 2) {
            WTFCrash()
        }
        result.bytes.grow(sizeInBytes)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            let offset = 4 * pixel
            if premultiplyAlpha {
                storeFloat16(normalized(rgbaBytes[i]) * normalized(rgbaBytes[i + 3]), atByte: offset, in: &data)
                storeFloat16(normalized(rgbaBytes[i + 1]) * normalized(rgbaBytes[i + 3]), atByte: offset + 2, in: &data)
            } else {
                storeFloat16(normalized(rgbaBytes[i]), atByte: offset, in: &data)
                storeFloat16(normalized(rgbaBytes[i + 1]), atByte: offset + 2, in: &data)
            }
        }

        flipAndPremultiply(&data, .float16, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    case .Rgba8unorm, .Rgba8unormSRGB:
        if flipY || premultiplyAlpha || layout.sourceX != 0 || layout.sourceY != 0 {
            result.bytes.grow(sizeInBytes)
            var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
            copyBytes(rgbaBytes, into: &data)
            flipAndPremultiply(&data, .unorm8, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: premultiplyAlpha)
        }

    case .Bgra8unorm, .Bgra8unormSRGB:
        result.bytes.grow(sizeInBytes)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            data[i] = rgbaBytes[i + 2]
            data[i + 1] = rgbaBytes[i + 1]
            data[i + 2] = rgbaBytes[i]
            data[i + 3] = rgbaBytes[i + 3]
        }
        flipAndPremultiply(&data, .unorm8, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: premultiplyAlpha)

    case .Rgb10a2unorm:
        if !sizeInBytes.isMultiple(of: 4) {
            WTFCrash()
        }
        result.bytes.grow(sizeInBytes)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        if flipY || premultiplyAlpha || layout.sourceX != 0 || layout.sourceY != 0 {
            copyBytes(rgbaBytes, into: &data)
            flipAndPremultiply(&data, .unorm8, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: premultiplyAlpha)
            for pixel in 0..<(sizeInBytes + 3) / 4 {
                let i = 4 * pixel
                let packed = convertRGBA8888ToRGB10A2(data[i], data[i + 1], data[i + 2], data[i + 3])
                storeUInt32(packed, at: pixel, in: &data)
            }
        } else {
            for pixel in 0..<(sizeInBytes + 3) / 4 {
                let i = 4 * pixel
                let packed = convertRGBA8888ToRGB10A2(rgbaBytes[i], rgbaBytes[i + 1], rgbaBytes[i + 2], rgbaBytes[i + 3])
                storeUInt32(packed, at: pixel, in: &data)
            }
        }

    // 64-bit formats
    case .Rg32float:
        result.bytes.grow(sizeInBytes / 2 * 4)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for pixel in 0..<(sizeInBytes + 3) / 4 {
            let i = 4 * pixel
            let o = 2 * pixel
            if premultiplyAlpha {
                storeFloat32(normalized(rgbaBytes[i]) * normalized(rgbaBytes[i + 3]), at: o, in: &data)
                storeFloat32(normalized(rgbaBytes[i + 1]) * normalized(rgbaBytes[i + 3]), at: o + 1, in: &data)
            } else {
                storeFloat32(normalized(rgbaBytes[i]), at: o, in: &data)
                storeFloat32(normalized(rgbaBytes[i + 1]), at: o + 1, in: &data)
            }
        }

        flipAndPremultiply(&data, .float32, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: false)

    case .Rgba16float:
        result.bytes.grow(sizeInBytes * 2)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for i in 0..<sizeInBytes {
            storeFloat16(normalized(rgbaBytes[i]), atByte: 2 * i, in: &data)
        }

        flipAndPremultiply(&data, .float16, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: premultiplyAlpha)

    // 128-bit formats
    case .Rgba32float:
        result.bytes.grow(sizeInBytes * 4)
        var data: MutableSpan<UInt8> = result.bytes.mutableSpan()
        for i in 0..<sizeInBytes {
            storeFloat32(normalized(rgbaBytes[i]), at: i, in: &data)
        }

        flipAndPremultiply(&data, .float32, layout, sizeInBytes: sizeInBytes, flipY: flipY, premultiplyAlpha: premultiplyAlpha)

    // Formats which are not allowed
    case .R8snorm, .R8uint, .R8sint, .R16unorm, .R16snorm, .R16uint, .R16sint, .Rg8snorm, .Rg8uint, .Rg8sint, .R32uint,
        .R32sint, .Rg16unorm, .Rg16snorm, .Rg16uint, .Rg16sint, .Rgba32uint, .Rgba32sint, .Rgba8snorm, .Rgba8uint,
        .Rgba8sint, .Rgb9e5ufloat, .Rgb10a2uint, .Rg11b10ufloat, .Rg32uint, .Rg32sint, .Rgba16unorm, .Rgba16snorm,
        .Rgba16uint, .Rgba16sint, .Stencil8, .Depth16unorm, .Depth24plus, .Depth24plusStencil8, .Depth32float,
        .Depth32floatStencil8, .Bc1RgbaUnorm, .Bc1RgbaUnormSRGB, .Bc2RgbaUnorm, .Bc2RgbaUnormSRGB, .Bc3RgbaUnorm,
        .Bc3RgbaUnormSRGB, .Bc4RUnorm, .Bc4RSnorm, .Bc5RgUnorm, .Bc5RgSnorm, .Bc6hRgbUfloat, .Bc6hRgbFloat,
        .Bc7RgbaUnorm, .Bc7RgbaUnormSRGB, .Etc2Rgb8unorm, .Etc2Rgb8unormSRGB, .Etc2Rgb8a1unorm, .Etc2Rgb8a1unormSRGB,
        .Etc2Rgba8unorm, .Etc2Rgba8unormSRGB, .EacR11unorm, .EacR11snorm, .EacRg11unorm, .EacRg11snorm, .Astc4x4Unorm,
        .Astc4x4UnormSRGB, .Astc5x4Unorm, .Astc5x4UnormSRGB, .Astc5x5Unorm, .Astc5x5UnormSRGB, .Astc6x5Unorm,
        .Astc6x5UnormSRGB, .Astc6x6Unorm, .Astc6x6UnormSRGB, .Astc8x5Unorm, .Astc8x5UnormSRGB, .Astc8x6Unorm,
        .Astc8x6UnormSRGB, .Astc8x8Unorm, .Astc8x8UnormSRGB, .Astc10x5Unorm, .Astc10x5UnormSRGB, .Astc10x6Unorm,
        .Astc10x6UnormSRGB, .Astc10x8Unorm, .Astc10x8UnormSRGB, .Astc10x10Unorm, .Astc10x10UnormSRGB,
        .Astc12x10Unorm, .Astc12x10UnormSRGB, .Astc12x12Unorm, .Astc12x12UnormSRGB:
        result.supported = false

    @unknown default:
        break
    }
    return result
}
