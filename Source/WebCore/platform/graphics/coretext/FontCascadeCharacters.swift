// Copyright (C) 1999 Lars Knoll (knoll@kde.org)
//           (C) 1999 Antti Koivisto (koivisto@kde.org)
//           (C) 2000 Dirk Mueller (mueller@kde.org)
// Copyright (C) 2003-2026 Apple Inc. All rights reserved.
// Copyright (C) 2006-2023 Apple Inc. All rights reserved.
// Copyright (C) 2008 Holger Hans Peter Freyther
// Copyright (C) 2014 Google Inc. All rights reserved.
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.
//
// The code derived from FontCascadeFonts.cpp is also under this license:
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1.  Redistributions of source code must retain the above copyright
//     notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
// 3.  Neither the name of Apple Inc. ("Apple") nor the names of
//     its contributors may be used to endorse or promote products derived
//     from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.Font
internal import WebCore_Private.Core.FontCascade
internal import WebCore_Private.Core.TextFlags
internal import WebCore_Private.Core.WidthIterator

extension WebCore.FontCascade {
    /// Whether the character is in a CJK ideograph block.
    @cxx
    @implementation
    public static func isCJKIdeograph(_ c: CChar32) -> Bool {
        switch c.value {
        // The basic CJK Unified Ideographs block, then Extension A, the Radicals Supplement, the
        // Kangxi Radicals, the Strokes, and the Compatibility Ideographs.
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x2E80...0x2EFF, 0x2F00...0x2FDF, 0x31C0...0x31EF,
            0xF900...0xFAFF:
            true
        // Extensions B, C, D, E, F and I.
        case 0x20000...0x2A6DF, 0x2A700...0x2B73F, 0x2B740...0x2B81F, 0x2B820...0x2CEAF,
            0x2CEB0...0x2EBEF, 0x2EBF0...0x2EE5F:
            true
        // The Compatibility Ideographs Supplement, then Extensions G and H.
        case 0x2F800...0x2FA1F, 0x30000...0x3134F, 0x31350...0x323AF:
            true
        default:
            false
        }
    }

    /// Whether the character is a CJK ideograph or a symbol used with CJK text.
    @cxx
    @implementation
    public static func isCJKIdeographOrSymbol(_ c: CChar32) -> Bool {
        switch c.value {
        // 0x2C7 Caron, Mandarin Chinese 3rd Tone
        // 0x2CA Modifier Letter Acute Accent, Mandarin Chinese 2nd Tone
        // 0x2CB Modifier Letter Grave Access, Mandarin Chinese 4th Tone
        // 0x2D9 Dot Above, Mandarin Chinese 5th Tone
        // 0x2EA Modifier Letter Yin Departing Tone Mark
        // 0x2EB Modifier Letter Yang Departing Tone Mark
        case 0x2C7, 0x2CA, 0x2CB, 0x2D9, 0x2EA, 0x2EB:
            true
        case 0x2020, 0x2021, 0x2030, 0x203B, 0x203C, 0x2042, 0x2047, 0x2048, 0x2049, 0x2051,
            0x20DD, 0x20DE, 0x2100, 0x2103, 0x2105, 0x2109, 0x210A, 0x2113, 0x2116, 0x2121,
            0x212B, 0x213B, 0x2150, 0x2151, 0x2152:
            true
        case 0x2156...0x215A, 0x2160...0x216B, 0x2170...0x217B:
            true
        case 0x217F, 0x2189, 0x2307, 0x2312, 0x23BE, 0x23BF:
            true
        case 0x23C0...0x23CC, 0x23CE, 0x2423, 0x2460...0x2492, 0x249C...0x24FF:
            true
        case 0x25A0, 0x25A1, 0x25A2, 0x25AA, 0x25AB, 0x25B1, 0x25B2, 0x25B3, 0x25B6, 0x25B7,
            0x25BC, 0x25BD, 0x25C0, 0x25C1, 0x25C6, 0x25C7, 0x25C9, 0x25CB, 0x25CC:
            true
        case 0x25CE...0x25D3, 0x25E2...0x25E6, 0x25EF, 0x2600...0x2603:
            true
        case 0x2605, 0x2606, 0x260E, 0x2616, 0x2617, 0x2640, 0x2642:
            true
        case 0x2660...0x266F, 0x2672...0x267D:
            true
        // 0x2713 is the check mark character.
        case 0x26A0, 0x26BD, 0x26BE, 0x2713, 0x271A, 0x273F, 0x2740, 0x2756:
            true
        case 0x2776...0x277F, 0x2B1A:
            true
        // Ideographic Description Characters.
        case 0x2FF0...0x2FFF:
            true
        // CJK Symbols and Punctuation, excluding 0x3030.
        case 0x3000..<0x3030, 0x3031...0x303F:
            true
        // Hiragana, Katakana, Bopomofo, Bopomofo Extended.
        case 0x3040...0x309F, 0x30A0...0x30FF, 0x3100...0x312F, 0x3190...0x319F, 0x31A0...0x31BF:
            true
        // Enclosed CJK Letters and Months, CJK Compatibility.
        case 0x3200...0x32FF, 0x3300...0x33FF:
            true
        case 0xF860...0xF862:
            true
        // CJK Compatibility Forms.
        case 0xFE30...0xFE4F:
            true
        case 0xFE10, 0xFE11, 0xFE12, 0xFE19:
            true
        case 0xFF0D, 0xFF1B, 0xFF1C, 0xFF1E:
            false
        // Halfwidth and Fullwidth Forms, usually only used in CJK.
        case 0xFF00...0xFFEF:
            true
        // Emoji.
        case 0x1F100, 0x1F110...0x1F129, 0x1F130...0x1F149, 0x1F150...0x1F169, 0x1F170...0x1F189,
            0x1F200...0x1F6C5:
            true
        default:
            isCJKIdeograph(c)
        }
    }

    /// Whether the character can receive a text-emphasis mark.
    @cxx
    @implementation
    public static func canReceiveTextEmphasis(_ c: CChar32) -> Bool {
        // https://www.w3.org/TR/css-text-decor-3/#text-emphasis-style-property
        // The general categories Zs, Zl, Zp, Cn, Cc and Cf.
        let generalCategoryMask = categoryMask(c)
        if generalCategoryMask & generalCategoryZCnCcCfMask != 0 {
            return false
        }

        // Additional word-separator characters listed in CSS Text Level 3 Editor's Draft 3 November 2010.
        // https://www.w3.org/TR/css-text-3/#word-separator
        // Ethiopic wordspace, Aegean word separator line and dot, Ugaritic word divider, and the
        // Tibetan marks intersyllabic tsheg and delimiter tsheg bstar.
        let code = c.value
        if code == 0x1361 || code == 0x10100 || code == 0x10101 || code == 0x1039F || code == 0x0F0B
            || code == 0x0F0C
        {
            return false
        }

        if generalCategoryMask & generalCategoryPMask != 0 {
            switch code {
            // The ASCII number sign, percent sign, ampersand and commercial at.
            case 0x23, 0x25, 0x26, 0x40:
                return true
            // The Arabic-Indic per mille and per ten thousand signs, and the Arabic percent sign.
            case 0x0609, 0x060A, 0x066A:
                return true
            // The fullwidth ampersand, number sign, percent sign and commercial at.
            case 0xFF06, 0xFF03, 0xFF05, 0xFF20:
                return true
            // The part alternation mark, per mille sign, per ten thousand sign, pilcrow sign,
            // reversed pilcrow sign and section sign.
            case 0x303D, 0x2030, 0x2031, 0x00B6, 0x204B, 0x00A7:
                return true
            // The small ampersand, commercial at, number sign and percent sign, the swung dash and
            // the Tironian sign et.
            case 0xFE60, 0xFE6B, 0xFE5F, 0xFE6A, 0x2053, 0x204A:
                return true
            default:
                return false
            }
        }

        return true
    }

    /// The emoji policy for the character under the font-variant-emoji value.
    @cxx
    @implementation
    public static func resolveEmojiPolicy(
        _ fontVariantEmoji: WebCore.FontVariantEmoji,
        _ character: CChar32
    ) -> WebCore.ResolvedEmojiPolicy {
        // You may think that this function should be different between macOS and iOS. And you may even be right!
        //
        // For "unqualified" characters on https://unicode.org/Public/emoji/latest/emoji-test.txt the apparent behavior
        // of macOS and iOS is different. Both OSes cascade through the default cascade list, but on macOS,
        // STIXTwo is ahead of AppleColorEmoji in the list. On iOS, however, AppleColorEmoji is really early in the list
        // (it appears before almost everything else). So the observed effect is that a lot of these "unqualified"
        // characters will be emoji style on iOS whereas they will be text style on macOS.
        //
        // On the other hand, when Unicode says that a character is Emoji_Presentation, then it needs to be rendered a
        // emoji style, regardless of which OS you're on. Them's the rules.
        //
        // The fact that this function is the same on macOS and iOS is a somewhat-intentional choice. We *could* gather up
        // all the characters that apparently render differently on macOS and iOS, and force them to maintain those
        // differences here. However, that has 2 downsides:
        // 1. Having a big list of characters in WebKit source code is unmaintanable. And generating it at build time is a
        //        bit of a science project, given Apple's internal build system.
        // 2. More importantly, it probably isn't what authors want. If authors have their own font-family fallback list,
        //        they probably don't want us to sidestep _most_ of it in search of an emoji font, just because of the
        //        particular order of Core Text's native cascade list for native apps.
        //
        // So, where we end up here is a situation where these characters will get platform-specific rendering, but only if
        // the author is using `font-family: system-ui` or we end up falling off the end of the fallback list altogether.
        // Otherwise, we honor the author's given font-family list. This is probably the best of both words:
        // 1. If we have a positive signal from Unicode that a character has gotta be rendered in emoji style, then we'll
        //        honor that,
        // 2. In all other cases we'll honor the author's fallback list...
        // 3. Unless the author has (intentionally or unintentionally) asked us to perform a platform-specific fallback
        //        (via either asking for system-ui or by falling off the end of the list).

        switch fontVariantEmoji {
        case .Normal, .Unicode:
            // https://www.unicode.org/reports/tr51/#Presentation_Style
            // There had been no clear line for implementers between three categories of Unicode characters:
            // 1. emoji-default: those expected to have an emoji presentation by default, but can also have a text presentation
            // 2. text-default: those expected to have a text presentation by default, but could also have an emoji presentation
            // 3. text-only: those that should only have a text presentation
            // These categories can be distinguished using properties listed in Annex A: Emoji Properties and Data Files.
            // The first category are characters with Emoji=Yes and Emoji_Presentation=Yes.
            // The second category are characters with Emoji=Yes and Emoji_Presentation=No.
            // The third category are characters with Emoji=No.
            // No characters in Latin-1 include "Emoji_Presentation", so the lookup starts at U+0100.
            if character.value >= 0x100
                && WebCore.emojiPresentationForSwift(Int32(bitPattern: character.value)) != 0
            {
                return .RequireEmoji
            }
            return .NoPreference
        case .Text:
            return .RequireText
        case .Emoji:
            return .RequireEmoji
        default:
            // A value outside the enumeration has no emoji preference.
            return .NoPreference
        }
    }
}

extension WebCore.WidthIterator {
    /// Whether the character can take the simplified text measuring path.
    @cxx
    @implementation
    public static func characterCanUseSimplifiedTextMeasuring(_ codePoint: CChar32, _ whitespaceIsCollapsed: Bool) -> Bool {
        // This function needs to be kept in sync with applyCSSVisibilityRules().

        switch codePoint.value {
        // The newline and carriage return.
        case 0x000A, 0x000D:
            return true
        // The tab.
        case 0x0009:
            if !whitespaceIsCollapsed {
                return false
            }
        // The no-break space, soft hyphen, and the left-to-right and right-to-left marks.
        case 0x00A0, 0x00AD, 0x200E, 0x200F:
            return false
        // The embeddings, overrides and pop directional formatting.
        case 0x202A, 0x202B, 0x202C, 0x202D, 0x202E:
            return false
        // The isolates, pop directional isolate and first strong isolate.
        case 0x2066, 0x2067, 0x2069, 0x2068:
            return false
        // The object replacement character and the zero width no-break space.
        case 0xFFFC, 0xFEFF:
            return false
        // The zero width non-joiner, zero width joiner, word joiner and zero width space.
        case 0x200C, 0x200D, 0x2060, 0x200B:
            return false
        // The function application, invisible times and invisible separator.
        case 0x2061, 0x2062, 0x2063:
            return false
        // The symmetric swapping, Arabic form shaping and digit shapes controls.
        case 0x206A, 0x206B, 0x206C, 0x206D, 0x206E, 0x206F:
            return false
        // The medium shade.
        case 0x2592:
            return false
        default:
            break
        }

        // Hiragana letter small a is the first code point not measured by the simplified path.
        // The control characters, the general category Cc, are U+0000 to U+001F and U+007F to U+009F.
        if codePoint.value >= 0x3041 || codePoint.value <= 0x1F || (0x7F...0x9F).contains(codePoint.value) {
            return false
        }

        return true
    }
}

extension WebCore {
    // FIXME: Capitalization is language-dependent and context-dependent and should operate on grapheme clusters instead of codepoints.
    /// The character's uppercase form, or none when it is a mark or has no other uppercase form.
    @cxx
    @implementation
    public static func capitalized(_ baseCharacter: CChar32) -> WebCore.OptionalCodePoint {
        let base = baseCharacter.value
        let uppercase = UInt32(bitPattern: WebCore.toUpperForSwift(Int32(bitPattern: base)))
        if uppercase == base || categoryMask(baseCharacter) & generalCategoryMMask != 0 {
            return WebCore.OptionalCodePoint()
        }

        assert((base <= 0xFFFF) == (uppercase <= 0xFFFF))
        // ICU returns a scalar value when it changes one.
        if let uppercaseCharacter = Unicode.Scalar(uppercase) {
            return WebCore.OptionalCodePoint(uppercaseCharacter)
        }
        return WebCore.OptionalCodePoint()
    }

    /// Whether the character stays upright in vertical text.
    @cxx
    @implementation
    public static func shouldIgnoreRotation(_ codePoint: CChar32) -> Bool {
        let character = codePoint.value
        if character == 0x000A7 || character == 0x000A9 || character == 0x000AE {
            return true
        }

        if character == 0x000B6 || character == 0x000BC || character == 0x000BD || character == 0x000BE {
            return true
        }

        if isInRange(character, 0x002E5, 0x002EB) {
            return true
        }

        if isInRange(character, 0x01100, 0x011FF) || isInRange(character, 0x01401, 0x0167F)
            || isInRange(character, 0x018B0, 0x018FF)
        {
            return true
        }

        if character == 0x02016 || character == 0x02020 || character == 0x02021 || character == 0x2030
            || character == 0x02031
        {
            return true
        }

        if isInRange(character, 0x0203B, 0x0203D) || character == 0x02042 || character == 0x02044
            || character == 0x02047 || character == 0x02048 || character == 0x02049 || character == 0x2051
        {
            return true
        }

        if isInRange(character, 0x02065, 0x02069) || isInRange(character, 0x020DD, 0x020E0)
            || isInRange(character, 0x020E2, 0x020E4) || isInRange(character, 0x02100, 0x02117)
            || isInRange(character, 0x02119, 0x02131) || isInRange(character, 0x02133, 0x0213F)
        {
            return true
        }

        if isInRange(character, 0x02145, 0x0214A) || character == 0x0214C || character == 0x0214D
            || isInRange(character, 0x0214F, 0x0218F)
        {
            return true
        }

        if isInRange(character, 0x02300, 0x02307) || isInRange(character, 0x0230C, 0x0231F)
            || isInRange(character, 0x02322, 0x0232B) || isInRange(character, 0x0237D, 0x0239A)
            || isInRange(character, 0x023B4, 0x023B6) || isInRange(character, 0x023BA, 0x023CF)
            || isInRange(character, 0x023D1, 0x023DB) || isInRange(character, 0x023E2, 0x024FF)
        {
            return true
        }

        if isInRange(character, 0x025A0, 0x02619) || isInRange(character, 0x02620, 0x02767)
            || isInRange(character, 0x02776, 0x02793) || isInRange(character, 0x02B12, 0x02B2F)
            || isInRange(character, 0x02B4D, 0x02BFF) || isInRange(character, 0x02E80, 0x03007)
        {
            return true
        }

        if character == 0x03012 || character == 0x03013 || isInRange(character, 0x03020, 0x0302F)
            || isInRange(character, 0x03031, 0x0309F) || isInRange(character, 0x030A1, 0x030FB)
            || isInRange(character, 0x030FD, 0x0A4CF)
        {
            return true
        }

        if isInRange(character, 0x0A960, 0x0A97F) || isInRange(character, 0x0AC00, 0x0D7FF)
            || isInRange(character, 0x0E000, 0x0FAFF)
        {
            return true
        }

        if isInRange(character, 0x0FE10, 0x0FE1F) || isInRange(character, 0x0FE30, 0x0FE48)
            || isInRange(character, 0x0FE50, 0x0FE57) || isInRange(character, 0x0FE5F, 0x0FE62)
            || isInRange(character, 0x0FE67, 0x0FE6F)
        {
            return true
        }

        if isInRange(character, 0x0FF01, 0x0FF07) || isInRange(character, 0x0FF0A, 0x0FF0C)
            || isInRange(character, 0x0FF0E, 0x0FF19) || character == 0x0FF1B
            || isInRange(character, 0x0FF1F, 0x0FF3A)
        {
            return true
        }

        if character == 0x0FF3C || character == 0x0FF3E {
            return true
        }

        if isInRange(character, 0x0FF40, 0x0FF5A) || isInRange(character, 0x0FFE0, 0x0FFE2)
            || isInRange(character, 0x0FFE4, 0x0FFE7) || isInRange(character, 0x0FFF0, 0x0FFF8)
            || character == 0x0FFFD
        {
            return true
        }

        if isInRange(character, 0x13000, 0x1342F) || isInRange(character, 0x1B000, 0x1B0FF)
            || isInRange(character, 0x1D000, 0x1D1FF) || isInRange(character, 0x1D300, 0x1D37F)
            || isInRange(character, 0x1F000, 0x1F64F) || isInRange(character, 0x1F680, 0x1F77F)
        {
            return true
        }

        if isInRange(character, 0x20000, 0x2FFFD) || isInRange(character, 0x30000, 0x3FFFD) {
            return true
        }

        return false
    }
}

// The ICU general category masks, which are macros of U_MASK and so do not import: one bit per category.
// Zs, Zl, Zp, Cn, Cc and Cf.
private let generalCategoryZCnCcCfMask: UInt32 = 0x1F001
// Pd, Ps, Pe, Pc, Po, Pi and Pf.
private let generalCategoryPMask: UInt32 = 0x30F8_0000
// Mn, Me and Mc.
private let generalCategoryMMask: UInt32 = 0x1C0

@inline(always)
private func isInRange(_ character: UInt32, _ lowerBound: UInt32, _ upperBound: UInt32) -> Bool {
    character >= lowerBound && character <= upperBound
}

/// The ICU general category mask of the character: the bit of the category u_charType returns, 0 to 29.
@inline(always)
private func categoryMask(_ character: CChar32) -> UInt32 {
    UInt32(1) &<< UInt32(truncatingIfNeeded: WebCore.generalCategoryForSwift(Int32(bitPattern: character.value)))
}
