// Copyright (C) 1999 Lars Knoll (knoll@kde.org)
// Copyright (C) 2000 Dirk Mueller (mueller@kde.org)
// Copyright (C) 2004-2025 Apple Inc. All rights reserved.
// Copyright (C) 2018 Google Inc. All rights reserved.
// Copyright (C) Research In Motion Limited 2011-2012. All rights reserved.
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

internal import WebCore_Private

private let cDefaultWidth: Float = 300
private let cDefaultHeight: Float = 150

func truncatedSaturatingToInt32(_ value: Float) -> Int32 {
    if value.isNaN {
        return 0
    }
    if value >= 2_147_483_648 {
        return .max
    }
    if value < -2_147_483_648 {
        return .min
    }
    return Int32(value)
}

func layoutRectToFloatRect(_ rect: WebCore.LayoutRect) -> WebCore.FloatRect {
    WebCore.FloatRect(rect.x().toFloat(), rect.y().toFloat(), rect.width().toFloat(), rect.height().toFloat())
}

extension WebCore.RenderReplaced {
    /// C++ `RenderReplaced::shouldRespectZeroIntrinsicWidth` implementation.
    @cxx
    @implementation
    public func shouldRespectZeroIntrinsicWidth() -> Bool {
        zoomedNaturalDimensions().width.value != nil
    }

    /// C++ `RenderReplaced::intrinsicSizeChanged` implementation.
    @cxx
    @implementation
    public func intrinsicSizeChanged() {
        let usedZoom = self[.Style].usedZoom()
        let scaledWidth = truncatedSaturatingToInt32(cDefaultWidth * usedZoom)
        let scaledHeight = truncatedSaturatingToInt32(cDefaultHeight * usedZoom)
        m_intrinsicSize = WebCore.LayoutSize(WebCore.IntSize(scaledWidth, scaledHeight))
        setNeedsLayoutAndInvalidateContentLogicalWidths()
    }

    /// C++ `RenderReplaced::shouldDrawSelectionTint` implementation.
    @cxx
    @implementation
    public func shouldDrawSelectionTint() -> Bool {
        selectionState() != .None && !document().printing()
    }

    /// C++ `RenderReplaced::shouldRespectZeroIntrinsicHeight` implementation.
    @cxx
    @implementation
    public func shouldRespectZeroIntrinsicHeight() -> Bool {
        let naturalDimensions = zoomedNaturalDimensions()
        if naturalDimensions.height.value == nil {
            return false
        }
        return naturalDimensions.width.value == nil || !(naturalDimensions.hasUsableAspectRatio() || styleHasAspectRatio())
    }

    /// C++ `RenderReplaced::hasReplacedLogicalHeight` implementation.
    @cxx
    @implementation
    public func hasReplacedLogicalHeight() -> Bool {
        let logicalHeight = stylePreferredSize(true, false)
        if logicalHeight.isAuto() {
            return logicalHeight.isCalcSize()
        }

        if logicalHeight.isFixed() {
            return true
        }

        if logicalHeight.isPercentOrCalculated() {
            return !hasAutoHeightOrContainingBlockWithAutoHeight(.Yes)
        }

        if logicalHeight.isIntrinsic() {
            return !styleHasAspectRatio()
        }

        return isResolveableStretchSize(logicalHeight)
    }

    /// C++ `RenderReplaced::setNeedsLayoutIfNeededAfterIntrinsicSizeChange` implementation.
    @cxx
    @implementation
    public func setNeedsLayoutIfNeededAfterIntrinsicSizeChange() -> Bool {
        invalidateContentLogicalWidths()

        let logicalWidth = stylePreferredSize(true, true)
        let logicalMinWidth = styleMinimumSize(true, true)
        let logicalMaxWidth = styleMaximumSize(true, true)

        // If the actual area occupied by the image has changed and it is not constrained by style then a layout is required.
        let imageSizeIsConstrained =
            logicalWidth.isSpecified() && stylePreferredSize(true, false).isSpecified()
            && !logicalMinWidth.isIntrinsic() && !logicalMaxWidth.isIntrinsic()
            && !styleMinimumSize(true, false).isIntrinsic() && !styleMaximumSize(true, false).isIntrinsic()
            && !hasAutoHeightOrContainingBlockWithAutoHeight(.No)

        // FIXME: We only need to recompute the containing block's preferred size
        // if the containing block's size depends on the image's size (i.e., the container uses shrink-to-fit sizing).
        // There's no easy way to detect that shrink-to-fit is needed, always force a layout.
        let containingBlockNeedsToRecomputePreferredSize =
            logicalWidth.isPercentOrCalculated()
            || logicalMaxWidth.isPercentOrCalculated()
            || logicalMinWidth.isPercentOrCalculated()

        // Flex and grid layout use the intrinsic image width/height even if width/height are specified.
        if !imageSizeIsConstrained || containingBlockNeedsToRecomputePreferredSize || isFlexItem() || isGridItem() {
            setNeedsLayout()
            return true
        }

        return false
    }

    /// C++ `RenderReplaced::replacedContentRect` implementation.
    @cxx
    @implementation
    public func replacedContentRect() -> WebCore.LayoutRect {
        replacedContentRect(zoomedNaturalDimensions())
    }

    /// C++ `RenderReplaced::replacedContentPaintRect` implementation.
    @cxx
    @implementation
    public func replacedContentPaintRect() -> WebCore.LayoutRect {
        let naturalDimensions = zoomedNaturalDimensions()
        return replacedContentPaintRect(replacedContentRect(naturalDimensions), naturalDimensions)
    }

    /// C++ `RenderReplaced::localSelectionRect` implementation.
    @cxx
    @implementation
    public func localSelectionRect(_ checkWhetherSelected: Bool) -> WebCore.LayoutRect {
        if checkWhetherSelected && !isSelected() {
            return WebCore.LayoutRect()
        }

        return WebCore.LayoutRect(WebCore.LayoutPoint(), borderBoxSize())
    }

    @cxx
    @implementation
    public override func shouldInvalidateContentWidths() -> Bool {
        // If the height is a percentage and the width is auto, then the containingBlocks's height changing can cause this node to change it's preferred width because it maintains aspect ratio.
        (hasRelativeLogicalHeight() || (isGridItem() && hasStretchedLogicalHeight())) && stylePreferredSize(true, true).isAuto()
    }

    /// C++ `RenderReplaced::shouldPaint` implementation.
    @cxx
    @implementation
    public func shouldPaintReplaced(
        _ paintInfo: WebCore.PaintInfoView,
        _ paintBehavior: WebCore.RenderLayer.PaintBehaviors,
        _ dirtyRect: WebCore.LayoutRect,
        _ paintOffset: WebCore.LayoutPoint
    ) -> Bool {
        if paintBehavior.contains(.ExcludeSelection) && isSelected() {
            return false
        }

        if paintBehavior.contains(.ExcludeReplacedContentExceptForIFrames) && !isRenderIFrame() {
            return false
        }

        switch paintInfo.phase() {
        case .Foreground, .Outline, .SelfOutline, .Selection, .Mask, .ClippingMask, .EventRegion, .Accessibility:
            break
        #if ENABLE_AX_CUSTOM_COLOR_MODE
        case .AXCustomColorCollectBackgrounds, .AXCustomColorComputeBackdrops:
            break
        #endif
        default:
            return false
        }

        if !paintInfo.shouldPaintWithinRoot(self) {
            return false
        }

        // if we're invisible or haven't received a layout yet, then just bail.
        if usedVisibility() != .Visible {
            return false
        }

        var paintRect = visualOverflowRect()
        paintRect.moveBy(paintOffset + location())

        // Early exit if the element touches the edges.
        let top = paintRect.y()
        let bottom = paintRect.maxY()

        if paintRect.x().rawValue() >= dirtyRect.maxX().rawValue() || paintRect.maxX().rawValue() <= dirtyRect.x().rawValue() {
            return false
        }

        if top.rawValue() >= dirtyRect.maxY().rawValue() || bottom.rawValue() <= dirtyRect.y().rawValue() {
            return false
        }

        return true
    }

    /// C++ `RenderReplaced::selectionRectForRepaint` implementation.
    @cxx
    @implementation
    public override func selectionRectForRepaint(
        _ repaintContainer: WebCore.RenderLayerModelObject?,
        _ clipToVisibleContent: Bool
    ) -> WebCore.LayoutRect {
        assert(!needsLayout())

        if !isSelected() {
            return WebCore.LayoutRect()
        }

        let rect = localSelectionRect(true)
        if clipToVisibleContent {
            return computeRectForRepaint(rect, repaintContainer)
        }
        let floatRect = layoutRectToFloatRect(rect)
        return WebCore.LayoutRect(localToContainerQuadForSwift(WebCore.FloatQuad(floatRect), repaintContainer).enclosingBoundingBox())
    }

    /// C++ `RenderReplaced::localRectsForRepaint` implementation.
    @cxx
    @implementation
    public override func localRectsForRepaint(_ repaintOutlineBounds: WebCore.RepaintOutlineBounds) -> WebCore.RenderObject.RepaintRects {
        if (self as WebCore.RenderElement).isInsideEntirelyHiddenLayer() {
            return WebCore.RenderObject.RepaintRects(WebCore.LayoutRect(), .init())
        }

        // The selectionRect can project outside of the overflowRect, so take their union
        // for repainting to avoid selection painting glitches.
        var overflowRect = localSelectionRect(false)
        overflowRect.unite(visualOverflowRect())

        // FIXME: layoutDelta needs to be applied in parts before/after transforms and
        // repaint containers. https://bugs.webkit.org/show_bug.cgi?id=23308
        overflowRect.move((self as WebCore.RenderObject).layoutDeltaSwift())

        if repaintOutlineBounds == .Yes {
            return WebCore.RenderObject.RepaintRects(overflowRect, .init(localOutlineBoundsRepaintRectSwift()))
        }

        return WebCore.RenderObject.RepaintRects(overflowRect, .init())
    }

    /// C++ `RenderReplaced::isContentLikelyVisibleInViewport` implementation.
    @cxx
    @implementation
    public func isContentLikelyVisibleInViewport() -> Bool {
        if !isVisibleIgnoringGeometry() {
            return false
        }

        let frameView = view().frameView()
        let visibleRect = WebCore.LayoutRect(frameView.windowToContents(frameView.windowClipRect()))
        let contentRect = computeRectForRepaint(replacedContentRect(), nil)

        // Content rectangle may be empty because it is intrinsically sized and the content has not loaded yet.
        if contentRect.isEmpty() && (stylePreferredSize(true, true).isAuto() || stylePreferredSize(true, false).isAuto()) {
            return visibleRect.contains(contentRect.location())
        }

        return visibleRect.intersects(contentRect)
    }
}
