// Copyright (C) 2011-2026 Apple Inc. All rights reserved.
// Copyright (C) 2013 Google Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT

// The safe Span overloads Swift synthesizes for FilterOutsetsList.span() and FilterImageRects.span() call Cxx's
// Span(_unsafeCxxSpan:). Xcode builds don't find it unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.CSSFilterRenderer
public import WebCore_Private.Core.CSSFilterRendererView
import WebCore_Private.Core.FilterEffect
import WebCore_Private.Core.FilterEffectVector
import WebCore_Private.Core.FilterFunction
import WebCore_Private.Core.FilterGraphicsBridge
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FilterStyle
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.GraphicsContext
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.IntRect
import WebCore_Private.Core.SVGFilterRenderer

extension WebCore.CSSFilterRenderer {
    /// CSSFilterRenderer::supportedFilterRenderingModes(): the modes that all of the functions support, starting from
    /// all modes.
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        var modes = WebCore.allFilterRenderingModes.toRaw()
        for index in 0..<Int(functionCount()) {
            modes &= function(index).supportedFilterRenderingModes(preferred).toRaw()
        }
        #if ASSERT_ENABLED
        precondition(modes != 0)
        #endif
        return WebCore.FilterRenderingModes.fromRaw(modes)
    }

    /// The styles of the functions in turn, each made from the last style of the function before it.
    ///
    /// CSSFilterRenderer::createFilterStyles() returns empty if a function has none. The context stays in C++: Swift only
    /// passes it on.
    @cxx
    @implementation
    func createFilterStyles(_ context: WebCore.LentGraphicsContext, _ sourceStyle: WebCore.FilterStyle) -> WebCore.FilterStyleVector {
        #if ASSERT_ENABLED
        precondition(filterRenderingModes().toRaw() & WebCore.FilterRenderingMode.GraphicsContext.rawValue != 0)
        #endif
        var styles = WebCore.FilterStyleVector()
        var lastStyle = sourceStyle
        for index in 0..<Int(functionCount()) {
            let filterFunction = function(index)
            if filterFunction.filterType() == .SourceGraphic {
                continue
            }
            let result = filterFunction.createFilterStyles(context, self, lastStyle)
            let count = Int(result.size())
            if count == 0 {
                return WebCore.FilterStyleVector()
            }
            lastStyle = result[count - 1]
            for resultIndex in 0..<count {
                styles.append(consuming: result[resultIndex])
            }
        }
        return styles
    }

    /// CSSFilterRenderer::setFilterRegion(): sets the region, then clamps it if the filter needs it.
    @cxx
    @implementation
    func setFilterRegion(_ filterRegion: WebCore.FloatRect) {
        super.setFilterRegion(filterRegion)
        _ = clampFilterRegionIfNeeded()
    }

    /// CSSFilterRenderer::effectsOfType(): the effects of a type among the functions.
    ///
    /// These are the functions that are effects of the type, and the effects of that type of the SVG filters among the
    /// functions, in the functions' order. A function of the type that is not an effect traps, as the C++
    /// downcast<FilterEffect>() did.
    @cxx
    @implementation
    override func effectsOfType(_ filterType: WebCore.FilterFunction.`Type`) -> WebCore.FilterEffectVector {
        var effects = WebCore.FilterEffectVector()
        for index in 0..<Int(functionCount()) {
            let filterFunction = function(index)
            if filterFunction.filterType() == filterType {
                effects.append(consuming: WebCore.CSSFilterRenderer.asFilterEffect(filterFunction))
                continue
            }
            if let filter = WebCore.CSSFilterRenderer.asSVGFilterRenderer(filterFunction).get() {
                let nested = filter.effectsOfType(filterType)
                for nestedIndex in 0..<Int(nested.size()) {
                    effects.append(consuming: nested[nestedIndex])
                }
            }
        }
        return effects
    }
}

// CSSFilterRendererView::functionKind(): what a function of a CSS filter is, for applying it.
@_expose(Cxx)
func cssFilterFunctionKind(_ function: WebCore.FilterFunction) -> WebCore.CSSFilterFunctionKind {
    if function.isFilterEffect() {
        return .Effect
    }
    if function.isSVGFilterRenderer() {
        return .SVGFilter
    }
    return .Other
}

#if USE_CORE_IMAGE
// CSSFilterRenderer::computeEnclosingFilterRegion(): the union of a CSS filter's region and the regions of the filters
// among its functions, against which the Core Image geometry of the whole chain is computed.
@_expose(Cxx)
func cssFilterEnclosingFilterRegion(
    _ filterRegion: WebCore.FloatRect,
    _ functionFilterRegions: borrowing WebCore.FilterImageRects
) -> WebCore.FloatRect {
    let regions: Span<WebCore.FloatRect> = functionFilterRegions.span()
    var svgFilterRegions: [WebCore.FloatRect] = []
    svgFilterRegions.reserveCapacity(regions.count)
    for index in regions.indices {
        svgFilterRegions.append(regions[index])
    }
    return describedCSSFilterEnclosingFilterRegion(filterRegion, svgFilterRegions)
}
#endif

// CSSFilterRenderer::calculateOutsets(): the sum of the outsets of a CSS filter's functions, wrapping on overflow.
@_expose(Cxx)
func cssFilterOutsets(_ functionOutsets: borrowing WebCore.FilterOutsetsList) -> WebCore.FilterOutsets {
    let outsets: Span<WebCore.FilterOutsets> = functionOutsets.span()
    var sum = WebCore.FilterOutsets()
    for index in outsets.indices {
        let next = outsets[index]
        sum = WebCore.FilterOutsets(
            top: sum.top &+ next.top,
            right: sum.right &+ next.right,
            bottom: sum.bottom &+ next.bottom,
            left: sum.left &+ next.left
        )
    }
    return sum
}

// CSSFilterRenderer::apply(): applies the functions in turn, each to the previous one's result.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
func cssFilterApply(
    _ filter: WebCore.CSSFilterRendererView,
    _ sourceImage: WebCore.ImageBuffer?,
    _ sourceImageRect: WebCore.FloatRect,
    _ allocator: WebCore.FilterImageAllocator,
    _ results: inout FilterResultsImpl,
    _ rendersResult: Bool,
    _ absoluteImageRect: inout WebCore.IntRect
) -> WebCore.RefPtrImageBuffer {
    cssFilterResult(CSSFilterDescription(filter), sourceImage, sourceImageRect, allocator, &results, rendersResult, &absoluteImageRect)
}

// CSSFilterRenderer::apply() of a described CSS filter: its result, with its absolute image rect, or nil if it fails.
// `rendersResult`: as FilterEngine.finalResult() takes it.
@_spi(WebKitGPU) public func applyCSSFilter(
    _ filter: borrowing CSSFilterDescription,
    _ sourceImage: WebCore.ImageBuffer?,
    _ sourceImageRect: WebCore.FloatRect,
    _ allocator: WebCore.FilterImageAllocator,
    _ results: inout FilterResultsState,
    _ rendersResult: Bool,
    _ absoluteImageRect: inout WebCore.IntRect
) -> WebCore.ImageBuffer? {
    cssFilterResult(filter, sourceImage, sourceImageRect, allocator, &results.impl, rendersResult, &absoluteImageRect).get()
}

private func cssFilterResult(
    _ filter: borrowing CSSFilterDescription,
    _ sourceImage: WebCore.ImageBuffer?,
    _ sourceImageRect: WebCore.FloatRect,
    _ allocator: WebCore.FilterImageAllocator,
    _ results: inout FilterResultsImpl,
    _ rendersResult: Bool,
    _ absoluteImageRect: inout WebCore.IntRect
) -> WebCore.RefPtrImageBuffer {
    let context = filterApplyContextOf(filter.renderer)
    return withFilterEngine(allocator, &results) { engine in
        guard var result = engine.sourceImage(sourceImage, sourceImageRect, context) else {
            return WebCore.RefPtrImageBuffer()
        }
        for (index, function) in filter.functions.enumerated() {
            let next: FilterImageBox?
            switch function {
            case .effect(let effect):
                next = engine.applyEffect(
                    effect,
                    FilterEffectKey(filter.identifier, UInt32(index)),
                    context,
                    filter.renderer,
                    FilterEffectInputs(result)
                )
            case .svgFilter(let svgFilter):
                next = engine.applyReferencedSVGFilter(svgFilter, result)
            case nil:
                next = nil
            }
            guard let next else {
                return WebCore.RefPtrImageBuffer()
            }
            result = next
        }
        return engine.finalResult(result, context, rendersResult, &absoluteImageRect)
    }
}

#endif // ENABLE_WEBCORE_SWIFT

#if hasFeature(Embedded)
// Embedded Swift: FilterResults holds its FilterResultsImpl in a box (FilterEngine.swift).
@_expose(Cxx)
func cssFilterApply(
    _ filter: WebCore.CSSFilterRendererView,
    _ sourceImage: WebCore.ImageBuffer?,
    _ sourceImageRect: WebCore.FloatRect,
    _ allocator: WebCore.FilterImageAllocator,
    _ results: FilterResultsImplBox,
    _ rendersResult: Bool,
    _ absoluteImageRect: inout WebCore.IntRect
) -> WebCore.RefPtrImageBuffer {
    cssFilterApply(filter, sourceImage, sourceImageRect, allocator, &results.impl, rendersResult, &absoluteImageRect)
}
#endif
