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

// FIXME: (rdar://151276000) Mutex.withLock rejects a closure whose captures may reach its inout sending state, so this class lends the state to a plain closure.
/// A connection's wait-for-message lock, and the WaitForMessageState it guards.
///
/// waitForMessage sets and clears active on the dispatcher's thread; on the connection queue, processIncomingMessage
/// reads it, and processIncomingMessage and connectionDidClose set its interrupted. connectionDidClose clears
/// shouldWaitForMessages on the connection queue, which waitForMessage reads on the dispatcher's thread. waitForMessage
/// makes the semaphore on the dispatcher's thread before its first wait, and processIncomingMessage and
/// connectionDidClose signal it on the connection queue. processIncomingMessage fills the slot on the connection queue,
/// and waitForMessage empties it on the dispatcher's thread.
final class WaitForMessageLock: @unchecked Sendable {
    private let lock = Mutex<WaitForMessageState>(WaitForMessageState())

    func withLock<Result: Sendable>(_ body: (inout WaitForMessageState) -> Result) -> Result {
        lock.withLock { body(&$0) }
    }
}

// Reflection would read the state without the lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension WaitForMessageLock: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
#endif
