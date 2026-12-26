/*
 * Copyright (C) 2011-2026 Apple Inc. All rights reserved.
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

#pragma once

#include <WebCore/BoxExtents.h>
#include <WebCore/Filter.h>
#include <WebCore/SVGFilterRenderer.h>
#include <wtf/TZoneMalloc.h>

namespace WebCore {

class GraphicsContext;
class RenderElement;

namespace Style {
struct Filter;
struct FilterValue;
}

class SWIFT_PRIVATE_FILEID("WebCore/CSSFilterRenderer.swift") CSSFilterRenderer final : public Filter {
    WTF_MAKE_TZONE_ALLOCATED(CSSFilterRenderer);
public:
    static RefPtr<CSSFilterRenderer> create(RenderElement&, const Style::Filter&, const FilterGeometry&, OptionSet<FilterRenderingMode>, OptionSet<FilterRenderingOption>, const GraphicsContext& destinationContext);

    WEBCORE_EXPORT static Ref<CSSFilterRenderer> create(Vector<Ref<FilterFunction>>&&);
    WEBCORE_EXPORT static Ref<CSSFilterRenderer> create(Vector<Ref<FilterFunction>>&&, const FilterGeometry&, OptionSet<FilterRenderingMode> preferredFilterRenderingModes, OptionSet<FilterRenderingOption>);

    const Vector<Ref<FilterFunction>>& functions() const LIFETIME_BOUND { return m_functions; }
    void setFilterRegion(FloatRect);

    bool hasFilterThatMovesPixels() const { return m_hasFilterThatMovesPixels; }
    bool hasFilterThatShouldBeRestrictedBySecurityOrigin() const { return m_hasFilterThatShouldBeRestrictedBySecurityOrigin; }

    std::optional<FilterResult> apply(ImageBuffer* sourceImage, const FloatRect& sourceImageRect, FilterResults&, FilterResultBuffer) final;
    // Declared after apply(), so that apply() is the key function: the vtable is emitted by the C++ that defines it, and
    // not by the Swift that implements effectsOfType().
    // FIXME: (rdar://192229165) A Swift implementation of a class's key function leaves the vtable's implicit destructor undefined.
    FilterEffectVector effectsOfType(FilterFunction::Type) const final;
    FilterStyleVector createFilterStyles(GraphicsContext& context, const FilterStyle& sourceStyle) const final { return createFilterStyles(LentGraphicsContext { context }, sourceStyle); }
    FilterStyleVector createFilterStyles(NOESCAPE LentGraphicsContext, FilterStyle sourceStyle) const;

    static bool isIdentity(const RenderElement&, const Style::Filter&);
    static IntOutsets calculateOutsets(const RenderElement&, const Style::Filter&, const FloatRect& targetBoundingBox);

private:
    CSSFilterRenderer(const FilterGeometry&, OptionSet<FilterRenderingOption>, bool hasFilterThatMovesPixels, bool hasFilterThatShouldBeRestrictedBySecurityOrigin);
    CSSFilterRenderer(Vector<Ref<FilterFunction>>&&, const FilterGeometry&, OptionSet<FilterRenderingOption>);

    RefPtr<FilterFunction> buildFilterFunction(RenderElement&, const Style::FilterValue&, OptionSet<FilterRenderingMode>, OptionSet<FilterRenderingOption>, const GraphicsContext& destinationContext);
    bool buildFilterFunctions(RenderElement&, const Style::Filter&, OptionSet<FilterRenderingMode>, OptionSet<FilterRenderingOption>, const GraphicsContext& destinationContext);

    void computeEnclosingFilterRegion(OptionSet<FilterRenderingOption>);
    void expandFilterRegionForSVGReferences();

    OptionSet<FilterRenderingMode> supportedFilterRenderingModes(OptionSet<FilterRenderingMode> preferredFilterRenderingModes) const final;

    // FIXME: Swift reads functions() as an UnsafePointer<Vector>, which it uses only inside `unsafe`, so these two read m_functions for it. The index is bounds-checked.
    size_t functionCount() const { return m_functions.size(); }
    FilterFunction& function(size_t index) const SWIFT_RETURNS_UNRETAINED { return m_functions[index]; }

    // FIXME: Swift cannot downcast a foreign reference type ("downcast from 'WebCore.FilterFunction' to
    // 'WebCore.FilterEffect' is not supported for foreign reference types"; no radar filed yet), so effectsOfType() downcasts through these. asFilterEffect() checks the type as downcast<>
    // does, and asSVGFilterRenderer() is null for another type. Each returns a reference it holds, as the C++ did.
    static Ref<FilterEffect> asFilterEffect(FilterFunction& function) { return downcast<FilterEffect>(function); }
    static RefPtr<SVGFilterRenderer> asSVGFilterRenderer(FilterFunction& function) { return dynamicDowncast<SVGFilterRenderer>(function); }

    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const final;

    Vector<Ref<FilterFunction>> m_functions;
    bool m_hasFilterThatMovesPixels { false };
    bool m_hasFilterThatShouldBeRestrictedBySecurityOrigin { false };
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_FILTER_FUNCTION(CSSFilterRenderer);
