/*
 * Copyright (C) 2014 Frederic Wang (fred.wang@free.fr). All rights reserved.
 * Copyright (C) 2016 Igalia S.L. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
 * "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
 * LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
 * A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
 * OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
 * SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
 * LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "OpenTypeMathData.h"

#if ENABLE(MATHML)

#include "Font.h"
#include "FontPlatformData.h"
#if ENABLE(OPENTYPE_MATH)
#include "OpenTypeTypes.h"
#endif
#include "SharedBuffer.h"
#include "WebCore-Swift.h"

#include <array>
#include <utility>

namespace WebCore {

#if ENABLE(OPENTYPE_MATH)
namespace OpenType {

#if PLATFORM(COCOA)
const FourCharCode MATHTag = 'MATH';
#else
const uint32_t MATHTag = OT_MAKE_TAG('M', 'A', 'T', 'H');
#endif

} // namespace OpenType

// FIXME: Call the openType entries from the callers, and delete this and the C++ forwarders below, when Swift can receive
// a std::span safely (rdar://186723514).
static OpenTypeMathTableSpan mathTable(const RefPtr<SharedBuffer>& buffer)
{
    return buffer ? buffer->span() : OpenTypeMathTableSpan { };
}

// OpenTypeTables.swift's mathConstant() switches on these indices of the MathConstants table.
static_assert(!std::to_underlying(OpenTypeMathData::MathConstant::ScriptPercentScaleDown));
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::ScriptScriptPercentScaleDown) == 1);
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::DelimitedSubFormulaMinHeight) == 2);
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::DisplayOperatorMinHeight) == 3);
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::MathLeading) == 4);
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::RadicalKernAfterDegree) == 54);
static_assert(std::to_underlying(OpenTypeMathData::MathConstant::RadicalDegreeBottomRaisePercent) == 55);
#endif // ENABLE(OPENTYPE_MATH)

#if ENABLE(OPENTYPE_MATH)
OpenTypeMathData::OpenTypeMathData(const FontPlatformData& font)
{
    m_mathBuffer = font.openTypeTable(OpenType::MATHTag);
    if (!openTypeMathTableIsValid(mathTable(m_mathBuffer)))
        m_mathBuffer = nullptr;
}
#elif USE(HARFBUZZ)
OpenTypeMathData::OpenTypeMathData(const FontPlatformData& font)
    : m_mathFont(font.createOpenTypeMathHarfBuzzFont())
{
}
#else
OpenTypeMathData::OpenTypeMathData(const FontPlatformData&) = default;
#endif

OpenTypeMathData::~OpenTypeMathData() = default;

#if ENABLE(OPENTYPE_MATH)
float OpenTypeMathData::getMathConstant(const Font& font, MathConstant constant) const
{
    return openTypeMathConstant(mathTable(m_mathBuffer), std::to_underlying(constant), font.sizePerUnit());
#elif USE(HARFBUZZ)
float OpenTypeMathData::getMathConstant(const Font& font, MathConstant constant) const
{
    if (!m_mathFont)
        return 0;
    hb_position_t value = hb_ot_math_get_constant(m_mathFont.get(), static_cast<hb_ot_math_constant_t>(std::to_underlying(constant)));
    if (constant == MathConstant::ScriptPercentScaleDown || constant == MathConstant::ScriptScriptPercentScaleDown || constant == MathConstant::RadicalDegreeBottomRaisePercent)
        return value / 100.0;

    return value * font.sizePerUnit();
#else
float OpenTypeMathData::getMathConstant(const Font&, MathConstant) const
{
    ASSERT_NOT_REACHED();
    return 0;
#endif
}

#if ENABLE(OPENTYPE_MATH)
float OpenTypeMathData::getItalicCorrection(const Font& font, Glyph glyph) const
{
    return openTypeMathItalicCorrection(mathTable(m_mathBuffer), glyph, font.sizePerUnit());
#elif USE(HARFBUZZ)
float OpenTypeMathData::getItalicCorrection(const Font& font, Glyph glyph) const
{
    if (!m_mathFont)
        return 0;
    return hb_ot_math_get_glyph_italics_correction(m_mathFont.get(), glyph) * font.sizePerUnit();
#else
float OpenTypeMathData::getItalicCorrection(const Font&, Glyph) const
{
    ASSERT_NOT_REACHED();
    return 0;
#endif
}

#if ENABLE(OPENTYPE_MATH)
void OpenTypeMathData::getMathVariants(Glyph glyph, bool isVertical, Vector<Glyph>& sizeVariants, Vector<AssemblyPart>& assemblyParts) const
{
    sizeVariants.clear();
    assemblyParts.clear();
    // Vector(size) leaves a POD vector uninitialised, and Swift writes only what the table holds.
    Vector<Glyph, 32> output(FillWith { }, 32, 0);
    auto counts = openTypeMathVariantsInto(mathTable(m_mathBuffer), glyph, isVertical, output.mutableSpan());
    size_t variantCount = counts.variantCount;
    size_t partCount = counts.partCount;
    if (variantCount + 2 * partCount > output.size()) {
        output.fill(0, variantCount + 2 * partCount);
        auto retried = openTypeMathVariantsInto(mathTable(m_mathBuffer), glyph, isVertical, output.mutableSpan());
        RELEASE_ASSERT(retried == counts);
    }
    sizeVariants.append(output.span().first(variantCount));
    for (size_t part = 0; part < partCount; ++part)
        assemblyParts.append(AssemblyPart { output[variantCount + 2 * part], !!output[variantCount + 2 * part + 1] });
#elif USE(HARFBUZZ)
void OpenTypeMathData::getMathVariants(Glyph glyph, bool isVertical, Vector<Glyph>& sizeVariants, Vector<AssemblyPart>& assemblyParts) const
{
    sizeVariants.clear();
    assemblyParts.clear();
    if (!m_mathFont)
        return;

    hb_direction_t direction = isVertical ? HB_DIRECTION_BTT : HB_DIRECTION_LTR;

    std::array<hb_ot_math_glyph_variant_t, 10> variants;
    unsigned variantsSize = std::size(variants);
    unsigned count;
    unsigned offset = 0;
    do {
        count = variantsSize;
        hb_ot_math_get_glyph_variants(m_mathFont.get(), glyph, direction, offset, &count, variants.data());
        offset += count;
        for (unsigned i = 0; i < count; i++)
            sizeVariants.append(variants[i].glyph);
    } while (count == variantsSize);

    std::array<hb_ot_math_glyph_part_t, 10> parts;
    unsigned partsSize = std::size(parts);
    offset = 0;
    do {
        count = partsSize;
        hb_ot_math_get_glyph_assembly(m_mathFont.get(), glyph, direction, offset, &count, parts.data(), nullptr);
        offset += count;
        for (unsigned i = 0; i < count; i++) {
            AssemblyPart assemblyPart;
            assemblyPart.glyph = parts[i].glyph;
            assemblyPart.isExtender = parts[i].flags & HB_MATH_GLYPH_PART_FLAG_EXTENDER;
            assemblyParts.append(assemblyPart);
        }
    } while (count == partsSize);
#else
void OpenTypeMathData::getMathVariants(Glyph, bool, Vector<Glyph>&, Vector<AssemblyPart>&) const
{
    ASSERT_NOT_REACHED();
#endif
}

#if !ENABLE(OPENTYPE_MATH) && USE(HARFBUZZ)
Glyph OpenTypeMathData::getMirroredGlyph(char32_t codePoint) const
{
    if (!codePoint || !m_mathFont)
        return 0;

    HbUniquePtr<hb_buffer_t> buffer(hb_buffer_create());
    hb_buffer_set_direction(buffer.get(), HB_DIRECTION_RTL);
    hb_buffer_set_content_type(buffer.get(), HB_BUFFER_CONTENT_TYPE_UNICODE);
    hb_buffer_add(buffer.get(), codePoint, 0 /* cluster */);

    hb_feature_t rtlmFeature = { HB_TAG('r', 't', 'l', 'm'), 1 /* enabled value */, HB_FEATURE_GLOBAL_START /* start cluster */, HB_FEATURE_GLOBAL_END /* end cluster */ };
    hb_shape(m_mathFont.get(), buffer.get(), &rtlmFeature, 1 /* number of features */);

    unsigned glyphCount = 0;
    hb_glyph_info_t* glyphInfos = hb_buffer_get_glyph_infos(buffer.get(), &glyphCount);
    // We don't support mirroring text with more than one glyph
    if (glyphCount == 1)
        return glyphInfos[0].codepoint;

    return 0;
}
#else
Glyph OpenTypeMathData::getMirroredGlyph(char32_t) const
{
    return 0;
}
#endif

} // namespace WebCore

#endif // ENABLE(MATHML)
