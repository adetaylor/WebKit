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

// The IPCConnectionTester messages that Swift implements. The class's SWIFT_PRIVATE_FILEID names this file, so its private
// members are visible here and nowhere else in Swift. It compiles to nothing unless the IPC testing API is on (Debug and
// ASAN builds).
extension WebKit.IPCConnectionTester {
    @cxx
    @implementation
    func asyncMessage(_ value: UInt32) {
        if self.m_previousAsyncMessageValue != value &- 1 {
            assert(IPC.isTestingIPC(), "Untrusted connection sent invalid data. Should only happen when testing IPC.")
            return
        }
        self.m_previousAsyncMessageValue = value
    }

    /// The generated SyncMessage dispatch calls it on the main thread and sends the returned value as the reply.
    @MainActor
    func syncMessage(connection: IPC.Connection, value: UInt32) -> UInt32 {
        value &+ self.m_previousAsyncMessageValue
    }
}

#endif // ENABLE_IPC_TESTING_API
