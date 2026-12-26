/*
 * Copyright (C) 2009 Dirk Schulze <krit@webkit.org>
 * Copyright (C) Research In Motion Limited 2011. All rights reserved.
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
#include "ImageBuffer.h"

#include "Filter.h"
#include "FilterResults.h"
#include "GraphicsClient.h"
#include "GraphicsContext.h"
#include "HostWindow.h"
#include "ImageBufferPlatformBackend.h"
#include "ImageUtilities.h"
#include "MIMETypeRegistry.h"
#include "NativeImage.h"
#include "NullImageBufferBackend.h"
#include "PixelBuffer.h"
#include "ProcessCapabilities.h"
#include <wtf/NeverDestroyed.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/Base64.h>
#include <wtf/text/MakeString.h>

#if USE(SKIA)
#include "GLContext.h"
#include "ImageBufferSkiaAcceleratedBackend.h"
#include "PlatformDisplay.h"
#include "SkiaSerializedImageBuffer.h"

WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_BEGIN
#include <skia/gpu/ganesh/GrBackendSurface.h>
#include <skia/gpu/ganesh/SkSurfaceGanesh.h>
WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_END
#endif

#if HAVE(IOSURFACE)
#include "ImageBufferIOSurfaceBackend.h"
#endif

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
#include "DynamicContentScalingDisplayList.h"
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(ImageBuffer);
WTF_MAKE_TZONE_ALLOCATED_IMPL(SerializedImageBuffer);
#if !USE(SKIA)
WTF_MAKE_TZONE_ALLOCATED_IMPL(DefaultSerializedImageBuffer);
#endif

RefPtr<ImageBuffer> ImageBuffer::create(const FloatSize& size, RenderingMode renderingMode, RenderingPurpose purpose, float resolutionScale, const ColorSpace& colorSpace, ImageBufferFormat pixelFormat, GraphicsClient* graphicsClient)
{
    RefPtr<ImageBuffer> imageBuffer;

    if (graphicsClient) {
        if (auto imageBuffer = graphicsClient->createImageBuffer(size, renderingMode, purpose, resolutionScale, colorSpace, pixelFormat))
            return imageBuffer;
    }

    switch (renderingMode) {
    case RenderingMode::Accelerated:
#if HAVE(IOSURFACE)
        if (ProcessCapabilities::canUseAcceleratedBuffers()) {
            ImageBufferCreationContext creationContext;
            if (graphicsClient) {
                creationContext.displayID = graphicsClient->displayID();
                creationContext.useIOSurfaceWebKitBehavior = graphicsClient->useIOSurfaceWebKitBehavior();
            }
            if (auto imageBuffer = ImageBuffer::create<ImageBufferIOSurfaceBackend>(size, resolutionScale, colorSpace, pixelFormat, purpose, creationContext))
                return imageBuffer;
        }
#elif USE(SKIA)
        if (auto imageBuffer = ImageBuffer::create<ImageBufferSkiaAcceleratedBackend>(size, resolutionScale, colorSpace, pixelFormat, purpose, { }))
            return imageBuffer;
#endif
        [[fallthrough]];

    case RenderingMode::Unaccelerated:
        return create<ImageBufferPlatformBitmapBackend>(size, resolutionScale, colorSpace, pixelFormat, purpose, { });

    case RenderingMode::PDFDocument:
    case RenderingMode::DisplayList:
        // FIXME: PDFDocument and DisplayList are only meaningful for a GraphicsContext. Add a type-specific rendering mode, such as ImageBufferRenderingMode, so that they cannot be passed here.
        RELEASE_ASSERT_NOT_REACHED();
    }

    ASSERT_NOT_REACHED();
    return nullptr;
}

ImageBuffer::ImageBuffer(Parameters parameters, const WebCore::ImageBufferCreationContext&, std::unique_ptr<ImageBufferBackend>&& backend, RenderingResourceIdentifier renderingResourceIdentifier)
    : m_parameters(WTF::move(parameters))
    , m_backend(WTF::move(backend))
    , m_renderingResourceIdentifier(renderingResourceIdentifier)
{
    ASSERT(m_backend);
}

ImageBuffer::~ImageBuffer() = default;

#if !USE(SKIA)
DefaultSerializedImageBuffer::~DefaultSerializedImageBuffer() = default;

std::unique_ptr<SerializedImageBuffer> DefaultSerializedImageBuffer::clone() const
{
    return makeUnique<DefaultSerializedImageBuffer>(m_buffer.get());
}
#endif

RefPtr<ImageBuffer> SerializedImageBuffer::sinkIntoImageBuffer(SerializedImageBufferUniquePtrArgument argument, GraphicsClient* graphicsClient)
{
    std::unique_ptr<SerializedImageBuffer> buffer = argument.take();
    if (graphicsClient)
        return graphicsClient->sinkIntoImageBuffer(WTF::move(buffer));
    return buffer->sinkIntoImageBuffer();
}

std::unique_ptr<SerializedImageBuffer> ImageBuffer::sinkIntoSerializedImageBuffer()
{
    RELEASE_ASSERT(hasOneRef());
    ASSERT(!controlBlock().weakRefCount());
#if USE(SKIA)
    return makeUnique<SkiaSerializedImageBuffer>(*this);
#else
    return makeUnique<DefaultSerializedImageBuffer>(this);
#endif
}

std::unique_ptr<SerializedImageBuffer> ImageBuffer::sinkIntoSerializedImageBuffer(RefPtr<ImageBuffer> image)
{
    RELEASE_ASSERT(image->hasOneRef());
    RefPtr<ImageBuffer> move = WTF::move(image);
    return move->sinkIntoSerializedImageBuffer();
}

GraphicsContext& ImageBuffer::context() const
{
    ASSERT(m_backend);
    ASSERT(volatilityState() == VolatilityState::NonVolatile);
    return m_backend->context();
}

void ImageBuffer::setBackend(std::unique_ptr<ImageBufferBackend>&& backend)
{
    if (m_backend.get() == backend.get())
        return;

    m_backend = WTF::move(backend);
}

RefPtr<NativeImage> ImageBuffer::sinkIntoNativeImage()
{
    if (auto* backend = m_backend.get())
        return backend->sinkIntoNativeImage();
    return nullptr;
}

RefPtr<ImageBuffer> ImageBuffer::sinkIntoBufferForDifferentThread(RefPtr<ImageBuffer> buffer)
{
    if (!buffer)
        return nullptr;
    RELEASE_ASSERT(buffer->hasOneRef());
    return buffer->sinkIntoBufferForDifferentThread();
}

RefPtr<ImageBuffer> ImageBuffer::sinkIntoBufferForDifferentThread()
{
    RELEASE_ASSERT(hasOneRef());
    return this;
}

#if HAVE(IOSURFACE)
IOSurface* ImageBuffer::surface()
{
    return m_backend ? m_backend->surface() : nullptr;
}
#endif

#if USE(SKIA)
SkSurface* ImageBuffer::surface() const
{
    return m_backend ? m_backend->surface() : nullptr;
}
#endif

#if USE(CAIRO)
RefPtr<cairo_surface_t> ImageBuffer::createCairoSurface()
{
    auto* backend = m_backend.get();
    if (!backend)
        return nullptr;

    auto surface = backend->createCairoSurface();

    ref(); // Balanced by deref below.

    static cairo_user_data_key_t dataKey;
    cairo_surface_set_user_data(surface.get(), &dataKey, this, [](void *buffer) {
        static_cast<ImageBuffer*>(buffer)->deref();
    });

    return surface;
}
#endif

RefPtr<NativeImage> ImageBuffer::sinkIntoNativeImage(RefPtr<ImageBuffer> source)
{
    if (!source)
        return nullptr;
    return source->sinkIntoNativeImage();
}

RefPtr<PixelBuffer> ImageBuffer::getPixelBuffer(const PixelBufferFormat& destinationFormat, const IntRect& sourceRect, const ImageBufferAllocator& allocator) const
{
    ASSERT(supportedPixelBufferFormats(destinationFormat.pixelFormat));
    auto sourceRectScaled = sourceRect;
    sourceRectScaled.scale(resolutionScale());
    auto destination = allocator.createPixelBuffer(destinationFormat, sourceRectScaled.size());
    if (!destination)
        return nullptr;
    if (auto* backend = m_backend.get())
        backend->getPixelBuffer(sourceRectScaled, *destination);
    else
        destination->zeroFill();
    return destination;
}

void ImageBuffer::putPixelBuffer(const PixelBufferSourceView& pixelBuffer, const IntRect& sourceRect, const IntPoint& destinationPoint, AlphaPremultiplication destinationFormat)
{
    ASSERT(resolutionScale() == 1);
    auto* backend = m_backend.get();
    if (!backend)
        return;
    auto sourceRectScaled = sourceRect;
    sourceRectScaled.scale(resolutionScale());
    auto destinationPointScaled = destinationPoint;
    destinationPointScaled.scale(resolutionScale());
    backend->putPixelBuffer(pixelBuffer, sourceRectScaled, destinationPointScaled, destinationFormat);
}

void ImageBuffer::releaseGraphicsContext()
{
    if (auto* backend = m_backend.get())
        return backend->releaseGraphicsContext();
}

void ImageBuffer::setVolatileAndPurgeForTesting()
{
    releaseGraphicsContext();
    context().clearRect(FloatRect(FloatPoint::zero(), logicalSize()));
    releaseGraphicsContext();
    setVolatile();
    m_hasForcedPurgeForTesting = true;
}

std::unique_ptr<ThreadSafeImageBufferFlusher> ImageBuffer::createFlusher()
{
    if (auto* backend = m_backend.get())
        return backend->createFlusher();
    return nullptr;
}

std::optional<ImageBufferTransferHandle> SerializedImageBuffer::sinkIntoTransferHandle(SerializedImageBufferUniquePtrArgument argument)
{
    return sinkIntoTransferHandleOrNone(WTF::move(argument)).toOptional();
}

ImageBufferTransferHandleOrNone SerializedImageBuffer::sinkSerializedIntoTransferHandle(SerializedImageBuffer& buffer)
{
    return buffer.sinkIntoTransferHandle();
}

RefPtr<ImageBuffer> ImageBuffer::createFromTransferHandle(ImageBufferTransferHandle handle, GraphicsClient* graphicsClient)
{
    if (!graphicsClient)
        return nullptr;
    return graphicsClient->createImageBufferFromTransferHandle(handle);
}

ImageBufferBackendSharing* ImageBuffer::toBackendSharing()
{
    if (auto* backend = m_backend.get())
        return backend->toBackendSharing();
    return nullptr;
}

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
std::optional<DynamicContentScalingDisplayList> ImageBuffer::dynamicContentScalingDisplayList()
{
    return std::nullopt;
}
#endif

String ImageBuffer::debugDescription() const
{
    TextStream stream;
    stream << "ImageBuffer " << this << " " << renderingResourceIdentifier() << " " << logicalSize() << " " << resolutionScale() << "x " << renderingMode() << " backend " << ValueOrNull(m_backend.get());
    return stream.release();
}

TextStream& operator<<(TextStream& ts, const ImageBuffer& imageBuffer)
{
    ts << imageBuffer.debugDescription();
    return ts;
}

} // namespace WebCore
