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
internal import WebCore_Private.Core.ResourceMonitorThrottlerHolder

/// The boxes of the resource monitor throttler holder's `tryAccess` calls in flight, by the holder's state key and a request.
///
/// Every member runs on the network main thread, where the boxes' handlers were constructed and are called.
final class ResourceMonitorThrottlerAccessCallbackHolder: Sendable {
    static let shared = ResourceMonitorThrottlerAccessCallbackHolder()

    private let callbacks = Mutex<[UInt64: [UInt64: WebCore.ResourceMonitorThrottlerHolder.AccessCallbackBox]]>([:])
    private let lastRequest = Atomic<UInt64>(0)

    private init() {
    }

    /// Called on the main thread: keeps `box` for `owner` until `complete`, and returns its request.
    func park(_ box: WebCore.ResourceMonitorThrottlerHolder.AccessCallbackBox, owner: UInt64) -> UInt64 {
        let request = lastRequest.wrappingAdd(1, ordering: .relaxed).newValue
        callbacks.withLock { callbacks in
            callbacks[owner, default: [:]][request] = box
        }
        return request
    }

    /// Called on the network main thread, only from the `callOnMainThreadWithBlock` block of the holder's
    /// `onThrottlerQueue`, or by its `tryAccess` entry directly; calls the box parked for `owner` and `request` with `wasGranted`.
    func complete(owner: UInt64, request: UInt64, wasGranted: Bool) {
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
        unsafe box(wasGranted) // U5(network main): this runs in a network main thread job, per the doc comment.
    }
}

// Reflection would read the callbacks without their lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension ResourceMonitorThrottlerAccessCallbackHolder: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: []) }
}
#endif
