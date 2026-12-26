/*
 * Copyright (C) 2004, 2005, 2006, 2007 Nikolas Zimmermann <zimmermann@kde.org>
 * Copyright (C) 2004, 2005 Rob Buis <buis@kde.org>
 * Copyright (C) 2005 Eric Seidel <eric@webkit.org>
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 */

#pragma once

#include <WebCore/Color.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/FEFloodParameters.h>
#include <WebCore/FilterEffect.h>

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebCore/FEFlood.swift") FEFlood final : public FilterEffect {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(FEFlood);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(FEFlood);
public:
    WEBCORE_EXPORT static Ref<FEFlood> create(const Color& floodColor, float floodOpacity, ColorSpace = ColorSpace::SRGB());

    bool operator==(const FEFlood&) const;

    const Color& floodColor() const LIFETIME_BOUND { return m_parameters.floodColor; }
    bool setFloodColor(Color);

    float floodOpacity() const { return m_parameters.floodOpacity; }
    NODELETE bool setFloodOpacity(float);

#if !USE(CG) && !USE(SKIA)
    // feFlood does not perform color interpolation of any kind, so the result is always in the current
    // color space regardless of the value of color-interpolation-filters.
    void setOperatingColorSpace(const ColorSpace&) override { }
#endif

    const FEFloodParameters& parameters() const LIFETIME_BOUND { return m_parameters; }

private:
    FEFlood(const Color& floodColor, float floodOpacity, ColorSpace = ColorSpace::SRGB());

    bool operator==(const FilterEffect& other) const override { return areEqual<FEFlood>(*this, other); }

    unsigned numberOfEffectInputs() const override { return 0; }


    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const override;
    String externalRepresentationText(int indent, OptionSet<WTF::TextStream::Formatting>, unsigned containerSizeLimit, FilterRepresentation) const;
    OptionSet<FilterRenderingMode> supportedFilterRenderingModes(OptionSet<FilterRenderingMode> preferredFilterRenderingModes) const override;

    FEFloodParameters m_parameters;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_FILTER_FUNCTION(FEFlood)
