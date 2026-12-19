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

import Foundation
import Testing
private import WebCore_Private.Core.ISOParseResults
private import WebCore_Private.Core.MediaParsersTesting
import wtf

// Tests of the ISO box readers. The box parsers are Swift and internal to WebCore, so each test reads its bytes through a
// MediaParsersTesting entry, which returns the fields the parse set; byte payloads are ranges of the bytes that were read.

/// A four character code, such as 'mp4a'.
private func fourCC(_ code: StaticString) -> UInt32 {
    code.description.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
}

/// The bytes of a base64 string, whose padding may be missing.
private func decodeBase64(_ string: Swift.String) -> [UInt8] {
    let missing: Int = (4 - string.count % 4) % 4
    let padding = Swift.String(repeating: "=", count: missing)
    let padded = string + padding
    return Array(Data(base64Encoded: padded) ?? Data())
}

private func vector(_ bytes: [UInt8]) -> WebCore.MediaParserByteVector {
    var result = WebCore.MediaParserByteVector()
    WebCore.appendBytes(&result, bytes.span)
    return result
}

/// The bytes of `bytes` that a range covers; none if the parse did not read them.
private func slice(_ bytes: [UInt8], _ range: WebCore.ISOByteRange, wasRead: Bool = true) -> [UInt8] {
    guard wasRead else { return [] }
    return Array(bytes[range.offset..<(range.offset + range.size)])
}

private func isKeyID(_ id: WebCore.InlineBytes16, _ expected: [UInt8]) -> Bool {
    var high: UInt64 = 0
    var low: UInt64 = 0
    for byte in expected[0..<8] { high = (high << 8) | UInt64(byte) }
    for byte in expected[8..<16] { low = (low << 8) | UInt64(byte) }
    return id.high == high && id.low == low
}

private let base64EncodedSinfWithKeyID3: Swift.String =
    "AAAAYXNpbmYAAAAMZnJtYW1wNGEAAAAUc2NobQAAAABjYmNzAAEAAAAAADlzY2hpAAAAMXRlbmMBAAAAAAABAAAAAAAAAAAAAAAAAAAAAAMQ1fvWuC7ZPk75iuQJMe4ztw=="

private let base64EncodedPsshWithAssetId: Swift.String =
    "AAAAsHBzc2gAAAAAlM6G+wf/T0OtuJPS+paMogAAAJAAAACQZnBzZAAAABBmcHNpAAAAAGNlbmMAAAA8ZnBzawAAABxma3JpAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAYZmthaQAAAAAAAAAAAAAAAAAAAPEAAAA8ZnBzawAAABxma3JpAAAAAAAAAAAAAAAAAAAAAAAAAAIAAAAYZmthaQAAAAAAAAAAAAAAAAAAAPI="

private let base64EncodedPsshV1WithKeyIDs: Swift.String =
    "AAAASHBzc2gBAAAAEHfv7MCyTQKs4zweUuL7SwAAAAIAAAAAAAAAAAAAAAAAAACqAAAAAAAAAAAAAAAAAAAAuwAAAAREQVRB"

private let base64EncodedWebVTTCue: Swift.String = "AAAAPnZ0dGMAAAANaWRlbmN1ZS0xAAAAFHN0dGdhbGlnbjpjZW50ZXIAAAAVcGF5bEhlbGxvLCB3b3JsZCE="

private func keyID(last: UInt8) -> [UInt8] {
    Array(repeating: 0, count: 15) + [last]
}

@Suite("ISOBox")
struct ISOBoxTests {
    @Test
    func protectionSchemeInfoBox() throws {
        let bytes = decodeBase64(base64EncodedSinfWithKeyID3)
        #expect(bytes.count == 97)

        let result = WebCore.readISOProtectionSchemeInfoBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        let fields = result.fields
        #expect(fields.originalFormat.dataFormat == fourCC("mp4a"))

        try #require(fields.schemeTypeWasRead)
        #expect(fields.schemeType.schemeType == fourCC("cbcs"))
        #expect(fields.schemeType.schemeVersion == 0x10000)

        try #require(fields.schemeInformationWasRead)
        try #require(fields.schemeInformation.trackEncryptionWasRead)
        let trackEncryption = fields.schemeInformation.trackEncryption
        #expect(trackEncryption.defaultCryptByteBlock == 0)
        #expect(trackEncryption.defaultSkipByteBlock == 0)
        #expect(trackEncryption.defaultIsProtected == 1)
        #expect(trackEncryption.defaultPerSampleIVSize == 0)

        #expect(trackEncryption.hasDefaultKID)
        #expect(isKeyID(trackEncryption.defaultKID, keyID(last: 3)))

        let defaultIV: [UInt8] = [0xD5, 0xFB, 0xD6, 0xB8, 0x2E, 0xD9, 0x3E, 0x4E, 0xF9, 0x8A, 0xE4, 0x09, 0x31, 0xEE, 0x33, 0xB7]
        #expect(slice(bytes, trackEncryption.defaultConstantIV, wasRead: trackEncryption.defaultConstantIVWasRead) == defaultIV)
    }

    @Test
    func fairPlayStreamingPsshBox() throws {
        let bytes = decodeBase64(base64EncodedPsshWithAssetId)
        #expect(bytes.count == 176)

        let result = WebCore.readISOFairPlayStreamingPsshBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        #expect(result.fields.initData.info.scheme == fourCC("cenc"))

        try #require(result.requests.size() == 2)
        let first = result.requests[0]
        #expect(slice(bytes, first.requestInfo.keyID, wasRead: first.requestInfo.keyIDWasRead) == keyID(last: 1))
        try #require(first.hasAssetID)
        #expect(slice(bytes, first.assetID.data, wasRead: first.assetID.dataWasRead) == keyID(last: 0xF1))

        let second = result.requests[1]
        #expect(slice(bytes, second.requestInfo.keyID, wasRead: second.requestInfo.keyIDWasRead) == keyID(last: 2))
        try #require(second.hasAssetID)
        #expect(slice(bytes, second.assetID.data, wasRead: second.assetID.dataWasRead) == keyID(last: 0xF2))
    }

    @Test
    func originalFormatBox() throws {
        let bytes: [UInt8] = [0x00, 0x00, 0x00, 0x0C, 0x66, 0x72, 0x6D, 0x61, 0x6D, 0x70, 0x34, 0x61] // 'frma' 'mp4a'

        let result = WebCore.readISOOriginalFormatBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        #expect(result.fields.dataFormat == fourCC("mp4a"))
        #expect(result.fields.box.size == 12)
    }

    @Test
    func schemeTypeBox() throws {
        let bytes: [UInt8] = [
            0x00, 0x00, 0x00, 0x14, 0x73, 0x63, 0x68, 0x6D, // 'schm'
            0x00, 0x00, 0x00, 0x00,
            0x63, 0x62, 0x63, 0x73, // 'cbcs'
            0x00, 0x01, 0x00, 0x00,
        ]

        let result = WebCore.readISOSchemeTypeBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        #expect(result.fields.schemeType == fourCC("cbcs"))
        #expect(result.fields.schemeVersion == 0x10000)
    }

    // The version 1 'tenc' payload carries a crypt/skip byte pattern, which the version 0 payload does not. The sinf
    // fixture above only exercises a constant-IV box, so cover the pattern-encryption path explicitly.
    @Test
    func trackEncryptionBoxV1PatternEncryption() throws {
        let bytes: [UInt8] = [
            0x00, 0x00, 0x00, 0x20, 0x74, 0x65, 0x6E, 0x63, // 'tenc'
            0x01, 0x00, 0x00, 0x00, // version 1, flags 0
            0x00, // reserved
            0x19, // cryptByteBlock = 1, skipByteBlock = 9
            0x01, // defaultIsProtected
            0x08, // defaultPerSampleIVSize (non-zero, so no constant IV)
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10,
        ]

        let result = WebCore.readISOTrackEncryptionBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        let fields = result.fields

        try #require(fields.hasDefaultCryptAndSkipByteBlocks)
        #expect(fields.defaultCryptByteBlock == 1)
        #expect(fields.defaultSkipByteBlock == 9)
        #expect(fields.defaultIsProtected == 1)
        #expect(fields.defaultPerSampleIVSize == 8)

        #expect(fields.hasDefaultKID)
        #expect(isKeyID(fields.defaultKID, Array(1...16)))
        #expect(slice(bytes, fields.defaultConstantIV, wasRead: fields.defaultConstantIVWasRead).isEmpty)
    }

    // A version 1 'pssh' carries an explicit key ID list ahead of its data payload; a version 0 'pssh' does not.
    @Test
    func protectionSystemSpecificHeaderBoxV1KeyIDs() throws {
        let bytes = decodeBase64(base64EncodedPsshV1WithKeyIDs)
        #expect(bytes.count == 72)

        let result = WebCore.readISOProtectionSystemSpecificHeaderBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        let fields = result.fields

        // The common system ID, 1077efec-c0b2-4d02-ace3-3c1e52e2fb4b.
        #expect(fields.systemID.high == 0x1077_EFEC_C0B2_4D02)
        #expect(fields.systemID.low == 0xACE3_3C1E_52E2_FB4B)

        try #require(fields.keyIDsWereRead)
        let keyIDs = slice(bytes, fields.keyIDs)
        try #require(keyIDs.count == 32)
        #expect(keyIDs[15] == 0xAA)
        #expect(keyIDs[31] == 0xBB)

        #expect(slice(bytes, fields.data, wasRead: fields.dataWasRead) == Array("DATA".utf8))
    }

    // 'vttc' and its string sub-boxes had no coverage at all.
    @Test
    func webVTTCue() throws {
        let bytes = decodeBase64(base64EncodedWebVTTCue)
        #expect(bytes.count == 62)

        let result = WebCore.readISOWebVTTCueForTesting(vector(bytes))
        try #require(result.succeeded)

        func text(_ string: WebCore.ISOWebVTTCueString) -> Swift.String? {
            string.isPresent ? Swift.String(decoding: slice(bytes, string.contents), as: UTF8.self) : nil
        }
        #expect(text(result.fields.identifier) == "cue-1")
        #expect(text(result.fields.settings) == "align:center")
        #expect(text(result.fields.cueText) == "Hello, world!")
        #expect(text(result.fields.sourceID) == nil)
        #expect(text(result.fields.originalStartTime) == nil)
    }

    // 'fkvl' carries 32-bit key versions. Storing them in a byte vector silently truncated any value above 255.
    @Test
    func fairPlayStreamingKeyRequestBoxVersionList() throws {
        let bytes = decodeBase64("AAAAOGZwc2sAAAAcZmtyaQAAAAABAgMEBQYHCAkKCwwNDg8QAAAAFGZrdmwAAAABAAASNN6tvu8=")
        #expect(bytes.count == 56)

        let result = WebCore.readISOFairPlayStreamingKeyRequestBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        let fields = result.fields

        #expect(slice(bytes, fields.requestInfo.keyID, wasRead: fields.requestInfo.keyIDWasRead) == Array(1...16))

        try #require(fields.hasVersionList)
        let versionBytes = slice(bytes, fields.versionList.appendedVersions)
        let versions = stride(from: 0, to: versionBytes.count, by: 4)
            .map { start in
                versionBytes[start..<(start + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            }
        #expect(versions == [1, 0x1234, 0xDEAD_BEEF])
    }

    // A version 0 'tenc' whose defaultPerSampleIVSize is zero carries a trailing constant IV, which the sinf fixture above
    // does exercise but only as part of a larger tree. Cover the standalone read of that trailing field.
    @Test
    func trackEncryptionBoxV0ConstantIV() throws {
        let bytes: [UInt8] = [
            0x00, 0x00, 0x00, 0x23, 0x74, 0x65, 0x6E, 0x63, // 'tenc'
            0x00, 0x00, 0x00, 0x00, // version 0, flags 0
            0x00, // reserved
            0x00, // reserved
            0x01, // defaultIsProtected
            0x00, // defaultPerSampleIVSize == 0, so a constant IV follows
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10,
            0x02, 0xAA, 0xBB, // constant IV: length byte + 2 bytes
        ]

        let result = WebCore.readISOTrackEncryptionBoxForTesting(vector(bytes))
        try #require(result.succeeded)
        let fields = result.fields

        #expect(fields.defaultIsProtected == 1)
        #expect(fields.defaultPerSampleIVSize == 0)
        #expect(!fields.hasDefaultCryptAndSkipByteBlocks)
        #expect(slice(bytes, fields.defaultConstantIV, wasRead: fields.defaultConstantIVWasRead) == [0xAA, 0xBB])
    }

    // MARK: - Malformed input
    //
    // Every bound in the 'pssh' parse is derived from the box's declared size, which the box parse only clamps down to the
    // bytes left in the view, never up to the size of the box's own header. These cover the resulting arithmetic edges.

    // A box declaring a size (8) smaller than its own header must be rejected. Version 0 with a zero dataSize, so no other
    // bound can reject it incidentally.
    @Test
    func protectionSystemSpecificHeaderBoxRejectsSizeSmallerThanHeader() {
        let bytes = decodeBase64("AAAACHBzc2gAAAAAEHfv7MCyTQKs4zweUuL7SwAAAADMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzA==")
        #expect(!bytes.isEmpty)

        let result = WebCore.readISOProtectionSystemSpecificHeaderBoxForTesting(vector(bytes))
        #expect(!result.succeeded)
    }

    // keyIDCount == 2^28 makes `keyIDCount * sizeof(KeyID)` wrap to exactly 0 when computed in 32-bit arithmetic,
    // defeating the bound on the key ID list.
    @Test
    func protectionSystemSpecificHeaderBoxRejectsOverflowingKeyIDCount() {
        let bytes = decodeBase64(
            "AAAAYHBzc2gBAAAAEHfv7MCyTQKs4zweUuL7SxAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        )
        #expect(!bytes.isEmpty)

        let result = WebCore.readISOProtectionSystemSpecificHeaderBoxForTesting(vector(bytes))
        #expect(!result.succeeded)
        #expect(slice(bytes, result.fields.keyIDs, wasRead: result.fields.keyIDsWereRead).isEmpty)
    }

    // A dataSize that reaches past the box's own end but stays inside the view must be rejected; bounding only by the view
    // would let the box absorb the sibling bytes that follow it.
    @Test
    func protectionSystemSpecificHeaderBoxRejectsDataSizePastBoxEnd() {
        let bytes = decodeBase64(
            "AAAAKHBzc2gAAAAAEHfv7MCyTQKs4zweUuL7SwAAAECqqqqqqqqqqru7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7u7s="
        )
        #expect(!bytes.isEmpty)

        let result = WebCore.readISOProtectionSystemSpecificHeaderBoxForTesting(vector(bytes))
        #expect(!result.succeeded)
        #expect(slice(bytes, result.fields.data, wasRead: result.fields.dataWasRead).isEmpty)
    }
}
