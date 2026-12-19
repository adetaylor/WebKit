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

#if ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_SOURCE

// The safe Span overloads Swift synthesizes for the views' span() call a Span initializer from Cxx, which Xcode
// builds don't find unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.MediaParsersCxxBridging

private let isobmffMvhdType: UInt32 = 0x6D76_6864 // "mvhd"
private let isobmffTrakType: UInt32 = 0x7472_616B // "trak"
private let isobmffTkhdType: UInt32 = 0x746B_6864 // "tkhd"
private let isobmffEdtsType: UInt32 = 0x6564_7473 // "edts"
private let isobmffElstType: UInt32 = 0x656C_7374 // "elst"

// A child box found in a container body: its type, where its body lies in the container, and its whole size.
private struct ISOBMFFChildBox {
    let type: UInt32
    let bodyStart: Int
    let bodyEnd: Int
    let consumed: Int
}

// Reads `count` bytes of `data` at `offset` as a big-endian number, or nil when they are not all there.
private func isobmffReadBigEndian(_ data: Span<UInt8>, at offset: Int, count: Int) -> UInt64? {
    guard offset >= 0, offset <= data.count, data.count - offset >= count else { return nil }
    var value: UInt64 = 0
    for index in 0..<count {
        value = (value << 8) | UInt64(data[offset + index])
    }
    return value
}

private func isobmffReadUInt32(_ data: Span<UInt8>, at offset: Int) -> UInt32? {
    guard let value = isobmffReadBigEndian(data, at: offset, count: 4) else { return nil }
    return UInt32(truncatingIfNeeded: value)
}

// The box header at `offset`: the child's type, its body range (following the 8 or 16 byte header) and the total box size
// (header + body). Bound-checked: size 1 reads the 64-bit size, and a box smaller than its header or larger than what is
// left is malformed.
private func isobmffNextChildBox(_ data: Span<UInt8>, at offset: Int) -> ISOBMFFChildBox? {
    let remaining = data.count - offset
    guard remaining >= 8,
        let size = isobmffReadUInt32(data, at: offset),
        let type = isobmffReadUInt32(data, at: offset + 4)
    else { return nil }

    var totalSize = UInt64(size)
    var headerSize = 8
    if size == 1 {
        guard remaining >= 16, let extendedSize = isobmffReadBigEndian(data, at: offset + 8, count: 8) else { return nil }
        totalSize = extendedSize
        headerSize = 16
    } else if size == 0 {
        // size == 0 means "extends to end of file"; in a buffered moov body
        // we treat this as "rest of container".
        totalSize = UInt64(remaining)
    }

    guard totalSize >= UInt64(headerSize), totalSize <= UInt64(remaining) else { return nil }
    let consumed = Int(totalSize)
    return ISOBMFFChildBox(type: type, bodyStart: offset + headerSize, bodyEnd: offset + consumed, consumed: consumed)
}

// FullBox: u8 version + u24 flags. Returns the version, nil on truncation.
private func isobmffFullBoxVersion(_ body: Span<UInt8>) -> UInt8? {
    body.count < 4 ? nil : body[0]
}

// mvhd (FullBox): timescale at body offset 12 (v0) or 20 (v1), uint32 big-endian.
// tkhd (FullBox): track_ID at body offset 12 (v0) or 20 (v1), uint32 big-endian.
private func isobmffVersionedUInt32(_ body: Span<UInt8>) -> UInt32? {
    guard let version = isobmffFullBoxVersion(body) else { return nil }
    let offset = version == 1 ? 20 : 12
    guard body.count >= offset + 4 else { return nil }
    return isobmffReadUInt32(body, at: offset)
}

// elst (FullBox): looks at entry 0 only. If it's an empty edit
// (media_time == -1), returns segment_duration; otherwise nil.
private func isobmffElstEmptyEditDuration(_ body: Span<UInt8>) -> UInt64? {
    guard let version = isobmffFullBoxVersion(body), body.count >= 8,
        let entryCount = isobmffReadUInt32(body, at: 4), entryCount != 0
    else { return nil }

    if version == 1 {
        guard body.count >= 8 + 16,
            let segmentDuration = isobmffReadBigEndian(body, at: 8, count: 8),
            let mediaTime = isobmffReadBigEndian(body, at: 16, count: 8),
            Int64(bitPattern: mediaTime) == -1
        else { return nil }
        return segmentDuration
    }

    guard body.count >= 8 + 8,
        let segmentDuration = isobmffReadUInt32(body, at: 8),
        let mediaTime = isobmffReadUInt32(body, at: 12),
        Int32(bitPattern: mediaTime) == -1
    else { return nil }
    return UInt64(segmentDuration)
}

// The first elst of an edts that yields an empty edit.
private func isobmffEmptyEditDurationInEdts(_ edtsBody: Span<UInt8>) -> UInt64? {
    var offset = 0
    while offset < edtsBody.count {
        guard let child = isobmffNextChildBox(edtsBody, at: offset), child.consumed != 0 else { return nil }
        if child.type == isobmffElstType {
            let duration = isobmffElstEmptyEditDuration(edtsBody.extracting(child.bodyStart..<child.bodyEnd))
            if duration != nil {
                return duration
            }
        }
        offset += child.consumed
    }
    return nil
}

// A trak's track ID and the duration of its empty edit: the last tkhd and the last edts decide, whether or not they
// yielded a value. A track ID of 0 or a duration above Int64.max rejects the track.
private func isobmffTrackEdit(_ trakBody: Span<UInt8>) -> (trackID: UInt32, duration: Int64)? {
    var trackID: UInt32?
    var emptyEditDuration: UInt64?

    var offset = 0
    while offset < trakBody.count {
        guard let child = isobmffNextChildBox(trakBody, at: offset), child.consumed != 0 else { break }
        if child.type == isobmffTkhdType {
            trackID = isobmffVersionedUInt32(trakBody.extracting(child.bodyStart..<child.bodyEnd))
        } else if child.type == isobmffEdtsType {
            emptyEditDuration = isobmffEmptyEditDurationInEdts(trakBody.extracting(child.bodyStart..<child.bodyEnd))
        }
        offset += child.consumed
    }

    guard let trackID, trackID != 0, let emptyEditDuration, emptyEditDuration <= UInt64(Int64.max) else { return nil }
    return (trackID, Int64(emptyEditDuration))
}

// Appends one MediaParserTrackEdit (the track ID, and the empty edit's duration in the movie timescale) to `edits` for
// each trak whose first edit list entry is an empty edit.
@_expose(Cxx)
func parseMoovBodyImpl(_ moovBody: borrowing WebCore.MediaParserBytes, _ edits: inout WebCore.MediaParserTrackEditVector) {
    let bytes: Span<UInt8> = moovBody.span()

    // First pass: locate mvhd to learn the movie timescale.
    var movieTimescale: UInt32 = 0
    var offset = 0
    while offset < bytes.count && movieTimescale == 0 {
        guard let child = isobmffNextChildBox(bytes, at: offset), child.consumed != 0 else { break }
        if child.type == isobmffMvhdType {
            let timescale = isobmffVersionedUInt32(bytes.extracting(child.bodyStart..<child.bodyEnd))
            movieTimescale = timescale ?? 0
        }
        offset += child.consumed
    }
    guard movieTimescale != 0 else { return }

    // Second pass: collect per-trak empty edits in movie timescale.
    offset = 0
    while offset < bytes.count {
        guard let child = isobmffNextChildBox(bytes, at: offset), child.consumed != 0 else { break }
        if child.type == isobmffTrakType {
            if let edit = isobmffTrackEdit(bytes.extracting(child.bodyStart..<child.bodyEnd)) {
                var trackEdit = WebCore.MediaParserTrackEdit()
                trackEdit.trackID = UInt64(edit.trackID)
                trackEdit.timeValue = edit.duration
                trackEdit.timeScale = movieTimescale
                WebCore.appendTrackEdit(&edits, trackEdit)
            }
        }
        offset += child.consumed
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_SOURCE
