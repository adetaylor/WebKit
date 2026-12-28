// Copyright (C) 2010-2025 Apple Inc. All rights reserved.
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
public func WKProtectionSpaceGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebProtectionSpace.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceCopyHost(_ protectionSpaceRef: WKProtectionSpaceRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).hostForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceGetPort(_ protectionSpaceRef: WKProtectionSpaceRef?) -> Int32 {
    WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).port()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceCopyRealm(_ protectionSpaceRef: WKProtectionSpaceRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).realmForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceGetIsProxy(_ protectionSpaceRef: WKProtectionSpaceRef?) -> Bool {
    WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).isProxy()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceGetServerType(_ protectionSpaceRef: WKProtectionSpaceRef?) -> WKProtectionSpaceServerType {
    WebKit.toAPI(WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).serverType())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceGetReceivesCredentialSecurely(_ protectionSpaceRef: WKProtectionSpaceRef?) -> Bool {
    WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).receivesCredentialSecurely()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKProtectionSpaceGetAuthenticationScheme(_ protectionSpaceRef: WKProtectionSpaceRef?) -> WKProtectionSpaceAuthenticationScheme {
    WebKit.toAPI(WebKit.toImplCheckedProtectionSpace(protectionSpaceRef!).authenticationScheme())
}
