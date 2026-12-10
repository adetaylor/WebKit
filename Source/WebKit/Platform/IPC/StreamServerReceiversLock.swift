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

import Synchronization
import WebKit_Platform_IPC

/// The name and destination a stream receiver receives messages for.
struct StreamServerReceiverKey: Hashable, Sendable {
    let receiverName: UInt8
    let destinationID: UInt64
}

/// One stream server connection's receivers.
struct StreamServerReceivers {
    var receivers: [StreamServerReceiverKey: IPC.StreamMessageReceiver] = [:]
    /// Set by invalidate(), which lets go of the receivers.
    var didInvalidate = false
}

// FIXME: (rdar://151276000) Mutex.withLock rejects a closure whose captures may reach its inout sending state, so this class lends the state to a plain closure.
/// The receivers of every stream server connection, each under its connection's identity.
///
/// A connection's entry is made by tryStartReceivingMessages or invalidate, on any thread, and erased by its
/// destructor. tryStartReceivingMessages and tryStopReceivingMessages change the receivers on any thread; invalidate
/// takes them on the thread that invalidates; dispatchStreamMessages looks one up on the work queue's processing thread.
/// No closure under the lock releases a receiver: each takes what it removes out to its caller, which releases it
/// after the lock.
final class StreamServerReceiversLock: @unchecked Sendable {
    static let shared = StreamServerReceiversLock()

    private let lock = Mutex<[UInt: StreamServerReceivers]>([:])

    private init() {
    }

    func withLock<Result: Sendable>(_ body: (inout [UInt: StreamServerReceivers]) -> Result) -> Result {
        lock.withLock { body(&$0) }
    }
}

// Reflection would read the state without the lock.
extension StreamServerReceiversLock: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
