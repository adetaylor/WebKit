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

// BEGIN CODE SHARED WITH MOZILLA FIREFOX

// The following packing and unpacking routines are expressed as one row kernel for each pair of formats, to achieve
// generality and speedup.
// Some code are merged back from Mozilla code in http://mxr.mozilla.org/mozilla-central/source/content/canvas/src/WebGLTexelConversions.h

// Pixel unpacking routines.
func unpackKernel(
    from format: DataFormat,
    into intermediate: DataFormat
) -> RowKernel {
    switch (intermediate, format) {
    case (.RGBA8, .ARGB8):
        unpackARGB8ToRGBA8
    case (.RGBA8, .ABGR8):
        unpackABGR8ToRGBA8
    case (.RGBA8, .BGRA8):
        unpackBGRA8ToRGBA8
    case (.RGBA8, .RGBA5551):
        unpackRGBA5551ToRGBA8
    case (.RGBA8, .RGBA4444):
        unpackRGBA4444ToRGBA8
    case (.RGBA8, .RA8):
        unpackRA8ToRGBA8
    case (.RGBA8, .AR8):
        unpackAR8ToRGBA8
    case (.RGBA8, .R8):
        unpackR8ToRGBA8
    case (.RGBA8, .A8):
        unpackA8ToRGBA8
    case (.RGBA8, .RGB8):
        unpackRGB8ToRGBA8
    case (.RGBA8, .BGR8):
        unpackBGR8ToRGBA8
    case (.RGBA8, .RGB565):
        unpackRGB565ToRGBA8
    case (.RGBA32F, .RGBA8):
        unpackRGBA8ToRGBA32F
    case (.RGBA32F, .BGRA8):
        unpackBGRA8ToRGBA32F
    case (.RGBA32F, .ABGR8):
        unpackABGR8ToRGBA32F
    case (.RGBA32F, .ARGB8):
        unpackARGB8ToRGBA32F
    case (.RGBA32F, .RA32F):
        unpackRA32FToRGBA32F
    case (.RGBA32F, .RGBA2_10_10_10):
        unpackRGBA2101010ToRGBA32F
    case (.RGBA32F, .R32F):
        unpackR32FToRGBA32F
    case (.RGBA32F, .A32F):
        unpackA32FToRGBA32F
    case (.RGBA32F, .RGB32F):
        unpackRGB32FToRGBA32F
    default:
        skipRow
    }
}

// MARK: - Whole-pixel access

// The four floats of one RGBA32F pixel, stored from their bit patterns.
@inline(always)
private func storePixel(_ destination: inout MutableRawSpan, _ offset: Int, _ r: Float, _ g: Float, _ b: Float, _ a: Float) {
    store32(&destination, offset, r.bitPattern)
    store32(&destination, offset &+ 4, g.bitPattern)
    store32(&destination, offset &+ 8, b.bitPattern)
    store32(&destination, offset &+ 12, a.bitPattern)
}

// The same four, from bit patterns that are copied and not computed.
@inline(always)
private func storePixel(_ destination: inout MutableRawSpan, _ offset: Int, _ r: UInt32, _ g: UInt32, _ b: UInt32, _ a: UInt32) {
    store32(&destination, offset, r)
    store32(&destination, offset &+ 4, g)
    store32(&destination, offset &+ 8, b)
    store32(&destination, offset &+ 12, a)
}

// The bit pattern of the float 0.
private let zeroBits: UInt32 = 0

// Little-endian RGBA8 pixel words: the red byte is the low byte.
@inline(always)
private func rgbaWord(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> UInt32 {
    UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | UInt32(a) << 24
}

// The pixel with its red and blue bytes swapped.
@inline(always)
private func swappingRedAndBlue(_ pixel: UInt32) -> UInt32 {
    (pixel & 0xFF00_FF00) | ((pixel >> 16 | pixel << 16) & 0x00FF_00FF)
}

// MARK: - Into RGBA8

// Unpacks ARGB8 to RGBA8: the bytes A, R, G, B become R, G, B, A, a rotation of the word by one byte.
private func unpackARGB8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let rowBytes = width * 4
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + rowBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let offset = i &* 4
        let pixel = load32(sourceRow, offset)
        store32(&destinationBytes, destinationOffset &+ offset, pixel >> 8 | pixel << 24)
    }
}

// Unpacks ABGR8 to RGBA8: the bytes A, B, G, R become R, G, B, A, a byte reversal of the word.
private func unpackABGR8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let rowBytes = width * 4
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + rowBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let offset = i &* 4
        store32(&destinationBytes, destinationOffset &+ offset, load32(sourceRow, offset).byteSwapped)
    }
}

// Unpacks BGRA8 to RGBA8: swaps the red and blue bytes, up to the last whole pixel either row has room for.
private func unpackBGRA8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    // Each row, from its offset to the end of its buffer, must be whole 32-bit words, even for a width of 0.
    precondition((source.count - sourceOffset) % 4 == 0 && (destination.count - destinationOffset) % 4 == 0)
    let sourceRoom = (source.count - sourceOffset) / 4
    let destinationRoom = (destination.count - destinationOffset) / 4
    let pixels = min(min(sourceRoom, destinationRoom), width)
    guard pixels > 0 else {
        precondition(pixels == 0)
        return
    }
    let rowBytes = pixels * 4
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + rowBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<pixels {
        let offset = i &* 4
        store32(&destinationBytes, destinationOffset &+ offset, swappingRedAndBlue(load32(sourceRow, offset)))
    }
}

// Unpacks RGBA5551 to RGBA8: the five-bit channels expand by repeating their top three bits.
private func unpackRGBA5551ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 2).bytes
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let packedValue = load16(sourceRow, i &* 2)
        let r = UInt8(truncatingIfNeeded: packedValue >> 11)
        let g = UInt8(truncatingIfNeeded: (packedValue >> 6) & 0x1F)
        let b = UInt8(truncatingIfNeeded: (packedValue >> 1) & 0x1F)
        let pixel = rgbaWord((r << 3) | (r & 0x7), (g << 3) | (g & 0x7), (b << 3) | (b & 0x7), (packedValue & 0x1) != 0 ? 0xFF : 0x0)
        store32(&destinationBytes, destinationOffset &+ i &* 4, pixel)
    }
}

// Unpacks RGBA4444 to RGBA8: each four-bit channel is repeated in both nibbles.
private func unpackRGBA4444ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 2).bytes
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let packedValue = load16(sourceRow, i &* 2)
        let r = UInt8(truncatingIfNeeded: packedValue >> 12)
        let g = UInt8(truncatingIfNeeded: (packedValue >> 8) & 0x0F)
        let b = UInt8(truncatingIfNeeded: (packedValue >> 4) & 0x0F)
        let a = UInt8(truncatingIfNeeded: packedValue & 0x0F)
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(r << 4 | r, g << 4 | g, b << 4 | b, a << 4 | a))
    }
}

// Unpacks RA8 to RGBA8.
private func unpackRA8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 2).bytes
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let pair = load16(sourceRow, i &* 2)
        let red = UInt8(truncatingIfNeeded: pair)
        let alpha = UInt8(truncatingIfNeeded: pair >> 8)
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(red, red, red, alpha))
    }
}

// Unpacks AR8 to RGBA8.
private func unpackAR8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 2).bytes
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let pair = load16(sourceRow, i &* 2)
        let alpha = UInt8(truncatingIfNeeded: pair)
        let red = UInt8(truncatingIfNeeded: pair >> 8)
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(red, red, red, alpha))
    }
}

// Unpacking routines needed by various WebKit ports, for example to
// handle the internal representations of grayscale PNGs.

// Unpacks R8 to RGBA8.
private func unpackR8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width)
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let red = sourceRow[i]
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(red, red, red, 0xFF))
    }
}

// Unpacks A8 to RGBA8.
private func unpackA8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width)
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(0x0, 0x0, 0x0, sourceRow[i]))
    }
}

// Unpacks RGB8 to RGBA8.
private func unpackRGB8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 3)
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let s = i &* 3
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(sourceRow[s], sourceRow[s &+ 1], sourceRow[s &+ 2], 0xFF))
    }
}

// Unpacks BGR8 to RGBA8.
private func unpackBGR8ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 3)
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let s = i &* 3
        store32(&destinationBytes, destinationOffset &+ i &* 4, rgbaWord(sourceRow[s &+ 2], sourceRow[s &+ 1], sourceRow[s], 0xFF))
    }
}

// Unpacks RGB565 to RGBA8: the five-bit channels repeat their top three bits, the six-bit one its top two.
private func unpackRGB565ToRGBA8(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 2).bytes
    let rowBytes = width * 4
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let packedValue = load16(sourceRow, i &* 2)
        let r = UInt8(truncatingIfNeeded: packedValue >> 11)
        let g = UInt8(truncatingIfNeeded: (packedValue >> 5) & 0x3F)
        let b = UInt8(truncatingIfNeeded: packedValue & 0x1F)
        let pixel = rgbaWord((r << 3) | (r & 0x7), (g << 2) | (g & 0x3), (b << 3) | (b & 0x7), 0xFF)
        store32(&destinationBytes, destinationOffset &+ i &* 4, pixel)
    }
}

// MARK: - Into RGBA32F

// The scale of the byte formats: the float 1/255, multiplied rather than divided by.
private let byteScaleFactor: Float = 1.0 / 255.0

// One byte of a little-endian pixel word, converted and then multiplied by the scale factor.
@inline(always)
private func scaledByte(_ pixel: UInt32, _ shift: UInt32, _ scaleFactor: Float) -> Float {
    Float((pixel >> shift) & 0xFF) * scaleFactor
}

// Unpacks RGBA8 to RGBA32F.
private func unpackRGBA8ToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let scaleFactor = byteScaleFactor
    for i in 0..<width {
        let pixel = load32(sourceRow, i &* 4)
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            scaledByte(pixel, 0, scaleFactor),
            scaledByte(pixel, 8, scaleFactor),
            scaledByte(pixel, 16, scaleFactor),
            scaledByte(pixel, 24, scaleFactor)
        )
    }
}

// Unpacks BGRA8 to RGBA32F, up to the last whole pixel either row has room for.
private func unpackBGRA8ToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let sourceRoom = (source.count - sourceOffset) / 4
    let destinationRoom = (destination.count - destinationOffset) / 16
    let pixels = min(min(sourceRoom, destinationRoom), width)
    guard pixels > 0 else {
        precondition(pixels == 0)
        return
    }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + pixels * 4).bytes
    let rowBytes = pixels * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let scaleFactor = byteScaleFactor
    for i in 0..<pixels {
        let pixel = load32(sourceRow, i &* 4)
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            scaledByte(pixel, 16, scaleFactor),
            scaledByte(pixel, 8, scaleFactor),
            scaledByte(pixel, 0, scaleFactor),
            scaledByte(pixel, 24, scaleFactor)
        )
    }
}

// Unpacks ABGR8 to RGBA32F.
private func unpackABGR8ToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let scaleFactor = byteScaleFactor
    for i in 0..<width {
        let pixel = load32(sourceRow, i &* 4)
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            scaledByte(pixel, 24, scaleFactor),
            scaledByte(pixel, 16, scaleFactor),
            scaledByte(pixel, 8, scaleFactor),
            scaledByte(pixel, 0, scaleFactor)
        )
    }
}

// Unpacks ARGB8 to RGBA32F.
private func unpackARGB8ToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let scaleFactor = byteScaleFactor
    for i in 0..<width {
        let pixel = load32(sourceRow, i &* 4)
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            scaledByte(pixel, 8, scaleFactor),
            scaledByte(pixel, 16, scaleFactor),
            scaledByte(pixel, 24, scaleFactor),
            scaledByte(pixel, 0, scaleFactor)
        )
    }
}

// Unpacks RA32F to RGBA32F: the floats are copied as their bits.
private func unpackRA32FToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 8).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let s = i &* 8
        let red = load32(sourceRow, s)
        storePixel(&destinationBytes, destinationOffset &+ i &* 16, red, red, red, load32(sourceRow, s &+ 4))
    }
}

// Unpacks RGBA2_10_10_10 to RGBA32F: the ten-bit channels are multiplied by the float 1/1023, the two-bit one by 1/3.
private func unpackRGBA2101010ToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let rgbScaleFactor: Float = 1.0 / 1023.0
    let alphaScaleFactor: Float = 1.0 / 3.0
    for i in 0..<width {
        let packedValue = load32(sourceRow, i &* 4)
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            Float(packedValue & 0x3FF) * rgbScaleFactor,
            Float((packedValue >> 10) & 0x3FF) * rgbScaleFactor,
            Float((packedValue >> 20) & 0x3FF) * rgbScaleFactor,
            Float(packedValue >> 30) * alphaScaleFactor
        )
    }
}

// Unpacks R32F to RGBA32F.
private func unpackR32FToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let red = load32(sourceRow, i &* 4)
        storePixel(&destinationBytes, destinationOffset &+ i &* 16, red, red, red, Float(1).bitPattern)
    }
}

// Unpacks A32F to RGBA32F.
private func unpackA32FToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        storePixel(&destinationBytes, destinationOffset &+ i &* 16, zeroBits, zeroBits, zeroBits, load32(sourceRow, i &* 4))
    }
}

// Unpacks RGB32F to RGBA32F.
private func unpackRGB32FToRGBA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 12).bytes
    let rowBytes = width * 16
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    for i in 0..<width {
        let s = i &* 12
        storePixel(
            &destinationBytes,
            destinationOffset &+ i &* 16,
            load32(sourceRow, s),
            load32(sourceRow, s &+ 4),
            load32(sourceRow, s &+ 8),
            Float(1).bitPattern
        )
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
