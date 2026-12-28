/*
 * Copyright (C) 2010-2017 Apple Inc. All rights reserved.
 * Portions Copyright (c) 2010 Motorola Mobility, Inc. All rights reserved.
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

#ifndef WKAPICast_h
#define WKAPICast_h

#include "APIArray.h"
#include "APIData.h"
#include "APIDictionary.h"
#include "APIFeature.h"
#include "APIFrameHandle.h"
#include "APIFrameInfo.h"
#include "APIGeometry.h"
#include "APIHTTPCookieStore.h"
#include "APIHitTestResult.h"
#include "APIJSHandle.h"
#include "APIMessageListener.h"
#include "APINavigation.h"
#include "APINavigationAction.h"
#include "APINavigationData.h"
#include "APINavigationResponse.h"
#include "APIOpenPanelParameters.h"
#include "APIPageConfiguration.h"
#include "APIProcessPoolConfiguration.h"
#include "APIScriptMessage.h"
#include "APISessionState.h"
#include "APIUserContentURLPattern.h"
#include "APIUserScript.h"
#include "APIWebArchive.h"
#include "APIWebArchiveResource.h"
#include "APIWebsitePolicies.h"
#include "APIWindowFeatures.h"
#include "AuthenticationChallengeProxy.h"
#include "AuthenticationDecisionListener.h"
#include "CacheModel.h"
#include "DownloadProxy.h"
#include "GeolocationPermissionRequestProxy.h"
#include "InjectedBundleHitTestResultMediaType.h"
#include "MediaKeySystemPermissionRequest.h"
#include "NotificationPermissionRequest.h"
#include "ProcessTerminationReason.h"
#include "QueryPermissionResultCallback.h"
#include "UserMediaPermissionRequestProxy.h"
#include "WKBundleHitTestResult.h"
#include "WKContext.h"
#include "WKCookieManager.h"
#include "WKCredentialTypes.h"
#include "WKPage.h"
#include "WKPreferencesRef.h"
#include "WKPreferencesRefPrivate.h"
#include "WKProcessTerminationReason.h"
#include "WKProtectionSpaceTypes.h"
#include "WKResourceCacheManager.h"
#include "WKSharedAPICast.h"
#include "WebBackForwardList.h"
#include "WebBackForwardListItem.h"
#include "WebContextMenuItem.h"
#include "WebContextMenuListenerProxy.h"
#include "WebCredential.h"
#include "WebFormSubmissionListenerProxy.h"
#include "WebFramePolicyListenerProxy.h"
#include "WebGeolocationManagerProxy.h"
#include "WebGeolocationPosition.h"
#include "WebImage.h"
#include "WebInspectorUIProxy.h"
#include "WebNotification.h"
#include "WebNotificationManagerProxy.h"
#include "WebOpenPanelResultListenerProxy.h"
#include "WebPageProxy.h"
#include "WebPreferences.h"
#include "WebProcessPool.h"
#include "WebProtectionSpace.h"
#include "WebUserContentControllerProxy.h"
#include "WebsiteDataStore.h"
#include "WebsiteDataStoreConfiguration.h"
#if ENABLE(CONTENT_EXTENSIONS)
#include "APIContentRuleList.h"
#include "APIContentRuleListStore.h"
#endif
#include <WebCore/Credential.h>
#include <WebCore/FrameLoaderTypes.h>
#include <WebCore/HTTPCookieAcceptPolicy.h>
#include <WebCore/PluginData.h>
#include <WebCore/ProtectionSpace.h>
#include <WebCore/Settings.h>

namespace API {
class CaptionUserPreferencesTestingModeToken;
class ContentRuleList;
class ContentRuleListStore;
class Feature;
class FrameHandle;
class FrameInfo;
class HTTPCookieStore;
class HitTestResult;
class JSHandle;
class MessageListener;
class Navigation;
class NavigationAction;
class NavigationData;
class NavigationResponse;
class OpenPanelParameters;
class PageConfiguration;
class ProcessPoolConfiguration;
class ScriptMessage;
class SessionState;
class UserScript;
class WebsitePolicies;
class WindowFeatures;
}

// Reference-counted types for Swift. WK_SWIFT_HANDLES and their retain and release functions are in WKType.h.
#define WK_DECLARE_SHARED_HANDLE(Name, Opaque) struct SWIFT_SHARED_REFERENCE(WKRetain##Name, WKRelease##Name) Opaque;
WK_SWIFT_HANDLES(WK_DECLARE_SHARED_HANDLE)
#undef WK_DECLARE_SHARED_HANDLE

namespace WebKit {

class AuthenticationChallengeProxy;
class AuthenticationDecisionListener;
class DownloadProxy;
class GeolocationPermissionRequest;
class MediaKeySystemPermissionCallback;
class NotificationPermissionRequest;
class QueryPermissionResultCallback;
class UserMediaPermissionRequestProxy;
class WebBackForwardListWrapper;
class WebBackForwardListItem;
class WebColorPickerResultListenerProxy;
class WebContextMenuListenerProxy;
class WebCredential;
class WebFormSubmissionListenerProxy;
class WebFramePolicyListenerProxy;
class WebFrameProxy;
class WebGeolocationManagerProxy;
class WebGeolocationPosition;
class WebIconDatabase;
class WebInspectorUIProxy;
class WebNotification;
class WebNotificationManagerProxy;
class WebNotificationProvider;
class WebOpenPanelResultListenerProxy;
class WebPageGroup;
class WebPageProxy;
class WebPreferences;
class WebProcessPool;
class WebProtectionSpace;
class WebResourceLoadStatisticsManager;
class WebTextChecker;
class WebUserContentControllerProxy;
class WebsiteDataStore;
class WebsiteDataStoreConfiguration;

WK_ADD_API_MAPPING(WKAuthenticationChallengeRef, AuthenticationChallengeProxy)
WK_ADD_API_MAPPING(WKAuthenticationDecisionListenerRef, AuthenticationDecisionListener)
WK_ADD_API_MAPPING(WKBackForwardListItemRef, WebBackForwardListItem)
WK_ADD_API_MAPPING(WKBackForwardListRef, WebBackForwardListWrapper)
WK_ADD_API_MAPPING(WKBundleHitTestResultMediaType, BundleHitTestResultMediaType)
WK_ADD_API_MAPPING(WKCaptionUserPreferencesTestingModeTokenRef, API::CaptionUserPreferencesTestingModeToken)
WK_ADD_API_MAPPING(WKColorPickerResultListenerRef, WebColorPickerResultListenerProxy)
WK_ADD_API_MAPPING(WKContextRef, WebProcessPool)
WK_ADD_API_MAPPING(WKContextConfigurationRef, API::ProcessPoolConfiguration)
WK_ADD_API_MAPPING(WKContextMenuListenerRef, WebContextMenuListenerProxy)
WK_ADD_API_MAPPING(WKCredentialRef, WebCredential)
WK_ADD_API_MAPPING(WKDownloadRef, DownloadProxy)
WK_ADD_API_MAPPING(WKFeatureRef, API::Feature)
WK_ADD_API_MAPPING(WKFormSubmissionListenerRef, WebFormSubmissionListenerProxy)
WK_ADD_API_MAPPING(WKFramePolicyListenerRef, WebFramePolicyListenerProxy)
WK_ADD_API_MAPPING(WKFrameHandleRef, API::FrameHandle)
WK_ADD_API_MAPPING(WKFrameInfoRef, API::FrameInfo)
WK_ADD_API_MAPPING(WKFrameRef, WebFrameProxy)
WK_ADD_API_MAPPING(WKGeolocationManagerRef, WebGeolocationManagerProxy)
WK_ADD_API_MAPPING(WKGeolocationPermissionRequestRef, GeolocationPermissionRequest)
WK_ADD_API_MAPPING(WKGeolocationPositionRef, WebGeolocationPosition)
WK_ADD_API_MAPPING(WKHTTPCookieStoreRef, API::HTTPCookieStore)
WK_ADD_API_MAPPING(WKHitTestResultRef, API::HitTestResult)
WK_ADD_API_MAPPING(WKIconDatabaseRef, WebIconDatabase)
WK_ADD_API_MAPPING(WKInspectorRef, WebInspectorUIProxy)
WK_ADD_API_MAPPING(WKJSHandleRef, API::JSHandle);
WK_ADD_API_MAPPING(WKMediaKeySystemPermissionCallbackRef, MediaKeySystemPermissionCallback)
WK_ADD_API_MAPPING(WKQueryPermissionResultCallbackRef, QueryPermissionResultCallback)
WK_ADD_API_MAPPING(WKMessageListenerRef, API::MessageListener)
WK_ADD_API_MAPPING(WKNavigationActionRef, API::NavigationAction)
WK_ADD_API_MAPPING(WKNavigationDataRef, API::NavigationData)
WK_ADD_API_MAPPING(WKNavigationRef, API::Navigation)
WK_ADD_API_MAPPING(WKNavigationResponseRef, API::NavigationResponse)
WK_ADD_API_MAPPING(WKNotificationManagerRef, WebNotificationManagerProxy)
WK_ADD_API_MAPPING(WKNotificationPermissionRequestRef, NotificationPermissionRequest)
WK_ADD_API_MAPPING(WKNotificationProviderRef, WebNotificationProvider)
WK_ADD_API_MAPPING(WKNotificationRef, WebNotification)
WK_ADD_API_MAPPING(WKOpenPanelParametersRef, API::OpenPanelParameters)
WK_ADD_API_MAPPING(WKOpenPanelResultListenerRef, WebOpenPanelResultListenerProxy)
WK_ADD_API_MAPPING(WKPageGroupRef, WebPageGroup)
WK_ADD_API_MAPPING(WKPageConfigurationRef, API::PageConfiguration)
WK_ADD_API_MAPPING(WKPageRef, WebPageProxy)
WK_ADD_API_MAPPING(WKPreferencesRef, WebPreferences)
WK_ADD_API_MAPPING(WKProtectionSpaceRef, WebProtectionSpace)
WK_ADD_API_MAPPING(WKResourceLoadStatisticsManagerRef, WebResourceLoadStatisticsManager)
WK_ADD_API_MAPPING(WKScriptMessageRef, API::ScriptMessage)
WK_ADD_API_MAPPING(WKSessionStateRef, API::SessionState)
WK_ADD_API_MAPPING(WKTextCheckerRef, WebTextChecker)
WK_ADD_API_MAPPING(WKUserContentControllerRef, WebUserContentControllerProxy)
WK_ADD_API_MAPPING(WKUserContentExtensionStoreRef, API::ContentRuleListStore)
WK_ADD_API_MAPPING(WKUserContentFilterRef, API::ContentRuleList)
WK_ADD_API_MAPPING(WKUserMediaPermissionRequestRef, UserMediaPermissionRequestProxy)
WK_ADD_API_MAPPING(WKUserScriptRef, API::UserScript)
WK_ADD_API_MAPPING(WKWebsiteDataStoreRef, WebKit::WebsiteDataStore)
WK_ADD_API_MAPPING(WKWebsiteDataStoreConfigurationRef, WebKit::WebsiteDataStoreConfiguration)
WK_ADD_API_MAPPING(WKWebsitePoliciesRef, API::WebsitePolicies)
WK_ADD_API_MAPPING(WKWindowFeaturesRef, API::WindowFeatures)

/* Enum conversions */

inline BundleHitTestResultMediaType toBundleHitTestResultMediaType(WKBundleHitTestResultMediaType wkMediaType)
{
    switch (wkMediaType) {
    case kWKBundleHitTestResultMediaTypeNone:
        return BundleHitTestResultMediaTypeNone;
    case kWKBundleHitTestResultMediaTypeAudio:
        return BundleHitTestResultMediaTypeAudio;
    case kWKBundleHitTestResultMediaTypeVideo:
        return BundleHitTestResultMediaTypeVideo;
    }
    
    ASSERT_NOT_REACHED();
    return BundleHitTestResultMediaTypeNone;
}
    
inline WKBundleHitTestResultMediaType toAPI(BundleHitTestResultMediaType mediaType)
{
    switch (mediaType) {
    case BundleHitTestResultMediaTypeNone:
        return kWKBundleHitTestResultMediaTypeNone;
    case BundleHitTestResultMediaTypeAudio:
        return kWKBundleHitTestResultMediaTypeAudio;
    case BundleHitTestResultMediaTypeVideo:
        return kWKBundleHitTestResultMediaTypeVideo;
    }
    
    ASSERT_NOT_REACHED();
    return kWKBundleHitTestResultMediaTypeNone;
}

inline CacheModel toCacheModel(WKCacheModel wkCacheModel)
{
    switch (wkCacheModel) {
    case kWKCacheModelDocumentViewer:
        return CacheModel::DocumentViewer;
    case kWKCacheModelDocumentBrowser:
        return CacheModel::DocumentBrowser;
    case kWKCacheModelPrimaryWebBrowser:
        return CacheModel::PrimaryWebBrowser;
    }

    ASSERT_NOT_REACHED();
    return CacheModel::DocumentViewer;
}

inline WKCacheModel toAPI(CacheModel cacheModel)
{
    switch (cacheModel) {
    case CacheModel::DocumentViewer:
        return kWKCacheModelDocumentViewer;
    case CacheModel::DocumentBrowser:
        return kWKCacheModelDocumentBrowser;
    case CacheModel::PrimaryWebBrowser:
        return kWKCacheModelPrimaryWebBrowser;
    }
    
    return kWKCacheModelDocumentViewer;
}

inline WKProcessTerminationReason toAPI(ProcessTerminationReason reason)
{
    switch (reason) {
    case ProcessTerminationReason::ExceededMemoryLimit:
        return kWKProcessTerminationReasonExceededMemoryLimit;
    case ProcessTerminationReason::ExceededCPULimit:
        return kWKProcessTerminationReasonExceededCPULimit;
    case ProcessTerminationReason::IdleExit:
    case ProcessTerminationReason::NavigationSwap:
        // We probably shouldn't bother coming up with a new C-API type for process-swapping.
        // "Requested by client" seems like the best match for existing types.
        [[fallthrough]];
    case ProcessTerminationReason::RequestedByClient:
        return kWKProcessTerminationReasonRequestedByClient;
    case ProcessTerminationReason::ExceededProcessCountLimit:
    case ProcessTerminationReason::Unresponsive:
    case ProcessTerminationReason::RequestedByNetworkProcess:
    case ProcessTerminationReason::RequestedByGPUProcess:
    case ProcessTerminationReason::RequestedByModelProcess:
    case ProcessTerminationReason::Crash:
    case ProcessTerminationReason::GPUProcessCrashedTooManyTimes:
    case ProcessTerminationReason::ModelProcessCrashedTooManyTimes:
    case ProcessTerminationReason::NonMainFrameWebContentProcessCrash:
        return kWKProcessTerminationReasonCrash;
    }

    return kWKProcessTerminationReasonCrash;
}

inline WKEditableLinkBehavior toAPI(WebCore::EditableLinkBehavior behavior)
{
    switch (behavior) {
    case WebCore::EditableLinkBehavior::Default:
        return kWKEditableLinkBehaviorDefault;
    case WebCore::EditableLinkBehavior::AlwaysLive:
        return kWKEditableLinkBehaviorAlwaysLive;
    case WebCore::EditableLinkBehavior::OnlyLiveWithShiftKey:
        return kWKEditableLinkBehaviorOnlyLiveWithShiftKey;
    case WebCore::EditableLinkBehavior::LiveWhenNotFocused:
        return kWKEditableLinkBehaviorLiveWhenNotFocused;
    case WebCore::EditableLinkBehavior::NeverLive:
        return kWKEditableLinkBehaviorNeverLive;
    }
    
    ASSERT_NOT_REACHED();
    return kWKEditableLinkBehaviorNeverLive;
}

inline WebCore::EditableLinkBehavior toEditableLinkBehavior(WKEditableLinkBehavior wkBehavior)
{
    switch (wkBehavior) {
    case kWKEditableLinkBehaviorDefault:
        return WebCore::EditableLinkBehavior::Default;
    case kWKEditableLinkBehaviorAlwaysLive:
        return WebCore::EditableLinkBehavior::AlwaysLive;
    case kWKEditableLinkBehaviorOnlyLiveWithShiftKey:
        return WebCore::EditableLinkBehavior::OnlyLiveWithShiftKey;
    case kWKEditableLinkBehaviorLiveWhenNotFocused:
        return WebCore::EditableLinkBehavior::LiveWhenNotFocused;
    case kWKEditableLinkBehaviorNeverLive:
        return WebCore::EditableLinkBehavior::NeverLive;
    }
    
    ASSERT_NOT_REACHED();
    return WebCore::EditableLinkBehavior::NeverLive;
}
    
inline WKProtectionSpaceServerType toAPI(WebCore::ProtectionSpace::ServerType type)
{
    switch (type) {
    case WebCore::ProtectionSpace::ServerType::HTTP:
        return kWKProtectionSpaceServerTypeHTTP;
    case WebCore::ProtectionSpace::ServerType::HTTPS:
        return kWKProtectionSpaceServerTypeHTTPS;
    case WebCore::ProtectionSpace::ServerType::FTP:
        return kWKProtectionSpaceServerTypeFTP;
    case WebCore::ProtectionSpace::ServerType::FTPS:
        return kWKProtectionSpaceServerTypeFTPS;
    case WebCore::ProtectionSpace::ServerType::ProxyHTTP:
        return kWKProtectionSpaceProxyTypeHTTP;
    case WebCore::ProtectionSpace::ServerType::ProxyHTTPS:
        return kWKProtectionSpaceProxyTypeHTTPS;
    case WebCore::ProtectionSpace::ServerType::ProxyFTP:
        return kWKProtectionSpaceProxyTypeFTP;
    case WebCore::ProtectionSpace::ServerType::ProxySOCKS:
        return kWKProtectionSpaceProxyTypeSOCKS;
    }
    return kWKProtectionSpaceServerTypeHTTP;
}

inline WKProtectionSpaceAuthenticationScheme toAPI(WebCore::ProtectionSpace::AuthenticationScheme type)
{
    switch (type) {
    case WebCore::ProtectionSpace::AuthenticationScheme::Default:
        return kWKProtectionSpaceAuthenticationSchemeDefault;
    case WebCore::ProtectionSpace::AuthenticationScheme::HTTPBasic:
        return kWKProtectionSpaceAuthenticationSchemeHTTPBasic;
    case WebCore::ProtectionSpace::AuthenticationScheme::HTTPDigest:
        return kWKProtectionSpaceAuthenticationSchemeHTTPDigest;
    case WebCore::ProtectionSpace::AuthenticationScheme::HTMLForm:
        return kWKProtectionSpaceAuthenticationSchemeHTMLForm;
    case WebCore::ProtectionSpace::AuthenticationScheme::NTLM:
        return kWKProtectionSpaceAuthenticationSchemeNTLM;
    case WebCore::ProtectionSpace::AuthenticationScheme::Negotiate:
        return kWKProtectionSpaceAuthenticationSchemeNegotiate;
    case WebCore::ProtectionSpace::AuthenticationScheme::ClientCertificateRequested:
        return kWKProtectionSpaceAuthenticationSchemeClientCertificateRequested;
    case WebCore::ProtectionSpace::AuthenticationScheme::ServerTrustEvaluationRequested:
        return kWKProtectionSpaceAuthenticationSchemeServerTrustEvaluationRequested;
    case WebCore::ProtectionSpace::AuthenticationScheme::OAuth:
        return kWKProtectionSpaceAuthenticationSchemeOAuth;
    default:
        return kWKProtectionSpaceAuthenticationSchemeUnknown;
    }
}

inline WebCore::CredentialPersistence toCredentialPersistence(WKCredentialPersistence type)
{
    switch (type) {
    case kWKCredentialPersistenceNone:
        return WebCore::CredentialPersistence::None;
    case kWKCredentialPersistenceForSession:
        return WebCore::CredentialPersistence::ForSession;
    case kWKCredentialPersistencePermanent:
        return WebCore::CredentialPersistence::Permanent;
    default:
        return WebCore::CredentialPersistence::None;
    }
}

inline WebCore::HTTPCookieAcceptPolicy toHTTPCookieAcceptPolicy(WKHTTPCookieAcceptPolicy policy)
{
    switch (policy) {
    case kWKHTTPCookieAcceptPolicyAlways:
        return WebCore::HTTPCookieAcceptPolicy::AlwaysAccept;
    case kWKHTTPCookieAcceptPolicyNever:
        return WebCore::HTTPCookieAcceptPolicy::Never;
    case kWKHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain:
        return WebCore::HTTPCookieAcceptPolicy::OnlyFromMainDocumentDomain;
    case kWKHTTPCookieAcceptPolicyExclusivelyFromMainDocumentDomain:
        return WebCore::HTTPCookieAcceptPolicy::ExclusivelyFromMainDocumentDomain;
    }

    ASSERT_NOT_REACHED();
    return WebCore::HTTPCookieAcceptPolicy::AlwaysAccept;
}

inline WKHTTPCookieAcceptPolicy toAPI(WebCore::HTTPCookieAcceptPolicy policy)
{
    switch (policy) {
    case WebCore::HTTPCookieAcceptPolicy::AlwaysAccept:
        return kWKHTTPCookieAcceptPolicyAlways;
    case WebCore::HTTPCookieAcceptPolicy::Never:
        return kWKHTTPCookieAcceptPolicyNever;
    case WebCore::HTTPCookieAcceptPolicy::OnlyFromMainDocumentDomain:
        return kWKHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
    case WebCore::HTTPCookieAcceptPolicy::ExclusivelyFromMainDocumentDomain:
        return kWKHTTPCookieAcceptPolicyExclusivelyFromMainDocumentDomain;
    }

    ASSERT_NOT_REACHED();
    return kWKHTTPCookieAcceptPolicyAlways;
}

inline WebCore::StorageBlockingPolicy toStorageBlockingPolicy(WKStorageBlockingPolicy policy)
{
    switch (policy) {
    case kWKAllowAllStorage:
        return WebCore::StorageBlockingPolicy::AllowAll;
    case kWKBlockThirdPartyStorage:
        return WebCore::StorageBlockingPolicy::BlockThirdParty;
    case kWKBlockAllStorage:
        return WebCore::StorageBlockingPolicy::BlockAll;
    }

    ASSERT_NOT_REACHED();
    return WebCore::StorageBlockingPolicy::AllowAll;
}

inline WKStorageBlockingPolicy toAPI(WebCore::StorageBlockingPolicy policy)
{
    switch (policy) {
    case WebCore::StorageBlockingPolicy::AllowAll:
        return kWKAllowAllStorage;
    case WebCore::StorageBlockingPolicy::BlockThirdParty:
        return kWKBlockThirdPartyStorage;
    case WebCore::StorageBlockingPolicy::BlockAll:
        return kWKBlockAllStorage;
    }

    ASSERT_NOT_REACHED();
    return kWKAllowAllStorage;
}

// Typed forms of toImpl and toAPI for Swift. The handle is never null.
// FIXME: Swift cannot call toImpl with its defaulted template parameter or import toAPI.
inline WebsiteDataStore& toWebsiteDataStore(WKWebsiteDataStoreRef WTF_NONNULL ref)
{
    return *toImpl<WKWebsiteDataStoreRef, WebsiteDataStore>(ref);
}

inline WebsiteDataStoreConfiguration& toWebsiteDataStoreConfiguration(WKWebsiteDataStoreConfigurationRef WTF_NONNULL ref)
{
    return *toImpl<WKWebsiteDataStoreConfigurationRef, WebsiteDataStoreConfiguration>(ref);
}

SWIFT_RETURNS_UNRETAINED inline WKWebsiteDataStoreRef WTF_NONNULL toWebsiteDataStoreHandle(WebsiteDataStore& store)
{
    return toAPI<WebsiteDataStore, WKWebsiteDataStoreRef>(&store);
}

SWIFT_RETURNS_UNRETAINED inline WKWebsiteDataStoreConfigurationRef WTF_NONNULL toWebsiteDataStoreConfigurationHandle(WebsiteDataStoreConfiguration& configuration)
{
    return toAPI<WebsiteDataStoreConfiguration, WKWebsiteDataStoreConfigurationRef>(&configuration);
}

// One toImplChecked<Name> per C handle type, which Swift calls to reach the object, an overloaded toAPIHandle, which it
// calls to hand one back, and toLeakedAPIHandle, for a C entry that returns a new object (WKFrameCreateFrameHandle,
// WKUserContentControllerCopyUserScripts) as +1. They are separate functions because every WK*Ref imports as an OpaquePointer, so an overload
// on the ref would be ambiguous. toImplChecked traps on a null ref and, through toImpl's downcast, on one of another type, as
// every C entry's toImpl does, so a class with no TypeCastTraits (WebIconDatabase, WebPageGroup, WebNotificationProvider,
// API::CaptionUserPreferencesTestingModeToken: their entries are stubs) has none. The toAPIHandle handle is +0; toLeakedAPIHandle retains the object, or takes a Ref
// the entry has just made, and returns its handle.
#define WK_DEFINE_SWIFT_CASTS(Name, RefType, ImplType) \
    inline ImplType& toImplChecked##Name(RefType WTF_NONNULL ref) \
    { \
        auto* impl = toImpl<RefType, ImplType>(ref); \
        RELEASE_ASSERT(impl); \
        return *impl; \
    } \
    SWIFT_RETURNS_UNRETAINED inline RefType WTF_NONNULL toAPIHandle(ImplType& impl) \
    { \
        return toAPI<ImplType, RefType>(&impl); \
    } \
    inline RefType toLeakedAPIHandle(ImplType& impl) WK_SWIFT_RETURNS_RETAINED \
    { \
        impl.ref(); \
        return toAPI<ImplType, RefType>(&impl); \
    } \
    inline RefType toLeakedAPIHandle(Ref<ImplType>&& impl) WK_SWIFT_RETURNS_RETAINED \
    { \
        return toAPI<ImplType, RefType>(&impl.leakRef()); \
    }

WK_DEFINE_SWIFT_CASTS(AuthenticationChallenge, WKAuthenticationChallengeRef, AuthenticationChallengeProxy)
WK_DEFINE_SWIFT_CASTS(AuthenticationDecisionListener, WKAuthenticationDecisionListenerRef, AuthenticationDecisionListener)
WK_DEFINE_SWIFT_CASTS(BackForwardListItem, WKBackForwardListItemRef, WebBackForwardListItem)
WK_DEFINE_SWIFT_CASTS(BackForwardList, WKBackForwardListRef, WebBackForwardListWrapper)
WK_DEFINE_SWIFT_CASTS(Context, WKContextRef, WebProcessPool)
WK_DEFINE_SWIFT_CASTS(ContextConfiguration, WKContextConfigurationRef, API::ProcessPoolConfiguration)
WK_DEFINE_SWIFT_CASTS(ContextMenuListener, WKContextMenuListenerRef, WebContextMenuListenerProxy)
WK_DEFINE_SWIFT_CASTS(Credential, WKCredentialRef, WebCredential)
WK_DEFINE_SWIFT_CASTS(Download, WKDownloadRef, DownloadProxy)
WK_DEFINE_SWIFT_CASTS(Feature, WKFeatureRef, API::Feature)
WK_DEFINE_SWIFT_CASTS(FormSubmissionListener, WKFormSubmissionListenerRef, WebFormSubmissionListenerProxy)
WK_DEFINE_SWIFT_CASTS(FramePolicyListener, WKFramePolicyListenerRef, WebFramePolicyListenerProxy)
WK_DEFINE_SWIFT_CASTS(FrameHandle, WKFrameHandleRef, API::FrameHandle)
WK_DEFINE_SWIFT_CASTS(FrameInfo, WKFrameInfoRef, API::FrameInfo)
WK_DEFINE_SWIFT_CASTS(Frame, WKFrameRef, WebFrameProxy)
WK_DEFINE_SWIFT_CASTS(GeolocationManager, WKGeolocationManagerRef, WebGeolocationManagerProxy)
WK_DEFINE_SWIFT_CASTS(GeolocationPermissionRequest, WKGeolocationPermissionRequestRef, GeolocationPermissionRequest)
WK_DEFINE_SWIFT_CASTS(GeolocationPosition, WKGeolocationPositionRef, WebGeolocationPosition)
WK_DEFINE_SWIFT_CASTS(HTTPCookieStore, WKHTTPCookieStoreRef, API::HTTPCookieStore)
WK_DEFINE_SWIFT_CASTS(HitTestResult, WKHitTestResultRef, API::HitTestResult)
WK_DEFINE_SWIFT_CASTS(Inspector, WKInspectorRef, WebInspectorUIProxy)
WK_DEFINE_SWIFT_CASTS(JSHandle, WKJSHandleRef, API::JSHandle)
WK_DEFINE_SWIFT_CASTS(MediaKeySystemPermissionCallback, WKMediaKeySystemPermissionCallbackRef, MediaKeySystemPermissionCallback)
WK_DEFINE_SWIFT_CASTS(QueryPermissionResultCallback, WKQueryPermissionResultCallbackRef, QueryPermissionResultCallback)
WK_DEFINE_SWIFT_CASTS(MessageListener, WKMessageListenerRef, API::MessageListener)
WK_DEFINE_SWIFT_CASTS(NavigationAction, WKNavigationActionRef, API::NavigationAction)
WK_DEFINE_SWIFT_CASTS(NavigationData, WKNavigationDataRef, API::NavigationData)
WK_DEFINE_SWIFT_CASTS(Navigation, WKNavigationRef, API::Navigation)
WK_DEFINE_SWIFT_CASTS(NavigationResponse, WKNavigationResponseRef, API::NavigationResponse)
WK_DEFINE_SWIFT_CASTS(NotificationManager, WKNotificationManagerRef, WebNotificationManagerProxy)
WK_DEFINE_SWIFT_CASTS(NotificationPermissionRequest, WKNotificationPermissionRequestRef, NotificationPermissionRequest)
WK_DEFINE_SWIFT_CASTS(Notification, WKNotificationRef, WebNotification)
WK_DEFINE_SWIFT_CASTS(OpenPanelParameters, WKOpenPanelParametersRef, API::OpenPanelParameters)
WK_DEFINE_SWIFT_CASTS(OpenPanelResultListener, WKOpenPanelResultListenerRef, WebOpenPanelResultListenerProxy)
WK_DEFINE_SWIFT_CASTS(PageConfiguration, WKPageConfigurationRef, API::PageConfiguration)
WK_DEFINE_SWIFT_CASTS(Page, WKPageRef, WebPageProxy)
WK_DEFINE_SWIFT_CASTS(Preferences, WKPreferencesRef, WebPreferences)
WK_DEFINE_SWIFT_CASTS(ProtectionSpace, WKProtectionSpaceRef, WebProtectionSpace)
WK_DEFINE_SWIFT_CASTS(ScriptMessage, WKScriptMessageRef, API::ScriptMessage)
WK_DEFINE_SWIFT_CASTS(SessionState, WKSessionStateRef, API::SessionState)
WK_DEFINE_SWIFT_CASTS(UserContentController, WKUserContentControllerRef, WebUserContentControllerProxy)
#if ENABLE(CONTENT_EXTENSIONS)
WK_DEFINE_SWIFT_CASTS(UserContentExtensionStore, WKUserContentExtensionStoreRef, API::ContentRuleListStore)
WK_DEFINE_SWIFT_CASTS(UserContentFilter, WKUserContentFilterRef, API::ContentRuleList)
#endif
WK_DEFINE_SWIFT_CASTS(UserMediaPermissionRequest, WKUserMediaPermissionRequestRef, UserMediaPermissionRequestProxy)
WK_DEFINE_SWIFT_CASTS(UserScript, WKUserScriptRef, API::UserScript)
WK_DEFINE_SWIFT_CASTS(WebsitePolicies, WKWebsitePoliciesRef, API::WebsitePolicies)
WK_DEFINE_SWIFT_CASTS(WindowFeatures, WKWindowFeaturesRef, API::WindowFeatures)

// The Shared handle types the UIProcess entries take and return.
WK_DEFINE_SWIFT_CASTS(Array, WKArrayRef, API::Array)
WK_DEFINE_SWIFT_CASTS(Data, WKDataRef, API::Data)
WK_DEFINE_SWIFT_CASTS(Dictionary, WKDictionaryRef, API::Dictionary)
WK_DEFINE_SWIFT_CASTS(SecurityOrigin, WKSecurityOriginRef, API::SecurityOrigin)
WK_DEFINE_SWIFT_CASTS(String, WKStringRef, API::String)
WK_DEFINE_SWIFT_CASTS(URLRequest, WKURLRequestRef, API::URLRequest)
WK_DEFINE_SWIFT_CASTS(URLResponse, WKURLResponseRef, API::URLResponse)
WK_DEFINE_SWIFT_CASTS(URL, WKURLRef, API::URL)
WK_DEFINE_SWIFT_CASTS(Boolean, WKBooleanRef, API::Boolean)
WK_DEFINE_SWIFT_CASTS(Double, WKDoubleRef, API::Double)
WK_DEFINE_SWIFT_CASTS(UInt64, WKUInt64Ref, API::UInt64)
WK_DEFINE_SWIFT_CASTS(Error, WKErrorRef, API::Error)
WK_DEFINE_SWIFT_CASTS(Image, WKImageRef, WebImage)
WK_DEFINE_SWIFT_CASTS(Point, WKPointRef, API::Point)
WK_DEFINE_SWIFT_CASTS(Rect, WKRectRef, API::Rect)
WK_DEFINE_SWIFT_CASTS(Size, WKSizeRef, API::Size)
WK_DEFINE_SWIFT_CASTS(UserContentURLPattern, WKUserContentURLPatternRef, API::UserContentURLPattern)
#if ENABLE(CONTEXT_MENUS)
WK_DEFINE_SWIFT_CASTS(ContextMenuItem, WKContextMenuItemRef, WebContextMenuItem)
#endif
#if PLATFORM(COCOA)
WK_DEFINE_SWIFT_CASTS(WebArchive, WKWebArchiveRef, API::WebArchive)
WK_DEFINE_SWIFT_CASTS(WebArchiveResource, WKWebArchiveResourceRef, API::WebArchiveResource)
#endif

#undef WK_DEFINE_SWIFT_CASTS

// FIXME: A defaulted pointer parameter makes WTF::URL's String constructor unsafe to call from Swift; remove this when it is safe.
inline URL toURL(WKStringRef WTF_NONNULL ref)
{
    return URL { toWTFString(ref) };
}

} // namespace WebKit

#if defined(BUILDING_GTK__)
#include "WKAPICastGtk.h"
#endif

#if defined(BUILDING_WPE__)
#include "WKAPICastWPE.h"
#endif

#if defined(WIN32) || defined(_WIN32)
#include "WKAPICastWin.h"
#endif

#if defined(__SCE__)
#include "WKAPICastPlayStation.h"
#endif

#endif // WKAPICast_h
