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

// Following Float to Half-Float conversion code is from the implementation of ftp://www.fox-toolkit.org/pub/fasthalffloatconversion.pdf,
// "Fast Half Float Conversions" by Jeroen van der Zijp, November 2008 (Revised September 2010).
// Specially, the basetable[512] and shifttable[512] are generated as follows:
// std::array<uint16_t, 512> basetable;
// std::array<uint8_t, 512> shifttable;
//
// void generatetables()
// {
//     for (unsigned i = 0; i < 256; ++i){
//         int e = i - 127;
//         if (e < -24){ // Very small numbers map to zero
//             basetable[i | 0x000] = 0x0000;
//             basetable[i | 0x100] = 0x8000;
//             shifttable[i | 0x000] = 24;
//             shifttable[i | 0x100] = 24;
//         }
//         else if (e < -14) { // Small numbers map to denorms
//             basetable[i | 0x000] = (0x0400>>(-e-14));
//             basetable[i | 0x100] = (0x0400>>(-e-14)) | 0x8000;
//             shifttable[i | 0x000] = -e-1;
//             shifttable[i | 0x100] = -e-1;
//         }
//         else if (e <= 15){ // Normal numbers just lose precision
//             basetable[i | 0x000] = ((e+15)<<10);
//             basetable[i| 0x100] = ((e+15)<<10) | 0x8000;
//             shifttable[i|0x000] = 13;
//             shifttable[i|0x100] = 13;
//         }
//         else if (e<128){ // Large numbers map to Infinity
//             basetable[i|0x000] = 0x7C00;
//             basetable[i|0x100] = 0xFC00;
//             shifttable[i|0x000] = 24;
//             shifttable[i|0x100] = 24;
//         }
//         else { // Infinity and NaN's stay Infinity and NaN's
//             basetable[i|0x000] = 0x7C00;
//             basetable[i|0x100] = 0xFC00;
//             shifttable[i|0x000] = 13;
//             shifttable[i|0x100] = 13;
//        }
//     }
// }

private let baseTable: InlineArray<512, UInt16> = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 1, 2, 4, 8, 16, 32, 64, 128, 256,
    512, 1024, 2048, 3072, 4096, 5120, 6144, 7168, 8192, 9216, 10240, 11264, 12288, 13312, 14336, 15360,
    16384, 17408, 18432, 19456, 20480, 21504, 22528, 23552, 24576, 25600, 26624, 27648, 28672, 29696, 30720, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744, 31744,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
    32768, 32768, 32768, 32768, 32768, 32768, 32768, 32769, 32770, 32772, 32776, 32784, 32800, 32832, 32896, 33024,
    33280, 33792, 34816, 35840, 36864, 37888, 38912, 39936, 40960, 41984, 43008, 44032, 45056, 46080, 47104, 48128,
    49152, 50176, 51200, 52224, 53248, 54272, 55296, 56320, 57344, 58368, 59392, 60416, 61440, 62464, 63488, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
    64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512, 64512,
]

private let shiftTable: InlineArray<512, UInt8> = [
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15,
    14, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 13,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15,
    14, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24,
    24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 13,
]

// Converts a float to a half float by a table lookup on the float's bits, NaN and denormals included.
@inline(always)
private func convertFloatToHalfFloat(_ value: Float) -> UInt16 {
    let bits = value.bitPattern
    let signExponent = Int((bits >> 23) & 0x1ff)
    return baseTable[signExponent] &+ UInt16(truncatingIfNeeded: (bits & 0x007f_ffff) >> UInt32(shiftTable[signExponent]))
}

// The kernel for a (format, operation) pair.
func packHalfFloatKernel(
    to format: DataFormat,
    _ operation: AlphaOperation
) -> RowKernel {
    switch (format, operation) {
    case (.RGBA16F, .doNothing):
        packRGBA16F
    case (.RGBA16F, .doPremultiply):
        packRGBA16FPremultiply
    case (.RGBA16F, .doUnmultiply):
        packRGBA16FUnmultiply
    case (.RGB16F, .doNothing):
        packRGB16F
    case (.RGB16F, .doPremultiply):
        packRGB16FPremultiply
    case (.RGB16F, .doUnmultiply):
        packRGB16FUnmultiply
    case (.RA16F, .doNothing):
        packRA16F
    case (.RA16F, .doPremultiply):
        packRA16FPremultiply
    case (.RA16F, .doUnmultiply):
        packRA16FUnmultiply
    case (.R16F, .doNothing):
        packR16F
    case (.R16F, .doPremultiply):
        packR16FPremultiply
    case (.R16F, .doUnmultiply):
        packR16FUnmultiply
    case (.A16F, .doNothing):
        packA16F
    case (.RG16F, .doNothing):
        packRG16F
    case (.RG16F, .doPremultiply):
        packRG16FPremultiply
    case (.RG16F, .doUnmultiply):
        packRG16FUnmultiply
    default:
        skipRow
    }
}

// Packs to RGBA16F.
private func packRGBA16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(component2))
        store16(&destinationBytes, destinationIndex &+ 6, convertFloatToHalfFloat(component3))
    }
}

// Packs to RGBA16F, premultiplying.
private func packRGBA16FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = component3
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(component2 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 6, convertFloatToHalfFloat(component3))
    }
}

// Packs to RGBA16F, unpremultiplying.
private func packRGBA16FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 8)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 8
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor: Float = component3 != 0 ? 1 / component3 : 1
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(unpremultiply(component0, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(unpremultiply(component1, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(unpremultiply(component2, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 6, convertFloatToHalfFloat(component3))
    }
}

// Packs to RGB16F.
private func packRGB16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 6)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 6
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(component2))
    }
}

// Packs to RGB16F, premultiplying.
private func packRGB16FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 6)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 6
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = component3
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(component2 * scaleFactor))
    }
}

// Packs to RGB16F, unpremultiplying.
private func packRGB16FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 6)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 6
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component2 = loadFloat(sourceBytes, sourceIndex &+ 8)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor: Float = component3 != 0 ? 1 / component3 : 1
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(unpremultiply(component0, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(unpremultiply(component1, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 4, convertFloatToHalfFloat(unpremultiply(component2, scaleFactor)))
    }
}

// Packs to RA16F.
private func packRA16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component3))
    }
}

// Packs to RA16F, premultiplying.
private func packRA16FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = component3
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component3))
    }
}

// Packs to RA16F, unpremultiplying.
private func packRA16FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor: Float = component3 != 0 ? 1 / component3 : 1
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(unpremultiply(component0, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component3))
    }
}

// Packs to R16F.
private func packR16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 2
        let component0 = loadFloat(sourceBytes, sourceIndex)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0))
    }
}

// Packs to R16F, premultiplying.
private func packR16FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 2
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = component3
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0 * scaleFactor))
    }
}

// Packs to R16F, unpremultiplying.
private func packR16FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 2
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor: Float = component3 != 0 ? 1 / component3 : 1
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(unpremultiply(component0, scaleFactor)))
    }
}

// Packs to A16F.
private func packA16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 2)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 2
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component3))
    }
}

// Packs to RG16F.
private func packRG16F(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1))
    }
}

// Packs to RG16F, premultiplying.
private func packRG16FPremultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor = component3
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(component0 * scaleFactor))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(component1 * scaleFactor))
    }
}

// FIXME: this routine is lossy and must be removed.
// Packs to RG16F, unpremultiplying.
private func packRG16FUnmultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    guard width > 0 else {
        return
    }
    let sourceBytes = source.extracting(sourceOffset..<sourceOffset + width * rgba32FPixelBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: width * 4)
    var destinationBytes = destination.mutableBytes
    for pixel in 0..<width {
        let sourceIndex = pixel &* rgba32FPixelBytes
        let destinationIndex = destinationOffset &+ pixel &* 4
        let component0 = loadFloat(sourceBytes, sourceIndex)
        let component1 = loadFloat(sourceBytes, sourceIndex &+ 4)
        let component3 = loadFloat(sourceBytes, sourceIndex &+ 12)
        let scaleFactor: Float = component3 != 0 ? 1 / component3 : 1
        store16(&destinationBytes, destinationIndex, convertFloatToHalfFloat(unpremultiply(component0, scaleFactor)))
        store16(&destinationBytes, destinationIndex &+ 2, convertFloatToHalfFloat(unpremultiply(component1, scaleFactor)))
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
