// Copyright (C) 2013-2025 Apple Inc. All rights reserved.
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

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebNotificationManagerProxy.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerProviderDidShowNotification(_ managerRef: WKNotificationManagerRef?, _ notificationID: UInt64) {
    WebKit.toImplCheckedNotificationManager(managerRef!)
        .providerDidShowNotification(
            WebKit.WebNotificationIdentifier(notificationID)
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerProviderDidClickNotification(_ managerRef: WKNotificationManagerRef?, _ notificationID: UInt64) {
    WebKit.toImplCheckedNotificationManager(managerRef!)
        .providerDidClickNotification(
            WebKit.WebNotificationIdentifier(notificationID)
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerProviderDidCloseNotifications(_ managerRef: WKNotificationManagerRef?, _ notificationIDs: WKArrayRef?) {
    WebKit.toImplCheckedNotificationManager(managerRef!)
        .providerDidCloseNotifications(
            notificationIDs.map { WebKit.toImplCheckedArray($0) }
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerProviderDidUpdateNotificationPolicy(
    _ managerRef: WKNotificationManagerRef?,
    _ origin: WKSecurityOriginRef?,
    _ allowed: Bool
) {
    WebKit.toImplCheckedNotificationManager(managerRef!)
        .providerDidUpdateNotificationPolicy(
            origin.map { WebKit.toImplCheckedSecurityOrigin($0) },
            allowed
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNotificationManagerProviderDidRemoveNotificationPolicies(_ managerRef: WKNotificationManagerRef?, _ origins: WKArrayRef?) {
    WebKit.toImplCheckedNotificationManager(managerRef!)
        .providerDidRemoveNotificationPolicies(
            origins.map { WebKit.toImplCheckedArray($0) }
        )
}
