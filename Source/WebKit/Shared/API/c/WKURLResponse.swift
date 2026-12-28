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
public func WKURLResponseGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.URLResponse.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseCopyURL(_ response: WKURLResponseRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedURLResponse(response!).urlForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseCopyMIMEType(_ response: WKURLResponseRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedURLResponse(response!).mimeTypeForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseHTTPStatusCode(_ response: WKURLResponseRef?) -> Int32 {
    WebKit.toImplCheckedURLResponse(response!).httpStatusCodeForSwift()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseCopySuggestedFilename(_ response: WKURLResponseRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedURLResponse(response!).suggestedFilenameForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseIsAttachment(_ response: WKURLResponseRef?) -> Bool {
    WebKit.toImplCheckedURLResponse(response!).isAttachmentForSwift()
}

// The C++ returned the expected length (a long long, -1 when unknown) as a uint32_t: it wraps the same way here.
// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKURLResponseGetExpectedContentLength(_ response: WKURLResponseRef?) -> UInt32 {
    UInt32(truncatingIfNeeded: WebKit.toImplCheckedURLResponse(response!).expectedContentLengthForSwift())
}
