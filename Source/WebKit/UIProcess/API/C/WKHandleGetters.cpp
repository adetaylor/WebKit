/*
 * Copyright (C) 2010-2025 Apple Inc. All rights reserved.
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

#include "APIFrameInfo.h"
#include "APIPageConfiguration.h"
#include "APIWebsitePolicies.h"
#include "AuthenticationChallengeProxy.h"
#include "AuthenticationDecisionListener.h"
#include "DownloadProxy.h"
#include "WKAPICast.h"
#include "WKAuthenticationChallenge.h"
#include "WKBackForwardListRef.h"
#include "WKContext.h"
#include "WKDownloadRef.h"
#include "WKFrame.h"
#include "WKFrameInfoRef.h"
#include "WKInspector.h"
#include "WKKeyValueStorageManager.h"
#include "WKNotification.h"
#include "WKNotificationManager.h"
#include "WKPageConfigurationRef.h"
#include "WKPageGroup.h"
#include "WKTestingSupport.h"
#include "WKWebsiteDataStoreRef.h"
#include "WKWebsitePolicies.h"
#include "WebBackForwardList.h"
#include "WebCredential.h"
#include "WebFrameProxy.h"
#include "WebGeolocationManagerProxy.h"
#include "WebInspectorUIProxy.h"
#include "WebNotification.h"
#include "WebNotificationManagerProxy.h"
#include "WebPageProxy.h"
#include "WebProcessPool.h"
#include "WebProtectionSpace.h"
#include "WebURLSchemeTask.h"
#include "WebUserContentControllerProxy.h"
#include "WebsiteDataStore.h"

// FIXME: (rdar://TBD) These C API getters return a +0 handle of a type Swift imports as a shared reference. A Swift
// @c @implementation cannot return one: the compiler refuses a foreign reference return without SWIFT_RETURNS_RETAINED,
// and nothing makes it +0. Move them to Swift once it can.

WKBackForwardListItemRef WKBackForwardListGetCurrentItem(WKBackForwardListRef listRef)
{
    RefPtr currentItem = protect(WebKit::toImpl(listRef))->currentItem();
    return WebKit::toAPI(currentItem.get());
}

WKBackForwardListItemRef WKBackForwardListGetBackItem(WKBackForwardListRef listRef)
{
    return WebKit::toAPI(protect(WebKit::toImpl(listRef))->backItem().get());
}

WKBackForwardListItemRef WKBackForwardListGetForwardItem(WKBackForwardListRef listRef)
{
    return WebKit::toAPI(protect(WebKit::toImpl(listRef))->forwardItem().get());
}

WKBackForwardListItemRef WKBackForwardListGetItemAtIndex(WKBackForwardListRef listRef, int index)
{
    return WebKit::toAPI(protect(WebKit::toImpl(listRef))->itemAtDeltaFromCurrentIndex(index).get());
}

WKAuthenticationDecisionListenerRef WKAuthenticationChallengeGetDecisionListener(WKAuthenticationChallengeRef challenge)
{
    return WebKit::toAPI(&WebKit::toImpl(challenge)->listener());
}

#if !PLATFORM(IOS_FAMILY)
WKPageRef WKInspectorGetPage(WKInspectorRef inspectorRef)
{
    return WebKit::toAPI(protect(WebKit::toImpl(inspectorRef)->inspectedPage()).get());
}
#endif

WKPreferencesRef WKPageGroupGetPreferences(WKPageGroupRef)
{
    return nullptr;
}

WKStringRef WKKeyValueStorageManagerGetOriginKey()
{
    return nullptr;
}

WKStringRef WKKeyValueStorageManagerGetCreationTimeKey()
{
    return nullptr;
}

WKStringRef WKKeyValueStorageManagerGetModificationTimeKey()
{
    return nullptr;
}

WKUserContentControllerRef WKPageGroupGetUserContentController(WKPageGroupRef)
{
    return nullptr;
}

WKProtectionSpaceRef WKAuthenticationChallengeGetProtectionSpace(WKAuthenticationChallengeRef challenge)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(challenge))->protectionSpace()).get());
}

WKCredentialRef WKAuthenticationChallengeGetProposedCredential(WKAuthenticationChallengeRef challenge)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(challenge))->proposedCredential()).get());
}

WKPageRef WKFrameGetPage(WKFrameRef frameRef)
{
    return WebKit::toAPI(protect(WebKit::toImpl(frameRef)->page()).get());
}

WKPageRef WKFrameInfoGetPage(WKFrameInfoRef frameInfo)
{
    return WebKit::toAPI(RefPtr { protect(WebKit::toImpl(frameInfo))->page() }.get());
}

WKPageRef WKDownloadGetOriginatingPage(WKDownloadRef download)
{
    RefPtr originatingPage = WebKit::toImpl(download)->originatingPage();
    return WebKit::toAPI(originatingPage.get());
}

WKWebsiteDataStoreRef WKWebsitePoliciesGetDataStore(WKWebsitePoliciesRef websitePolicies)
{
    return WebKit::toAPI(protect(WebKit::toImpl(websitePolicies)->websiteDataStore()).get());
}

WKSecurityOriginRef WKNotificationGetSecurityOrigin(WKNotificationRef notification)
{
    return WebKit::toAPI(protect(WebKit::toImpl(notification)->origin()).get());
}

WKNotificationManagerRef WKNotificationManagerGetSharedServiceWorkerNotificationManager()
{
    return WebKit::toAPI(&WebKit::WebNotificationManagerProxy::serviceWorkerManagerSingleton());
}

WKContextRef WKPageConfigurationGetContext(WKPageConfigurationRef configuration)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(configuration))->processPool()).get());
}

WKUserContentControllerRef WKPageConfigurationGetUserContentController(WKPageConfigurationRef configuration)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(configuration))->userContentController()).get());
}

WKPreferencesRef WKPageConfigurationGetPreferences(WKPageConfigurationRef configuration)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(configuration))->preferences()).get());
}

WKWebsiteDataStoreRef WKPageConfigurationGetWebsiteDataStore(WKPageConfigurationRef configuration)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(configuration))->websiteDataStore()).get());
}

WKWebsitePoliciesRef WKPageConfigurationGetDefaultWebsitePolicies(WKPageConfigurationRef configuration)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(configuration))->defaultWebsitePolicies()).get());
}

WKWebsiteDataStoreRef WKContextGetWebsiteDataStore(WKContextRef)
{
    return WKWebsiteDataStoreGetDefaultDataStore();
}

WKGeolocationManagerRef WKContextGetGeolocationManager(WKContextRef contextRef)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(contextRef))->supplement<WebKit::WebGeolocationManagerProxy>()).get());
}

WKKeyValueStorageManagerRef WKContextGetKeyValueStorageManager(WKContextRef)
{
    return reinterpret_cast<WKKeyValueStorageManagerRef>(WKWebsiteDataStoreGetDefaultDataStore());
}

WKNotificationManagerRef WKContextGetNotificationManager(WKContextRef contextRef)
{
    return WebKit::toAPI(protect(protect(WebKit::toImpl(contextRef))->supplement<WebKit::WebNotificationManagerProxy>()).get());
}

WKResourceCacheManagerRef WKContextGetResourceCacheManager(WKContextRef)
{
    return reinterpret_cast<WKResourceCacheManagerRef>(WKWebsiteDataStoreGetDefaultDataStore());
}

namespace WebKit {

size_t webURLSchemeTaskInstanceCountForSwift()
{
    return WebURLSchemeTask::instanceCount();
}

}
