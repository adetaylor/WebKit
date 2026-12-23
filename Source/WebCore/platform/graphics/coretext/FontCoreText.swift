// Copyright (C) 2005-2026 Apple Inc. All rights reserved.
// Copyright (C) 2006 Alexey Proskuryakov
// Copyright (C) 2015 Frederic Wang (fred.wang@free.fr). All rights reserved.
// Copyright (C) 2023 Apple Inc. All rights reserved.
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

internal import CoreText
internal import Foundation
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.Font
internal import WebCore_Private.Core.FontBase
internal import WebCore_Private.Core.TextFlags

// FIXME: Goes once Swift can call WTF's areEssentiallyEqual and safeFPDivision with CGFloat arguments without crashing the compiler's SIL generation.
/// `u / v`, with the overflow and underflow guards of WTF's `safeFPDivision`.
private func safeFPDivision(_ u: CGFloat, _ v: CGFloat) -> CGFloat {
    if v < 1 && u > v * CGFloat.greatestFiniteMagnitude {
        return CGFloat.greatestFiniteMagnitude
    }
    if v > 1 && u < v * CGFloat.leastNormalMagnitude {
        return 0
    }
    return u / v
}

/// WTF's `areEssentiallyEqual`: the difference relative to each value is at most `epsilon`.
private func areEssentiallyEqual(_ u: CGFloat, _ v: CGFloat, _ epsilon: CGFloat) -> Bool {
    if u == v {
        return true
    }
    let delta = (u - v).magnitude
    return safeFPDivision(delta, u.magnitude) <= epsilon && safeFPDivision(delta, v.magnitude) <= epsilon
}

/// The relative tolerance of a hundredth of a pixel against the larger of the two values.
private func ahemTolerance(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let toleranceInPixel: Float = 0.01
    let larger = max(a.magnitude, b.magnitude)
    return CGFloat(toleranceInPixel) / larger * 100
}

/// Whether the font has the table.
private func fontHasTable(_ font: CTFont?, _ tableTag: Int) -> Bool {
    guard let font else {
        return false
    }
    return CTFontHasTable(font, CTFontTableTag(tableTag))
}

private func fontHasEitherTable(_ font: CTFont?, _ tableTag1: Int, _ tableTag2: Int) -> Bool {
    fontHasTable(font, tableTag1) || fontHasTable(font, tableTag2)
}

private func fontHasVerticalGlyphs(_ font: CTFont?) -> Bool {
    fontHasEitherTable(font, kCTFontTableVhea, kCTFontTableVORG)
}

private func needsAscentAdjustment(_ familyName: CFString?) -> Bool {
    WebCore.fontNameMatches(familyName, .Times) || WebCore.fontNameMatches(familyName, .Helvetica)
        || WebCore.fontNameMatches(familyName, .Courier)
}

private func isAhemFont(_ familyName: CFString?) -> Bool {
    WebCore.fontNameMatches(familyName, .Ahem)
}

/// The font's name for the key, or nil. `CTFontCopyFamilyName` and `CTFontCopyFullName` can return null despite their declarations.
private func fontName(_ font: CTFont?, _ nameKey: CFString) -> CFString? {
    guard let font else {
        return nil
    }
    return CTFontCopyName(font, nameKey)
}

/// The font's table, or nil when it has none or there is no font.
private func fontTable(_ font: CTFont?, _ tag: Int) -> CFData? {
    guard let font else {
        return nil
    }
    return CTFontCopyTable(font, CTFontTableTag(tag), [])
}

/// The byte at `offset` in the table; traps when the offset is outside it.
private func byte(of table: CFData, at offset: Int) -> UInt8 {
    precondition(offset >= 0 && offset < CFDataGetLength(table))
    // Safety: the offset is below the table's length, checked above; withExtendedLifetime keeps table alive across the read.
    return withExtendedLifetime(table) {
        unsafe CFDataGetBytePtr(table)[offset]
    }
}

/// The big-endian 16-bit value at `offset` in the table.
private func readBigEndianUInt16(_ table: CFData, at offset: Int) -> UInt16 {
    UInt16(byte(of: table, at: offset)) << 8 | UInt16(byte(of: table, at: offset + 1))
}

private struct TypoMetrics {
    var ascent: Int16
    var descent: Int16
    var lineGap: Int16
}

/// The OS/2 table's typographic metrics, when its USE_TYPO_METRICS flag is set.
private func typoMetrics(of font: CTFont?) -> TypoMetrics? {
    guard let os2Table = fontTable(font, kCTFontTableOS2) else {
        return nil
    }
    // For the structure of the OS/2 table, see
    // https://developer.apple.com/fonts/TrueType-Reference-Manual/RM06/Chap6OS2.html
    let fsSelectionOffset = 16 * 2 + 10 + 4 * 4 + 4 * 1
    let sTypoAscenderOffset = fsSelectionOffset + 3 * 2
    let sTypoDescenderOffset = sTypoAscenderOffset + 2
    let sTypoLineGapOffset = sTypoDescenderOffset + 2
    guard CFDataGetLength(os2Table) >= sTypoLineGapOffset + 2 else {
        return nil
    }
    // We test the use typo bit on the least significant byte of fsSelection.
    let useTypoMetricsMask: UInt8 = 1 << 7
    guard byte(of: os2Table, at: fsSelectionOffset + 1) & useTypoMetricsMask != 0 else {
        return nil
    }
    return TypoMetrics(
        ascent: Int16(bitPattern: readBigEndianUInt16(os2Table, at: sTypoAscenderOffset)),
        descent: Int16(bitPattern: readBigEndianUInt16(os2Table, at: sTypoDescenderOffset)),
        lineGap: Int16(bitPattern: readBigEndianUInt16(os2Table, at: sTypoLineGapOffset))
    )
}

/// The bounding rectangle Core Text returns for one glyph; `CGRect.null` when there is no font.
private func boundingRect(of glyph: WebCore.Glyph, in font: CTFont?, orientation: CTFontOrientation) -> CGRect {
    guard let font else {
        return CGRect.null
    }
    var glyph = glyph
    var ignoredRect = CGRect.zero
    // Safety: the glyph and the rectangle are locals, and the count passed is 1, their count.
    return unsafe CTFontGetBoundingRectsForGlyphs(font, orientation, &glyph, &ignoredRect, 1)
}

/// The glyph of a BMP character, or nil when the font does not map it.
private func glyphForCodeUnit(_ font: CTFont, _ codeUnit: UniChar) -> CGGlyph? {
    var codeUnit = codeUnit
    var glyph: CGGlyph = 0
    // Safety: the code unit and the glyph are locals, and the count passed is 1, their count.
    let mapped = unsafe CTFontGetGlyphsForCharacters(font, &codeUnit, &glyph, 1)
    return mapped ? glyph : nil
}

/// Whether the glyphs the font maps in the range include one with a non-empty bounding rectangle (or, when
/// `expectValidGlyphsForAllCharacters`, whether every mapped glyph has one).
private func hasGlyphsForCharacterRange(
    _ font: CTFont,
    _ firstCharacter: UniChar,
    _ lastCharacter: UniChar,
    requiringAll expectValidGlyphsForAllCharacters: Bool
) -> Bool {
    let numberOfCharacters = Int(lastCharacter) - Int(firstCharacter) + 1
    var glyphs = [CGGlyph](repeating: 0, count: numberOfCharacters)
    // Safety: the array holds numberOfCharacters glyphs, the count the range names.
    unsafe CTFontGetGlyphsForCharacterRange(font, &glyphs, CFRange(location: Int(firstCharacter), length: numberOfCharacters))

    // Moves the mapped glyphs to the front, so no second array is allocated.
    var glyphCount = 0
    for index in 0..<numberOfCharacters where glyphs[index] != 0 {
        glyphs[glyphCount] = glyphs[index]
        glyphCount += 1
    }

    if glyphCount == 0 {
        return false
    }

    var boundingRects = [CGRect](repeating: .zero, count: glyphCount)
    // Safety: glyphs holds at least glyphCount elements and boundingRects holds glyphCount, the count passed.
    unsafe CTFontGetBoundingRectsForGlyphs(font, .default, glyphs, &boundingRects, glyphCount)

    let validGlyphsCount = boundingRects.count { !$0.isEmpty }

    if expectValidGlyphsForAllCharacters {
        return validGlyphsCount == glyphCount
    }

    return validGlyphsCount != 0
}

/// The number as an `int`, 0 for none or for a value that is not a number.
private func extractNumber(_ value: CFTypeRef?) -> Int32 {
    CFNumber.checked(value)?.value(as: Int32.self).value ?? 0
}

/// The boolean, false for none or for a value that is not a boolean.
private func extractBoolean(_ value: CFTypeRef?) -> Bool {
    value === kCFBooleanTrue
}

/// Rounds to an `Int` as `lround` compiles on arm64.
///
/// Halves round away from zero, a value outside `Int`'s bounds saturates, and NaN is 0.
private func roundedToLong(_ value: Double) -> Int {
    if value.isNaN {
        return 0
    }
    let rounded = value.rounded(.toNearestOrAwayFromZero)
    if rounded >= Double(Int.max) {
        return Int.max
    }
    if rounded <= Double(Int.min) {
        return Int.min
    }
    return Int(rounded)
}

extension WebCore.FontBase {
    /// Reads the font's vertical metrics from Core Text, with the platform's adjustments applied.
    @cxx
    @implementation
    public func computePlatformMetrics() -> WebCore.PlatformFontMetrics {
        let ctFont = self.ctFont()

        // With no font, Core Text's metrics are zero and its units per em is 1000.
        let unitsPerEm = ctFont.map(CTFontGetUnitsPerEm) ?? 1000
        let pointSize = size()
        let capHeight = pointSize != 0 ? (ctFont.map(CTFontGetCapHeight) ?? 0) : 0
        var lineGap = pointSize != 0 ? (ctFont.map(CTFontGetLeading) ?? 0) : 0
        var ascent = pointSize != 0 ? (ctFont.map(CTFontGetAscent) ?? 0) : 0
        var descent = pointSize != 0 ? (ctFont.map(CTFontGetDescent) ?? 0) : 0

        // The Open Font Format describes the OS/2 USE_TYPO_METRICS flag as follows:
        // "If set, it is strongly recommended to use OS/2.sTypoAscender - OS/2.sTypoDescender+ OS/2.sTypoLineGap as a value for default line spacing for this font."
        // On macOS, we only apply this rule in the important case of fonts with a MATH table.
        if fontHasTable(ctFont, kCTFontTableMATH), let typo = typoMetrics(of: ctFont) {
            ascent = CGFloat(WebCore.scaleEmToUnits(Float(typo.ascent), unitsPerEm) * pointSize)
            descent = CGFloat(-WebCore.scaleEmToUnits(Float(typo.descent), unitsPerEm) * pointSize)
            lineGap = CGFloat(WebCore.scaleEmToUnits(Float(typo.lineGap), unitsPerEm) * pointSize)
        }

        let familyName = fontName(ctFont, kCTFontFamilyNameKey)

        let isAhem = isAhemFont(familyName)

        // We need to adjust Times, Helvetica, and Courier to closely match the
        // vertical metrics of their Microsoft counterparts that are the de facto
        // web standard. The AppKit adjustment of 20% is too big and is
        // incorrectly added to line spacing, so we use a 15% adjustment instead
        // and add it to the ascent.
        if origin() == .Local && needsAscentAdjustment(familyName) {
            let ascentAdjustment: Float = 0.15
            ascent += ((ascent + descent) * CGFloat(ascentAdjustment)).rounded()
        }

        if isAhem {
            let roundedAscent = ascent.rounded()
            if areEssentiallyEqual(ascent, roundedAscent, ahemTolerance(ascent, roundedAscent)) {
                ascent = roundedAscent
                descent = descent.rounded()
            }
        }

        // Compute line spacing before the line metrics hacks are applied.
        // Wrapping addition: a saturated term can overflow the sum.
        let lineSpacing = Float(roundedToLong(Double(ascent)) &+ roundedToLong(Double(descent)) &+ roundedToLong(Double(lineGap)))

        // Hack Hiragino line metrics to allow room for marked text underlines.
        // <rdar://problem/5386183>
        if descent < 3 && lineGap >= 3, WebCore.fontNameMatches(familyName, .Hiragino) {
            lineGap -= 3 - descent
            descent = 3
        }

        var checkedVerticalGlyphs = false
        var hasVerticalGlyphs = false
        if orientation() == .Vertical && !isTextOrientationFallback() {
            checkedVerticalGlyphs = true
            hasVerticalGlyphs = fontHasVerticalGlyphs(ctFont)
        }

        #if WTF_PLATFORM_IOS_FAMILY
        let shouldNotBeUsedForArabic = WebCore.fontFamilyShouldNotBeUsedForArabic(familyName)
        #else
        let shouldNotBeUsedForArabic = false
        #endif

        return WebCore.PlatformFontMetrics(
            unitsPerEm: unitsPerEm,
            ascent: ascent,
            descent: descent,
            capHeight: capHeight,
            lineGap: lineGap,
            lineSpacing: lineSpacing,
            underlinePosition: -(ctFont.map(CTFontGetUnderlinePosition) ?? 0),
            underlineThickness: ctFont.map(CTFontGetUnderlineThickness) ?? 0,
            isAhem: isAhem,
            checkedVerticalGlyphs: checkedVerticalGlyphs,
            hasVerticalGlyphs: hasVerticalGlyphs,
            shouldNotBeUsedForArabic: shouldNotBeUsedForArabic
        )
    }
}

/// The feature setting that turns the OpenType feature `tag` on.
private func openTypeFeatureSetting(_ tag: CFString) -> CFDictionary {
    let setting = NSMutableDictionary(capacity: 2)
    setting[kCTFontOpenTypeFeatureTag] = tag
    setting[kCTFontOpenTypeFeatureValue] = NSNumber(value: Int32(1))
    return setting
}

/// The feature setting that selects `selector` of the AAT feature `type`.
private func trueTypeFeatureSetting(_ type: Int32, _ selector: Int32) -> CFDictionary {
    let setting = NSMutableDictionary(capacity: 2)
    setting[kCTFontFeatureTypeIdentifierKey] = NSNumber(value: type)
    setting[kCTFontFeatureSelectorIdentifierKey] = NSNumber(value: selector)
    return setting
}

/// Whether the feature setting substitutes at least one of the font's glyphs.
///
/// A missing coverage counts as empty.
private func featureSettingCoversGlyphs(_ font: CTFont?, _ setting: CFDictionary) -> Bool {
    guard let font else {
        return false
    }
    let coverage: CFBitVector? = CTFontCopyGlyphCoverageForFeature(font, setting)
    guard let coverage else {
        return false
    }
    let count = CFBitVectorGetCount(coverage)
    return count > 0 && CFBitVectorGetFirstIndexOfBit(coverage, CFRange(location: 0, length: count), 1) != kCFNotFound
}

private func openTypeFeatureCoversGlyphs(_ font: CTFont?, _ tag: CFString) -> Bool {
    featureSettingCoversGlyphs(font, openTypeFeatureSetting(tag))
}

private func trueTypeFeatureCoversGlyphs(_ font: CTFont?, _ type: Int32, _ selector: Int32) -> Bool {
    featureSettingCoversGlyphs(font, trueTypeFeatureSetting(type, selector))
}

/// Whether the font's AAT text spacing feature has a selector that is the OpenType feature `halt`.
private func supportsOpenTypeHaltFeature(_ font: CTFont?) -> Bool {
    guard let font else {
        return false
    }
    return WebCore.supportsOpenTypeHaltFeature(font)
}

extension WebCore.FontBase {
    /// Whether the font has small-caps glyphs, as an OpenType or AAT feature.
    @cxx
    @implementation
    public func supportsSmallCaps() -> Bool {
        let cached = m_supportsSmallCaps
        if cached != .Unknown {
            return cached == .Yes
        }
        let ctFont = self.ctFont()
        let smallCaps = openTypeFeatureCoversGlyphs(ctFont, "smcp" as CFString)
        let lowerCaseSmallCaps = trueTypeFeatureCoversGlyphs(ctFont, Int32(kLowerCaseType), Int32(kLowerCaseSmallCapsSelector))
        let supported = smallCaps || lowerCaseSmallCaps
        m_supportsSmallCaps = supported ? .Yes : .No
        return supported
    }

    /// Whether the font has small-caps glyphs for lowercase or uppercase letters, as an OpenType or AAT feature.
    @cxx
    @implementation
    public func supportsAllSmallCaps() -> Bool {
        let cached = m_supportsAllSmallCaps
        if cached != .Unknown {
            return cached == .Yes
        }
        let ctFont = self.ctFont()
        // Small caps in either feature already settle the answer, and are asked at most once per font.
        let supported =
            supportsSmallCaps() || openTypeFeatureCoversGlyphs(ctFont, "c2sc" as CFString)
            || trueTypeFeatureCoversGlyphs(ctFont, Int32(kUpperCaseType), Int32(kUpperCaseSmallCapsSelector))
        m_supportsAllSmallCaps = supported ? .Yes : .No
        return supported
    }

    /// Whether the font has petite-caps glyphs, as an OpenType or AAT feature.
    @cxx
    @implementation
    public func supportsPetiteCaps() -> Bool {
        let cached = m_supportsPetiteCaps
        if cached != .Unknown {
            return cached == .Yes
        }
        let ctFont = self.ctFont()
        let petiteCaps = openTypeFeatureCoversGlyphs(ctFont, "pcap" as CFString)
        let lowerCasePetiteCaps = trueTypeFeatureCoversGlyphs(ctFont, Int32(kLowerCaseType), Int32(kLowerCasePetiteCapsSelector))
        let supported = petiteCaps || lowerCasePetiteCaps
        m_supportsPetiteCaps = supported ? .Yes : .No
        return supported
    }

    /// Whether the font has petite-caps glyphs for lowercase or uppercase letters, as an OpenType or AAT feature.
    @cxx
    @implementation
    public func supportsAllPetiteCaps() -> Bool {
        let cached = m_supportsAllPetiteCaps
        if cached != .Unknown {
            return cached == .Yes
        }
        let ctFont = self.ctFont()
        // Petite caps in either feature already settle the answer, and are asked at most once per font.
        let supported =
            supportsPetiteCaps() || openTypeFeatureCoversGlyphs(ctFont, "c2pc" as CFString)
            || trueTypeFeatureCoversGlyphs(ctFont, Int32(kUpperCaseType), Int32(kUpperCasePetiteCapsSelector))
        m_supportsAllPetiteCaps = supported ? .Yes : .No
        return supported
    }

    /// Whether the font offers the OpenType `halt` feature.
    @cxx
    @implementation
    public func supportsOpenTypeAlternateHalfWidths() -> Bool {
        let cached = m_supportsOpenTypeAlternateHalfWidths
        if cached != .Unknown {
            return cached == .Yes
        }
        let supported = supportsOpenTypeHaltFeature(ctFont())
        m_supportsOpenTypeAlternateHalfWidths = supported ? .Yes : .No
        return supported
    }
}

extension WebCore.Font {
    /// Reads the average and maximum character widths from the OS/2 and head tables.
    @cxx
    @implementation
    public func computeCharWidths(_ unitsPerEm: UInt32) -> WebCore.PlatformCharWidths {
        let ctFont = self.ctFont()

        var avgCharWidth: Float = 0
        if let os2Table = fontTable(ctFont, kCTFontTableOS2), CFDataGetLength(os2Table) >= 4 {
            let os2AvgCharWidth = Int16(bitPattern: readBigEndianUInt16(os2Table, at: 2))
            avgCharWidth = WebCore.scaleEmToUnits(Float(os2AvgCharWidth), unitsPerEm) * size()
        }

        var maxCharWidth: Float = 0
        if let headTable = fontTable(ctFont, kCTFontTableHead), CFDataGetLength(headTable) >= 42 {
            let xMin = Int16(bitPattern: readBigEndianUInt16(headTable, at: 36))
            let xMax = Int16(bitPattern: readBigEndianUInt16(headTable, at: 40))
            let diff = Float(Int32(xMax) - Int32(xMin))
            maxCharWidth = WebCore.scaleEmToUnits(diff, unitsPerEm) * size()
        }

        return WebCore.PlatformCharWidths(avgCharWidth: avgCharWidth, maxCharWidth: maxCharWidth)
    }

    /// Whether the font supports the variant-caps value natively, so it needs no synthesis.
    @cxx
    @implementation
    public func variantCapsSupportedForSynthesis(_ fontVariantCaps: WebCore.FontVariantCaps) -> Bool {
        switch fontVariantCaps {
        case .Small:
            return supportsSmallCaps()
        case .Petite:
            return supportsPetiteCaps()
        case .AllSmall:
            return supportsAllSmallCaps()
        case .AllPetite:
            return supportsAllPetiteCaps()
        default:
            // Synthesis only supports the variant-caps values listed above.
            return true
        }
    }

    /// The glyph's bounding box, flipped to a y-down space and widened by the synthetic bold offset.
    @cxx
    @implementation
    public func platformBoundsForGlyph(_ glyph: WebCore.Glyph) -> WebCore.FloatRect {
        let ctOrientation: CTFontOrientation = orientation() == .Vertical ? .vertical : .horizontal
        let rect = boundingRect(of: glyph, in: ctFont(), orientation: ctOrientation)
        let y = Float(rect.origin.y)
        let height = Float(rect.size.height)
        return WebCore.FloatRect(
            Float(rect.origin.x),
            -(y + height),
            Float(rect.size.width) + syntheticBoldOffset(),
            height
        )
    }

    /// Whether the font maps the code point to a glyph; false when a variation selector is given.
    @cxx
    @implementation
    public func platformSupportsCodePoint(_ character: CChar32, _ variation: WebCore.OptionalCodePoint) -> Bool {
        if variation.has_value() {
            return false
        }

        guard let ctFont = self.ctFont() else {
            return false
        }
        return WebCore.fontHasGlyphForCodePoint(ctFont, character)
    }

    /// Whether the font looks like an icon font: no visible Latin or Arabic glyphs and no supplementary planes.
    @cxx
    @implementation
    public func isProbablyOnlyUsedToRenderIcons() -> Bool {
        guard let ctFont = self.ctFont() else {
            return false
        }

        // Allow most non-icon fonts to bail early here by testing a single character 'a', without iterating over all basic latin characters.
        let lowercaseACharacter: UniChar = 0x61
        if let lowercaseAGlyph = glyphForCodeUnit(ctFont, lowercaseACharacter) {
            if !boundingRect(of: lowercaseAGlyph, in: ctFont, orientation: .default).isEmpty {
                return false
            }
        }

        let supportedCharacters = CTFontCopyCharacterSet(ctFont)
        if CFCharacterSetHasMemberInPlane(supportedCharacters, 1) || CFCharacterSetHasMemberInPlane(supportedCharacters, 2) {
            return false
        }

        return !hasGlyphsForCharacterRange(ctFont, 0x20, 0x7E, requiringAll: false)
            && !hasGlyphsForCharacterRange(ctFont, 0x0600, 0x06FF, requiringAll: true)
    }

    /// Decides whether the font is treated as fixed pitch, and whether it can take fast content measuring.
    @cxx
    @implementation
    public func determinePitch() {
        let ctFont = self.ctFont()
        assert(ctFont != nil)

        // Special case Osaka-Mono.
        // According to <rdar://problem/3999467>, we should treat Osaka-Mono as fixed pitch.
        // Note that the AppKit does not report Osaka-Mono as fixed pitch.

        // Special case MS-PGothic.
        // According to <rdar://problem/4032938>, we should not treat MS-PGothic as fixed pitch.
        // Note that AppKit does report MS-PGothic as fixed pitch.

        // Special case MonotypeCorsiva
        // According to <rdar://problem/5454704>, we should not treat MonotypeCorsiva as fixed pitch.
        // Note that AppKit does report MonotypeCorsiva as fixed pitch.

        let fullName = fontName(ctFont, kCTFontFullNameKey)
        let familyName = fontName(ctFont, kCTFontFamilyNameKey)

        let fixedPitch = extractNumber(ctFont.flatMap { CTFontCopyAttribute($0, kCTFontFixedAdvanceAttribute) })
        let userInstalled = extractBoolean(ctFont.flatMap { CTFontCopyAttribute($0, kCTFontUserInstalledAttribute) })
        let treatAsFixedPitch =
            (ctFont.map(CTFontGetSymbolicTraits) ?? []).contains(.traitMonoSpace)
            || fixedPitch != 0
            || (WebCore.fontNameMatches(fullName, .OsakaMono)
                || WebCore.fontNameMatches(fullName, .MSPGothic)
                || WebCore.fontNameMatches(fullName, .MonotypeCorsiva))
        m_treatAsFixedPitch = treatAsFixedPitch ? 1 : 0
        if WebCore.fontNameMatches(familyName, .CourierNew) {
            #if WTF_PLATFORM_IOS_FAMILY
            // Special case Courier New to not be treated as fixed pitch, as this will make use of a hacked space width which is undesireable for iPhone (see rdar://6269783).
            m_treatAsFixedPitch = 0
            #endif
            // "Courier New" has many special case characters which does not have widths (u0181, u0182 etc.). Thus we disable fast content measuring for monospace fonts.
            m_canTakeFixedPitchFastContentMeasuring = 0
        } else {
            m_canTakeFixedPitchFastContentMeasuring = treatAsFixedPitch && !userInstalled ? 1 : 0
        }
    }
}
