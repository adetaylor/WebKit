/*
 * Copyright (C) 2008 Alex Mathews <possessedpenguinbob@gmail.com>
 * Copyright (C) 2009 Dirk Schulze <krit@webkit.org>
 * Copyright (C) Research In Motion Limited 2010. All rights reserved.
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

#include <WebCore/ColorSpace.h>
#include <WebCore/FilterFunction.h>
#include <wtf/CheckedPtr.h>
#include <wtf/text/TextStream.h>

namespace WTF {
class TextStream;
}

namespace WebCore {

class Filter;
class FilterEffectGeometry;

class FilterEffect : public FilterFunction, public CanMakeThreadSafeCheckedPtr<FilterEffect> {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(FilterEffect);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(FilterEffect);
public:
    virtual bool operator==(const FilterEffect&) const;

    const ColorSpace& operatingColorSpace() const LIFETIME_BOUND { return m_operatingColorSpace; }
    ColorSpace operatingColorSpaceValue() const { return m_operatingColorSpace; }
    bool operatingColorSpaceIsSRGB() const { return m_operatingColorSpace == ColorSpace::SRGB(); }
    virtual void setOperatingColorSpace(const ColorSpace& colorSpace) { m_operatingColorSpace = colorSpace; }

    // §16.3: output is tainted (currentColor on flood/lighting, cross-origin feImage, or input propagation).
    bool taintsOrigin() const { return m_taintsOrigin; }
    void setTaintsOrigin(bool taintsOrigin) { m_taintsOrigin = taintsOrigin; }

    virtual unsigned numberOfEffectInputs() const { return 1; }
    unsigned numberOfImageInputs() const { return filterType() == FilterEffect::Type::SourceGraphic ? 1 : numberOfEffectInputs(); }

    FilterStyle createFilterStyle(GraphicsContext&, const Filter&, const FilterStyle& input, const std::optional<FilterEffectGeometry>& = std::nullopt) const;
    FilterStyle createFilterStyle(NOESCAPE LentGraphicsContext context, const Filter& filter, FilterStyle input, std::optional<FilterEffectGeometry> geometry) const { return createFilterStyle(*context, filter, input, geometry); }

    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const override;

protected:
    explicit FilterEffect(Type, ColorSpace = ColorSpace::SRGB(), std::optional<RenderingResourceIdentifier> = std::nullopt);

    template<typename FilterEffectType>
    static bool areEqual(const FilterEffectType& a, const FilterEffect& b)
    {
        auto* bType = dynamicDowncast<FilterEffectType>(b);
        return bType && a.operator==(*bType);
    }

    virtual std::optional<GraphicsStyle> createGraphicsStyle(GraphicsContext&, const Filter&) const { return std::nullopt; }

    FilterStyleVector createFilterStyles(GraphicsContext&, const Filter&, const FilterStyle& input) const override;

    ColorSpace m_operatingColorSpace { ColorSpace::SRGB() };
    bool m_taintsOrigin { false };
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const FilterEffect&);

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_BEGIN(WebCore::FilterEffect)
    static bool isType(const WebCore::FilterFunction& function) { return function.isFilterEffect(); }
SPECIALIZE_TYPE_TRAITS_END()
