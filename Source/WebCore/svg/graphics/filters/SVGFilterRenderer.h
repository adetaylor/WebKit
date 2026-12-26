/*
 * Copyright (C) 2009 Dirk Schulze <krit@webkit.org>
 * Copyright (C) 2013 Google Inc. All rights reserved.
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

#include <WebCore/Filter.h>
#include <WebCore/FilterResults.h>
#include <WebCore/FloatRect.h>
#include <WebCore/SVGFilterExpression.h>
#include <WebCore/SVGUnitTypes.h>
#include <wtf/Ref.h>
#include <wtf/TypeCasts.h>

namespace WebCore {

class GraphicsContext;
class SVGElement;
class SVGFilterElement;

class SWIFT_PRIVATE_FILEID("WebCore/SVGFilterRenderer.swift") SVGFilterRenderer final : public Filter {
public:
    static RefPtr<SVGFilterRenderer> create(SVGElement* contextElement, SVGFilterElement&, const FilterGeometry&, OptionSet<FilterRenderingMode>, OptionSet<FilterRenderingOption>, const GraphicsContext& destinationContext, std::optional<RenderingResourceIdentifier> = std::nullopt);
    WEBCORE_EXPORT static Ref<SVGFilterRenderer> create(SVGUnitTypes::SVGUnitType primitiveUnits, SVGFilterExpression&&, FilterEffectVector&&, const FilterGeometry&, OptionSet<FilterRenderingMode>, OptionSet<FilterRenderingOption>, std::optional<RenderingResourceIdentifier>);

    ~SVGFilterRenderer();

    static bool isIdentity(SVGFilterElement&);
    static IntOutsets calculateOutsets(SVGFilterElement&, const FloatRect& targetBoundingBox);

    SVGUnitTypes::SVGUnitType primitiveUnits() const { return m_primitiveUnits; }

    const SVGFilterExpression& expression() const LIFETIME_BOUND { return m_expression; }
    const FilterEffectVector& effects() const LIFETIME_BOUND { return m_effects; }

    FilterEffectVector effectsOfType(FilterFunction::Type) const final;

    WEBCORE_EXPORT FilterResults& ensureResults(NOESCAPE const FilterResultsCreator&);
    void clearEffectResult(FilterEffect&);
    WEBCORE_EXPORT void mergeEffects(const SVGFilterRenderer&);

    std::optional<FilterResult> apply(ImageBuffer* sourceImage, const FloatRect& sourceImageRect, FilterResults&, FilterResultBuffer) final;
    FilterStyleVector createFilterStyles(GraphicsContext& context, const FilterStyle& sourceStyle) const final { return createFilterStyles(LentGraphicsContext { context }, sourceStyle); }
    FilterStyleVector createFilterStyles(NOESCAPE LentGraphicsContext, FilterStyle sourceStyle) const;

    NODELETE static FloatSize calculateResolvedSize(FloatSize, FloatRect targetBoundingBox, SVGUnitTypes::SVGUnitType primitiveUnits);

    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const final;

private:
    SVGFilterRenderer(const FilterGeometry&, SVGUnitTypes::SVGUnitType primitiveUnits, OptionSet<FilterRenderingOption>, std::optional<RenderingResourceIdentifier>);
    SVGFilterRenderer(const FilterGeometry&, SVGUnitTypes::SVGUnitType primitiveUnits, SVGFilterExpression&&, FilterEffectVector&&, OptionSet<FilterRenderingOption>, std::optional<RenderingResourceIdentifier>);

    static std::optional<std::tuple<SVGFilterExpression, FilterEffectVector>> buildExpression(SVGElement* contextElement, SVGFilterElement&, const SVGFilterRenderer&, const GraphicsContext& destinationContext);
    void setExpression(SVGFilterExpression&& expression) { m_expression = WTF::move(expression); }
    void setEffects(FilterEffectVector&& effects) { m_effects = WTF::move(effects); }

    // FIXME: Swift copies the whole Vector to call m_effects.size() (a copy_addr under a dynamic access), so the loops of effectsOfType(), clearEffectResult() and mergeEffects() read the count
    // through this, in place.
    size_t effectCount() const { return m_effects.size(); }

    // FIXME: Swift cannot compare two foreign references for identity (rdar://130765784: "argument type
    // 'WebCore.FilterEffect' expected to be an instance of a class or class-constrained type"), so clearEffectResult()
    // compares its effect with each entry's through this.
    static bool isSameEffect(const FilterEffect& a, const FilterEffect& b) { return &a == &b; }
    // FIXME: Swift cannot instantiate arePointingToEqualData() for two Refs (clang: "invalid operands to binary
    // expression ('const WTF::Ref<WebCore::FilterEffect>' ...)"), so mergeEffects()
    // compares entries through this, which is that call.
    static bool hasEqualEffect(const Ref<FilterEffect>& a, const Ref<FilterEffect>& b) { return arePointingToEqualData(a, b); }
    // FIXME: Swift has no safe view of m_results: its pointee checks nothing and needs no
    // `unsafe` (rdar://170148161), FilterResults is uniquely owned, with no safe import
    // (rdar://192678485), and "m_results.get() == nil" is unsafe. m_results is SWIFT_UNSAFE, which
    // refuses Swift's assignment of it (without the mark Swift could assign the unique_ptr and free the results while
    // C++ holds them). So this view makes the one call Swift needs, checking for null, and Swift never holds the results.
    void clearResultOfEffect(unsigned effectIndex)
    {
        if (m_results)
            m_results->clearEffectResult(*this, effectIndex);
    }

    FloatSize resolvedSize(FloatSize) const final;
    bool primitiveUnitsAreObjectBoundingBox() const final { return m_primitiveUnits == SVGUnitTypes::SVG_UNIT_TYPE_OBJECTBOUNDINGBOX; }

    OptionSet<FilterRenderingMode> supportedFilterRenderingModes(OptionSet<FilterRenderingMode> preferredFilterRenderingModes) const final;
#if !LOG_DISABLED
    void logAcceleratedRenderingNotSupported(const FilterEffect&) const;
#endif

    FilterStyleVector createFilterStyles(GraphicsContext&, const Filter&, const FilterStyle& sourceStyle) const final;

    SVGUnitTypes::SVGUnitType m_primitiveUnits;

    SVGFilterExpression m_expression;
    FilterEffectVector m_effects;

    SWIFT_UNSAFE const std::unique_ptr<FilterResults> m_results;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_FILTER_FUNCTION(SVGFilterRenderer);
