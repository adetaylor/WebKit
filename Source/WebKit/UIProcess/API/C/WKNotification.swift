// Copyright (C) 2011-2025 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

import WebKit_Internal
import wtf

// WKNotificationGetSecurityOrigin is in WKHandleGetters.cpp: it returns a security origin handle at +0.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebNotification.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyTitle(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).notificationTitle)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyBody(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).notificationBody)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyIconURL(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).notificationIconURL)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyTag(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).notificationTag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyLang(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).langForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyDir(_ notification: WKNotificationRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNotification(notification!).dirStringForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationGetID(_ notification: WKNotificationRef?) -> UInt64 {
    WebKit.toImplCheckedNotification(notification!).identifierForSwift()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyDataStoreIdentifier(_ notification: WKNotificationRef?) -> WKStringRef? {
    let impl = WebKit.toImplCheckedNotification(notification!)
    return impl.hasDataStoreIdentifierForSwift() ? WebKit.toCopiedAPI(impl.dataStoreIdentifierStringForSwift()) : nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationCopyCoreIDForTesting(_ notification: WKNotificationRef?) -> WKDataRef? {
    WebKit.toLeakedAPIHandle(consuming: WebKit.toImplCheckedNotification(notification!).coreNotificationIDDataForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationGetIsPersistent(_ notification: WKNotificationRef?) -> Bool {
    WebKit.toImplCheckedNotification(notification!).isPersistentNotification()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationGetAlert(_ notification: WKNotificationRef?) -> WKNotificationAlert {
    let impl = WebKit.toImplCheckedNotification(notification!)
    if !impl.hasSilentForSwift() {
        return WKNotificationAlert(kWKNotificationAlertDefault)
    }
    return WKNotificationAlert(impl.silentForSwift() ? kWKNotificationAlertSilent : kWKNotificationAlertEnabled)
}
