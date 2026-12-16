// Copyright (C) 2016-2017, 2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

// Binary reader and LEB128 decoder for WebAssembly modules, sections, and function bodies.

#if _pointerBitWidth(_64)

struct WasmBinaryReader: ~Escapable {
    let source: Span<UInt8>
    private(set) var offset: Int

    @_lifetime(copy source)
    init(source: Span<UInt8>, offset: Int = 0) {
        precondition(offset >= 0 && offset <= source.count)
        self.source = source
        self.offset = offset
    }

    @inline(always)
    var remainingCount: Int {
        // Structural invariant: 0 <= offset <= source.count.
        source.count &- offset
    }

    @inline(always)
    var isAtEnd: Bool {
        offset == source.count
    }

    @inline(always)
    mutating func advance(to newOffset: Int) {
        precondition(newOffset >= offset && newOffset <= source.count)
        offset = newOffset
    }

    @inline(always)
    mutating func rewind(to newOffset: Int) {
        precondition(newOffset >= 0 && newOffset <= offset)
        offset = newOffset
    }

    @inline(always)
    mutating func skip(_ count: Int) {
        precondition(count >= 0 && count <= remainingCount)
        // count <= source.count - offset guarantees offset + count <= source.count <= Int.max.
        offset &+= count
    }

    // MARK: - Fixed-Width Readers

    @inline(always)
    func peekUInt8() -> UInt8? {
        guard offset < source.count else { return nil }
        return source[offset]
    }

    @inline(always)
    mutating func parseUInt8() -> UInt8? {
        guard offset < source.count else { return nil }
        let value = source[offset]
        // offset < source.count <= Int.max, so adding 1 cannot overflow.
        offset &+= 1
        return value
    }

    @inline(always)
    mutating func parseUInt32() -> UInt32? {
        guard remainingCount >= 4 else { return nil }
        let value = UInt32(littleEndian: source.bytes.load(fromByteOffset: offset, as: UInt32.self))
        // remainingCount >= 4 guarantees offset + 4 <= source.count <= Int.max.
        offset &+= 4
        return value
    }

    @inline(always)
    mutating func parseUInt64() -> UInt64? {
        guard remainingCount >= 8 else { return nil }
        let value = UInt64(littleEndian: source.bytes.load(fromByteOffset: offset, as: UInt64.self))
        // remainingCount >= 8 guarantees offset + 8 <= source.count <= Int.max.
        offset &+= 8
        return value
    }

    @inline(always)
    mutating func parseImmByteArray16() -> (UInt64, UInt64)? {
        guard remainingCount >= 16 else { return nil }
        let low = UInt64(littleEndian: source.bytes.load(fromByteOffset: offset, as: UInt64.self))
        // remainingCount >= 16 guarantees offset + 8 and offset + 16 <= source.count <= Int.max.
        let high = UInt64(littleEndian: source.bytes.load(fromByteOffset: offset &+ 8, as: UInt64.self))
        offset &+= 16
        return (low, high)
    }

    // MARK: - 7-Bit & 1-Bit Readers

    // Advance past the byte before validating sign-extension bits so error offsets include the rejected byte.
    @inline(always)
    mutating func parseInt7() -> Int8? {
        guard offset < source.count else { return nil }
        let v = source[offset]
        // offset < source.count <= Int.max, so adding 1 cannot overflow.
        offset &+= 1
        guard (v & 0x80) == 0 else { return nil }
        return Int8(bitPattern: (v & 0x40) != 0 ? (v | 0x80) : v)
    }

    @inline(always)
    func peekInt7() -> Int8? {
        guard offset < source.count else { return nil }
        let v = source[offset]
        guard (v & 0x80) == 0 else { return nil }
        return Int8(bitPattern: (v & 0x40) != 0 ? (v | 0x80) : v)
    }

    @inline(always)
    mutating func parseUInt7() -> UInt8? {
        guard offset < source.count else { return nil }
        let value = source[offset]
        // offset < source.count <= Int.max, so adding 1 cannot overflow.
        offset &+= 1
        guard value < 0x80 else { return nil }
        return value
    }

    @inline(always)
    mutating func parseVarUInt1() -> UInt8? {
        guard let temp = parseVarUInt32() else { return nil }
        guard temp <= 1 else { return nil }
        return UInt8(truncatingIfNeeded: temp)
    }

    // Advances offset via parseUInt7 even when the decoded value is out of range for ExternalKind.
    @inline(always)
    mutating func parseExternalKind() -> UInt8? {
        guard let value = parseUInt7() else { return nil }
        // ExternalKind values: Function (0), Table (1), Memory (2), Global (3), Exception (4).
        guard value <= 4 else { return nil }
        return value
    }

    // MARK: - LEB128 Decoders

    @inline(always)
    mutating func parseVarUInt32() -> UInt32? {
        guard offset < source.count else { return nil }
        let firstByte = source[offset]
        if (firstByte & 0x80) == 0 {
            // offset < source.count <= Int.max, so adding 1 cannot overflow.
            offset &+= 1
            return UInt32(firstByte)
        }
        return parseVarUInt32MultiByte()
    }

    @inline(always)
    mutating func peekVarUInt32() -> UInt32? {
        let savedOffset = offset
        let result = parseVarUInt32()
        offset = savedOffset
        return result
    }

    @inline(always)
    mutating func parseVarInt32() -> Int32? {
        guard offset < source.count else { return nil }
        let firstByte = source[offset]
        if (firstByte & 0x80) == 0 {
            // offset < source.count <= Int.max, so adding 1 cannot overflow.
            offset &+= 1
            return Int32(Int8(bitPattern: firstByte &<< 1) &>> 1)
        }
        return parseVarInt32MultiByte()
    }

    @inline(always)
    mutating func parseVarUInt64() -> UInt64? {
        guard offset < source.count else { return nil }
        let firstByte = source[offset]
        if (firstByte & 0x80) == 0 {
            // offset < source.count <= Int.max, so adding 1 cannot overflow.
            offset &+= 1
            return UInt64(firstByte)
        }
        return parseVarUInt64MultiByte()
    }

    @inline(always)
    mutating func parseVarInt64() -> Int64? {
        guard offset < source.count else { return nil }
        let firstByte = source[offset]
        if (firstByte & 0x80) == 0 {
            // offset < source.count <= Int.max, so adding 1 cannot overflow.
            offset &+= 1
            return Int64(Int8(bitPattern: firstByte &<< 1) &>> 1)
        }
        return parseVarInt64MultiByte()
    }

    // MARK: - Byte & UTF-8 String Consumers

    @inline(always)
    mutating func consumeBytes(_ count: Int) -> Range<Int>? {
        guard count >= 0, remainingCount >= count else { return nil }
        let start = offset
        // remainingCount >= count guarantees offset + count <= source.count <= Int.max.
        offset &+= count
        return start..<offset
    }

    // Validates `byteLength` UTF-8 bytes at the current offset and returns their range in `source`
    // without allocating. Leaves `offset` unchanged on failure.
    mutating func consumeUTF8Range(_ byteLength: UInt32) -> Range<Int>? {
        if byteLength == 0 {
            return offset..<offset
        }
        guard let count = Int(exactly: byteLength), remainingCount >= count else { return nil }
        // remainingCount >= count guarantees offset + count <= source.count <= Int.max.
        let end = offset &+ count
        guard Self.isValidUTF8(source.extracting(offset..<end)) else { return nil }
        let start = offset
        offset = end
        return start..<end
    }

    // MARK: - Multi-Byte LEB128 Helpers

    @inline(always)
    private static func gatherLEBPayloads(_ bytes: UInt64) -> UInt64 {
        var result: UInt64 = 0
        result |= bytes & 0x0000_0000_0000_007F
        result |= (bytes &>> 1) & (0x7F << 7)
        result |= (bytes &>> 2) & (0x7F << 14)
        result |= (bytes &>> 3) & (0x7F << 21)
        result |= (bytes &>> 4) & (0x7F << 28)
        result |= (bytes &>> 5) & (0x7F << 35)
        result |= (bytes &>> 6) & (0x7F << 42)
        result |= (bytes &>> 7) & (0x7F << 49)
        return result
    }

    @inline(always)
    private static func isValidSignedLastByte(_ byte: UInt8, shiftedMask: UInt8) -> Bool {
        if (byte & 0x40) == 0 {
            return (byte & shiftedMask) == 0
        }
        return (UInt8(truncatingIfNeeded: ~(byte | 0x80)) & shiftedMask) == 0
    }

    @inline(always)
    private func loadLEBWindow() -> (window: UInt64, terminators: UInt64, length: Int)? {
        guard remainingCount >= 8 else { return nil }
        let window = UInt64(littleEndian: source.bytes.load(fromByteOffset: offset, as: UInt64.self))
        var terminators = ~window & 0x8080_8080_8080_8080
        guard terminators != 0 else { return nil }
        // Isolate the lowest terminating byte; wrapping negation matches two's-complement unsigned -terminators.
        terminators &= 0 &- terminators
        // trailingZeroBitCount is in 7...63, so adding 1 cannot overflow.
        let length = (terminators.trailingZeroBitCount &+ 1) / 8
        return (window, terminators, length)
    }

    @inline(always)
    private static func unsignedWindowPayloads(window: UInt64, terminators: UInt64) -> UInt64 {
        // terminators is a non-zero power of two, so subtracting 1 produces a bitmask without underflow.
        window & (terminators &- 1)
    }

    @inline(always)
    private static func signedWindowPayloads(window: UInt64, terminators: UInt64) -> UInt64 {
        // terminators is a non-zero power of two, so subtracting 1 produces a bitmask without underflow.
        var payloadBytes = window & (terminators &- 1)
        // Fill the bits above the decoded value with its sign bit via two's-complement wrapping negation.
        payloadBytes |= 0 &- (window & (terminators &>> 1))
        return payloadBytes
    }

    @inline(never)
    private mutating func parseVarUInt32MultiByte() -> UInt32? {
        if let (window, terminators, length) = loadLEBWindow(), length <= 5 {
            let valid: Bool
            if length == 5 {
                let lastByte = UInt8(truncatingIfNeeded: window &>> 32)
                valid = (lastByte & 0xF0) == 0
            } else {
                valid = true
            }
            if valid {
                let payloadBytes = Self.unsignedWindowPayloads(window: window, terminators: terminators)
                // length <= 5 <= 8 <= remainingCount, so adding length cannot overflow.
                offset &+= length
                return UInt32(truncatingIfNeeded: Self.gatherLEBPayloads(payloadBytes))
            }
        }
        return decodeUInt32ByteLoop()
    }

    @inline(never)
    private mutating func parseVarInt32MultiByte() -> Int32? {
        if let (window, terminators, length) = loadLEBWindow(), length <= 5 {
            let valid: Bool
            if length == 5 {
                let lastByte = UInt8(truncatingIfNeeded: window &>> 32)
                valid = Self.isValidSignedLastByte(lastByte, shiftedMask: 0xF8)
            } else {
                valid = true
            }
            if valid {
                let payloadBytes = Self.signedWindowPayloads(window: window, terminators: terminators)
                // length <= 5 <= 8 <= remainingCount, so adding length cannot overflow.
                offset &+= length
                let value = Int64(bitPattern: Self.gatherLEBPayloads(payloadBytes) &<< 8) &>> 8
                return Int32(truncatingIfNeeded: value)
            }
        }
        return decodeInt32ByteLoop()
    }

    @inline(never)
    private mutating func parseVarUInt64MultiByte() -> UInt64? {
        if let (window, terminators, length) = loadLEBWindow() {
            let payloadBytes = Self.unsignedWindowPayloads(window: window, terminators: terminators)
            // length <= 8 <= remainingCount, so adding length cannot overflow.
            offset &+= length
            return Self.gatherLEBPayloads(payloadBytes)
        }
        return decodeUInt64ByteLoop()
    }

    @inline(never)
    private mutating func parseVarInt64MultiByte() -> Int64? {
        if let (window, terminators, length) = loadLEBWindow() {
            let payloadBytes = Self.signedWindowPayloads(window: window, terminators: terminators)
            // length <= 8 <= remainingCount, so adding length cannot overflow.
            offset &+= length
            return Int64(bitPattern: Self.gatherLEBPayloads(payloadBytes) &<< 8) &>> 8
        }
        return decodeInt64ByteLoop()
    }

    private mutating func decodeUInt32ByteLoop() -> UInt32? {
        var result: UInt32 = 0
        var shift: UInt32 = 0
        // Caller verified offset < source.count, so min(...) >= 1 and subtracting 1 cannot underflow.
        let last = min(5, remainingCount) &- 1
        var i = 0
        while true {
            let byte = source[offset]
            // i <= last < remainingCount, so adding 1 cannot overflow.
            offset &+= 1
            result |= UInt32(byte & 0x7F) &<< shift
            // Loop runs at most 5 times, so shift <= 35 cannot overflow.
            shift &+= 7
            if (byte & 0x80) == 0 {
                if i == 4 && (byte & 0xF0) != 0 {
                    return nil
                }
                return result
            }
            if i == last {
                return nil
            }
            // i < last <= 4, so adding 1 cannot overflow.
            i &+= 1
        }
    }

    private mutating func decodeInt32ByteLoop() -> Int32? {
        var result: UInt32 = 0
        var shift: UInt32 = 0
        // Caller verified offset < source.count, so min(...) >= 1 and subtracting 1 cannot underflow.
        let last = min(5, remainingCount) &- 1
        var byte: UInt8 = 0
        var i = 0
        while true {
            byte = source[offset]
            // i <= last < remainingCount, so adding 1 cannot overflow.
            offset &+= 1
            result |= UInt32(byte & 0x7F) &<< shift
            // Loop runs at most 5 times, so shift <= 35 cannot overflow.
            shift &+= 7
            if (byte & 0x80) == 0 {
                if i == 4 && !Self.isValidSignedLastByte(byte, shiftedMask: 0xF8) {
                    return nil
                }
                break
            }
            if i == last {
                return nil
            }
            // i < last <= 4, so adding 1 cannot overflow.
            i &+= 1
        }
        if shift < 32 && (byte & 0x40) != 0 {
            result |= (~UInt32(0)) &<< shift
        }
        return Int32(bitPattern: result)
    }

    private mutating func decodeUInt64ByteLoop() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        // Caller verified offset < source.count, so min(...) >= 1 and subtracting 1 cannot underflow.
        let last = min(10, remainingCount) &- 1
        var i = 0
        while true {
            let byte = source[offset]
            // i <= last < remainingCount, so adding 1 cannot overflow.
            offset &+= 1
            result |= UInt64(byte & 0x7F) &<< shift
            // Loop runs at most 10 times, so shift <= 70 cannot overflow.
            shift &+= 7
            if (byte & 0x80) == 0 {
                if i == 9 && (byte & 0xFE) != 0 {
                    return nil
                }
                return result
            }
            if i == last {
                return nil
            }
            // i < last <= 9, so adding 1 cannot overflow.
            i &+= 1
        }
    }

    private mutating func decodeInt64ByteLoop() -> Int64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        // Caller verified offset < source.count, so min(...) >= 1 and subtracting 1 cannot underflow.
        let last = min(10, remainingCount) &- 1
        var byte: UInt8 = 0
        var i = 0
        while true {
            byte = source[offset]
            // i <= last < remainingCount, so adding 1 cannot overflow.
            offset &+= 1
            result |= UInt64(byte & 0x7F) &<< shift
            // Loop runs at most 10 times, so shift <= 70 cannot overflow.
            shift &+= 7
            if (byte & 0x80) == 0 {
                if i == 9 && !Self.isValidSignedLastByte(byte, shiftedMask: 0xFF) {
                    return nil
                }
                break
            }
            if i == last {
                return nil
            }
            // i < last <= 9, so adding 1 cannot overflow.
            i &+= 1
        }
        if shift < 64 && (byte & 0x40) != 0 {
            result |= (~UInt64(0)) &<< shift
        }
        return Int64(bitPattern: result)
    }

    // MARK: - Strict RFC 3629 UTF-8 Validation

    /// Validates that `bytes` is well-formed UTF-8, matching `WTF::Unicode::checkUTF8WithoutUTF16Length`
    /// (rejecting overlong sequences, UTF-16 surrogates, code points above U+10FFFF, truncated sequences,
    /// and stray continuation bytes).
    static func isValidUTF8(_ bytes: Span<UInt8>) -> Bool {
        var i = 0
        let end = bytes.count
        let raw = bytes.bytes
        let asciiMask16 = SIMD2<UInt64>(repeating: 0x8080_8080_8080_8080)
        while i < end {
            // Loop invariant: 0 <= i <= end.
            while end &- i >= 16 {
                let vec = raw.load(fromByteOffset: i, as: SIMD2<UInt64>.self)
                if (vec & asciiMask16) != .zero {
                    break
                }
                // end - i >= 16 guarantees i + 16 <= end <= Int.max.
                i &+= 16
            }
            if end &- i >= 8 {
                let word = raw.load(fromByteOffset: i, as: UInt64.self)
                if (word & 0x8080_8080_8080_8080) == 0 {
                    // end - i >= 8 guarantees i + 8 <= end <= Int.max.
                    i &+= 8
                }
            }
            if end &- i >= 4 {
                let word = raw.load(fromByteOffset: i, as: UInt32.self)
                if (word & 0x8080_8080) == 0 {
                    // end - i >= 4 guarantees i + 4 <= end <= Int.max.
                    i &+= 4
                }
            }
            if i >= end {
                break
            }

            let b0 = bytes[i]
            if b0 < 0x80 {
                // i < end <= Int.max, so adding 1 cannot overflow.
                i &+= 1
                continue
            }
            if b0 < 0xC2 {
                return false
            }
            if b0 < 0xE0 {
                // i < end, so end - i is non-negative and checking >= 2 bounds i + 1 and i + 2.
                guard end &- i >= 2 else { return false }
                let b1 = bytes[i &+ 1]
                guard (b1 & 0xC0) == 0x80 else { return false }
                i &+= 2
            } else if b0 < 0xF0 {
                // i < end, so end - i is non-negative and checking >= 3 bounds i + 1..3.
                guard end &- i >= 3 else { return false }
                let b1 = bytes[i &+ 1]
                let b2 = bytes[i &+ 2]
                guard (b2 & 0xC0) == 0x80 else { return false }
                if b0 == 0xE0 {
                    guard b1 >= 0xA0 && b1 <= 0xBF else { return false }
                } else if b0 == 0xED {
                    guard b1 >= 0x80 && b1 <= 0x9F else { return false }
                } else {
                    guard (b1 & 0xC0) == 0x80 else { return false }
                }
                // end - i >= 3 guarantees i + 3 <= end <= Int.max.
                i &+= 3
            } else if b0 <= 0xF4 {
                // i < end, so end - i is non-negative and checking >= 4 bounds i + 1..4.
                guard end &- i >= 4 else { return false }
                let b1 = bytes[i &+ 1]
                let b2 = bytes[i &+ 2]
                let b3 = bytes[i &+ 3]
                guard (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 else { return false }
                if b0 == 0xF0 {
                    guard b1 >= 0x90 && b1 <= 0xBF else { return false }
                } else if b0 == 0xF4 {
                    guard b1 >= 0x80 && b1 <= 0x8F else { return false }
                } else {
                    guard (b1 & 0xC0) == 0x80 else { return false }
                }
                // end - i >= 4 guarantees i + 4 <= end <= Int.max.
                i &+= 4
            } else {
                return false
            }
        }
        return true
    }
}

#endif // _pointerBitWidth(_64)
