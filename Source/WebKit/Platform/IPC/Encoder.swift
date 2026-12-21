// Copyright (C) 2010-2020 Apple Inc. All rights reserved.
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

// Encoder::reserve's new capacity for `size` bytes: `oldCapacity` doubled until it holds `size`, and a capacity above
// `maximumInlineBodySize` rounded up to a multiple of `pageSize`.
#if WTF_PLATFORM_COCOA
@used
@_expose(Cxx)
func encoderGrownCapacity(_ oldCapacity: UInt, _ size: UInt, _ maximumInlineBodySize: UInt, _ pageSize: UInt) -> UInt {
    var newCapacity = doubledCapacity(oldCapacity * 2, size)
    if newCapacity > maximumInlineBodySize {
        newCapacity = roundedUp(newCapacity, pageSize)
    }
    return newCapacity
}
#endif

// Encoder::reserve's new capacity for `size` bytes: `oldCapacity` doubled, rounded up to a multiple of `alignment`, then
// doubled until it holds `size`.
@used
@_expose(Cxx)
func encoderGrownCapacity(_ oldCapacity: UInt, _ size: UInt, _ alignment: UInt) -> UInt {
    doubledCapacity(roundedUp(oldCapacity * 2, alignment), size)
}

/// Verifies zero-capacity and overflow-aligned growth paths for IPC encoder reservation.
@used
@_expose(Cxx)
public func testEncoderGrownCapacityFromZeroForTesting() -> Bool {
    #if WTF_PLATFORM_COCOA
    guard encoderGrownCapacity(0, 64, 4096, 16_384) == 64,
        encoderGrownCapacity(0, 64, 512, 4096) == 64,
        encoderGrownCapacity(0, 600, 512, 4096) == 4096,
        encoderGrownCapacity(0, 64, 0, 4096) == 4096
    else {
        return false
    }
    #endif
    return encoderGrownCapacity(0, 64, 4096) == 64
        && encoderGrownCapacity(1, 64, 4096) == 4096
}

private func roundedUp(_ capacity: UInt, _ alignment: UInt) -> UInt {
    assert(alignment.nonzeroBitCount == 1)
    return (capacity + (alignment - 1)) & ~(alignment - 1)
}

private func doubledCapacity(_ capacity: UInt, _ size: UInt) -> UInt {
    var newCapacity = max(capacity, 1)
    while newCapacity < size {
        newCapacity *= 2
    }
    return newCapacity
}

// Encoder::setShouldDispatchMessageWhenWaitingForSyncReply's flags: `flags` with the two dispatch bits that `mode` sets.
// FIXME: (rdar://170854276) Swift cannot spell OptionSet<MessageFlags>, so the flags cross as their raw bits.
@_expose(Cxx)
func messageFlagsSettingDispatchWhenWaiting(_ flags: UInt8, _ mode: IPC.ShouldDispatchWhenWaitingForSyncReply) -> UInt8 {
    var messageFlags = MessageFlagSet(rawValue: flags)
    switch mode {
    case .No:
        messageFlags.remove(.dispatchMessageWhenWaitingForSyncReply)
        messageFlags.remove(.dispatchMessageWhenWaitingForUnboundedSyncReply)
    case .Yes:
        messageFlags.insert(.dispatchMessageWhenWaitingForSyncReply)
        messageFlags.remove(.dispatchMessageWhenWaitingForUnboundedSyncReply)
    case .YesDuringUnboundedIPC:
        messageFlags.remove(.dispatchMessageWhenWaitingForSyncReply)
        messageFlags.insert(.dispatchMessageWhenWaitingForUnboundedSyncReply)
    @unknown default:
        break
    }
    return messageFlags.rawValue
}
