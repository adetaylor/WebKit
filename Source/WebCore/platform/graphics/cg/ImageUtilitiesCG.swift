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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreFoundation
import Foundation
import ImageIO
import WebCore_Private.Core.FEImageParameters
import WebCore_Private.Core.FilterGraphicsBridge
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.ImageUtilities
import WebCore_Private.Core.NativeImage
import WebCore_Private.Core.ShareableBitmap
import WebCore_Private.Core.SharedBuffer
#if WTF_PLATFORM_MAC
import WebCore_Private.Core.UTIUtilities
#endif
import os
import wtf
import wtf.Core.text.WTFString

private let imagesLog = os.Logger(subsystem: "com.apple.WebKit", category: "Images")

// The call-only C++ helpers this file uses, declared in ImageUtilities.h: `openTemporaryFileWithDotSuffix` (makeString is a
// variadic template, and openTemporaryFile takes StringViews) and `mimeTypeForImagePath` (mimeTypeForPath takes a StringView).

extension WebCore {
    /// The paths of `paths` whose MIME type `allowedMIMETypes` does not allow, as a vector of the same size whose other
    /// entries are null strings; an empty vector when no path needs transcoding.
    @cxx
    @implementation
    public static func findImagesForTranscoding(
        _ paths: WebCore.ImageTranscodingPathVector,
        _ allowedMIMETypes: WebCore.ImageTranscodingPathVector
    ) -> WebCore.ImageTranscodingPathVector {
        let allowAllImages = allowedMIMETypes.contains(WTF.makeStringFromLatin1Characters("image/*".utf8.span))
        var needsTranscoding = false
        var transcodingPaths = WebCore.ImageTranscodingPathVector()
        for index in 0..<paths.size() {
            let path = paths[index]
            let mimeType = WebCore.mimeTypeForImagePath(path)
            if allowAllImages && transcodingUTF16Units(mimeType).starts(with: "image/".utf16) {
                transcodingPaths.append(consuming: WTF.String())
            } else if !allowedMIMETypes.contains(mimeType) {
                needsTranscoding = true
                transcodingPaths.append(consuming: path)
            } else {
                transcodingPaths.append(consuming: WTF.String())
            }
        }
        return needsTranscoding ? transcodingPaths : WebCore.ImageTranscodingPathVector()
    }

    /// The transcoded paths of `paths`, a null string for each that is null or fails.
    @cxx
    @implementation
    public static func transcodeImages(
        _ paths: WebCore.ImageTranscodingPathVector,
        _ destinationUTI: WTF.String,
        _ destinationExtension: WTF.String
    ) -> WebCore.ImageTranscodingPathVector {
        #if ASSERT_ENABLED
        precondition(!destinationUTI.isNull())
        precondition(!destinationExtension.isNull())
        #endif

        var result = WebCore.ImageTranscodingPathVector()
        for index in 0..<paths.size() {
            let path = paths[index]
            result.append(consuming: path.isNull() ? WTF.String() : transcodeImage(path, destinationUTI, destinationExtension))
        }
        return result
    }
}

/// Transcodes an image into a new temporary file of another type.
///
/// Writes `path`'s image as `destinationUTI` to a file with `destinationExtension`, and returns its path: a null string
/// when the image is already of that type, or on failure.
private func transcodeImage(_ path: WTF.String, _ destinationUTI: WTF.String, _ destinationExtension: WTF.String) -> WTF.String {
    let pathString = Swift.String(decoding: transcodingUTF16Units(path), as: UTF16.self)
    let destinationUTIUnits = transcodingUTF16Units(destinationUTI)
    let destinationUTIString = Swift.String(decoding: destinationUTIUnits, as: UTF16.self)
    guard let sourceURL = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, pathString as CFString, .cfurlposixPathStyle, false),
        let source = CGImageSourceCreateWithURL(sourceURL, nil),
        let sourceUTI = CGImageSourceGetType(source),
        !(sourceUTI as Swift.String).utf16.elementsEqual(destinationUTIUnits)
    else {
        return WTF.String()
    }

    // It is important to add the appropriate file extension to the temporary file path.
    // The File object depends solely on the extension to know the MIME type of the file.
    // Extract the original filename (without extension) to preserve it in the transcoded file.
    let originalFilename = WTF.FileSystemImpl.pathFileName(path)
    // `notFound` is the largest size_t, which is -1 as an Int.
    let dotPosition = Int(truncatingIfNeeded: originalFilename.reverseFind(0x2E, UInt32.max))
    var baseName = dotPosition >= 0 ? originalFilename.left(UInt32(dotPosition)) : originalFilename
    if baseName.isEmpty() {
        baseName = WTF.makeStringFromLatin1Characters("image".utf8.span)
    }
    var destination = WebCore.openTemporaryFileWithDotSuffix(baseName, destinationExtension)
    guard destination.second.isValid() else {
        imagesLog.error("transcodeImage: Destination image could not be created: \(pathString) \(destinationUTIString)")
        return WTF.String()
    }

    // ImageIO streams the encoding into the temporary file by its path, as the C++'s data consumer did into its handle, so the
    // handle is closed first.
    destination.second = WTF.FileSystemImpl.FileHandle()
    let destinationPath = Swift.String(decoding: transcodingUTF16Units(destination.first), as: UTF16.self)
    var isWritten = false
    if let destinationURL = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, destinationPath as CFString, .cfurlposixPathStyle, false),
        let imageDestination = CGImageDestinationCreateWithURL(destinationURL, destinationUTIString as CFString, 1, nil)
    {
        CGImageDestinationAddImageFromSource(imageDestination, source, 0, nil)
        isWritten = CGImageDestinationFinalize(imageDestination)
    }
    if !isWritten {
        imagesLog.error("transcodeImage: Image transcoding fails: \(pathString) \(destinationUTIString)")
        _ = WTF.FileSystemImpl.deleteFile(destination.first)
        return WTF.String()
    }
    return destination.first
}

extension WebCore {
    /// The ICO file of `bitmaps`, one image each, or null when there are none or one can't be made.
    @cxx
    @implementation
    public static func createIconDataFromBitmaps(_ bitmaps: WebCore.VectorRefShareableBitmap) -> WebCore.RefPtrSharedBuffer {
        if bitmaps.isEmpty() {
            return .init()
        }

        guard let destinationData = CFDataCreateMutable(kCFAllocatorDefault, 0),
            let destination = CGImageDestinationCreateWithData(destinationData, "com.microsoft.ico" as CFString, Int(bitmaps.size()), nil)
        else {
            return .init()
        }

        for index in 0..<bitmaps.size() {
            let bitmap = bitmaps[index].get()
            guard let image = WebCore.shareableBitmapCopyPlatformImage(bitmap) else {
                let size = bitmap.size()
                imagesLog.error("createIconDataFromBitmaps: Fails to create CGImage with size { \(size.width()) , \(size.height()) }")
                return .init()
            }
            CGImageDestinationAddImage(destination, image, nil)
        }

        if !CGImageDestinationFinalize(destination) {
            return .init()
        }
        return .init(WebCore.SharedBuffer.create(destinationData).ptr())
    }
}

extension WebCore {
    /// The UTI of the image type `mimeType` names.
    ///
    /// On macOS, the system's answer, which is empty for an unknown type; elsewhere, PNG, JPEG or GIF, and PNG for any
    /// other type.
    @cxx
    @implementation
    public static func utiFromImageBufferMIMEType(_ mimeType: WTF.String) -> WebCore.RetainPtrCFString {
        #if WTF_PLATFORM_MAC
        return WebCore.UTIFromMIMEType(mimeType).createCFString()
        #else
        // FIXME: Add Windows support for all the supported UTIs when a way to convert from MIMEType to UTI reliably is found.
        // For now, only support PNG, JPEG, and GIF. See <rdar://problem/6095286>.
        let type = transcodingUTF16Units(mimeType).map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }
        let uti: Swift.String
        if type.elementsEqual("image/jpeg".utf16) || type.elementsEqual("image/jpg".utf16) {
            uti = "public.jpeg"
        } else if type.elementsEqual("image/gif".utf16) {
            uti = "com.compuserve.gif"
        } else {
            #if ASSERT_ENABLED
            precondition(type.elementsEqual("image/png".utf16))
            #endif
            uti = "public.png"
        }
        return WTF.makeStringFromLatin1Characters(uti.utf8.span).createCFString()
        #endif
    }
}

/// The UTF-16 code units of `string`, unpaired surrogates kept.
private func transcodingUTF16Units(_ string: borrowing WTF.String) -> [UInt16] {
    var units: [UInt16] = []
    units.reserveCapacity(Int(string.length()))
    if string.length() == 0 {
        return units
    }
    if string.is8Bit() {
        let characters: Span<WTF.Latin1Character> = string.span8()
        for index in characters.indices {
            units.append(UInt16(characters[index].value))
        }
    } else {
        let characters: Span<UInt16> = string.checkedSpan16()
        for index in characters.indices {
            units.append(characters[index])
        }
    }
    return units
}

extension WebCore {
    /// The message a failed decode of image data reports.
    @cxx
    @implementation
    public static func descriptionString(_ error: WebCore.ImageDecodingError) -> WTF.String {
        let message: Swift.String
        if error == .Internal {
            message = "Internal error"
        } else if error == .BadData {
            message = "Bad data"
        } else if error == .UnsupportedType {
            message = "Unsupported image type"
        } else {
            message = "Unkown error"
        }
        return WTF.makeStringFromLatin1Characters(message.utf8.span)
    }
}

// JPEG stores 8 bits per component. Extended-range color spaces cannot be used with 8 bits per component, and linear ones would
// lose too much precision, so extended-range images are encoded in the standard-range, non-linear version of their color space.
private func colorSpaceForJPEGEncoding(_ colorSpace: WebCore.ColorSpace) -> WebCore.ColorSpace {
    if !colorSpace.usesExtendedRange() {
        return colorSpace.supportsOutput() ? colorSpace : WebCore.GraphicsContextSwiftBridge.sRGBColorSpace()
    }
    if WebCore.GraphicsContextSwiftBridge.isExtendedDisplayP3ColorSpace(colorSpace) {
        return WebCore.GraphicsContextSwiftBridge.displayP3ColorSpace()
    }
    return WebCore.GraphicsContextSwiftBridge.sRGBColorSpace()
}

extension WebCore {
    /// The encoding of `source`.
    ///
    /// An image with alpha or an extended range color space is first drawn onto black in the color space
    /// for JPEG encoding when the type is JPEG.
    @cxx
    @implementation
    public static func encodeData(
        _ source: borrowing WebCore.NativeImage,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.VectorUInt8 {
        guard
            source.hasAlpha() || source.colorSpace().usesExtendedRange(),
            WebCore.MIMETypeRegistry.isJPEGMIMEType(mimeType)
        else {
            return WebCore.platformEncodeData(source, mimeType, quality)
        }
        // FIXME(https://bugs.webkit.org/show_bug.cgi?id=308704): The encoding should take in background color and not use drawing.
        let size = WebCore.FloatSize(source.size())
        let buffer = WebCore.ImageBuffer.create(
            size,
            .Unaccelerated,
            .Unspecified,
            1,
            colorSpaceForJPEGEncoding(source.colorSpace()),
            .BGRA8,
            nil
        )
        guard let buffer = buffer.get() else {
            return WTF.VectorUInt8()
        }
        let imageRect = WebCore.FloatRect(WebCore.FloatPoint(), size)
        let context = WebCore.ImageBufferDrawing(buffer).context()
        context.fillRect(imageRect, WebCore.GraphicsContextSwiftBridge.blackColor())
        context.drawNativeImage(source, imageRect, imageRect, WebCore.RasterDrawingOptions())
        guard let image = buffer.copyNativeImage().get()
        else {
            return WTF.VectorUInt8()
        }
        return WebCore.platformEncodeData(image, mimeType, quality)
    }
}

extension WebCore {
    /// The properties of an image destination of this type.
    ///
    /// For a JPEG one and a quality from 0 to 1, the compression quality; none otherwise. The caller adopts them.
    ///
    /// FIXME: Setting kCGImageDestinationBackgroundColor to black for JPEG images in imageProperties would save some math
    /// in the calling functions, but it doesn't seem to work.
    @cxx
    @implementation
    public static func imagePropertiesForDestinationUTIAndQuality(
        _ destinationUTI: CFString,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> CFDictionary? {
        guard CFEqual(destinationUTI, "public.jpeg" as CFString),
            let quality = Optional(fromCxx: quality),
            quality >= 0.0 && quality <= 1.0
        else {
            return nil
        }
        return [kCGImageDestinationLossyCompressionQuality as NSString: NSNumber(value: quality)] as CFDictionary
    }

    /// An extended-range image with the standard-range version of its color space.
    ///
    /// An image that is not extended-range, or has no data provider, comes back as it is. The caller adopts the result.
    ///
    /// When given an extended-range image to encode as PNG, CG converts it to a standard-range color space itself, and
    /// writes 8 bits per component, which loses precision from float16 canvases. So give it the same pixels in the
    /// standard-range version of the image's color space instead, which it encodes with 16 bits per component.
    @cxx
    @implementation
    public static func createStandardRangeImageForPNGEncoding(_ image: CGImage) -> CGImage {
        guard let colorSpace = image.colorSpace, CGColorSpaceUsesExtendedRange(colorSpace), image.dataProvider != nil,
            let standardRange = CGColorSpaceCreateCopyWithStandardRange(colorSpace)
        else {
            return image
        }
        // The SDK declares the copy non-null, but ImageUtilities.h redeclares it nullable, as the C++ checked it.
        return image.copy(colorSpace: standardRange) ?? image
    }

    /// The encoding of `image`, an empty vector if `image` is null.
    @cxx
    @implementation
    public static func encodeData(
        _ image: WebCore.RefPtrNativeImage,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.VectorUInt8 {
        guard let image = image.get() else {
            return WTF.VectorUInt8()
        }
        return WebCore.encodeData(image, mimeType, quality)
    }

    /// The encoding of a copy of the image of `buffer`, an empty vector if it is null.
    @cxx
    @implementation
    public static func encodeData(
        _ buffer: WebCore.RefPtrImageBuffer,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.VectorUInt8 {
        guard let buffer = buffer.get() else {
            return WTF.VectorUInt8()
        }
        return WebCore.encodeData(buffer.copyNativeImage(), mimeType, quality)
    }

    /// The data URL of the encoding of `image`: `data:`, `mimeType`, `;base64,` and the encoding in base64, or the empty data URL
    /// when there is no encoding.
    @cxx
    @implementation
    public static func encodeDataURL(
        _ image: borrowing WebCore.NativeImage,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.String {
        let encodedData = WebCore.encodeData(image, mimeType, quality)
        if encodedData.isEmpty() {
            return emptyDataURL()
        }
        let base64 = base64Characters(encodedData.span())
        let prefix = ContiguousArray<UInt8>("data:".utf8)
        let suffix = ContiguousArray<UInt8>(";base64,".utf8)
        let mimeUnits = transcodingUTF16Units(mimeType)
        if mimeType.length() == 0 || mimeType.is8Bit() {
            var characters = prefix
            for unit in mimeUnits {
                characters.append(UInt8(truncatingIfNeeded: unit))
            }
            characters.append(contentsOf: suffix)
            characters.append(contentsOf: base64)
            return WTF.makeStringFromLatin1Characters(characters.span)
        }
        var characters = ContiguousArray<UInt16>()
        for unit in prefix {
            characters.append(UInt16(unit))
        }
        characters.append(contentsOf: mimeUnits)
        for unit in suffix {
            characters.append(UInt16(unit))
        }
        for unit in base64 {
            characters.append(UInt16(unit))
        }
        return WTF.makeStringFromUTF16Characters(characters.span)
    }

    /// The data URL of `image`, the empty data URL if `image` is null.
    @cxx
    @implementation
    public static func encodeDataURL(
        _ image: WebCore.RefPtrNativeImage,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.String {
        guard let image = image.get() else {
            return emptyDataURL()
        }
        return WebCore.encodeDataURL(image, mimeType, quality)
    }

    /// The data URL of a copy of the image of `buffer`, the empty data URL if it is null.
    @cxx
    @implementation
    public static func encodeDataURL(
        _ buffer: WebCore.RefPtrImageBuffer,
        _ mimeType: WTF.String,
        _ quality: WebCore.OptionalImageEncodingQuality
    ) -> WTF.String {
        guard let buffer = buffer.get() else {
            return emptyDataURL()
        }
        return WebCore.encodeDataURL(buffer.copyNativeImage(), mimeType, quality)
    }
}

private func emptyDataURL() -> WTF.String {
    WTF.makeStringFromLatin1Characters("data:,".utf8.span)
}

private let base64Alphabet = ContiguousArray<UInt8>("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

/// The base64 text of `input`, as WTF::base64Encoded() gives it with no options.
///
/// wtf/text/Base64.cpp, base64EncodeInternal: the standard alphabet, "=" padding to a multiple of four characters and no
/// line breaks.
private func base64Characters(_ input: Span<UInt8>) -> ContiguousArray<UInt8> {
    var output = ContiguousArray<UInt8>()
    output.reserveCapacity((input.count + 2) / 3 * 4)
    var index = 0
    while index + 2 < input.count {
        let group = UInt32(input[index]) << 16 | UInt32(input[index + 1]) << 8 | UInt32(input[index + 2])
        output.append(base64Alphabet[Int(group >> 18 & 0x3F)])
        output.append(base64Alphabet[Int(group >> 12 & 0x3F)])
        output.append(base64Alphabet[Int(group >> 6 & 0x3F)])
        output.append(base64Alphabet[Int(group & 0x3F)])
        index += 3
    }
    let remaining = input.count - index
    if remaining == 1 {
        let group = UInt32(input[index]) << 16
        output.append(base64Alphabet[Int(group >> 18 & 0x3F)])
        output.append(base64Alphabet[Int(group >> 12 & 0x3F)])
        output.append(0x3D)
        output.append(0x3D)
    } else if remaining == 2 {
        let group = UInt32(input[index]) << 16 | UInt32(input[index + 1]) << 8
        output.append(base64Alphabet[Int(group >> 18 & 0x3F)])
        output.append(base64Alphabet[Int(group >> 12 & 0x3F)])
        output.append(base64Alphabet[Int(group >> 6 & 0x3F)])
        output.append(0x3D)
    }
    return output
}

// FIXME: (rdar://186723514) Receiving a std::span safely.
// The C++ caller owns `buffer` for the call and nothing writes it during it (the Swift calls no C++); the bytes have no
// invalid bit patterns.
/// Reads the last byte of `buffer`, which crashes when the buffer is not as big as it says, or is empty.
@_expose(Cxx)
@discardableResult
internal func verifyImageBufferIsBigEnough(_ buffer: WebCore.ConstByteSpan) -> UInt8 {
    // The C++ asserted that data() + size() - 1 does not wrap before it read that byte. Swift has no such check to write
    // without a new unsafe site (the address is behind the unsafe span). What it does not need: the span's size is at most
    // Int.max (the bridge's `Int(span.size())` and the initializer's `precondition(count >= 0)`), so a span's end wraps only
    // when its data() is in the top half of the address space, which no user-space allocation is in: a span that
    // wraps is one the C++ caller made from a bad pointer, and the C++ assert was the only thing that stopped it.
    // C++: Source/WebCore/platform/graphics/cg/ImageUtilitiesCG.cpp:159 return *(uint8_t*)lastByte;
    let bytes = unsafe Span<UInt8>(_unsafeCxxSpan: buffer)
    return bytes[bytes.count - 1]
}

extension WebCore {
    /// The UTI of JPEG, a +1 string.
    @cxx
    @implementation
    public static func jpegUTI() -> CFString {
        "public.jpeg" as CFString
    }

    /// The TIFF data of the platform images of `images`, one image each, or null when there are none.
    @cxx
    @implementation
    public static func tiffDataOfNativeImages(_ images: WebCore.VectorRefConstNativeImage) -> CFData? {
        // With no images CGImageDestinationCreateWithData() fails, and in certain circumstances it logs to the console.
        if images.isEmpty() {
            return nil
        }

        guard let data = CFDataCreateMutable(kCFAllocatorDefault, 0),
            let destination = CGImageDestinationCreateWithData(data, "public.tiff" as CFString, Int(images.size()), nil)
        else {
            return nil
        }

        for index in 0..<images.size() {
            CGImageDestinationAddImage(destination, WebCore.nativeImageCopyPlatformImage(images[index].get()), nil)
        }
        _ = CGImageDestinationFinalize(destination)
        return data
    }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
