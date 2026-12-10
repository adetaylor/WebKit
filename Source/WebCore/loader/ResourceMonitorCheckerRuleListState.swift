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
internal import WebCore_Private.Core.ContentRuleListCollection

// FIXME: Keep this state in a Mutex and hand each rule list to the work queue's job as a `sending` value, once a
// rule list can enter Swift from C++ as a `sending` parameter and Mutex.withLock can store a value from outside its
// closure (rdar://151276000).

/// The resource monitor checker's rule list state, which its work queue matches loads against.
///
/// - `receivedRuleLists`: appended on the web process's main thread by `setContentRuleList`, one per call in call
///   order, and each taken, first in first out, on the checker's work queue by the job that call posts.
/// - `ruleList`, `ruleListIsPreparing` and `pendingQueries`: reached on the checker's work queue only.
///
/// The main thread takes the lock only to keep a rule list, and can wait there for a match or for the waiting queries'
/// answers on the work queue.
final class ResourceMonitorCheckerRuleListState: @unchecked Sendable {
    private let lock = Mutex<Void>(())
    private var receivedRuleLists: [WebCore.ContentExtensions.ContentRuleListCollection] = []
    private var ruleList: WebCore.ContentExtensions.ContentRuleListCollection?
    private var ruleListIsPreparing = true
    private var pendingQueries: [ResourceMonitorCheckerQuery] = []

    struct Locked: ~Copyable, ~Sendable {
        private let state: ResourceMonitorCheckerRuleListState

        fileprivate static func withLock<Result: Sendable>(
            _ state: ResourceMonitorCheckerRuleListState,
            _ body: (borrowing Locked) -> Result
        ) -> Result {
            state.lock.withLock { _ in body(Locked(state: state)) }
        }

        /// The rule list the queries are matched against, once a job has taken one.
        var ruleList: WebCore.ContentExtensions.ContentRuleListCollection? {
            state.ruleList
        }

        /// Whether the rule list is still awaited: true until a job takes one or the timeout passes.
        var ruleListIsPreparing: Bool {
            get { state.ruleListIsPreparing }
            nonmutating set { state.ruleListIsPreparing = newValue }
        }

        /// The queries waiting for the rule list, in the order they came.
        var pendingQueries: [ResourceMonitorCheckerQuery] {
            get { state.pendingQueries }
            nonmutating set { state.pendingQueries = newValue }
        }

        /// Called on the main thread: keeps `ruleList` for the work queue's job that `setContentRuleList` posts next.
        func receive(_ ruleList: WebCore.ContentExtensions.ContentRuleListCollection) {
            state.receivedRuleLists.append(ruleList)
        }

        /// Queue: makes the first rule list kept and not yet taken the one the queries are matched against.
        func takeReceivedRuleList() {
            let ruleList = state.receivedRuleLists.removeFirst()
            ruleList.updateOrder()
            state.ruleList = ruleList
        }
    }

    func withLock<Result: Sendable>(_ body: (borrowing Locked) -> Result) -> Result {
        Locked.withLock(self, body)
    }
}

// Reflection would read the state without the lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension ResourceMonitorCheckerRuleListState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
#endif
