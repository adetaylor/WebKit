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

import WebKit_Internal
import wtf

// The IPCTester messages that Swift implements. The class's SWIFT_PRIVATE_FILEID names this file, so its private members
// are visible here and nowhere else in Swift. It compiles to nothing unless the IPC testing API is on (Debug and ASAN
// builds).
extension WebKit.IPCTester {
    @cxx
    @implementation
    func checkTestParameter(_ connection: IPC.Connection, _ param: WebKit.TestParameter) {
        if param.value >= 100 {
            // Equivalent of MESSAGE_CHECK_WITH_MESSAGE_BASE: the log has the message; the error string has the condition
            // and the quoted message.
            IPC.Connection.logFailedMessageCheck(
                WTF.String(fromUTF8: "Test parameter must be less than 100"),
                WTF.String(fromUTF8: #function),
                WTF.String(fromUTF8: #fileID),
                UInt32(truncatingIfNeeded: #line)
            )
            connection.markCurrentlyDispatchedMessageAsInvalid(
                WTF.String(fromUTF8: "Message check failed: param.value < 100 - \"Test parameter must be less than 100\"")
            )
            return
        }
    }

    @MainActor
    func stopMessageTesting(connection: IPC.Connection) {
        stopIfNeeded()
    }

    @MainActor
    func asyncPing(connection: IPC.Connection, value: UInt32) -> UInt32 {
        value &+ 1
    }

    @MainActor
    func syncPing(connection: IPC.Connection, value: UInt32) -> UInt32 {
        value &+ 1
    }

    @MainActor
    func syncPingEmptyReply(connection: IPC.Connection, value: UInt32) {
    }

    @MainActor
    func emptyMessageWithReply(connection: IPC.Connection) -> UInt64 {
        0x1
    }
}

#endif // ENABLE_IPC_TESTING_API
