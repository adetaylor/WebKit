/*
 * Copyright (C) 2016-2026 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "NativeImage.h"

#if USE(CG)

#include "CVUtilities.h"
#include "GeometryUtilities.h"
#include "GraphicsContextCG.h"
#include "ImageBuffer.h"
#include "ImageUtilities.h"
#include "PixelBuffer.h"
#include "WebCore-Swift.h"
#include <array>
#include <limits>
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/CheckedArithmetic.h>
#include <wtf/Scope.h>
#include <wtf/StdLibExtras.h>
#include <wtf/cf/VectorCF.h>

#include "CoreVideoSoftLink.h"

#if ENABLE(AX_CUSTOM_COLOR_MODE)
#include <WebKitAdditions/ImageInversionClassifier.h>
#endif

namespace WebCore {

RefPtr<NativeImage> NativeImage::create(PlatformImagePtr image, std::optional<GainMap> gainMap)
{
    if (!image)
        return nullptr;
    if (CGImageGetWidth(image.get()) > std::numeric_limits<int>::max() || CGImageGetHeight(image.get()) > std::numeric_limits<int>::max())
        return nullptr;
    return adoptRef(*new NativeImage(WTF::move(image), WTF::move(gainMap)));
}

RefPtr<NativeImage> NativeImage::createTransient(PlatformImagePtr image)
{
    if (!image)
        return nullptr;
    // FIXME: GraphicsContextCG caching should be made better and this should be the default mode
    // for NativeImage, as we cannot guarantee all the places that draw images to not cache unwanted
    // images.
    RetainPtr<CGImage> transientImage = adoptCF(CGImageCreateCopy(image.get())); // Make a shallow copy so the metadata change doesn't affect the caller.
    if (!transientImage)
        return nullptr;
    image = nullptr;
    CGImageSetCachingFlags(transientImage.get(), kCGImageCachingTransient);
    return create(WTF::move(transientImage));
}

static void releaseImageBlock(void* info, CGImageBlockRef)
{
    SUPPRESS_RETAINPTR_CTOR_ADOPT RetainPtr pixelBuffer = adoptCF(static_cast<CVPixelBufferRef>(info));
    CVPixelBufferUnlockBaseAddress(pixelBuffer.get(), kCVPixelBufferLock_ReadOnly);
}

static const CGImageBlockCallbacks blockCallbacks = { 0, releaseImageBlock };

static bool canSatisfyBlockSetOptions(CFDictionaryRef options)
{
    CFIndex satisfiedRequests = 0;
    if (CFDictionaryContainsKey(options, kCGImageBlockSingletonRequest))
        ++satisfiedRequests;
    if (CFDictionaryContainsKey(options, kCGImageBlockMarkAsReadOnlyRequest))
        ++satisfiedRequests;
    return CFDictionaryGetCount(options) == satisfiedRequests;
}

static CGImageBlockSetRef copyImageBlockSet(void* info, CGImageProviderRef provider, CGRect, CGSize, CFDictionaryRef options)
{
    if (options && !canSatisfyBlockSetOptions(options))
        return nullptr;

    RetainPtr pixelBuffer = static_cast<CVPixelBufferRef>(info);
    if (CVPixelBufferLockBaseAddress(pixelBuffer.get(), kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
        return nullptr;
    auto lockCleanup = makeScopeExit([&] {
        CVPixelBufferUnlockBaseAddress(pixelBuffer.get(), kCVPixelBufferLock_ReadOnly);
    });

    auto size = CGImageProviderGetSize(provider);
    auto rect = CGRectMake(0, 0, size.width, size.height);
    auto* data = CVPixelBufferGetBaseAddress(pixelBuffer.get());
    auto bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer.get());
    // Image blocks and image block sets are not CF types, so they cannot be held in a RetainPtr:
    // they are released with CGImageBlockRelease() and CGImageBlockSetRelease(), not CFRelease().
    SUPPRESS_UNRETAINED_LOCAL CGImageBlockRef block = CGImageBlockCreate(data, rect, bytesPerRow, pixelBuffer.get(), &blockCallbacks);
    if (!block)
        return nullptr;
    // The block owns a reference to the buffer and its read lock, released via releaseImageBlock.
    lockCleanup.release();
    SUPPRESS_RETAINPTR_CTOR_ADOPT (void) pixelBuffer.leakRef(); // NOLINT
    SUPPRESS_UNRETAINED_LOCAL CGImageBlockSetRef blockSet = CGImageBlockSetCreate(provider, rect.size, rect, 1, &block, nullptr, nullptr);
    if (!blockSet) {
        // CGImageBlockSetCreate() takes ownership of the block only on success.
        CGImageBlockRelease(block);
        return nullptr;
    }
    // The blockSet took ownership of the block; the caller takes ownership of the blockSet.
    return blockSet;
}

static IOSurfaceRef copyIOSurface(void* info, CGImageProviderRef, CFDictionaryRef)
{
    RetainPtr result = CVPixelBufferGetIOSurface(static_cast<CVPixelBufferRef>(info));
    // FIXME(rdar://162218496): SaferCPP should notice that our API is a create.
    SUPPRESS_RETAINPTR_CTOR_ADOPT return result.leakRef();
}

static void releaseProviderInfo(void* info)
{
    CFRelease(info);
}

static const CGImageProviderCallbacksVersion1 blockSetOnlyCallbacks = { 1, copyImageBlockSet, releaseProviderInfo };
static const CGImageProviderCallbacksVersion2 surfaceCallbacks = { 2, copyImageBlockSet, copyIOSurface, releaseProviderInfo };

RefPtr<NativeImage> NativeImage::create(RetainPtr<CVPixelBufferRef> pixelBuffer, CGImageAlphaInfo alphaInfo, RetainPtr<CGColorSpaceRef> colorSpace)
{
    if (!pixelBuffer)
        return nullptr;
    if (CVPixelBufferGetPixelFormatType(pixelBuffer.get()) != kCVPixelFormatType_32BGRA)
        return nullptr;
    IntSize size { static_cast<int>(CVPixelBufferGetWidth(pixelBuffer.get())), static_cast<int>(CVPixelBufferGetHeight(pixelBuffer.get())) };
    if (size.isEmpty() || !colorSpace)
        return nullptr;

    RetainPtr surface = CVPixelBufferGetIOSurface(pixelBuffer.get());
    if (surface)
        setAlphaInfoForCVPixelBuffer(pixelBuffer.get(), alphaInfo);
    const void* callbacks = surface ? static_cast<const void*>(&surfaceCallbacks) : static_cast<const void*>(&blockSetOnlyCallbacks);

    auto bitmapInfo = static_cast<int32_t>(static_cast<CGBitmapInfo>(alphaInfo) | static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Little));
    RetainPtr bitmapInfoNumber = adoptCF(CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &bitmapInfo));
    CFTypeRef keys[] = { kCGImageProviderBitmapInfo };
    CFTypeRef values[] = { bitmapInfoNumber.get() };
    RetainPtr auxiliaryInfo = adoptCF(CFDictionaryCreate(kCFAllocatorDefault, keys, values, std::size(keys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));

    RetainPtr provider = adoptCF(CGImageProviderCreate(CGSizeMake(size.width(), size.height()), kCGImageComponent8BitInteger, colorSpace.get(), pixelBuffer.get(), callbacks, auxiliaryInfo.get()));
    if (!provider)
        return nullptr;
    // On success, the provider owns the pixel buffer, and releases it via releaseProviderInfo.
    SUPPRESS_RETAINPTR_CTOR_ADOPT (void) pixelBuffer.leakRef(); // NOLINT

    RetainPtr<CGImageRef> image = adoptCF(CGImageCreateWithImageProvider(provider.get(), nullptr, false, kCGRenderingIntentDefault));
    if (!image)
        return nullptr;
    // CoreAnimation draws the surface directly when the image describes it, instead of
    // reading the contents back and uploading them to a texture of its own.
    if (surface)
        CGImageSetProperty(image.get(), kCGImagePropertyIOSurface, surface.get());
    // For historical reasons, CoreAnimation will adjust certain video color spaces when
    // displaying the video. If the image is drawn to an accelerated image buffer, e.g. for a
    // canvas, CA may not do this same adjustment, resulting in the canvas pixels not matching
    // the source video. Setting this property, even for an image that is not IOSurface
    // backed, avoids this non-adjustment of the image color space. rdar://88804270
    CGImageSetProperty(image.get(), CFSTR("CA_IOSURFACE_IMAGE"), kCFBooleanTrue);
    return NativeImage::create(WTF::move(image));
}

RefPtr<NativeImage> nativeImageOfPixelBufferBytes(Ref<PixelBuffer> pixelBuffer, CGBitmapInfo bitmapInfo)
{
    auto format = pixelBuffer->format();
    auto imageSize = pixelBuffer->size();
    RetainPtr colorSpace = format.colorSpace.platformColorSpace();
    auto data = pixelBuffer->bytes();
    auto bytesPerPixel = PixelBuffer::bytesPerPixel(format.pixelFormat);
    auto bitsPerComponent = PixelBuffer::bytesPerPixelComponent(format.pixelFormat) * 8;

    verifyImageBufferIsBigEnough(data);

    // On success, the data provider owns the pixel buffer reference.
    RetainPtr dataProvider = adoptCF(CGDataProviderCreateWithData(pixelBuffer.ptr(), data.data(), data.size(), [] (void* context, const void*, size_t) {
        static_cast<PixelBuffer*>(context)->deref();
    }));
    if (!dataProvider)
        return nullptr;
    SUPPRESS_RETAINPTR_CTOR_ADOPT (void) pixelBuffer.leakRef(); // NOLINT

    return NativeImage::create(adoptCF(CGImageCreate(imageSize.width(), imageSize.height(), bitsPerComponent, bytesPerPixel * 8, bytesPerPixel * imageSize.width(), colorSpace.get(), bitmapInfo, dataProvider.get(), 0, false, kCGRenderingIntentDefault)));
}

CGImageRef nativeImageCopyStoredPlatformImage(const NativeImage& image)
{
    Locker locker { image.m_lock };
    return RetainPtr { image.m_platformImage }.leakRef();
}

CGImageRef nativeImageCopyPlatformImage(const NativeImage& image)
{
    return image.platformImage().leakRef();
}

#if ENABLE(AX_CUSTOM_COLOR_MODE)
ImagePaintTimeTransformation NativeImage::paintTimeTransformation(std::optional<FloatRect> sourceRect) const
{
    static constexpr unsigned maximumSubimagePaintTimeTransformations = 64;

    std::optional<IntRect> subimageRect;
    RetainPtr<CGImageRef> image;
    {
        Locker locker { m_lock };
        if (sourceRect) {
            IntRect imageRect { { }, IntSize(CGImageGetWidth(m_platformImage.get()), CGImageGetHeight(m_platformImage.get())) };
            auto rect = intersection(enclosingIntRect(*sourceRect), imageRect);
            if (rect.isEmpty())
                return ImagePaintTimeTransformation::Unchanged;
            if (rect != imageRect)
                subimageRect = rect;
        }

        if (!subimageRect) {
            if (m_paintTimeTransformation)
                return *m_paintTimeTransformation;
        } else {
            auto iterator = m_subimagePaintTimeTransformations.find(*subimageRect);
            if (iterator != m_subimagePaintTimeTransformations.end())
                return iterator->value;
        }

        image = m_platformImage;
    }

    // Classify without holding the lock; a racing duplicate classification yields the same result.
    auto paintTimeTransformation = [&] -> ImagePaintTimeTransformation {
        if (!subimageRect)
            return ImageInversionClassifier::classify(image.get());
        RetainPtr subimage = adoptCF(CGImageCreateWithImageInRect(image.get(), *subimageRect));
        return subimage ? ImageInversionClassifier::classify(subimage.get()) : ImagePaintTimeTransformation::Unchanged;
    }();

    Locker locker { m_lock };
    if (!subimageRect)
        m_paintTimeTransformation = paintTimeTransformation;
    else if (m_subimagePaintTimeTransformations.size() < maximumSubimagePaintTimeTransformations)
        m_subimagePaintTimeTransformations.add(*subimageRect, paintTimeTransformation);
    return paintTimeTransformation;
}
#endif

} // namespace WebCore

#endif // USE(CG)
