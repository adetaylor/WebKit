/*
 * Copyright (C) 2022 Apple Inc. All rights reserved.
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

#include <WebCore/PlatformExportMacros.h>
#include <WebCore/VideoCodecParameterTypes.h>
#include <optional>
#include <wtf/text/WTFString.h>

namespace WebCore {

enum class AV1ConfigurationProfile : uint8_t {
    Main         = 0,
    High         = 1,
    Professional = 2,
};

enum class AV1ConfigurationLevel : uint8_t {
    Level_2_0 = 0,
    Level_2_1 = 1,
    Level_2_2 = 2,
    Level_2_3 = 3,
    Level_3_0 = 4,
    Level_3_1 = 5,
    Level_3_2 = 6,
    Level_3_3 = 7,
    Level_4_0 = 8,
    Level_4_1 = 9,
    Level_4_2 = 10,
    Level_4_3 = 11,
    Level_5_0 = 12,
    Level_5_1 = 13,
    Level_5_2 = 14,
    Level_5_3 = 15,
    Level_6_0 = 16,
    Level_6_1 = 17,
    Level_6_2 = 18,
    Level_6_3 = 19,
    Level_7_0 = 20,
    Level_7_1 = 21,
    Level_7_2 = 22,
    Level_7_3 = 23,
    Level_Maximum = 31,
};

enum class AV1ConfigurationTier : uint8_t {
    Main = 0,
    High = 1,
};

enum class AV1ConfigurationChromaSubsampling : uint8_t {
    Subsampling_444            = 000,
    Subsampling_422            = 100,
    Subsampling_420_Unknown    = 110,
    Subsampling_420_Vertical   = 111,
    Subsampling_420_Colocated  = 112,
};

enum class AV1ConfigurationRange : uint8_t {
    VideoRange = 0,
    FullRange = 1,
};

// Ref: ISO/IEC 23091-2:2019
enum class AV1ConfigurationColorPrimaries : uint8_t {
    BT_709_6 = 1, // CP_BT_709
    Unspecified = 2,
    BT_470_6_M = 4,
    BT_470_7_BG = 5,
    BT_601_7 = 6,
    SMPTE_ST_240 = 7,
    Film = 8,
    BT_2020_Nonconstant_Luminance = 9,
    SMPTE_ST_428_1 = 10,
    SMPTE_RP_431_2 = 11,
    SMPTE_EG_432_1 = 12,
    EBU_Tech_3213_E = 22,
};

// Ref: ISO/IEC 23091-4:2019
enum class AV1ConfigurationTransferCharacteristics : uint8_t {
    BT_709_6 = 1,
    Unspecified = 2,
    BT_470_6_M = 4,
    BT_470_7_BG = 5,
    BT_601_7 = 6,
    SMPTE_ST_240 = 7,
    Linear = 8,
    Logrithmic = 9,
    Logrithmic_Sqrt = 10,
    IEC_61966_2_4 = 11,
    BT_1361_0 = 12,
    IEC_61966_2_1 = 13, // TC_SRGB
    BT_2020_10bit = 14,
    BT_2020_12bit = 15,
    SMPTE_ST_2084 = 16,
    SMPTE_ST_428_1 = 17,
    BT_2100_HLG = 18,
};

enum class AV1ConfigurationMatrixCoefficients : uint8_t {
    Identity = 0, // MC_IDENTITY
    BT_709_6 = 1,
    Unspecified = 2,
    FCC = 4,
    BT_470_7_BG = 5,
    BT_601_7 = 6,
    SMPTE_ST_240 = 7,
    YCgCo = 8,
    BT_2020_Nonconstant_Luminance = 9,
    BT_2020_Constant_Luminance = 10,
    SMPTE_ST_2085 = 11,
    Chromacity_Nonconstant_Luminance = 12,
    Chromacity_Constant_Luminance = 13,
    BT_2100_ICC = 14,
};

struct AV1CodecConfigurationRecord {
    static constexpr AV1ConfigurationProfile defaultProfile { AV1ConfigurationProfile::Main };
    static constexpr AV1ConfigurationLevel defaultLevel { AV1ConfigurationLevel::Level_2_0 };
    static constexpr AV1ConfigurationTier defaultTier { AV1ConfigurationTier::Main };
    static constexpr uint8_t defaultBitDepth { 8 };
    static constexpr uint8_t defaultMonochrome { 0 };
    static constexpr uint8_t defaultChromaSubsampling { static_cast<uint8_t>(AV1ConfigurationChromaSubsampling::Subsampling_420_Unknown) };
    static constexpr uint8_t defaultColorPrimaries { static_cast<uint8_t>(AV1ConfigurationColorPrimaries::BT_709_6) };
    static constexpr uint8_t defaultTransferCharacteristics { static_cast<uint8_t>(AV1ConfigurationTransferCharacteristics::BT_709_6) };
    static constexpr uint8_t defaultMatrixCoefficients { static_cast<uint8_t>(AV1ConfigurationMatrixCoefficients::BT_709_6) };
    static constexpr AV1ConfigurationRange defaultVideoFullRangeFlag { AV1ConfigurationRange::VideoRange };
    static constexpr uint32_t defaultWidth { 0 };
    static constexpr uint32_t defaultHeight { 0 };

    String codecName;
    AV1ConfigurationProfile profile { defaultProfile };
    AV1ConfigurationLevel level { defaultLevel };
    AV1ConfigurationTier tier { defaultTier };
    uint8_t bitDepth { defaultBitDepth };
    uint8_t monochrome { defaultMonochrome };
    uint8_t chromaSubsampling { defaultChromaSubsampling };
    uint8_t colorPrimaries { defaultColorPrimaries };
    uint8_t transferCharacteristics { defaultTransferCharacteristics };
    uint8_t matrixCoefficients { defaultMatrixCoefficients };
    AV1ConfigurationRange videoFullRangeFlag { defaultVideoFullRangeFlag };
    uint32_t width { defaultWidth };
    uint32_t height { defaultHeight };
};

// AV1CodecConfigurationRecord without its codecName, so that it crosses between C++ and Swift as a plain value.
struct AV1CodecFields {
    AV1ConfigurationProfile profile { AV1CodecConfigurationRecord::defaultProfile };
    AV1ConfigurationLevel level { AV1CodecConfigurationRecord::defaultLevel };
    AV1ConfigurationTier tier { AV1CodecConfigurationRecord::defaultTier };
    uint8_t bitDepth { AV1CodecConfigurationRecord::defaultBitDepth };
    uint8_t monochrome { AV1CodecConfigurationRecord::defaultMonochrome };
    uint8_t chromaSubsampling { AV1CodecConfigurationRecord::defaultChromaSubsampling };
    uint8_t colorPrimaries { AV1CodecConfigurationRecord::defaultColorPrimaries };
    uint8_t transferCharacteristics { AV1CodecConfigurationRecord::defaultTransferCharacteristics };
    uint8_t matrixCoefficients { AV1CodecConfigurationRecord::defaultMatrixCoefficients };
    AV1ConfigurationRange videoFullRangeFlag { AV1CodecConfigurationRecord::defaultVideoFullRangeFlag };
    uint32_t width { AV1CodecConfigurationRecord::defaultWidth };
    uint32_t height { AV1CodecConfigurationRecord::defaultHeight };
};

struct AV1CodecFieldsResult {
    AV1CodecFields fields;
    bool parsed { false };
};

// The parts of a VideoInfo that Swift computes from a stream's sequence header. Its codec string comes back in a
// MediaParserShortString of the caller's, so that the result of a stream without one, as most frames are, stays small.
struct AV1VideoInfoResult {
    VideoInfoFields videoInfo;
    bool created { false };
};

inline AV1CodecFields av1CodecFields(const AV1CodecConfigurationRecord& record)
{
    return {
        .profile = record.profile,
        .level = record.level,
        .tier = record.tier,
        .bitDepth = record.bitDepth,
        .monochrome = record.monochrome,
        .chromaSubsampling = record.chromaSubsampling,
        .colorPrimaries = record.colorPrimaries,
        .transferCharacteristics = record.transferCharacteristics,
        .matrixCoefficients = record.matrixCoefficients,
        .videoFullRangeFlag = record.videoFullRangeFlag,
        .width = record.width,
        .height = record.height,
    };
}

inline AV1CodecConfigurationRecord av1CodecConfigurationRecord(const AV1CodecFields& fields, String codecName)
{
    return {
        .codecName = WTF::move(codecName),
        .profile = fields.profile,
        .level = fields.level,
        .tier = fields.tier,
        .bitDepth = fields.bitDepth,
        .monochrome = fields.monochrome,
        .chromaSubsampling = fields.chromaSubsampling,
        .colorPrimaries = fields.colorPrimaries,
        .transferCharacteristics = fields.transferCharacteristics,
        .matrixCoefficients = fields.matrixCoefficients,
        .videoFullRangeFlag = fields.videoFullRangeFlag,
        .width = fields.width,
        .height = fields.height,
    };
}

// What a @cxx @implementation returns, which Swift spells through an alias. A record's is built by
// optionalAV1CodecConfigurationRecord() below, and the others with CxxOptional's init(optional:).
using OptionalAV1CodecConfigurationRecord = std::optional<AV1CodecConfigurationRecord>;
using OptionalAV1ConfigurationProfile = std::optional<AV1ConfigurationProfile>;
using OptionalAV1ConfigurationLevel = std::optional<AV1ConfigurationLevel>;
// FIXME: Return a 16-byte std::optional from a @cxx @implementation when its engaged flag is written (rdar://192728798).
static_assert(sizeof(OptionalAV1CodecConfigurationRecord) != 16);
static_assert(sizeof(OptionalAV1ConfigurationProfile) != 16);
static_assert(sizeof(OptionalAV1ConfigurationLevel) != 16);

// The optional of a parse's result, built in place, so that Swift makes no copy of the record: none if it did not parse.
// FIXME: Build the optional in Swift when Swift can construct a std::optional of a C++ record without a copy.
inline OptionalAV1CodecConfigurationRecord optionalAV1CodecConfigurationRecord(const AV1CodecFields& fields, bool parsed)
{
    if (!parsed)
        return std::nullopt;
    return av1CodecConfigurationRecord(fields, codecNameString(CodecKind::Av01));
}

// Implemented in Swift (AV1Utilities.swift), which reads each String's characters as a Span.
// FIXME: Take a const String& when @implementation can borrow a C++ value type.
WEBCORE_EXPORT OptionalAV1CodecConfigurationRecord parseAV1CodecParameters(String codecString);
// FIXME: Take a const AV1CodecConfigurationRecord& when @implementation can borrow a C++ value type.
WEBCORE_EXPORT String createAV1CodecParametersString(AV1CodecConfigurationRecord);
WEBCORE_EXPORT bool validateAV1ConfigurationRecord(AV1CodecConfigurationRecord);
// A whole string that parseInteger<uint8_t>() reads as one of the enumeration's values.
// FIXME: Take a const String& when @implementation can borrow a C++ value type.
WEBCORE_EXPORT OptionalAV1ConfigurationProfile parseAV1ProfileString(String);
WEBCORE_EXPORT OptionalAV1ConfigurationLevel parseAV1LevelString(String);

}
