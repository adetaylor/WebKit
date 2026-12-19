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

#include "config.h"

#if ENABLE(MEDIA_STREAM)

#include <WebCore/MediaConstraints.h>
#include <WebCore/MediaConstraintsEvaluation.h>
#include <WebCore/RealtimeMediaSourceCapabilities.h>
#include <array>

namespace TestWebKitAPI {

// The width applyConstraints() asks a source for, given its current width and the capability's range.
static std::optional<int> widthForCapabilityRange(WebCore::IntConstraint&& constraint, int current, int capabilityMin, int capabilityMax)
{
    WebCore::RealtimeMediaSourceSupportedConstraints supportedConstraints;
    supportedConstraints.setSupportsWidth(true);
    WebCore::RealtimeMediaSourceCapabilities capabilities { supportedConstraints };
    capabilities.setWidth({ capabilityMin, capabilityMax });

    WebCore::MediaConstraints constraints;
    constraints.mandatoryConstraints.set(WebCore::MediaConstraintType::Width, WTF::move(constraint));
    constraints.isValid = true;

    auto evaluation = WebCore::evaluateMediaConstraints(constraints, { .capabilities = WebCore::mediaConstraintsCapabilities(capabilities), .size = { current, 0 } }, WebCore::MediaConstraintsEvaluationPurpose::VideoPresetConstraints);
    if (evaluation.hasInvalidConstraint || !evaluation.videoPresetConstraints.hasWidth)
        return std::nullopt;
    return evaluation.videoPresetConstraints.width;
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMinMaxPreservesValidCurrent)
{
    WebCore::IntConstraint constraint;
    constraint.setMin(640);
    constraint.setMax(1920);

    // Current value already satisfies [min, max] and there is no ideal, so it
    // should be left unchanged rather than jumping to max.
    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), 1280);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMinMaxClampsAboveMax)
{
    WebCore::IntConstraint constraint;
    constraint.setMin(640);
    constraint.setMax(1920);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 2000, 0, 4096), 1920);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMinMaxClampsBelowMin)
{
    WebCore::IntConstraint constraint;
    constraint.setMin(640);
    constraint.setMax(1920);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 100, 0, 4096), 640);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMaxOnlyClampsAboveMax)
{
    WebCore::IntConstraint constraint;
    constraint.setMax(1920);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 2000, 0, 4096), 1920);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMaxOnlyPreservesValidCurrent)
{
    WebCore::IntConstraint constraint;
    constraint.setMax(1920);

    // Current value already satisfies max and there is no ideal, so it
    // should be left unchanged rather than jumping to max.
    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), 1280);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMaxOnlyIgnoresCurrentBelowCapabilityMin)
{
    WebCore::IntConstraint constraint;
    constraint.setMax(1920);

    // Current value is below the capability's own minimum (e.g. an unset/default
    // value before the source has produced any frames), so it is not a valid current
    // value and must not be preserved; the constraint should still clamp to max.
    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 0, 1, 4096), 1920);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMinOnlyPreservesValidCurrent)
{
    WebCore::IntConstraint constraint;
    constraint.setMin(640);

    // Current value already satisfies min and there is no ideal, so it
    // should be left unchanged rather than jumping to min.
    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), 1280);
}

TEST(MediaConstraintsTest, ValueForCapabilityRangeMinMaxIdealIsUnaffected)
{
    WebCore::IntConstraint constraint;
    constraint.setMin(640);
    constraint.setMax(1920);
    constraint.setIdeal(1024);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), 1024);
}

TEST(MediaConstraintsTest, ExactOutsideCapabilityRangeIsInvalid)
{
    WebCore::IntConstraint constraint;
    constraint.setExact(5000);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), std::nullopt);
}

TEST(MediaConstraintsTest, IdealOutsideCapabilityRangeIsClamped)
{
    WebCore::IntConstraint constraint;
    constraint.setIdeal(5000);

    EXPECT_EQ(widthForCapabilityRange(WTF::move(constraint), 1280, 0, 4096), 4096);
}

// The preset a camera with a 640x480 and a 1280x720 preset, each at 1 to 30 fps, chooses for a size.
static WebCore::MediaVideoPresetMatch presetForSize(std::optional<int> width, std::optional<int> height, bool canResizeVideoFrames, bool hasSeveralVideoFrameObserversWithAdaptors = false)
{
    static constexpr std::array presets {
        WebCore::MediaVideoPresetValues { .width = 640, .height = 480, .firstFrameRate = 0, .frameRateCount = 1 },
        WebCore::MediaVideoPresetValues { .width = 1280, .height = 720, .firstFrameRate = 1, .frameRateCount = 1 },
    };
    static constexpr std::array frameRateRanges {
        WebCore::MediaFrameRateRangeValues { 1, 30 },
        WebCore::MediaFrameRateRangeValues { 1, 30 },
    };

    WebCore::MediaVideoPresetSearch search;
    search.constraints.hasWidth = !!width;
    search.constraints.width = width.value_or(0);
    search.constraints.hasHeight = !!height;
    search.constraints.height = height.value_or(0);
    search.hasSeveralVideoFrameObserversWithAdaptors = hasSeveralVideoFrameObserversWithAdaptors;
    search.settingsWidth = 1280;
    search.settingsHeight = 720;
    search.settingsFrameRate = 30;
    search.width = 1280;
    search.height = 720;
    search.frameRate = 30;
    search.zoom = 1;

    return WebCore::bestVideoPresetMatch({ presets, frameRateRanges, { }, canResizeVideoFrames }, search);
}

TEST(MediaConstraintsTest, CameraPresetMatchesAspectRatioByResizing)
{
    // AVVideoCaptureSource resizes its frames, so a 16:9 size comes from the 16:9 preset.
    auto match = presetForSize(640, 360, true);
    EXPECT_TRUE(match.found);
    EXPECT_EQ(match.presetIndex, 1u);
    EXPECT_EQ(match.width, 640);
    EXPECT_EQ(match.height, 360);
    EXPECT_EQ(match.frameRate, 30);
    EXPECT_EQ(match.zoom, 1);

    // A source that can't resize its frames takes the smallest preset that holds the size.
    match = presetForSize(640, 360, false);
    EXPECT_TRUE(match.found);
    EXPECT_EQ(match.presetIndex, 0u);
    EXPECT_EQ(match.width, 640);
    EXPECT_EQ(match.height, 360);
}

TEST(MediaConstraintsTest, CameraPresetKeepsSizeForSeveralResizingObservers)
{
    // With several resizing observers, a width at or below the current one changes nothing.
    EXPECT_FALSE(presetForSize(640, std::nullopt, true, true).found);

    auto match = presetForSize(640, std::nullopt, true);
    EXPECT_TRUE(match.found);
    EXPECT_EQ(match.width, 640);
}

} // namespace TestWebKitAPI

#endif // ENABLE(MEDIA_STREAM)
