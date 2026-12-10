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

#if ENABLE_IPC_TESTING_API

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebKit_Internal

// The IPCStreamTester messages that Swift implements. The class's SWIFT_PRIVATE_FILEID names this file, so its private
// members are visible here and nowhere else in Swift. It compiles to nothing unless the IPC testing API is on (Debug and
// ASAN builds). Stream messages are dispatched on the tester's stream work queue, so every handler
// runs there, one at a time, and may touch the tester's members.
extension WebKit.IPCStreamTester {
    func syncMessage(value: UInt32) -> UInt32 {
        value
    }

    func syncMessageEmptyReply(value: UInt32) {
    }

    func syncCrashOnZero(value: Int32) -> Int32 {
        if value == 0 {
            // Use exit so that we don't leave a crash report.
            WTF.terminateProcess(EXIT_SUCCESS)
        }
        return value
    }

    func asyncPing(value: UInt32, reply: consuming IPCStreamTesterAsyncPingReply) {
        reply.send(value &+ 1)
    }

    func emptyMessage() {
    }

    func checkInvalidMessages() -> UInt32 {
        defer {
            self.m_invalidMessages = 0
        }
        return self.m_invalidMessages
    }
}

#endif // ENABLE_IPC_TESTING_API
