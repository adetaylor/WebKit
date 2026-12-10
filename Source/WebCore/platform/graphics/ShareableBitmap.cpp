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

#include "GraphicsContext.h"
#include "NativeImage.h"
#include "SharedMemory.h"
#include <wtf/DebugHeap.h>

#if HAVE(IOSURFACE)
#include "IOSurface.h"
#endif

#if ENABLE(WEBCORE_SWIFT)
#include "WebCore-Swift.h"
#endif

namespace WebCore {

DECLARE_ALLOCATOR_WITH_HEAP_IDENTIFIER_AND_EXPORT(ShareableBitmap, WTF_INTERNAL);
DEFINE_ALLOCATOR_WITH_HEAP_IDENTIFIER(ShareableBitmap);

static CheckedUint32 checkedSize(ShareableBitmapCheckedSize size)
{
    CheckedUint32 result = size.value;
    if (size.hasOverflowed)
        result.overflowed();
    return result;
}

static ShareableBitmapLayout calculateLayout(const IntSize& size, std::optional<PixelFormat> pixelFormat, const ColorSpace& colorSpace, bool isOpaque)
{
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    bool colorSpaceUsesExtendedRange = !pixelFormat && colorSpace.usesExtendedRange();
#else
    UNUSED_PARAM(colorSpace);
    bool colorSpaceUsesExtendedRange = false;
#endif
#if HAVE(IOSURFACE)
    size_t bytesPerRowAlignment = IOSurface::bytesPerRowAlignment();
#else
    size_t bytesPerRowAlignment = 1;
#endif
    return shareableBitmapLayout({ size.width(), pixelFormat.value_or(PixelFormat::RGBA8), pixelFormat.has_value(), colorSpaceUsesExtendedRange, isOpaque, bytesPerRowAlignment });
}

ShareableBitmapConfiguration::ShareableBitmapConfiguration(const IntSize& size, const ColorSpace& colorSpace, std::optional<PixelFormat> pixelFormat, Headroom baseImageHeadroom, bool isOpaque)
    : m_size(size)
    , m_colorSpace(validateColorSpace(colorSpace))
    , m_baseImageHeadroom(baseImageHeadroom)
    , m_isOpaque(isOpaque)
#if USE(SKIA)
    , m_imageInfo(SkImageInfo::MakeN32Premul(size.width(), size.height(), m_colorSpace.platformColorSpace()))
#endif
{
    auto layout = calculateLayout(size, pixelFormat, m_colorSpace, isOpaque);
    m_pixelFormat = layout.pixelFormat;
    m_bitsPerComponent = layout.bitsPerComponent;
    m_bytesPerPixel = layout.bytesPerPixel;
    m_bytesPerRow = checkedSize(layout.bytesPerRow);
#if USE(CG)
    m_bitmapInfo = layout.bitmapInfo;
#endif
    ASSERT(!m_size.isEmpty());
    ASSERT(m_baseImageHeadroom >= Headroom::None);
}

ShareableBitmapConfiguration::ShareableBitmapConfiguration(const IntSize& size, const ColorSpace& colorSpace, PixelFormat pixelFormat, Headroom baseImageHeadroom, bool isOpaque, unsigned bitsPerComponent, unsigned bytesPerPixel, unsigned bytesPerRow
#if USE(CG)
    , CGBitmapInfo bitmapInfo
    , std::optional<ShareableGainMap>&& shareableGainMap
#endif
)
    : m_size(size)
    , m_colorSpace(colorSpace)
    , m_pixelFormat(pixelFormat)
    , m_baseImageHeadroom(baseImageHeadroom)
    , m_isOpaque(isOpaque)
    , m_bitsPerComponent(bitsPerComponent)
    , m_bytesPerPixel(bytesPerPixel)
    , m_bytesPerRow(bytesPerRow)
#if USE(CG)
    , m_bitmapInfo(bitmapInfo)
    , m_shareableGainMap(WTF::move(shareableGainMap))
#endif
#if USE(SKIA)
    , m_imageInfo(SkImageInfo::MakeN32Premul(size.width(), size.height(), m_colorSpace.platformColorSpace()))
#endif
{
    // This constructor is called when decoding ShareableBitmapConfiguration. So this constructor
    // will behave like the default constructor if a null ShareableBitmapHandle was encoded.
    ASSERT(m_baseImageHeadroom >= Headroom::None);
}

ShareableBitmapGeometry ShareableBitmapConfiguration::layoutGeometry() const
{
    bool bytesPerRowOverflowed = m_bytesPerRow.hasOverflowed();
    return { m_size.width(), m_size.height(), { bytesPerRowOverflowed ? 0 : m_bytesPerRow.value(), bytesPerRowOverflowed } };
}

CheckedUint32 ShareableBitmapConfiguration::sizeInBytes() const
{
    return checkedSize(shareableBitmapSizeInBytes(layoutGeometry()));
}

CheckedUint32 ShareableBitmapConfiguration::calculateBytesPerRow(const IntSize& size, PixelFormat pixelFormat, const ColorSpace& colorSpace)
{
    return checkedSize(calculateLayout(size, pixelFormat, colorSpace, false).bytesPerRow);
}

CheckedUint32 ShareableBitmapConfiguration::calculateSizeInBytes(const IntSize& size, PixelFormat pixelFormat, const ColorSpace& colorSpace)
{
    auto layout = calculateLayout(size, pixelFormat, colorSpace, false);
    return checkedSize(shareableBitmapSizeInBytes({ size.width(), size.height(), layout.bytesPerRow }));
}

RefPtr<ShareableBitmap> ShareableBitmap::create(const ShareableBitmapConfiguration& configuration)
{
    auto sizeInBytes = configuration.sizeInBytes();
    if (sizeInBytes.hasOverflowed())
        return nullptr;

    RefPtr<SharedMemory> sharedMemory = SharedMemory::allocate(sizeInBytes);
    if (!sharedMemory)
        return nullptr;

    ASSERT(configuration.baseImageHeadroom() >= Headroom::None);
    return adoptRef(new ShareableBitmap(configuration, sharedMemory.releaseNonNull()));
}

RefPtr<ShareableBitmap> ShareableBitmap::create(const ShareableBitmapConfiguration& configuration, Ref<SharedMemory>&& sharedMemory)
{
    if (!shareableBitmapFitsInMemory(configuration.layoutGeometry(), sharedMemory->size())) {
        ASSERT(configuration.sizeInBytes().hasOverflowed());
        return nullptr;
    }

    return adoptRef(new ShareableBitmap(configuration, WTF::move(sharedMemory)));
}

RefPtr<ShareableBitmap> ShareableBitmap::createFromImageDraw(const NativeImage& image, const ColorSpace& colorSpace)
{
    return createFromImageDraw(image, colorSpace, image.size());
}

RefPtr<ShareableBitmap> ShareableBitmap::createFromImageDraw(const NativeImage& image, const ColorSpace& colorSpace, const IntSize& destinationSize)
{
    return createFromImageDraw(image, colorSpace, destinationSize, destinationSize);
}

RefPtr<ShareableBitmap> ShareableBitmap::createFromImageDraw(const NativeImage& image, const ColorSpace& colorSpace, const IntSize& destinationSize, const IntSize& sourceSize)
{
    auto bitmap = ShareableBitmap::create({ destinationSize, colorSpace, unspecifiedPixelFormat, Headroom::None, !image.hasAlpha() });
    if (!bitmap)
        return nullptr;

    auto context = bitmap->createGraphicsContext();
    if (!context)
        return nullptr;

    context->drawNativeImage(image, FloatRect({ }, destinationSize), FloatRect({ }, sourceSize), { CompositeOperator::Copy });
    return bitmap;
}

RefPtr<ShareableBitmap> ShareableBitmap::create(ShareableBitmapHandleArgument handleArgument, SharedMemory::Protection protection, SharedMemory::CopyOnWrite copyOnWrite)
{
    auto handle = handleArgument.take();
    auto sharedMemory = SharedMemory::map(WTF::move(handle.m_handle), protection, copyOnWrite);
    if (!sharedMemory)
        return nullptr;

    return create(handle.m_configuration, sharedMemory.releaseNonNull());
}

std::optional<Ref<ShareableBitmap>> ShareableBitmap::createReadOnly(OptionalShareableBitmapHandleArgument handleArgument)
{
    auto handle = handleArgument.take();
    if (!handle)
        return std::nullopt;

    auto sharedMemory = SharedMemory::map(WTF::move(handle->m_handle), SharedMemory::Protection::ReadOnly, defaultCopyOnWrite);
    if (!sharedMemory)
        return std::nullopt;

    if (!shareableBitmapFitsInMemory(handle->m_configuration.layoutGeometry(), sharedMemory->size()))
        return std::nullopt;

    return adoptRef(*new ShareableBitmap(handle->m_configuration, sharedMemory.releaseNonNull()));
}

auto ShareableBitmap::createHandle(SharedMemory::Protection protection) const -> std::optional<Handle>
{
    auto memoryHandle = m_sharedMemory->createHandle(protection);
    if (!memoryHandle)
        return std::nullopt;
    return { Handle(WTF::move(*memoryHandle), m_configuration) };
}

auto ShareableBitmap::createReadOnlyHandle() const -> std::optional<Handle>
{
    return createHandle(SharedMemory::Protection::ReadOnly);
}

ShareableBitmap::ShareableBitmap(const ShareableBitmapConfiguration& configuration, Ref<SharedMemory>&& sharedMemory)
    : m_configuration(configuration)
    , m_sharedMemory(WTF::move(sharedMemory))
#if USE(CG)
    , m_swiftState(createSwiftState(m_sharedMemory.get(), m_configuration.size().width(), m_configuration.size().height(), RetainPtr { m_configuration.platformColorSpace() }.get(), m_configuration.bitsPerComponent(), m_configuration.bytesPerPixel(), m_configuration.bytesPerRow(), m_configuration.bitmapInfo(), m_configuration.baseImageHeadroom(), m_configuration.sizeInBytes()))
#endif
{
    ASSERT(m_configuration.baseImageHeadroom() >= Headroom::None);
}

#if USE(CG)
ShareableBitmap::~ShareableBitmap()
{
    destroySwiftState(m_swiftState);
}
#endif

std::span<const uint8_t> ShareableBitmap::span() const LIFETIME_BOUND
{
    return m_sharedMemory->span();
}

std::span<uint8_t> ShareableBitmap::mutableSpan() LIFETIME_BOUND
{
    return m_sharedMemory->mutableSpan();
}

} // namespace WebCore
