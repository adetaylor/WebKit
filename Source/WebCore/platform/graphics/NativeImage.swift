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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.DecodingOptions
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.ImageDecoder
import WebCore_Private.Core.ImageTypes
import WebCore_Private.Core.Color
import WebCore_Private.Core.NativeImage
import WebCore_Private.Core.ShareableBitmap
import WebCore_Private.Core.SharedBuffer

// The answers every port's NativeImage gives from its color space, whatever the platform image is.
extension WebCore.NativeImage {
    /// Whether the image's color space uses the ITU-R BT.2100 transfer function.
    @cxx
    @implementation
    public func hasHDRContent() -> Bool {
        // Through self, so a subclass's colorSpace() answers.
        self.colorSpace().usesITUR_2100TF()
    }
}

#if USE_CG

import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import WebCore_Private.Core.FEImageParameters
import WebCore_Private.Core.FilterEffectView
import WebCore_Private.Core.ImageOrientation
import WebCore_Private.Core.AlphaPremultiplication
import WebCore_Private.Core.PixelBuffer
import WebCore_Private.Core.PixelBufferFormat
import WebCore_Private.Core.PixelBufferSwiftBridge
import WebCore_Private.Core.ImageRotationSessionVT
import WebCore_Private.Core.IntSize
import WebCore_Private.Core.PixelFormat

// The answers NativeImage reads from the image it holds. RemoteNativeImageProxy overrides the virtual ones; each reads
// the stored image, not the virtual platformImage(), as the C++ did.
extension WebCore.NativeImage {
    /// The size in pixels of the image; empty if there is none.
    @cxx
    @implementation
    public func size() -> WebCore.IntSize {
        guard let image = WebCore.nativeImageCopyStoredPlatformImage(self) else {
            return WebCore.IntSize()
        }
        return WebCore.IntSize(Int32(truncatingIfNeeded: image.width), Int32(truncatingIfNeeded: image.height))
    }

    /// Whether the image has an alpha channel, premultiplied or not.
    @cxx
    @implementation
    public func hasAlpha() -> Bool {
        switch WebCore.nativeImageCopyStoredPlatformImage(self)?.alphaInfo {
        case .premultipliedLast, .premultipliedFirst, .last, .first:
            return true
        default:
            return false
        }
    }

    /// The color space of the image; a null one if there is no image.
    @cxx
    @implementation
    public func colorSpace() -> WebCore.ColorSpace {
        // FIXME: Swift cannot build the RetainPtr itself (its pointer imports as OpaquePointer, and a CGColorSpace does not
        // convert to RetainPtr<CGColorSpace>): this C++ helper retains it.
        WebCore.filterEffectColorSpace(WebCore.nativeImageCopyStoredPlatformImage(self)?.colorSpace)
    }
}

extension WebCore.NativeImage {
    /// The image turned to be upright for the orientation, as a NativeImage of its own; none if it cannot be rotated.
    @cxx
    @implementation
    public func rotatedImage(_ orientation: WebCore.ImageOrientation) -> WebCore.RefPtrNativeImage {
        var rotationSession = WebCore.ImageRotationSessionVT(.No)
        return rotationSession.applyRotation(self, orientation, .Yes)
    }

    /// Drops the image, and the subimages cut from it, from the subimage cache.
    @cxx
    @implementation
    public func clearSubimages() {
        // The retained copy of the stored platform image: what platformImage() answers for a CG NativeImage.
        if let image = WebCore.nativeImageCopyStoredPlatformImage(self) {
            CGSubimageCache.existingSingleton()?.clearImageAndSubimages(image)
        }
    }
}

extension WebCore.NativeImage {
    /// Tightly packed unpremultiplied RGBA pixels at the depth the image was decoded at; empty when the decoded form cannot
    /// be read this way.
    @cxx
    @implementation
    public func unpremultipliedPixels() -> WebCore.NativeImage.UnpremultipliedPixels {
        var result = WebCore.NativeImage.UnpremultipliedPixels()
        guard let image = WebCore.nativeImageCopyStoredPlatformImage(self) else {
            return result
        }

        let alphaIsFirst: Bool
        switch image.alphaInfo {
        case .last:
            alphaIsFirst = false
        case .first:
            alphaIsFirst = true
        default:
            return result
        }

        // An indexed image holds color table indices rather than colors.
        guard image.colorSpace?.model == .rgb else {
            return result
        }

        let width = image.width
        let height = image.height
        let bitsPerComponent = image.bitsPerComponent
        // Half float components share the 16 bit depth but not the unorm encoding. Four channels, per the alpha infos
        // accepted above.
        guard width != 0, height != 0, bitsPerComponent == 8 || bitsPerComponent == 16,
            !image.bitmapInfo.contains(.floatComponents), image.bitsPerPixel == bitsPerComponent * 4
        else {
            return result
        }

        // Only orders which leave the channels where the alpha info names them are handled.
        let byteOrder = image.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue
        var littleEndianComponents = false
        if bitsPerComponent == 16 {
            switch byteOrder {
            case CGBitmapInfo.byteOrder16Little.rawValue:
                littleEndianComponents = true
            case CGBitmapInfo.byteOrder16Big.rawValue, 0: // CoreGraphics reports 0 for big endian 16-bit decodes.
                break
            default:
                return result
            }
        } else if byteOrder != CGBitmapInfo.byteOrder32Big.rawValue && byteOrder != 0 {
            return result
        }

        let sourceBytesPerPixel = bitsPerComponent / 2 // Four channels of bitsPerComponent bits each.
        let sourceBytesPerRow = image.bytesPerRow
        guard let sourceRowBytes = sourceBytesPerPixel.checkedMultiplied(by: width), sourceRowBytes <= sourceBytesPerRow,
            let sourceLength = sourceBytesPerRow.checkedMultiplied(by: height)
        else {
            return result
        }

        // 16-bit decodes keep their depth where there is a pixel format that can hold it, since narrowing is exactly the
        // precision loss a data texture packed at 16 bits cannot afford.
        var keepSixteenBits = false
        #if ENABLE_PIXEL_FORMAT_RGBA16
        keepSixteenBits = bitsPerComponent == 16
        #endif
        let destinationBytesPerPixel = keepSixteenBits ? 8 : 4
        let destinationBytesPerRow = width.checkedMultiplied(by: destinationBytesPerPixel)
        guard let destinationBytesPerRow, let destinationLength = destinationBytesPerRow.checkedMultiplied(by: height),
            let sourceData = image.dataProvider?.data
        else {
            return result
        }

        let sourceBytes = sourceData as Data
        let source = sourceBytes.span
        guard source.count >= sourceLength, result.pixels.tryGrow(destinationLength),
            let sourceGeometry = VImageGeometry(
                width: width,
                height: height,
                rowBytes: sourceBytesPerRow,
                bytesPerPixel: sourceBytesPerPixel,
                byteCount: source.count
            ),
            let destinationGeometry = VImageGeometry(
                width: width,
                height: height,
                rowBytes: destinationBytesPerRow,
                bytesPerPixel: destinationBytesPerPixel,
                byteCount: destinationLength
            )
        else {
            return WebCore.NativeImage.UnpremultipliedPixels()
        }
        // The source channel landing at each destination position; the result is always RGBA.
        let permuteMap: SIMD4<UInt8> = alphaIsFirst ? SIMD4(1, 2, 3, 0) : SIMD4(0, 1, 2, 3)

        var destination: MutableSpan<UInt8> = result.pixels.mutableSpan()
        if bitsPerComponent == 8 {
            guard vImagePermuteChannels8(source: source, sourceGeometry, destination: &destination, destinationGeometry, map: permuteMap)
            else {
                return WebCore.NativeImage.UnpremultipliedPixels()
            }
            result.format = .RGBA8
            return result
        }

        // vImage reads 16-bit components in host order, so a big endian decode is swapped first. The swap reads straight
        // from the decode, so it also does the copy and drops any row padding.
        var hostOrderSource = WTF.VectorUInt8()
        if !littleEndianComponents {
            guard let hostOrderRowBytes = sourceBytesPerPixel.checkedMultiplied(by: width),
                let hostOrderLength = hostOrderRowBytes.checkedMultiplied(by: height), hostOrderSource.tryGrow(hostOrderLength),
                let componentsPerRow = width.checkedMultiplied(by: 4),
                // Planar16U counts 16-bit components, so a row is all four channels of every pixel in it.
                let bigEndianGeometry = VImageGeometry(
                    width: componentsPerRow,
                    height: height,
                    rowBytes: sourceBytesPerRow,
                    bytesPerPixel: 2,
                    byteCount: source.count
                ),
                let hostOrderGeometry = VImageGeometry(
                    width: componentsPerRow,
                    height: height,
                    rowBytes: hostOrderRowBytes,
                    bytesPerPixel: 2,
                    byteCount: hostOrderLength
                )
            else {
                return WebCore.NativeImage.UnpremultipliedPixels()
            }
            var swapped: MutableSpan<UInt8> = hostOrderSource.mutableSpan()
            guard vImageByteSwapComponents16(source: source, bigEndianGeometry, destination: &swapped, hostOrderGeometry) else {
                return WebCore.NativeImage.UnpremultipliedPixels()
            }
        }
        let hostOrderRowBytes = sourceBytesPerPixel * width
        let converted: Bool
        if littleEndianComponents {
            converted = convertSixteenBitPixels(
                source: source,
                sourceGeometry,
                destination: &destination,
                destinationGeometry,
                keepSixteenBits: keepSixteenBits,
                map: permuteMap
            )
        } else {
            guard
                let hostOrderGeometry = VImageGeometry(
                    width: width,
                    height: height,
                    rowBytes: hostOrderRowBytes,
                    bytesPerPixel: sourceBytesPerPixel,
                    byteCount: hostOrderSource.size()
                )
            else {
                return WebCore.NativeImage.UnpremultipliedPixels()
            }
            let hostOrderBytes: Span<UInt8> = hostOrderSource.span()
            converted = convertSixteenBitPixels(
                source: hostOrderBytes,
                hostOrderGeometry,
                destination: &destination,
                destinationGeometry,
                keepSixteenBits: keepSixteenBits,
                map: permuteMap
            )
        }
        guard converted else {
            return WebCore.NativeImage.UnpremultipliedPixels()
        }
        result.format = keepSixteenBits ? .RGBA16 : .RGBA8
        return result
    }
}

private let noFlags = vImage_Flags(kvImageNoFlags)

// The vImage calls of NativeImage.unpremultipliedPixels(), over four-channel images with a validated source span.
// Each is true when vImage succeeds.

// Copies 8-bit pixels with the channels in the order `map` names.
// Safety: the geometries were validated against the spans, and requireBytesPerPixel() matches what the call reads.
private func vImagePermuteChannels8(
    source: Span<UInt8>,
    _ sourceGeometry: VImageGeometry,
    destination: inout MutableSpan<UInt8>,
    _ destinationGeometry: VImageGeometry,
    map: SIMD4<UInt8>
) -> Bool {
    sourceGeometry.requireBytesPerPixel(4)
    destinationGeometry.requireBytesPerPixel(4)
    return unsafe withVImageBuffers(source: source, sourceGeometry, destination: &destination, destinationGeometry) { source, destination in
        unsafe withVImageBytes(map) { map in
            unsafe vImagePermuteChannels_ARGB8888(&source, &destination, map, noFlags) == kvImageNoError
        }
    }
}

// Copies 16-bit pixels with the channels in the order `map` names.
// Safety: the geometries were validated against the spans, and requireBytesPerPixel() matches what the call reads.
private func vImagePermuteChannels16(
    source: Span<UInt8>,
    _ sourceGeometry: VImageGeometry,
    destination: inout MutableSpan<UInt8>,
    _ destinationGeometry: VImageGeometry,
    map: SIMD4<UInt8>
) -> Bool {
    sourceGeometry.requireBytesPerPixel(8)
    destinationGeometry.requireBytesPerPixel(8)
    return unsafe withVImageBuffers(source: source, sourceGeometry, destination: &destination, destinationGeometry) { source, destination in
        unsafe withVImageBytes(map) { map in
            unsafe vImagePermuteChannels_ARGB16U(&source, &destination, map, noFlags) == kvImageNoError
        }
    }
}

// Swaps the bytes of each 16-bit component. The geometries count components as their pixels.
// Safety: the geometries were validated against the spans, and requireBytesPerPixel() matches what the call reads.
private func vImageByteSwapComponents16(
    source: Span<UInt8>,
    _ sourceGeometry: VImageGeometry,
    destination: inout MutableSpan<UInt8>,
    _ destinationGeometry: VImageGeometry
) -> Bool {
    sourceGeometry.requireBytesPerPixel(2)
    destinationGeometry.requireBytesPerPixel(2)
    return unsafe withVImageBuffers(source: source, sourceGeometry, destination: &destination, destinationGeometry) { source, destination in
        unsafe vImageByteSwap_Planar16U(&source, &destination, noFlags) == kvImageNoError
    }
}

// Narrows 16-bit pixels to 8 bits with (value * 255 + 32767) / 65535, and permutes the channels as `map` names.
// Safety: the geometries were validated against the spans, and requireBytesPerPixel() matches what the call reads.
private func vImageNarrowChannels16To8(
    source: Span<UInt8>,
    _ sourceGeometry: VImageGeometry,
    destination: inout MutableSpan<UInt8>,
    _ destinationGeometry: VImageGeometry,
    map: SIMD4<UInt8>
) -> Bool {
    sourceGeometry.requireBytesPerPixel(8)
    destinationGeometry.requireBytesPerPixel(4)
    return unsafe withVImageBuffers(source: source, sourceGeometry, destination: &destination, destinationGeometry) { source, destination in
        unsafe withVImageBytes(map) { map in
            unsafe withVImageBytes(SIMD4(0, 0, 0, 0)) { unusedBackgroundColor in
                unsafe vImageConvert_ARGB16UToARGB8888(&source, &destination, map, 0, unusedBackgroundColor, noFlags) == kvImageNoError
            }
        }
    }
}

private func convertSixteenBitPixels(
    source: Span<UInt8>,
    _ sourceGeometry: VImageGeometry,
    destination: inout MutableSpan<UInt8>,
    _ destinationGeometry: VImageGeometry,
    keepSixteenBits: Bool,
    map: SIMD4<UInt8>
) -> Bool {
    if keepSixteenBits {
        return vImagePermuteChannels16(source: source, sourceGeometry, destination: &destination, destinationGeometry, map: map)
    }
    return vImageNarrowChannels16To8(source: source, sourceGeometry, destination: &destination, destinationGeometry, map: map)
}

// The NativeImage rows over a CGImage.
extension WebCore.NativeImage {
    /// The bytes of the stored image, and of its gain map's pixel buffer when it has one.
    @cxx
    @implementation
    public func sizeInBytes() -> Int {
        let image = WebCore.nativeImageCopyStoredPlatformImage(self)
        return (image?.height ?? 0) * (image?.bytesPerRow ?? 0) + gainMapDataSize()
    }
}

extension WebCore.NativeImage {
    /// The image of a platform image with no gain map; none if it is null or larger than an int.
    @cxx
    @implementation
    public static func create(_ image: WebCore.PlatformImagePtr) -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(image, WebCore.OptionalGainMap())
    }

    /// The image of the pixel buffer's bytes, which the image keeps; none if the buffer is empty, its format has no
    /// CGImage, or the image cannot be made.
    @cxx
    @implementation
    public static func create(_ pixelBuffer: WebCore.RefPixelBuffer) -> WebCore.RefPtrNativeImage {
        let access = WebCore.PixelBufferAccess(pixelBuffer.get())
        if access.sourceView().size().isEmpty() {
            return WebCore.RefPtrNativeImage()
        }
        let isPremultiplied = access.alphaFormat() == .Premultiplied
        let alphaLast: CGImageAlphaInfo = isPremultiplied ? .premultipliedLast : .last
        let alphaFirst: CGImageAlphaInfo = isPremultiplied ? .premultipliedFirst : .first
        // RGBA == byteOrder32Big | alpha*Last; BGRA == byteOrder32Little | alpha*First.
        // At 16 bits per component the byte order names the order within each component rather than the
        // channel order, which the alpha info alone gives; little matches the native uint16 stored here.
        let bitmapInfo: UInt32
        switch access.pixelFormat() {
        case .RGBX8:
            bitmapInfo = CGImageByteOrderInfo.order32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        case .RGBA8:
            bitmapInfo = CGImageByteOrderInfo.order32Big.rawValue | alphaLast.rawValue
        case .BGRX8:
            bitmapInfo = CGImageByteOrderInfo.order32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        case .BGRA8:
            bitmapInfo = CGImageByteOrderInfo.order32Little.rawValue | alphaFirst.rawValue
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        case .RGBA16F:
            bitmapInfo = CGImageByteOrderInfo.order16Host.rawValue | CGImageComponentInfo.float.rawValue | alphaLast.rawValue
        #endif
        #if ENABLE_PIXEL_FORMAT_RGBA16
        case .RGBA16:
            bitmapInfo = CGImageByteOrderInfo.order16Little.rawValue | alphaLast.rawValue
        #endif
        default:
            // RGB10 and RGB10A8 are not supported pixel formats of a PixelBuffer.
            return WebCore.RefPtrNativeImage()
        }
        return WebCore.nativeImageOfPixelBufferBytes(pixelBuffer, CGBitmapInfo(rawValue: bitmapInfo))
    }

    /// The base and the current headroom of the image: the base from the platform image, the current one the gain map's
    /// when it has one.
    @cxx
    @implementation
    public func computeHeadroom() {
        #if HAVE_SUPPORT_HDR_DISPLAY
        let contentHeadroom = WebCore.nativeImageCopyStoredPlatformImage(self)?.contentHeadroom ?? 0
        #else
        let contentHeadroom: Float = 1
        #endif
        let base = WebCore.Headroom(max(contentHeadroom, 1))
        // The reference white is 203 nits and the default peak 1000 nits.
        if self.hasHDRGainMap() {
            #if ASSERT_ENABLED
            precondition(base.headroom == 1)
            #endif
            storeHeadroom(base: base, current: WebCore.Headroom(1000.0 / 203.0))
        } else {
            storeHeadroom(base: base, current: base)
        }
    }

    // Safety: the headroom members are plain values of this image, and the constructor and the image's creator are the
    // only writers (the image is not shared yet).
    private func storeHeadroom(base: WebCore.Headroom, current: WebCore.Headroom) {
        unsafe self.m_baseImageHeadroom = base
        unsafe self.m_headroom = current
    }

    /// The color of a one pixel image, un-premultiplied; none for any other size.
    @cxx
    @implementation
    public func singlePixelSolidColor() -> WebCore.OptionalColor {
        guard self.size() == WebCore.IntSize(1, 1), let image = WebCore.nativeImageCopyPlatformImage(self),
            let pixel = singlePixelRGBA(image)
        else {
            return WebCore.OptionalColor()
        }
        if pixel.3 == 0 {
            return WebCore.OptionalColor(WebCore.GraphicsContextSwiftBridge.transparentBlackColor())
        }
        let alpha = Int32(pixel.3)
        let red = Int32(pixel.0) * 255 / alpha
        let green = Int32(pixel.1) * 255 / alpha
        let blue = Int32(pixel.2) * 255 / alpha
        let color = WebCore.GraphicsContextSwiftBridge.srgbaColorClampingExceptAlpha(red, green, blue, pixel.3)
        return WebCore.OptionalColor(color)
    }
}

// The RGBA bytes of the image drawn, copying, into a 1x1 sRGB context.
private func singlePixelRGBA(_ image: CGImage) -> (UInt8, UInt8, UInt8, UInt8)? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else {
        return nil
    }
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    // Safety: the context owns its 1x1 buffer of four bytes per pixel, which lives as long as the context; it is read
    // below under withExtendedLifetime and before the function returns.
    guard
        let context = unsafe CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: bitmapInfo
        )
    else {
        return nil
    }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    guard let data = unsafe context.data else {
        return nil
    }
    // Safety: the four bytes are in the context's own buffer, which lives as long as the context, and
    // withExtendedLifetime keeps the context alive across the loads (the optimizer may otherwise release it after the
    // last use of the context itself, which is the `data` read above).
    return withExtendedLifetime(context) {
        let red: UInt8 = unsafe data.load(fromByteOffset: 0, as: UInt8.self)
        let green: UInt8 = unsafe data.load(fromByteOffset: 1, as: UInt8.self)
        let blue: UInt8 = unsafe data.load(fromByteOffset: 2, as: UInt8.self)
        let alpha: UInt8 = unsafe data.load(fromByteOffset: 3, as: UInt8.self)
        return (red, green, blue, alpha)
    }
}

#endif // USE_CG

// The NativeImages made from other forms of an image: a bitmap drawn from one, and one decoded from encoded data.
extension WebCore.NativeImage {
    /// A shareable bitmap of the image drawn in its own color space, or in sRGB if a bitmap cannot be made in that one.
    @cxx
    @implementation
    public func toShareableBitmap() -> WebCore.RefPtrShareableBitmap {
        // Through self, so a subclass's colorSpace() answers.
        let bitmap = WebCore.ShareableBitmap.createFromImageDraw(self, self.colorSpace())
        if bitmap.get() != nil {
            return bitmap
        }
        return WebCore.ShareableBitmap.createFromImageDraw(self, WebCore.GraphicsContextSwiftBridge.sRGBColorSpace())
    }

    /// The primary frame of the encoded image in the data, decoded; none if no decoder takes the data or the frame does
    /// not decode.
    @cxx
    @implementation
    public static func create(
        _ data: WebCore.FragmentedSharedBuffer,
        _ alphaOption: WebCore.AlphaOption,
        _ gammaAndColorProfileOption: WebCore.GammaAndColorProfileOption
    ) -> WebCore.RefPtrNativeImage {
        guard let decoder = WebCore.ImageDecoder.create(data, WTF.String(), alphaOption, gammaAndColorProfileOption).get() else {
            return WebCore.RefPtrNativeImage()
        }
        decoder.setData(data, true)
        // The C++ default arguments, which Swift does not supply:
        // SubsamplingLevel::Default and DecodingOptions(DecodingMode::Synchronous).
        let options = WebCore.DecodingOptions(.Synchronous, .Base, .init())
        return WebCore.NativeImage.create(decoder.createFrameImageAtIndex(decoder.primaryFrameIndex(), .Default, options))
    }
}

// The NativeImage of a shareable bitmap.
extension WebCore.NativeImage {
    /// The image of the bitmap; none if there is no bitmap or it makes no image.
    @cxx
    @implementation
    public static func create(_ bitmap: WebCore.RefPtrShareableBitmap) -> WebCore.OptionalRefNativeImage {
        guard let bitmap = bitmap.get() else {
            return WebCore.OptionalRefNativeImage()
        }
        guard let image = bitmap.createNativeImage().get() else {
            return WebCore.OptionalRefNativeImage()
        }
        return WebCore.makeOptionalRef(image)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
