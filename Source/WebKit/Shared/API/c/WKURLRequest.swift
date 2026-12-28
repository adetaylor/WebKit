// Copyright (C) 2010, 2011 Apple Inc. All rights reserved.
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
public func WKURLRequestGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.URLRequest.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestCreateWithWKURL(_ url: WKURLRef?) -> WKURLRequestRef? {
    WebKit.toLeakedAPIHandle(consuming: API.URLRequest.createWithURLStringForSwift(WebKit.toImplCheckedURL(url!).stringForSwift()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestCopyURL(_ request: WKURLRequestRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedURLRequest(request!).urlForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestCopyFirstPartyForCookies(_ request: WKURLRequestRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedURLRequest(request!).firstPartyForCookiesForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestCopyHTTPMethod(_ request: WKURLRequestRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedURLRequest(request!).httpMethodForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestCopySettingHTTPBody(_ request: WKURLRequestRef?, _ body: WKDataRef?) -> WKURLRequestRef? {
    WebKit.toLeakedAPIHandle(
        consuming: WebKit.toImplCheckedURLRequest(request!).copySettingHTTPBodyForSwift(WebKit.toImplCheckedData(body!))
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLRequestSetDefaultTimeoutInterval(_ timeoutInterval: Double) {
    API.URLRequest.setDefaultTimeoutInterval(timeoutInterval)
}
