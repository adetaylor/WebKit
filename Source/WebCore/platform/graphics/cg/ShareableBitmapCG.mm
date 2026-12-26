/*
 * Copyright (C) 2010-2026 Apple Inc. All rights reserved.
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

#include "config.h"
#include "ShareableBitmap.h"

#include "CGRendererSwiftBridge.h"
#include "GraphicsContextCG.h"
#include "ImageUtilities.h"
#include "Logging.h"
#include "NativeImage.h"
#include "PlatformScreen.h"
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/RetainPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/cf/VectorCF.h>
#include <wtf/spi/cocoa/IOSurfaceSPI.h>

#if ENABLE(WEBCORE_SWIFT)
#include "WebCore-Swift.h"
#endif

namespace WebCore {

ShareableBitmapConfiguration::ShareableBitmapConfiguration(const NativeImage& image)
    : m_size(image.size())
    , m_colorSpace(image.colorSpace())
    , m_baseImageHeadroom(image.baseImageHeadroom())
    , m_bitsPerComponent(CGImageGetBitsPerComponent(image.platformImage().get()))
    , m_bytesPerPixel(CGImageGetBitsPerPixel(image.platformImage().get()) / 8)
    , m_bytesPerRow(CGImageGetBytesPerRow(image.platformImage().get()))
    , m_bitmapInfo(CGImageGetBitmapInfo(image.platformImage().get()))
    , m_shareableGainMap(ShareableGainMap::create(image.gainMap()))
{
}

ColorSpace ShareableBitmapConfiguration::validateColorSpace(const ColorSpace& colorSpace)
{
    if (auto colorSpaceAsRGB = colorSpace.asRGBModelMayBeExtended())
        return *colorSpaceAsRGB;

    return ColorSpace::ExtendedSRGB();
}

CFDataRef shareableBitmapCopyProviderDataCatchingException(const NativeImage& image, CGDataProviderRef sourceProvider)
{
    if (!sourceProvider)
        return nullptr;

    RetainPtr<CFDataRef> pixels;
    @try {
        pixels = adoptCF(CGDataProviderCopyData(sourceProvider));
    } @catch (id exception) {
        auto configuration = ShareableBitmapConfiguration(image);
        LOG_WITH_STREAM(Images, stream
            << "ShareableBitmap::createFromImagePixels() failed CGDataProviderCopyData "
            << " CGImage size: " << configuration.size()
            << " CGImage bytesPerRow: " << configuration.bytesPerRow()
            << " CGImage sizeInBytes: " << configuration.sizeInBytes());
        return nullptr;
    }
    return pixels.leakRef();
}

void shareableBitmapLogImagePixelsMismatch(const NativeImage& image, size_t providerByteCount)
{
    UNUSED_PARAM(providerByteCount); // Only the log, which a build without logging drops, reads it.
    auto configuration = ShareableBitmapConfiguration(image);
    LOG_WITH_STREAM(Images, stream
        << "ShareableBitmap::createFromImagePixels() " << image.platformImage().get()
        << " CGImage size: " << configuration.size()
        << " CGImage bytesPerRow: " << configuration.bytesPerRow()
        << " CGImage sizeInBytes: " << configuration.sizeInBytes()
        << " CGDataProvider sizeInBytes: " << providerByteCount
        << " CGImage and its CGDataProvider disagree about how many bytes are in pixels buffer. CGImage is a sub-image; bailing.");
}

ShareableBitmapGeometry shareableBitmapImageGeometry(const NativeImage& image)
{
    return ShareableBitmapConfiguration(image).layoutGeometry();
}

RefPtr<ShareableBitmap> ShareableBitmap::createFromCopiedImagePixels(const NativeImage& image, CFDataRef pixels)
{
    if (!pixels)
        return nullptr;

    auto configuration = ShareableBitmapConfiguration(image);
    auto bytes = WTF::span(pixels);
    RefPtr sharedMemory = SharedMemory::allocate(bytes.size());
    if (!sharedMemory)
        return nullptr;

    MutablePixelBytes destination { sharedMemory->mutableSpan() };
    shareableBitmapCopyImagePixels(PixelBytes { bytes }, destination);
    return adoptRef(new ShareableBitmap(configuration, sharedMemory.releaseNonNull()));
}

CGImageRef shareableBitmapCopyPlatformImage(ShareableBitmap& bitmap)
{
    return bitmap.createPlatformImage().leakRef();
}

std::unique_ptr<GraphicsContext> ShareableBitmap::createGraphicsContext()
{
    RetainPtr bitmapContext = adoptCF(swiftCreateCGContext(m_swiftState));
    if (!bitmapContext)
        return nullptr;
    return makeUnique<GraphicsContextCG>(bitmapContext.get());
}

void ShareableBitmap::paint(GraphicsContext& context, const IntPoint& destination, const IntRect& source)
{
    paint(context, 1, destination, source);
}

void ShareableBitmap::paint(GraphicsContext& context, float scaleFactor, const IntPoint& destination, const IntRect& source)
{
    swiftPaint(protect(context.platformContext()).get(), scaleFactor, destination, source);
}

PlatformImagePtr ShareableBitmap::createBasePlatformImage(BackingStoreCopy copyBehavior, ShouldInterpolate shouldInterpolate)
{
    return adoptCF(swiftCreateBasePlatformImage(m_swiftState, copyBehavior == CopyBackingStore, shouldInterpolate == ShouldInterpolate::Yes));
}

void ShareableBitmap::setOwnershipOfMemory(const ProcessIdentity& identity)
{
    m_ownershipHandle = m_sharedMemory->createHandle(SharedMemory::Protection::ReadWrite);
    if (!m_ownershipHandle)
        return;
    m_ownershipHandle->setOwnershipOfMemory(identity, MemoryLedger::Graphics);
}

} // namespace WebCore

#if ENABLE(DUMP_GAIN_MAP_IMAGES)
// FIXME: Remove when Swift can call CGImageDumpToFile, which takes a C string.
void ShareableBitmapDumpPlatformImages(RetainPtr<CGImageRef> baseImage, RetainPtr<CGImageRef> outputImage)
{
    CGImageDumpToFile(baseImage.get(), "*/base-image.br2");
    CGImageDumpToFile(outputImage.get(), "*/output-image.br2");
}
#endif
