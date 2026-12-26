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

#import "config.h"

#if USE(CG)

#import "Helpers/Test.h"
#import <WebCore/CGRendererSPI.h>
#import <WebCore/Color.h>
#import <WebCore/ColorSpaceCG.h>
#import <WebCore/IntRect.h>
#import <limits>
#import <wtf/RetainPtr.h>

namespace TestWebKitAPI {

using namespace WebCore;

// MARK: enclosingIntRect(CGRect)

static void expectIntRect(const IntRect& rect, int x, int y, int width, int height)
{
    EXPECT_EQ(rect.x(), x);
    EXPECT_EQ(rect.y(), y);
    EXPECT_EQ(rect.width(), width);
    EXPECT_EQ(rect.height(), height);
}

TEST(ColorSpaceCG, EnclosingIntRectFinite)
{
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, 0, 0)), 0, 0, 0, 0);
    expectIntRect(enclosingIntRect(CGRectMake(1.5, 2.25, 3, 4.5)), 1, 2, 4, 5);
    expectIntRect(enclosingIntRect(CGRectMake(-1.5, -2.5, 1, 1)), -2, -3, 2, 2);
    // The origin is used as it is, and the max edge of the standardized rect: a negative size gives an empty rect.
    expectIntRect(enclosingIntRect(CGRectMake(10, 20, -4, -6)), 10, 20, 0, 0);
    expectIntRect(enclosingIntRect(CGRectMake(0.1, 0.9, 0.1, 0.05)), 0, 0, 1, 1);

    // The edges are computed in float: 2^24 + 1 narrows to 2^24, and 2^24 + 1.5 to 2^24 + 2.
    expectIntRect(enclosingIntRect(CGRectMake(16777217.0, 0, 0.5, 1)), 16777216, 0, 2, 1);
}

TEST(ColorSpaceCG, EnclosingIntRectSaturation)
{
    constexpr int intMax = std::numeric_limits<int>::max();
    constexpr int intMin = std::numeric_limits<int>::min();

#if CPU(ARM64)
    // Edges beyond int saturate.
    expectIntRect(enclosingIntRect(CGRectMake(3e9, 0, 1, 1)), intMax, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(-3e9, 0, 1, 1)), intMin, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, 3e9, 1)), 0, 0, intMax, 1);
    expectIntRect(enclosingIntRect(CGRectMake(-3e9, 0, 6e9, 1)), intMin, 0, -1, 1);
#else
    expectIntRect(enclosingIntRect(CGRectMake(3e9, 0, 1, 1)), intMin, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(-3e9, 0, 1, 1)), intMin, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, 3e9, 1)), 0, 0, intMin, 1);
#endif

    // A double beyond float's range narrows to an infinity.
#if CPU(ARM64)
    expectIntRect(enclosingIntRect(CGRectInfinite), intMin, intMin, -1, -1);
#else
    expectIntRect(enclosingIntRect(CGRectInfinite), intMin, intMin, 0, 0);
#endif
}

TEST(ColorSpaceCG, EnclosingIntRectInfinity)
{
    constexpr double infinity = std::numeric_limits<double>::infinity();
    constexpr int intMax = std::numeric_limits<int>::max();
    constexpr int intMin = std::numeric_limits<int>::min();

#if CPU(ARM64)
    expectIntRect(enclosingIntRect(CGRectMake(-infinity, 0, 1, 1)), intMin, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, infinity, 1)), 0, 0, intMax, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, 1, infinity)), 0, 0, 1, intMax);
#else
    expectIntRect(enclosingIntRect(CGRectMake(-infinity, 0, 1, 1)), intMin, 0, 0, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, infinity, 1)), 0, 0, intMin, 1);
    expectIntRect(enclosingIntRect(CGRectMake(0, 0, 1, infinity)), 0, 0, 1, intMin);
#endif
}

TEST(ColorSpaceCG, EnclosingIntRectNaN)
{
    constexpr double nan = std::numeric_limits<double>::quiet_NaN();

#if CPU(ARM64)
    // NaN converts to 0.
    expectIntRect(enclosingIntRect(CGRectMake(nan, 2, 10, 3)), 0, 2, 0, 3);
    expectIntRect(enclosingIntRect(CGRectMake(1, 2, nan, 3)), 1, 2, -1, 3);
    expectIntRect(enclosingIntRect(CGRectMake(1, 2, 3, nan)), 1, 2, 3, -2);
#else
    // NaN converts to INT_MIN; INT_MIN - 1 wraps to INT_MAX.
    constexpr int intMax = std::numeric_limits<int>::max();
    constexpr int intMin = std::numeric_limits<int>::min();
    expectIntRect(enclosingIntRect(CGRectMake(nan, 2, 10, 3)), intMin, 2, 0, 3);
    expectIntRect(enclosingIntRect(CGRectMake(1, 2, nan, 3)), 1, 2, intMax, 3);
#endif
}

// MARK: roundAndClampToSRGBALossy

static RetainPtr<CGColorRef> makeColor(CGColorSpaceRef colorSpace, std::initializer_list<CGFloat> components)
{
    return adoptCF(CGColorCreate(colorSpace, std::data(components)));
}

static void expectSRGBA(std::optional<SRGBA<uint8_t>> color, uint8_t red, uint8_t green, uint8_t blue, uint8_t alpha)
{
    ASSERT_TRUE(color.has_value());
    EXPECT_TRUE(*color == (SRGBA<uint8_t> { red, green, blue, alpha }));
}

TEST(ColorSpaceCG, RoundAndClampToSRGBALossyNull)
{
    EXPECT_FALSE(roundAndClampToSRGBALossy(nullptr).has_value());
}

TEST(ColorSpaceCG, RoundAndClampToSRGBALossyFourComponents)
{
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { 1, 0, 0, 1 }).get()), 255, 0, 0, 255);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { 0, 1, 0, 0 }).get()), 0, 255, 0, 0);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { 0.2, 0.4, 0.6, 0.8 }).get()), 51, 102, 153, 204);

    // The components are taken as sRGB whatever the color space is.
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(displayP3ColorSpaceSingleton(), { 1, 0, 0, 1 }).get()), 255, 0, 0, 255);
}

TEST(ColorSpaceCG, RoundAndClampToSRGBALossyTwoComponents)
{
    RetainPtr gray = adoptCF(CGColorSpaceCreateDeviceGray());
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(gray.get(), { 0, 1 }).get()), 0, 0, 0, 255);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(gray.get(), { 1, 0.2 }).get()), 255, 255, 255, 51);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(gray.get(), { 0.4, 0.6 }).get()), 102, 102, 102, 153);
}

TEST(ColorSpaceCG, RoundAndClampToSRGBALossyOutOfRange)
{
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(extendedSRGBColorSpaceSingleton(), { -0.5, 1.5, 2, 1 }).get()), 0, 255, 255, 255);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(extendedSRGBColorSpaceSingleton(), { -100, 100, 1, 1 }).get()), 0, 255, 255, 255);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(extendedSRGBColorSpaceSingleton(), { 1.0001, -0.0001, 0.5, 1 }).get()), 255, 0, 128, 255);
}

TEST(ColorSpaceCG, RoundAndClampToSRGBALossyHalfSteps)
{
    // Each component times 255 is exact in float; a half rounds away from zero.
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { 0.5, 0.25, 0.75, 0.125 }).get()), 128, 64, 191, 32);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { 0.375, 0.625, 0.875, 0.0625 }).get()), 96, 159, 223, 16);

    // Just below and above the half step between 0 and 1.
    float belowHalf = std::nextafter(0.5f / 255.0f, 0.0f);
    float aboveHalf = std::nextafter(0.5f / 255.0f, 1.0f);
    expectSRGBA(roundAndClampToSRGBALossy(makeColor(sRGBColorSpaceSingleton(), { belowHalf, aboveHalf, 0, 1 }).get()), static_cast<uint8_t>(std::lround(belowHalf * 255.0f)), static_cast<uint8_t>(std::lround(aboveHalf * 255.0f)), 0, 255);
}

// MARK: CGRendererCreateColor

TEST(ColorSpaceCG, CreateColorFromFourComponents)
{
    // A color space of three components takes the first three and the alpha.
    for (auto colorSpace : { sRGBColorSpaceSingleton(), displayP3ColorSpaceSingleton(), extendedSRGBColorSpaceSingleton() }) {
        RetainPtr color = adoptCF(CGRendererCreateColor(colorSpace, 0.25, 0.5, 0.75, 0.5));
        ASSERT_NE(color.get(), nullptr);
        EXPECT_EQ(CGColorGetNumberOfComponents(color.get()), 4u);
        auto components = CGColorGetComponents(color.get());
        EXPECT_EQ(components[0], 0.25);
        EXPECT_EQ(components[1], 0.5);
        EXPECT_EQ(components[2], 0.75);
        EXPECT_EQ(components[3], 0.5);
    }

    // Any other number of components would have CGColorCreate() read past the four the function holds (CMYK reads five),
    // and a missing color space has no color.
    RetainPtr gray = adoptCF(CGColorSpaceCreateDeviceGray());
    RetainPtr cmyk = adoptCF(CGColorSpaceCreateDeviceCMYK());
    EXPECT_EQ(CGRendererCreateColor(gray.get(), 1, 0, 0, 1), nullptr);
    EXPECT_EQ(CGRendererCreateColor(cmyk.get(), 1, 0, 0, 1), nullptr);
    EXPECT_EQ(CGRendererCreateColor(nullptr, 1, 0, 0, 1), nullptr);
}

// MARK: CGRendererCreatePatternColor

static void drawNothing(void*, CGContextRef)
{
}

TEST(ColorSpaceCG, CreatePatternColorOfColoredPattern)
{
    CGPatternCallbacks callbacks { 0, drawNothing, nullptr };
    RetainPtr pattern = adoptCF(CGPatternCreate(nullptr, CGRectMake(0, 0, 1, 1), CGAffineTransformIdentity, 1, 1, kCGPatternTilingConstantSpacing, true, &callbacks));
    ASSERT_NE(pattern.get(), nullptr);

    // A colored pattern's color space has no base color space, and its color has the alpha only.
    RetainPtr patternSpace = adoptCF(CGColorSpaceCreatePattern(nullptr));
    RetainPtr color = adoptCF(CGRendererCreatePatternColor(patternSpace.get(), pattern.get()));
    ASSERT_NE(color.get(), nullptr);
    EXPECT_EQ(CGColorGetAlpha(color.get()), 1);

    // A color space with a base color space or that is not a pattern's would have CGColorCreateWithPattern() read the base's
    // components, and the alpha the function holds is one.
    RetainPtr patternSpaceWithBase = adoptCF(CGColorSpaceCreatePattern(sRGBColorSpaceSingleton()));
    EXPECT_EQ(CGRendererCreatePatternColor(patternSpaceWithBase.get(), pattern.get()), nullptr);
    EXPECT_EQ(CGRendererCreatePatternColor(sRGBColorSpaceSingleton(), pattern.get()), nullptr);
}

// MARK: Color space singletons

struct ColorSpaceGetter {
    const char* label;
    CGColorSpaceRef (*getter)();
    ColorSpaceName name;
};

static const ColorSpaceGetter colorSpaceGetters[] = {
    { "sRGB", sRGBColorSpaceSingleton, ColorSpaceName::SRGB },
    { "adobeRGB1998", adobeRGB1998ColorSpaceSingleton, ColorSpaceName::A98RGB },
    { "displayP3", displayP3ColorSpaceSingleton, ColorSpaceName::DisplayP3 },
    { "extendedAdobeRGB1998", extendedAdobeRGB1998ColorSpaceSingleton, ColorSpaceName::ExtendedA98RGB },
    { "extendedDisplayP3", extendedDisplayP3ColorSpaceSingleton, ColorSpaceName::ExtendedDisplayP3 },
    { "extendedITUR_2020", extendedITUR_2020ColorSpaceSingleton, ColorSpaceName::ExtendedRec2020 },
    { "extendedLinearDisplayP3", extendedLinearDisplayP3ColorSpaceSingleton, ColorSpaceName::ExtendedLinearDisplayP3 },
    { "extendedLinearSRGB", extendedLinearSRGBColorSpaceSingleton, ColorSpaceName::ExtendedLinearSRGB },
    { "extendedROMMRGB", extendedROMMRGBColorSpaceSingleton, ColorSpaceName::ExtendedProPhotoRGB },
    { "extendedSRGB", extendedSRGBColorSpaceSingleton, ColorSpaceName::ExtendedSRGB },
    { "ITUR_2020", ITUR_2020ColorSpaceSingleton, ColorSpaceName::Rec2020 },
    { "linearDisplayP3", linearDisplayP3ColorSpaceSingleton, ColorSpaceName::LinearDisplayP3 },
    { "linearSRGB", linearSRGBColorSpaceSingleton, ColorSpaceName::LinearSRGB },
    { "ROMMRGB", ROMMRGBColorSpaceSingleton, ColorSpaceName::ProPhotoRGB },
    { "xyzD50", xyzD50ColorSpaceSingleton, ColorSpaceName::XYZ_D50 },
};

TEST(ColorSpaceCG, SingletonsAreUnretained)
{
    constexpr unsigned calls = 100;

    for (auto& entry : colorSpaceGetters) {
        SCOPED_TRACE(entry.label);
        CGColorSpaceRef first = entry.getter();
        ASSERT_NE(first, nullptr);
        auto retainCount = CFGetRetainCount(first);
        for (unsigned i = 0; i < calls; ++i)
            EXPECT_EQ(entry.getter(), first);
        EXPECT_EQ(CFGetRetainCount(first), retainCount);
    }
}

TEST(ColorSpaceCG, SingletonNames)
{
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(sRGBColorSpaceSingleton()), kCGColorSpaceSRGB));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(adobeRGB1998ColorSpaceSingleton()), kCGColorSpaceAdobeRGB1998));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(displayP3ColorSpaceSingleton()), kCGColorSpaceDisplayP3));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(extendedDisplayP3ColorSpaceSingleton()), kCGColorSpaceExtendedDisplayP3));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(extendedITUR_2020ColorSpaceSingleton()), kCGColorSpaceExtendedITUR_2020));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(extendedLinearDisplayP3ColorSpaceSingleton()), kCGColorSpaceExtendedLinearDisplayP3));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(extendedLinearSRGBColorSpaceSingleton()), kCGColorSpaceExtendedLinearSRGB));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(extendedSRGBColorSpaceSingleton()), kCGColorSpaceExtendedSRGB));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(ITUR_2020ColorSpaceSingleton()), kCGColorSpaceITUR_2020));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(linearDisplayP3ColorSpaceSingleton()), kCGColorSpaceLinearDisplayP3));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(linearSRGBColorSpaceSingleton()), kCGColorSpaceLinearSRGB));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(ROMMRGBColorSpaceSingleton()), kCGColorSpaceROMMRGB));
    EXPECT_TRUE(CFEqual(CGColorSpaceGetName(xyzD50ColorSpaceSingleton()), kCGColorSpaceGenericXYZ));

    EXPECT_TRUE(CGColorSpaceUsesExtendedRange(extendedAdobeRGB1998ColorSpaceSingleton()));
    EXPECT_TRUE(CGColorSpaceUsesExtendedRange(extendedROMMRGBColorSpaceSingleton()));
}

TEST(ColorSpaceCG, ColorSpaceForCGColorSpace)
{
    for (auto& entry : colorSpaceGetters) {
        SCOPED_TRACE(entry.label);
        auto name = colorSpaceForCGColorSpace(entry.getter());
        ASSERT_TRUE(name.has_value());
        EXPECT_EQ(*name, entry.name);
    }

    EXPECT_FALSE(colorSpaceForCGColorSpace(nullptr).has_value());
    RetainPtr gray = adoptCF(CGColorSpaceCreateDeviceGray());
    EXPECT_FALSE(colorSpaceForCGColorSpace(gray.get()).has_value());
}

} // namespace TestWebKitAPI

#endif // USE(CG)
