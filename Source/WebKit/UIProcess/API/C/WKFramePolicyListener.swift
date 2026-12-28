// Copyright (C) 2010, 2016-2025 Apple Inc. All rights reserved.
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
public func WKFramePolicyListenerGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebFramePolicyListenerProxy.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerUse(_ policyListenerRef: WKFramePolicyListenerRef?) {
    WebKit.toImplCheckedFramePolicyListener(policyListenerRef!).use(nil, .No)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerUseInNewProcess(_ policyListenerRef: WKFramePolicyListenerRef?) {
    WebKit.toImplCheckedFramePolicyListener(policyListenerRef!).use(nil, .Yes)
}

// swift-format-ignore: NeverForceUnwrap
private func useWithPolicies(
    _ policyListenerRef: WKFramePolicyListenerRef?,
    _ websitePolicies: WKWebsitePoliciesRef?,
    _ processSwapRequestedByClient: WebKit.ProcessSwapRequestedByClient
) {
    let listener = WebKit.toImplCheckedFramePolicyListener(policyListenerRef!)
    if let websitePolicies = websitePolicies {
        listener.use(WebKit.toImplCheckedWebsitePolicies(websitePolicies), processSwapRequestedByClient)
    } else {
        listener.use(nil, processSwapRequestedByClient)
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerUseWithPolicies(
    _ policyListenerRef: WKFramePolicyListenerRef?,
    _ websitePolicies: WKWebsitePoliciesRef?
) {
    useWithPolicies(policyListenerRef, websitePolicies, .No)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerUseInNewProcessWithPolicies(
    _ policyListenerRef: WKFramePolicyListenerRef?,
    _ websitePolicies: WKWebsitePoliciesRef?
) {
    useWithPolicies(policyListenerRef, websitePolicies, .Yes)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerDownload(_ policyListenerRef: WKFramePolicyListenerRef?) {
    WebKit.toImplCheckedFramePolicyListener(policyListenerRef!).download()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFramePolicyListenerIgnore(_ policyListenerRef: WKFramePolicyListenerRef?) {
    WebKit.toImplCheckedFramePolicyListener(policyListenerRef!).ignore()
}
