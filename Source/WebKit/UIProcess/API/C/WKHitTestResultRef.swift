// Copyright (C) 2010 Apple Inc. All rights reserved.
// Portions Copyright (c) 2010 Motorola Mobility, Inc. All rights reserved.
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
public func WKHitTestResultGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.HitTestResult.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyAbsoluteImageURL(_ hitTestResultRef: WKHitTestResultRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).absoluteImageURL())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyAbsolutePDFURL(_ hitTestResultRef: WKHitTestResultRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).absolutePDFURL())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyAbsoluteLinkURL(_ hitTestResultRef: WKHitTestResultRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).absoluteLinkURL())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyAbsoluteMediaURL(_ hitTestResultRef: WKHitTestResultRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).absoluteMediaURL())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyLinkLabel(_ hitTestResultRef: WKHitTestResultRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).linkLabel())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyLinkTitle(_ hitTestResultRef: WKHitTestResultRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).linkTitle())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultCopyLookupText(_ hitTestResult: WKHitTestResultRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedHitTestResult(hitTestResult!).lookupText())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultIsContentEditable(_ hitTestResultRef: WKHitTestResultRef?) -> Bool {
    WebKit.toImplCheckedHitTestResult(hitTestResultRef!).isContentEditable()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKHitTestResultGetElementBoundingBox(_ hitTestResultRef: WKHitTestResultRef?) -> WKRect {
    WebKit.toAPI(WebKit.toImplCheckedHitTestResult(hitTestResultRef!).elementBoundingBox())
}
