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

// Pixel packing routines to the 8-bit formats.
//
// The kernels that scale by alpha convert four pixels a step as SIMD4<UInt32> lanes, which do the scalar's operations in
// the same order; the pixels left over go through the scalar loop.

// The scale factors: alpha / 255 for premultiply, and 255 / alpha (1 where alpha is 0) for unpremultiply.
@inline(always)
private func premultiplyScale(_ alpha: UInt8) -> Float {
    Float(alpha) / 255
}

@inline(always)
private func unmultiplyScale(_ alpha: UInt8) -> Float {
    alpha != 0 ? 255 / Float(alpha) : 1
}

@inline(always)
private func premultiplied(_ component: UInt8, _ scaleFactor: Float) -> UInt8 {
    truncatingToByte(Float(component) * scaleFactor)
}

@inline(always)
private func premultiplyScale(_ alpha: SIMD4<UInt32>) -> SIMD4<Float> {
    SIMD4<Float>(alpha) / 255
}

// The same per lane; a lane whose alpha is 0 takes 1.
@inline(always)
private func unmultiplyScale(_ alpha: SIMD4<UInt32>) -> SIMD4<Float> {
    (255 / SIMD4<Float>(alpha)).replacing(with: 1, where: alpha .== 0)
}

@inline(always)
private func premultiplied(_ components: SIMD4<UInt32>, _ scaleFactor: SIMD4<Float>) -> SIMD4<UInt32> {
    truncatingToByte(SIMD4<Float>(components) * scaleFactor)
}

// The components of an RGBA8 pixel loaded as a little-endian UInt32, and of four such pixels, each in 0...255.
@inline(always)
private func redComponent(_ pixel: UInt32) -> UInt8 {
    UInt8(truncatingIfNeeded: pixel)
}

@inline(always)
private func greenComponent(_ pixel: UInt32) -> UInt8 {
    UInt8(truncatingIfNeeded: pixel >> 8)
}

@inline(always)
private func blueComponent(_ pixel: UInt32) -> UInt8 {
    UInt8(truncatingIfNeeded: pixel >> 16)
}

@inline(always)
private func alphaComponent(_ pixel: UInt32) -> UInt8 {
    UInt8(truncatingIfNeeded: pixel >> 24)
}

@inline(always)
private func redComponent(_ pixels: SIMD4<UInt32>) -> SIMD4<UInt32> {
    pixels & 0xFF
}

@inline(always)
private func greenComponent(_ pixels: SIMD4<UInt32>) -> SIMD4<UInt32> {
    (pixels &>> 8) & 0xFF
}

@inline(always)
private func blueComponent(_ pixels: SIMD4<UInt32>) -> SIMD4<UInt32> {
    (pixels &>> 16) & 0xFF
}

@inline(always)
private func alphaComponent(_ pixels: SIMD4<UInt32>) -> SIMD4<UInt32> {
    pixels &>> 24
}

// Four RGB8 pixels, red in each lane's low byte, stored as their twelve bytes in order: three little-endian words.
@inline(always)
private func storeRGB8(_ pixels: SIMD4<UInt32>, _ destination: inout MutableRawSpan, _ byteOffset: Int) {
    destination.storeBytes(of: pixels[0] | pixels[1] << 24, toByteOffset: byteOffset, as: UInt32.self, .littleEndian)
    destination.storeBytes(
        of: pixels[1] >> 8 | pixels[2] << 16,
        toByteOffset: byteOffset &+ 4,
        as: UInt32.self,
        .littleEndian
    )
    destination.storeBytes(
        of: pixels[2] >> 16 | pixels[3] << 8,
        toByteOffset: byteOffset &+ 8,
        as: UInt32.self,
        .littleEndian
    )
}

// The kernel for a (format, operation) pair.
func pack8BitKernel(
    to format: DataFormat,
    _ operation: AlphaOperation
) -> RowKernel {
    switch (format, operation) {
    case (.A8, .doNothing):
        packA8
    case (.R8, .doNothing):
        packR8
    case (.R8, .doPremultiply):
        packR8Premultiply
    case (.R8, .doUnmultiply):
        packR8Unmultiply
    case (.RA8, .doNothing):
        packRA8
    case (.RA8, .doPremultiply):
        packRA8Premultiply
    case (.RA8, .doUnmultiply):
        packRA8Unmultiply
    case (.RGB8, .doNothing):
        packRGB8
    case (.RGB8, .doPremultiply):
        packRGB8Premultiply
    case (.RGB8, .doUnmultiply):
        packRGB8Unmultiply
    case (.RGBA8, .doUnmultiply):
        packRGBA8Unmultiply
    default:
        skipRow
    }
}

// Packs to A8. It reads only alpha, the last byte of each pixel.
private func packA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<pixelCount {
        let index = Int(bitPattern: pixel)
        let alpha = sourceRow.load(fromByteOffset: index &* 4 &+ 3, as: UInt8.self)
        destinationBytes.storeBytes(of: alpha, toByteOffset: destinationOffset &+ index, as: UInt8.self)
    }
}

// Packs to R8. It reads only red, the first byte of each pixel.
private func packR8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<pixelCount {
        let index = Int(bitPattern: pixel)
        let red = sourceRow.load(fromByteOffset: index &* 4, as: UInt8.self)
        destinationBytes.storeBytes(of: red, toByteOffset: destinationOffset &+ index, as: UInt8.self)
    }
}

// Packs to R8, premultiplying.
private func packR8Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let red = premultiplied(redComponent(rgba), premultiplyScale(alphaComponent(rgba)))
            destinationBytes.storeBytes(
                of: SIMD4<UInt8>(truncatingIfNeeded: red),
                toByteOffset: destinationOffset &+ index,
                as: SIMD4<UInt8>.self
            )
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let scaleFactor = premultiplyScale(alphaComponent(rgba))
        let red = premultiplied(redComponent(rgba), scaleFactor)
        destinationBytes.storeBytes(of: red, toByteOffset: destinationOffset &+ index, as: UInt8.self)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to R8, unpremultiplying.
private func packR8Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let red = unpremultiply(redComponent(rgba), unmultiplyScale(alphaComponent(rgba)))
            destinationBytes.storeBytes(
                of: SIMD4<UInt8>(truncatingIfNeeded: red),
                toByteOffset: destinationOffset &+ index,
                as: SIMD4<UInt8>.self
            )
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let scaleFactor = unmultiplyScale(alphaComponent(rgba))
        let red = unpremultiply(redComponent(rgba), scaleFactor)
        destinationBytes.storeBytes(of: red, toByteOffset: destinationOffset &+ index, as: UInt8.self)
    }
}

// Packs to RA8.
private func packRA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let redAlpha = UInt16(redComponent(rgba)) | UInt16(alphaComponent(rgba)) << 8
        destinationBytes.storeBytes(
            of: redAlpha,
            toByteOffset: destinationOffset &+ index &* 2,
            as: UInt16.self,
            .littleEndian
        )
    }
}

// Packs to RA8, premultiplying.
private func packRA8Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let alpha = alphaComponent(rgba)
            let red = premultiplied(redComponent(rgba), premultiplyScale(alpha))
            destinationBytes.storeBytes(
                of: SIMD4<UInt16>(truncatingIfNeeded: red | alpha &<< 8),
                toByteOffset: destinationOffset &+ index &* 2,
                as: SIMD4<UInt16>.self
            )
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let alpha = alphaComponent(rgba)
        let red = premultiplied(redComponent(rgba), premultiplyScale(alpha))
        destinationBytes.storeBytes(
            of: UInt16(red) | UInt16(alpha) << 8,
            toByteOffset: destinationOffset &+ index &* 2,
            as: UInt16.self,
            .littleEndian
        )
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RA8, unpremultiplying.
private func packRA8Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let alpha = alphaComponent(rgba)
            let red = unpremultiply(redComponent(rgba), unmultiplyScale(alpha))
            destinationBytes.storeBytes(
                of: SIMD4<UInt16>(truncatingIfNeeded: red | alpha &<< 8),
                toByteOffset: destinationOffset &+ index &* 2,
                as: SIMD4<UInt16>.self
            )
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let alpha = alphaComponent(rgba)
        let red = unpremultiply(redComponent(rgba), unmultiplyScale(alpha))
        destinationBytes.storeBytes(
            of: UInt16(red) | UInt16(alpha) << 8,
            toByteOffset: destinationOffset &+ index &* 2,
            as: UInt16.self,
            .littleEndian
        )
    }
}

// An RGB8 pixel is three bytes, stored as a UInt16 (red and green) and a UInt8 (blue).
// Packs to RGB8. It reads the first three bytes of each pixel.
private func packRGB8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 3)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<pixelCount {
        let index = Int(bitPattern: pixel)
        let redGreen = sourceRow.load(fromByteOffset: index &* 4, as: UInt16.self, .littleEndian)
        let blue = sourceRow.load(fromByteOffset: index &* 4 &+ 2, as: UInt8.self)
        destinationBytes.storeBytes(
            of: redGreen,
            toByteOffset: destinationOffset &+ index &* 3,
            as: UInt16.self,
            .littleEndian
        )
        destinationBytes.storeBytes(of: blue, toByteOffset: destinationOffset &+ index &* 3 &+ 2, as: UInt8.self)
    }
}

// Packs to RGB8, premultiplying.
private func packRGB8Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 3)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let scaleFactor = premultiplyScale(alphaComponent(rgba))
            let red = premultiplied(redComponent(rgba), scaleFactor)
            let green = premultiplied(greenComponent(rgba), scaleFactor)
            let blue = premultiplied(blueComponent(rgba), scaleFactor)
            storeRGB8(red | green &<< 8 | blue &<< 16, &destinationBytes, destinationOffset &+ index &* 3)
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let scaleFactor = premultiplyScale(alphaComponent(rgba))
        let red = premultiplied(redComponent(rgba), scaleFactor)
        let green = premultiplied(greenComponent(rgba), scaleFactor)
        let blue = premultiplied(blueComponent(rgba), scaleFactor)
        let byteOffset = destinationOffset &+ index &* 3
        destinationBytes.storeBytes(
            of: UInt16(red) | UInt16(green) << 8,
            toByteOffset: byteOffset,
            as: UInt16.self,
            .littleEndian
        )
        destinationBytes.storeBytes(of: blue, toByteOffset: byteOffset &+ 2, as: UInt8.self)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RGB8, unpremultiplying.
private func packRGB8Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 3)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let index = Int(bitPattern: block) &* 4
            let rgba = sourceRow.load(fromByteOffset: index &* 4, as: SIMD4<UInt32>.self)
            let scaleFactor = unmultiplyScale(alphaComponent(rgba))
            let red = unpremultiply(redComponent(rgba), scaleFactor)
            let green = unpremultiply(greenComponent(rgba), scaleFactor)
            let blue = unpremultiply(blueComponent(rgba), scaleFactor)
            storeRGB8(red | green &<< 8 | blue &<< 16, &destinationBytes, destinationOffset &+ index &* 3)
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let index = Int(bitPattern: pixel)
        let rgba = sourceRow.load(fromByteOffset: index &* 4, as: UInt32.self, .littleEndian)
        let scaleFactor = unmultiplyScale(alphaComponent(rgba))
        let red = unpremultiply(redComponent(rgba), scaleFactor)
        let green = unpremultiply(greenComponent(rgba), scaleFactor)
        let blue = unpremultiply(blueComponent(rgba), scaleFactor)
        let byteOffset = destinationOffset &+ index &* 3
        destinationBytes.storeBytes(
            of: UInt16(red) | UInt16(green) << 8,
            toByteOffset: byteOffset,
            as: UInt16.self,
            .littleEndian
        )
        destinationBytes.storeBytes(of: blue, toByteOffset: byteOffset &+ 2, as: UInt8.self)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RGBA8, unpremultiplying.
private func packRGBA8Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixelCount = UInt(width)
    guard pixelCount > 0 else {
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    let blockCount = pixelCount >> 2
    if blockCount > 0 {
        for block in 0..<blockCount {
            let byteOffset = Int(bitPattern: block) &* 16
            let rgba = sourceRow.load(fromByteOffset: byteOffset, as: SIMD4<UInt32>.self)
            let scaleFactor = unmultiplyScale(alphaComponent(rgba))
            let red = unpremultiply(redComponent(rgba), scaleFactor)
            let green = unpremultiply(greenComponent(rgba), scaleFactor)
            let blue = unpremultiply(blueComponent(rgba), scaleFactor)
            destinationBytes.storeBytes(
                of: red | green &<< 8 | blue &<< 16 | rgba & 0xFF00_0000,
                toByteOffset: destinationOffset &+ byteOffset,
                as: SIMD4<UInt32>.self
            )
        }
    }
    for pixel in blockCount &* 4..<pixelCount {
        let byteOffset = Int(bitPattern: pixel) &* 4
        let rgba = sourceRow.load(fromByteOffset: byteOffset, as: UInt32.self, .littleEndian)
        let scaleFactor = unmultiplyScale(alphaComponent(rgba))
        let red = unpremultiply(redComponent(rgba), scaleFactor)
        let green = unpremultiply(greenComponent(rgba), scaleFactor)
        let blue = unpremultiply(blueComponent(rgba), scaleFactor)
        destinationBytes.storeBytes(
            of: UInt32(red) | UInt32(green) << 8 | UInt32(blue) << 16 | rgba & 0xFF00_0000,
            toByteOffset: destinationOffset &+ byteOffset,
            as: UInt32.self,
            .littleEndian
        )
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
