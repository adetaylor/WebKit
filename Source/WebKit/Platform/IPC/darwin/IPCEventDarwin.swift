// Copyright (C) 2023 Apple Inc. All rights reserved.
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

import Darwin
import WebKit_Platform_IPC

// IPC::Event's operations, for its C++ members.
extension IPC {
    @cxx
    @implementation
    static func waitEventPort(_ port: mach_port_t) -> IPC.EventWaitResult {
        receiveEvent(port, mach_msg_option_t(MACH_RCV_MSG), mach_msg_timeout_t(MACH_MSG_TIMEOUT_NONE))
    }

    @cxx
    @implementation
    static func waitForEventPort(_ port: mach_port_t, _ timeout: IPC.Timeout) -> IPC.EventWaitResult {
        receiveEvent(port, mach_msg_option_t(MACH_RCV_MSG | MACH_RCV_TIMEOUT), machMessageTimeout(timeout))
    }
}

// Receives the inline body message from Signal::signal(), or the no-senders notification. The storage is 64 bytes, the
// size of a mach_no_senders_notification_t and a mach_msg_trailer_t: a too small receive buffer would make mach_msg()
// destroy the notification and return MACH_RCV_TOO_LARGE, and the next wait would then block forever.
private func receiveEvent(
    _ port: mach_port_t,
    _ options: mach_msg_option_t,
    _ timeoutMilliseconds: mach_msg_timeout_t
) -> IPC.EventWaitResult {
    var storage = InlineArray<16, UInt32>(repeating: 0)
    var message = storage.mutableSpan
    guard IPC.receiveMachMessageBytes(&message, options, port, timeoutMilliseconds) == MACH_MSG_SUCCESS else {
        return .Failed
    }
    // The no-senders notification is sent only once.
    guard message.bytes.load(fromByteOffset: MachMessageLayout.id, as: mach_msg_id_t.self) == IPC.webkitMachMessageID else {
        return .PeerDied
    }
    return .Signaled
}
