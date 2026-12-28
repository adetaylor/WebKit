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

#pragma once

#include "APIObject.h"
#include "ImageBufferBackendHandle.h"
#include "ImageOptions.h"
#include <WebCore/FloatSize.h>
#include <WebCore/ImageBuffer.h>
#include <WebCore/ShareableBitmap.h>
#include <wtf/Ref.h>
#include <wtf/RefCountable.h>

namespace WebCore {
class ChromeClient;
class GraphicsContext;
class ImageBuffer;
class IntSize;
class NativeImage;
struct ImageBufferParameters;
}

namespace WebKit {

// WebImage - An image type suitable for vending to an API.

class SWIFT_PRIVATE_FILEID("WebKit/WebImage.swift") WebImage final : public API::ObjectImpl<API::Object::Type::Image> {
public:
    using ParametersAndHandle = std::pair<WebCore::ImageBufferParameters, WebCore::ShareableBitmap::Handle>;
    using ParametersAndHandleArgument = WTF::MoveOnlyArgument<std::optional<ParametersAndHandle>>;

    static Ref<WebImage> create(const WebCore::FloatSize&, ImageOptions, const WebCore::ColorSpace&, WebCore::ChromeClient* = nullptr);
    static Ref<WebImage> create(ParametersAndHandleArgument);
    static Ref<WebImage> create(Ref<WebCore::ImageBuffer>&&);
    static Ref<WebImage> createEmpty();
    // Only Swift calls this: the size, options and sRGB color space of WKImageCreate, which Swift cannot pass as the default ChromeClient argument.
    static Ref<WebImage> createForSwift(const WebCore::IntSize& size, ImageOptions options) { return create(WebCore::FloatSize(size), options, WebCore::ColorSpace::SRGB()); }

    virtual ~WebImage();

    WebCore::IntSize size() const;
    using OptionalImageBufferParameters = std::optional<WebCore::ImageBufferParameters>;
    using OptionalShareableBitmapHandle = std::optional<WebCore::ShareableBitmap::Handle>;
    OptionalImageBufferParameters parameters() const;
    using OptionalParametersAndHandle = std::optional<ParametersAndHandle>;
    OptionalParametersAndHandle parametersAndHandle() const;
    bool isEmpty() const { return !m_buffer; }

    WebCore::GraphicsContext* context() const LIFETIME_BOUND;

    RefPtr<WebCore::NativeImage> copyNativeImage(WebCore::BackingStoreCopy = WebCore::CopyBackingStore) const;
    RefPtr<WebCore::ShareableBitmap> bitmap() const;
#if USE(CAIRO)
    RefPtr<cairo_surface_t> createCairoSurface();
#endif

    std::optional<WebCore::ShareableBitmap::Handle> createHandle(WebCore::SharedMemory::Protection = WebCore::SharedMemory::Protection::ReadWrite) const;
    std::optional<ImageBufferBackendHandle> createImageBufferBackendHandle(WebCore::SharedMemory::Protection = WebCore::SharedMemory::Protection::ReadWrite) const;


private:
    WebImage(RefPtr<WebCore::ImageBuffer>&&);

    // The Swift factory for the images that no client makes, and the calls it makes that Swift cannot: the buffers
    // need C++ templates, and the empty image stands for a buffer that could not be made.
    static Ref<WebImage> createWithoutClient(WebCore::FloatSize, ImageOptions, WebCore::ColorSpace, WebCore::PixelFormat);
    static RefPtr<WebCore::ImageBuffer> createShareableBuffer(WebCore::FloatSize, WebCore::ColorSpace, WebCore::PixelFormat);
    static RefPtr<WebCore::ImageBuffer> createHandleBuffer(ParametersAndHandleArgument);
    static Ref<WebImage> createWithBuffer(RefPtr<WebCore::ImageBuffer>);
    static RefPtr<WebCore::ShareableBitmap> bitmapOfBuffer(WebCore::ImageBuffer&);
    static std::optional<ImageBufferBackendHandle> backendHandleOfBuffer(WebCore::ImageBuffer&, WebCore::SharedMemory::Protection);
    static OptionalParametersAndHandle pairParametersAndHandle(WebCore::ImageBufferParameters, OptionalShareableBitmapHandle&&);
    static std::optional<WebCore::ShareableBitmap::Handle> shareableHandleOf(std::optional<ImageBufferBackendHandle>&&);

    // A by-value reader of m_buffer for the Swift members. The field is SWIFT_UNSAFE because the file that
    // SWIFT_PRIVATE_FILEID names may otherwise write a const field.
    RefPtr<WebCore::ImageBuffer> storedBuffer() const { return m_buffer; }
    // The parameters of the buffer, which the image must have; RefPtr checks the pointer only in debug builds.
    WebCore::ImageBufferParameters storedParameters() const
    {
        RELEASE_ASSERT(m_buffer);
        return m_buffer->parameters();
    }

    SWIFT_UNSAFE const RefPtr<WebCore::ImageBuffer> m_buffer;
};

// The image that WebImage's Swift factories return.
using RefWebImage = Ref<WebImage>;

} // namespace WebKit

SPECIALIZE_TYPE_TRAITS_BEGIN(WebKit::WebImage)
static bool isType(const API::Object& object) { return object.type() == API::Object::Type::Image; }
SPECIALIZE_TYPE_TRAITS_END()
