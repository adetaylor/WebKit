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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes

// The compiler's large integer tables live in Vectors, so that their memory comes from, and goes back to,
// fastMalloc. The tables are not copyable: a Vector held in a copyable struct is copied whole wherever an
// Array would share its buffer. Elements are read and written through typed spans.

// MARK: ByteVector

/// Bytes in a Vector, appended a span at a time, that become the Vector the compiled rule list holds.
struct ByteVector: ~Copyable {
    private var storage = WebCore.ContentExtensions.DFABytecodeSink()

    private(set) var count = 0

    init() {}

    var span: Span<UInt8> {
        @_lifetime(borrow self)
        borrowing get {
            let elements: Span<UInt8> = storage.bytecode.span()
            return elements
        }
    }

    var mutableSpan: MutableSpan<UInt8> {
        @_lifetime(&self)
        mutating get {
            let elements: MutableSpan<UInt8> = storage.bytecode.mutableSpan()
            return elements
        }
    }

    mutating func append(_ byte: UInt8) {
        storage.bytecode.append(consuming: byte)
        count += 1
    }

    /// Makes the array `count` zero bytes, keeping its storage where it holds them.
    mutating func replaceAllWithZeroes(count: Int) {
        storage.bytecode.fill(0, count)
        self.count = count
    }

    mutating func append(contentsOf bytes: Span<UInt8>) {
        // An empty Span traps where it becomes a std::span.
        if !bytes.isEmpty {
            storage.add(bytes)
            count += bytes.count
        }
    }

    /// The Vector of the bytes, which leaves with no copy.
    consuming func take() -> WebCore.ContentExtensions.DFABytecodeVector {
        var bytes = self
        return bytes.storage.take()
    }
}

// MARK: UInt32Vector

/// A table of UInt32 in a Vector.
struct UInt32Vector: ~Copyable {
    private var storage = WebCore.ContentExtensions.ActionIndices()

    init() {}

    init(repeating value: UInt32, count: Int) {
        // Growing a Vector leaves integers uninitialized; fill writes every element.
        storage.fill(value, count)
    }

    init(_ range: Range<UInt32>) {
        self.init(repeating: 0, count: range.count)
        var elements = mutableSpan
        for index in elements.indices {
            elements[index] = range.lowerBound + UInt32(index)
        }
    }

    var count: Int { span.count }
    var indices: Range<Int> { 0..<count }

    var span: Span<UInt32> {
        @_lifetime(borrow self)
        borrowing get {
            let elements: Span<UInt32> = storage.span()
            return elements
        }
    }

    var mutableSpan: MutableSpan<UInt32> {
        @_lifetime(&self)
        mutating get {
            let elements: MutableSpan<UInt32> = storage.mutableSpan()
            return elements
        }
    }

    mutating func reserveCapacity(_ capacity: Int) {
        storage.reserveCapacity(capacity)
    }

    mutating func append(_ value: UInt32) {
        storage.append(consuming: value)
    }

    /// Empties the table and keeps its capacity.
    mutating func removeAll() {
        storage.shrink(0)
    }

    /// Gives back the capacity past the count.
    mutating func shrinkToFit() {
        storage.shrinkToFit()
    }

    subscript(index: Int) -> UInt32 {
        get { span[index] }
        set {
            var elements = mutableSpan
            elements[index] = newValue
        }
    }
}

// MARK: UInt64Vector

/// A table of UInt64 in a Vector, appended to, read and overwritten.
struct UInt64Vector: ~Copyable {
    private var storage = WebCore.ContentExtensions.ActionLocations()

    init() {}

    var count: Int { span.count }

    var span: Span<UInt64> {
        @_lifetime(borrow self)
        borrowing get {
            let elements: Span<UInt64> = storage.span()
            return elements
        }
    }

    var mutableSpan: MutableSpan<UInt64> {
        @_lifetime(&self)
        mutating get {
            let elements: MutableSpan<UInt64> = storage.mutableSpan()
            return elements
        }
    }

    mutating func reserveCapacity(_ capacity: Int) {
        storage.reserveCapacity(capacity)
    }

    mutating func append(_ value: UInt64) {
        storage.append(consuming: value)
    }
}

// MARK: CharRangeVector

/// A table of character ranges in a Vector of bytes, each range its first and last character, two bytes per range.
struct CharRangeVector: ~Copyable {
    private var storage = WebCore.ContentExtensions.DFABytecodeVector()

    init() {}

    var count: Int { span.count / 2 }

    private var span: Span<UInt8> {
        @_lifetime(borrow self)
        borrowing get {
            let elements: Span<UInt8> = storage.span()
            return elements
        }
    }

    mutating func append(_ range: CharRange) {
        storage.append(consuming: range.first)
        storage.append(consuming: range.last)
    }

    subscript(index: Int) -> CharRange {
        @inline(always)
        get {
            let bytes = span
            return CharRange(first: bytes[2 * index], last: bytes[2 * index + 1])
        }
        set {
            var bytes: MutableSpan<UInt8> = storage.mutableSpan()
            bytes[2 * index] = newValue.first
            bytes[2 * index + 1] = newValue.last
        }
    }
}

// MARK: StringVector

/// WTF strings in a Vector: each is the string it was appended as, its characters never copied.
struct StringVector: ~Copyable {
    private var storage = WebCore.ContentExtensions.RuleListStringVector()

    init() {}

    var count: Int { span.count }

    var span: Span<WTF.String> {
        @_lifetime(borrow self)
        borrowing get {
            let elements: Span<WTF.String> = storage.span()
            return elements
        }
    }

    mutating func reserveCapacity(_ capacity: Int) {
        storage.reserveCapacity(capacity)
    }

    mutating func append(_ string: consuming WTF.String) {
        storage.append(consuming: string)
    }

    subscript(index: Int) -> WTF.String {
        span[index]
    }
}
