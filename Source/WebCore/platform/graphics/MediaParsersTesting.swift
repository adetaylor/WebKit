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

// The safe Span overload Swift synthesizes for the vectors' span() calls a Span initializer from Cxx, which Xcode builds
// don't find unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.ISOParseResults
import WebCore_Private.Core.MediaParsersCxxBridging
import WebCore_Private.Core.MediaParsersTesting
import WebCore_Private.Core.VideoCodecParameterTypes
import wtf

// The entries of MediaParsersTesting.h. The ISO box parsers and the codec record parsers are internal to this module, so
// TestWebKitAPI reaches them through these: each reads its bytes the way its callers do and returns the parsed fields.

/// Passes the bytes as a Span.
///
/// An empty vector's data is null, which a Span is not made from.
private func withSpan<Result>(_ bytes: borrowing WebCore.MediaParserByteVector, _ body: (Span<UInt8>) -> Result) -> Result {
    if bytes.isEmpty() {
        let none: [UInt8] = []
        return body(none.span)
    }
    let span: Span<UInt8> = bytes.span()
    return body(span)
}

/// Reads the box at the start of `bytes` as its callers do, with read(_:at:); false if the read fails, which leaves the
/// fields the parse had set by then.
private func readFromStart<Box: ISOBoxInPlaceParsing>(_ box: inout Box, _ bytes: borrowing WebCore.MediaParserByteVector) -> Bool {
    withSpan(bytes) { span in
        var offset: UInt32 = 0
        return box.readInPlace(span, at: &offset)
    }
}

extension WebCore {
    /// Reads an 'frma' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOOriginalFormatBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOOriginalFormatReadForTesting {
        var box = OriginalFormatBox()
        var result = WebCore.ISOOriginalFormatReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads a 'schm' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOSchemeTypeBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOSchemeTypeReadForTesting {
        var box = SchemeTypeBox()
        var result = WebCore.ISOSchemeTypeReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads a 'tenc' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOTrackEncryptionBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOTrackEncryptionReadForTesting {
        var box = TrackEncryptionBox()
        var result = WebCore.ISOTrackEncryptionReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads a 'sinf' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOProtectionSchemeInfoBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOProtectionSchemeInfoReadForTesting {
        var box = ProtectionSchemeInfoBox()
        var result = WebCore.ISOProtectionSchemeInfoReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads a 'pssh' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOProtectionSystemSpecificHeaderBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOProtectionSystemSpecificHeaderReadForTesting {
        var box = PsshBox()
        var result = WebCore.ISOProtectionSystemSpecificHeaderReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads an 'fpsk' box from the start of the bytes.
    @cxx
    @implementation
    public static func readISOFairPlayStreamingKeyRequestBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOFairPlayStreamingKeyRequestReadForTesting {
        var box = FairPlayStreamingKeyRequestBox()
        var result = WebCore.ISOFairPlayStreamingKeyRequestReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        return result
    }

    /// Reads a 'pssh' box whose data is an 'fpsd' from the start of the bytes.
    @cxx
    @implementation
    public static func readISOFairPlayStreamingPsshBoxForTesting(
        _ bytes: WebCore.MediaParserByteVector
    ) -> WebCore.ISOFairPlayStreamingPsshReadForTesting {
        var box = FairPlayStreamingPsshBox()
        var result = WebCore.ISOFairPlayStreamingPsshReadForTesting()
        result.succeeded = readFromStart(&box, bytes)
        result.fields = box.fields
        box.initData.appendRequests(to: &result.requests)
        return result
    }

    /// Finds the string boxes of the 'vttc' box at the start of the bytes.
    @cxx
    @implementation
    public static func readISOWebVTTCueForTesting(_ bytes: WebCore.MediaParserByteVector) -> WebCore.ISOWebVTTCueReadForTesting {
        var result = WebCore.ISOWebVTTCueReadForTesting()
        result.succeeded = withSpan(bytes) { ISOWebVTTCueBox.read($0, into: &result.fields) }
        return result
    }

    /// The maximum number of reorder frames of an SPS NAL unit, header byte included.
    @cxx
    @implementation
    public static func parseH264SpsMaxNumReorderFramesForTesting(_ nalUnit: WebCore.MediaParserByteVector) -> WebCore.OptionalByteForTesting
    {
        .init(optional: withSpan(nalUnit) { h264SpsMaxNumReorderFrames($0) })
    }

    /// Parses an 'avcC' decoder configuration record.
    @cxx
    @implementation
    public static func parseAVCDecoderConfigurationRecordForTesting(
        _ record: WebCore.MediaParserByteVector
    ) -> WebCore.AVCParametersResult {
        withSpan(record) { parseAVCDecoderConfigurationRecord($0) }
    }

    /// Parses a 'dvcC' decoder configuration record.
    @cxx
    @implementation
    public static func parseDoViDecoderConfigurationRecordForTesting(
        _ record: WebCore.MediaParserByteVector
    ) -> WebCore.DoViParametersResult {
        withSpan(record) { parseDoViDecoderConfigurationRecord($0) }
    }

    /// The codec string of AVC parameters.
    @cxx
    @implementation
    public static func createAVCCodecParametersStringForTesting(_ parameters: WebCore.AVCParameters) -> WTF.String {
        WebCore.makeStringFromShortString(createAVCCodecParametersStringImpl(parameters))
    }
}

#endif // ENABLE_WEBCORE_SWIFT
