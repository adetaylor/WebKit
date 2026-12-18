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

// Pixel packing routines to the 32-bit float formats. Each reads a row of the RGBA32F intermediate, four floats a pixel.
func packFloatKernel(
    to format: DataFormat,
    _ operation: AlphaOperation
) -> RowKernel {
    switch (format, operation) {
    case (.RGB32F, .doNothing):
        packRGB32F
    case (.RGB32F, .doPremultiply):
        packRGB32FPremultiply
    case (.RGB32F, .doUnmultiply):
        packRGB32FUnmultiply
    case (.RGBA32F, .doPremultiply):
        packRGBA32FPremultiply
    case (.RGBA32F, .doUnmultiply):
        packRGBA32FUnmultiply
    case (.A32F, .doNothing):
        packA32F
    case (.R32F, .doNothing):
        packR32F
    case (.R32F, .doPremultiply):
        packR32FPremultiply
    case (.R32F, .doUnmultiply):
        packR32FUnmultiply
    case (.RA32F, .doNothing):
        packRA32F
    case (.RA32F, .doPremultiply):
        packRA32FPremultiply
    case (.RA32F, .doUnmultiply):
        packRA32FUnmultiply
    default:
        skipRow
    }
}

// Copies a component as its bit pattern, so a signalling NaN is kept.
@inline(always)
private func copyFloat(_ source: RawSpan, _ sourceOffset: Int, _ destination: inout MutableRawSpan, _ destinationOffset: Int) {
    store32(&destination, destinationOffset, load32(source, sourceOffset))
}

@inline(always)
private func unmultiplyScaleFactor(_ alpha: Float) -> Float {
    alpha != 0 ? 1 / alpha : 1
}

// Packs to RGB32F.
private func packRGB32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 12)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 12
        copyFloat(sourceBytes, sourceIndex, &destinationBytes, destinationIndex)
        copyFloat(sourceBytes, sourceIndex &+ 4, &destinationBytes, destinationIndex &+ 4)
        copyFloat(sourceBytes, sourceIndex &+ 8, &destinationBytes, destinationIndex &+ 8)
    }
}

// Packs to RGB32F, premultiplying.
private func packRGB32FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 12)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 12
        let scaleFactor = loadFloat(sourceBytes, sourceIndex &+ 12)
        storeFloat(&destinationBytes, destinationIndex, loadFloat(sourceBytes, sourceIndex) * scaleFactor)
        storeFloat(&destinationBytes, destinationIndex &+ 4, loadFloat(sourceBytes, sourceIndex &+ 4) * scaleFactor)
        storeFloat(&destinationBytes, destinationIndex &+ 8, loadFloat(sourceBytes, sourceIndex &+ 8) * scaleFactor)
    }
}

// Packs to RGB32F, unpremultiplying.
private func packRGB32FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 12)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 12
        let scaleFactor = unmultiplyScaleFactor(loadFloat(sourceBytes, sourceIndex &+ 12))
        storeFloat(&destinationBytes, destinationIndex, unpremultiply(loadFloat(sourceBytes, sourceIndex), scaleFactor))
        storeFloat(&destinationBytes, destinationIndex &+ 4, unpremultiply(loadFloat(sourceBytes, sourceIndex &+ 4), scaleFactor))
        storeFloat(&destinationBytes, destinationIndex &+ 8, unpremultiply(loadFloat(sourceBytes, sourceIndex &+ 8), scaleFactor))
    }
}

// Packs to RGBA32F, premultiplying. The factor is the first operand: on arm64 the product of two NaNs of the same kind
// is the first one.
private func packRGBA32FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 16)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ sourceIndex
        let scaleFactor = loadFloat(sourceBytes, sourceIndex &+ 12)
        storeFloat(&destinationBytes, destinationIndex, scaleFactor * loadFloat(sourceBytes, sourceIndex))
        storeFloat(&destinationBytes, destinationIndex &+ 4, scaleFactor * loadFloat(sourceBytes, sourceIndex &+ 4))
        storeFloat(&destinationBytes, destinationIndex &+ 8, scaleFactor * loadFloat(sourceBytes, sourceIndex &+ 8))
        storeFloat(&destinationBytes, destinationIndex &+ 12, scaleFactor)
    }
}

// Packs to RGBA32F, unpremultiplying.
private func packRGBA32FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 16)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ sourceIndex
        let alpha = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = unmultiplyScaleFactor(alpha)
        storeFloat(&destinationBytes, destinationIndex, unpremultiply(loadFloat(sourceBytes, sourceIndex), scaleFactor))
        storeFloat(&destinationBytes, destinationIndex &+ 4, unpremultiply(loadFloat(sourceBytes, sourceIndex &+ 4), scaleFactor))
        storeFloat(&destinationBytes, destinationIndex &+ 8, unpremultiply(loadFloat(sourceBytes, sourceIndex &+ 8), scaleFactor))
        storeFloat(&destinationBytes, destinationIndex &+ 12, alpha)
    }
}

// Packs to A32F.
private func packA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        copyFloat(sourceBytes, pixel &* rgba32FPixelBytes &+ 12, &destinationBytes, destinationOffset &+ pixel &* 4)
    }
}

// Packs to R32F.
private func packR32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        copyFloat(sourceBytes, pixel &* rgba32FPixelBytes, &destinationBytes, destinationOffset &+ pixel &* 4)
    }
}

// Packs to R32F, premultiplying.
private func packR32FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let scaleFactor = loadFloat(sourceBytes, sourceIndex &+ 12)
        storeFloat(&destinationBytes, destinationOffset &+ pixel &* 4, loadFloat(sourceBytes, sourceIndex) * scaleFactor)
    }
}

// Packs to R32F, unpremultiplying.
private func packR32FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let scaleFactor = unmultiplyScaleFactor(loadFloat(sourceBytes, sourceIndex &+ 12))
        storeFloat(&destinationBytes, destinationOffset &+ pixel &* 4, unpremultiply(loadFloat(sourceBytes, sourceIndex), scaleFactor))
    }
}

// Packs to RA32F.
private func packRA32F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        copyFloat(sourceBytes, sourceIndex, &destinationBytes, destinationIndex)
        copyFloat(sourceBytes, sourceIndex &+ 12, &destinationBytes, destinationIndex &+ 4)
    }
}

// Packs to RA32F, premultiplying. The color is the first operand: on arm64 the product of two NaNs of the same kind
// is the first one.
private func packRA32FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        let colour = loadFloat(sourceBytes, sourceIndex)
        let scaleFactor = loadFloat(sourceBytes, sourceIndex &+ 12)
        storeFloat(&destinationBytes, destinationIndex, colour * scaleFactor)
        storeFloat(&destinationBytes, destinationIndex &+ 4, scaleFactor)
    }
}

// Packs to RA32F, unpremultiplying.
private func packRA32FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let pixels = 0..<width
    guard !pixels.isEmpty else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in pixels {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        let alpha = loadFloat(sourceBytes, sourceIndex &+ 12)
        storeFloat(&destinationBytes, destinationIndex, unpremultiply(loadFloat(sourceBytes, sourceIndex), unmultiplyScaleFactor(alpha)))
        storeFloat(&destinationBytes, destinationIndex &+ 4, alpha)
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
