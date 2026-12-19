/*
 * Copyright (C) 2005-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2006 Alexey Proskuryakov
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
#include "Font.h"

#include "Color.h"
#include "DoublePoint.h"
#include "FloatRect.h"
#include "FontCache.h"
#include "FontCascade.h"
#include "FontCustomPlatformData.h"
#include "FontDescription.h"
#include "LocaleCocoa.h"
#include "Logging.h"
#include "PathCG.h"
#include "SharedBuffer.h"
#include <CoreText/CoreText.h>
#include <float.h>
#include <pal/cf/CoreTextSoftLink.h>
#include <pal/spi/cf/CoreTextSPI.h>
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/Assertions.h>
#include <wtf/HexNumber.h>
#include <wtf/MathExtras.h>
#include <wtf/RetainPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/cf/VectorCF.h>

#if ENABLE(MULTI_REPRESENTATION_HEIC)
#include "MultiRepresentationHEICMetrics.h"
#endif

namespace WebCore {

#if PLATFORM(IOS_FAMILY)
bool fontFamilyShouldNotBeUsedForArabic(CFStringRef fontFamilyName)
{
    if (!fontFamilyName)
        return false;

    // Times New Roman and Arial are not performant enough to use. <rdar://problem/21333326>
    // FIXME <rdar://problem/12096835> remove this function once the above bug is fixed.
    return (CFStringCompare(CFSTR("Times New Roman"), fontFamilyName, 0) == kCFCompareEqualTo)
        || (CFStringCompare(CFSTR("Arial"), fontFamilyName, 0) == kCFCompareEqualTo);
}
#endif

void FontBase::platformInit()
{
    auto constexpr syntheticBoldScaleFactor = 36.0f;
    m_syntheticBoldOffset = m_platformData.syntheticBold() ? (m_platformData.size() / syntheticBoldScaleFactor) : 0.f;

    auto metrics = computePlatformMetrics();

    // Disable antialiasing when rendering with Ahem because many tests require this.
    if (metrics.isAhem)
        m_allowsAntialiasing = false;

    if (metrics.checkedVerticalGlyphs)
        m_hasVerticalGlyphs = metrics.hasVerticalGlyphs;

    RetainPtr ctFont = this->ctFont();
#if PLATFORM(IOS_FAMILY)
    m_shouldNotBeUsedForArabic = metrics.shouldNotBeUsedForArabic;
#endif

    if (CTFontGetSymbolicTraits(ctFont.get()) & kCTFontTraitColorGlyphs) {
        if (RetainPtr cfBitVector = adoptCF(CTFontCopyColorGlyphCoverage(ctFont.get())))
            m_emojiType = SomeEmojiGlyphs { BitVector(cfBitVector.get()) };
        else
            m_emojiType = NoEmojiGlyphs { };
    } else
        m_emojiType = NoEmojiGlyphs { };

    m_fontMetrics.setUnitsPerEm(metrics.unitsPerEm);
    m_fontMetrics.setAscent(metrics.ascent);
    m_fontMetrics.setDescent(metrics.descent);
    m_fontMetrics.setCapHeight(metrics.capHeight);
    m_fontMetrics.setLineGap(metrics.lineGap);
    m_fontMetrics.setLineSpacing(metrics.lineSpacing);
    m_fontMetrics.setUnderlinePosition(metrics.underlinePosition);
    m_fontMetrics.setUnderlineThickness(metrics.underlineThickness);
}

void Font::platformCharWidthInit()
{
    auto charWidths = computeCharWidths(m_fontMetrics.unitsPerEm());
    m_avgCharWidth = charWidths.avgCharWidth;
    m_maxCharWidth = charWidths.maxCharWidth;

    // Fallback to a cross-platform estimate, which will populate these values if they are non-positive.
    initCharWidths();
}

void Font::platformCharHeightInit()
{
    CGFloat xHeight = 0;
    if (m_platformData.size()) {
        if (platformData().orientation() == FontOrientation::Horizontal) {
            // Measure the actual character "x", since it's possible for it to extend below the baseline, and we need the
            // reported x-height to only include the portion of the glyph that is above the baseline.
            Glyph xGlyph = glyphForCharacter('x');
            if (xGlyph)
                xHeight = -CGRectGetMinY(platformBoundsForGlyph(xGlyph));
            else {
                RetainPtr ctFont = this->ctFont();
                xHeight = CTFontGetXHeight(ctFont);
            }
        } else
            xHeight = verticalRightOrientationFont().fontMetrics().xHeight().value_or(0);
    }

    m_fontMetrics.setXHeight(xHeight);
}

static RefPtr<Font> createDerivativeFont(CTFontRef font, float size, FontOrientation orientation, CTFontSymbolicTraits fontTraits, bool syntheticBold, bool syntheticItalic, FontWidthVariant fontWidthVariant, TextRenderingMode textRenderingMode, const FontCustomPlatformData* customPlatformData, const FontMetricsOverrides& metricsOverrides)
{
    if (!font)
        return nullptr;

    if (syntheticBold)
        fontTraits |= kCTFontBoldTrait;
    if (syntheticItalic)
        fontTraits |= kCTFontItalicTrait;

    CTFontSymbolicTraits scaledFontTraits = CTFontGetSymbolicTraits(font);

    bool usedSyntheticBold = (fontTraits & kCTFontBoldTrait) && !(scaledFontTraits & kCTFontTraitBold);
    bool usedSyntheticOblique = (fontTraits & kCTFontItalicTrait) && !(scaledFontTraits & kCTFontTraitItalic);
    FontPlatformData scaledFontData(font, size, usedSyntheticBold, usedSyntheticOblique, orientation, fontWidthVariant, textRenderingMode, metricsOverrides, customPlatformData);

    return Font::create(scaledFontData);
}

static inline bool isOpenTypeFeature(CFDictionaryRef feature)
{
    return CFDictionaryContainsKey(feature, kCTFontOpenTypeFeatureTag) && CFDictionaryContainsKey(feature, kCTFontOpenTypeFeatureValue);
}

static inline bool isTrueTypeFeature(CFDictionaryRef feature)
{
    return CFDictionaryContainsKey(feature, kCTFontFeatureTypeIdentifierKey) && CFDictionaryContainsKey(feature, kCTFontFeatureSelectorIdentifierKey);
}

static inline std::optional<CFStringRef> openTypeFeature(CFDictionaryRef feature)
{
    ASSERT(isOpenTypeFeature(feature));
    RetainPtr tag = static_cast<CFStringRef>(CFDictionaryGetValue(feature, kCTFontOpenTypeFeatureTag));
    int rawValue;
    RetainPtr value = static_cast<CFNumberRef>(CFDictionaryGetValue(feature, kCTFontOpenTypeFeatureValue));
    auto success = CFNumberGetValue(value.get(), kCFNumberIntType, &rawValue);
    ASSERT_UNUSED(success, success);
    return rawValue ? std::optional<CFStringRef>(tag.get()) : std::nullopt;
}

static inline std::pair<int, int> trueTypeFeature(CFDictionaryRef feature)
{
    ASSERT(isTrueTypeFeature(feature));
    int rawType;
    RetainPtr type = static_cast<CFNumberRef>(CFDictionaryGetValue(feature, kCTFontFeatureTypeIdentifierKey));
    auto success = CFNumberGetValue(type.get(), kCFNumberIntType, &rawType);
    ASSERT_UNUSED(success, success);
    int rawSelector;
    RetainPtr selector = static_cast<CFNumberRef>(CFDictionaryGetValue(feature, kCTFontFeatureSelectorIdentifierKey));
    success = CFNumberGetValue(selector.get(), kCFNumberIntType, &rawSelector);
    ASSERT_UNUSED(success, success);
    return std::make_pair(rawType, rawSelector);
}

static inline CFNumberRef defaultSelectorForTrueTypeFeature(int key, CTFontRef font)
{
    RetainPtr<CFArrayRef> features = adoptCF(CTFontCopyFeatures(font));
    CFIndex featureCount = CFArrayGetCount(features.get());
    for (CFIndex i = 0; i < featureCount; ++i) {
        RetainPtr featureType = static_cast<CFDictionaryRef>(CFArrayGetValueAtIndex(features.get(), i));
        RetainPtr featureKey = static_cast<CFNumberRef>(CFDictionaryGetValue(featureType.get(), kCTFontFeatureTypeIdentifierKey));
        if (!featureKey)
            continue;
        int rawFeatureKey;
        CFNumberGetValue(featureKey.get(), kCFNumberIntType, &rawFeatureKey);
        if (rawFeatureKey != key)
            continue;

        RetainPtr featureSelectors = static_cast<CFArrayRef>(CFDictionaryGetValue(featureType.get(), kCTFontFeatureTypeSelectorsKey));
        if (!featureSelectors)
            continue;
        CFIndex selectorsCount = CFArrayGetCount(featureSelectors.get());
        for (CFIndex j = 0; j < selectorsCount; ++j) {
            RetainPtr featureSelector = static_cast<CFDictionaryRef>(CFArrayGetValueAtIndex(featureSelectors.get(), j));
            RetainPtr isDefault = static_cast<CFNumberRef>(CFDictionaryGetValue(featureSelector.get(), kCTFontFeatureSelectorDefaultKey));
            if (!isDefault)
                continue;
            int rawIsDefault;
            CFNumberGetValue(isDefault.get(), kCFNumberIntType, &rawIsDefault);
            if (!rawIsDefault)
                continue;
            return static_cast<CFNumberRef>(CFDictionaryGetValue(featureSelector.get(), kCTFontFeatureSelectorIdentifierKey));
        }
    }
    return nullptr;
}

static inline RetainPtr<CFDictionaryRef> removedFeature(CFDictionaryRef feature, CTFontRef font)
{
    bool isOpenType = isOpenTypeFeature(feature);
    bool isTrueType = isTrueTypeFeature(feature);
    if (!isOpenType && !isTrueType)
        return feature; // We don't understand this font format.
    RetainPtr<CFMutableDictionaryRef> result = adoptCF(CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    if (isOpenType) {
        auto featureTag = openTypeFeature(feature);
        if (featureTag && (CFEqual(featureTag.value(), CFSTR("smcp"))
            || CFEqual(featureTag.value(), CFSTR("c2sc"))
            || CFEqual(featureTag.value(), CFSTR("pcap"))
            || CFEqual(featureTag.value(), CFSTR("c2pc")))) {
            int rawZero = 0;
            RetainPtr<CFNumberRef> zero = adoptCF(CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &rawZero));
            CFDictionaryAddValue(result.get(), kCTFontOpenTypeFeatureTag, featureTag.value());
            CFDictionaryAddValue(result.get(), kCTFontOpenTypeFeatureValue, zero.get());
        } else {
            CFDictionaryAddValue(result.get(), kCTFontOpenTypeFeatureTag, CFDictionaryGetValue(feature, kCTFontOpenTypeFeatureTag));
            CFDictionaryAddValue(result.get(), kCTFontOpenTypeFeatureValue, CFDictionaryGetValue(feature, kCTFontOpenTypeFeatureValue));
        }
    }
    if (isTrueType) {
        auto trueTypeFeaturePair = trueTypeFeature(feature);
        if (trueTypeFeaturePair.first == kLowerCaseType && (trueTypeFeaturePair.second == kLowerCaseSmallCapsSelector || trueTypeFeaturePair.second == kLowerCasePetiteCapsSelector)) {
            CFDictionaryAddValue(result.get(), kCTFontFeatureTypeIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureTypeIdentifierKey));
            if (RetainPtr defaultSelector = defaultSelectorForTrueTypeFeature(kLowerCaseType, font))
                CFDictionaryAddValue(result.get(), kCTFontFeatureSelectorIdentifierKey, defaultSelector.get());
            else
                CFDictionaryAddValue(result.get(), kCTFontFeatureSelectorIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureSelectorIdentifierKey));
        } else if (trueTypeFeaturePair.first == kUpperCaseType && (trueTypeFeaturePair.second == kUpperCaseSmallCapsSelector || trueTypeFeaturePair.second == kUpperCasePetiteCapsSelector)) {
            CFDictionaryAddValue(result.get(), kCTFontFeatureTypeIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureTypeIdentifierKey));
            if (RetainPtr defaultSelector = defaultSelectorForTrueTypeFeature(kUpperCaseType, font))
                CFDictionaryAddValue(result.get(), kCTFontFeatureSelectorIdentifierKey, defaultSelector.get());
            else
                CFDictionaryAddValue(result.get(), kCTFontFeatureSelectorIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureSelectorIdentifierKey));
        } else {
            CFDictionaryAddValue(result.get(), kCTFontFeatureTypeIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureTypeIdentifierKey));
            CFDictionaryAddValue(result.get(), kCTFontFeatureSelectorIdentifierKey, CFDictionaryGetValue(feature, kCTFontFeatureSelectorIdentifierKey));
        }
    }
    return result;
}

static RetainPtr<CTFontRef> createCTFontWithoutSynthesizableFeatures(CTFontRef font)
{
    RetainPtr<CFArrayRef> features = adoptCF(static_cast<CFArrayRef>(CTFontCopyAttribute(font, kCTFontFeatureSettingsAttribute)));
    if (!features)
        return font;
    CFIndex featureCount = CFArrayGetCount(features.get());
    RetainPtr<CFMutableArrayRef> newFeatures = adoptCF(CFArrayCreateMutable(kCFAllocatorDefault, featureCount, &kCFTypeArrayCallBacks));
    for (CFIndex i = 0; i < featureCount; ++i) {
        RetainPtr feature = static_cast<CFDictionaryRef>(CFArrayGetValueAtIndex(features.get(), i));
        CFArrayAppendValue(newFeatures.get(), removedFeature(feature.get(), font).get());
    }
    CFTypeRef keys[] = { kCTFontFeatureSettingsAttribute };
    CFTypeRef values[] = { newFeatures.get() };
    RetainPtr<CFDictionaryRef> attributes = adoptCF(CFDictionaryCreate(kCFAllocatorDefault, keys, values, std::size(keys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    RetainPtr<CTFontDescriptorRef> newDescriptor = adoptCF(CTFontDescriptorCreateWithAttributes(attributes.get()));
    return adoptCF(CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), nullptr, newDescriptor.get()));
}

RefPtr<Font> Font::createFontWithoutSynthesizableFeatures() const
{
    float size = m_platformData.size();
    RetainPtr ctFont = this->ctFont();
    CTFontSymbolicTraits fontTraits = CTFontGetSymbolicTraits(ctFont.get());
    RetainPtr newCTFont = createCTFontWithoutSynthesizableFeatures(ctFont.get());
    return createDerivativeFont(newCTFont.get(), size, m_platformData.orientation(), fontTraits, m_platformData.syntheticBold(), m_platformData.syntheticOblique(), m_platformData.widthVariant(), m_platformData.textRenderingMode(), protect(m_platformData.customPlatformData()).get(), m_platformData.metricsOverrides());
}

const Font& Font::nonSyntheticBoldFont() const
{
    if (!m_platformData.syntheticBold())
        return *this;
    DerivedFonts& derivedFontData = ensureDerivedFontData();
    if (!derivedFontData.nonSyntheticBoldFont)
        derivedFontData.nonSyntheticBoldFont = create(FontPlatformData::cloneWithSyntheticBold(m_platformData, false), origin(), isInterstitial() ? IsInterstitial::Yes : IsInterstitial::No, visibility(), isTextOrientationFallback() ? IsOrientationFallback::Yes : IsOrientationFallback::No);
    ASSERT(derivedFontData.nonSyntheticBoldFont != this);
    return *derivedFontData.nonSyntheticBoldFont;
}

RefPtr<Font> Font::platformCreateScaledFont(const FontDescription&, float scaleFactor) const
{
    float size = m_platformData.size() * scaleFactor;
    RetainPtr ctFont = this->ctFont();
    CTFontSymbolicTraits fontTraits = CTFontGetSymbolicTraits(ctFont.get());
    RetainPtr<CTFontDescriptorRef> fontDescriptor = adoptCF(CTFontCopyFontDescriptor(ctFont.get()));
    RetainPtr<CTFontRef> scaledFont = adoptCF(CTFontCreateWithFontDescriptor(fontDescriptor.get(), size, nullptr));

    return createDerivativeFont(scaledFont.get(), size, m_platformData.orientation(), fontTraits, m_platformData.syntheticBold(), m_platformData.syntheticOblique(), m_platformData.widthVariant(), m_platformData.textRenderingMode(), protect(m_platformData.customPlatformData()).get(), m_platformData.metricsOverrides());
}

RefPtr<Font> Font::platformCreateHalfWidthFont() const
{
    if (!supportsOpenTypeAlternateHalfWidths())
        return nullptr;

    RetainPtr ctFont = this->ctFont();
    RetainPtr<CTFontDescriptorRef> fontDescriptor = adoptCF(CTFontCopyFontDescriptor(ctFont.get()));
    auto size = m_platformData.size();
    auto fontTraits = CTFontGetSymbolicTraits(ctFont.get());
    int enableHaltValue = 1;
    auto featureName = CFSTR("halt");
    auto featureValue = adoptCF(CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &enableHaltValue));

    const void* featureValues[] = { featureName, featureValue.get() };
    auto fontFeatureSettings = adoptCF(CFArrayCreate(kCFAllocatorDefault, featureValues, std::size(featureValues), &kCFTypeArrayCallBacks));

    CFTypeRef fontDescriptorKeys[] = { kCTFontFeatureSettingsAttribute };
    CFTypeRef fontDescriptorValues[] = { fontFeatureSettings.get() };
    auto attributes = adoptCF(CFDictionaryCreate(kCFAllocatorDefault, fontDescriptorKeys, fontDescriptorValues, std::size(fontDescriptorValues), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));

    auto attributesDescriptor = adoptCF(CTFontDescriptorCreateWithAttributes(attributes.get()));
    auto halfWidthFont = adoptCF(CTFontCreateCopyWithAttributes(ctFont.get(), size, nullptr, attributesDescriptor.get()));

    return createDerivativeFont(halfWidthFont.get(), size, m_platformData.orientation(), fontTraits, m_platformData.syntheticBold(), m_platformData.syntheticOblique(), m_platformData.widthVariant(), m_platformData.textRenderingMode(), protect(m_platformData.customPlatformData()).get(), m_platformData.metricsOverrides());
}

bool supportsOpenTypeHaltFeature(CTFontRef font)
{
    auto featureTag = CFSTR("halt");
    RetainPtr<CFArrayRef> features = adoptCF(CTFontCopyFeatures(font));
    if (!features)
        return false;
    CFIndex featureCount = CFArrayGetCount(features.get());
    for (CFIndex featureIndex = 0; featureIndex < featureCount; ++featureIndex) {
        RetainPtr feature = static_cast<CFDictionaryRef>(CFArrayGetValueAtIndex(features.get(), featureIndex));
        RetainPtr featureTypeIdentifier = static_cast<CFNumberRef>(CFDictionaryGetValue(feature.get(), kCTFontFeatureTypeIdentifierKey));
        if (!featureTypeIdentifier)
            continue;

        int rawFeatureTypeIdentifier;
        CFNumberGetValue(featureTypeIdentifier.get(), kCFNumberIntType, &rawFeatureTypeIdentifier);
        if (rawFeatureTypeIdentifier != kTextSpacingType)
            continue;

        RetainPtr featureSelectors = static_cast<CFArrayRef>(CFDictionaryGetValue(feature.get(), kCTFontFeatureTypeSelectorsKey));
        if (!featureSelectors)
            continue;
        auto selectorsCount = CFArrayGetCount(featureSelectors.get());
        for (CFIndex selectorIndex = 0; selectorIndex < selectorsCount; ++selectorIndex) {
            RetainPtr featureSelector = static_cast<CFDictionaryRef>(CFArrayGetValueAtIndex(featureSelectors.get(), selectorIndex));
            RetainPtr openTypeTag = static_cast<CFStringRef>(CFDictionaryGetValue(featureSelector.get(), kCTFontOpenTypeFeatureTag));
            if (!openTypeTag)
                continue;
            if (CFStringCompare(openTypeTag.get(), featureTag, 0) == kCFCompareEqualTo)
                return true;
        }
    }
    return false;
}

bool fontNameMatches(CFStringRef name, FontNameLiteral literal)
{
    static const std::array literals { CFSTR("Ahem"), CFSTR("Times"), CFSTR("Helvetica"), CFSTR("Courier"), CFSTR("Courier New"), CFSTR("Osaka-Mono"), CFSTR("MS-PGothic"), CFSTR("MonotypeCorsiva"), CFSTR("Hiragino") };
    if (!name)
        return false;
    auto expected = literals[static_cast<size_t>(literal)];
    if (literal == FontNameLiteral::Hiragino)
        return CFStringHasPrefix(name, expected);
    return CFStringCompare(name, expected, kCFCompareCaseInsensitive) == kCFCompareEqualTo;
}

bool fontHasGlyphForCodePoint(CTFontRef font, char32_t character)
{
    std::array<UniChar, 2> codeUnits;
    std::array<CGGlyph, 2> glyphs;
    CFIndex count = 0;
    U16_APPEND_UNSAFE(codeUnits, count, character);
    return CTFontGetGlyphsForCharacters(font, codeUnits.data(), glyphs.data(), count);
}

float Font::platformWidthForGlyph(Glyph glyph) const
{
    CGSize advance = CGSizeZero;

    if (platformData().size()) {
        bool horizontal = platformData().orientation() == FontOrientation::Horizontal;
        CTFontOrientation orientation = horizontal || m_isBrokenIdeographFallback ? kCTFontOrientationHorizontal : kCTFontOrientationVertical;
        CTFontGetAdvancesForGlyphs(protect(ctFont()).get(), orientation, &glyph, &advance, 1);
    }
    return advance.width;
}

GlyphBufferAdvance Font::applyTransforms(GlyphBuffer& glyphBuffer, unsigned beginningGlyphIndex, unsigned beginningStringIndex, bool enableKerning, bool requiresShaping, const AtomString& locale, StringView text, TextDirection textDirection) const
{
    UNUSED_PARAM(requiresShaping);

    if (!platformData().size())
        return makeGlyphBufferAdvance();

    auto handler = ^(CFRange range, CGGlyph** newGlyphsPointer, CGSize** newAdvancesPointer, CGPoint** newOffsetsPointer, CFIndex** newIndicesPointer)
    {
        range.location = std::min(std::max(range.location, static_cast<CFIndex>(0)), static_cast<CFIndex>(glyphBuffer.size()));
        if (range.length < 0) {
            range.length = std::min(range.location, -range.length);
            range.location = range.location - range.length;
            glyphBuffer.remove(beginningGlyphIndex + range.location, range.length);
            LOG_WITH_STREAM(TextShaping, stream << "Callback called to remove at location " << range.location << " and length " << range.length);
        } else {
            glyphBuffer.makeHole(beginningGlyphIndex + range.location, range.length, this);
            LOG_WITH_STREAM(TextShaping, stream << "Callback called to insert hole at location " << range.location << " and length " << range.length);
        }

        *newGlyphsPointer = glyphBuffer.glyphs(beginningGlyphIndex).data();
        *newAdvancesPointer = glyphBuffer.advances(beginningGlyphIndex).data();
        *newOffsetsPointer = glyphBuffer.origins(beginningGlyphIndex).data();
        *newIndicesPointer = glyphBuffer.offsetsInString(beginningGlyphIndex).data();
    };

    auto substring = text.substring(beginningStringIndex);
    constexpr unsigned bufferSize = 256;
    auto upconvertedCharacters = substring.upconvertedCharacters<bufferSize>();
    auto localeString = locale.isNull() ? nullptr : LocaleCocoa::canonicalLanguageIdentifierFromString(locale);
    auto numberOfInputGlyphs = glyphBuffer.size() - beginningGlyphIndex;
    // FIXME: Enable kerning for single glyphs when rdar://82195405 is fixed
    CTFontShapeOptions options = kCTFontShapeWithClusterComposition
        | (enableKerning && numberOfInputGlyphs ? kCTFontShapeWithKerning : 0)
        | (textDirection == TextDirection::RTL ? kCTFontShapeRightToLeft : 0);

    // FIXME: This shouldn't actually be necessary, if we pass in a pointer to the base of the string.
    for (unsigned i = 0; i < glyphBuffer.size() - beginningGlyphIndex; ++i)
        glyphBuffer.offsetsInString(beginningGlyphIndex)[i] -= beginningStringIndex;

    RetainPtr ctFont = this->ctFont();
    LOG_WITH_STREAM(TextShaping,
        stream << "Simple shaping " << numberOfInputGlyphs << " glyphs in font " << String(adoptCF(CTFontCopyPostScriptName(ctFont.get())).get()) << ".\n";
        stream << "Font attributes: " << String(adoptCF(CFCopyDescription(adoptCF(CTFontDescriptorCopyAttributes(adoptCF(CTFontCopyFontDescriptor(ctFont.get())).get())).get())).get()) << "\n";
        stream << "Locale: " << String(localeString.get()) << "\n";
        stream << "Options: " << options << "\n";
        auto glyphs = glyphBuffer.glyphs(beginningGlyphIndex);
        stream << "Glyphs:";
        for (auto& glyph : glyphs)
            stream << " " << glyph;
        stream << "\n";
        auto advances = glyphBuffer.advances(beginningGlyphIndex);
        stream << "Advances:";
        for (auto& advance : advances)
            stream << " " << FloatSize(advance);
        stream << "\n";
        auto origins = glyphBuffer.origins(beginningGlyphIndex);
        stream << "Origins:";
        for (auto& origin : origins)
            stream << " " << FloatPoint(origin);
        stream << "\n";
        auto offsets = glyphBuffer.offsetsInString(beginningGlyphIndex);
        stream << "Offsets:";
        for (auto& offset : offsets)
            stream << " " << offset;
        stream << "\n";
        auto codeUnits = upconvertedCharacters.span();
        stream << "Code Units:";
        for (unsigned i = 0; i < numberOfInputGlyphs; ++i)
            stream << " U+" << hex(codeUnits[i], 4);
    );

    auto initialAdvance = CTFontShapeGlyphs(
        ctFont.get(),
        glyphBuffer.glyphs(beginningGlyphIndex).data(),
        glyphBuffer.advances(beginningGlyphIndex).data(),
        glyphBuffer.origins(beginningGlyphIndex).data(),
        glyphBuffer.offsetsInString(beginningGlyphIndex).data(),
        reinterpret_cast<const UniChar*>(upconvertedCharacters.get()),
        numberOfInputGlyphs,
        options,
        localeString.get(),
        handler);

    LOG_WITH_STREAM(TextShaping,
        stream << "Shaping result: " << glyphBuffer.size() - beginningGlyphIndex << " glyphs.\n";
        auto glyphs = glyphBuffer.glyphs(beginningGlyphIndex);
        stream << "Glyphs:";
        for (auto& glyph : glyphs)
            stream << " " << glyph;
        stream << "\n";
        auto advances = glyphBuffer.advances(beginningGlyphIndex);
        stream << "Advances:";
        for (auto& advance : advances)
            stream << " " << FloatSize(advance);
        stream << "\n";
        auto origins = glyphBuffer.origins(beginningGlyphIndex);
        stream << "Origins:";
        for (auto& origin : origins)
            stream << " " << FloatPoint(origin);
        stream << "\n";
        auto offsets = glyphBuffer.offsetsInString(beginningGlyphIndex);
        stream << "Offsets:";
        for (auto& offset : offsets)
            stream << " " << offset;
        stream << "\n";
        stream << "Initial advance: " << FloatSize(initialAdvance);
    );

    ASSERT(numberOfInputGlyphs || glyphBuffer.size() == beginningGlyphIndex);
    ASSERT(numberOfInputGlyphs || (!initialAdvance.width && !initialAdvance.height));

    for (unsigned i = 0; i < glyphBuffer.size() - beginningGlyphIndex; ++i)
        glyphBuffer.offsetsInString(beginningGlyphIndex)[i] += beginningStringIndex;

    if (textDirection == TextDirection::RTL)
        glyphBuffer.reverse(beginningGlyphIndex, glyphBuffer.size() - beginningGlyphIndex);

    return initialAdvance;
}

Vector<FloatRect, Font::inlineGlyphRunCapacity> Font::platformBoundsForGlyphs(const Vector<Glyph, inlineGlyphRunCapacity>& glyphs) const
{
    Vector<CGRect, inlineGlyphRunCapacity> rectsForGlyphs(glyphs.size());
    CTFontGetBoundingRectsForGlyphs(protect(ctFont()).get(), platformData().orientation() == FontOrientation::Vertical ? kCTFontOrientationVertical : kCTFontOrientationHorizontal, glyphs.span().data(), rectsForGlyphs.mutableSpan().data(), rectsForGlyphs.size());

    return rectsForGlyphs.map<Vector<FloatRect, inlineGlyphRunCapacity>>([&](const auto& rect) -> auto {
        FloatRect boundingBox(rect);
        boundingBox.setY(-boundingBox.maxY());
        boundingBox.setWidth(boundingBox.width() + m_syntheticBoldOffset);
        return boundingBox;
    });
}

Path Font::platformPathForGlyph(Glyph glyph) const
{
    auto result = adoptCF(CTFontCreatePathForGlyph(protect(ctFont()).get(), glyph, nullptr));
    if (!result)
        return { };

    auto syntheticBoldOffset = this->syntheticBoldOffset();
    if (syntheticBoldOffset) {
        auto newPath = adoptCF(CGPathCreateMutable());
        CGPathAddPath(newPath.get(), nullptr, result.get());
        auto translation = CGAffineTransformMakeTranslation(syntheticBoldOffset, 0);
        CGPathAddPath(newPath.get(), &translation, result.get());
        return { PathCG::create(WTF::move(newPath)) };
    }

    return { PathCG::create(adoptCF(CGPathCreateMutableCopy(result.get()))) };
}

const PAL::OTSVGTable& FontBase::otSVGTable() const
{
    if (!m_otSVGTable) {
        if (auto tableData = adoptCF(CTFontCopyTable(protect(ctFont()).get(), kCTFontTableSVG, kCTFontTableOptionNoOptions)))
            m_otSVGTable = PAL::OTSVGTable(tableData.get(), fontMetrics().unitsPerEm(), platformData().size());
        else
            m_otSVGTable = {{ }};
    }
    return m_otSVGTable.value();
}

Font::ComplexColorFormatGlyphs Font::ComplexColorFormatGlyphs::createWithNoRelevantTables()
{
    return { false, 0 };
}

Font::ComplexColorFormatGlyphs Font::ComplexColorFormatGlyphs::createWithRelevantTablesAndGlyphCount(unsigned glyphCount)
{
    return { true, glyphCount };
}

NODELETE bool Font::ComplexColorFormatGlyphs::hasValueFor(Glyph glyph) const
{
    return m_bits.contains(bitForInitialized(glyph));
}

NODELETE bool Font::ComplexColorFormatGlyphs::get(Glyph glyph) const
{
    ASSERT(hasValueFor(glyph));
    return m_bits.contains(bitForValue(glyph));
}

void Font::ComplexColorFormatGlyphs::set(Glyph glyph, bool value)
{
    ASSERT(m_hasRelevantTables);
    ASSERT(!hasValueFor(glyph));
    m_bits.set(bitForInitialized(glyph));
    if (value)
        m_bits.set(bitForValue(glyph));
}

bool FontBase::hasComplexColorFormatTables() const
{
    if (otSVGTable().table)
        return true;

#if HAVE(CORE_TEXT_SBIX_IMAGE_SIZE_FUNCTIONS)
    if (auto sbixTableData = adoptCF(CTFontCopyTable(protect(ctFont()).get(), kCTFontTableSbix, kCTFontTableOptionNoOptions)))
        return true;
#endif

    return false;
}

Font::ComplexColorFormatGlyphs& FontBase::glyphsWithComplexColorFormat() const
{
    if (!m_glyphsWithComplexColorFormat) {
        if (hasComplexColorFormatTables()) {
            CFIndex glyphCount = CTFontGetGlyphCount(protect(ctFont()).get());
            if (glyphCount >= 0) {
                m_glyphsWithComplexColorFormat = ComplexColorFormatGlyphs::createWithRelevantTablesAndGlyphCount(glyphCount);
                return m_glyphsWithComplexColorFormat.value();
            }
        }
        m_glyphsWithComplexColorFormat = ComplexColorFormatGlyphs::createWithNoRelevantTables();
    }
    return m_glyphsWithComplexColorFormat.value();
}

bool FontBase::glyphHasComplexColorFormat(Glyph glyphID) const
{
#if HAVE(CORE_TEXT_GLYPHHASCOMPLEXCOLOR_FUNCTION)
    if (PAL::canLoad_CoreText_CTFontHasComplexColorFormatForGlyph())
        return PAL::softLink_CoreText_CTFontHasComplexColorFormatForGlyph(protect(ctFont()).get(), glyphID);
#endif

    if (auto svgTable = otSVGTable().table) {
        if (PAL::softLinkOTSVGOTSVGTableGetDocumentIndexForGlyph(svgTable, glyphID) != kCFNotFound)
            return true;
    }

#if HAVE(CORE_TEXT_SBIX_IMAGE_SIZE_FUNCTIONS)
    // There's no function to directly look up the sbix table, so use the fact that this one returns a non-zero value iff there's an sbix entry.
    if (CTFontGetSbixImageSizeForGlyphAndContentsScale(protect(ctFont()).get(), glyphID, 0))
        return true;
#endif

    return false;
}

std::optional<BitVector> FontBase::findOTSVGGlyphs(std::span<const GlyphBufferGlyph> glyphs) const
{
    auto table = otSVGTable().table;
    if (!table)
        return { };

    std::optional<BitVector> result;
    for (size_t i = 0; i < glyphs.size(); ++i) {
        if (PAL::softLinkOTSVGOTSVGTableGetDocumentIndexForGlyph(table, glyphs[i]) != kCFNotFound) {
            if (!result)
                result = BitVector(glyphs.size());
            result.value().quickSet(i);
        }
    }
    return result;
}

bool FontBase::hasComplexColorFormatGlyphTables() const
{
    return glyphsWithComplexColorFormat().hasRelevantTables();
}

bool FontBase::hasAnyComplexColorFormatGlyphs(std::span<const GlyphBufferGlyph> glyphs) const
{
    auto& complexGlyphs = glyphsWithComplexColorFormat();
    if (!complexGlyphs.hasRelevantTables())
        return false;

    for (auto glyph : glyphs) {
        if (!complexGlyphs.hasValueFor(glyph))
            complexGlyphs.set(glyph, glyphHasComplexColorFormat(glyph));

        if (complexGlyphs.get(glyph))
            return true;
    }
    return false;
}

std::optional<Ref<Font>> Font::fromIPCData(IPCFontData&& data)
{
    return WTF::switchOn(WTF::move(data),
        [] (InstalledFont&& installedFont) -> std::optional<Ref<Font>> {
            return installedFont.toFont();
        },
        [] (CustomFontCreationData&& creationData) -> std::optional<Ref<Font>> {
            Ref fontFaceData = SharedBuffer::create(WTF::move(creationData.fontFaceData));
            RefPtr<FontCustomPlatformData> customPlatformData = FontCustomPlatformData::create(fontFaceData, creationData.itemInCollection);
            if (!customPlatformData)
                return std::nullopt;

            RetainPtr baseFontDescriptor = customPlatformData->fontDescriptor.get();
            if (!baseFontDescriptor)
                return std::nullopt;

            RetainPtr<CFDictionaryRef> attributesDictionary = creationData.attributes ? creationData.attributes->toCFDictionary() : nullptr;
            RetainPtr fontDescriptor = adoptCF(CTFontDescriptorCreateCopyWithAttributes(baseFontDescriptor.get(), attributesDictionary.get()));

            RetainPtr font = adoptCF(CTFontCreateWithFontDescriptor(fontDescriptor.get(), creationData.metadata.pointSize, nullptr));

            return Font::create(FontPlatformData(creationData.metadata, WTF::move(font), WTF::move(customPlatformData)));
        }
    );
}

std::optional<InstalledFont> Font::toSerializableInstalledFont() const
{
    RetainPtr ctFont = this->ctFont();
    if (!ctFont || m_platformData.creationData())
        return std::nullopt;

    SystemUIFontType fontType = CTFontGetUIFontType(ctFont.get());
    if (fontType != SystemUIFontTypeNone) {
        return InstalledFont {
            InstalledFont::SystemUIFont {
                fontType,
                adoptCF(checked_cf_cast<CFStringRef>(CTFontCopyAttribute(ctFont.get(), kCTFontDescriptorLanguageAttribute))).get()
            },
            platformData().metadata()
        };
    }

    RetainPtr fontDescriptor = adoptCF(CTFontCopyFontDescriptor(ctFont.get()));
    RetainPtr attributes = adoptCF(CTFontDescriptorCopyAttributes(fontDescriptor.get()));
    return InstalledFont {
        InstalledFont::PostScriptFont {
            String(adoptCF(CTFontCopyPostScriptName(ctFont.get())).get()),
            CTFontDescriptorGetOptions(fontDescriptor.get()),
            FontPlatformSerializedAttributes::fromCF(attributes.get())
        },
        platformData().metadata()
    };
}

IPCFontData Font::toSerializableFont() const
{
    std::optional<InstalledFont> installedFont = toSerializableInstalledFont();
    if (installedFont)
        return { *installedFont };

    RetainPtr font = ctFont();
    RetainPtr fontDescriptor = adoptCF(CTFontCopyFontDescriptor(font.get()));
    RetainPtr attributes = adoptCF(CTFontDescriptorCopyAttributes(fontDescriptor.get()));

    const auto& data = m_platformData.creationData();
    return { CustomFontCreationData { platformData().metadata(), { data->fontFaceData->span() }, FontPlatformSerializedAttributes::fromCF(attributes.get()), data->itemInCollection } };
}

#if ENABLE(MULTI_REPRESENTATION_HEIC)

MultiRepresentationHEICMetrics FontBase::metricsForMultiRepresentationHEIC() const
{
    CGRect bounds = CTFontGetTypographicBoundsForAdaptiveImageProvider(ctFont(), nullptr);

    MultiRepresentationHEICMetrics metrics;
    metrics.ascent = CGRectGetMaxY(bounds);
    metrics.descent = -CGRectGetMinY(bounds);
    metrics.width = CGRectGetMaxX(bounds);
    return metrics;
}

#endif

} // namespace WebCore
