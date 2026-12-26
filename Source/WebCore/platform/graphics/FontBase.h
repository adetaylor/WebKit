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

#include <WebCore/FontMetrics.h>
#include <WebCore/FontPlatformData.h>
#include <WebCore/Glyph.h>
#include <WebCore/GlyphBufferMembers.h>
#include <WebCore/RenderingResourceIdentifier.h>
#include <wtf/AbstractRefCounted.h>
#include <wtf/BitVector.h>
#include <wtf/SwiftBridging.h>

#if PLATFORM(COCOA)
#include <pal/cf/OTSVGTable.h>
#endif

#if USE(SKIA)
WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_BEGIN
#include <skia/core/SkTextBlob.h>
WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_END
#endif

namespace WebCore {

class GlyphBuffer;

#if ENABLE(MATHML)
class OpenTypeMathData;
#endif
#if ENABLE(OPENTYPE_VERTICAL)
class OpenTypeVerticalData;
#endif
#if ENABLE(MULTI_REPRESENTATION_HEIC)
struct MultiRepresentationHEICMetrics;
#endif

// Used to create platform fonts.
enum class FontOrigin : bool { Remote, Local };
enum class FontIsInterstitial : bool { No, Yes };
enum class FontVisibility : bool { Visible, Invisible };
enum class FontIsOrientationFallback : bool { No, Yes };
enum class FontIsSmallCapsFace : bool { No, Yes };

#if PLATFORM(COCOA)
// FIXME: Nest this in FontBase again once a Debug build links the Swift that uses it: the nested enum's type descriptor
// refers to a nominal type descriptor for FontBase that WebCore does not define.
enum class FontSupportsFeature : uint8_t {
    No,
    Yes,
    Unknown
};
#endif

struct FontInternalAttributes {
    WEBCORE_EXPORT RenderingResourceIdentifier ensureRenderingResourceIdentifier() const;

    mutable std::optional<RenderingResourceIdentifier> renderingResourceIdentifier;
    FontOrigin origin : 1;
    FontIsInterstitial isInterstitial : 1;
    FontVisibility visibility : 1;
    FontIsOrientationFallback isTextOrientationFallback : 1;
    FontIsSmallCapsFace isSmallCapsFace : 1; // NOLINT(runtime/enum_bitfields)
};

#if USE(CORE_TEXT)
// FIXME: (rdar://192180990) Goes once Swift can call FontMetrics's setters on a member of a shared reference.
struct PlatformFontMetrics {
    unsigned unitsPerEm;
    CGFloat ascent, descent, capHeight, lineGap;
    float lineSpacing;
    CGFloat underlinePosition, underlineThickness;
    bool isAhem;
    bool checkedVerticalGlyphs, hasVerticalGlyphs;
    bool shouldNotBeUsedForArabic;
};

// FIXME: Goes with PlatformFontMetrics.
struct PlatformCharWidths {
    float avgCharWidth, maxCharWidth;
};

// FIXME: Goes once Swift can read Core Text's feature arrays without bridging each entry through Foundation.
bool supportsOpenTypeHaltFeature(CTFontRef);

// FIXME: Goes once Swift can make a CFString from a literal without a bridge on each call.
enum class FontNameLiteral : uint8_t { Ahem, Times, Helvetica, Courier, CourierNew, OsakaMono, MSPGothic, MonotypeCorsiva, Hiragino };
bool fontNameMatches(CFStringRef, FontNameLiteral);

// FIXME: Goes once Swift can pass Core Text a stack array without a heap array and an inout conversion.
bool fontHasGlyphForCodePoint(CTFontRef, char32_t);
#endif

class FontBase : public AbstractRefCounted {
public:
    SWIFT_UNSAFE void ref() const override = 0;
    SWIFT_UNSAFE void deref() const override = 0;

    using Attributes = FontInternalAttributes;
    using Origin = FontOrigin;
    using IsInterstitial = FontIsInterstitial;
    using Visibility = FontVisibility;
    using IsOrientationFallback = FontIsOrientationFallback;
    using IsSmallCapsFace = FontIsSmallCapsFace;

    WEBCORE_EXPORT ~FontBase();

    const FontPlatformData& platformData() const LIFETIME_BOUND { return m_platformData; }
#if ENABLE(MATHML)
    WEBCORE_EXPORT const OpenTypeMathData* mathData() const;
#endif
#if ENABLE(OPENTYPE_VERTICAL)
    const OpenTypeVerticalData* verticalData() const { return m_verticalData; }
#endif

    const Attributes& attributes() const LIFETIME_BOUND { return m_attributes; }

    Origin origin() const { return m_attributes.origin; }
    bool isInterstitial() const { return m_attributes.isInterstitial == IsInterstitial::Yes; }
    Visibility visibility() const { return m_attributes.visibility; }
    bool isTextOrientationFallback() const { return m_attributes.isTextOrientationFallback == IsOrientationFallback::Yes; }
    bool isSmallCapsFace() const { return m_attributes.isSmallCapsFace == IsSmallCapsFace::Yes; }
    WEBCORE_EXPORT RenderingResourceIdentifier renderingResourceIdentifier() const;

    const FontMetrics& fontMetrics() const LIFETIME_BOUND { return m_fontMetrics; }
    float sizePerUnit() const { return platformData().size() / (fontMetrics().unitsPerEm() ? fontMetrics().unitsPerEm() : 1); }

    float syntheticBoldOffset() const { return m_syntheticBoldOffset; }

    NODELETE float spaceWidth() const { return m_spaceWidth; }

    float maxCharWidth() const { return m_maxCharWidth; }
    void setMaxCharWidth(float maxCharWidth) { m_maxCharWidth = maxCharWidth; }

    float avgCharWidth() const { return m_avgCharWidth; }
    void setAvgCharWidth(float avgCharWidth) { m_avgCharWidth = avgCharWidth; }

    bool allowsAntialiasing() const { return m_allowsAntialiasing; }
    bool hasVerticalGlyphs() const { return m_hasVerticalGlyphs; }
    bool isUsedInSystemFallbackFontCache() const { return m_isUsedInSystemFallbackFontCache; }
    void setIsUsedInSystemFallbackFontCache() { m_isUsedInSystemFallbackFontCache = true; }
#if PLATFORM(IOS_FAMILY)
    bool shouldNotBeUsedForArabic() const { return m_shouldNotBeUsedForArabic; };
#endif

#if USE(CORE_TEXT)
    CTFontRef ctFont() const CF_RETURNS_NOT_RETAINED SWIFT_RETURNS_INDEPENDENT_VALUE { return m_platformData.ctFont(); }
    // FIXME: (rdar://193738426) These three go once Swift can read platformData() as a reference.
    float size() const { return m_platformData.size(); }
    FontOrientation orientation() const { return m_platformData.orientation(); }
    bool syntheticBold() const { return m_platformData.syntheticBold(); }
    WEBCORE_EXPORT bool supportsSmallCaps() const;
    WEBCORE_EXPORT bool supportsAllSmallCaps() const;
    WEBCORE_EXPORT bool supportsPetiteCaps() const;
    WEBCORE_EXPORT bool supportsAllPetiteCaps() const;
    WEBCORE_EXPORT bool supportsOpenTypeAlternateHalfWidths() const;
#if ENABLE(MULTI_REPRESENTATION_HEIC)
    MultiRepresentationHEICMetrics metricsForMultiRepresentationHEIC() const;
#endif
#endif

#if USE(SKIA)
    sk_sp<SkTextBlob> buildTextBlob(std::span<const GlyphBufferGlyph>, std::span<const GlyphBufferAdvance>, FontSmoothingMode) const;
    bool enableAntialiasing(FontSmoothingMode) const;
#endif

    // Returns nullopt if none of the glyphs are OT-SVG glyphs.
    std::optional<BitVector> findOTSVGGlyphs(std::span<const GlyphBufferGlyph>) const;

    WEBCORE_EXPORT bool hasAnyComplexColorFormatGlyphs(std::span<const GlyphBufferGlyph>) const;
    // Whether the font has the tables that give a glyph complex color, without which hasAnyComplexColorFormatGlyphs() is false.
    bool hasComplexColorFormatGlyphTables() const;

protected:
    struct NoEmojiGlyphs { };
#if USE(SKIA)
    struct AllEmojiGlyphs { };
#endif
    struct SomeEmojiGlyphs {
        BitVector colorGlyphs;
    };
#if USE(SKIA)
    using EmojiType = Variant<NoEmojiGlyphs, AllEmojiGlyphs, SomeEmojiGlyphs>;
#else
    using EmojiType = Variant<NoEmojiGlyphs, SomeEmojiGlyphs>;
#endif

    enum class IsSystemFallbackFontPlaceholder : bool { No, Yes };

#if PLATFORM(COCOA)
    class ComplexColorFormatGlyphs {
    public:
        static ComplexColorFormatGlyphs createWithNoRelevantTables();
        static ComplexColorFormatGlyphs createWithRelevantTablesAndGlyphCount(unsigned glyphCount);

        bool hasValueFor(Glyph) const;
        bool get(Glyph) const;
        void set(Glyph, bool value);

        bool hasRelevantTables() const { return m_hasRelevantTables; }

    private:
        static constexpr size_t bitForInitialized(Glyph glyphID) { return static_cast<size_t>(glyphID) * 2; }
        static constexpr size_t bitForValue(Glyph glyphID) { return static_cast<size_t>(glyphID) * 2 + 1; }
        static constexpr size_t bitsRequiredForGlyphCount(unsigned glyphCount) { return glyphCount * 2; }

        ComplexColorFormatGlyphs(bool hasRelevantTables, unsigned glyphCount)
            : m_hasRelevantTables(hasRelevantTables)
            , m_bits(bitsRequiredForGlyphCount(glyphCount))
        { }

        bool m_hasRelevantTables;
        BitVector m_bits; // pairs of (initialized, value) bits
    };
#endif

    WEBCORE_EXPORT FontBase(const FontPlatformData&, Origin, IsInterstitial, Visibility, IsOrientationFallback, IsSmallCapsFace, std::optional<RenderingResourceIdentifier>);
    FontBase();

    WEBCORE_EXPORT void platformInit();
#if USE(CORE_TEXT)
    PlatformFontMetrics computePlatformMetrics() const;
#endif
    NODELETE WEBCORE_EXPORT void platformVerticalDataInit();
    WEBCORE_EXPORT void applyFontMetricsOverrides();

#if PLATFORM(COCOA)
    const PAL::OTSVGTable& otSVGTable() const;
    bool glyphHasComplexColorFormat(Glyph) const;
    bool hasComplexColorFormatTables() const;
    ComplexColorFormatGlyphs& glyphsWithComplexColorFormat() const;
#endif

    const FontPlatformData m_platformData;
    Attributes m_attributes;

#if ENABLE(MATHML)
    const RefPtr<OpenTypeMathData> m_mathData;
#endif
#if ENABLE(OPENTYPE_VERTICAL)
    RefPtr<OpenTypeVerticalData> m_verticalData;
#endif

#if PLATFORM(COCOA)
    mutable FontSupportsFeature m_supportsSmallCaps { FontSupportsFeature::Unknown };
    mutable FontSupportsFeature m_supportsAllSmallCaps { FontSupportsFeature::Unknown };
    mutable FontSupportsFeature m_supportsPetiteCaps { FontSupportsFeature::Unknown };
    mutable FontSupportsFeature m_supportsAllPetiteCaps { FontSupportsFeature::Unknown };
    mutable FontSupportsFeature m_supportsOpenTypeAlternateHalfWidths { FontSupportsFeature::Unknown };

    mutable std::optional<PAL::OTSVGTable> m_otSVGTable;
    mutable std::optional<ComplexColorFormatGlyphs> m_glyphsWithComplexColorFormat; // SVG and sbix
#endif

    FontMetrics m_fontMetrics;
    EmojiType m_emojiType { NoEmojiGlyphs { } };

    float m_syntheticBoldOffset { 0 };
    float m_maxCharWidth { -1 };
    float m_avgCharWidth { -1 };
    float m_spaceWidth { 0 };

    unsigned m_allowsAntialiasing : 1 { true };
    unsigned m_hasVerticalGlyphs : 1 { false };
    unsigned m_isUsedInSystemFallbackFontCache : 1 { false };
#if PLATFORM(IOS_FAMILY)
    unsigned m_shouldNotBeUsedForArabic : 1 { false };
#endif
} SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT SWIFT_PRIVATE_FILEID("WebCore/FontCoreText.swift");

} // namespace WebCore
