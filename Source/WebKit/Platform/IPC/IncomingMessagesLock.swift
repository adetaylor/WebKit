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
/// A connection's incoming messages lock, and the IncomingMessagesState it guards.
///
/// The connection queue pushes the messages; the dispatcher's thread takes them, searches them in waitForMessage and
/// clears them after a termination request; and a receive queue registration filters them on the thread that
/// registers. open and invalidate set and clear syncState on the dispatcher's thread, and the threads that take the
/// messages read it. Registration adds and removes the receive queues, and the connection queue and the dispatcher's
/// thread read them.
final class IncomingMessagesLock: @unchecked Sendable {
    private let lock = Mutex<IncomingMessagesState>(IncomingMessagesState())

    func withLock<Result: Sendable>(_ body: (inout IncomingMessagesState) -> Result) -> Result {
        lock.withLock { body(&$0) }
    }
}

// Reflection would read the state without the lock. Embedded Swift has no reflection.
#if !hasFeature(Embedded)
extension IncomingMessagesLock: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
#endif
