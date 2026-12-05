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

// FIXME: (rdar://151276000) Mutex.withLock rejects a closure whose captures may reach its inout sending state, so this class lends the state to a plain closure.
/// A connection's send lock, and the ConnectionSendState it guards.
///
/// Any thread that sends a message appends to outgoing, and sends it itself when nothing is queued; the connection
/// queue sends the queued ones and clears them. The connection queue sets inFlightName, which a sending thread reads
/// when it counts the queued messages. setSendPort sets sendPortState's port in platformInitialize, or on the
/// connection queue before initializeSendSource; the connection queue connects and invalidates it, a sending thread
/// reads it and marks the receiver gone when a send fails, and identifier() reads its port on any thread.
/// platformInitialize sets receivePort, which platformInvalidate clears on the connection queue and identifier() reads
/// on any thread. open sets receiveSource, and platformInvalidate cancels and clears it on the connection queue. Any
/// thread that flushes adds to and settles flush, and the connection queue signals it. Any thread sets
/// growingLargeCallback, and a sending thread reads it with lastGrowingLargeCallTime, which it sets.
final class ConnectionSendLock: @unchecked Sendable {
    private let lock = Mutex<ConnectionSendState>(ConnectionSendState())

    // Only ConnectionState makes one, since only it passes the key.
    init(_ key: IPC.ConnectionStateKey) {
    }

    func withLock<Result: Sendable>(_ body: (inout ConnectionSendState) -> Result) -> Result {
        lock.withLock { body(&$0) }
    }
}

// Reflection would read the state without the lock.
extension ConnectionSendLock: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
