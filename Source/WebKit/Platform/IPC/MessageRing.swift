// Copyright (C) 2010-2018 Apple Inc. All rights reserved.
// Copyright (C) 2010 Nokia Corporation and/or its subsidiary(-ies)
// Portions Copyright (c) 2010 Motorola Mobility, Inc. All rights reserved.
// Copyright (C) 2017 Sony Interactive Entertainment Inc.
// Copyright (C) 2010-2016 Apple Inc. All rights reserved.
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

/// A move-only value with a null value, which fills the free slots of a MessageRing.
protocol MessageRingElement: ~Copyable {
    static func null() -> Self
    func isNull() -> Bool
}

/// A received message's decoder, held by one owner.
///
/// It moves between holders by swap, which costs no reference count traffic. A null holder has no decoder.
struct ReceivedDecoder: ~Copyable, MessageRingElement {
    private var value: IPC.Decoder?

    init() {
    }

    init(_ decoder: IPC.Decoder) {
        value = decoder
    }

    static func null() -> Self { Self() }

    func isNull() -> Bool {
        value == nil
    }

    /// The decoder of a holder that is not null.
    var decoder: IPC.Decoder {
        guard let value else {
            preconditionFailure()
        }
        return value
    }

    /// The decoder, or nil for a null holder.
    var decoderIfAny: IPC.Decoder? {
        value
    }

    func header() -> IPC.DecoderHeader {
        decoder.headerCopy()
    }

    /// Takes the decoder of a holder that is not null, leaving it null.
    @discardableResult
    mutating func take() -> IPC.Decoder {
        guard let decoder = value.take() else {
            preconditionFailure()
        }
        return decoder
    }

    /// Moves the decoder, if any, to a C++ owner, leaving the holder null.
    mutating func takeForCxx() -> IPC.DecoderRefPtr {
        IPC.DecoderRefPtr(value.take())
    }
}

#if canImport(Darwin)
extension IPC.OutgoingMachMessage: MessageRingElement {
    static func null() -> Self { Self() }
}
#endif

// FIXME: (rdar://151276000) withLock cannot take a value from outside its closure into the state, or return one taken
// from it, so elements move in and out of the ring only by swap.
/// A ring buffer that grows by doubling.
///
/// Slots outside [head, head + count) hold null elements, so the storage grow() frees holds only nulls.
struct MessageRing<Element: MessageRingElement & ~Copyable>: ~Copyable {
    private var storage: UniqueArray<Element>
    private var head = 0
    private(set) var count = 0

    /// A capacity of 0 makes the storage on the first append; any other capacity is a power of two.
    init(capacity: Int = 0) {
        precondition(capacity >= 0 && capacity.nonzeroBitCount <= 1)
        storage = Self.nullFilledStorage(capacity)
    }

    var isEmpty: Bool { count == 0 }

    private static var minimumCapacity: Int { 16 }

    private static func nullFilledStorage(_ capacity: Int) -> UniqueArray<Element> {
        var storage = UniqueArray<Element>(capacity: capacity)
        for _ in 0..<capacity {
            storage.append(Element.null())
        }
        return storage
    }

    private func slot(_ offset: Int) -> Int {
        (head + offset) & (storage.count - 1)
    }

    /// The slot after the last element, growing the storage if it is full.
    @inline(always)
    private mutating func nextFreeSlot() -> Int {
        if count == storage.count {
            grow()
        }
        return slot(count)
    }

    private mutating func advanceHead() {
        head = (head + 1) & (storage.count - 1)
        count -= 1
    }

    @inline(never)
    private mutating func grow() {
        var grown = Self.nullFilledStorage(storage.isEmpty ? Self.minimumCapacity : storage.count * 2)
        for offset in 0..<count {
            swap(&grown[offset], &storage[slot(offset)])
        }
        swap(&storage, &grown)
        head = 0
    }

    /// Takes a non-null element, leaving `element` null.
    @inline(always)
    mutating func append(from element: inout Element) {
        precondition(!element.isNull())
        let index = nextFreeSlot()
        swap(&storage[index], &element)
        count += 1
    }

    /// Moves the first element into `element`, which must be null.
    @inline(always)
    mutating func popFirst(into element: inout Element) {
        precondition(count > 0 && element.isNull())
        swap(&storage[head], &element)
        advanceHead()
    }

    mutating func moveFirst(to other: inout MessageRing<Element>) {
        precondition(count > 0)
        let index = other.nextFreeSlot()
        swap(&storage[head], &other.storage[index])
        advanceHead()
        other.count += 1
    }

    @inline(always)
    mutating func moveAll(to other: inout MessageRing<Element>) {
        while count > 0 {
            moveFirst(to: &other)
        }
    }

    /// Moves the element at `offset` into `element`, which must be null, keeping the order of the rest.
    mutating func remove(at offset: Int, into element: inout Element) {
        precondition(offset < count && element.isNull())
        var index = count - 1
        swap(&storage[slot(index)], &element)
        while index > offset {
            index -= 1
            swap(&storage[slot(index)], &element)
        }
        count -= 1
    }

    /// Offers each element in order to `body`; the ones it leaves null leave the ring, the rest keep their order.
    mutating func removeTaken(_ body: (inout Element) -> Void) {
        var kept = 0
        for offset in 0..<count {
            body(&storage[slot(offset)])
            if !storage[slot(offset)].isNull() {
                if kept != offset {
                    storage.swapAt(slot(kept), slot(offset))
                }
                kept += 1
            }
        }
        count = kept
    }

    /// Destroys every element here.
    mutating func removeAll() {
        while count > 0 {
            storage[head] = Element.null()
            advanceHead()
        }
    }
}

@available(*, unavailable)
extension MessageRing: Sendable {
}

extension MessageRing where Element == ReceivedDecoder {
    func header(at offset: Int) -> IPC.DecoderHeader {
        precondition(offset < count)
        return storage[slot(offset)].header()
    }
}

#if canImport(Darwin)
/// While the connection queue sends the first message, its slot is null and still counted.
extension MessageRing where Element == IPC.OutgoingMachMessage {
    /// Moves the first message into `message`, which must be null, leaving its slot null and counted.
    @inline(always)
    mutating func takeFirst(into message: inout IPC.OutgoingMachMessage) {
        precondition(count > 0 && message.isNull() && !storage[head].isNull())
        swap(&storage[head], &message)
    }

    private var firstIsTaken: Bool { count > 0 && storage[head].isNull() }

    /// Puts `message` back in the first slot if takeFirst left it null; otherwise (the ring was cleared since) leaves
    /// `message` as it is.
    @inline(always)
    mutating func returnFirst(from message: inout IPC.OutgoingMachMessage) {
        guard firstIsTaken else {
            return
        }
        swap(&storage[head], &message)
    }

    /// Removes the first slot if takeFirst left it null, and nothing else.
    @inline(always)
    mutating func removeTakenFirst() {
        guard firstIsTaken else {
            return
        }
        advanceHead()
    }

    /// The name of the message at `offset`; nil for the slot of the message being sent.
    func messageName(at offset: Int) -> IPC.MessageName? {
        precondition(offset < count)
        let index = slot(offset)
        return storage[index].isNull() ? nil : storage[index].messageName()
    }
}
#endif

extension MessageRing where Element == ConnectionAndIncomingMessage {
    /// Queues a non-null decoder for the connection, leaving `decoder` null.
    @inline(always)
    mutating func append(_ decoder: inout ReceivedDecoder, for connection: consuming IPC.Connection) {
        precondition(!decoder.isNull())
        let index = nextFreeSlot()
        swap(&storage[index].message, &decoder)
        storage[index].set(connection)
        count += 1
    }

    /// Queues the first decoder of `ring` for the connection.
    @inline(always)
    mutating func append(
        takingFirstOf ring: inout MessageRing<ReceivedDecoder>,
        for connection: consuming IPC.Connection
    ) {
        let index = nextFreeSlot()
        ring.popFirst(into: &storage[index].message)
        storage[index].set(connection)
        count += 1
    }

    /// Moves the entries for the connection to the end of `other`, in order; the rest keep their order here.
    @inline(always)
    mutating func move(for connectionIdentifier: UInt64, to other: inout MessageRing<Element>) {
        removeTaken { entry in
            if entry.isFor(connectionIdentifier) {
                other.append(from: &entry)
            }
        }
    }

    /// Offers each message for the connection in order to `body`; an entry whose message it takes (leaving null) is
    /// destroyed here, and the rest keep their order.
    mutating func removeTaken(for connectionIdentifier: UInt64, _ body: (inout ReceivedDecoder) -> Void) {
        removeTaken { entry in
            if entry.isFor(connectionIdentifier) {
                body(&entry.message)
            }
            if entry.message.isNull() {
                entry = ConnectionAndIncomingMessage()
            }
        }
    }

    func containsMessage(withIdentifier identifier: UInt64) -> Bool {
        (0..<count).contains { storage[slot($0)].identifier == identifier }
    }

    var lastMessageIdentifier: UInt64? {
        isEmpty ? nil : storage[slot(count - 1)].identifier
    }
}
