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
public func WKNavigationDataGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.NavigationData.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNavigationDataCopyTitle(_ navigationDataRef: WKNavigationDataRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedNavigationData(navigationDataRef!).title())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNavigationDataCopyURL(_ navigationDataRef: WKNavigationDataRef?) -> WKURLRef? {
    // This returns the URL of the original request for backwards-compatibility purposes.
    WebKit.toCopiedURLAPI(
        WebKit.toImplCheckedNavigationData(navigationDataRef!).originalRequestURLForSwift()
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNavigationDataCopyNavigationDestinationURL(_ navigationDataRef: WKNavigationDataRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedNavigationData(navigationDataRef!).url())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKNavigationDataCopyOriginalRequest(_ navigationData: WKNavigationDataRef?) -> WKURLRequestRef? {
    WebKit.toLeakedAPIHandle(
        consuming: API.URLRequest.create(WebKit.toImplCheckedNavigationData(navigationData!).originalRequestForSwift())
    )
}
