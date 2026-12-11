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

// The decoder and encoder of Shift_JIS, https://encoding.spec.whatwg.org/#shift_jis, which TextCodecCJK.swift runs.

/// The Shift_JIS decoder, https://encoding.spec.whatwg.org/#shift_jis-decoder: a lead byte in
/// `state.lead`, then a trail byte that makes a pointer into `jis0208Index`, or into the
/// end-user-defined area U+E000 up.
enum ShiftJISDecoder: CJKByteParser {
    @inline(always)
    static func parse<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ byte: UInt8,
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool
    ) -> CJKParseResult {
        let lead = state.lead
        if lead != 0 {
            state.lead = 0
            let offset = byte < 0x7F ? 0x40 : 0x41
            let leadOffset = lead < 0xA0 ? 0x81 : 0xC1
            if (byte >= 0x40 && byte <= 0x7E) || (byte >= 0x80 && byte <= 0xFC) {
                let pointer = (Int(lead) &- leadOffset) &* 188 &+ Int(byte) &- offset
                if pointer >= 8836 && pointer <= 10715 {
                    output.append(codeUnit: UInt16(truncatingIfNeeded: 0xE000 &- 8836 &+ pointer))
                    return .decoded
                }
                if let codePoint = cjkIndexEntry(jis0208Index, pointer) {
                    output.append(codeUnit: codePoint)
                    return .decoded
                }
            }
            if byte < 0x80 {
                state.prepended = byte
            }
            return .error
        }
        // 0x80 is U+0080.
        if byte <= 0x80 {
            output.append(codeUnit: UInt16(byte))
            return .decoded
        }
        if byte >= 0xA1 && byte <= 0xDF {
            output.append(codeUnit: UInt16(0xFF61 &- 0xA1) &+ UInt16(byte))
            return .decoded
        }
        if (byte >= 0x81 && byte <= 0x9F) || (byte >= 0xE0 && byte <= 0xFC) {
            state.lead = byte
            return .decoded
        }
        return .error
    }
}

/// Encodes as https://encoding.spec.whatwg.org/#shift_jis-encoder.
struct ShiftJISEncoder: CJKCodePointEncoder {
    private let map = shiftJISEncodeMap

    @inline(always)
    mutating func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        into sink: inout Sink,
        _ handling: PAL.UnencodableHandling
    ) {
        if codePoint <= 0x80 {
            sink.append(UInt8(truncatingIfNeeded: codePoint))
            return
        }
        if codePoint == 0x00A5 {
            sink.append(0x5C)
            return
        }
        if codePoint == 0x203E {
            sink.append(0x7E)
            return
        }
        if codePoint >= 0xFF61 && codePoint <= 0xFF9F {
            sink.append(UInt8(truncatingIfNeeded: codePoint &- 0xFF61 &+ 0xA1))
            return
        }
        // The minus sign is the full-width hyphen-minus.
        let codePoint = codePoint == 0x2212 ? 0xFF0D : codePoint
        guard let pointer = map.pointer(for: codePoint) else {
            sink.appendUnencodableEntity(codePoint, handling)
            return
        }
        let lead = pointer / 188
        let leadOffset = lead < 0x1F ? 0x81 : 0xC1
        let trail = pointer % 188
        let offset = trail < 0x3F ? 0x40 : 0x41
        sink.append(UInt8(truncatingIfNeeded: lead &+ leadOffset))
        sink.append(UInt8(truncatingIfNeeded: trail &+ offset))
    }
}
