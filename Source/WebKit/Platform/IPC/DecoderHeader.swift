// Copyright (C) 2010-2023 Apple Inc. All rights reserved.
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

// FIXME: Take the bytes as a Span when Swift can receive a std::span safely (rdar://186723514).
// Decodes a message's header for Decoder's constructors: the flags (not in a stream), the name, the destination
// (not in a stream, where the caller gives it), and the sync request or async reply ID. Each field is aligned to its
// address, so `misalignment` is the message's address modulo 8. A field decoded before a failure keeps its value.
//
// `bytes` is a copy of the message's first bytes on the stack of the Decoder constructor that calls this
// (Decoder.cpp parseHeader), which nothing else holds or writes during the call. UInt8 has no invalid bit patterns.
@_expose(Cxx)
func parseMessageHeader(
    _ bytes: IPC.DecoderHeaderBytes,
    _ misalignment: Int,
    _ isStream: Bool,
    _ streamDestinationID: UInt64
) -> IPC.DecoderHeader {
    // Safety: see the comment above the function.
    let header = unsafe Span<UInt8>(_unsafeCxxSpan: bytes)
    var result = IPC.DecoderHeader()
    var position = 0
    if isStream {
        result.destinationID = streamDestinationID
        guard isValidDestinationID(streamDestinationID) else {
            return result
        }
    } else {
        guard misalignment == 0, let flags = header.load(UInt8.self, &position, misalignment), IPC.isValidMessageFlags(flags) else {
            return result
        }
        result.messageFlags = flags
    }

    guard let rawName = header.load(UInt16.self, &position, misalignment), rawName <= IPC.MessageName.Last.rawValue,
        let name = IPC.MessageName(rawValue: rawName)
    else {
        return result
    }
    result.messageName = name

    if !isStream {
        guard let destinationID = header.load(UInt64.self, &position, misalignment), isValidDestinationID(destinationID) else {
            return result
        }
        result.destinationID = destinationID
    }

    if IPC.messageIsAsyncWithReply(result.messageName) || IPC.messageIsSync(result.messageName) {
        guard let replyID = header.load(UInt64.self, &position, misalignment), isValidIdentifier(replyID) else {
            return result
        }
        result.replyID = replyID
    }
    result.argumentsOffset = position
    result.isValid = true
    return result
}

extension IPC.DecoderHeader {
    var destinationIsValidIdentifier: Bool {
        isValidIdentifier(destinationID)
    }

    var shouldDispatchMessageWhenWaitingForSyncReply: IPC.ShouldDispatchWhenWaitingForSyncReply {
        let flags = MessageFlagSet(rawValue: messageFlags)
        if flags.contains(.dispatchMessageWhenWaitingForSyncReply) {
            return .Yes
        }
        if flags.contains(.dispatchMessageWhenWaitingForUnboundedSyncReply) {
            return .YesDuringUnboundedIPC
        }
        return .No
    }

    var shouldMaintainOrderingWithAsyncMessages: Bool {
        MessageFlagSet(rawValue: messageFlags).contains(.maintainOrderingWithAsyncMessages)
    }

    var shouldUseFullySynchronousModeForTesting: Bool {
        MessageFlagSet(rawValue: messageFlags).contains(.useFullySynchronousModeForTesting)
    }
}

// FIXME: (rdar://170854276) Swift cannot spell OptionSet<MessageFlags>, so it reads and sets the flags through this.
// The flags that Decoder and Encoder hold, over the raw bits that reach Swift. The flags are computed, so that each
// inlines to its bits on the per-message paths: as `static let`s, each would be initialized through swift_once.
struct MessageFlagSet: OptionSet {
    static var dispatchMessageWhenWaitingForSyncReply: Self { Self(.DispatchMessageWhenWaitingForSyncReply) }
    static var dispatchMessageWhenWaitingForUnboundedSyncReply: Self { Self(.DispatchMessageWhenWaitingForUnboundedSyncReply) }
    static var maintainOrderingWithAsyncMessages: Self { Self(.MaintainOrderingWithAsyncMessages) }
    static var useFullySynchronousModeForTesting: Self { Self(.UseFullySynchronousModeForTesting) }

    let rawValue: UInt8

    init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    private init(_ flag: IPC.MessageFlags) {
        rawValue = flag.rawValue
    }
}

// FIXME: (rdar://186220315) Swift imports no public member of a class whose destructor is protected, so this copies
// ObjectIdentifierGenericBase::isValidIdentifier.
private func isValidIdentifier(_ identifier: UInt64) -> Bool {
    identifier != 0 && identifier != UInt64.max
}

// 0 is a valid destination, but the hash table's deleted value is not.
private func isValidDestinationID(_ identifier: UInt64) -> Bool {
    identifier == 0 || isValidIdentifier(identifier)
}

extension Span where Element == UInt8 {
    // Decoder::decodeSpan of one `T`, read in the host's byte order.
    fileprivate func load<T: FixedWidthInteger & UnsignedInteger>(
        _: T.Type,
        _ position: inout Int,
        _ misalignment: Int
    ) -> T? {
        let size = MemoryLayout<T>.size
        let aligned = (misalignment + position + size - 1) / size * size - misalignment
        guard aligned <= count, count - aligned >= size else {
            return nil
        }
        var value: T = 0
        for index in 0..<size {
            value |= T(self[aligned + index]) << (8 * index)
        }
        position = aligned + size
        return T(littleEndian: value)
    }
}
