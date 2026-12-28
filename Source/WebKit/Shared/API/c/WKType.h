/*
 * Copyright (C) 2010 Apple Inc. All rights reserved.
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

#ifndef WKType_h
#define WKType_h

#include <WebKit/WKBase.h>

// The function returns a +1 reference to its caller, which Swift takes ownership of.
#if defined(__has_attribute)
#if __has_attribute(swift_attr)
#define WK_SWIFT_RETURNS_RETAINED __attribute__((swift_attr("returns_retained")))
#endif
#endif
#ifndef WK_SWIFT_RETURNS_RETAINED
#define WK_SWIFT_RETURNS_RETAINED
#endif

#ifdef __cplusplus
extern "C" {
#endif

WK_EXPORT WKTypeID WKGetTypeID(WKTypeRef type);

WK_EXPORT WKTypeRef WKRetain(WKTypeRef type);
WK_EXPORT void WKRelease(WKTypeRef type);

#ifdef __cplusplus
}

// The handle types that Swift imports as shared references, as X(Name, Opaque) entries. WKAPICast.h declares the structs.
// FIXME: Swift does not accept WKRetain and WKRelease (const void*) as a shared reference's retain and release
// functions; remove these when it does.
#define WK_SWIFT_HANDLES(X) \
    X(WebsiteDataStore, OpaqueWKWebsiteDataStore) \
    X(WebsiteDataStoreConfiguration, OpaqueWKWebsiteDataConfigurationStore) \
    X(String, OpaqueWKString) \
    X(Array, OpaqueWKArray) \
    X(Data, OpaqueWKData) \
    X(URL, OpaqueWKURL) \
    X(Preferences, OpaqueWKPreferences) \
    X(PageConfiguration, OpaqueWKPageConfiguration) \
    X(FrameInfo, OpaqueWKFrameInfo) \
    X(AuthenticationChallenge, OpaqueWKAuthenticationChallenge) \
    X(AuthenticationDecisionListener, OpaqueWKAuthenticationDecisionListener) \
    X(BackForwardListItem, OpaqueWKBackForwardListItem) \
    X(BackForwardList, OpaqueWKBackForwardList) \
    X(Context, OpaqueWKContext) \
    X(ContextConfiguration, OpaqueWKContextConfiguration) \
    X(ContextMenuListener, OpaqueWKContextMenuListener) \
    X(Credential, OpaqueWKCredential) \
    X(Download, OpaqueWKDownload) \
    X(Feature, OpaqueWKExperimentalFeature) \
    X(FormSubmissionListener, OpaqueWKFormSubmissionListener) \
    X(FramePolicyListener, OpaqueWKFramePolicyListener) \
    X(FrameHandle, OpaqueWKFrameHandle) \
    X(Frame, OpaqueWKFrame) \
    X(GeolocationManager, OpaqueWKGeolocationManager) \
    X(GeolocationPermissionRequest, OpaqueWKGeolocationPermissionRequest) \
    X(GeolocationPosition, OpaqueWKGeolocationPosition) \
    X(HTTPCookieStore, OpaqueWKHTTPCookieStore) \
    X(HitTestResult, OpaqueWKHitTestResult) \
    X(Inspector, OpaqueWKInspector) \
    X(JSHandle, OpaqueWKJSHandle) \
    X(MediaKeySystemPermissionCallback, OpaqueWKMediaKeySystemPermissionCallback) \
    X(QueryPermissionResultCallback, OpaqueWKQueryPermissionResultCallback) \
    X(MessageListener, OpaqueWKMessageListener) \
    X(NavigationAction, OpaqueWKNavigationAction) \
    X(NavigationData, OpaqueWKNavigationData) \
    X(Navigation, OpaqueWKNavigation) \
    X(NavigationResponse, OpaqueWKNavigationResponse) \
    X(NotificationManager, OpaqueWKNotificationManager) \
    X(NotificationPermissionRequest, OpaqueWKNotificationPermissionRequest) \
    X(Notification, OpaqueWKNotification) \
    X(OpenPanelParameters, OpaqueWKOpenPanelParameters) \
    X(OpenPanelResultListener, OpaqueWKOpenPanelResultListener) \
    X(ProtectionSpace, OpaqueWKProtectionSpace) \
    X(ScriptMessage, OpaqueWKScriptMessage) \
    X(SessionState, OpaqueWKSessionState) \
    X(UserContentController, OpaqueWKUserContentController) \
    X(UserContentExtensionStore, OpaqueWKUserContentExtensionStore) \
    X(UserContentFilter, OpaqueWKUserContentFilter) \
    X(UserMediaPermissionRequest, OpaqueWKUserMediaPermissionRequest) \
    X(UserScript, OpaqueWKUserScript) \
    X(WebsitePolicies, OpaqueWKWebsitePolicies) \
    X(WindowFeatures, OpaqueWKWindowFeatures) \
    X(Dictionary, OpaqueWKDictionary) \
    X(SecurityOrigin, OpaqueWKSecurityOrigin) \
    X(URLRequest, OpaqueWKURLRequest) \
    X(URLResponse, OpaqueWKURLResponse) \
    X(Boolean, OpaqueWKBoolean) \
    X(Double, OpaqueWKDouble) \
    X(UInt64, OpaqueWKUInt64) \
    X(Error, OpaqueWKError) \
    X(Image, OpaqueWKImage) \
    X(Point, OpaqueWKPointRef) \
    X(Rect, OpaqueWKRectRef) \
    X(Size, OpaqueWKSizeRef) \
    X(UserContentURLPattern, OpaqueWKUserContentURLPattern) \
    X(ContextMenuItem, OpaqueWKContextMenuItem) \
    X(WebArchive, OpaqueWKWebArchive) \
    X(WebArchiveResource, OpaqueWKWebArchiveResource)
#if defined(__APPLE__) && !defined(BUILDING_GTK__) && !defined(BUILDING_WPE__)
// On Apple ports every handle is the Cocoa wrapper of its API::Object (API::Object::wrap and unwrap are the identity on
// the wrapper, and API::Object::ref and deref are objc_retain and objc_release of it), so the shims retain and release the
// handle directly, skipping the unwrap that WKRetain and WKRelease do. The asm labels name the runtime's functions
// without declaring them where an Objective-C++ file also includes <objc/objc-internal.h>.
extern "C" {
__attribute__((availability(swift, unavailable))) const void* wkSwiftObjCRetain(const void*) __asm__("_objc_retain");
__attribute__((availability(swift, unavailable))) void wkSwiftObjCRelease(const void*) __asm__("_objc_release");
}
#define WK_DEFINE_SWIFT_RETAIN_RELEASE(Name, Opaque) \
    struct Opaque; \
    __attribute__((swift_attr("unsafe"))) static inline void WKRetain##Name(const struct Opaque* handle) { wkSwiftObjCRetain(handle); } \
    __attribute__((swift_attr("unsafe"))) static inline void WKRelease##Name(const struct Opaque* handle) { wkSwiftObjCRelease(handle); }
#else
#define WK_DEFINE_SWIFT_RETAIN_RELEASE(Name, Opaque) \
    struct Opaque; \
    __attribute__((swift_attr("unsafe"))) static inline void WKRetain##Name(const struct Opaque* handle) { WKRetain(handle); } \
    __attribute__((swift_attr("unsafe"))) static inline void WKRelease##Name(const struct Opaque* handle) { WKRelease(handle); }
#endif
WK_SWIFT_HANDLES(WK_DEFINE_SWIFT_RETAIN_RELEASE)
#undef WK_DEFINE_SWIFT_RETAIN_RELEASE
#endif

#endif /* WKType_h */
