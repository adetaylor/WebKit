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

internal import Synchronization
internal import WebKit_Internal
internal import wtf

private typealias Store = API.ContentRuleListStore

/// The rule list callbacks of content rule list stores waiting for a store's queue, by store and request.
///
/// Each box is parked and called on the main thread, where the callers of the compile and lookup members
/// (WKContentRuleListStore, the C API, the GLib store, WebExtensionContext) make the handler. A lookup that compiles
/// its file's source again keeps its box parked under the same request until the compile completes it.
final class ContentRuleListStoreRuleListCallbackHolder: Sendable {
    static let shared = ContentRuleListStoreRuleListCallbackHolder()

    private let callbacks = Mutex<[UInt64: [UInt64: API.ContentRuleListStore.RuleListCallbackBox]]>([:])
    private let lastRequest = Atomic<UInt64>(0)

    private init() {
    }

    /// Called on the main thread: keeps `box` for `owner` until `complete`, and returns its request.
    func park(_ box: API.ContentRuleListStore.RuleListCallbackBox, owner: UInt64) -> UInt64 {
        let request = lastRequest.wrappingAdd(1, ordering: .relaxed).newValue
        callbacks.withLock { callbacks in
            callbacks[owner, default: [:]][request] = box
        }
        return request
    }

    /// Calls the box parked under `owner` and `request` on the main thread, with the rule list in `mappedFile` or
    /// the error of `result`.
    ///
    /// Called only from `API.ContentRuleListStore`'s main actor members: its reply, in the main run loop job the
    /// store's queue posted, and the check of a source compiled again.
    func complete(
        owner: UInt64,
        request: UInt64,
        result: ContentRuleListStoreRuleListResult,
        mappedFile: WebKit.NetworkCache.Data
    ) {
        let box = callbacks.withLock { callbacks -> API.ContentRuleListStore.RuleListCallbackBox? in
            let box = callbacks[owner]?.removeValue(forKey: request)
            if callbacks[owner]?.isEmpty == true {
                callbacks[owner] = nil
            }
            return box
        }
        guard let box else {
            preconditionFailure("complete(owner:request:) of a request that is not parked")
        }
        var storeError: UInt8 = 0
        var compilerError: Int32 = 0
        var identifier = ContentRuleListStoreString.null
        var sections = API.ContentRuleListFileSections()
        switch result {
        case .failed(let failedStoreError, let failedCompilerError):
            storeError = failedStoreError
            compilerError = failedCompilerError
        case .mapped(let mappedIdentifier, let mappedSections):
            identifier = mappedIdentifier
            sections = mappedSections.cxxSections
        }
        let name = identifier.wtfString
        unsafe Store.callWithRuleList(box, storeError, compilerError, name, mappedFile, sections) // U5(main): parked on main.
    }
}

// Reflection would read the callbacks without their lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension ContentRuleListStoreRuleListCallbackHolder: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: []) }
}
#endif
