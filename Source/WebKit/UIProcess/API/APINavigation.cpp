/*
 * Copyright (C) 2015-2025 Apple Inc. All rights reserved.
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
#include "APINavigation.h"

#include "BrowsingContextGroup.h"
#include "BrowsingWarning.h"
#include "WebBackForwardListFrameItem.h"
#include "WebBackForwardListItem.h"
#include "WebFrameProxy.h"
#include <WebCore/ResourceRequest.h>
#include <WebCore/ResourceResponse.h>
#include <wtf/DebugUtilities.h>
#include <wtf/HexNumber.h>
#include <wtf/URL.h>
#include <wtf/text/MakeString.h>

namespace API {
using namespace WebCore;
using namespace WebKit;

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
SubstituteData::SubstituteData(Vector<uint8_t>&& content, const ResourceResponse& response, WebCore::SubstituteData::SessionHistoryVisibility sessionHistoryVisibility)
    : SubstituteData(WTF::move(content), response.mimeType(), response.textEncodingName(), response.url().string(), nullptr, sessionHistoryVisibility)
{
}


uint64_t Navigation::generateSequenceNumber()
{
    static uint64_t lastSequenceNumber;
    return ++lastSequenceNumber;
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID)
    : m_navigationID(WebCore::NavigationIdentifier::generate())
    , m_processID(processID)
{
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID, RefPtr<WebBackForwardListItem>&& currentAndTargetItem)
    : m_navigationID(WebCore::NavigationIdentifier::generate())
    , m_processID(processID)
    , m_reloadItem(WTF::move(currentAndTargetItem))
{
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID, WebCore::ResourceRequest&& request, RefPtr<WebBackForwardListItem>&& fromItem, std::optional<WebCore::NavigationIdentifier> navigationID)
    : m_navigationID(navigationID ? *navigationID : WebCore::NavigationIdentifier::generate())
    , m_processID(processID)
    , m_originalRequest(WTF::move(request))
    , m_currentRequest(m_originalRequest)
    , m_redirectChain { m_originalRequest.url() }
    , m_fromItem(WTF::move(fromItem))
{
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID, Ref<WebBackForwardListFrameItem>&& targetFrameItem, RefPtr<WebBackForwardListItem>&& fromItem, FrameLoadType backForwardFrameLoadType, std::optional<WebCore::NavigationIdentifier> navigationID)
    : m_navigationID(navigationID ? *navigationID : WebCore::NavigationIdentifier::generate())
    , m_processID(processID)
    , m_originalRequest(WTF::URL { targetFrameItem->mainFrame()->url() })
    , m_currentRequest(m_originalRequest)
    , m_targetFrameItem(WTF::move(targetFrameItem))
    , m_fromItem(WTF::move(fromItem))
    , m_backForwardFrameLoadType(backForwardFrameLoadType)
{
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID, std::unique_ptr<SubstituteData>&& substituteData)
    : Navigation(processID)
{
    ASSERT(substituteData);
    lazyInitialize(m_substituteData, WTF::move(substituteData));
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
Navigation::Navigation(WebCore::ProcessIdentifier processID, WebCore::ResourceRequest&& simulatedRequest, std::unique_ptr<SubstituteData>&& substituteData, RefPtr<WebKit::WebBackForwardListItem>&& fromItem)
    : Navigation(processID, WTF::move(simulatedRequest), WTF::move(fromItem), std::nullopt)
{
    ASSERT(substituteData);
    lazyInitialize(m_substituteData, WTF::move(substituteData));
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ destructor.
Navigation::~Navigation() = default;

// FIXME: (rdar://193738426) A member that a C++ class returns by reference imports as an unsafe pointer: move upgradeCurrentInsecureRequest and appendRedirectionURL to Swift when it does not.
void Navigation::upgradeCurrentInsecureRequest()
{
    auto url = m_currentRequest.url();
    ResourceRequestBase::upgradeInsecureRequest(url);
    m_currentRequest.setURL(WTF::move(url));
}

void Navigation::appendRedirectionURL(const WTF::URL& url)
{
    if (m_redirectChain.isEmpty() || m_redirectChain.last() != url)
        m_redirectChain.append(url);
}

// FIXME: (rdar://193738426) A member that a C++ class returns by reference imports as an unsafe pointer: move this to Swift when SecurityOrigin::data() does not.
WebCore::SecurityOriginData Navigation::requesterOrigin() const
{
    if (m_lastNavigationAction && m_lastNavigationAction->requester)
        return m_lastNavigationAction->requester->securityOrigin->data();
    return { };
}

WebKit::WebBackForwardListItem* Navigation::targetItem() const
{
    return m_targetFrameItem ? m_targetFrameItem->backForwardListItem() : nullptr;
}

// FIXME: Move setSafeBrowsingCheckOngoing and safeBrowsingCheckOngoing to Swift when ListHashSet's members import as safe.
void Navigation::setSafeBrowsingCheckOngoing(size_t index, bool ongoing)
{
    if (ongoing)
        m_ongoingSafeBrowsingChecks.add(index);
    else
        m_ongoingSafeBrowsingChecks.remove(index);
}

bool Navigation::safeBrowsingCheckOngoing(size_t index)
{
    return m_ongoingSafeBrowsingChecks.contains(index);
}

bool Navigation::safeBrowsingCheckOngoing()
{
    return !m_ongoingSafeBrowsingChecks.isEmpty();
}

#if !LOG_DISABLED

WTF::String Navigation::loggingString() const
{
    RefPtr targetItem = this->targetItem();
    return makeString("Most recent URL: "_s, m_currentRequest.url().string(), " Back/forward list item URL: '"_s, targetItem ? targetItem->url() : WTF::String { }, "' (0x"_s, hex(reinterpret_cast<uintptr_t>(targetItem.get())), ')');
}

#endif


unsigned Navigation::processActivityGroupSizeForTesting() const
{
    if (!std::holds_alternative<Ref<WebKit::ProcessActivityGroup>>(m_clientNavigationActivity))
        return 0;

    return std::get<Ref<WebKit::ProcessActivityGroup>>(m_clientNavigationActivity)->processActivityGroupSizeForTesting();
}

} // namespace API
