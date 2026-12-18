// Copyright (C) 2010 Apple Inc. All rights reserved.
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2010 Mozilla Corporation. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL

import WebCore_Private.Core.GraphicsContextGL

// Pixel packing routines to the packed 16-bit formats.
func pack16BitKernel(
    to format: DataFormat,
    _ operation: AlphaOperation
) -> RowKernel {
    switch (format, operation) {
    case (.RGBA4444, .doNothing):
        packRGBA4444
    case (.RGBA4444, .doPremultiply):
        packRGBA4444Premultiply
    case (.RGBA4444, .doUnmultiply):
        packRGBA4444Unmultiply
    case (.RGBA5551, .doNothing):
        packRGBA5551
    case (.RGBA5551, .doPremultiply):
        packRGBA5551Premultiply
    case (.RGBA5551, .doUnmultiply):
        packRGBA5551Unmultiply
    case (.RGB565, .doNothing):
        packRGB565
    case (.RGB565, .doPremultiply):
        packRGB565Premultiply
    case (.RGB565, .doUnmultiply):
        packRGB565Unmultiply
    default:
        skipRow
    }
}

// MARK: - One row: RGBA8 pixels in, 16-bit elements out

// An RGBA8 source pixel, read with one load; byte 0 is red.
private struct RGBA8Pixel {
    var red: UInt8
    var green: UInt8
    var blue: UInt8
    var alpha: UInt8

    @inline(always)
    init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    @inline(always)
    init(_ row: RawSpan, _ pixel: UInt) {
        let value = row.load(fromByteOffset: Int(bitPattern: pixel &* 4), as: UInt32.self, .littleEndian)
        red = UInt8(truncatingIfNeeded: value)
        green = UInt8(truncatingIfNeeded: value >> 8)
        blue = UInt8(truncatingIfNeeded: value >> 16)
        alpha = UInt8(truncatingIfNeeded: value >> 24)
    }

    // Each color component times alpha / 255; the product is at most 255.
    @inline(always)
    func premultiplied() -> RGBA8Pixel {
        let scaleFactor = Float(alpha) / 255
        return RGBA8Pixel(
            red: truncatingToByte(Float(red) * scaleFactor),
            green: truncatingToByte(Float(green) * scaleFactor),
            blue: truncatingToByte(Float(blue) * scaleFactor),
            alpha: alpha
        )
    }

    // The DoUnmultiply arms.
    @inline(always)
    func unmultiplied() -> RGBA8Pixel {
        let scaleFactor: Float = alpha != 0 ? 255 / Float(alpha) : 1
        return RGBA8Pixel(
            red: unpremultiply(red, scaleFactor),
            green: unpremultiply(green, scaleFactor),
            blue: unpremultiply(blue, scaleFactor),
            alpha: alpha
        )
    }
}

@inline(always)
private func packed4444(_ pixel: RGBA8Pixel) -> UInt16 {
    let packedRed: UInt16 = UInt16(pixel.red & 0xF0) << 8
    let packedGreen: UInt16 = UInt16(pixel.green & 0xF0) << 4
    let packedBlue: UInt16 = UInt16(pixel.blue & 0xF0)
    let packedAlpha: UInt16 = UInt16(pixel.alpha >> 4)
    return packedRed | packedGreen | packedBlue | packedAlpha
}

@inline(always)
private func packed5551(_ pixel: RGBA8Pixel) -> UInt16 {
    let packedRed: UInt16 = UInt16(pixel.red & 0xF8) << 8
    let packedGreen: UInt16 = UInt16(pixel.green & 0xF8) << 3
    let packedBlue: UInt16 = UInt16(pixel.blue & 0xF8) >> 2
    let packedAlpha: UInt16 = UInt16(pixel.alpha >> 7)
    return packedRed | packedGreen | packedBlue | packedAlpha
}

@inline(always)
private func packed565(_ pixel: RGBA8Pixel) -> UInt16 {
    let packedRed: UInt16 = UInt16(pixel.red & 0xF8) << 8
    let packedGreen: UInt16 = UInt16(pixel.green & 0xFC) << 3
    let packedBlue: UInt16 = UInt16(pixel.blue & 0xF8) >> 3
    return packedRed | packedGreen | packedBlue
}

// Stores a 16-bit element in the host's byte order.
@inline(always)
private func store(_ value: UInt16, _ row: inout MutableRawSpan, _ destinationOffset: Int, _ pixel: UInt) {
    row.storeBytes(of: value, toByteOffset: destinationOffset &+ Int(bitPattern: pixel &* 2), as: UInt16.self)
}

// MARK: - Four pixels at a time

// Four consecutive RGBA8 source pixels, one a lane, read with one load: each lane is its pixel's bytes as a
// little-endian word, so its low byte is red. Every lane holds a value in 0...255.
private struct RGBA8PixelBlock {
    var red: SIMD4<UInt32>
    var green: SIMD4<UInt32>
    var blue: SIMD4<UInt32>
    var alpha: SIMD4<UInt32>

    @inline(always)
    init(red: SIMD4<UInt32>, green: SIMD4<UInt32>, blue: SIMD4<UInt32>, alpha: SIMD4<UInt32>) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    @inline(always)
    init(_ row: RawSpan, _ block: UInt) {
        let pixels = row.load(fromByteOffset: Int(bitPattern: block &* 16), as: SIMD4<UInt32>.self)
        red = pixels & 0xFF
        green = (pixels &>> 8) & 0xFF
        blue = (pixels &>> 16) & 0xFF
        alpha = pixels &>> 24
    }

    // RGBA8Pixel.premultiplied() in each lane, with the same operations in the same order.
    @inline(always)
    func premultiplied() -> RGBA8PixelBlock {
        let scaleFactor = SIMD4<Float>(alpha) / 255
        return RGBA8PixelBlock(
            red: truncatingToByte(SIMD4<Float>(red) * scaleFactor),
            green: truncatingToByte(SIMD4<Float>(green) * scaleFactor),
            blue: truncatingToByte(SIMD4<Float>(blue) * scaleFactor),
            alpha: alpha
        )
    }

    // RGBA8Pixel.unmultiplied() in each lane: a lane whose alpha is 0 takes the factor 1, as the scalar does.
    @inline(always)
    func unmultiplied() -> RGBA8PixelBlock {
        let scaleFactor = (255 / SIMD4<Float>(alpha)).replacing(with: 1, where: alpha .== 0)
        return RGBA8PixelBlock(
            red: unpremultiply(red, scaleFactor),
            green: unpremultiply(green, scaleFactor),
            blue: unpremultiply(blue, scaleFactor),
            alpha: alpha
        )
    }
}

@inline(always)
private func packed4444(_ pixels: RGBA8PixelBlock) -> SIMD4<UInt16> {
    let packedRed = (pixels.red & 0xF0) &<< 8
    let packedGreen = (pixels.green & 0xF0) &<< 4
    let packedBlue = pixels.blue & 0xF0
    let packedAlpha = pixels.alpha &>> 4
    return SIMD4<UInt16>(truncatingIfNeeded: packedRed | packedGreen | packedBlue | packedAlpha)
}

@inline(always)
private func packed5551(_ pixels: RGBA8PixelBlock) -> SIMD4<UInt16> {
    let packedRed = (pixels.red & 0xF8) &<< 8
    let packedGreen = (pixels.green & 0xF8) &<< 3
    let packedBlue = (pixels.blue & 0xF8) &>> 2
    let packedAlpha = pixels.alpha &>> 7
    return SIMD4<UInt16>(truncatingIfNeeded: packedRed | packedGreen | packedBlue | packedAlpha)
}

@inline(always)
private func packed565(_ pixels: RGBA8PixelBlock) -> SIMD4<UInt16> {
    let packedRed = (pixels.red & 0xF8) &<< 8
    let packedGreen = (pixels.green & 0xFC) &<< 3
    let packedBlue = (pixels.blue & 0xF8) &>> 3
    return SIMD4<UInt16>(truncatingIfNeeded: packedRed | packedGreen | packedBlue)
}

// Stores four 16-bit elements, lane i at element 4 * block + i, each in the platform's byte order as store(_:_:_:_:)
// does.
@inline(always)
private func store(_ values: SIMD4<UInt16>, _ row: inout MutableRawSpan, _ destinationOffset: Int, _ block: UInt) {
    row.storeBytes(of: values, toByteOffset: destinationOffset &+ Int(bitPattern: block &* 8), as: SIMD4<UInt16>.self)
}

// MARK: - The kernels

// Packs to RGBA4444.
private func packRGBA4444(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<UInt(width) {
        store(packed4444(RGBA8Pixel(sourceRow, pixel)), &destinationRow, destinationOffset, pixel)
    }
}

// Packs to RGBA4444, premultiplying.
private func packRGBA4444Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed4444(RGBA8PixelBlock(sourceRow, block).premultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed4444(RGBA8Pixel(sourceRow, pixel).premultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RGBA4444, unpremultiplying.
private func packRGBA4444Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed4444(RGBA8PixelBlock(sourceRow, block).unmultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed4444(RGBA8Pixel(sourceRow, pixel).unmultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

// Packs to RGBA5551.
private func packRGBA5551(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<UInt(width) {
        store(packed5551(RGBA8Pixel(sourceRow, pixel)), &destinationRow, destinationOffset, pixel)
    }
}

// Packs to RGBA5551, premultiplying.
private func packRGBA5551Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed5551(RGBA8PixelBlock(sourceRow, block).premultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed5551(RGBA8Pixel(sourceRow, pixel).premultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RGBA5551, unpremultiplying.
private func packRGBA5551Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed5551(RGBA8PixelBlock(sourceRow, block).unmultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed5551(RGBA8Pixel(sourceRow, pixel).unmultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

// Packs to RGB565. It loads each whole pixel and uses its first three bytes.
private func packRGB565(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<UInt(width) {
        store(packed565(RGBA8Pixel(sourceRow, pixel)), &destinationRow, destinationOffset, pixel)
    }
}

// Packs to RGB565, premultiplying.
private func packRGB565Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed565(RGBA8PixelBlock(sourceRow, block).premultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed565(RGBA8Pixel(sourceRow, pixel).premultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RGB565, unpremultiplying.
private func packRGB565Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationRow = destination.mutableBytes
    let blocks = UInt(width) / 4
    for block in 0..<blocks {
        store(packed565(RGBA8PixelBlock(sourceRow, block).unmultiplied()), &destinationRow, destinationOffset, block)
    }
    for pixel in blocks * 4..<UInt(width) {
        store(packed565(RGBA8Pixel(sourceRow, pixel).unmultiplied()), &destinationRow, destinationOffset, pixel)
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
