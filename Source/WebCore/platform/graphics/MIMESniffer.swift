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

#if ENABLE_WEBCORE_SWIFT

// The safe Span overloads Swift synthesizes for the views' span() call a Span initializer from Cxx, which Xcode
// builds don't find unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.MediaParsersCxxBridging
import wtf

// The MIME type sniffing of https://mimesniff.spec.whatwg.org/#matching-an-audio-or-video-type-pattern (6.2). Where a
// comparison is not the specification's, a comment marks it.

// The kinds of audio, video and model MIME type the sniffer finds, which MIMESniffer.cpp names a string for.
private typealias AudioVideoType = WebCore.MIMESnifferAudioVideoType
private typealias ModelType = WebCore.MIMESnifferModelType

// The tables of mp3FrameSize(): indexed by the bit rate index (0 to 14) and chosen by the version's low bit, in the
// order the C++ chose them (the table named for MPEG 2.5 serves the even versions).
private let mp25BitRates: InlineArray<15, UInt32> = [
    0, 8000, 16000, 24000, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 144000, 160000,
]
private let mp3BitRates: InlineArray<15, UInt32> = [
    0, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 160000, 192000, 224000, 256000, 320000,
]
private let mp3SampleRates: InlineArray<3, UInt32> = [44100, 48000, 32000]

/// Whether the `length` bytes of `sequence` from `offset` are `expected`, which packs them first byte highest.
///
/// Inlined with a literal `length`, it is a few compares and no memory but the input's.
@inline(always)
private func sequenceHasBytes(_ sequence: Span<UInt8>, at offset: UInt, _ expected: UInt64, length: UInt) -> Bool {
    let count = UInt(bitPattern: sequence.count)
    if length > count || offset > count - length {
        return false
    }
    var actual: UInt64 = 0
    for i in 0..<length {
        actual = actual << 8 | UInt64(sequence[Int(bitPattern: offset + i)])
    }
    return actual == expected
}

// The table's signatures are checked in its order. Each is the bytes the pattern holds, with the bytes it masks out
// (the four bytes after "FORM" and "RIFF") not read.
private func audioTypeFromTable(_ sequence: Span<UInt8>) -> AudioVideoType {
    // "FORM", four bytes, "AIFF": the AIFF signature.
    if sequenceHasBytes(sequence, at: 0, 0x464F_524D, length: 4)
        && sequenceHasBytes(sequence, at: 8, 0x4149_4646, length: 4)
    {
        return .Aiff
    }
    // "ID3": the ID3v2-tagged MP3 signature.
    if sequenceHasBytes(sequence, at: 0, 0x49_4433, length: 3) {
        return .Mpeg
    }
    // "OggS" and NUL: the Ogg container signature.
    if sequenceHasBytes(sequence, at: 0, 0x4F_6767_5300, length: 5) {
        return .Ogg
    }
    // "MThd" and the number 6 in 32 bits, big-endian: the MIDI signature.
    if sequenceHasBytes(sequence, at: 0, 0x4D54_6864_0000_0006, length: 8) {
        return .Midi
    }
    // "RIFF", four bytes, "AVI ": the AVI signature.
    if sequenceHasBytes(sequence, at: 0, 0x5249_4646, length: 4)
        && sequenceHasBytes(sequence, at: 8, 0x4156_4920, length: 4)
    {
        return .Avi
    }
    // "RIFF", four bytes, "WAVE": the WAVE signature.
    if sequenceHasBytes(sequence, at: 0, 0x5249_4646, length: 4)
        && sequenceHasBytes(sequence, at: 8, 0x5741_5645, length: 4)
    {
        return .Wave
    }
    // "fLaC": not in the specification.
    if sequenceHasBytes(sequence, at: 0, 0x664C_6143, length: 4) {
        return .Flac
    }
    return .None
}

private func hasSignatureForMP4(_ sequence: Span<UInt8>) -> Bool {
    let length = sequence.count
    if length < 12 {
        return false
    }
    let boxSize = UInt32(sequence[0]) << 24 | UInt32(sequence[1]) << 16 | UInt32(sequence[2]) << 8 | UInt32(sequence[3])
    if length < Int(boxSize) || boxSize % 4 != 0 {
        return false
    }
    // "ftyp".
    if sequence[4] != 0x66 || sequence[5] != 0x74 || sequence[6] != 0x79 || sequence[7] != 0x70 {
        return false
    }
    // The major brand "mp4".
    if sequence[8] == 0x6D && sequence[9] == 0x70 && sequence[10] == 0x34 {
        return true
    }
    // The compatible brands, from byte 16: the four bytes of the major brand's version are skipped. boxSize is a
    // multiple of 4 and at most length, so each brand read is in bounds.
    var bytesRead = 16
    while bytesRead < Int(boxSize) {
        if sequence[bytesRead] == 0x6D && sequence[bytesRead + 1] == 0x70 && sequence[bytesRead + 2] == 0x34 {
            return true
        }
        bytesRead += 4
    }
    return false
}

/// The width of the WebM variable-size integer at the start offset, or nil where the integer does not fit.
///
/// The width is read from the first byte only, whatever the marker bit: a width of 1 is returned for any one byte.
/// The value is not returned: the sniffer uses only the width. Where the width is above 1, an integer whose last byte
/// is the input's last byte is rejected: the index is checked after each byte is read.
private func parseWebMVintSize(_ sequence: Span<UInt8>, at start: Int) -> Int? {
    let available = sequence.count - start
    var mask: UInt8 = 128
    var numberSize = 1
    while numberSize < 8 && numberSize < available {
        if sequence[start] & mask != 0 {
            break
        }
        mask >>= 1
        numberSize += 1
    }
    var index = 1
    // TODO: spec is wrong, we've already read the first digit, should be value of number size - 1.
    var bytesRemaining = numberSize - 1
    while bytesRemaining != 0 {
        index += 1
        // If index is greater or equal than length, abort these steps.
        if index >= available {
            return nil
        }
        bytesRemaining -= 1
    }
    return numberSize
}

private func hasSignatureForWebM(_ sequence: Span<UInt8>) -> Bool {
    // The offsets are unsigned, so that the loop's own guard against the length proves each Span index in bounds.
    let length = UInt(bitPattern: sequence.count)
    if length < 4 {
        return false
    }
    // The EBML magic.
    if !sequenceHasBytes(sequence, at: 0, 0x1A45_DFA3, length: 4) {
        return false
    }
    var iter: UInt = 4
    while iter < length && iter < 38 {
        // The DocType element's id.
        if iter + 1 < length && sequence[Int(bitPattern: iter)] == 0x42 && sequence[Int(bitPattern: iter + 1)] == 0x82 {
            iter += 2
            if iter >= length {
                break
            }
            // A vint that does not fit ends the whole match, not only this iteration.
            guard let numberSize = parseWebMVintSize(sequence, at: Int(bitPattern: iter)) else {
                return false
            }
            iter += UInt(bitPattern: numberSize)
            // TODO: this is a spec error. "If iter is less than length - 4, abort these steps" will always be less than
            // length - 4 unless an error occurred.
            while iter < length && sequence[Int(bitPattern: iter)] == 0 {
                iter += 1
            }
            // length is at least 4 here. These two bounds are not the exact ones for the reads below them, and they
            // decide which inputs match.
            if iter >= length - 4 {
                break
            }
            // "webm".
            if sequenceHasBytes(sequence, at: iter, 0x7765_626D, length: 4) {
                return true
            }
            // Case for matroska: treat it as webm.
            if iter + 8 >= length {
                break
            }
            // "matroska".
            if sequenceHasBytes(sequence, at: iter, 0x6D61_7472_6F73_6B61, length: 8) {
                return true
            }
        }
        iter += 1
    }
    return false
}

private func matchMP3Header(_ sequence: Span<UInt8>, at s: Int) -> Bool {
    if sequence.count - s < 4 {
        return false
    }
    if sequence[s] != 0xFF || (sequence[s + 1] & 0xE0) != 0xE0 {
        return false
    }
    let layer = (sequence[s + 1] & 0x06) >> 1
    if layer == 0 {
        return false
    }
    if (sequence[s + 2] & 0xF0) >> 4 == 15 {
        return false
    }
    if (sequence[s + 2] & 0x0C) >> 2 == 3 {
        return false
    }
    // Only layer III passes (the bits are 01).
    // FIXME: The spec text is incorrect and should be (according to ISO/IEC 11172-3 2.4.2.3: Header layer I: '11', layer II: '10', layer III: '01'):
    // See https://github.com/whatwg/mimesniff/issues/208
    // let final-layer be the result of 4 - ((sequence[s + 1] & 0x06) >> 1)
    // If final-layer is not 3, return false.
    return 4 - Int(layer) == 3
}

private func mp3FrameSize(_ sequence: Span<UInt8>) -> UInt32 {
    let version = (sequence[1] & 0x18) >> 3
    let bitRateIndex = Int((sequence[2] & 0xF0) >> 4)
    let bitRate = (version & 1) != 0 ? mp3BitRates[bitRateIndex] : mp25BitRates[bitRateIndex]
    // FIXME: Spec: this is true only for mpeg1
    var sampleRate = mp3SampleRates[Int((sequence[2] & 0x0C) >> 2)]
    // FIXME: https://github.com/whatwg/mimesniff/issues/209 handle MPEG2 and MPEG2.5 sampling rates.
    if version == 2 { // MPEG2
        sampleRate >>= 1
    } else if version == 0 { // MPEG2.5
        sampleRate >>= 2
    }
    let scale: UInt32 = (version & 1) != 0 ? 144 : 72
    var size = bitRate * scale / sampleRate
    if (sequence[2] & 0x02) >> 1 != 0 {
        size += 1
    }
    return size
}

private func hasSignatureForMP3WithoutID3(_ sequence: Span<UInt8>) -> Bool {
    if !matchMP3Header(sequence, at: 0) {
        return false
    }
    let skippedBytes = Int(mp3FrameSize(sequence))
    if skippedBytes < 4 || skippedBytes > sequence.count {
        return false
    }
    return matchMP3Header(sequence, at: skippedBytes)
}

/// The audio or video MIME type of the bytes, none if none: the table, then MP4, WebM and MP3.
private func audioOrVideoMIMEType(_ sequence: Span<UInt8>) -> AudioVideoType {
    let tableType = audioTypeFromTable(sequence)
    if tableType != .None {
        return tableType
    }
    if hasSignatureForMP4(sequence) {
        return .Mp4
    }
    if hasSignatureForWebM(sequence) {
        return .Webm
    }
    if hasSignatureForMP3WithoutID3(sequence) {
        return .Mpeg
    }
    return .None
}

/// Binary STL is an 80-byte header, a little-endian triangle count, then 50 bytes per triangle.
private func isBinarySTL(_ sequence: Span<UInt8>) -> Bool {
    let headerSize = 80
    let triangleCountSize = 4
    let triangleSize: UInt64 = 50
    if sequence.count < headerSize + triangleCountSize {
        return false
    }
    let triangleCount =
        UInt64(sequence[headerSize]) | UInt64(sequence[headerSize + 1]) << 8 | UInt64(sequence[headerSize + 2]) << 16
        | UInt64(sequence[headerSize + 3]) << 24
    return UInt64(sequence.count) == UInt64(headerSize + triangleCountSize) + triangleCount * triangleSize
}

// The signatures and order of USDLib's UsdStage::Open(buffer), then STL, which has no signature: binary STL is
// recognized by its size, ASCII STL by its leading keyword.
private func modelMIMEType(_ sequence: Span<UInt8>) -> ModelType {
    // "PXR-USDC" and "#usda ".
    if sequenceHasBytes(sequence, at: 0, 0x5058_522D_5553_4443, length: 8)
        || sequenceHasBytes(sequence, at: 0, 0x2375_7364_6120, length: 6)
    {
        return .Usd
    }
    // "PK" and the bytes 3 and 4.
    if sequenceHasBytes(sequence, at: 0, 0x504B_0304, length: 4) {
        return .Usdz
    }
    // "glTF".
    if sequenceHasBytes(sequence, at: 0, 0x676C_5446, length: 4) {
        return .GltfBinary
    }
    // "{".
    if sequenceHasBytes(sequence, at: 0, 0x7B, length: 1) {
        return .GltfJson
    }
    // "solid".
    if isBinarySTL(sequence) || sequenceHasBytes(sequence, at: 0, 0x736F_6C69_64, length: 5) {
        return .Stl
    }
    return .None
}

/// The audio or video type of the bytes.
@_expose(Cxx)
func sniffMIMETypeImpl(_ content: borrowing WebCore.MediaParserBytes) -> WebCore.MIMESnifferAudioVideoType {
    let bytes: Span<UInt8> = content.span()
    return audioOrVideoMIMEType(bytes)
}

/// The model type of the bytes.
@_expose(Cxx)
func sniffModelMIMETypeImpl(_ content: borrowing WebCore.MediaParserBytes) -> WebCore.MIMESnifferModelType {
    let bytes: Span<UInt8> = content.span()
    return modelMIMEType(bytes)
}

#endif // ENABLE_WEBCORE_SWIFT
