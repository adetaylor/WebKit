// Copyright (C) 2020-2025 Apple Inc. All rights reserved.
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

import WebKit_Platform_IPC

extension IPC.StreamClientConnection {
    @cxx
    @implementation
    func setMaxBatchSize(_ size: UInt32) {
        m_maxBatchSize = size
        wakeUpServerThroughBuffer()
    }

    @cxx
    @implementation
    func flushSentMessages() -> IPC.Error {
        let timeout = defaultTimeout()
        wakeUpServer(.Yes)
        return flushConnectionSentMessages(timeout)
    }

    @cxx
    @implementation
    func removeWorkQueueMessageReceiver(_ name: IPC.ReceiverName, _ destinationID: UInt64) {
        removeFromConnection(name, destinationID)
    }

    // Safety: m_connection is this object's own Ref, held for the call.
    private func removeFromConnection(_ name: IPC.ReceiverName, _ destinationID: UInt64) {
        unsafe m_connection.get().removeWorkQueueMessageReceiver(name, destinationID)
    }

    @cxx
    @implementation
    func wakeUpServer(_ wakeUpResult: IPC.StreamClientConnectionBuffer.WakeUpServer) {
        if wakeUpResult == .No && m_batchSize == 0 {
            return
        }
        m_batchSize = 0
        wakeUpServerThroughBuffer()
    }

    @cxx
    @implementation
    func wakeUpServerBatched(_ wakeUpResult: IPC.StreamClientConnectionBuffer.WakeUpServer) {
        guard wakeUpResult == .Yes || m_batchSize != 0 else {
            return
        }
        // The count is below `m_maxBatchSize` here (it resets at that size), so it cannot overflow; the compiler cannot see that.
        m_batchSize &+= 1
        if m_batchSize >= m_maxBatchSize {
            m_batchSize = 0
            wakeUpServerThroughBuffer()
        }
    }
}
