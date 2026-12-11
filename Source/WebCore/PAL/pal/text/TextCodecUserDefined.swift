// Copyright (C) 2007-2017 Apple, Inc. All rights reserved.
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

// The x-user-defined decoder and encoder behind TextCodecUserDefined::decode and encode.

// MARK: - Decoding

/// The character `byte` decodes to: bytes up to 0x7F stand for themselves, and the others map to
/// U+F780...U+F7FF where `char` is signed, as the C++ reads them.
@inline(always)
private func userDefinedCharacter(_ byte: UInt8) -> UInt16 {
    UInt16(truncatingIfNeeded: Int32(CChar(truncatingIfNeeded: byte)) & 0xF7FF)
}

/// Decodes `bytes` into `characters`.
///
/// An 8-bit decoder stops at the first byte that decodes to a character above U+00FF, where the
/// 16-bit decoder continues.
func textCodecDecodeUserDefined<Unit: TextCodecCharacterUnit>(
    _ state: PAL.TextCodecDecoderState,
    _ bytes: Span<UInt8>,
    _ characters: inout TextCodecWriter<Unit>
) -> TextCodecDecodeOutcome {
    precondition(bytes.count <= characters.capacity - characters.count)
    for index in bytes.indices {
        let character = userDefinedCharacter(bytes[index])
        if Unit.bitWidth == 8 && character > 0xFF {
            return TextCodecDecodeOutcome(state: state, bytesRead: index, sawError: false, needsUpconvert: true)
        }
        characters.append(Unit(truncatingIfNeeded: character))
    }
    return TextCodecDecodeOutcome(state: state, bytesRead: bytes.count, sawError: false, needsUpconvert: false)
}

// MARK: - Encoding

private struct UserDefinedEncoder<Unit: TextCodecCharacterUnit>: TextCodecEncoder, ~Escapable {
    private let characters: Span<Unit>
    private let handling: PAL.UnencodableHandling

    @_lifetime(copy characters)
    init(_ characters: Span<Unit>, _ handling: PAL.UnencodableHandling) {
        self.characters = characters
        self.handling = handling
    }

    func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
        var index = 0
        while index < characters.count {
            let codePoint = textCodecCodePoint(in: characters, at: &index)

            // Only U+0000...U+007F and U+F780...U+F7FF have a byte.
            let signedByte = Int8(truncatingIfNeeded: codePoint)
            if UInt32(truncatingIfNeeded: Int32(signedByte) & 0xF7FF) == codePoint {
                sink.append(UInt8(truncatingIfNeeded: signedByte))
            } else {
                sink.appendUnencodableReplacement(codePoint, handling)
            }
        }
    }
}

/// Encodes `characters` as x-user-defined.
func textCodecEncodeUserDefined<Unit: TextCodecCharacterUnit, Maker: TextCodecBytesMaker>(
    _ characters: Span<Unit>,
    _ handling: PAL.UnencodableHandling,
    _ maker: Maker
) -> Maker.Bytes {
    // An ASCII string encodes as itself: one check, then one block copy into a Vector of its length.
    if let bytes = Unit.asciiBytes(characters, maker) {
        return bytes
    }
    return maker.bytes(countingFirst: UserDefinedEncoder(characters, handling))
}
