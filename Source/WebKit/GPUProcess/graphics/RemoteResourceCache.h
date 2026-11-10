/*
 * Copyright (C) 2020-2023 Apple Inc. All rights reserved.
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

#if ENABLE(GPU_PROCESS)

#include "RemoteDisplayListIdentifier.h"
#include "RemoteFreeformGradientIdentifier.h"
#include "RemoteGradientIdentifier.h"
#include "RemoteMeshGradientIdentifier.h"
#include "RemotePathImplIdentifier.h"
#include <WebCore/DisplayList.h>
#include <WebCore/RenderingResourceIdentifier.h>
#include <wtf/HashMap.h>
#include <wtf/RefPtr.h>

namespace WebCore {

class Filter;
class Gradient;
class ImageBuffer;
class NativeImage;
struct FontCustomPlatformData;

}

namespace WebKit {

class RemoteCGRendererFont;
class SharedFont;

class RemoteResourceCache {
public:
    RemoteResourceCache();
    ~RemoteResourceCache();

#if !ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT)
    // With the CG renderer in Swift, the native images are cached in Swift (RemoteRenderingBackend::cachedNativeImage()).
    bool cacheNativeImage(WebCore::RenderingResourceIdentifier, Ref<WebCore::NativeImage>&&);
    bool releaseNativeImage(WebCore::RenderingResourceIdentifier);
    RefPtr<WebCore::NativeImage> cachedNativeImage(WebCore::RenderingResourceIdentifier) const;
#endif

    bool cachePathImpl(RemotePathImplIdentifier, Ref<WebCore::PathImpl>&&);
    bool releasePathImpl(RemotePathImplIdentifier);
    RefPtr<WebCore::PathImpl> cachedPathImpl(RemotePathImplIdentifier) const;

    bool cacheGradient(RemoteGradientIdentifier, Ref<const WebCore::Gradient>&&);
    bool releaseGradient(RemoteGradientIdentifier);
    RefPtr<const WebCore::Gradient> cachedGradient(RemoteGradientIdentifier) const;

    bool cacheFreeformGradient(RemoteFreeformGradientIdentifier, Ref<WebCore::FreeformGradient>&&);
    bool releaseFreeformGradient(RemoteFreeformGradientIdentifier);
    RefPtr<WebCore::FreeformGradient> cachedFreeformGradient(RemoteFreeformGradientIdentifier) const;

    bool cacheMeshGradient(RemoteMeshGradientIdentifier, Ref<WebCore::MeshGradient>&&);
    bool releaseMeshGradient(RemoteMeshGradientIdentifier);
    RefPtr<WebCore::MeshGradient> cachedMeshGradient(RemoteMeshGradientIdentifier) const;

    bool cacheFilter(Ref<WebCore::Filter>&&);
    bool releaseFilter(WebCore::RenderingResourceIdentifier);
    RefPtr<WebCore::Filter> cachedFilter(WebCore::RenderingResourceIdentifier) const;

#if ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT)
    // A font with what the Swift renderer draws its glyphs with (RemoteCGRendererFont).
    bool cacheFont(Ref<RemoteCGRendererFont>&&);
    RefPtr<RemoteCGRendererFont> cachedCGRendererFont(WebCore::RenderingResourceIdentifier) const;
#else
    bool cacheFont(Ref<SharedFont>&&);
#endif
    bool releaseFont(WebCore::RenderingResourceIdentifier);
    RefPtr<SharedFont> cachedFont(WebCore::RenderingResourceIdentifier) const;

    bool cacheFontCustomPlatformData(Ref<WebCore::FontCustomPlatformData>&&);
    bool releaseFontCustomPlatformData(WebCore::RenderingResourceIdentifier);
    RefPtr<WebCore::FontCustomPlatformData> cachedFontCustomPlatformData(WebCore::RenderingResourceIdentifier) const;

#if !ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT) || ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    // With the CG renderer in Swift, the display lists are recorded in Swift (RemoteCGRendererDisplayLists).
    bool cacheDisplayList(RemoteDisplayListIdentifier, Ref<const WebCore::DisplayList::DisplayList>);
    RefPtr<const WebCore::DisplayList::DisplayList> cachedDisplayList(RemoteDisplayListIdentifier) const;
    bool releaseDisplayList(RemoteDisplayListIdentifier);
#endif

    void releaseAllResources();
    void releaseMemory();

private:
    HashMap<WebCore::RenderingResourceIdentifier, Ref<WebCore::ImageBuffer>> m_imageBuffers;
#if !ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT)
    HashMap<WebCore::RenderingResourceIdentifier, Ref<WebCore::NativeImage>> m_nativeImages;
#endif
    HashMap<RemoteGradientIdentifier, Ref<const WebCore::Gradient>> m_gradients;
    HashMap<RemoteFreeformGradientIdentifier, Ref<WebCore::FreeformGradient>> m_freeformGradients;
    HashMap<RemoteMeshGradientIdentifier, Ref<WebCore::MeshGradient>> m_meshGradients;
    HashMap<WebCore::RenderingResourceIdentifier, Ref<WebCore::Filter>> m_filters;
#if ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT)
    HashMap<WebCore::RenderingResourceIdentifier, Ref<RemoteCGRendererFont>> m_fonts;
#else
    HashMap<WebCore::RenderingResourceIdentifier, Ref<SharedFont>> m_fonts;
#endif
    HashMap<WebCore::RenderingResourceIdentifier, Ref<WebCore::FontCustomPlatformData>> m_fontCustomPlatformDatas;
    HashMap<RemotePathImplIdentifier, Ref<WebCore::PathImpl>> m_paths;
#if !ENABLE(GPU_PROCESS_CG_RENDERER_SWIFT) || ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    HashMap<RemoteDisplayListIdentifier, Ref<const WebCore::DisplayList::DisplayList>> m_displayLists;
#endif
};

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
