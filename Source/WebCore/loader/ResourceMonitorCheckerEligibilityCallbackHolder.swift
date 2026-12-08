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
internal import WebCore_Private.Core.ResourceMonitorChecker

/// The boxes of the resource monitor checker's `checkEligibility` calls in flight, by the checker and a request.
///
/// Every member runs on the web process's main thread, where the boxes' handlers were constructed and are called.
final class ResourceMonitorCheckerEligibilityCallbackHolder: Sendable {
    static let shared = ResourceMonitorCheckerEligibilityCallbackHolder()

    /// The owner of every box: the checker, of which there is one.
    static let checkerOwner: UInt64 = 1

    private let callbacks = Mutex<[UInt64: [UInt64: WebCore.ResourceMonitorChecker.EligibilityCallbackBox]]>([:])
    private let lastRequest = Atomic<UInt64>(0)

    private init() {
    }

    /// Called on the main thread: keeps `box` for `owner` until `complete`, and returns its request.
    func park(_ box: WebCore.ResourceMonitorChecker.EligibilityCallbackBox, owner: UInt64) -> UInt64 {
        let request = lastRequest.wrappingAdd(1, ordering: .relaxed).newValue
        callbacks.withLock { callbacks in
            callbacks[owner, default: [:]][request] = box
        }
        return request
    }

    /// Called on the main thread, only from the `callOnMainRunLoopWithBlock` block of the checker queue's reply; calls the box parked
    /// for `owner` and `request` with `eligibility`.
    func complete(owner: UInt64, request: UInt64, eligibility: WebCore.ResourceMonitorEligibility) {
        let box = callbacks.withLock { callbacks in
            let box = callbacks[owner]?.removeValue(forKey: request)
            if callbacks[owner]?.isEmpty == true {
                callbacks[owner] = nil
            }
            return box
        }
        guard let box else {
            preconditionFailure("complete(owner:request:) of a request that is not parked")
        }
        unsafe box(eligibility) // U5(web main): this runs in a main run loop job, per the doc comment.
    }
}

// Reflection would read the callbacks without their lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension ResourceMonitorCheckerEligibilityCallbackHolder: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: []) }
}
#endif
