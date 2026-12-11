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

// The decoder and encoder of EUC-JP, https://encoding.spec.whatwg.org/#euc-jp, which TextCodecCJK.swift runs.

/// The EUC-JP decoder, https://encoding.spec.whatwg.org/#euc-jp-decoder: a lead byte in `state.lead`,
/// and `state.jis0212` for a trail byte after 0x8F, which picks `jis0212Index` over `jis0208Index`.
enum EUCJPDecoder: CJKByteParser {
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
            if lead == 0x8E && byte >= 0xA1 && byte <= 0xDF {
                output.append(codeUnit: UInt16(0xFF61 &- 0xA1) &+ UInt16(byte))
                return .decoded
            }
            if lead == 0x8F && byte >= 0xA1 && byte <= 0xFE {
                state.jis0212 = true
                state.lead = byte
                return .decoded
            }
            let jis0212 = exchange(&state.jis0212, with: false)
            if lead >= 0xA1 && lead <= 0xFE && byte >= 0xA1 && byte <= 0xFE {
                let pointer = (Int(lead) &- 0xA1) &* 94 &+ Int(byte) &- 0xA1
                let codePoint = cjkIndexEntry(jis0212 ? jis0212Index : jis0208Index, pointer)
                if let codePoint {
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
        if byte == 0x8E || byte == 0x8F || (byte >= 0xA1 && byte <= 0xFE) {
            state.lead = byte
            return .decoded
        }
        return .error
    }

    /// As the default, and the end of a flushing call also clears `jis0212`, whether or not the call stopped.
    @inline(always)
    static func finish<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool,
        flush: Bool,
        stopOnError: Bool,
        stopped: Bool
    ) {
        guard flush else {
            return
        }
        if !stopped && state.lead != 0 {
            state.lead = 0
            output.appendReplacementCharacter(sawError: &sawError)
        }
        state.jis0212 = false
    }
}

/// Encodes as https://encoding.spec.whatwg.org/#euc-jp-encoder.
struct EUCJPEncoder: CJKCodePointEncoder {
    private let map = jis0208EncodeMap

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
        if codePoint == 0x00A5 {
            sink.append(0x5C)
            return
        }
        if codePoint == 0x203E {
            sink.append(0x7E)
            return
        }
        if codePoint >= 0xFF61 && codePoint <= 0xFF9F {
            sink.append(0x8E)
            sink.append(UInt8(truncatingIfNeeded: codePoint &- 0xFF61 &+ 0xA1))
            return
        }
        // The minus sign is the full-width hyphen-minus.
        let codePoint = codePoint == 0x2212 ? 0xFF0D : codePoint
        guard let pointer = map.pointer(for: codePoint) else {
            sink.appendUnencodableEntity(codePoint, handling)
            return
        }
        sink.append(UInt8(truncatingIfNeeded: pointer / 94 &+ 0xA1))
        sink.append(UInt8(truncatingIfNeeded: pointer % 94 &+ 0xA1))
    }
}
