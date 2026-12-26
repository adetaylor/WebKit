/*
 * Copyright (C) 2010-2022 Apple Inc. All rights reserved.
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
#include "WebImage.h"

#include "ImageBufferShareableBitmapBackend.h"
#include <WebCore/ChromeClient.h>
#include <WebCore/ImageBuffer.h>
#include <WebCore/NativeImage.h>

namespace WebKit {
using namespace WebCore;

Ref<WebImage> WebImage::createEmpty()
{
    return adoptRef(*new WebImage(nullptr));
}

Ref<WebImage> WebImage::create(const FloatSize& size, ImageOptions options, const ColorSpace& colorSpace, ChromeClient* client)
{
    auto pixelFormat = PixelFormat::BGRA8;
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    if (options.contains(ImageOption::AllowHDR) && colorSpace.usesExtendedRange())
        pixelFormat = PixelFormat::RGBA16F;
#endif

    if (client) {
        auto purpose = options.contains(ImageOption::Shareable) ? RenderingPurpose::ShareableSnapshot : RenderingPurpose::Snapshot;
        purpose = options.contains(ImageOption::Local) ? RenderingPurpose::ShareableLocalSnapshot : purpose;
        auto accelerated = options.contains(ImageOption::Accelerated) ? RenderingMode::Accelerated : RenderingMode::Unaccelerated;

        if (auto buffer = client->createImageBuffer(size, accelerated, purpose, 1, colorSpace, { pixelFormat }))
            return WebImage::create(buffer.releaseNonNull());
    }
    return createWithoutClient(size, options, colorSpace, pixelFormat);
}

RefPtr<ImageBuffer> WebImage::createShareableBuffer(FloatSize size, ColorSpace colorSpace, PixelFormat pixelFormat)
{
    return ImageBuffer::create<ImageBufferShareableBitmapBackend>(size, 1, colorSpace, { pixelFormat }, RenderingPurpose::ShareableSnapshot, { });
}

RefPtr<ImageBuffer> WebImage::createHandleBuffer(ParametersAndHandleArgument parametersAndHandleArgument)
{
    auto parametersAndHandle = parametersAndHandleArgument.take();
    if (!parametersAndHandle)
        return nullptr;
    auto [parameters, handle] = WTF::move(*parametersAndHandle);

    // FIXME: These should be abstracted as a encodable image buffer handle.
    auto backend = ImageBufferShareableBitmapBackend::create(parameters, WTF::move(handle));
    if (!backend)
        return nullptr;

    return ImageBuffer::create(WTF::move(parameters), { }, WTF::move(backend));
}

Ref<WebImage> WebImage::createWithBuffer(RefPtr<ImageBuffer> buffer)
{
    if (!buffer)
        return createEmpty();
    return WebImage::create(buffer.releaseNonNull());
}

Ref<WebImage> WebImage::create(Ref<ImageBuffer>&& buffer)
{
    return adoptRef(*new WebImage(WTF::move(buffer)));
}

WebImage::WebImage(RefPtr<ImageBuffer>&& buffer)
    : m_buffer(WTF::move(buffer))
{
}

WebImage::~WebImage() = default;

auto WebImage::pairParametersAndHandle(ImageBufferParameters parameters, OptionalShareableBitmapHandle&& handle) -> OptionalParametersAndHandle
{
    if (!handle)
        return std::nullopt;
    return { { WTF::move(parameters), WTF::move(*handle) } };
}

GraphicsContext* WebImage::context() const
{
    RefPtr buffer = m_buffer;
    return buffer ? &buffer->context() : nullptr;
}

RefPtr<ShareableBitmap> WebImage::bitmapOfBuffer(ImageBuffer& buffer)
{
    auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(buffer.toBackendSharing());
    return sharing ? sharing->bitmap() : nullptr;
}

#if USE(CAIRO)
RefPtr<cairo_surface_t> WebImage::createCairoSurface()
{
    if (!m_buffer)
        return nullptr;
    return m_buffer->createCairoSurface();
}
#endif

std::optional<ShareableBitmap::Handle> WebImage::shareableHandleOf(std::optional<ImageBufferBackendHandle>&& backendHandle)
{
    if (!backendHandle || !std::holds_alternative<ShareableBitmap::Handle>(*backendHandle))
        return { };

    return std::get<ShareableBitmap::Handle>(WTF::move(*backendHandle));
}

std::optional<ImageBufferBackendHandle> WebImage::backendHandleOfBuffer(ImageBuffer& buffer, SharedMemory::Protection protection)
{
    auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(buffer.toBackendSharing());
    if (!sharing)
        return { };

    return sharing->createBackendHandle(protection);
}

} // namespace WebKit
