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

// The decoder and encoder of ISO-2022-JP, https://encoding.spec.whatwg.org/#iso-2022-jp, which TextCodecCJK.swift runs.

/// The ISO-2022-JP decoder, https://encoding.spec.whatwg.org/#iso-2022-jp-decoder.
///
/// It keeps a state, the state the last escape sequence chose, and whether nothing was decoded since that
/// escape sequence. An escape sequence that is not one gives back the bytes after its 1B.
enum ISO2022JPDecoder: CJKByteParser {
    static var hasSecondPrependedByte: Bool { true }

    /// Starts an escape sequence if `byte` is 0x1B and returns whether it did; any other byte is decoded
    /// after the last escape sequence, so it clears `state.iso2022JPOutput`.
    @inline(always)
    private static func startsEscapeSequence(_ byte: UInt8, _ state: inout PAL.TextCodecDecoderState) -> Bool {
        if byte == 0x1B {
            state.iso2022JPDecoderState = .EscapeStart
            return true
        }
        state.iso2022JPOutput = false
        return false
    }

    @inline(always)
    static func parse<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ byte: UInt8,
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool
    ) -> CJKParseResult {
        switch state.iso2022JPDecoderState {
        case .ASCII:
            if startsEscapeSequence(byte, &state) {
                return .decoded
            }
            guard byte <= 0x7F && byte != 0x0E && byte != 0x0F else {
                return .error
            }
            output.append(codeUnit: UInt16(byte))
            return .decoded
        case .Roman:
            if startsEscapeSequence(byte, &state) {
                return .decoded
            }
            switch byte {
            case 0x5C:
                output.append(codeUnit: 0x00A5)
            case 0x7E:
                output.append(codeUnit: 0x203E)
            case 0x0E, 0x0F, 0x80...:
                return .error
            default:
                output.append(codeUnit: UInt16(byte))
            }
            return .decoded
        case .Katakana:
            if startsEscapeSequence(byte, &state) {
                return .decoded
            }
            guard byte >= 0x21 && byte <= 0x5F else {
                return .error
            }
            output.append(codeUnit: 0xFF61 - 0x21 + UInt16(byte))
            return .decoded
        case .LeadByte:
            if startsEscapeSequence(byte, &state) {
                return .decoded
            }
            guard byte >= 0x21 && byte <= 0x7E else {
                return .error
            }
            state.lead = byte
            state.iso2022JPDecoderState = .TrailByte
            return .decoded
        case .TrailByte:
            if byte == 0x1B {
                state.iso2022JPDecoderState = .EscapeStart
                return .error
            }
            state.iso2022JPDecoderState = .LeadByte
            guard byte >= 0x21 && byte <= 0x7E else {
                return .error
            }
            let pointer = (Int(state.lead) &- 0x21) &* 94 &+ Int(byte) &- 0x21
            guard let codePoint = cjkIndexEntry(jis0208Index, pointer) else {
                return .error
            }
            output.append(codeUnit: codePoint)
            return .decoded
        case .EscapeStart:
            if byte == 0x24 || byte == 0x28 {
                state.lead = byte
                state.iso2022JPDecoderState = .Escape
                return .decoded
            }
            state.prepended = byte
            state.iso2022JPOutput = false
            state.iso2022JPDecoderState = state.iso2022JPDecoderOutputState
            return .error
        case .Escape:
            let lead = exchange(&state.lead, with: 0)
            let escapedState: PAL.TextCodecISO2022JPDecoderState? =
                switch (lead, byte) {
                case (0x28, 0x42): .ASCII
                case (0x28, 0x4A): .Roman
                case (0x28, 0x49): .Katakana
                case (0x24, 0x40), (0x24, 0x42): .LeadByte
                default: nil
                }
            if let escapedState {
                state.iso2022JPDecoderState = escapedState
                state.iso2022JPDecoderOutputState = escapedState
                let followsEscape = exchange(&state.iso2022JPOutput, with: true)
                return followsEscape ? .error : .decoded
            }
            state.prepended = lead
            state.secondPrepended = byte
            state.iso2022JPOutput = false
            state.iso2022JPDecoderState = state.iso2022JPDecoderOutputState
            return .error
        default:
            preconditionFailure("not an ISO-2022-JP decoder state")
        }
    }

    @inline(always)
    static func parseIfDecodesAsItself(_ byte: UInt8, _ state: inout PAL.TextCodecDecoderState) -> Bool {
        guard state.iso2022JPDecoderState == .ASCII && byte < 0x80 && byte != 0x0E && byte != 0x0F && byte != 0x1B else {
            return false
        }
        state.iso2022JPOutput = false
        return true
    }

    @inline(always)
    static func parseIfDecodesAsItself(_ block: SIMD16<UInt8>, _ state: inout PAL.TextCodecDecoderState) -> Bool {
        guard state.iso2022JPDecoderState == .ASCII && block.isASCII && !any((block & 0xFE) .== 0x0E .| (block .== 0x1B)) else {
            return false
        }
        state.iso2022JPOutput = false
        return true
    }

    @inline(always)
    static func stop(_ state: inout PAL.TextCodecDecoderState, afterPrependedByte: Bool) {
        state.lead = 0
    }

    static func finish<Output: CJKDecodeOutput & ~Copyable & ~Escapable>(
        _ state: inout PAL.TextCodecDecoderState,
        into output: inout Output,
        sawError: inout Bool,
        flush: Bool,
        stopOnError: Bool,
        stopped: Bool
    ) {
        guard flush && !stopped else {
            return
        }
        switch state.iso2022JPDecoderState {
        case .TrailByte, .EscapeStart:
            output.appendReplacementCharacter(sawError: &sawError)
        case .Escape:
            let lead = exchange(&state.lead, with: 0)
            // Set output state before calling parse, which reads these.
            state.iso2022JPOutput = false
            state.iso2022JPDecoderState = state.iso2022JPDecoderOutputState
            output.appendReplacementCharacter(sawError: &sawError)
            // Reprocess lead byte (always 0x24 or 0x28) in output state.
            if !stopOnError && lead != 0 {
                _ = parse(lead, &state, into: &output, sawError: &sawError)
                if state.iso2022JPDecoderState == .TrailByte {
                    output.appendReplacementCharacter(sawError: &sawError)
                }
            }
        default:
            break
        }
        state.iso2022JPDecoderState = .ASCII
        state.iso2022JPDecoderOutputState = .ASCII
        state.iso2022JPOutput = false
        state.lead = 0
        state.prepended = nil
        state.secondPrepended = nil
    }
}

// From https://encoding.spec.whatwg.org/index-iso-2022-jp-katakana.txt
private let iso2022JPKatakana: [UInt16] = [
    0x3002, 0x300C, 0x300D, 0x3001, 0x30FB, 0x30F2, 0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, 0x30E3, 0x30E5, 0x30E7, 0x30C3, 0x30FC,
    0x30A2, 0x30A4, 0x30A6, 0x30A8, 0x30AA, 0x30AB, 0x30AD, 0x30AF, 0x30B1, 0x30B3, 0x30B5, 0x30B7, 0x30B9, 0x30BB, 0x30BD, 0x30BF,
    0x30C1, 0x30C4, 0x30C6, 0x30C8, 0x30CA, 0x30CB, 0x30CC, 0x30CD, 0x30CE, 0x30CF, 0x30D2, 0x30D5, 0x30D8, 0x30DB, 0x30DE, 0x30DF,
    0x30E0, 0x30E1, 0x30E2, 0x30E4, 0x30E6, 0x30E8, 0x30E9, 0x30EA, 0x30EB, 0x30EC, 0x30ED, 0x30EF, 0x30F3, 0x309B, 0x309C,
]

/// Encodes as https://encoding.spec.whatwg.org/#iso-2022-jp-encoder.
struct ISO2022JPEncoder: CJKCodePointEncoder {
    private enum State {
        case ascii
        case roman
        case jis0208
    }

    private var state = State.ascii
    private let map = jis0208EncodeMap

    /// Writes the escape sequence that changes to `newState`.
    @inline(always)
    private mutating func switchState<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        to newState: State,
        into sink: inout Sink
    ) {
        state = newState
        sink.append(0x1B)
        switch newState {
        case .ascii:
            sink.append(0x28)
            sink.append(0x42)
        case .roman:
            sink.append(0x28)
            sink.append(0x4A)
        case .jis0208:
            sink.append(0x24)
            sink.append(0x42)
        }
    }

    @inline(always)
    mutating func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        into sink: inout Sink,
        _ handling: PAL.UnencodableHandling
    ) {
        if codePoint < 0x80 {
            if state == .jis0208 || (state == .roman && (codePoint == 0x5C || codePoint == 0x7E)) {
                switchState(to: .ascii, into: &sink)
            }
            if codePoint == 0x0E || codePoint == 0x0F || codePoint == 0x1B {
                sink.appendUnencodableEntity(0xFFFD, handling)
                return
            }
            sink.append(UInt8(truncatingIfNeeded: codePoint))
            return
        }

        if codePoint == 0x00A5 || codePoint == 0x203E {
            if state != .roman {
                switchState(to: .roman, into: &sink)
            }
            sink.append(codePoint == 0x00A5 ? 0x5C : 0x7E)
            return
        }

        let codePoint: UInt32 =
            if codePoint == 0x2212 {
                0xFF0D
            } else if codePoint >= 0xFF61 && codePoint <= 0xFF9F {
                UInt32(iso2022JPKatakana[Int(codePoint &- 0xFF61)])
            } else {
                codePoint
            }

        guard let pointer = map.pointer(for: codePoint) else {
            if state == .jis0208 {
                switchState(to: .ascii, into: &sink)
            }
            sink.appendUnencodableEntity(codePoint, handling)
            return
        }
        if state != .jis0208 {
            switchState(to: .jis0208, into: &sink)
        }
        sink.append(UInt8(truncatingIfNeeded: pointer / 94 &+ 0x21))
        sink.append(UInt8(truncatingIfNeeded: pointer % 94 &+ 0x21))
    }

    @inline(always)
    func encodesAsItself(_ block: SIMD16<UInt8>) -> Bool {
        state == .ascii && !any((block & 0xFE) .== 0x0E .| (block .== 0x1B))
    }

    @inline(always)
    mutating func finish<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
        if state != .ascii {
            switchState(to: .ascii, into: &sink)
        }
    }
}
