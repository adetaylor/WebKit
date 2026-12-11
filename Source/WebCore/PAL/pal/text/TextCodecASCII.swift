// Copyright (C) 2004-2017 Apple Inc. All rights reserved.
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

// The ASCII fast paths of the text codecs that encode an all-ASCII string as itself.

extension SIMD16<UInt8> {
    /// Whether every byte is in 0x00-0x7F.
    @inline(always)
    var isASCII: Bool { max() < 0x80 }
}

/// Whether every byte of `bytes` is in 0x00-0x7F: one read pass, 16 bytes at a time.
func textCodecIsASCII(_ bytes: Span<UInt8>) -> Bool {
    let blocks = bytes.bytes
    var accumulated = SIMD16<UInt8>()
    var index = 0
    while bytes.count &- index >= 16 {
        accumulated |= blocks.load(fromByteOffset: index, as: SIMD16<UInt8>.self)
        index &+= 16
    }
    var rest: UInt8 = 0
    while index < bytes.count {
        rest |= bytes[index]
        index &+= 1
    }
    return accumulated.isASCII && rest < 0x80
}

/// Whether every code unit of `codeUnits` is in 0x00-0x7F: one read pass, 16 units at a time.
func textCodecIsASCII(_ codeUnits: Span<UInt16>) -> Bool {
    let blocks = codeUnits.bytes
    var accumulated = SIMD16<UInt16>()
    var index = 0
    while codeUnits.count &- index >= 16 {
        accumulated |= blocks.load(fromByteOffset: index &* 2, as: SIMD16<UInt16>.self)
        index &+= 16
    }
    var rest: UInt16 = 0
    while index < codeUnits.count {
        rest |= codeUnits[index]
        index &+= 1
    }
    return accumulated.max() < 0x80 && rest < 0x80
}

/// Writes ASCII bytes as themselves, 16 at a time.
///
/// Its caller has checked that all are ASCII.
struct TextCodecASCIIBytes: TextCodecEncoder, ~Escapable {
    private let bytes: Span<UInt8>

    @_lifetime(copy bytes)
    init(_ bytes: Span<UInt8>) {
        self.bytes = bytes
    }

    func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
        let blocks = bytes.bytes
        var index = 0
        while bytes.count &- index >= 16 {
            sink.append(blocks.load(fromByteOffset: index, as: SIMD16<UInt8>.self))
            index &+= 16
        }
        while index < bytes.count {
            sink.append(bytes[index])
            index &+= 1
        }
    }
}

/// Writes ASCII code units as bytes, 16 at a time.
///
/// Its caller has checked that all are ASCII.
struct TextCodecASCIICodeUnits: TextCodecEncoder, ~Escapable {
    private let codeUnits: Span<UInt16>

    @_lifetime(copy codeUnits)
    init(_ codeUnits: Span<UInt16>) {
        self.codeUnits = codeUnits
    }

    func encode<Sink: TextCodecByteSink & ~Copyable & ~Escapable>(into sink: inout Sink) {
        let blocks = codeUnits.bytes
        var index = 0
        while codeUnits.count &- index >= 16 {
            // Two 8-unit loads, each narrowed on its own: the compiler turns those into vector narrows.
            let lowUnits = blocks.load(fromByteOffset: index &* 2, as: SIMD8<UInt16>.self)
            let highUnits = blocks.load(fromByteOffset: index &* 2 &+ 16, as: SIMD8<UInt16>.self)
            let low = SIMD8<UInt8>(truncatingIfNeeded: lowUnits)
            let high = SIMD8<UInt8>(truncatingIfNeeded: highUnits)
            sink.append(SIMD16<UInt8>(lowHalf: low, highHalf: high))
            index &+= 16
        }
        while index < codeUnits.count {
            sink.append(UInt8(truncatingIfNeeded: codeUnits[index]))
            index &+= 1
        }
    }
}
