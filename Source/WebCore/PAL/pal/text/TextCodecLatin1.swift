// Copyright (C) 2004-2017 Apple Inc. All rights reserved.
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

// The windows-1252 decoder and encoder behind TextCodecLatin1, which also serves ISO-8859-1 and
// US-ASCII, as https://encoding.spec.whatwg.org does.

/// The character windows-1252 decodes `byte` to: `byte` itself, except for 0x80-0x9F.
@inline(always)
private func windowsLatin1Character(_ byte: UInt8) -> UInt16 {
    switch byte {
    case 0x80: 0x20AC
    case 0x82: 0x201A
    case 0x83: 0x0192
    case 0x84: 0x201E
    case 0x85: 0x2026
    case 0x86: 0x2020
    case 0x87: 0x2021
    case 0x88: 0x02C6
    case 0x89: 0x2030
    case 0x8A: 0x0160
    case 0x8B: 0x2039
    case 0x8C: 0x0152
    case 0x8E: 0x017D
    case 0x91: 0x2018
    case 0x92: 0x2019
    case 0x93: 0x201C
    case 0x94: 0x201D
    case 0x95: 0x2022
    case 0x96: 0x2013
    case 0x97: 0x2014
    case 0x98: 0x02DC
    case 0x99: 0x2122
    case 0x9A: 0x0161
    case 0x9B: 0x203A
    case 0x9C: 0x0153
    case 0x9E: 0x017E
    case 0x9F: 0x0178
    default: UInt16(byte)
    }
}

/// Whether `unit`, a byte or a UTF-16 code unit, is in 0x00-0x7F or 0xA0-0xFF: a byte windows-1252
/// decodes to itself, and a character it encodes as itself.
@inline(always)
private func isWindowsLatin1Identity<Unit: FixedWidthInteger & UnsignedInteger>(_ unit: Unit) -> Bool {
    // 0x80-0x9F becomes 0x00-0x1F, and then 0xE0-0xFF or, in 16 bits, 0xFFE0-0xFFFF.
    (unit ^ 0x80) &- 0x20 < 0xE0
}

/// Whether all 16 bytes of `block` are in 0x00-0x7F or 0xA0-0xFF.
@inline(always)
private func isWindowsLatin1Identity(_ block: SIMD16<UInt8>) -> Bool {
    (block &- 0x80).min() >= 0x20
}

/// Whether all 32 bytes of `block` are in 0x00-0x7F or 0xA0-0xFF.
@inline(always)
private func isWindowsLatin1Identity(_ block: SIMD32<UInt8>) -> Bool {
    (block &- 0x80).min() >= 0x20
}

/// Whether all 16 code units of `block` are in 0x00-0x7F or 0xA0-0xFF.
@inline(always)
private func isWindowsLatin1Identity(_ block: SIMD16<UInt16>) -> Bool {
    ((block ^ 0x80) &- 0x20).max() < 0xE0
}

// MARK: - Decoding

/// Decodes windows-1252, whose decoder keeps no state between calls, never fails, and ignores
/// flush and stopOnError.
enum Latin1Decoder {
    /// Decodes `bytes` into `characters`, after the characters they already hold.
    ///
    /// An 8-bit decoder stops at the first byte whose character is not Latin-1, where the 16-bit
    /// decoder continues.
    static func decode<Unit: TextCodecCharacterUnit>(
        _ state: PAL.TextCodecDecoderState,
        _ bytes: Span<UInt8>,
        into characters: inout TextCodecWriter<Unit>
    ) -> TextCodecDecodeOutcome {
        let blocks = bytes.bytes
        var read = 0
        while read < bytes.count {
            // Fast path for bytes that decode to themselves. Most Latin-1 text will be ASCII. Offsets
            // from the start of `rest` let the compiler drop the loads' bounds checks.
            let rest = blocks.extracting(droppingFirst: read)
            var offset = 0
            while rest.byteCount &- offset >= 32 {
                let block = rest.load(fromByteOffset: offset, as: SIMD32<UInt8>.self)
                if !isWindowsLatin1Identity(block) {
                    break
                }
                characters.append(block)
                offset &+= 32
            }
            read &+= offset
            if bytes.count &- read >= 16 {
                let block = blocks.load(fromByteOffset: read, as: SIMD16<UInt8>.self)
                if isWindowsLatin1Identity(block) {
                    characters.append(block)
                    read &+= 16
                    continue
                }
                while isWindowsLatin1Identity(bytes[read]) {
                    characters.append(Unit(truncatingIfNeeded: bytes[read]))
                    read &+= 1
                }
            } else if read == bytes.count {
                // The 32-byte blocks reached the end.
                break
            }

            let character = windowsLatin1Character(bytes[read])
            if Unit.bitWidth == 8 && character > 0xFF {
                return TextCodecDecodeOutcome(state: state, bytesRead: read, sawError: false, needsUpconvert: true)
            }
            characters.append(Unit(truncatingIfNeeded: character))
            read &+= 1
        }

        return TextCodecDecodeOutcome(state: state, bytesRead: read, sawError: false, needsUpconvert: false)
    }
}

// MARK: - Encoding

/// Encodes windows-1252.
///
/// A character it cannot encode is written as an entity, by `handling`.
enum Latin1Encoder {
    static func encode<Maker: TextCodecBytesMaker>(
        _ characters: Span<UInt8>,
        _ handling: PAL.UnencodableHandling,
        _ maker: Maker
    ) -> Maker.Bytes {
        // An ASCII string encodes as itself: one check, then one block copy into a Vector of its length.
        if textCodecIsASCII(characters) {
            return maker.bytes(count: characters.count, TextCodecASCIIBytes(characters))
        }
        return maker.bytes(countingFirst: Latin1Characters(characters, handling))
    }

    static func encode<Maker: TextCodecBytesMaker>(
        _ characters: Span<UInt16>,
        _ handling: PAL.UnencodableHandling,
        _ maker: Maker
    ) -> Maker.Bytes {
        maker.bytes(countingFirst: UTF16CodeUnits(characters, handling))
    }

    /// The byte windows-1252 encodes `character` as, if it is one of 0x80-0x9F.
    private static func byteInC1Range(for character: UInt32) -> UInt8? {
        // The inverse of windowsLatin1Character's table, as a compare tree: five bytes decode to
        // themselves, and U+0080 and U+0082-U+008C are not encodable.
        switch character {
        case 0x81, 0x8D, 0x8F, 0x90, 0x9D: UInt8(truncatingIfNeeded: character)
        case 0x20AC: 0x80
        case 0x201A: 0x82
        case 0x0192: 0x83
        case 0x201E: 0x84
        case 0x2026: 0x85
        case 0x2020: 0x86
        case 0x2021: 0x87
        case 0x02C6: 0x88
        case 0x2030: 0x89
        case 0x0160: 0x8A
        case 0x2039: 0x8B
        case 0x0152: 0x8C
        case 0x017D: 0x8E
        case 0x2018: 0x91
        case 0x2019: 0x92
        case 0x201C: 0x93
        case 0x201D: 0x94
        case 0x2022: 0x95
        case 0x2013: 0x96
        case 0x2014: 0x97
        case 0x02DC: 0x98
        case 0x2122: 0x99
        case 0x0161: 0x9A
        case 0x203A: 0x9B
        case 0x0153: 0x9C
        case 0x017E: 0x9E
        case 0x0178: 0x9F
        default: nil
        }
    }

    /// Writes `codePoint`, which is not in 0x00-0x7F or 0xA0-0xFF.
    private static func appendNonIdentity<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(
        _ codePoint: UInt32,
        _ handling: PAL.UnencodableHandling,
        into sink: inout Sink
    ) {
        if let byte = byteInC1Range(for: codePoint) {
            sink.append(byte)
        } else {
            sink.appendUnencodableReplacement(codePoint, handling)
        }
    }

    private struct Latin1Characters: TextCodecEncoder, ~Escapable {
        let characters: Span<UInt8>
        let handling: PAL.UnencodableHandling

        @_lifetime(copy characters)
        init(_ characters: Span<UInt8>, _ handling: PAL.UnencodableHandling) {
            self.characters = characters
            self.handling = handling
        }

        func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
            let blocks = characters.bytes
            var index = 0
            while index < characters.count {
                if characters.count &- index >= 16 {
                    let block = blocks.load(fromByteOffset: index, as: SIMD16<UInt8>.self)
                    if isWindowsLatin1Identity(block) {
                        sink.append(block)
                        index &+= 16
                        continue
                    }
                    while isWindowsLatin1Identity(characters[index]) {
                        sink.append(characters[index])
                        index &+= 1
                    }
                }

                let character = characters[index]
                if isWindowsLatin1Identity(character) {
                    sink.append(character)
                } else {
                    appendNonIdentity(UInt32(character), handling, into: &sink)
                }
                index &+= 1
            }
        }
    }

    private struct UTF16CodeUnits: TextCodecEncoder, ~Escapable {
        let codeUnits: Span<UInt16>
        let handling: PAL.UnencodableHandling

        @_lifetime(copy codeUnits)
        init(_ codeUnits: Span<UInt16>, _ handling: PAL.UnencodableHandling) {
            self.codeUnits = codeUnits
            self.handling = handling
        }

        func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
            let blocks = codeUnits.bytes
            var index = 0
            while index < codeUnits.count {
                if codeUnits.count &- index >= 16 {
                    let block = blocks.load(fromByteOffset: index &* 2, as: SIMD16<UInt16>.self)
                    if isWindowsLatin1Identity(block) {
                        sink.append(SIMD16<UInt8>(truncatingIfNeeded: block))
                        index &+= 16
                        continue
                    }
                    while isWindowsLatin1Identity(codeUnits[index]) {
                        sink.append(UInt8(truncatingIfNeeded: codeUnits[index]))
                        index &+= 1
                    }
                }

                let codeUnit = codeUnits[index]
                if isWindowsLatin1Identity(codeUnit) {
                    sink.append(UInt8(truncatingIfNeeded: codeUnit))
                    index &+= 1
                    continue
                }
                appendNonIdentity(textCodecCodePoint(in: codeUnits, at: &index), handling, into: &sink)
            }
        }
    }
}

extension UInt8 {
    static func encodeLatin1<Maker: TextCodecBytesMaker>(
        _ characters: Span<Self>,
        _ handling: PAL.UnencodableHandling,
        _ maker: Maker
    ) -> Maker.Bytes {
        Latin1Encoder.encode(characters, handling, maker)
    }
}

extension UInt16 {
    static func encodeLatin1<Maker: TextCodecBytesMaker>(
        _ characters: Span<Self>,
        _ handling: PAL.UnencodableHandling,
        _ maker: Maker
    ) -> Maker.Bytes {
        Latin1Encoder.encode(characters, handling, maker)
    }
}
