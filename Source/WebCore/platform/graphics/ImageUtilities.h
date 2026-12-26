/*
 * Copyright (C) 2020-2025 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/IntSize.h>
#include <WebCore/PlatformImage.h>
#include <optional>
#include <wtf/Forward.h>

#if USE(CG)
#include <CoreFoundation/CoreFoundation.h>
#include <span>
#include <wtf/CompletionHandler.h>
#include <wtf/FileHandle.h>
#include <wtf/WorkQueue.h>

// The SDK declares the result non-null; the check in the C++ this replaces kept a null result from being used, so Swift sees an Optional.
// The parameter is non-null to Swift too (the SDK's cg_nullable is empty there), so no Swift client passes a null color space;
// C++ sees the SDK's own nullable parameter, which a non-null redeclaration would conflict with (-Wnullability).
// Outside the namespace, so it redeclares the SDK's C function and does not declare a new C++ one.
#if defined(__swift__)
CF_RETURNS_RETAINED CGColorSpaceRef _Nullable CGColorSpaceCreateCopyWithStandardRange(CGColorSpaceRef _Nonnull);
#else
CF_RETURNS_RETAINED CGColorSpaceRef _Nullable CGColorSpaceCreateCopyWithStandardRange(CGColorSpaceRef _Nullable);
#endif
#endif

namespace WebCore {

class ImageBuffer;
class NativeImage;
class PixelBuffer;
class ShareableBitmap;
class SharedBuffer;

Vector<uint8_t> encodeData(const PixelBuffer&, String mimeType, std::optional<double> quality = std::nullopt);
Vector<uint8_t> encodeData(const NativeImage&, String mimeType, std::optional<double> quality = std::nullopt);
Vector<uint8_t> encodeData(RefPtr<NativeImage>, String mimeType, std::optional<double> quality = std::nullopt);
WEBCORE_EXPORT Vector<uint8_t> encodeData(RefPtr<ImageBuffer>, String mimeType, std::optional<double> quality = std::nullopt);

String encodeDataURL(const PixelBuffer&, String mimeType, std::optional<double> quality = std::nullopt);
String encodeDataURL(const NativeImage&, String mimeType, std::optional<double> quality = std::nullopt);
WEBCORE_EXPORT String encodeDataURL(RefPtr<NativeImage>, String mimeType, std::optional<double> quality = std::nullopt);
WEBCORE_EXPORT String encodeDataURL(RefPtr<ImageBuffer>, String mimeType, std::optional<double> quality = std::nullopt);

#if USE(CG)
// A name for Swift, which cannot spell a class template's specialization in a signature it implements.
using ImageTranscodingPathVector = Vector<String>;
using OptionalImageEncodingQuality = std::optional<double>;

// Call-only helpers of the Swift transcoding functions (ImageUtilitiesCG.swift). makeString is a variadic template and
// openTemporaryFile takes StringViews, neither of which Swift can call.
// FIXME: Remove with the C++ FileSystem and MIMETypeRegistry entries, once they take a String Swift can pass.
std::pair<String, FileSystem::FileHandle> openTemporaryFileWithDotSuffix(const String& prefix, const String& extension);
// MIMETypeRegistry::mimeTypeForPath takes a StringView.
// FIXME: Remove with MIMETypeRegistry::mimeTypeForPath's StringView.
String mimeTypeForImagePath(const String& path);

WEBCORE_EXPORT WorkQueue& sharedImageTranscodingQueueSingleton();

// Given a list of files' 'paths' and 'allowedMIMETypes', the function returns a list
// of strings whose size is the same as the size of 'paths' and its entries are all
// null strings except the ones whose MIME types are not in 'allowedMIMETypes'.
WEBCORE_EXPORT Vector<String> findImagesForTranscoding(Vector<String> paths, Vector<String> allowedMIMETypes);

// Given a list of images' 'paths', this function transcodes these images to a new
// format whose UTI is destinationUTI. The result of the transcoding will be written
// to temporary files whose extensions are 'destinationExtension'. It returns a list
// of paths to the result temporary files. If an entry in 'paths' is null or an error
// happens while transcoding, a null string will be added to the returned list.
WEBCORE_EXPORT Vector<String> transcodeImages(Vector<String> paths, String destinationUTI, String destinationExtension);

// Same as transcodeImages, but performs the work on a background queue and invokes the completion handler on the main thread with the transcoded paths.
WEBCORE_EXPORT void transcodeImagesInBackgroundQueue(Vector<String>&& paths, String&& destinationUTI, String&& destinationExtension, CompletionHandler<void(Vector<String>&&)>&&);

enum class ImageDecodingError : uint8_t {
    Internal,
    BadData,
    UnsupportedType
};
WEBCORE_EXPORT String descriptionString(ImageDecodingError);
WEBCORE_EXPORT std::expected<std::pair<String, Vector<IntSize>>, ImageDecodingError> utiAndAvailableSizesFromImageData(std::span<const uint8_t>);
WEBCORE_EXPORT std::expected<Vector<std::pair<String, float>>, ImageDecodingError> imageMetadataFromImageData(std::span<const uint8_t>);
using VectorRefShareableBitmap = Vector<Ref<ShareableBitmap>>;
using RefPtrSharedBuffer = RefPtr<SharedBuffer>;
WEBCORE_EXPORT RefPtr<SharedBuffer> createIconDataFromBitmaps(Vector<Ref<ShareableBitmap>>);

// NativeImageCocoa's tiffRepresentation(): the TIFF data of the images' platform images, null without images.
using VectorRefConstNativeImage = Vector<Ref<const NativeImage>>;
CF_RETURNS_RETAINED CFDataRef _Nullable tiffDataOfNativeImages(VectorRefConstNativeImage);

Vector<uint8_t> encodeData(CGImageRef _Nullable imageToEncode, String mimeType, std::optional<double> quality = std::nullopt);
WEBCORE_EXPORT String encodeDataURL(CGImageRef _Nullable imageToEncode, String mimeType, std::optional<double> quality = std::nullopt);
// verifyImageBufferIsBigEnough() is Swift's (ImageUtilitiesCG.swift), which names the span through this alias.
using ConstByteSpan = std::span<const uint8_t>;
using RetainPtrCFString = RetainPtr<CFStringRef>;
RetainPtrCFString utiFromImageBufferMIMEType(String mimeType);
NODELETE CF_RETURNS_RETAINED CFStringRef _Nonnull jpegUTI();
CF_RETURNS_RETAINED CFDictionaryRef _Nullable imagePropertiesForDestinationUTIAndQuality(CFStringRef _Nonnull destinationUTI, OptionalImageEncodingQuality);
CF_RETURNS_RETAINED CGImageRef _Nonnull createStandardRangeImageForPNGEncoding(CGImageRef _Nonnull);
#endif

// For the implementations, not to be called directly.
Vector<uint8_t> platformEncodeData(const NativeImage&, String mimeType, std::optional<double> quality);

} // namespace WebCore

