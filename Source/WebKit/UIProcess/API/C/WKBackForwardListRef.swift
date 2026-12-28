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
public func WKBackForwardListGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebBackForwardListWrapper.APIType)
}

// WKBackForwardListGet{Current,Back,Forward}Item and GetItemAtIndex are in WKHandleGetters.cpp.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKBackForwardListClear(_ listRef: WKBackForwardListRef?) {
    WebKit.toImplCheckedBackForwardList(listRef!).clear()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKBackForwardListGetBackListCount(_ listRef: WKBackForwardListRef?) -> UInt32 {
    WebKit.toImplCheckedBackForwardList(listRef!).backListCountForAPI()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKBackForwardListGetForwardListCount(_ listRef: WKBackForwardListRef?) -> UInt32 {
    WebKit.toImplCheckedBackForwardList(listRef!).forwardListCountForAPI()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKBackForwardListCopyBackListWithLimit(_ listRef: WKBackForwardListRef?, _ limit: UInt32) -> WKArrayRef? {
    WebKit.toLeakedAPIHandle(consuming: WebKit.toImplCheckedBackForwardList(listRef!).backListAsAPIArrayWithLimit(limit))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKBackForwardListCopyForwardListWithLimit(_ listRef: WKBackForwardListRef?, _ limit: UInt32) -> WKArrayRef? {
    WebKit.toLeakedAPIHandle(consuming: WebKit.toImplCheckedBackForwardList(listRef!).forwardListAsAPIArrayWithLimit(limit))
}
