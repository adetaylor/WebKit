// Copyright (C) 2015 Apple Inc. All rights reserved.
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

/// Maps a `WKErrorDomain` store error to the deprecated `_WKUserContentExtensionsDomain` code, keeping its user info.
private func toUserContentRuleListStoreError(_ error: (any Error)?) -> (any Error)? {
    guard let error = error as NSError? else {
        return nil
    }
    assert(error.domain == WKErrorDomain)
    let code: _WKUserContentExtensionStoreErrorCode
    switch error.code {
    case WKError.Code.contentRuleListStoreLookUpFailed.rawValue:
        code = .lookupFailed
    case WKError.Code.contentRuleListStoreVersionMismatch.rawValue:
        code = .versionMismatch
    case WKError.Code.contentRuleListStoreCompileFailed.rawValue:
        code = .compileFailed
    case WKError.Code.contentRuleListStoreRemoveFailed.rawValue:
        code = .removeFailed
    default:
        fatalError("unexpected content rule list store error code \(error.code)")
    }
    return NSError(domain: _WKUserContentExtensionsDomain, code: code.rawValue, userInfo: error.userInfo)
}

#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Implements the deprecated _WKUserContentExtensionStore SPI")
#endif
@objc
@implementation
extension _WKUserContentExtensionStore {
    @nonobjc
    private var backingContentRuleListStore: WKContentRuleListStore?

    @objc(compileContentExtensionForIdentifier:encodedContentExtension:completionHandler:)
    @MainActor
    func compileContentExtension(
        forIdentifier identifier: String!,
        encodedContentExtension: consuming String!,
        completionHandler: ((_WKUserContentFilter?, (any Error)?) -> Void)!
    ) {
        backingContentRuleListStore?
            .compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: encodedContentExtension) {
                contentRuleList,
                error in
                let contentFilter = contentRuleList.flatMap { WebKit.userContentFilter($0) }
                completionHandler(contentFilter, toUserContentRuleListStoreError(error))
            }
    }

    @objc(lookupContentExtensionForIdentifier:completionHandler:)
    @MainActor
    func lookupContentExtension(
        forIdentifier identifier: String!,
        completionHandler: ((_WKUserContentFilter?, (any Error)?) -> Void)!
    ) {
        backingContentRuleListStore?
            .lookUpContentRuleList(forIdentifier: identifier) { contentRuleList, error in
                let contentFilter = contentRuleList.flatMap { WebKit.userContentFilter($0) }
                completionHandler(contentFilter, toUserContentRuleListStoreError(error))
            }
    }

    @objc(removeContentExtensionForIdentifier:completionHandler:)
    @MainActor
    func removeContentExtension(forIdentifier identifier: String!, completionHandler: (((any Error)?) -> Void)!) {
        backingContentRuleListStore?
            .removeContentRuleList(forIdentifier: identifier) { error in
                completionHandler(toUserContentRuleListStoreError(error))
            }
    }
}

// The private header's selectors begin with an underscore, and @implementation members take the names Swift imports.
// swift-format-ignore: NoLeadingUnderscores
#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Implements the deprecated _WKUserContentExtensionStore SPI")
#endif
@objc(WKPrivate)
@implementation
extension _WKUserContentExtensionStore {
    // For testing only.

    @objc(_removeAllContentExtensions)
    func _removeAllContentExtensions() {
        #if ENABLE_CONTENT_EXTENSIONS
        if let store = backingContentRuleListStore {
            WebKit.protectedContentRuleListStore(store).ptr().synchronousRemoveAllContentRuleLists()
        }
        #endif
    }

    @objc(_invalidateContentExtensionVersionForIdentifier:)
    func _invalidateContentExtensionVersion(forIdentifier identifier: String!) {
        #if ENABLE_CONTENT_EXTENSIONS
        if let store = backingContentRuleListStore {
            WebKit.protectedContentRuleListStore(store).ptr()
                .invalidateContentRuleListVersion(WTF.String(nullableNSString: identifier))
        }
        #endif
    }

    @objc(_contentRuleListStore)
    var _contentRuleListStore: WKContentRuleListStore? {
        backingContentRuleListStore
    }
}

// swift-format-ignore: NoLeadingUnderscores
#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Implements the deprecated _WKUserContentExtensionStore SPI")
#endif
@objc(WKSwift)
@implementation
extension _WKUserContentExtensionStore {
    @objc(_makeStoreWithURL:)
    class func _make(with url: URL!) -> _WKUserContentExtensionStore! {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.userContentExtensionStore(
            WebKit.contentRuleListStoreWrapper(
                API.ContentRuleListStore.storeWithPath(WTF.String(nullableNSString: url?.absoluteURL.path)).ptr()
            )
        )
        #else
        nil
        #endif
    }

    @objc(_setBackingContentRuleListStore:)
    func _setBacking(_ contentRuleListStore: WKContentRuleListStore!) {
        backingContentRuleListStore = contentRuleListStore
    }
}
