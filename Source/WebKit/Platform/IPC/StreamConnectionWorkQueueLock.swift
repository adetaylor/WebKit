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

/// One stream work queue's state.
struct StreamConnectionWorkQueueState {
    var isStopped = false
    var processingThread: WTF.Thread?
    var isStopping = false
    var functions: [IPC.StreamConnectionWorkQueue.WorkItemArgument] = []
    var cleanupFunction: IPC.StreamConnectionWorkQueue.WorkItemArgument?
    var connections: [IPC.StreamServerConnection] = []
}

// FIXME: (rdar://151276000) Mutex.withLock rejects a closure whose captures may reach its inout sending state, so this class lends the state to a plain closure.
/// The state of every stream work queue, each under its work queue's identity, behind one lock.
///
/// A work queue's entry is made by dispatch, addStreamConnection or stopAndWaitForCompletion, on any thread, and
/// erased by its destructor. dispatch appends to the functions and records the processing thread on any thread;
/// addStreamConnection and removeStreamConnection change the connections on any thread; stopAndWaitForCompletion sets
/// the cleanup function and the stopping flags, and clears the thread, on a thread other than the processing thread;
/// the processing thread takes the functions, copies the connections, and takes the cleanup function; isCurrent reads
/// the thread on any thread. No closure under the lock releases a connection, a cleanup function or the thread: each
/// takes what it removes out to its caller, which releases it after the lock.
final class StreamConnectionWorkQueueLock: @unchecked Sendable {
    static let shared = StreamConnectionWorkQueueLock()

    private let lock = Mutex<[UInt: StreamConnectionWorkQueueState]>([:])

    private init() {
    }

    func withLock<Result: Sendable>(_ body: (inout [UInt: StreamConnectionWorkQueueState]) -> Result) -> Result {
        lock.withLock { body(&$0) }
    }
}

// Reflection would read the state without the lock.
extension StreamConnectionWorkQueueLock: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
