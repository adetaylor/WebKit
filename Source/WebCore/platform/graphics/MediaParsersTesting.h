/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/ISOParseResults.h>
#include <WebCore/MediaParsersCxxBridging.h>
#include <WebCore/PlatformExportMacros.h>
#include <WebCore/VideoCodecParameterTypes.h>
#include <cstdint>
#include <optional>
#include <wtf/text/WTFString.h>

// The ISO box and codec parsers that Swift implements and no C++ calls, for TestWebKitAPI's tests of them. C++ sees only
// the entries Swift exposes, so each runs the parser the way its callers do and returns what the tests check, as values.

namespace WebCore {

// What reading a box from the start of bytes gives: whether it succeeded, and the fields the parse
// set, which a failed parse leaves as far as it got. Byte payloads are ranges of the bytes that were read.
template<typename Fields>
struct MediaParserReadForTesting {
    bool succeeded { false };
    Fields fields;
};

using ISOOriginalFormatReadForTesting = MediaParserReadForTesting<ISOOriginalFormatBoxFields>;
using ISOSchemeTypeReadForTesting = MediaParserReadForTesting<ISOSchemeTypeBoxFields>;
using ISOTrackEncryptionReadForTesting = MediaParserReadForTesting<ISOTrackEncryptionBoxFields>;
using ISOProtectionSchemeInfoReadForTesting = MediaParserReadForTesting<ISOProtectionSchemeInfoBoxFields>;
using ISOProtectionSystemSpecificHeaderReadForTesting = MediaParserReadForTesting<ISOProtectionSystemSpecificHeaderBoxFields>;
using ISOFairPlayStreamingKeyRequestReadForTesting = MediaParserReadForTesting<ISOFairPlayStreamingKeyRequestBoxFields>;
using ISOWebVTTCueReadForTesting = MediaParserReadForTesting<ISOWebVTTCueRanges>;

// A 'pssh' whose data is an 'fpsd': its fields, and the requests the parse appended, which stay if it then fails.
struct ISOFairPlayStreamingPsshReadForTesting {
    bool succeeded { false };
    ISOFairPlayStreamingPsshBoxFields fields;
    ISOFairPlayStreamingKeyRequestBoxFieldsVector requests;
};

// What a @cxx @implementation returns for a std::optional, which Swift builds with CxxOptional's init(optional:).
using OptionalByteForTesting = std::optional<uint8_t>;
static_assert(sizeof(OptionalByteForTesting) == 2);

WEBCORE_EXPORT ISOOriginalFormatReadForTesting readISOOriginalFormatBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOSchemeTypeReadForTesting readISOSchemeTypeBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOTrackEncryptionReadForTesting readISOTrackEncryptionBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOProtectionSchemeInfoReadForTesting readISOProtectionSchemeInfoBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOProtectionSystemSpecificHeaderReadForTesting readISOProtectionSystemSpecificHeaderBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOFairPlayStreamingKeyRequestReadForTesting readISOFairPlayStreamingKeyRequestBoxForTesting(MediaParserByteVector);
WEBCORE_EXPORT ISOFairPlayStreamingPsshReadForTesting readISOFairPlayStreamingPsshBoxForTesting(MediaParserByteVector);
// The cue's string boxes as ISOWebVTTCue::read finds them.
WEBCORE_EXPORT ISOWebVTTCueReadForTesting readISOWebVTTCueForTesting(MediaParserByteVector);

// H264BitstreamParser::parseSpsMaxNumReorderFrames: the SPS NAL unit, header byte included.
WEBCORE_EXPORT OptionalByteForTesting parseH264SpsMaxNumReorderFramesForTesting(MediaParserByteVector);
WEBCORE_EXPORT AVCParametersResult parseAVCDecoderConfigurationRecordForTesting(MediaParserByteVector);
WEBCORE_EXPORT DoViParametersResult parseDoViDecoderConfigurationRecordForTesting(MediaParserByteVector);
WEBCORE_EXPORT String createAVCCodecParametersStringForTesting(AVCParameters);

} // namespace WebCore
