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

// WKWebsitePoliciesGetDataStore is in WKHandleGetters.cpp: it returns a data store handle at +0.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.WebsitePolicies.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesCreate() -> WKWebsitePoliciesRef? {
    WebKit.toLeakedAPIHandle(consuming: API.WebsitePolicies.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetContentBlockersEnabled(_ websitePolicies: WKWebsitePoliciesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).setContentBlockersEnabledForSwift(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetContentBlockersEnabled(_ websitePolicies: WKWebsitePoliciesRef?) -> Bool {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).contentBlockersEnabledForSwift()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetGlobalPrivacyControlEnabled(_ websitePolicies: WKWebsitePoliciesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).setGlobalPrivacyControlEnabledForSwift(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetGlobalPrivacyControlEnabled(_ websitePolicies: WKWebsitePoliciesRef?) -> Bool {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).globalPrivacyControlEnabledForSwift()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesCopyCustomHeaderFields(_ websitePolicies: WKWebsitePoliciesRef?) -> WKDictionaryRef? {
    nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetCustomHeaderFields(_ websitePolicies: WKWebsitePoliciesRef?, _ fields: WKDictionaryRef?) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetAllowedAutoplayQuirks(
    _ websitePolicies: WKWebsitePoliciesRef?,
    _ allowedQuirks: WKWebsiteAutoplayQuirk
) {
    let impl = WebKit.toImplCheckedWebsitePolicies(websitePolicies!)
    impl.clearAllowedAutoplayQuirksForSwift()
    if allowedQuirks & WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkInheritedUserGestures) != 0 {
        impl.allowAutoplayQuirkForSwift(.InheritedUserGestures)
    }
    if allowedQuirks & WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkSynthesizedPauseEvents) != 0 {
        impl.allowAutoplayQuirkForSwift(.SynthesizedPauseEvents)
    }
    if allowedQuirks & WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkArbitraryUserGestures) != 0 {
        impl.allowAutoplayQuirkForSwift(.ArbitraryUserGestures)
    }
    if allowedQuirks & WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkPerDocumentAutoplayBehavior) != 0 {
        impl.allowAutoplayQuirkForSwift(.PerDocumentAutoplayBehavior)
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetAllowedAutoplayQuirks(_ websitePolicies: WKWebsitePoliciesRef?) -> WKWebsiteAutoplayQuirk {
    let impl = WebKit.toImplCheckedWebsitePolicies(websitePolicies!)
    var quirks: WKWebsiteAutoplayQuirk = 0
    if impl.allowsAutoplayQuirkForSwift(.SynthesizedPauseEvents) {
        quirks |= WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkSynthesizedPauseEvents)
    }
    if impl.allowsAutoplayQuirkForSwift(.InheritedUserGestures) {
        quirks |= WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkInheritedUserGestures)
    }
    if impl.allowsAutoplayQuirkForSwift(.ArbitraryUserGestures) {
        quirks |= WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkArbitraryUserGestures)
    }
    if impl.allowsAutoplayQuirkForSwift(.PerDocumentAutoplayBehavior) {
        quirks |= WKWebsiteAutoplayQuirk(kWKWebsiteAutoplayQuirkPerDocumentAutoplayBehavior)
    }
    return quirks
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetAutoplayPolicy(_ websitePolicies: WKWebsitePoliciesRef?) -> WKWebsiteAutoplayPolicy {
    switch WebKit.toImplCheckedWebsitePolicies(websitePolicies!).autoplayPolicy() {
    case .Default: return kWKWebsiteAutoplayPolicyDefault
    case .Allow: return kWKWebsiteAutoplayPolicyAllow
    case .AllowWithoutSound: return kWKWebsiteAutoplayPolicyAllowWithoutSound
    case .Deny: return kWKWebsiteAutoplayPolicyDeny
    @unknown default: return kWKWebsiteAutoplayPolicyDefault
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetAutoplayPolicy(
    _ websitePolicies: WKWebsitePoliciesRef?,
    _ policy: WKWebsiteAutoplayPolicy
) {
    let impl = WebKit.toImplCheckedWebsitePolicies(websitePolicies!)
    switch policy {
    case kWKWebsiteAutoplayPolicyDefault: impl.setAutoplayPolicy(.Default)
    case kWKWebsiteAutoplayPolicyAllow: impl.setAutoplayPolicy(.Allow)
    case kWKWebsiteAutoplayPolicyAllowWithoutSound: impl.setAutoplayPolicy(.AllowWithoutSound)
    case kWKWebsiteAutoplayPolicyDeny: impl.setAutoplayPolicy(.Deny)
    default: break
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetPopUpPolicy(_ websitePolicies: WKWebsitePoliciesRef?) -> WKWebsitePopUpPolicy {
    switch WebKit.toImplCheckedWebsitePolicies(websitePolicies!).popUpPolicy() {
    case .Default: return kWKWebsitePopUpPolicyDefault
    case .Allow: return kWKWebsitePopUpPolicyAllow
    case .Block: return kWKWebsitePopUpPolicyBlock
    @unknown default: return kWKWebsitePopUpPolicyDefault
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetPopUpPolicy(_ websitePolicies: WKWebsitePoliciesRef?, _ policy: WKWebsitePopUpPolicy) {
    let impl = WebKit.toImplCheckedWebsitePolicies(websitePolicies!)
    switch policy {
    case kWKWebsitePopUpPolicyDefault: impl.setPopUpPolicy(.Default)
    case kWKWebsitePopUpPolicyAllow: impl.setPopUpPolicy(.Allow)
    case kWKWebsitePopUpPolicyBlock: impl.setPopUpPolicy(.Block)
    default: break
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetDataStore(
    _ websitePolicies: WKWebsitePoliciesRef?,
    _ websiteDataStore: WKWebsiteDataStoreRef?
) {
    let impl = WebKit.toImplCheckedWebsitePolicies(websitePolicies!)
    if let websiteDataStore {
        impl.setWebsiteDataStoreForSwift(WebKit.toWebsiteDataStore(websiteDataStore))
    } else {
        impl.setWebsiteDataStoreForSwift(nil)
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesGetAllowsJSHandleCreationInPageWorld(_ websitePolicies: WKWebsitePoliciesRef?) -> Bool {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).allowsJSHandleCreationInPageWorld()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKWebsitePoliciesSetAllowsJSHandleCreationInPageWorld(
    _ websitePolicies: WKWebsitePoliciesRef?,
    _ allows: Bool
) {
    WebKit.toImplCheckedWebsitePolicies(websitePolicies!).setAllowsJSHandleCreationInPageWorld(allows)
}
