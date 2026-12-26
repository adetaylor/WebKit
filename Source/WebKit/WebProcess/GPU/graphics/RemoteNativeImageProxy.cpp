/*
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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
#include "RemoteNativeImageProxy.h"

#if ENABLE(GPU_PROCESS)

#include "RemoteResourceCacheProxy.h"
#include "RemoteSharedResourceCacheProxy.h"
#include <WebCore/Color.h>
#include <WebCore/GraphicsContext.h>
#include <WebCore/ImageBuffer.h>
#include <wtf/Locker.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebKit {
using namespace WebCore;

PlatformImagePtr RemoteNativeImageProxy::placeholderPlatformImage()
{
    static NeverDestroyed<PlatformImagePtr> image = createPlaceholderPlatformImage();
    return image;
}

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteNativeImageProxy);

Ref<RemoteNativeImageProxy> RemoteNativeImageProxy::create(const IntSize& size, PlatformColorSpace&& colorSpace, bool hasAlpha, WeakRef<RemoteResourceCacheProxy>&& resourceCache)
{
    return adoptRef(*new RemoteNativeImageProxy(size, WTF::move(colorSpace), hasAlpha, WTF::move(resourceCache), nullptr));
}

Ref<RemoteNativeImageProxy> RemoteNativeImageProxy::create(const IntSize& size, PlatformColorSpace&& colorSpace, bool hasAlpha, Ref<RemoteSharedResourceCacheProxy>&& sharedResourceCache)
{
    return adoptRef(*new RemoteNativeImageProxy(size, WTF::move(colorSpace), hasAlpha, nullptr, WTF::move(sharedResourceCache)));
}

void RemoteNativeImageProxy::attachResourceCache(WeakRef<RemoteResourceCacheProxy>&& resourceCache)
{
    storeResourceCache(RemoteResourceCacheProxyWeakPtr(WTF::move(resourceCache)));
}

RemoteNativeImageProxy::RemoteNativeImageProxy(const IntSize& size, PlatformColorSpace&& colorSpace, bool hasAlpha, WeakPtr<RemoteResourceCacheProxy>&& resourceCache, RefPtr<RemoteSharedResourceCacheProxy>&& sharedResourceCache)
    : m_resourceCache(WTF::move(resourceCache))
    , m_sharedResourceCache(WTF::move(sharedResourceCache))
    , m_size(size)
    , m_colorSpace(WTF::move(colorSpace))
    , m_hasAlpha(hasAlpha)
{
    if (m_sharedResourceCache)
        m_referenceTracker.emplace(renderingResourceIdentifier());
}

RemoteNativeImageProxy::~RemoteNativeImageProxy()
{
    // For a shared image both apply: the RemoteResourceCacheProxy that adopted it releases the
    // rendering backend's cache entry, and the shared resource cache releases the shared entry.
    if (CheckedPtr resourceCache = m_resourceCache.get())
        resourceCache->willDestroyRemoteNativeImageProxy(*this);
    if (m_sharedResourceCache)
        m_sharedResourceCache->releaseNativeImage(*this);
}

}

#endif
