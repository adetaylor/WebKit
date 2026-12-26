/*
 * Copyright (C) 2020-2022 Apple Inc. All rights reserved.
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

#pragma once

#if HAVE(IOSURFACE)

#include "ImageBufferBackendHandleSharing.h"
#include <WebCore/GraphicsContext.h>
#include <WebCore/ImageBufferBackend.h>
#include <wtf/TZoneMalloc.h>

namespace WebKit {

class SWIFT_PRIVATE_FILEID("WebKit/ImageBufferBackends.swift") ImageBufferRemoteIOSurfaceBackend final : public WebCore::ImageBufferBackend, public ImageBufferBackendHandleSharing {
    WTF_MAKE_TZONE_ALLOCATED(ImageBufferRemoteIOSurfaceBackend);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(ImageBufferRemoteIOSurfaceBackend);
    WTF_MAKE_NONCOPYABLE(ImageBufferRemoteIOSurfaceBackend);
public:
    static WebCore::IntSize calculateSafeBackendSize(WebCore::ImageBufferParameters);

    // The GPU process owns the surface. The handle is fetched from it later, and
    // only if something needs to share the surface onward.
    static std::unique_ptr<ImageBufferRemoteIOSurfaceBackend> create(const WebCore::ImageBufferParameters&);
    static std::unique_ptr<ImageBufferRemoteIOSurfaceBackend> create(const WebCore::ImageBufferParameters&, ImageBufferBackendHandle);

    ImageBufferRemoteIOSurfaceBackend(const WebCore::ImageBufferParameters& parameters, MachSendRight&& handle)
        : ImageBufferBackend(parameters)
        , m_handle(WTF::move(handle))
    {
    }

    WebCore::RenderingMode renderingMode() const final { return WebCore::RenderingMode::Accelerated; }
    size_t memoryCost() const final { return WebCore::ImageBufferBackend::calculateMemoryCost(size(), bytesPerRow()); }

    // The first virtual member declared out of line is the class's key function, whose definition emits the vtable and
    // typeinfo: it stays one the C++ defines, so canMapBackingStore() below can be Swift's.
    WebCore::GraphicsContext& context() final;
    bool canMapBackingStore() const final;

    std::optional<ImageBufferBackendHandle> createBackendHandle(WebCore::SharedMemory::Protection = WebCore::SharedMemory::Protection::ReadWrite) const final;
    std::optional<ImageBufferBackendHandle> takeBackendHandle(WebCore::SharedMemory::Protection = WebCore::SharedMemory::Protection::ReadWrite) final;

private:
    RefPtr<WebCore::NativeImage> copyNativeImage() final;
    RefPtr<WebCore::NativeImage> createNativeImageReference() final;

    void getPixelBuffer(const WebCore::IntRect&, WebCore::PixelBuffer&) final;
    void putPixelBuffer(const WebCore::PixelBufferSourceView&, const WebCore::IntRect& srcRect, const WebCore::IntPoint& destPoint, WebCore::AlphaPremultiplication destFormat) final;

    unsigned bytesPerRow() const final;

    WebCore::VolatilityState volatilityState() const final { return m_volatilityState; }
    void setVolatilityState(WebCore::VolatilityState volatilityState) final { m_volatilityState = volatilityState; }

    // ImageBufferBackendSharing
    ImageBufferBackendSharing* toBackendSharing() final { return this; }
    bool hasBackendHandle() const final { return !!m_handle; }
    void setBackendHandle(ImageBufferBackendHandleArgument) final;
    void clearBackendHandle() final;

    String debugDescription() const final;

    // For clearBackendHandle() in ImageBufferBackends.swift.
    void clearHandle() { m_handle = { }; }

    // Unavailable in Swift, which would write them through the file id: the handle names the surface's memory.
    SWIFT_UNAVAILABLE_IN_SWIFT MachSendRight m_handle;

    SWIFT_UNAVAILABLE_IN_SWIFT WebCore::VolatilityState m_volatilityState { WebCore::VolatilityState::NonVolatile };
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.incrementCheckedPtrCount, .decrementCheckedPtrCount);

} // namespace WebKit

#endif // HAVE(IOSURFACE)
