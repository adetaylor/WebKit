/*
 * Copyright (C) 2010, 2011, 2012 Apple Inc. All rights reserved.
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

#include "APIClient.h"
#include "APILegacyContextHistoryClient.h"
#include "APINavigationData.h"
#include "WKAPICast.h"
#include "WKContext.h"
#include <tuple>
#include <wtf/text/WTFString.h>

namespace API {
template<> struct ClientTraits<WKContextHistoryClientBase> {
    typedef std::tuple<WKContextHistoryClientV0> Versions;
};
}

namespace WebKit {

// The history client that WKContextSetHistoryClient installs on a process pool. The overrides stay C++ because their const&
// parameters need unsafe in Swift.
class ContextHistoryClient final : public API::Client<WKContextHistoryClientBase>, public API::LegacyContextHistoryClient {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(ContextHistoryClient);
public:
    explicit ContextHistoryClient(const WKContextHistoryClientBase* client)
    {
        initialize(client);
    }

private:
    void didNavigateWithNavigationData(WebProcessPool& processPool, WebPageProxy& page, const WebNavigationDataStore& navigationDataStore, WebFrameProxy& frame) override
    {
        if (!m_client.didNavigateWithNavigationData)
            return;

        RefPtr<API::NavigationData> navigationData = API::NavigationData::create(navigationDataStore);
        m_client.didNavigateWithNavigationData(toAPI(&processPool), toAPI(&page), toAPI(navigationData.get()), toAPI(&frame), m_client.base.clientInfo);
    }

    void didPerformClientRedirect(WebProcessPool& processPool, WebPageProxy& page, const String& sourceURL, const String& destinationURL, WebFrameProxy& frame) override
    {
        if (!m_client.didPerformClientRedirect)
            return;

        m_client.didPerformClientRedirect(toAPI(&processPool), toAPI(&page), toURLRef(sourceURL), toURLRef(destinationURL), toAPI(&frame), m_client.base.clientInfo);
    }

    void didPerformServerRedirect(WebProcessPool& processPool, WebPageProxy& page, const String& sourceURL, const String& destinationURL, WebFrameProxy& frame) override
    {
        if (!m_client.didPerformServerRedirect)
            return;

        m_client.didPerformServerRedirect(toAPI(&processPool), toAPI(&page), toURLRef(sourceURL), toURLRef(destinationURL), toAPI(&frame), m_client.base.clientInfo);
    }

    void didUpdateHistoryTitle(WebProcessPool& processPool, WebPageProxy& page, const String& title, const String& url, WebFrameProxy& frame) override
    {
        if (!m_client.didUpdateHistoryTitle)
            return;

        m_client.didUpdateHistoryTitle(toAPI(&processPool), toAPI(&page), toAPI(title), toURLRef(url), toAPI(&frame), m_client.base.clientInfo);
    }

    void populateVisitedLinks(WebProcessPool& processPool) override
    {
        if (!m_client.populateVisitedLinks)
            return;

        m_client.populateVisitedLinks(toAPI(&processPool), m_client.base.clientInfo);
    }

    bool addsVisitedLinks() const override
    {
        return m_client.populateVisitedLinks;
    }
};

} // namespace WebKit
