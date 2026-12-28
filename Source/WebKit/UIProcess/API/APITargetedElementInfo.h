/*
 * Copyright (C) 2024 Apple Inc. All rights reserved.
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
#include <WebCore/ElementTargetingTypes.h>
#include <WebCore/ShareableBitmap.h>
#include <wtf/CompletionHandler.h>
#include <wtf/Forward.h>
#include <wtf/RefCountable.h>
#include <wtf/WeakPtr.h>

namespace WebKit {
class WebPageProxy;
}

namespace API {

// FIXME: (rdar://170854276) Swift cannot spell WebCore::RectEdges<bool>, so it names this alias.
using TargetedElementOffsetEdges = WebCore::RectEdges<bool>;
using SnapshotCompletion = WTF::MoveOnlyArgument<CompletionHandler<void(std::optional<WebCore::ShareableBitmapHandle>&&)>>;

class SWIFT_PRIVATE_FILEID("WebKit/APITargetedElementInfo.swift") TargetedElementInfo final : public ObjectImpl<Object::Type::TargetedElementInfo> {
public:
    static Ref<TargetedElementInfo> create(WebKit::WebPageProxy& page, WebCore::TargetedElementInfo&& info)
    {
        return adoptRef(*new TargetedElementInfo(page, WTF::move(info)));
    }

    explicit TargetedElementInfo(WebKit::WebPageProxy&, WebCore::TargetedElementInfo&&);

    TargetedElementOffsetEdges offsetEdges() const;

    const WTF::String& renderedText() const LIFETIME_BOUND { return m_info.renderedText; }
    const WTF::String& searchableText() const LIFETIME_BOUND { return m_info.searchableText; }
    const WTF::String& screenReaderText() const LIFETIME_BOUND { return m_info.screenReaderText; }
    const Vector<Vector<WTF::String>>& selectors() const LIFETIME_BOUND { return m_info.selectors; }
    WebCore::PositionType positionType() const;
    WebCore::FloatRect boundsInRootView() const;
    WebCore::FloatRect boundsInWebView() const;
    WebCore::FloatRect boundsInClientCoordinates() const;

    bool isNearbyTarget() const;
    bool isPseudoElement() const;
    bool isInShadowTree() const;
    bool isInVisibilityAdjustmentSubtree() const;
    bool hasLargeReplacedDescendant() const;
    bool hasAudibleMedia() const;

    const HashSet<WTF::URL>& mediaAndLinkURLs() const LIFETIME_BOUND { return m_info.mediaAndLinkURLs; }

    // FIXME: Move this to Swift when ObjectIdentifier and WeakPtr compare from Swift.
    NODELETE bool isSameElement(const TargetedElementInfo&) const;

    WebCore::NodeIdentifier nodeIdentifier() const;
    WebCore::ScriptExecutionContextIdentifier documentIdentifier() const;

    void takeSnapshot(SnapshotCompletion);

private:
    WebCore::TargetedElementInfo m_info;
    WeakPtr<WebKit::WebPageProxy> m_page;
};

} // namespace API

SPECIALIZE_TYPE_TRAITS_API_OBJECT(TargetedElementInfo);
