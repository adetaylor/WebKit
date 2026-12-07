// Copyright (C) 2017 Apple Inc. All rights reserved.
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

// FIXME: Move the API object's storage, `dealloc` and `_apiObject` here from WKContentRuleList.mm when Swift can declare
// an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.
@objc
@implementation
extension WKContentRuleList {
    // -[NSObject init] checks no thread, and this class's thunk for it would.
    nonisolated override init() {
        super.init()
    }

    // The header declares no nullability, so the property imports as `String!`, which @implementation must match.
    // swift-format-ignore: NeverUseImplicitlyUnwrappedOptionals
    @objc(identifier)
    nonisolated var identifier: String! {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.contentRuleListName(self)
        #else
        nil
        #endif
    }
}

// The private header's selectors begin with an underscore, and @implementation members take the names Swift imports.
// swift-format-ignore: NoLeadingUnderscores
@objc(WKPrivate)
@implementation
extension WKContentRuleList {
    @objc(_supportsRegularExpression:)
    nonisolated class func _supportsRegularExpression(_ regex: String!) -> Bool {
        #if ENABLE_CONTENT_EXTENSIONS
        API.ContentRuleList.supportsRegularExpression(WTF.String(nullableNSString: regex))
        #else
        false
        #endif
    }

    @objc(_parseRuleList:)
    class func _parseRuleList(_ ruleList: String!) -> (any Error)! {
        #if ENABLE_CONTENT_EXTENSIONS
        // As API::ContentRuleList::parseRuleList did, without its std::error_code, which imports as an unsafe type.
        let error = contentExtensionsCheckRuleList(WTF.String(nullableNSString: ruleList)).error
        guard error != .None else {
            return nil
        }
        let message = WebCore.ContentExtensions.contentExtensionErrorMessage(error).description
        return NSError(
            domain: WKErrorDomain,
            code: WKError.Code.contentRuleListStoreCompileFailed.rawValue,
            userInfo: [NSHelpAnchorErrorKey: "Rule list parsing failed: \(message)"]
        )
        #else
        nil
        #endif
    }
}
