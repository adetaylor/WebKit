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

#if ENABLE_CONTENT_EXTENSIONS
extension WKError.Code {
    fileprivate init(storeFailure failure: ContentRuleListStoreFailure) {
        assert(failure.isStoreError)
        switch API.ContentRuleListStore.Error(rawValue: UInt8(truncatingIfNeeded: failure.value)) {
        case .LookupFailed?:
            self = .contentRuleListStoreLookUpFailed
        case .VersionMismatch?:
            self = .contentRuleListStoreVersionMismatch
        case .CompileFailed?:
            self = .contentRuleListStoreCompileFailed
        case .RemoveFailed?:
            self = .contentRuleListStoreRemoveFailed
        default:
            assertionFailure("unexpected content rule list store error \(failure.value)")
            self = .unknown
        }
    }
}

extension ContentRuleListStoreString {
    /// The string as `createNSString()` makes it, nil when the string is null.
    fileprivate var swiftString: Swift.String? {
        if case .null = self {
            return nil
        }
        return WebKit.contentRuleListStoreNSString(wtfString)
    }
}

private func storeError(_ code: WKError.Code, message: Swift.String) -> NSError {
    NSError(domain: WKErrorDomain, code: code.rawValue, userInfo: [NSHelpAnchorErrorKey: message])
}

private func ruleListWrapper(_ ruleList: API.ContentRuleList) -> WKContentRuleList {
    WebKit.contentRuleListStoreRuleListWrapper(ruleList)
}
#endif

// FIXME: Move the API object's storage, `dealloc` and `_apiObject` here from WKContentRuleListStore.mm when Swift can declare
// an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.
@objc
@implementation
extension WKContentRuleListStore {
    // -[NSObject init] checks no thread, and this class's thunk for it would.
    nonisolated override init() {
        super.init()
    }

    @objc(compileContentRuleListForIdentifier:encodedContentRuleList:completionHandler:)
    func compileContentRuleList(
        forIdentifier identifier: String!,
        encodedContentRuleList: String!,
        completionHandler: ((WKContentRuleList?, (any Error)?) -> Void)!
    ) {
        #if ENABLE_CONTENT_EXTENSIONS
        let json = WTF.String(nullableNSString: encodedContentRuleList)
        WebKit.protectedContentRuleListStore(self).ptr()
            .compileContentRuleList(identifier: WTF.String(nullableNSString: identifier), json: json) { result in
                switch result {
                case .success(let ruleList):
                    completionHandler(ruleListWrapper(ruleList), nil)
                case .failure(let failure):
                    // failure.value could have a specific compiler error that is not equal to contentRuleListStoreCompileFailed.
                    // We want to use failure.message, but here we want to only pass on compileFailed with its message.
                    let message = "Rule list compilation failed: \(failure.message)"
                    completionHandler(nil, storeError(.contentRuleListStoreCompileFailed, message: message))
                }
            }
        #endif
    }

    @objc(lookUpContentRuleListForIdentifier:completionHandler:)
    func lookUpContentRuleList(
        forIdentifier identifier: String!,
        completionHandler: ((WKContentRuleList?, (any Error)?) -> Void)!
    ) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .lookupContentRuleList(identifier: WTF.String(nullableNSString: identifier)) { result in
                switch result {
                case .success(let ruleList):
                    completionHandler(ruleListWrapper(ruleList), nil)
                case .failure(let failure):
                    let code = WKError.Code(storeFailure: failure)
                    assert(code == .contentRuleListStoreLookUpFailed || code == .contentRuleListStoreVersionMismatch)
                    completionHandler(nil, storeError(code, message: "Rule list lookup failed: \(failure.message)"))
                }
            }
        #endif
    }

    @objc(getAvailableContentRuleListIdentifiers:)
    func getAvailableContentRuleListIdentifiers(_ completionHandler: (([String]?) -> Void)!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .getAvailableContentRuleListIdentifiers { identifiers in
                completionHandler(identifiers.map { WebKit.contentRuleListStoreNSString($0.wtfString) })
            }
        #endif
    }

    @objc(removeContentRuleListForIdentifier:completionHandler:)
    func removeContentRuleList(forIdentifier identifier: String!, completionHandler: (((any Error)?) -> Void)!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .removeContentRuleList(identifier: WTF.String(nullableNSString: identifier)) { failure in
                guard let failure else {
                    completionHandler(nil)
                    return
                }
                assert(WKError.Code(storeFailure: failure) == .contentRuleListStoreRemoveFailed)
                let message = "Rule list removal failed: \(failure.message)"
                completionHandler(storeError(.contentRuleListStoreRemoveFailed, message: message))
            }
        #endif
    }
}

// The private header's selectors begin with an underscore, and @implementation members take the names Swift imports.
// swift-format-ignore: NoLeadingUnderscores
@objc(WKPrivate)
@implementation
extension WKContentRuleListStore {
    // For testing only. These call the store's synchronous members, which may be called on any thread.

    @objc(_removeAllContentRuleLists)
    nonisolated func _removeAllContentRuleLists() {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr().synchronousRemoveAllContentRuleLists()
        #endif
    }

    @objc(_invalidateContentRuleListVersionForIdentifier:)
    nonisolated func _invalidateContentRuleListVersion(forIdentifier identifier: String!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr().invalidateContentRuleListVersion(WTF.String(nullableNSString: identifier))
        #endif
    }

    @objc(_corruptContentRuleListHeaderForIdentifier:usingCurrentVersion:)
    nonisolated func _corruptContentRuleListHeader(forIdentifier identifier: String!, usingCurrentVersion: Bool) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .corruptContentRuleListHeader(WTF.String(nullableNSString: identifier), usingCurrentVersion)
        #endif
    }

    @objc(_corruptContentRuleListActionsMatchingEverythingForIdentifier:)
    nonisolated func _corruptContentRuleListActionsMatchingEverything(forIdentifier identifier: String!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .corruptContentRuleListActionsMatchingEverything(WTF.String(nullableNSString: identifier))
        #endif
    }

    @objc(_invalidateContentRuleListHeaderForIdentifier:)
    nonisolated func _invalidateContentRuleListHeader(forIdentifier identifier: String!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr().invalidateContentRuleListHeader(WTF.String(nullableNSString: identifier))
        #endif
    }

    @objc(_getContentRuleListSourceForIdentifier:completionHandler:)
    func _getContentRuleListSource(forIdentifier identifier: String!, completionHandler: ((String?) -> Void)!) {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.protectedContentRuleListStore(self).ptr()
            .getContentRuleListSource(identifier: WTF.String(nullableNSString: identifier)) { source in
                completionHandler(source.swiftString)
            }
        #endif
    }

    @objc(_setContentRuleListStoreForResourceMonitorURLsControllerForTesting:)
    nonisolated class func _setContentRuleListStoreForResourceMonitorURLsController(forTesting store: WKContentRuleListStore!) {
        WebKit.setContentRuleListStoreForResourceMonitorURLsController(store)
    }

    // Not declared in a header; kept for clients that send it.
    @objc(removeContentExtensionForIdentifier:completionHandler:)
    final func removeContentExtension(forIdentifier identifier: String!, completionHandler: (((any Error)?) -> Void)!) {
        removeContentRuleList(forIdentifier: identifier, completionHandler: completionHandler)
    }
}

// swift-format-ignore: NoLeadingUnderscores
@objc(WKMakeStore)
@implementation
extension WKContentRuleListStore {
    @objc(_makeStoreWithURL:)
    nonisolated class func _make(with url: URL!) -> WKContentRuleListStore! {
        #if ENABLE_CONTENT_EXTENSIONS
        WebKit.contentRuleListStoreWrapper(
            API.ContentRuleListStore.storeWithPath(WTF.String(nullableNSString: url?.absoluteURL.path)).ptr()
        )
        #else
        nil
        #endif
    }
}
