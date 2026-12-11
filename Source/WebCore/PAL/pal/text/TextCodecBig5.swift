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

// The decoder and encoder of Big5, https://encoding.spec.whatwg.org/#big5, which TextCodecCJK.swift runs.

/// The Big5 decoder, https://encoding.spec.whatwg.org/#big5-decoder: a lead byte in `state.lead`, then a
/// trail byte that makes a pointer into `big5Index`, four of whose pointers decode to two code points.
enum Big5Decoder: CJKByteParser {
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
            let offset = byte < 0x7F ? 0x40 : 0x62
            if (byte >= 0x40 && byte <= 0x7E) || (byte >= 0xA1 && byte <= 0xFE) {
                let pointer = (Int(lead) &- 0x81) &* 157 &+ (Int(byte) &- offset)
                switch pointer {
                case 1133:
                    output.append(codeUnit: 0x00CA)
                    output.append(codeUnit: 0x0304)
                    return .decoded
                case 1135:
                    output.append(codeUnit: 0x00CA)
                    output.append(codeUnit: 0x030C)
                    return .decoded
                case 1164:
                    output.append(codeUnit: 0x00EA)
                    output.append(codeUnit: 0x0304)
                    return .decoded
                case 1166:
                    output.append(codeUnit: 0x00EA)
                    output.append(codeUnit: 0x030C)
                    return .decoded
                default:
                    if let codePoint = cjkIndexEntry(big5Index, pointer) {
                        output.append(codePoint: codePoint)
                        return .decoded
                    }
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
        if byte >= 0x81 && byte <= 0xFE {
            state.lead = byte
            return .decoded
        }
        return .error
    }
}

/// Encodes as https://encoding.spec.whatwg.org/#big5-encoder.
struct Big5Encoder: CJKCodePointEncoder {
    private let map = big5EncodeMap

    @inline(always)
    mutating func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        into sink: inout Sink,
        _ handling: PAL.UnencodableHandling
    ) {
        if codePoint < 0x80 {
            sink.append(UInt8(truncatingIfNeeded: codePoint))
            return
        }
        guard let pointer = map.pointer(for: codePoint) else {
            sink.appendUnencodableEntity(codePoint, handling)
            return
        }
        assert(pointer >= 157 * (0xA1 - 0x81))
        let trail = pointer % 157
        let offset = trail < 0x3F ? 0x40 : 0x62
        sink.append(UInt8(truncatingIfNeeded: pointer / 157 &+ 0x81))
        sink.append(UInt8(truncatingIfNeeded: trail &+ offset))
    }
}
