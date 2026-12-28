// Copyright (C) 2010 Apple Inc. All rights reserved.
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
public func WKUserContentURLPatternGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.UserContentURLPattern.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternCreate(_ pattern: WKStringRef?) -> WKUserContentURLPatternRef? {
    WebKit.toLeakedAPIHandle(consuming: API.UserContentURLPattern.create(WebKit.toImplCheckedString(pattern!).string()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternCopyHost(_ urlPattern: WKUserContentURLPatternRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedUserContentURLPattern(urlPattern!).hostForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternCopyScheme(_ urlPattern: WKUserContentURLPatternRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedUserContentURLPattern(urlPattern!).schemeForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternIsValid(_ urlPattern: WKUserContentURLPatternRef?) -> Bool {
    WebKit.toImplCheckedUserContentURLPattern(urlPattern!).isValid()
}

// A null URL ref gives the empty string, as toWTFString did.
// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternMatchesURL(_ urlPattern: WKUserContentURLPatternRef?, _ url: WKURLRef?) -> Bool {
    let pattern = WebKit.toImplCheckedUserContentURLPattern(urlPattern!)
    guard let url else {
        return pattern.matchesURL(WTF.String())
    }
    return pattern.matchesURL(WebKit.toImplCheckedURL(url).stringForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserContentURLPatternMatchesSubdomains(_ urlPattern: WKUserContentURLPatternRef?) -> Bool {
    WebKit.toImplCheckedUserContentURLPattern(urlPattern!).matchesSubdomains()
}
