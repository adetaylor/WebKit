// Copyright (C) 2020 Apple Inc. All rights reserved.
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

internal import pal.Core.text.TextCodecBoundaryTypes
internal import pal.Core.text.UnencodableHandling

// The decoder and encoder of GBK and gb18030, https://encoding.spec.whatwg.org/#gbk, which TextCodecCJK.swift runs.

// MARK: - Ranges

/// The position of the last of the ascending `values` at or below `value`, the first of which is 0.
@inline(always)
private func gb18030LastRange(atOrBelow value: UInt32, in values: [UInt32]) -> Int {
    var low = 0
    var high = values.count
    while low < high {
        let middle = low &+ (high &- low) / 2
        if values[middle] <= value {
            low = middle &+ 1
        } else {
            high = middle
        }
    }
    assert(low > 0)
    return low &- 1
}

// https://encoding.spec.whatwg.org/#index-gb18030-ranges-code-point
private func gb18030RangesCodePoint(_ pointer: UInt32) -> UInt32? {
    if (pointer > 39419 && pointer < 189000) || pointer > 1_237_575 {
        return nil
    }
    if pointer == 7457 {
        return 0xE7C7
    }
    let range = gb18030LastRange(atOrBelow: pointer, in: gb18030RangePointers)
    return gb18030RangeCodePoints[range] &+ pointer &- gb18030RangePointers[range]
}

// https://encoding.spec.whatwg.org/#index-gb18030-ranges-pointer
private func gb18030RangesPointer(_ codePoint: UInt32) -> UInt32 {
    if codePoint == 0xE7C7 {
        return 7457
    }
    let range = gb18030LastRange(atOrBelow: codePoint, in: gb18030RangeCodePoints)
    return gb18030RangePointers[range] &+ codePoint &- gb18030RangeCodePoints[range]
}

// https://unicode-org.atlassian.net/browse/ICU-22357
// The 2-byte values are handled correctly by values from gb18030Index
// but these need to be exceptions from the ranges.
private func gb18030AsymmetricEncode(_ codeUnit: UInt16) -> UInt16? {
    switch codeUnit {
    case 0xE81E: 0xFE59
    case 0xE826: 0xFE61
    case 0xE82B: 0xFE66
    case 0xE82C: 0xFE67
    case 0xE832: 0xFE6D
    case 0xE843: 0xFE7E
    case 0xE854: 0xFE90
    case 0xE864: 0xFEA0
    case 0xE78D: 0xA6D9
    case 0xE78F: 0xA6DB
    case 0xE78E: 0xA6DA
    case 0xE790: 0xA6DC
    case 0xE791: 0xA6DD
    case 0xE792: 0xA6DE
    case 0xE793: 0xA6DF
    case 0xE794: 0xA6EC
    case 0xE795: 0xA6ED
    case 0xE796: 0xA6F3
    default: nil
    }
}

// MARK: - Decoding

extension PAL.TextCodecDecoderState {
    /// Whether a first byte, or a first and second, or a first, second and third, of a sequence is held.
    @inline(always)
    fileprivate var hasGB18030Bytes: Bool { (gb18030First | gb18030Second | gb18030Third) != 0 }

    @inline(always)
    fileprivate mutating func clearGB18030Bytes() {
        gb18030First = 0
        gb18030Second = 0
        gb18030Third = 0
    }
}

// https://encoding.spec.whatwg.org/#gb18030-decoder
/// The gb18030 decoder, which GBK also uses: a first byte in `state.gb18030First`, then a second
/// that makes a pointer into `gb18030Index`, or a second, third and fourth that make a pointer into
/// the ranges. `state.lead` is unused.
enum GB18030Decoder: CJKByteParser {
    @inline(always)
    static func parse<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ byte: UInt8,
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool
    ) -> CJKParseResult {
        if state.gb18030Third != 0 {
            let first = state.gb18030First
            let second = state.gb18030Second
            let third = state.gb18030Third
            state.clearGB18030Bytes()
            guard byte >= 0x30 && byte <= 0x39 else {
                // The second and third bytes are parsed again, after an error the call does not stop on.
                output.appendReplacementCharacter(sawError: &sawError)
                if parseFromSecond(second, &state, into: &output) == .error {
                    output.appendReplacementCharacter(sawError: &sawError)
                }
                if parseFromSecond(third, &state, into: &output) == .error {
                    output.appendReplacementCharacter(sawError: &sawError)
                }
                return parseFromSecond(byte, &state, into: &output)
            }
            let pointer =
                (Int(first) &- 0x81) &* (10 * 126 * 10) &+ (Int(second) &- 0x30) &* (10 * 126)
                &+ (Int(third) &- 0x81) &* 10 &+ Int(byte) &- 0x30
            guard let codePoint = gb18030RangesCodePoint(UInt32(truncatingIfNeeded: pointer)) else {
                return .error
            }
            output.append(codePoint: codePoint)
            return .decoded
        }
        if state.gb18030Second != 0 {
            if byte >= 0x81 && byte <= 0xFE {
                state.gb18030Third = byte
                return .decoded
            }
            // The second byte is parsed again, after an error the call does not stop on.
            output.appendReplacementCharacter(sawError: &sawError)
            let second = state.gb18030Second
            state.clearGB18030Bytes()
            if parseFromSecond(second, &state, into: &output) == .error {
                output.appendReplacementCharacter(sawError: &sawError)
            }
            return parseFromSecond(byte, &state, into: &output)
        }
        return parseFromSecond(byte, &state, into: &output)
    }

    /// Parses `byte` from a state with no second byte: a first byte, or the second of a two-byte
    /// sequence or of a four-byte one.
    @inline(always)
    private static func parseFromSecond<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ byte: UInt8,
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output
    ) -> CJKParseResult {
        assert(state.gb18030Second == 0 && state.gb18030Third == 0)
        let lead = state.gb18030First
        if lead != 0 {
            if byte >= 0x30 && byte <= 0x39 {
                state.gb18030Second = byte
                return .decoded
            }
            state.gb18030First = 0
            let offset = byte < 0x7F ? 0x40 : 0x41
            if (byte >= 0x40 && byte <= 0x7E) || (byte >= 0x80 && byte <= 0xFE) {
                let pointer = (Int(lead) &- 0x81) &* 190 &+ Int(byte) &- offset
                if let codePoint = cjkIndexEntry(gb18030Index, pointer) {
                    output.append(codeUnit: codePoint)
                    return .decoded
                }
            }
            if byte < 0x80 {
                state.prepended = byte
            }
            return .error
        }
        if byte < 0x80 {
            output.append(codeUnit: UInt16(byte))
            return .decoded
        }
        if byte == 0x80 {
            output.append(codeUnit: 0x20AC)
            return .decoded
        }
        if byte >= 0x81 && byte <= 0xFE {
            state.gb18030First = byte
            return .decoded
        }
        return .error
    }

    @inline(always)
    static func parseIfDecodesAsItself(_ byte: UInt8, _ state: inout PAL.TextCodecDecoderState) -> Bool {
        byte < 0x80 && !state.hasGB18030Bytes
    }

    @inline(always)
    static func parseIfDecodesAsItself(_ block: SIMD16<UInt8>, _ state: inout PAL.TextCodecDecoderState) -> Bool {
        !state.hasGB18030Bytes && block.isASCII
    }

    @inline(always)
    static func finish<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool,
        flush: Bool,
        stopOnError: Bool,
        stopped: Bool
    ) {
        if flush && state.hasGB18030Bytes {
            state.clearGB18030Bytes()
            output.appendReplacementCharacter(sawError: &sawError)
        }
    }
}

// MARK: - Encoding

// https://encoding.spec.whatwg.org/#gb18030-encoder
@inline(always)
private func gbEncodeShared<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
    _ codePoint: UInt32,
    into sink: inout Sink,
    _ handling: PAL.UnencodableHandling,
    map: CJKEncodeMap,
    isGBK: Bool
) {
    if codePoint < 0x80 {
        sink.append(UInt8(truncatingIfNeeded: codePoint))
        return
    }
    if codePoint == 0xE5E5 {
        sink.appendUnencodableEntity(codePoint, handling)
        return
    }
    if isGBK && codePoint == 0x20AC {
        sink.append(0x80)
        return
    }
    if let encoded = gb18030AsymmetricEncode(UInt16(truncatingIfNeeded: codePoint)) {
        sink.append(UInt8(truncatingIfNeeded: encoded &>> 8))
        sink.append(UInt8(truncatingIfNeeded: encoded))
        return
    }
    if let pointer = map.pointer(for: codePoint) {
        let trail = pointer % 190
        sink.append(UInt8(truncatingIfNeeded: pointer / 190 &+ 0x81))
        sink.append(UInt8(truncatingIfNeeded: trail &+ (trail < 0x3F ? 0x40 : 0x41)))
        return
    }
    if isGBK {
        sink.appendUnencodableEntity(codePoint, handling)
        return
    }
    var pointer = gb18030RangesPointer(codePoint)
    let byte1 = pointer / (10 * 126 * 10)
    pointer %= 10 * 126 * 10
    let byte2 = pointer / (10 * 126)
    pointer %= 10 * 126
    let byte3 = pointer / 10
    let byte4 = pointer % 10
    sink.append(UInt8(truncatingIfNeeded: byte1 &+ 0x81))
    sink.append(UInt8(truncatingIfNeeded: byte2 &+ 0x30))
    sink.append(UInt8(truncatingIfNeeded: byte3 &+ 0x81))
    sink.append(UInt8(truncatingIfNeeded: byte4 &+ 0x30))
}

/// The GBK encoder: the gb18030 encoder, with U+20AC as 0x80 and no four-byte sequences.
struct GBKEncoder: CJKCodePointEncoder {
    private let map = gb18030EncodeMap

    @inline(always)
    mutating func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        into sink: inout Sink,
        _ handling: PAL.UnencodableHandling
    ) {
        gbEncodeShared(codePoint, into: &sink, handling, map: map, isGBK: true)
    }
}

/// Encodes as https://encoding.spec.whatwg.org/#gb18030-encoder.
struct GB18030Encoder: CJKCodePointEncoder {
    private let map = gb18030EncodeMap

    @inline(always)
    mutating func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        into sink: inout Sink,
        _ handling: PAL.UnencodableHandling
    ) {
        gbEncodeShared(codePoint, into: &sink, handling, map: map, isGBK: false)
    }
}
