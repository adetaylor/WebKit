// Copyright (C) 2026 Apple Inc. All rights reserved.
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

/*
 * Copyright (C) 1999 Lars Knoll (knoll@kde.org)
 *           (C) 1999 Antti Koivisto (koivisto@kde.org)
 *           (C) 2005 Allan Sandfeld Jensen (kde@carewolf.com)
 * Copyright (C) 2005-2026 Samuel Weinig (sam@webkit.org)
 * Copyright (C) 2005-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2010-2018 Google Inc. All rights reserved.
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

// RenderElement's part in RenderLayer's tree: where a renderer's layer goes in the layer tree, and the layers of a
// subtree added to, removed from or moved within it. WebCore.RenderElement names this file in SWIFT_PRIVATE_FILEID.

public import WebCore_Private

private func maxStyleDifferenceResult(
    _ lhs: WebCore.Style.DifferenceResult,
    _ rhs: WebCore.Style.DifferenceResult
) -> WebCore.Style.DifferenceResult {
    lhs.rawValue >= rhs.rawValue ? lhs : rhs
}

private func layoutMin(_ lhs: WebCore.LayoutUnit, _ rhs: WebCore.LayoutUnit) -> WebCore.LayoutUnit {
    lhs.rawValue() <= rhs.rawValue() ? lhs : rhs
}

private func layoutMax(_ lhs: WebCore.LayoutUnit, _ rhs: WebCore.LayoutUnit) -> WebCore.LayoutUnit {
    lhs.rawValue() >= rhs.rawValue() ? lhs : rhs
}

private func layoutPointsEqual(_ lhs: WebCore.LayoutPoint, _ rhs: WebCore.LayoutPoint) -> Bool {
    lhs.x().rawValue() == rhs.x().rawValue() && lhs.y().rawValue() == rhs.y().rawValue()
}

private func layoutSizesEqual(_ lhs: WebCore.LayoutSize, _ rhs: WebCore.LayoutSize) -> Bool {
    lhs.width().rawValue() == rhs.width().rawValue() && lhs.height().rawValue() == rhs.height().rawValue()
}

private func layoutRectsEqual(_ lhs: WebCore.LayoutRect, _ rhs: WebCore.LayoutRect) -> Bool {
    layoutPointsEqual(lhs.location(), rhs.location()) && layoutSizesEqual(lhs.size(), rhs.size())
}

// RenderObject's parent(): a RenderElement also sees its layout box's parent().
func parentRendererOfRenderObject(_ renderer: WebCore.RenderObject) -> WebCore.RenderElement? {
    renderer.parent()
}

extension WebCore.RenderElement {
    @inline(always)
    func nextSiblingLayerRespectingTopLayer(_ parentLayer: WebCore.RenderLayer) -> WebCore.RenderLayer? {
        layerNextSibling(parentLayer)
    }

    @inline(always)
    func parentLayerRespectingTopLayer() -> WebCore.RenderLayer? {
        layerParent()
    }

    func moveLayersInSubtree(_ newParent: WebCore.RenderLayer) {
        if hasLayer() {
            if isInTopLayerOrBackdropForSwift() {
                return
            }
            asRenderLayerModelObject()!.layer()!.moveToParentLinks(newParent)
            return
        }

        var child = firstChild()
        while let current = child {
            if let element = current.asRenderElement(), element.mayHaveLayerInSubtree() {
                element.moveLayersInSubtree(newParent)
            }
            child = current.nextSibling()
        }
    }

    // Read by RenderLayerModelObject; the protected C++ member does not import.
    @inline(always)
    var isLayerCreationAllowedForSubtree: Bool {
        layerCreationAllowedForSubtreeForSwift()
    }

    // MARK: Top layer

    @cxx
    @implementation
    public func establishesTopLayerWillChange() {
        if let layer = asRenderLayerModelObject()?.layer() {
            layer.topLayerWillChange()
        }

        // RenderObject's isOutOfFlowPositioned(): the renderer also sees its layout box's.
        let object: WebCore.RenderObject = self
        guard let renderBox = asRenderBox(), object.isOutOfFlowPositioned() else {
            return
        }

        // Remove from the current containing block's out-of-flow list. The renderer will be
        // re-inserted into the correct containing block's list during the next layout.
        WebCore.RenderBoxModelObject.removeOutOfFlowBox(renderBox)
        if let parent = WebCore.RenderObject.containingBlockForPositionType(.Static, renderBox) {
            parent.setChildNeedsLayout()
        }
        renderBox.setNeedsLayout()
    }

    @cxx
    @implementation
    public func establishesTopLayerDidChange() {
        if let layer = asRenderLayerModelObject()?.layer() {
            layer.topLayerDidChange()
        }
    }

    @cxx
    @implementation
    public static func markRendererDirtyAfterTopLayerChange(
        _ renderer: WebCore.RenderElement?,
        _ containingBlockBeforeStyleResolution: WebCore.RenderBoxModelObject?
    ) {
        guard let renderBox = renderer?.asRenderBox(), let renderBoxParent = parentRendererOfRenderObject(renderBox),
            let containingBlockBeforeStyleResolution
        else {
            return
        }
        let newContainingBlock = renderBox.containingBlock()
        assert(newContainingBlock != nil)
        if WebCore.RenderObject.isSameRenderer(containingBlockBeforeStyleResolution, newContainingBlock) {
            return
        }

        // Let's carry out the same set of tasks we would normally do when containing block changes for out-of-flow content in
        // RenderBox::styleWillChange.
        let object: WebCore.RenderObject = renderBox
        if !object.isOutOfFlowPositioned() {
            return
        }

        WebCore.RenderBoxModelObject.removeOutOfFlowBox(renderBox)
        // This is to make sure we insert the box to the correct containing block list during static position computation.
        renderBoxParent.setChildNeedsLayout()
        newContainingBlock!.setChildNeedsLayout()
        renderBox.setNeedsLayout()
    }

    // MARK: Child attachment and tree lifecycle

    /// C++ `RenderElement::dirtyEnclosingLayerSVGChildrenIfNeeded` implementation.
    @cxx
    @implementation
    public func dirtyEnclosingLayerSVGChildrenIfNeeded() {
        assert(isSVGLayerAwareRenderer())
        if !hasLayer() && layerBasedSVGEngineEnabledForElement() {
            if let layer = enclosingLayer(), layer.isSVGLayer() {
                layer.dirtyChildrenInDOMOrderForSVG()
            }
        }
    }

    /// C++ `RenderElement::clearSubtreeLayoutRootIfNeeded` implementation.
    @cxx
    @implementation
    public func clearSubtreeLayoutRootIfNeeded() {
        if renderTreeBeingDestroyed() {
            return
        }

        if !queryLayoutContextFlagHelper(0) {
            return
        }

        // Normally when a renderer is detached from the tree, the appropriate dirty bits get set
        // which ensures that this renderer is no longer the layout root.
        assertionFailure()

        // This indicates a failure to layout the child, which is why
        // the layout root is still set to |this|. Make sure to clear it
        // since we are getting destroyed.
        performLayoutContextActionHelper(0)
    }

    // MARK: Layout invalidation and execution

    // Recomputes the scrollable overflow this box contributes to, without laying out or repainting the box itself.

    /// C++ `RenderElement::setOutOfFlowChildNeedsStaticPositionLayout` implementation.
    @cxx
    @implementation
    public func setOutOfFlowChildNeedsStaticPositionLayout() {
        // FIXME: Currently this dirty bit has a very limited useage but should be expanded to
        // optimize all kinds of out-of-flow cases.
        // It's also assumed that regular, positioned child related bits are already set.
        assert(!isSetNeedsLayoutForbiddenHelper())
        assert(
            outOfFlowChildNeedsLayout() || selfNeedsLayout() || needsSimplifiedNormalFlowLayout()
                || parentRendererOfRenderObject(self) == nil
        )
        willInvalidateLayoutForInspector()
        setOutOfFlowChildNeedsStaticPositionLayoutBitHelper(true)
    }

    /// C++ `RenderElement::layout` implementation.
    @cxx
    @implementation
    public func layout() {
        assert(needsLayout())
        var child = firstChild()
        while let current = child {
            if current.needsLayout() {
                current.asRenderElement()?.layoutVirtual()
            }
            assert(!current.needsLayout())
            child = current.nextSibling()
        }
        clearNeedsLayout()
    }

    private func clearNeedsLayoutForSkippedContentDescendants() {
        var child = firstChild()
        while let current = child {
            if let element = current.asRenderElement() {
                element.clearNeedsLayoutForSkippedContentDescendants()
            }
            current.clearNeedsLayout(.Yes)
            child = current.nextSibling()
        }
    }

    /// C++ `RenderElement::clearNeedsLayoutForSkippedContent` implementation.
    @cxx
    @implementation
    public func clearNeedsLayoutForSkippedContent() {
        clearNeedsLayoutForSkippedContentDescendants()
        clearNeedsLayout(.Yes)
    }

    // MARK: Visibility and viewport callbacks

    /// C++ `RenderElement::mayCauseRepaintInsideViewportBody` implementation.
    @cxx
    @implementation
    public func mayCauseRepaintInsideViewportBody(_ hasViewportRect: Bool, _ viewportRect: WebCore.IntRect) -> Bool {
        let frameView = view().frameView()
        if frameView.isOffscreen() {
            return false
        }

        if !hasNonVisibleOverflow() {
            // FIXME: Computing the overflow rect is expensive if any descendant has
            // its own self-painting layer. As a result, we prefer to abort early in
            // this case and assume it may cause us to repaint inside the viewport.
            if !hasLayer() || asRenderLayerModelObject()?.layer()?.firstChild() != nil {
                return true
            }
        }

        // Compute viewport rect if it was not provided.
        let visibleRect = hasViewportRect ? viewportRect : frameView.windowToContents(frameView.windowClipRect())
        return visibleRect.intersects(WebCore.enclosingIntRect(absoluteClippedOverflowRectForRepaint()))
    }

    /// C++ `RenderElement::isVisibleIgnoringGeometry` implementation.
    @cxx
    @implementation
    public func isVisibleIgnoringGeometry() -> Bool {
        if areActiveDOMObjectsSuspended() {
            return false
        }
        let selfObject: WebCore.RenderObject = self
        if selfObject.usedVisibility() != .Visible {
            return false
        }
        if view().frameView().isOffscreen() {
            return false
        }
        return true
    }

    private func isDocumentElementOrBodyWithPropagatedRootBackground() -> Bool {
        if isDocumentElementRenderer() {
            return true
        }
        if !isBody() {
            return false
        }
        let docElementRenderer = document().documentElement()?.renderer()
        return docElementRenderer?.hasBackground() != true
    }

    /// C++ `RenderElement::isVisibleInDocumentRect` implementation.
    @cxx
    @implementation
    public func isVisibleInDocumentRect(_ documentRect: WebCore.IntRect) -> Bool {
        if !isVisibleIgnoringGeometry() {
            return false
        }

        // Use background rect if we are the root or if we are the body and the background is propagated to the root.
        // FIXME: This is overly conservative as the image may not be a background-image, in which case it will not
        // be propagated to the root. At this point, we unfortunately don't have access to the image anymore so we
        // can no longer check if it is a background image.
        let backgroundIsPaintedByRoot = isDocumentElementOrBodyWithPropagatedRootBackground()
        let backgroundPaintingRect =
            backgroundIsPaintedByRoot ? view().backgroundRect() : absoluteClippedOverflowRectForRepaint()
        if !documentRect.intersects(WebCore.enclosingIntRect(backgroundPaintingRect)) {
            return false
        }
        return true
    }

    /// C++ `RenderElement::isInsideEntirelyHiddenLayer` implementation.
    @cxx
    @implementation
    public func isInsideEntirelyHiddenLayer() -> Bool {
        if isSVGLayerAwareRenderer() && layerBasedSVGEngineEnabledForElement()
            && hasEnclosingHiddenOrResourceContainerForSVG()
        {
            return true
        }
        let selfObject: WebCore.RenderObject = self
        if selfObject.usedVisibility() == .Visible {
            return false
        }
        guard let layer = enclosingLayer() else {
            return false
        }
        return !layer.hasVisibleContent()
    }

    /// C++ `RenderElement::registerForVisibleInViewportCallback` implementation.
    @cxx
    @implementation
    public func registerForVisibleInViewportCallback() {
        if isRegisteredForVisibleInViewportCallbackForSwift() {
            return
        }
        setIsRegisteredForVisibleInViewportCallbackForSwift(true)
        view().registerForVisibleInViewportCallback(self)
    }

    /// C++ `RenderElement::unregisterForVisibleInViewportCallback` implementation.
    @cxx
    @implementation
    public func unregisterForVisibleInViewportCallback() {
        if !isRegisteredForVisibleInViewportCallbackForSwift() {
            return
        }
        setIsRegisteredForVisibleInViewportCallbackForSwift(false)
        view().unregisterForVisibleInViewportCallback(self)
    }

    /// C++ `RenderElement::setVisibleInViewportState` implementation.
    @cxx
    @implementation
    public func setVisibleInViewportState(_ state: WebCore.VisibleInViewportState) {
        if state == visibleInViewportState() {
            return
        }
        setVisibleInViewportStateFieldForSwift(state)
        visibleInViewportStateChangedVirtual()
    }

    /// C++ `RenderElement::visibleInViewportStateChanged` implementation.
    @cxx
    @implementation
    public func visibleInViewportStateChanged() {
        assertionFailure()
    }

    func isVisibleInViewportSwift() -> Bool {
        let frameView = view().frameView()
        let visibleRect = frameView.windowToContents(frameView.windowClipRect())
        return isVisibleInDocumentRect(visibleRect)
    }

    /// C++ `RenderElement::isVisibleInViewport` implementation.
    @cxx
    @implementation
    public func isVisibleInViewport() -> Bool {
        isVisibleInViewportSwift()
    }

    // MARK: Queries, overflow, containment, and SVG repaint

    /// C++ `RenderElement::hasOutlineAnnotation` implementation.
    @cxx
    @implementation
    public func hasOutlineAnnotation() -> Bool {
        guard let element = element() else {
            return false
        }
        return element.isLink()
            && (documentPrintingForElement() || view().frameView().paintBehavior().contains(.AnnotateLinks))
    }

    /// C++ `RenderElement::isBeforeContent` implementation.
    @cxx
    @implementation
    public static func isBeforeContent(_ renderer: WebCore.RenderElement?) -> Bool {
        renderer?.isBeforeContent() ?? false
    }

    /// C++ `RenderElement::isAfterContent` implementation.
    @cxx
    @implementation
    public static func isAfterContent(_ renderer: WebCore.RenderElement?) -> Bool {
        renderer?.isAfterContent() ?? false
    }

    /// C++ `RenderElement::isBeforeOrAfterContent` implementation.
    @cxx
    @implementation
    public static func isBeforeOrAfterContent(_ renderer: WebCore.RenderElement?) -> Bool {
        renderer?.isBeforeOrAfterContent() ?? false
    }

    /// C++ `RenderElement::repaintRendererOrClientsOfReferencedSVGResources` implementation.
    @cxx
    @implementation
    public func repaintRendererOrClientsOfReferencedSVGResources() {
        if !hasEnclosingSVGResourceContainer() {
            repaintOldAndNewPositionsForSVGRenderer()
            return
        }
        // This implicitly checks if LBSE is activated. If not, no 'RenderSVGResourceContainer' objects are present in the render tree.
        repaintAllClientsOfEnclosingSVGResourceContainer()
    }

    /// C++ `RenderElement::repaintClientsOfReferencedSVGResources` implementation.
    @cxx
    @implementation
    public func repaintClientsOfReferencedSVGResources() {
        if !layerBasedSVGEngineEnabledForElement() {
            return
        }
        repaintAllClientsOfEnclosingSVGResourceContainer()
    }

    /// C++ `RenderElement::repaintOldAndNewPositionsForSVGRenderer` implementation.
    @cxx
    @implementation
    public func repaintOldAndNewPositionsForSVGRenderer() {
        let layerForUpdate: WebCore.RenderLayer? = {
            if !layerBasedSVGEngineEnabledForElement() {
                return nil
            }
            // Don't attempt to update anything during layout - the post-layout phase will invoke RenderLayer::updateLayerPosition(), if necessary.
            if queryLayoutContextFlagHelper(3) {
                return nil
            }
            // If no layers are available, always use the renderer based repaint() logic.
            if !hasLayer() {
                return nil
            }
            // Use the cheaper update mechanism for all SVG renderers -- in proper subtrees, that do not need layout themselves.
            if !isSVGLayerAwareRenderer() || needsLayout() {
                return nil
            }
            return asRenderLayerModelObject()?.layer()
        }()

        // LBSE: Instead of repainting the current boundaries, utilize RenderLayer::updateLayerPositionsAfterStyleChange() to repaint
        // the old and the new repaint boundaries, if they differ -- instead of just the new boundaries.
        if let layer = layerForUpdate {
            layer.setSelfAndDescendantsNeedPositionUpdate()
            performLayoutContextActionHelper(1)
            return
        }

        repaint()
    }

    // MARK: Style propagation and destruction

    /// C++ `RenderElement::updateOutlineAutoAncestor` implementation.
    @cxx
    @implementation
    public func updateOutlineAutoAncestor(_ hasOutlineAuto: Bool) {
        if let spanner = multiColumnSpannerIfPlaceholderHelper() {
            WebCore.RenderElement.setHasOutlineAutoAncestorHelper(spanner, hasOutlineAuto)
            spanner.updateOutlineAutoAncestor(hasOutlineAuto)
        }

        var child = firstChild()
        while let current = child {
            if hasOutlineAuto != current.hasOutlineAutoAncestor() {
                WebCore.RenderElement.setHasOutlineAutoAncestorHelper(current, hasOutlineAuto)
                if let element = current.asRenderElement() {
                    if !element.hasOutlineAutoStyleHelper() {
                        element.updateOutlineAutoAncestor(hasOutlineAuto)
                    }
                }
            }
            child = current.nextSibling()
        }
    }

    /// C++ `RenderElement::strokeBoundingBoxInLocalCoordinates` implementation.
    @cxx
    @implementation
    public func strokeBoundingBoxInLocalCoordinates() -> WebCore.FloatRect {
        // Map from SVG user space to the LBSE local coordinate system, anchored at nominalSVGLayoutLocation().
        // FIXME: RenderSVGInline returns the bounding box of its <text>, not that of the <tspan> itself.
        var boundingBox = strokeBoundingBox()
        if !isSVGLayerAwareDescendantRenderer() || !layerBasedSVGEngineEnabledForElement() {
            return boundingBox
        }
        let nominal = svgTextOrLayerNominalLocationHelper()
        boundingBox.moveBy(WebCore.FloatPoint(-nominal.x(), -nominal.y()))
        return boundingBox
    }

    private func computeLeadingCorner() -> WebCore.RenderElement.AnchorPointResult {
        if isSVGRenderer() {
            let corner = localToAbsoluteStrokeBoundingBoxHelper().minXMinYCorner()
            return WebCore.RenderElement.AnchorPointResult(point: corner, insideFixed: false, found: true)
        }

        if !isInline() || isBlockLevelReplacedOrAtomicInline() {
            return localToAbsolutePointWithFixedHelper(self, WebCore.FloatPoint())
        }

        // find the next text/image child, to get a position
        var current: WebCore.RenderObject? = self
        while let o = current {
            let previous = o
            if let child = o.firstChildSlow() {
                current = child
            } else if let sibling = o.nextSibling() {
                current = sibling
            } else {
                var walk: WebCore.RenderObject? = o
                var next: WebCore.RenderObject? = nil
                while next == nil, let parent = walk.flatMap(parentRendererOfRenderObject) {
                    walk = parent
                    next = (parent as WebCore.RenderObject).nextSibling()
                }
                current = next
                if current == nil {
                    break
                }
            }

            guard let target = current else {
                break
            }
            if !target.isInline() || target.isBlockLevelReplacedOrAtomicInline() {
                return localToAbsolutePointWithFixedHelper(target, WebCore.FloatPoint())
            }

            if isNodeEqualToElementHelper(previous) && target.isRenderText() && !textHasLeftmostTextBoxHelper(target) {
                // do nothing - skip unrendered whitespace that is a child or next sibling of the anchor
            } else if target.isRenderText() || target.isBlockLevelReplacedOrAtomicInline() {
                var point = WebCore.FloatPoint()
                if target.isRenderText() {
                    // Use the text's own bounding box rather than the line box top, so that an inline
                    // element sharing a tall line (e.g. with a large image) scrolls to its actual
                    // position. This mirrors getTrailingCorner()'s use of linesBoundingBox().
                    if textHasLeftmostTextBoxHelper(target) {
                        let loc = textLinesBoundingBoxHelper(target).location()
                        point.moveBy(WebCore.FloatPoint(loc.x().toFloat(), loc.y().toFloat()))
                    }
                } else if let box = target.asRenderBox() {
                    let loc = box.location()
                    point.moveBy(WebCore.FloatPoint(loc.x().toFloat(), loc.y().toFloat()))
                }
                if let container = target.container() {
                    return localToAbsolutePointWithFixedHelper(container, point)
                }
                return WebCore.RenderElement.AnchorPointResult(point: point, insideFixed: false, found: true)
            }
        }

        // If the target doesn't have any children or siblings that could be used to calculate the scroll position, we must be
        // at the end of the document. Scroll to the bottom. FIXME: who said anything about scrolling?
        if current == nil, let frameView = document().view() {
            return WebCore.RenderElement.AnchorPointResult(
                point: WebCore.FloatPoint(0, Float(frameView.contentsHeight())),
                insideFixed: false,
                found: true
            )
        }
        return WebCore.RenderElement.AnchorPointResult(point: WebCore.FloatPoint(), insideFixed: false, found: false)
    }

    private func computeTrailingCorner() -> WebCore.RenderElement.AnchorPointResult {
        if isSVGRenderer() {
            let corner = localToAbsoluteStrokeBoundingBoxHelper().maxXMaxYCorner()
            return WebCore.RenderElement.AnchorPointResult(point: corner, insideFixed: false, found: true)
        }

        if !isInline() || isBlockLevelReplacedOrAtomicInline() {
            let size = asRenderBox()?.borderBoxSize() ?? WebCore.LayoutSize()
            return localToAbsolutePointWithFixedHelper(
                self,
                WebCore.FloatPoint(size.width().toFloat(), size.height().toFloat())
            )
        }

        // find the last text/image child, to get a position
        var current: WebCore.RenderObject? = self
        while let o = current {
            if let child = o.lastChildSlow() {
                current = child
            } else if let sibling = o.previousSibling() {
                current = sibling
            } else {
                var walk: WebCore.RenderObject? = o
                var prev: WebCore.RenderObject? = nil
                while prev == nil {
                    guard let parent = walk.flatMap(parentRendererOfRenderObject) else {
                        return WebCore.RenderElement.AnchorPointResult(
                            point: WebCore.FloatPoint(),
                            insideFixed: false,
                            found: false
                        )
                    }
                    walk = parent
                    prev = (parent as WebCore.RenderObject).previousSibling()
                }
                current = prev
            }

            guard let target = current else {
                break
            }
            if target.isRenderText() || target.isBlockLevelReplacedOrAtomicInline() {
                var point = WebCore.FloatPoint()
                if target.isRenderText() {
                    let linesBox = textLinesBoundingBoxHelper(target)
                    let zero = WebCore.LayoutUnit()
                    if linesBox.maxX() == zero && linesBox.maxY() == zero {
                        continue
                    }
                    let corner = linesBox.maxXMaxYCorner()
                    point.moveBy(WebCore.FloatPoint(corner.x().toFloat(), corner.y().toFloat()))
                    if let container = target.container() {
                        return localToAbsolutePointWithFixedHelper(container, point)
                    }
                    return WebCore.RenderElement.AnchorPointResult(point: point, insideFixed: false, found: true)
                }
                // Like the leading corner, map from the box itself, whose location may not be in the coordinate space of its container (e.g. an
                // out-of-flow box positioned relative to an inline box).
                let size = target.asRenderBox()?.borderBoxSize() ?? WebCore.LayoutSize()
                return localToAbsolutePointWithFixedHelper(
                    target,
                    WebCore.FloatPoint(size.width().toFloat(), size.height().toFloat())
                )
            }
        }
        return WebCore.RenderElement.AnchorPointResult(point: WebCore.FloatPoint(), insideFixed: false, found: true)
    }

    /// C++ `RenderElement::absoluteAnchorRectBody` implementation.
    @cxx
    @implementation
    public func absoluteAnchorRectBody() -> WebCore.RenderElement.AnchorRectResult {
        let leadingResult = computeLeadingCorner()
        let trailingResult = computeTrailingCorner()
        let leading = leadingResult.point
        let trailing = trailingResult.point

        var upperLeft = leading
        var lowerRight = trailing

        // Vertical writing modes might mean the leading point is not in the top left
        if !isInline() || isBlockLevelReplacedOrAtomicInline() {
            upperLeft = WebCore.FloatPoint(min(leading.x(), trailing.x()), min(leading.y(), trailing.y()))
            lowerRight = WebCore.FloatPoint(max(leading.x(), trailing.x()), max(leading.y(), trailing.y()))
        }

        let expanded = lowerRight.expandedTo(upperLeft)
        let rect = WebCore.enclosingLayoutRect(
            WebCore.FloatRect(
                upperLeft,
                WebCore.FloatSize(expanded.x() - upperLeft.x(), expanded.y() - upperLeft.y())
            )
        )
        return WebCore.RenderElement.AnchorRectResult(rect: rect, insideFixed: leadingResult.insideFixed)
    }

    /// C++ `RenderElement::referenceBoxRect` implementation.
    @cxx
    @implementation
    public func referenceBoxRect(_ boxType: WebCore.CSSBoxType) -> WebCore.FloatRect {
        // CSS box model code is implemented in RenderBox::referenceBoxRect().
        // For the legacy SVG engine, RenderElement is the only class that's
        // present in the ancestor chain of all SVG renderers. In LBSE the
        // common class is RenderLayerModelObject. Once the legacy SVG engine
        // is removed this function should be moved to RenderLayerModelObject.
        // As this method is used by both SVG engines, we need to place it
        // here in RenderElement, as temporary solution.
        if !isSVGElementOrSVGViewportContainerHelper() {
            return WebCore.FloatRect()
        }

        func alignReferenceBox(_ input: WebCore.FloatRect) -> WebCore.FloatRect {
            // The CSS borderBoxRect() is defined to start at an origin of (0, 0).
            // A possible shift of a CSS box (e.g. due to non-static position + top/left properties)
            // does not effect the borderBoxRect() location. The location information
            // is propagated upon paint time, e.g. via 'paintOffset' when calling RenderObject::paint(),
            // or by altering the RenderLayer TransformationMatrix to include the 'offsetFromAncestor'
            // right in the transformation matrix, when CSS transformations are present (see RenderLayer
            // paintLayerByApplyingTransform() for details).
            //
            // To mimic the expectation for SVG, 'fill-box' must behave the same: if we'd include
            // the 'referenceBox' location in the returned rect, we'd apply the (x, y) location
            // information for the SVG renderer twice. We would shift the 'transform-origin' by (x, y)
            // and at the same time alter the CTM in RenderLayer::paintLayerByApplyingTransform() by
            // including a translation to the enclosing transformed ancestor ('offsetFromAncestor').
            // Avoid that, and move by -nominalSVGLayoutLocation().
            var referenceBox = input
            if isSVGLayerAwareRenderer() && !isRenderSVGRoot() && layerBasedSVGEngineEnabledForElement(),
                let modelObject = asRenderLayerModelObject()
            {
                let loc = modelObject.nominalSVGLayoutLocation()
                referenceBox.moveBy(WebCore.FloatPoint(-loc.x().toFloat(), -loc.y().toFloat()))
            }
            return referenceBox
        }

        switch boxType {
        case .ContentBox, .PaddingBox, .FillBox:
            return alignReferenceBox(objectBoundingBox())
        case .BoxMissing, .BorderBox, .HalfBorderBox, .MarginBox, .StrokeBox:
            return alignReferenceBox(strokeBoundingBox())
        case .ViewBox:
            return alignReferenceBox(WebCore.FloatRect(WebCore.FloatPoint(), determineSVGViewportSizeHelper()))
        @unknown default:
            assertionFailure()
            return WebCore.FloatRect()
        }
    }
}
