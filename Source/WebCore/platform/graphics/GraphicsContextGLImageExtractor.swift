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

#if ENABLE_WEBGL

public import WebCore_Private.Core.GraphicsContextGLImageExtractor
internal import CxxStdlib
internal import WebCore_Private.Core.AlphaPremultiplication
#if USE_CG
internal import CoreGraphics
#endif
internal import Foundation

extension WebCore.GraphicsContextGLImageExtractor {
    /// Whether uploading an image in format reads the alpha of the image.
    @cxx
    @implementation
    static func formatUsesAlpha(_ format: UInt32) -> Bool {
        switch format {
        case GL.red, GL.redInteger, GL.rg, GL.rgInteger, GL.rgb, GL.rgbInteger, GL.luminance, GL.depthComponent,
            GL.depthStencil:
            return false
        default:
            // ALPHA, LUMINANCE_ALPHA, RGBA, RGBA_INTEGER and any unexpected value.
            return true
        }
    }

    /// The alpha op that converts contents of sourceAlphaPremultiplication to the premultiplication the upload needs.
    @cxx
    @implementation
    static func alphaOpForPremultiplication(
        _ sourceAlphaPremultiplication: WebCore.AlphaPremultiplication,
        _ premultiplyAlpha: Bool
    ) -> AlphaOp {
        if sourceAlphaPremultiplication == .Premultiplied {
            if !premultiplyAlpha {
                return alphaOpDoUnmultiply
            }
        } else if premultiplyAlpha {
            return alphaOpDoPremultiply
        }
        return alphaOpDoNothing
    }

    /// AlphaOp's values, spelled by their raw values because AlphaOp is an unscoped enum.
    private static var alphaOpDoNothing: AlphaOp { .init(rawValue: 0) }
    private static var alphaOpDoPremultiply: AlphaOp { .init(rawValue: 1) }
    private static var alphaOpDoUnmultiply: AlphaOp { .init(rawValue: 2) }

    #if USE_CG

    /// Extracts the image: its status, such as width, height, source alignment, format and AlphaOp, and its pixels.
    ///
    /// The other fields of the result are meaningful only if `succeeded` is set, which is only for a supported image.
    @cxx
    @implementation
    static func extractCGImage(
        _ platformImage: CGImage?,
        _ sourceAlphaPremultiplication: OptionalAlphaPremultiplication,
        _ premultiplyAlpha: Bool
    ) -> WebCore.GraphicsContextGLExtractedCGImage {
        var result = WebCore.GraphicsContextGLExtractedCGImage()
        result.succeeded = extract(&result, platformImage, Optional(fromCxx: sourceAlphaPremultiplication), premultiplyAlpha)
        return result
    }

    private static func extract(
        _ result: inout WebCore.GraphicsContextGLExtractedCGImage,
        _ platformImage: CGImage?,
        _ sourceAlphaPremultiplication: WebCore.AlphaPremultiplication?,
        _ premultiplyAlpha: Bool
    ) -> Bool {
        var sourceAlphaPremultiplication = sourceAlphaPremultiplication
        var decodedImage = platformImage
        let width = UInt32(truncatingIfNeeded: decodedImage?.width ?? 0)
        let height = UInt32(truncatingIfNeeded: decodedImage?.height ?? 0)
        result.width = width
        result.height = height
        guard let original = decodedImage, width != 0, height != 0 else {
            return false
        }

        // See whether the image is using an indexed color space, and if so, re-render it into an RGB color space. The
        // image re-packing code requires color data, not color table indices, for the image data.
        if original.colorSpace?.model == .indexed {
            // FIXME: we should probably manually convert the image by indexing into the color table, which would allow
            // us to avoid premultiplying the alpha channel. Creation of a bitmap context with an alpha channel doesn't
            // seem to work unless it's premultiplied.
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
                return false
            }
            // Safety: CGContext.init takes no pixel data here (nil), so CG allocates and owns the context's pixels.
            let context = unsafe CGContext(
                data: nil,
                width: Int(width),
                height: Int(height),
                bitsPerComponent: 8,
                bytesPerRow: Int(width &* 4),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
            guard let bitmapContext = context else {
                return false
            }

            bitmapContext.setBlendMode(.copy)
            bitmapContext.interpolationQuality = .none
            bitmapContext.draw(original, in: CGRect(x: 0, y: 0, width: Int(width), height: Int(height)))

            // Now discard the original CG image and replace it with a copy from the bitmap context.
            // The bitmap context premultiplied the alpha, whatever the original contents held.
            sourceAlphaPremultiplication = .Premultiplied
            decodedImage = bitmapContext.makeImage()
        }

        guard let image = decodedImage else {
            return false
        }

        let bitsPerComponent = image.bitsPerComponent
        let bitsPerPixel = image.bitsPerPixel
        guard bitsPerComponent == 8 || bitsPerComponent == 16 else {
            return false
        }
        guard bitsPerPixel % bitsPerComponent == 0 else {
            return false
        }
        let componentsPerPixel = bitsPerPixel / bitsPerComponent

        let byteOrder = image.bitmapInfo.intersection(.byteOrderMask)
        var bigEndianSource = false
        // These could technically be combined into one large switch statement, but we prefer not to so that we fail fast
        // if we encounter an unexpected image configuration.
        if bitsPerComponent == 16 {
            switch byteOrder {
            case .byteOrder16Big:
                bigEndianSource = true
            case .byteOrder16Little:
                bigEndianSource = false
            case .byteOrderDefault:
                // This is a bug in earlier version of cg where the default endian is little whereas the decoded 16-bit
                // png image data is actually Big. Later version (10.6.4) no longer returns ByteOrderDefault.
                bigEndianSource = true
            default:
                return false
            }
        } else {
            switch byteOrder {
            case .byteOrder32Big:
                bigEndianSource = true
            case .byteOrder32Little:
                bigEndianSource = false
            case .byteOrderDefault:
                // It appears that the default byte order is actually big endian even on little endian architectures.
                bigEndianSource = true
            default:
                return false
            }
        }

        // The CGImage records the premultiplication of its contents, but the caller may know it to be recorded
        // incorrectly, in which case the caller's statement wins.
        var alphaFormat = AlphaFormat.none
        var imageAlphaPremultiplication: WebCore.AlphaPremultiplication?
        var shouldMakeAlphaChannelOpaque = false
        switch image.alphaInfo {
        case .premultipliedFirst:
            alphaFormat = .first
            imageAlphaPremultiplication = .Premultiplied
        case .first:
            alphaFormat = .first
            imageAlphaPremultiplication = .Unpremultiplied
        case .premultipliedLast:
            alphaFormat = .last
            imageAlphaPremultiplication = .Premultiplied
        case .last:
            alphaFormat = .last
            imageAlphaPremultiplication = .Unpremultiplied
        case .noneSkipFirst:
            // The skipped channel holds undefined values, so it must not take part in an alpha op.
            // It is made opaque below, as the upload reads it as the alpha channel.
            alphaFormat = .first
            shouldMakeAlphaChannelOpaque = true
        case .noneSkipLast:
            alphaFormat = .last
            shouldMakeAlphaChannelOpaque = true
        case .none:
            alphaFormat = .none
        default:
            return false
        }
        let alphaOp =
            if let imageAlphaPremultiplication {
                Self.alphaOpForPremultiplication(
                    sourceAlphaPremultiplication ?? imageAlphaPremultiplication,
                    premultiplyAlpha
                )
            } else {
                Self.alphaOpDoNothing
            }
        result.alphaOp = alphaOp

        let sourceFormat = Self.getSourceDataFormat(componentsPerPixel, alphaFormat, bitsPerComponent == 16, bigEndianSource)
        result.sourceFormat = sourceFormat
        if sourceFormat == .NumFormats {
            return false
        }

        guard let pixelData = image.dataProvider?.data else {
            return false
        }
        result.setPixelData(pixelData)

        var srcUnpackAlignment: UInt32 = 0
        let bytesPerRow = image.bytesPerRow
        let padding = UInt32(truncatingIfNeeded: bytesPerRow &- bitsPerPixel / 8 &* Int(width))
        if padding != 0 {
            srcUnpackAlignment = padding &+ 1
            while bytesPerRow % Int(srcUnpackAlignment) != 0 {
                srcUnpackAlignment &+= 1
            }
        }
        result.sourceUnpackAlignment = srcUnpackAlignment
        result.bytesPerRow = bytesPerRow
        result.needsOpaqueAlpha = shouldMakeAlphaChannelOpaque

        // Using a bitmap context created according to destination format and drawing the CGImage to the bitmap context
        // can also do the format conversion, but it would premultiply the alpha channel as a side effect.
        // Prefer to mannually Convert 16bit per-component formats to RGBA8 formats instead.
        if bitsPerComponent == 16 {
            guard let byteCount = Int(width).checkedMultiplied(by: Int(height))?.checkedMultiplied(by: 4) else {
                preconditionFailure("The converted image's size overflows")
            }
            var convertedData = Data(count: byteCount)
            do {
                var destination = convertedData.mutableSpan
                let source: Span<UInt8> = result.pixelBytes()
                let srcStrideInElements = bytesPerRow / MemoryLayout<UInt16>.size
                let dstStrideInElements = 4 * Int(width)
                for i in 0..<Int(height) {
                    Self.convert16BitFormatToRGBA8(
                        sourceFormat,
                        source,
                        i * srcStrideInElements,
                        &destination,
                        i * dstStrideInElements,
                        Int(width)
                    )
                }
            }
            // The converted pixels are tightly packed RGBA8.
            result.setPixelData(convertedData as CFData)
            result.sourceFormat = .RGBA8
            result.sourceUnpackAlignment = 1
            result.bytesPerRow = 4 * Int(width)
        }
        return true
    }

    private enum AlphaFormat {
        case none
        case first
        case last
    }

    /// The format of the pixels of an image with the given components, or NumFormats if the combination is unsupported.
    private static func getSourceDataFormat(
        _ componentsPerPixel: Int,
        _ alphaFormat: AlphaFormat,
        _ is16BitFormat: Bool,
        _ bigEndian: Bool
    ) -> DataFormat {
        precondition(componentsPerPixel > 0 && componentsPerPixel <= 4)
        // 8 bits little endian, 8 bits big endian, 16 bits little endian, 16 bits big endian.
        let formats: (DataFormat, DataFormat, DataFormat, DataFormat)
        switch (componentsPerPixel, alphaFormat) {
        case (1, .none):
            formats = (.R8, .R8, .R16Little, .R16Big)
        case (1, .first), (1, .last):
            formats = (.A8, .A8, .A16Little, .A16Big)
        case (2, .first):
            formats = (.RA8, .AR8, .AR16Little, .AR16Big)
        case (2, .last):
            formats = (.AR8, .RA8, .RA16Little, .RA16Big)
        case (3, .none):
            formats = (.BGR8, .RGB8, .RGB16Little, .RGB16Big)
        case (4, .first):
            formats = (.BGRA8, .ARGB8, .ARGB16Little, .ARGB16Big)
        case (4, .last):
            formats = (.ABGR8, .RGBA8, .RGBA16Little, .RGBA16Big)
        default:
            return .NumFormats
        }
        switch (is16BitFormat, bigEndian) {
        case (false, false): return formats.0
        case (false, true): return formats.1
        case (true, false): return formats.2
        case (true, true): return formats.3
        }
    }

    private static func convertColor16LittleTo8(_ value: UInt16) -> UInt8 {
        UInt8(truncatingIfNeeded: value >> 8)
    }

    private static func convertColor16BigTo8(_ value: UInt16) -> UInt8 {
        UInt8(truncatingIfNeeded: value & 0x00FF)
    }

    /// Where a channel of an RGBA8 pixel comes from: a component of the source pixel, or a constant.
    private enum Channel {
        case component(Int)
        case constant(UInt8)
    }

    /// Converts a row of pixelsPerRow pixels of a 16-bit format to RGBA8.
    ///
    /// The source is read as native-endian UInt16s, the first of which is at sourceStart (in UInt16s), and the destination from destinationStart.
    private static func convert16BitFormatToRGBA8(
        _ format: DataFormat,
        _ source: Span<UInt8>,
        _ sourceStart: Int,
        _ destination: inout MutableSpan<UInt8>,
        _ destinationStart: Int,
        _ pixelsPerRow: Int
    ) {
        let componentsPerPixel: Int
        let red: Channel
        let green: Channel
        let blue: Channel
        let alpha: Channel
        let bigEndian: Bool
        switch format {
        case .RGBA16Little, .RGBA16Big:
            (componentsPerPixel, red, green, blue, alpha) = (4, .component(0), .component(1), .component(2), .component(3))
        case .RGB16Little, .RGB16Big:
            (componentsPerPixel, red, green, blue, alpha) = (3, .component(0), .component(1), .component(2), .constant(0xFF))
        case .ARGB16Little, .ARGB16Big:
            (componentsPerPixel, red, green, blue, alpha) = (4, .component(1), .component(2), .component(3), .component(0))
        case .R16Little, .R16Big:
            (componentsPerPixel, red, green, blue, alpha) = (1, .component(0), .component(0), .component(0), .constant(0xFF))
        case .RA16Little, .RA16Big:
            (componentsPerPixel, red, green, blue, alpha) = (2, .component(0), .component(0), .component(0), .component(1))
        case .AR16Little, .AR16Big:
            (componentsPerPixel, red, green, blue, alpha) = (2, .component(1), .component(1), .component(1), .component(0))
        case .A16Little, .A16Big:
            (componentsPerPixel, red, green, blue, alpha) = (1, .constant(0), .constant(0), .constant(0), .component(0))
        default:
            assertionFailure()
            return
        }
        switch format {
        case .RGBA16Big, .RGB16Big, .ARGB16Big, .R16Big, .RA16Big, .AR16Big, .A16Big:
            bigEndian = true
        default:
            bigEndian = false
        }
        if bigEndian {
            convertRows(
                source,
                sourceStart,
                componentsPerPixel,
                &destination,
                destinationStart,
                pixelsPerRow,
                (red, green, blue, alpha),
                Self.convertColor16BigTo8
            )
        } else {
            convertRows(
                source,
                sourceStart,
                componentsPerPixel,
                &destination,
                destinationStart,
                pixelsPerRow,
                (red, green, blue, alpha),
                Self.convertColor16LittleTo8
            )
        }
    }

    @inline(always)
    private static func convertRows(
        _ source: Span<UInt8>,
        _ sourceStart: Int,
        _ componentsPerPixel: Int,
        _ destination: inout MutableSpan<UInt8>,
        _ destinationStart: Int,
        _ pixelsPerRow: Int,
        _ channels: (red: Channel, green: Channel, blue: Channel, alpha: Channel),
        _ to8: (UInt16) -> UInt8
    ) {
        for pixel in 0..<pixelsPerRow {
            let sourcePixel = sourceStart + pixel * componentsPerPixel
            let destinationPixel = destinationStart + pixel * 4
            // The UInt16s of the source are in the order of the machine: little endian on every CG platform.
            func value(_ channel: Channel) -> UInt8 {
                switch channel {
                case .component(let index):
                    let offset = (sourcePixel + index) * 2
                    return to8(UInt16(source[offset]) | UInt16(source[offset + 1]) << 8)
                case .constant(let constant):
                    return constant
                }
            }
            destination[destinationPixel] = value(channels.red)
            destination[destinationPixel + 1] = value(channels.green)
            destination[destinationPixel + 2] = value(channels.blue)
            destination[destinationPixel + 3] = value(channels.alpha)
        }
    }

    #endif // USE_CG
}

#endif
