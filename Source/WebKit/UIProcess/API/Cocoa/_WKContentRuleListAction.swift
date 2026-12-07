// Copyright (C) 2016 Apple Inc. All rights reserved.
// Copyright (C) 2019 Apple Inc. All rights reserved.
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

import Foundation
internal import WebKit_Internal
internal import wtf

// FIXME: Move the API object's storage, `dealloc` and `_apiObject` here from _WKContentRuleListAction.mm when Swift can declare
// an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.
@objc
@implementation
extension _WKContentRuleListAction {
    @objc(blockedLoad)
    var blockedLoad: Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListAction(self).ptr().blockedLoad()
        #else
        false
        #endif
    }

    @objc(blockedCookies)
    var blockedCookies: Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListAction(self).ptr().blockedCookies()
        #else
        false
        #endif
    }

    @objc(madeHTTPS)
    var madeHTTPS: Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListAction(self).ptr().madeHTTPS()
        #else
        false
        #endif
    }

    @objc(redirected)
    var redirected: Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListAction(self).ptr().redirected()
        #else
        false
        #endif
    }

    @objc(modifiedHeaders)
    var modifiedHeaders: Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListAction(self).ptr().modifiedHeaders()
        #else
        false
        #endif
    }

    // The header declares no nullability, so the property imports as `[String]!`, which @implementation must match.
    // swift-format-ignore: NeverUseImplicitlyUnwrappedOptionals
    @objc(notifications)
    var notifications: [String]! {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.contentRuleListActionNotifications(self)
        #else
        nil
        #endif
    }
}
