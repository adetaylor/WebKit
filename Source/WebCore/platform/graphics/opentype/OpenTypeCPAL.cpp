/*
 * Copyright (C) 2026 Samuel Weinig <sam@webkit.org>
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE. 
 */

#include "config.h"
#include "OpenTypeCPAL.h"

#include "WebCore-Swift.h"

namespace WebCore {

// A color record of the table's: blue, green, red, alpha, one byte each.
struct CPALColorRecord {
    uint8_t blue;
    uint8_t green;
    uint8_t red;
    uint8_t alpha;
};

OpenTypeCPAL::OpenTypeCPAL(std::span<const uint8_t> table, size_t numberOfPalettes, size_t numberOfEntries, std::optional<size_t> firstPaletteForLightBackground, std::optional<size_t> firstPaletteForDarkBackground)
    : m_table { table }
    , m_numberOfPalettes { numberOfPalettes }
    , m_numberOfEntries { numberOfEntries }
    , m_firstPaletteForLightBackground { firstPaletteForLightBackground }
    , m_firstPaletteForDarkBackground { firstPaletteForDarkBackground }
{
}

// FIXME: Call openTypeCPALSummary() from the callers, and delete this, when Swift can receive a std::span safely
// (rdar://186723514).
std::optional<OpenTypeCPAL> OpenTypeCPAL::parse(std::span<const uint8_t> table)
{
    auto summary = openTypeCPALSummary(table);
    if (!summary.numberOfPalettes)
        return std::nullopt;

    auto palette = [](uint16_t index) -> std::optional<size_t> {
        if (index == 0xFFFF)
            return std::nullopt;
        return index;
    };
    return OpenTypeCPAL { table, summary.numberOfPalettes, summary.numberOfEntries, palette(summary.firstPaletteForLightBackground), palette(summary.firstPaletteForDarkBackground) };
}

Vector<Color> OpenTypeCPAL::defaultColors() const
{
    return colors(0);
}

Vector<Color> OpenTypeCPAL::colorsForLightBackground() const
{
    return colors(m_firstPaletteForLightBackground.value_or(0));
}

Vector<Color> OpenTypeCPAL::colorsForDarkBackground() const
{
    return colors(m_firstPaletteForDarkBackground.value_or(0));
}

Vector<Color> OpenTypeCPAL::colors(size_t paletteIndex) const
{
    if (paletteIndex >= m_numberOfPalettes)
        return { };

    // openTypeCPALPaletteOffset() has checked the header and that the table holds all of the palette's records, so mapping
    // them is one pass over the table's bytes.
    auto offset = openTypeCPALPaletteOffset(m_table, paletteIndex);
    if (offset < 0)
        return { };

    auto records = spanReinterpretCast<const CPALColorRecord>(m_table.subspan(static_cast<size_t>(offset), m_numberOfEntries * sizeof(CPALColorRecord)));
    return Vector<Color>::map(records, [](auto& record) -> Color {
        return SRGBA<uint8_t> { record.red, record.green, record.blue, record.alpha };
    });
}

} // namespace WebCore
