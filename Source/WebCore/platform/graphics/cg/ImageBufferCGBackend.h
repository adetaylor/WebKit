/*
 * Copyright (C) 2020-2024 Apple Inc. All rights reserved.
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

#if USE(CG)

#include <WebCore/GraphicsContextCG.h>
#include <WebCore/ImageBufferBackend.h>
#include <WebCore/ImageBufferSurface.h>
#include <wtf/Forward.h>

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebKit/ImageBufferBackends.swift") WEBCORE_EXPORT ImageBufferCGBackend : public ImageBufferBackend {
public:
    ~ImageBufferCGBackend() override;
    NODELETE static unsigned calculateBytesPerRow(IntSize backendSize, PixelFormat);

    // Public so that the subclasses' Swift members can call them.
    RetainPtr<CGImageRef> createCoreImage() { return m_core.createImage(); }
    RetainPtr<CGImageRef> createCoreImageReference() { return m_core.createImageReference(); }

protected:
    // The swiftState of m_core, which only ImageBufferSurface.swift turns into the core the backend keeps alive.
    uintptr_t surfaceState() const;

    ImageBufferCGBackend(const ImageBufferParameters&, std::unique_ptr<GraphicsContextCG>&& = nullptr, ImageBufferSurface&& = { });
    void applyBaseTransform(GraphicsContextCG&) const;

    std::unique_ptr<ThreadSafeImageBufferFlusher> createFlusher() override;

    String debugDescription() const override;

    std::unique_ptr<GraphicsContextCG> m_context;
    // Empty for the backends whose surface has no core. Unavailable in Swift, which could replace, move or swap it: Swift
    // calls the core through the members below.
    ImageBufferSurface m_core SWIFT_UNAVAILABLE_IN_SWIFT;

private:
    // For the file this class's SWIFT_PRIVATE_FILEID names, which calls the core but cannot reach it.
    bool hasCore() const { return !!m_core; }
    bool setCoreVolatile() { return m_core.setVolatile(); }
    SetNonVolatileResult setCoreNonVolatile() { return m_core.setNonVolatile(); }
    VolatilityState coreVolatilityState() const { return m_core.volatilityState(); }
    void setCoreVolatilityState(VolatilityState volatilityState) { m_core.setVolatilityState(volatilityState); }
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.incrementCheckedPtrCount, .decrementCheckedPtrCount);

} // namespace WebCore

#endif // USE(CG)
