/*
 * Copyright (C) 2024 Apple Inc. All rights reserved.
 * Copyright (C) 2013 Google Inc. All rights reserved.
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
#include <WebCore/Font.h>
#include <WebCore/FontCache.h>
#include <WebCore/FontCascade.h>
#include <WebCore/FontCascadeFonts.h>
#include <WebCore/FontCascadeInlines.h>
#include <WebCore/TextRun.h>
#include <WebCore/TextShapingResultAndDisplayList.h>
#include <WebCore/WidthIterator.h>
#include <wtf/WeakHashSet.h>
#include <wtf/unicode/CharacterNames.h>

namespace TestWebKitAPI {

using namespace WebCore;
using CodePath = FontCascade::CodePath;

static void testCodePath(char16_t codePoint, CodePath codePath)
{
    std::array<char16_t, 1> target = { codePoint };
    EXPECT_EQ(codePath, FontCascade::characterRangeCodePath(std::span<char16_t>(target))) << "target: " << static_cast<int>(target[0]);
}

static std::array<char16_t, 2> surrogatePair(char32_t supplementaryCharacter)
{
    char16_t high = 0xD800 + ((supplementaryCharacter - 0x10000) >> 10);
    char16_t low = 0xDC00 + ((supplementaryCharacter - 0x10000) & 0x3FF);
    return { high, low };
}

static void testSupplementaryCodePath(char32_t codePoint, CodePath codePath)
{
    auto target = surrogatePair(codePoint);
    EXPECT_EQ(codePath, FontCascade::characterRangeCodePath(std::span<char16_t>(target))) << "target: U+" << std::hex << static_cast<uint32_t>(codePoint);
}

struct CodePathRange {
    char16_t start;
    char16_t end;
    CodePath path;
    CodePath belowPath { CodePath::Simple };
    CodePath abovePath { CodePath::Simple };
};

static void testCodePathRange(CodePathRange range)
{
    std::array<char16_t, 1> below = { static_cast<char16_t>(range.start - 1) };
    std::array<char16_t, 1> start = { range.start };
    std::array<char16_t, 1> middle = { static_cast<char16_t>((range.start + range.end) / 2) };
    std::array<char16_t, 1> end = { range.end };
    std::array<char16_t, 1> above = { static_cast<char16_t>(range.end + 1) };

    EXPECT_EQ(range.belowPath, FontCascade::characterRangeCodePath(std::span<char16_t>(below))) << "below: " << std::hex << static_cast<int>(below[0]);
    EXPECT_EQ(range.path, FontCascade::characterRangeCodePath(std::span<char16_t>(start))) << "start: " << std::hex << static_cast<int>(start[0]);
    EXPECT_EQ(range.path, FontCascade::characterRangeCodePath(std::span<char16_t>(middle))) << "middle: " << std::hex << static_cast<int>(middle[0]);
    EXPECT_EQ(range.path, FontCascade::characterRangeCodePath(std::span<char16_t>(end))) << "end: " << std::hex << static_cast<int>(end[0]);
    EXPECT_EQ(range.abovePath, FontCascade::characterRangeCodePath(std::span<char16_t>(above))) << "above: " << std::hex << static_cast<int>(above[0]);
}

TEST(FontCascadeTest, EqualityWithNullFonts)
{
    FontCascadeDescription description;
    description.setOneFamily("Times"_s);
    description.setUsedSize(16);

    FontCascade a(FontCascadeDescription { description });
    FontCascade b(FontCascadeDescription { description });

    // Both have null m_fonts (update() not called). They should be equal.
    EXPECT_TRUE(a == b);
}

// Testing characterRangeCodePath for non-surrogate codepoints
TEST(FontCascadeTest, characterRangeCodePath_NonSurrogates)
{
    // U+02E5 through U+02E9 (Modifier Letters : Tone letters)
    testCodePathRange({ 0x02E5, 0x02E9, CodePath::Complex });
    // U+0300 through U+036F Combining diacritical marks
    testCodePathRange({ 0x0300, 0x036F, CodePath::Complex });
    // U+0591 through U+05CF excluding U+05BE Hebrew combining marks, Hebrew punctuation Paseq, Sof Pasuq and Nun Hafukha
    testCodePathRange({ 0x0591, 0x05BD, CodePath::Complex });
    testCodePath(0x5BE, CodePath::Simple);
    testCodePathRange({ 0x05BF, 0x05CF, CodePath::Complex });
    // U+0600 through U+109F Arabic, Syriac, Thaana, NKo, Samaritan, Mandaic,
    // Devanagari, Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada,
    // Malayalam, Sinhala, Thai, Lao, Tibetan, Myanmar
    testCodePathRange({ 0x0600, 0x109F, CodePath::Complex });
    // U+1100 through U+11FF Hangul Jamo (only Ancient Korean should be left here if you precompose;
    // Modern Korean will be precomposed as a result of step A)
    testCodePathRange({ 0x1100, 0x11FF, CodePath::Complex });
    // U+135D through U+135F Ethiopic combining marks
    testCodePathRange({ 0x135D, 0x135F, CodePath::Complex });
    // U+1700 through U+18AF Tagalog, Hanunoo, Buhid, Taghanwa,Khmer, Mongolian
    testCodePathRange({ 0x1700, 0x18AF, CodePath::Complex });
    // U+1900 through U+194F Limbu (Unicode 4.0)
    testCodePathRange({ 0x1900, 0x194F, CodePath::Complex });
    // U+1980 through U+19DF New Tai Lue
    testCodePathRange({ 0x1980, 0x19DF, CodePath::Complex });
    // U+1A00 through U+1CFF Buginese, Tai Tham, Balinese, Batak, Lepcha, Vedic
    testCodePathRange({ 0x1A00, 0x1CFF, CodePath::Complex });
    // U+1DC0 through U+1DFF Comining diacritical mark supplement
    testCodePathRange({ 0x1DC0, 0x1DFF, CodePath::Complex, CodePath::Simple, CodePath::SimpleWithGlyphOverflow });
    // U+1E00 through U+2000 characters with diacritics and stacked diacritics
    testCodePathRange({ 0x1E00, 0x2000, CodePath::SimpleWithGlyphOverflow, CodePath::Complex, CodePath::Simple });
    // U+20D0 through U+20FF Combining marks for symbols
    testCodePathRange({ 0x20D0, 0x20FF, CodePath::Complex });
    testCodePath(0x26F9, CodePath::Complex);
    // U+2CEF through U+2CF1 Combining marks for Coptic
    testCodePathRange({ 0x2CEF, 0x2CF1, CodePath::Complex });
    // U+302A through U+302F Ideographic and Hangul Tone marks
    testCodePathRange({ 0x302A, 0x302F, CodePath::Complex });
    // KATAKANA-HIRAGANA (SEMI-)VOICED SOUND MARKS require character composition
    testCodePathRange({ 0x3099, 0x309C, CodePath::Complex });
    // U+A67C through U+A67D Combining marks for old Cyrillic
    testCodePathRange({ 0xA67C, 0xA67D, CodePath::Complex });
    // U+A6F0 through U+A6F1 Combining mark for Bamum
    testCodePathRange({ 0xA6F0, 0xA6F1, CodePath::Complex });
    // U+A800 through U+ABFF Nagri, Phags-pa, Saurashtra, Devanagari Extended,
    // Hangul Jamo Ext. A, Javanese, Myanmar Extended A, Tai Viet, Meetei Mayek,
    testCodePathRange({ 0xA800, 0xABFF, CodePath::Complex });
    // U+D7B0 through U+D7FF Hangul Jamo Ext. B
    testCodePathRange({ 0xD7B0, 0xD7FF, CodePath::Complex });
    // U+FE00 through U+FE0F Unicode variation selectors
    testCodePathRange({ 0xFE00, 0xFE0F, CodePath::Complex });
    // U+FE20 through U+FE2F Combining half marks
    testCodePathRange({ 0xFE20, 0xFE2F, CodePath::Complex });
}

// Testing characterRangeCodePath for supplementary-plane codepoints
TEST(FontCascadeTest, characterRangeCodePath_Surrogates)
{
    // U+16B00 through U+16B8F Pahawh Hmong
    testSupplementaryCodePath(0x16B00, CodePath::Complex);
    testSupplementaryCodePath(0x16B16, CodePath::Complex);
    testSupplementaryCodePath(0x16B30, CodePath::Complex);
    testSupplementaryCodePath(0x16B8F, CodePath::Complex);
}

// Purging inactive font data must flush the per-FontCascadeFonts shaped text caches.
// A GlyphBuffer cached there holds only weak Font references, so a Font referenced only by a
// cached shaped run can be destroyed by FontCache::purgeInactiveFontData (it has one ref); if the
// cache is not flushed on purge, a later paint may dereference an expired weak pointer in
// FontCascade::drawGlyphBuffer and crash. rdar://173222307
TEST(FontCascadeTest, PurgeInactiveFontDataClearsShapedTextCache)
{
    FontCascadeDescription description;
    description.setOneFamily("Times"_s);
    description.setUsedSize(16);
    FontCascade font(WTF::move(description));
    font.update();

    RefPtr fonts = font.fonts();
    ASSERT_TRUE(fonts);

    fonts->shapedTextCache().add("hello world"_str, makeUnique<TextShapingResultAndDisplayList>());
    EXPECT_FALSE(fonts->shapedTextCache().isEmpty());

    FontCache::forCurrentThread().purgeInactiveFontData();

    EXPECT_TRUE(fonts->shapedTextCache().isEmpty());
}

// The complex text path must retain the system fallback fonts it uses (like the simple path), otherwise a
// cached shaped run's weak Font reference dangles once FontCache::purgeInactiveFontData reclaims the font.
TEST(FontCascadeTest, ComplexTextRetainsSystemFallbackFonts)
{
    FontCascadeDescription description;
    description.setOneFamily("Times"_s);
    description.setUsedSize(16);
    FontCascade fontCascade(WTF::move(description));
    fontCascade.update();

    // Complex-script characters Times cannot render, forcing Core Text system fallbacks.
    static constexpr std::array<char16_t, 8> characters { 0x06D8, 0x092D, 0x0B40, 0x0F96, 0x0DBD, 0x0EAF, 0xA86C, 0x0ACF };
    String text { std::span<const char16_t> { characters } };
    TextRun run { text };

    // Shaping the run collects the system fallback fonts Core Text used.
    SingleThreadWeakHashSet<const Font> fallbackFonts;
    fontCascade.width(run, &fallbackFonts);

    // Each fallback font must be retained beyond FontCache's own reference, so a purge cannot reclaim it.
    bool hasUsedFallbackFont = false;
    for (auto& font : fallbackFonts) {
        hasUsedFallbackFont = true;
        EXPECT_FALSE(font.hasOneRef());
    }
    ASSERT_TRUE(hasUsedFallbackFont);
}

// The character classification functions test these characters, so each must still fall in the class its name puts it
// in.
TEST(FontCascadeTest, NamedCharactersKeepTheirClassification)
{
    // Word separators and marks that take no text emphasis, though most of them are punctuation.
    for (char32_t character : WTF::toArray<char32_t>({ ethiopicWordspace, aegeanWordSeparatorLine, aegeanWordSeparatorDot, ugariticWordDivider, tibetanMarkIntersyllabicTsheg, tibetanMarkDelimiterTshegBstar }))
        EXPECT_FALSE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);

    // Punctuation that does take it.
    for (char32_t character : WTF::toArray<char32_t>({ arabicIndicPerMilleSign, arabicIndicPerTenThousandSign, arabicPercentSign, fullwidthAmpersand, fullwidthNumberSign, fullwidthPercentSign, fullwidthCommercialAt, partAlternationMark, perMilleSign, perTenThousandSign, pilcrowSign, reversedPilcrowSign, sectionSign, smallAmpersand, smallCommercialAt, smallNumberSign, smallPercentSign, swungDash, tironianSignEt }))
        EXPECT_TRUE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);

    EXPECT_TRUE(FontCascade::isCJKIdeographOrSymbol(checkMarkCharacter));

    // The characters the simplified measuring path leaves to the general one.
    for (char32_t character : WTF::toArray<char32_t>({ tabCharacter, noBreakSpace, softHyphen, leftToRightMark, rightToLeftMark, leftToRightEmbed, rightToLeftEmbed, popDirectionalFormatting, leftToRightOverride, rightToLeftOverride, leftToRightIsolate, rightToLeftIsolate, popDirectionalIsolate, firstStrongIsolate, objectReplacementCharacter, zeroWidthNoBreakSpace, zeroWidthNonJoiner, zeroWidthJoiner, wordJoiner, zeroWidthSpace, functionApplication, invisibleTimes, invisibleSeparator, inhibitSymmetricSwapping, activateSymmetricSwapping, inhibitArabicFormShaping, activateArabicFormShaping, nationalDigitShapes, nominalDigitShapes, mediumShade, HiraganaLetterSmallA })) {
        EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(character, true)) << "U+" << std::hex << static_cast<uint32_t>(character);
        EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(character, false)) << "U+" << std::hex << static_cast<uint32_t>(character);
    }

    // The line breaks stay on it, and so does the character before the first one it never measures that way.
    for (char32_t character : WTF::toArray<char32_t>({ newlineCharacter, carriageReturn, static_cast<char32_t>(HiraganaLetterSmallA - 1) }))
        EXPECT_TRUE(WidthIterator::characterCanUseSimplifiedTextMeasuring(character, true)) << "U+" << std::hex << static_cast<uint32_t>(character);
}

// The simplified measuring leaves out the control characters and everything from Hiragana letter small a up, and
// takes the characters beside them.
TEST(FontCascadeTest, SimplifiedTextMeasuringBoundaries)
{
    // The control characters, U+0000 to U+001F and U+007F to U+009F, are left out, except the line breaks.
    for (char32_t character : WTF::toArray<char32_t>({ 0x00, 0x1F, 0x7F, 0x9F, 0xA0 }))
        EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(character, true)) << "U+" << std::hex << static_cast<uint32_t>(character);
    for (char32_t character : WTF::toArray<char32_t>({ 0x20, 0x7E, 0xA1 }))
        EXPECT_TRUE(WidthIterator::characterCanUseSimplifiedTextMeasuring(character, true)) << "U+" << std::hex << static_cast<uint32_t>(character);

    // The first code point not measured that way is Hiragana letter small a, and every one above it.
    EXPECT_TRUE(WidthIterator::characterCanUseSimplifiedTextMeasuring(HiraganaLetterSmallA - 1, false));
    EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(HiraganaLetterSmallA, false));
    EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(0x10FFFF, false));

    // A tab is a control character, so it is left out whether or not white space is collapsed.
    EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(tabCharacter, true));
    EXPECT_FALSE(WidthIterator::characterCanUseSimplifiedTextMeasuring(tabCharacter, false));
}

TEST(FontCascadeTest, TextEmphasisBoundaries)
{
    // Controls and spaces take no mark, on either side of the first printable character.
    for (char32_t character : WTF::toArray<char32_t>({ 0x1F, 0x20, 0x7F, 0x9F, 0xA0 }))
        EXPECT_FALSE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);
    // Letters, digits and symbols do.
    for (char32_t character : WTF::toArray<char32_t>({ 'a', '0', '$', '~' }))
        EXPECT_TRUE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);
    // Most punctuation does not, and the four ASCII ones listed do.
    for (char32_t character : WTF::toArray<char32_t>({ '!', '/', 0xA1 }))
        EXPECT_FALSE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);
    for (char32_t character : WTF::toArray<char32_t>({ '#', '%', '&', '@' }))
        EXPECT_TRUE(FontCascade::canReceiveTextEmphasis(character)) << "U+" << std::hex << static_cast<uint32_t>(character);
}

TEST(FontCascadeTest, CJKIdeographBoundaries)
{
    // Each block's first and last code point is an ideograph, and the one beside it is not.
    EXPECT_FALSE(FontCascade::isCJKIdeograph(0x33FF));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x3400));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x4DBF));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x4E00));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x9FFF));
    EXPECT_FALSE(FontCascade::isCJKIdeograph(0xA000));
    EXPECT_FALSE(FontCascade::isCJKIdeograph(0x1FFFF));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x20000));
    EXPECT_TRUE(FontCascade::isCJKIdeograph(0x323AF));
    EXPECT_FALSE(FontCascade::isCJKIdeograph(0x323B0));

    // The fullwidth forms are symbols, but for four of them.
    EXPECT_TRUE(FontCascade::isCJKIdeographOrSymbol(0xFF0C));
    EXPECT_FALSE(FontCascade::isCJKIdeographOrSymbol(0xFF0D));
    EXPECT_FALSE(FontCascade::isCJKIdeographOrSymbol(0xFF1B));
    EXPECT_FALSE(FontCascade::isCJKIdeographOrSymbol(0xFF1C));
    EXPECT_FALSE(FontCascade::isCJKIdeographOrSymbol(0xFF1E));
    EXPECT_TRUE(FontCascade::isCJKIdeographOrSymbol(0xFF1D));
    EXPECT_TRUE(FontCascade::isCJKIdeographOrSymbol(0x2713));
    EXPECT_FALSE(FontCascade::isCJKIdeographOrSymbol('a'));
}

#if PLATFORM(COCOA)
TEST(FontCascadeTest, ResolveEmojiPolicy)
{
    // The characters of Latin-1 have no emoji presentation, and the code points above it that have one take it.
    for (auto variant : { FontVariantEmoji::Normal, FontVariantEmoji::Unicode }) {
        EXPECT_EQ(ResolvedEmojiPolicy::NoPreference, FontCascade::resolveEmojiPolicy(variant, 0xA9));
        EXPECT_EQ(ResolvedEmojiPolicy::NoPreference, FontCascade::resolveEmojiPolicy(variant, 0xFF));
        EXPECT_EQ(ResolvedEmojiPolicy::NoPreference, FontCascade::resolveEmojiPolicy(variant, 0x100));
        EXPECT_EQ(ResolvedEmojiPolicy::NoPreference, FontCascade::resolveEmojiPolicy(variant, 0x2764));
        EXPECT_EQ(ResolvedEmojiPolicy::RequireEmoji, FontCascade::resolveEmojiPolicy(variant, 0x231A));
        EXPECT_EQ(ResolvedEmojiPolicy::RequireEmoji, FontCascade::resolveEmojiPolicy(variant, 0x1F600));
    }
    EXPECT_EQ(ResolvedEmojiPolicy::RequireText, FontCascade::resolveEmojiPolicy(FontVariantEmoji::Text, 0x1F600));
    EXPECT_EQ(ResolvedEmojiPolicy::RequireEmoji, FontCascade::resolveEmojiPolicy(FontVariantEmoji::Emoji, 'a'));

    // A value outside the enumeration has no preference.
    EXPECT_EQ(ResolvedEmojiPolicy::NoPreference, FontCascade::resolveEmojiPolicy(static_cast<FontVariantEmoji>(0xFF), 0x1F600));
}
#endif

TEST(FontCascadeTest, Capitalized)
{
    EXPECT_EQ(std::optional<char32_t>('A'), capitalized('a'));
    EXPECT_EQ(std::optional<char32_t>(0xC9), capitalized(0xE9));
    EXPECT_EQ(std::optional<char32_t>(0x10400), capitalized(0x10428));
    // A character that is already uppercase, has none or is a letter without one has no capital form.
    EXPECT_FALSE(capitalized('A'));
    EXPECT_FALSE(capitalized('1'));
    EXPECT_FALSE(capitalized(0xDF));
    // A mark has none even when it has an uppercase form: U+0345 uppercases to U+0399.
    EXPECT_FALSE(capitalized(0x345));
}

#if PLATFORM(COCOA)
// Synthetic bold smears ink at paint time and must not change how wide text measures. The simplified
// measuring fast path reads Font::widthForGlyph() directly, while the general simple path goes through
// WidthIterator, so the two only agree as long as neither folds the synthetic bold offset into advances.
// RenderText::computeCanUseSimplifiedTextMeasuring() and TextUtil::canUseSimplifiedTextMeasuring() rely
// on that to let synthetically bolded text take the fast path at all; if the offset is ever added back
// to advances, those guards have to come back and this is what should fail first. rdar://187588326
TEST(FontCascadeTest, SyntheticBoldMeasuresTheSameOnBothSimpleTextPaths)
{
    constexpr float fontSize = 16;

    FontCascadeDescription description;
    description.setOneFamily("Times"_s);
    description.setUsedSize(fontSize);
    FontCascade unboldedFontCascade(WTF::move(description));
    unboldedFontCascade.update();

    // The same font, flagged the way the font cache flags a bold weight in a family that has no bold face.
    FontPlatformData syntheticBoldPlatformData(RetainPtr { unboldedFontCascade.primaryFont().platformData().ctFont() }, fontSize, true);
    FontCascade fontCascade(syntheticBoldPlatformData);

    // Otherwise the run would not be emboldened at all and the expectations below would hold trivially.
    EXPECT_GT(fontCascade.primaryFont().syntheticBoldOffset(), 0);

    String text = "the quick brown fox"_str;
    TextRun run { text };
    ASSERT_NE(fontCascade.codePath(run), CodePath::Complex);

    // Both measuring functions memoize into the same cache, so it has to be cleared between them.
    fontCascade.fonts()->glyphGeometryCache().clear();
    auto simplifiedWidth = fontCascade.widthForTextUsingSimplifiedMeasuring(text);
    fontCascade.fonts()->glyphGeometryCache().clear();
    auto generalWidth = fontCascade.width(run);
    EXPECT_NEAR(simplifiedWidth, generalWidth, 0.0001);

    // Both paths must also land on the width of the very same glyphs measured without synthetic bold.
    unboldedFontCascade.fonts()->glyphGeometryCache().clear();
    EXPECT_NEAR(simplifiedWidth, unboldedFontCascade.width(run), 0.0001);
}
#endif
}
