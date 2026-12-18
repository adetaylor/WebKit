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

// The kernel for a (format, operation) pair.
func packOtherKernel(
    to format: DataFormat,
    _ operation: AlphaOperation
) -> RowKernel {
    switch (format, operation) {
    case (.RGBA8_S, .doPremultiply):
        packRGBA8SPremultiply
    case (.RGBA16, .doPremultiply):
        packRGBA16Premultiply
    case (.RGBA16_S, .doPremultiply):
        packRGBA16SPremultiply
    case (.RGBA32, .doPremultiply):
        packRGBA32Premultiply
    case (.RGBA32_S, .doPremultiply):
        packRGBA32SPremultiply
    case (.RGBA2_10_10_10, .doNothing):
        packRGBA2101010
    case (.RGBA2_10_10_10, .doPremultiply):
        packRGBA2101010Premultiply
    case (.RGBA2_10_10_10, .doUnmultiply):
        packRGBA2101010Unmultiply
    case (.RG8, .doNothing):
        packRG8
    case (.RG8, .doPremultiply):
        packRG8Premultiply
    case (.RG8, .doUnmultiply):
        packRG8Unmultiply
    case (.RG32F, .doNothing):
        packRG32F
    case (.RG32F, .doPremultiply):
        packRG32FPremultiply
    case (.RG32F, .doUnmultiply):
        packRG32FUnmultiply
    default:
        skipRow
    }
}

// MARK: - Helpers

// The 8-bit and 16-bit lanes of a loaded word.
@inline(always)
private func byte(_ word: UInt32, _ shift: UInt32) -> UInt8 {
    UInt8(truncatingIfNeeded: word >> shift)
}

@inline(always)
private func half(_ word: UInt64, _ shift: UInt64) -> UInt16 {
    UInt16(truncatingIfNeeded: word >> shift)
}

// The truncation of a value within the type's range (a component times a factor of at most 1 in magnitude) to its bit
// pattern, with no trap.
@inline(always)
private func int8BitPattern(truncating value: Float) -> UInt8 {
    UInt8(truncatingIfNeeded: Int32(arm64Truncating: value))
}

@inline(always)
private func int16BitPattern(truncating value: Float) -> UInt16 {
    UInt16(truncatingIfNeeded: Int32(arm64Truncating: value))
}

// MARK: - The kernels

// Packs to RGBA8_S, premultiplying: the alpha is clamped and stored first, and the factor is
// built from the stored value.
private func packRGBA8SPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 4).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 4
        let word = load32(sourceRow, index)
        let alpha = clampMin(Int8(bitPattern: byte(word, 24)))
        let scaleFactor = Float(alpha) / 127
        let red = int8BitPattern(truncating: Float(clampMin(Int8(bitPattern: byte(word, 0)))) * scaleFactor)
        let green = int8BitPattern(truncating: Float(clampMin(Int8(bitPattern: byte(word, 8)))) * scaleFactor)
        let blue = int8BitPattern(truncating: Float(clampMin(Int8(bitPattern: byte(word, 16)))) * scaleFactor)
        let packed = UInt32(red) | UInt32(green) << 8 | UInt32(blue) << 16 | UInt32(UInt8(bitPattern: alpha)) << 24
        store32(&destinationRow, destinationOffset &+ index, packed)
    }
}

// Packs to RGBA16, premultiplying.
private func packRGBA16Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 8).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 8
        let word = load64(sourceRow, index)
        let alpha = half(word, 48)
        let scaleFactor = Float(alpha) / 65535
        let red = int16BitPattern(truncating: Float(half(word, 0)) * scaleFactor)
        let green = int16BitPattern(truncating: Float(half(word, 16)) * scaleFactor)
        let blue = int16BitPattern(truncating: Float(half(word, 32)) * scaleFactor)
        let packed = UInt64(red) | UInt64(green) << 16 | UInt64(blue) << 32 | UInt64(alpha) << 48
        store64(&destinationRow, destinationOffset &+ index, packed)
    }
}

// Packs to RGBA16_S, premultiplying.
private func packRGBA16SPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 8).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 8
        let word = load64(sourceRow, index)
        let alpha = clampMin(Int16(bitPattern: half(word, 48)))
        let scaleFactor = Float(alpha) / 32767
        let red = int16BitPattern(truncating: Float(clampMin(Int16(bitPattern: half(word, 0)))) * scaleFactor)
        let green = int16BitPattern(truncating: Float(clampMin(Int16(bitPattern: half(word, 16)))) * scaleFactor)
        let blue = int16BitPattern(truncating: Float(clampMin(Int16(bitPattern: half(word, 32)))) * scaleFactor)
        let packed = UInt64(red) | UInt64(green) << 16 | UInt64(blue) << 32 | UInt64(UInt16(bitPattern: alpha)) << 48
        store64(&destinationRow, destinationOffset &+ index, packed)
    }
}

// Packs to RGBA32, premultiplying: the factor and the products are doubles.
private func packRGBA32Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 16)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let destinationIndex = destinationOffset &+ index
        let alpha = load32(sourceRow, index &+ 12)
        let scaleFactor = Double(alpha) / 4_294_967_295
        store32(&destinationRow, destinationIndex, UInt32(arm64Truncating: Double(load32(sourceRow, index)) * scaleFactor))
        store32(&destinationRow, destinationIndex &+ 4, UInt32(arm64Truncating: Double(load32(sourceRow, index &+ 4)) * scaleFactor))
        store32(&destinationRow, destinationIndex &+ 8, UInt32(arm64Truncating: Double(load32(sourceRow, index &+ 8)) * scaleFactor))
        store32(&destinationRow, destinationIndex &+ 12, alpha)
    }
}

// Packs to RGBA32_S, premultiplying.
private func packRGBA32SPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 16)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let destinationIndex = destinationOffset &+ index
        let alpha = clampMin(Int32(bitPattern: load32(sourceRow, index &+ 12)))
        let scaleFactor = Double(alpha) / 2_147_483_647
        let red = Int32(arm64Truncating: Double(clampMin(Int32(bitPattern: load32(sourceRow, index)))) * scaleFactor)
        let green = Int32(arm64Truncating: Double(clampMin(Int32(bitPattern: load32(sourceRow, index &+ 4)))) * scaleFactor)
        let blue = Int32(arm64Truncating: Double(clampMin(Int32(bitPattern: load32(sourceRow, index &+ 8)))) * scaleFactor)
        store32(&destinationRow, destinationIndex &+ 12, UInt32(bitPattern: alpha))
        store32(&destinationRow, destinationIndex, UInt32(bitPattern: red))
        store32(&destinationRow, destinationIndex &+ 4, UInt32(bitPattern: green))
        store32(&destinationRow, destinationIndex &+ 8, UInt32(bitPattern: blue))
    }
}

// The packed word of the three 10-bit colors and the 2-bit alpha, unmasked: a component over its
// field's maximum bleeds into the next field.
@inline(always)
private func packed2101010(_ red: UInt32, _ green: UInt32, _ blue: UInt32, _ alpha: UInt32) -> UInt32 {
    (alpha << 30) | (blue << 20) | (green << 10) | red
}

// Packs to RGBA2_10_10_10.
private func packRGBA2101010(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let red = UInt32(arm64Truncating: loadFloat(sourceRow, index) * 1023)
        let green = UInt32(arm64Truncating: loadFloat(sourceRow, index &+ 4) * 1023)
        let blue = UInt32(arm64Truncating: loadFloat(sourceRow, index &+ 8) * 1023)
        let alpha = UInt32(arm64Truncating: loadFloat(sourceRow, index &+ 12) * 3)
        store32(&destinationRow, destinationOffset &+ pixel &* 4, packed2101010(red, green, blue, alpha))
    }
}

// Packs to RGBA2_10_10_10, premultiplying: component times alpha, then times 1023.
private func packRGBA2101010Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let sourceAlpha = loadFloat(sourceRow, index &+ 12)
        let red = UInt32(arm64Truncating: loadFloat(sourceRow, index) * sourceAlpha * 1023)
        let green = UInt32(arm64Truncating: loadFloat(sourceRow, index &+ 4) * sourceAlpha * 1023)
        let blue = UInt32(arm64Truncating: loadFloat(sourceRow, index &+ 8) * sourceAlpha * 1023)
        let alpha = UInt32(arm64Truncating: sourceAlpha * 3)
        store32(&destinationRow, destinationOffset &+ pixel &* 4, packed2101010(red, green, blue, alpha))
    }
}

// Packs to RGBA2_10_10_10, unpremultiplying.
private func packRGBA2101010Unmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let sourceAlpha = loadFloat(sourceRow, index &+ 12)
        let scaleFactor: Float = sourceAlpha != 0 ? 1 / sourceAlpha : 1
        let red = UInt32(arm64Truncating: unpremultiply(loadFloat(sourceRow, index), scaleFactor) * 1023)
        let green = UInt32(arm64Truncating: unpremultiply(loadFloat(sourceRow, index &+ 4), scaleFactor) * 1023)
        let blue = UInt32(arm64Truncating: unpremultiply(loadFloat(sourceRow, index &+ 8), scaleFactor) * 1023)
        let alpha = UInt32(arm64Truncating: sourceAlpha * 3)
        store32(&destinationRow, destinationOffset &+ pixel &* 4, packed2101010(red, green, blue, alpha))
    }
}

// Packs to RG8: the first two bytes of each pixel. The source row is whole pixels.
private func packRG8(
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
    for pixel in 0..<width {
        store16(&destinationRow, destinationOffset &+ pixel &* 2, load16(sourceRow, pixel &* 4))
    }
}

// Packs to RG8, premultiplying.
private func packRG8Premultiply(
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
    for pixel in 0..<width {
        let word = load32(sourceRow, pixel &* 4)
        let scaleFactor = Float(byte(word, 24)) / 255
        let red = truncatingToByte(Float(byte(word, 0)) * scaleFactor)
        let green = truncatingToByte(Float(byte(word, 8)) * scaleFactor)
        store16(&destinationRow, destinationOffset &+ pixel &* 2, UInt16(red) | UInt16(green) << 8)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RG8, unpremultiplying.
private func packRG8Unmultiply(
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
    for pixel in 0..<width {
        let word = load32(sourceRow, pixel &* 4)
        let alpha = byte(word, 24)
        let scaleFactor: Float = alpha != 0 ? 255 / Float(alpha) : 1
        let red = unpremultiply(byte(word, 0), scaleFactor)
        let green = unpremultiply(byte(word, 8), scaleFactor)
        store16(&destinationRow, destinationOffset &+ pixel &* 2, UInt16(red) | UInt16(green) << 8)
    }
}

// Packs to RG32F: the first eight bytes of each pixel, copied as bits so a NaN keeps its payload. The source row is
// whole pixels.
private func packRG32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        store64(&destinationRow, destinationOffset &+ pixel &* 8, load64(sourceRow, pixel &* 16))
    }
}

// Packs to RG32F, premultiplying: component times alpha, in that order.
private func packRG32FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let destinationIndex = destinationOffset &+ pixel &* 8
        let scaleFactor = loadFloat(sourceRow, index &+ 12)
        storeFloat(&destinationRow, destinationIndex, loadFloat(sourceRow, index) * scaleFactor)
        storeFloat(&destinationRow, destinationIndex &+ 4, loadFloat(sourceRow, index &+ 4) * scaleFactor)
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RG32F, unpremultiplying.
private func packRG32FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else { return }
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + width * 16).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationRow = destination.mutableBytes
    for pixel in 0..<width {
        let index = pixel &* 16
        let destinationIndex = destinationOffset &+ pixel &* 8
        let alpha = loadFloat(sourceRow, index &+ 12)
        let scaleFactor: Float = alpha != 0 ? 1 / alpha : 1
        storeFloat(&destinationRow, destinationIndex, unpremultiply(loadFloat(sourceRow, index), scaleFactor))
        storeFloat(&destinationRow, destinationIndex &+ 4, unpremultiply(loadFloat(sourceRow, index &+ 4), scaleFactor))
    }
}

// END CODE SHARED WITH MOZILLA FIREFOX

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
