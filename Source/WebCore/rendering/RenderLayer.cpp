/*
 * Copyright (C) 2006-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2013-2014 Google Inc. All rights reserved.
 * Copyright (C) 2019 Adobe. All rights reserved.
 * Copyright (c) 2020, 2021, 2022, 2026 Igalia S.L.
 *
 * Portions are Copyright (C) 1998 Netscape Communications Corporation.
 *
 * Other contributors:
 *   Robert O'Callahan <roc+@cs.cmu.edu>
 *   David Baron <dbaron@fas.harvard.edu>
 *   Christian Biesinger <cbiesinger@web.de>
 *   Randall Jesup <rjesup@wgate.com>
 *   Roland Mainz <roland.mainz@informatik.med.uni-giessen.de>
 *   Josh Soref <timeless@mac.com>
 *   Boris Zbarsky <bzbarsky@mit.edu>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with this library; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * Alternatively, the contents of this file may be used under the terms
 * of either the Mozilla Public License Version 1.1, found at
 * http://www.mozilla.org/MPL/ (the "MPL") or the GNU General Public
 * License Version 2.0, found at http://www.fsf.org/copyleft/gpl.html
 * (the "GPL"), in which case the provisions of the MPL or the GPL are
 * applicable instead of those above.  If you wish to allow use of your
 * version of this file only under the terms of one of those two
 * licenses (the MPL or the GPL) and not to allow others to use your
 * version of this file under the LGPL, indicate your decision by
 * deletingthe provisions above and replace them with the notice and
 * other provisions required by the MPL or the GPL, as the case may be.
 * If you do not delete the provisions above, a recipient may use your
 * version of this file under any of the LGPL, the MPL or the GPL.
 */

#include "config.h"
#include "RenderLayer.h"

#include "AccessibilityRegionContext.h"
#include "BitmapImage.h"
#include "CSSFilterRenderer.h"
#include "CSSPropertyNames.h"
#include "Chrome.h"
#include "ContainerNodeInlines.h"
#include "DisplayListRecorderImpl.h"
#include "Document.h"
#include "DocumentMarkerController.h"
#include "Element.h"
#include "ElementInlines.h"
#include "EventHandler.h"
#include "EventRegion.h"
#include "FloatPoint3D.h"
#include "FloatRect.h"
#include "FrameInlines.h"
#include "GraphicsContext.h"
#include "GraphicsContextSwitcher.h"
#include "GraphicsLayer.h"
#include "HTMLCanvasElement.h"
#include "HTMLFormControlElement.h"
#include "HitTestRequest.h"
#include "HitTestResult.h"
#include "ImageDocument.h"
#include "InspectorInstrumentation.h"
#include "LayoutIntegrationLineLayout.h"
#include "LegacyRenderSVGImage.h"
#include "LegacyRenderSVGResourceClipper.h"
#include "LegacyRenderSVGResourceFilter.h"
#include "LocalFrame.h"
#include "LocalFrameView.h"
#include "OverlapTestRequestClient.h"
#include "Page.h"
#include "PlatformMouseEvent.h"
#include "ReferencedSVGResources.h"
#include "RenderBoxInlines.h"
#include "RenderElementInlines.h"
#include "RenderElementStyleInlines.h"
#include "RenderHTMLCanvas.h"
#include "RenderImage.h"
#include "RenderLayerBacking.h"
#include "RenderLayerCompositor.h"
#include "RenderLayerInlines.h"
#include "RenderLayerModelObjectInlines.h"
#include "RenderLayerSVGAdditionsInlines.h"
#include "RenderLayerStyleInlines.h"
#include "RenderLayerScrollableArea.h"
#include "RenderLayerSwiftImports.h"
#include "RenderObjectInlines.h"
#include "RenderReplica.h"
#include "RenderSVGContainer.h"
#include "RenderSVGHiddenContainer.h"
#include "RenderSVGResourceClipper.h"
#include "RenderSVGRoot.h"
#include "RenderSVGViewportContainer.h"
#include "RenderTableCell.h"
#include "RenderTableRow.h"
#include "RenderText.h"
#include "RenderTextControlSingleLine.h"
#include "RenderTreeAsText.h"
#include "RenderTreeMutationDisallowedScope.h"
#include "RenderView.h"
#include "SVGRenderSupport.h"
#include "SVGSVGElement.h"
#include "SVGTransformComputation.h"
#include "ScrollbarUpdateScope.h"
#include "ScrollingCoordinator.h"
#include "Settings.h"
#include "SpatialPortalController.h"
#include "StyleAdjuster.h"
#include "StyleAttributeMutationScope.h"
#include "StyleComputedStyle+SettersInlines.h"
#include "StylePrimitiveNumericTypes+Evaluation.h"
#include "StylePrimitiveNumericTypes+EvaluationMinimum.h"
#include "StyleScaleTransformFunction.h"
#include "StyleTransformResolver.h"
#include "StyleTranslateTransformFunction.h"
#include "Styleable.h"
#include "TransformationMatrix.h"
#include <stdio.h>
#include <wtf/Borrow.h>
#include <wtf/HexNumber.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/CString.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/TextStream.h>

#if ENABLE(AX_CUSTOM_COLOR_MODE)
#include <WebKitAdditions/AXCustomColorBackdropContext.h>
#endif

namespace WebCore {

// Swift keeps a non-escapable view from outliving the painting call while the view is trivially copyable.
static_assert(std::is_trivially_copyable_v<RenderLayer::LayerPaintingInfo>);

struct RenderLayerAttachmentObjects {
    RefPtr<CSSFilterRenderer> m_filter;
    Vector<Ref<Element>> m_internalSVGReferences;
    SingleThreadWeakPtr<RenderElement> renderer;
    Vector<SingleThreadWeakPtr<RenderElement>> svgChildRenderers;

    void removeReferenceFilterClients(RenderLayer* layer)
    {
        for (const auto& filterElement : WTF::borrow(m_internalSVGReferences)) {
            if (CheckedPtr renderer = filterElement->renderer())
                downcast<LegacyRenderSVGResourceContainer>(*renderer).removeClientRenderLayer(*layer);
        }
        m_internalSVGReferences.clear();
    }

    void updateReferenceFilterClients(RenderLayer* layer, const Style::Filter& filter)
    {
        removeReferenceFilterClients(layer);
        for (auto& value : filter) {
            WTF::switchOn(value,
                [&](const Style::FilterReference& filterReference) {
                    RefPtr filterElement = protect(layer->renderer().document())->getElementById(filterReference.cachedFragment);
                    if (!filterElement)
                        return;
                    CheckedPtr renderer = dynamicDowncast<LegacyRenderSVGResourceFilter>(filterElement->renderer());
                    if (!renderer)
                        return;
                    renderer->addClientRenderLayer(*layer);
                    m_internalSVGReferences.append(filterElement.releaseNonNull());
                },
                []<CSSValueID C, typename T>(const FunctionNotation<C, T>&) { }
            );
        }
    }
    WTF_MAKE_TZONE_ALLOCATED_INLINE(RenderLayerAttachmentObjects);
};

class ClipRectsCache {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(ClipRectsCache);
public:
    ClipRectsCache()
    {
#if ASSERT_ENABLED
        for (int i = 0; i < NumCachedClipRectsTypes; ++i) {
            m_clipRectsRoot[i] = nullptr;
        }
#endif

    }

    NODELETE ClipRects* getClipRects(ClipRectsType clipRectsType, bool respectOverflowClip) const
    {
        return m_clipRects[getIndex(clipRectsType, respectOverflowClip)].get();
    }

    void setClipRects(ClipRectsType clipRectsType, bool respectOverflowClip, RefPtr<ClipRects>&& clipRects)
    {
        m_clipRects[getIndex(clipRectsType, respectOverflowClip)] = WTF::move(clipRects);
    }

#if ASSERT_ENABLED
    std::array<const RenderLayer*, NumCachedClipRectsTypes> m_clipRectsRoot;
#endif
private:
    NODELETE unsigned getIndex(ClipRectsType clipRectsType, bool respectOverflowClip) const
    {
        unsigned index = static_cast<unsigned>(clipRectsType);
        if (respectOverflowClip)
            index += static_cast<unsigned>(NumCachedClipRectsTypes);
        ASSERT_WITH_SECURITY_IMPLICATION(index < NumCachedClipRectsTypes * 2);
        return index;
    }

    std::array<RefPtr<ClipRects>, NumCachedClipRectsTypes * 2> m_clipRects;
};

void makeMatrixRenderable(TransformationMatrix& matrix, bool has3DRendering)
{
    if (!has3DRendering)
        matrix.makeAffine();
}

ScrollingScope RenderLayer::nextScrollingScope()
{
    static ScrollingScope currentScope = 0;
    return ++currentScope;
}

LayoutPoint RenderLayer::locationInInlineBoxContainingBlock(const RenderLayerModelObject& container) const
{
    return toLayoutPoint(downcast<RenderBox>(renderer()).offsetFromContainer(container, { }));
}

RenderLayer::RenderLayer(RenderLayerModelObject& renderer)
    : m_isRenderViewLayer(renderer.isRenderView())
    , m_forcedStackingContext(renderer.isRenderMedia())
    , m_isNormalFlowOnly(false)
    , m_isCSSStackingContext(false)
    , m_canBeBackdropRoot(false)
    , m_hasBackdropFilterDescendantsWithoutRoot(false)
    , m_isOpportunisticStackingContext(false)
    , m_zOrderListsDirty(false)
    , m_normalFlowListDirty(true)
    , m_hadNegativeZOrderList(false)
    , m_inResizeMode(false)
    , m_hasSelfPaintingLayerDescendant(false)
    , m_hasSelfPaintingLayerDescendantDirty(false)
    , m_hasViewportConstrainedDescendant(false)
    , m_hasViewportConstrainedDescendantStatusDirty(false)
    , m_usedTransparency(false)
    , m_paintingInsideReflection(false)
    , m_visibleContentStatusDirty(true)
    , m_hasVisibleContent(false)
    , m_visibleDescendantStatusDirty(false)
    , m_hasVisibleDescendant(false)
    , m_isFixedIntersectingViewport(false)
    , m_behavesAsFixed(false)
    , m_3DTransformedDescendantStatusDirty(true)
    , m_has3DTransformedDescendant(false)
    , m_hasCompositingDescendant(false)
    , m_hasCompositedNonContainedDescendants(false)
    , m_hasCompositedScrollingAncestor(false)
    , m_hasFixedContainingBlockAncestor(false)
    , m_hasTransformedAncestor(false)
    , m_has3DTransformedAncestor(false)
    , m_insideSVGForeignObject(false)
    , m_indirectCompositingReason(static_cast<unsigned>(IndirectCompositingReason::None))
    , m_viewportConstrainedNotCompositedReason(NoNotCompositedReason)
    , m_layerListMutationAllowed(true)
    , m_blendMode(static_cast<unsigned>(renderer.style().usedBlendMode()))
    , m_hasNotIsolatedCompositedBlendingDescendants(false)
    , m_hasNotIsolatedBlendingDescendants(false)
    , m_hasNotIsolatedBlendingDescendantsStatusDirty(false)
    , m_renderer(renderer)
{
    if (renderer.isSVGLayerAwareRenderer() && renderer.document().settings().layerBasedSVGEngineEnabled()) [[unlikely]] {
        m_isSVGLayer = true;
        initializeLayerFlagsFromConstructor();
    } else {
        m_isNormalFlowOnly = layerShouldBeNormalFlowOnly(*this);
        CheckedRef style = renderer.style();
        bool cssStacking = !style->usedZIndex().isAuto()
            || renderer.shouldApplyLayoutContainment()
            || renderer.shouldApplyPaintContainment()
            || renderer.requiresRenderingConsolidationForViewTransition()
            || renderer.isRenderViewTransitionCapture()
            || renderer.isViewTransitionRoot()
            || renderer.isViewTransitionContainingBlock()
            || isRenderViewLayer();
        if (cssStacking) {
            m_isCSSStackingContext = true;
            if (!m_forcedStackingContext) {
                m_zOrderListsDirty = true;
                m_layerPositionDirtyBits.add({ LayerPositionUpdates::NeedsPositionUpdate, LayerPositionUpdates::DescendantNeedsPositionUpdate, LayerPositionUpdates::AllDescendantsNeedPositionUpdate });
            }
        }
        if (cssStacking || m_forcedStackingContext)
            m_establishesBlendingIsolationGroup = true;
        if (renderer.settings().cssUnprefixedBackdropFilterEnabled()) {
            m_canBeBackdropRoot = isRenderViewLayer()
                || renderer.isTransparent()
                || renderer.hasBackdropFilter()
#if HAVE(CORE_MATERIAL)
                || renderer.hasAppleVisualEffect()
#endif
                || renderer.hasClipPath()
                || renderer.hasFilter()
                || renderer.hasBlendMode()
                || renderer.hasMask()
                || (renderer.requiresRenderingConsolidationForViewTransition() && !renderer.isDocumentElementRenderer())
                || style->willChange().canBeBackdropRoot();
        }
        m_layerPositionDirtyBits.add(LayerPositionUpdates::NeedsPositionUpdate);
        m_isSelfPaintingLayer = !m_isNormalFlowOnly
            || renderer.isRenderTableRow()
            || renderer.isRenderHTMLCanvas()
            || renderer.isRenderVideo()
            || renderer.isRenderEmbeddedObject()
            || renderer.isRenderIFrame()
            || renderer.isRenderFragmentedFlow()
            || rendererRequiresLayerForScreenCaptureProtection(renderer);
    }

    if (isRenderViewLayer())
        m_boxScrollingScope = m_contentsScrollingScope = nextScrollingScope();

    auto needsVisibleContentStatusUpdate = [&]() {
        if (renderer.firstChild())
            return false;

        // Leave m_visibleContentStatusDirty = true in any case. The associated renderer needs to be inserted into the
        // render tree, before we can determine the visible content status. The visible content status of a SVG renderer
        // depends on its ancestors (all children of RenderSVGHiddenContainer are recursively invisible, no matter what).
        if (m_isSVGLayer)
            return false;

        //  We need the parent to know if we have skipped content or content-visibility root.
        if (renderer.style().isSkippedRootOrSkippedContent() && !renderer.parent())
            return false;
        return true;
    }();

    if (needsVisibleContentStatusUpdate) {
        m_visibleContentStatusDirty = false;
        m_hasVisibleContent = renderer.usedVisibility() == UsedVisibility::Visible;
    }
}

RenderLayer::~RenderLayer()
{
    ++s_destructionCount;

    // The owner told the event handler, removed the reflection, and tore down any backing before it dropped the layer (willBeDropped()).
    RELEASE_ASSERT(!m_reflection);
    RELEASE_ASSERT(!m_backing);

    clearLayerScrollableArea();
    clearLayerClipPath();
    resetFilterAttachments(false);

    // Child layers will be deleted by their corresponding render objects, so
    // we don't need to delete them ourselves.

    removeClipperClientIfNeeded();

    // Layer and all its children should be removed from the tree before destruction.
    RELEASE_ASSERT_WITH_SECURITY_IMPLICATION(renderer().renderTreeBeingDestroyed() || !parent());
    RELEASE_ASSERT_WITH_SECURITY_IMPLICATION(renderer().renderTreeBeingDestroyed() || !firstChild());
}

void RenderLayer::removeClipperClientIfNeeded() const
{
    WTF::switchOn(renderer().style().clipPath(),
        [&](const Style::ReferencePath& clipPath) {
            if (CheckedPtr clipperRenderer = ReferencedSVGResources::referencedClipperRenderer(protect(renderer().treeScopeForSVGReferences()), clipPath))
                clipperRenderer->removeClientFromCache(renderer());
        },
        [](const auto&) { }
    );
}

bool RenderLayer::zIndexMakesOutermostSVGAStackingContext() const
{
    CheckedRef renderer = this->renderer();
    CheckedRef style = renderer->style();
    auto zIndexApplies = [&] {
        if (renderer->isPositioned())
            return true;
        CheckedPtr parent = renderer->parent();
        return parent && parent->style().display().isFlexibleBoxIncludingDeprecatedOrGridFormattingContextBox();
    };
    return Style::Adjuster::shouldTreatAutoZIndexAsZero(style)
        || (!style->specifiedZIndex().isAuto() && zIndexApplies());
}

unsigned RenderLayer::s_layerFreeForbiddenCount;

void RenderLayer::enterLayerFreeForbiddenScope()
{
    ++s_layerFreeForbiddenCount;
}

void RenderLayer::leaveLayerFreeForbiddenScope()
{
    RELEASE_ASSERT(s_layerFreeForbiddenCount);
    --s_layerFreeForbiddenCount;
}

void RenderLayer::appendViewLayersToPositiveList()
{
    if (isRenderViewLayer() && renderer().document().hasTopLayerElement()) {
        const auto topLayerLayers = topLayerRenderLayers(CheckedRef { renderer().view() });
        if (topLayerLayers.size()) {
            if (!m_posZOrderList)
                m_posZOrderList = makeUnique<Vector<InlineWeakPtr<RenderLayer>>>();
            m_posZOrderList->reserveCapacity(m_posZOrderList->size() + topLayerLayers.size());
            for (CheckedPtr topLayer : topLayerLayers)
                m_posZOrderList->append(topLayer.get());
        }
    }

    if (isRenderViewLayer() && renderer().document().hasViewTransitionPseudoElementTree()) {
        if (WeakPtr viewTransitionContainingBlock = renderer().view().viewTransitionContainingBlock(); viewTransitionContainingBlock && viewTransitionContainingBlock->hasLayer()) {
            if (!m_posZOrderList)
                m_posZOrderList = makeUnique<Vector<InlineWeakPtr<RenderLayer>>>();
            m_posZOrderList->append(viewTransitionContainingBlock->layer());
        }
    }
}

void RenderLayer::removeOnlyThisLayer()
{
    if (!parent())
        return;

    detachKeepingChildren();
    renderer().destroyLayer();
}

void RenderLayer::willUpdateLayerPositions()
{
    if (CheckedPtr markers = renderer().document().markersIfExists())
        markers->invalidateRectsForAllMarkers();
}

#define LAYER_POSITIONS_ASSERT_ENABLED ASSERT_ENABLED || ENABLE(CONJECTURE_ASSERT)
#if ASSERT_ENABLED
#if ENABLE(TREE_DEBUGGING)
#define LAYER_POSITIONS_ASSERT(assertion, ...) do { \
    if (!(assertion)) [[unlikely]] \
        showLayerPositionTree(root(), this); \
    ASSERT(assertion, __VA_ARGS__); \
} while (0)
#define LAYER_POSITIONS_ASSERT_IMPLIES(condition, assertion) do { \
    if (condition && !(assertion)) [[unlikely]] \
        showLayerPositionTree(root(), this); \
    ASSERT_IMPLIES(condition, assertion); \
} while (0)
#else
#define LAYER_POSITIONS_ASSERT(assertion, ...) ASSERT(assertion, __VA_ARGS__)
#define LAYER_POSITIONS_ASSERT_IMPLIES(condition, assertion) ASSERT_IMPLIES(condition, assertion)
#endif // ENABLE(TREE_DEBUGGING)
#elif ENABLE(CONJECTURE_ASSERT)
#define LAYER_POSITIONS_ASSERT(assertion, ...) CONJECTURE_ASSERT(assertion, __VAR_ARGS__)
#define LAYER_POSITIONS_ASSERT_IMPLIES(condition, assertion) CONJECTURE_ASSERT_IMPLIES(condition, assertion)
#else
#define LAYER_POSITIONS_ASSERT(assertion, ...) ((void)0)
#define LAYER_POSITIONS_ASSERT_IMPLIES(condition, assertion) ((void)0)
#endif

void RenderLayer::verifyRepaintAfterLayout()
{
    WeakPtr repaintContainer = renderer().containerForRepaint().renderer.get();
    LAYER_POSITIONS_ASSERT(repaintRects() || (isSubtreeVisibilityHiddenOrOpacityZero() || !isSelfPaintingLayer()));
    LAYER_POSITIONS_ASSERT(m_repaintContainer == repaintContainer);
#if LAYER_POSITIONS_ASSERT_ENABLED
    // Cached repaint rects can lag an accelerated animated transform. Skip the repaint-rect verification in that case.
    auto styleable = Styleable::fromRenderer(renderer());
    bool runningAcceleratedTransformAnimation = styleable && styleable->isRunningAcceleratedTransformRelatedAnimation();
    LAYER_POSITIONS_ASSERT_IMPLIES(repaintRects() && !runningAcceleratedTransformAnimation, *repaintRects() == renderer().rectsForRepaintingAfterLayout(repaintContainer.get(), RepaintOutlineBounds::Yes));
    LAYER_POSITIONS_ASSERT_IMPLIES(m_isSVGLayer && !runningAcceleratedTransformAnimation, hasMatchingContainerTransformForRepaintRectsForSVG());
#endif
}

void RenderLayer::assertLayerPosition(bool condition)
{
    // RenderLayer.h states the condition again, for Swift.
#if LAYER_POSITIONS_ASSERT_ENABLED
    static_assert(layerPositionsAssertEnabled());
#else
    static_assert(!layerPositionsAssertEnabled());
#endif
    LAYER_POSITIONS_ASSERT(condition);
    UNUSED_PARAM(condition);
}

void RenderLayer::repaintAfterLayoutIfNecessary(bool checkForRepaint)
{
    // FIXME: Paint offset cache does not work with RenderLayers as there is not a 1-to-1
    // mapping between them and the RenderObjects. It would be neat to enable
    // LayoutState outside the layout() phase and use it here.
    ASSERT(!renderer().view().frameView().layoutContext().isPaintOffsetCacheEnabled());

    WeakPtr repaintContainer = renderer().containerForRepaint().renderer.get();

    auto oldRects = repaintRects();
    {
        CheckedPtr checkedRepaintContainer = repaintContainer;
        setNeedsFullRepaintIfSVGContainerTransformChanged(checkedRepaintContainer.get());
        computeRepaintRects(checkedRepaintContainer.get());
    }
    auto newRects = repaintRects();

    if (checkForRepaint && shouldRepaintAfterLayout() && newRects) {
        auto needsFullRepaint = repaintStatus() == RepaintStatus::NeedsFullRepaint ? RequiresFullRepaint::Yes : RequiresFullRepaint::No;
        auto resolvedOldRects = valueOrDefault(oldRects);
        renderer().repaintAfterLayoutIfNeeded(WTF::move(repaintContainer), needsFullRepaint, resolvedOldRects, *newRects);
    }
}

void RenderLayer::updateTransformFromStyle(TransformationMatrix& transform, const Style::ComputedStyle& style, OptionSet<Style::TransformResolverOption> options) const
{
    // Not in the tree yet (only the RenderView is legitimately parentless): no reference box to resolve against.
    if (!renderer().parent() && !renderer().isRenderView()) {
        ASSERT(!m_anchorScrollAdjustment);
        return;
    }

    // https://drafts.csswg.org/css-anchor-position-1/#default-scroll-shift
    // > After layout has been performed for abspos, it is additionally shifted by
    // > the default scroll shift, as if affected by a transform
    // > ** (before any other transforms). **
    if (m_anchorScrollAdjustment)
        transform.translate(m_anchorScrollAdjustment->width(), m_anchorScrollAdjustment->height());

    auto referenceBoxRect = snapRectToDevicePixelsIfNeeded(renderer().transformReferenceBoxRect(style), renderer());
    renderer().applyTransform(transform, style, referenceBoxRect, options);

    makeMatrixRenderable(transform, canRender3DTransforms());
}

bool RenderLayer::canRender3DTransforms() const
{
    return compositor().canRender3DTransforms();
}

void RenderLayer::updateTransform()
{
    bool hasTransform = isTransformed();
    bool had3DTransform = has3DTransform();
    bool mayHaveStroke = renderer().mayHaveNonScalingStrokeInSubtree();

    if (hasTransform && m_transform && !mayHaveStroke) [[likely]] {
        TransformationMatrix newTransform;
        updateTransformFromStyle(newTransform, CheckedRef { renderer().style() }, Style::TransformResolver::allTransformOperations);
        if (*m_transform != newTransform) {
            *m_transform = newTransform;
            setSelfAndDescendantsNeedPositionUpdate();
        }
        if (had3DTransform != has3DTransform()) {
            dirty3DTransformedDescendantStatusChain();
            setNeedsPostLayoutCompositingUpdateOnAncestors();
        }
        return;
    }

    std::optional<TransformationMatrix> oldTransform;
    if (m_transform)
        oldTransform = *m_transform;
    if (hasTransform != !!m_transform) {
        if (hasTransform)
            m_transform = makeUnique<TransformationMatrix>();
        else
            m_transform = nullptr;

        // Layers with transforms act as clip rects roots, so clear the cached clip rects here.
        if (m_clipRectsCache)
            clearClipRectsIncludingDescendants();
        setSelfAndDescendantsNeedPositionUpdate();
    }

    if (hasTransform) {
        m_transform->makeIdentity();
        updateTransformFromStyle(*m_transform, CheckedRef { renderer().style() }, Style::TransformResolver::allTransformOperations);
    }

    if (had3DTransform != has3DTransform()) {
        dirty3DTransformedDescendantStatusChain();
        // Having a 3D transform affects whether enclosing perspective and preserve-3d layers composite, so trigger an update.
        setNeedsPostLayoutCompositingUpdateOnAncestors();
    }

    if (oldTransform && m_transform && *oldTransform != *m_transform)
        setSelfAndDescendantsNeedPositionUpdate();

    if (mayHaveStroke) {
        auto oldAffine = oldTransform ? oldTransform->toAffineTransform() : AffineTransform();
        auto newAffine = m_transform ? m_transform->toAffineTransform() : AffineTransform();
        renderer().invalidateNonScalingStrokeCachesInSubtreeForSVG(std::optional<AffineTransform>(oldAffine), newAffine);
    }
}

TransformationMatrix RenderLayer::currentTransform(OptionSet<Style::TransformResolverOption> options) const
{
    if (!m_transform)
        return { };

    auto styleable = Styleable::fromRenderer(renderer());
    if ((styleable && styleable->isRunningAcceleratedTransformRelatedAnimation()) || !options.contains(Style::TransformResolverOption::TransformOrigin))
        return animatedStyleTransform(options);

    return *m_transform;
}

TransformationMatrix RenderLayer::currentTransform() const
{
    return currentTransform(Style::TransformResolver::allTransformOperations);
}

void RenderLayer::dirtyHiddenStackingContextAncestorZOrderLists()
{
    for (CheckedPtr context = stackingContext(); context; context = context->stackingContext()) {
        context->dirtyZOrderLists();
        if (context->m_hasVisibleContent)
            break;
    }
}

void RenderLayer::dirtyVisibleContentStatusIncludingAncestors()
{
    dirtyVisibleContentStatus();
    if (isSelfPaintingLayer())
        return;
    for (auto* current = parent(); current; current = current->parent()) {
        if (current->renderer().usedVisibility() != UsedVisibility::Visible)
            current->dirtyVisibleContentStatus();
        if (current->isSelfPaintingLayer())
            break;
    }
}

uint8_t RenderLayer::collectDescendantDependentChildFlags()
{
    uint8_t mask = 0;
    for (CheckedPtr child = firstChild(); child; child = child->nextSibling()) {
        if (child->descendantDependentFlagsAreDirty())
            child->updateDescendantDependentFlags();
        if (child->m_hasVisibleContent || child->m_hasVisibleDescendant)
            mask |= 1;
        if (child->m_isSelfPaintingLayer || child->m_hasSelfPaintingLayerDescendant)
            mask |= 2;
        if (child->hasBlendMode() || (child->m_hasNotIsolatedBlendingDescendants && !child->isolatesBlending()))
            mask |= 4;
        if (child->m_alwaysIncludedInZOrderLists || child->m_hasAlwaysIncludedInZOrderListsDescendants)
            mask |= 8;
        if (child->m_hasViewportConstrainedDescendant || child->isViewportConstrained())
            mask |= 16;
    }
    return mask;
}

bool RenderLayer::applyOutOfFlowScrollOffsetAndScopeForSwift(LayoutPoint& localPoint)
{
    const auto position = renderer().style().position();
    const bool topLayer = renderer().isInTopLayerOrBackdropForSwift();
    CheckedPtr positionedParent = parent();
    while (positionedParent) {
        bool matches = false;
        if (topLayer)
            matches = positionedParent->isRenderViewLayer();
        else if (position == PositionType::Fixed)
            matches = positionedParent->renderer().canContainFixedPositionObjectsForSwift();
        else if (position == PositionType::Absolute)
            matches = positionedParent->renderer().canContainAbsolutelyPositionedObjectsForSwift();
        if (matches)
            break;
        positionedParent = positionedParent->parent();
    }
    if (!positionedParent)
        return false;

    CheckedRef positionedParentRenderer = positionedParent->renderer();
    if (CheckedPtr positionedParentScrollableArea = positionedParent->scrollableAreaForSwift(); positionedParentScrollableArea && positionedParentRenderer->hasNonVisibleOverflow())
        localPoint -= toLayoutSize(LayoutPoint(positionedParentScrollableArea->scrollPosition()));
    if (positionedParentRenderer->isInlineBox())
        localPoint = locationInInlineBoxContainingBlock(positionedParentRenderer);

    ASSERT(positionedParent->contentsScrollingScope().has_value());
    setBoxScrollingScopeForSwift(positionedParent->contentsScrollingScope());
    return true;
}

TransformationMatrix RenderLayer::animatedStyleTransform(TransformResolverOptions options) const
{
    TransformationMatrix transform;
    std::unique_ptr<Style::ComputedStyle> animatedStyle = renderer().animatedStyle();
    updateTransformFromStyle(transform, *animatedStyle, options);
    return transform;
}

auto RenderLayer::allTransformOperations() -> TransformResolverOptions
{
    return Style::TransformResolver::allTransformOperations;
}

auto RenderLayer::individualTransformOperations() -> TransformResolverOptions
{
    return Style::TransformResolver::individualTransformOperations;
}

bool RenderLayer::includesTransformOrigin(TransformResolverOptions options)
{
    return options.contains(Style::TransformResolverOption::TransformOrigin);
}

FloatPoint3D RenderLayer::computeTransformOrigin(const Style::ComputedStyle& style, FloatRect referenceBox)
{
    return Style::TransformResolver::computeTransformOrigin(style, referenceBox);
}

FloatPoint RenderLayer::computePerspectiveOrigin(const Style::ComputedStyle& style, FloatRect referenceBox)
{
    return Style::TransformResolver::computePerspectiveOrigin(style, referenceBox);
}

FloatPoint RenderLayer::evaluatePerspectiveOrigin(const Style::ComputedStyle& style, FloatSize referenceBoxSize)
{
    return Style::evaluate<FloatPoint>(style.perspectiveOrigin(), referenceBoxSize, style.usedZoomForLength());
}

TransformationMatrix RenderLayer::applyingPerspective(TransformationMatrix transform, const Style::ComputedStyle& style, FloatPoint perspectiveOrigin)
{
    Style::TransformResolver { transform, style }.applyPerspective(perspectiveOrigin);
    return transform;
}

float RenderLayer::currentOpacity() const
{
    auto styleable = Styleable::fromRenderer(renderer());
    if (styleable && styleable->isRunningAcceleratedAnimationOfProperty(CSSPropertyID::Opacity)) {
        std::unique_ptr<Style::ComputedStyle> animatedStyle = renderer().animatedStyle();
        return Style::evaluate<float>(animatedStyle->opacity());
    }

    return renderer().opacity();
}

RenderLayer* RenderLayer::enclosingScrollableLayer(IncludeSelfOrNot includeSelf, CrossFrameBoundaries crossFrameBoundaries) const
{
    RenderTreeMutationDisallowedScope renderTreeMutationDisallowedScope;
    return fromOwnerHandle(linkEnclosingScrollableLayer(includeSelf, crossFrameBoundaries));
}

RenderLayer* RenderLayer::parentForTesting() const { return parent(); }
RenderLayer* RenderLayer::previousSiblingForTesting() const { return previousSibling(); }
RenderLayer* RenderLayer::nextSiblingForTesting() const { return nextSibling(); }
RenderLayer* RenderLayer::firstChildForTesting() const { return firstChild(); }
RenderLayer* RenderLayer::lastChildForTesting() const { return lastChild(); }

static RenderLayer* layerAt(RenderLayer::LayerList list, size_t index)
{
    RELEASE_ASSERT(index < list.size());
    return list.at(index);
}

RenderLayer* RenderLayer::negativeZOrderLayerAtForTesting(size_t index) const { return layerAt(negativeZOrderLayers(), index); }
RenderLayer* RenderLayer::normalFlowLayerAtForTesting(size_t index) const { return layerAt(normalFlowLayers(), index); }
RenderLayer* RenderLayer::positiveZOrderLayerAtForTesting(size_t index) const { return layerAt(positiveZOrderLayers(), index); }

void RenderLayer::addChildForTesting(RenderLayer& newChild, RenderLayer* beforeChild) { addChild(newChild, beforeChild); }
void RenderLayer::removeChildForTesting(RenderLayer& oldChild) { removeChild(oldChild); }

static constexpr uint64_t fnvOffsetBasis = 0xcbf29ce484222325ULL;
static constexpr uint64_t fnvPrime = 0x100000001b3ULL;

uint64_t renderLayerAncestorWalkForTesting(std::span<const RenderLayer* const> layers)
{
    uint64_t digest = fnvOffsetBasis;
    for (auto* start : layers) {
        uint64_t depth = 0;
        uint64_t stacking = 0;
        for (auto* layer = start; layer; layer = layer->parent()) {
            ++depth;
            stacking += layer->isStackingContext();
        }
        digest = (digest ^ (depth << 32 | stacking)) * fnvPrime;
    }
    return digest;
}

// The enclosing-layer queries of the paint, hit-test and clip paths, over the layers given, for the tree benchmark. Each layer
// contributes what its stacking context, enclosing stacking context, enclosing overflow clip layer and common ancestor with the
// next layer are, described by the layer's own properties and its place relative to the layer itself and its parent.
uint64_t renderLayerEnclosingWalkForTesting(std::span<RenderLayer* const> layers)
{
    uint64_t digest = fnvOffsetBasis;
    auto describe = [](const RenderLayer* layer, const RenderLayer* result) -> uint64_t {
        if (!result)
            return 0;
        uint64_t flags = 1 | (result->isStackingContext() ? 2 : 0) | (result->isNormalFlowOnly() ? 4 : 0) | (result == layer ? 8 : 0) | (result == layer->parent() ? 16 : 0);
        return static_cast<uint64_t>(static_cast<uint32_t>(result->zIndex())) << 8 | flags;
    };
    for (size_t i = 0; i < layers.size(); ++i) {
        CheckedPtr layer = layers[i];
        CheckedPtr next = layers[(i + 1) % layers.size()];
        uint64_t value = describe(layer.get(), layer->stackingContext());
        value = value * fnvPrime ^ describe(layer.get(), layer->enclosingStackingContext());
        value = value * fnvPrime ^ describe(layer.get(), layer->enclosingOverflowClipLayer(IncludeSelf));
        value = value * fnvPrime ^ describe(layer.get(), layer->commonAncestorWithLayer(*next));
        value = value * fnvPrime ^ (layer->isDescendantOf(*next) ? 1 : 0);
        digest = (digest ^ value) * fnvPrime;
    }
    return digest;
}

// Weak references to layers held on behalf of a benchmark, which cannot name how a layer is weakly referenced.
static Vector<InlineWeakPtr<RenderLayer>>& testingWeakReferences()
{
    static NeverDestroyed<Vector<InlineWeakPtr<RenderLayer>>> references;
    return references;
}

static Vector<size_t>& testingFreeWeakReferenceSlots()
{
    static NeverDestroyed<Vector<size_t>> slots;
    return slots;
}

size_t renderLayerWeakReferenceAcquireForTesting(const Element& element)
{
    CheckedPtr renderer = dynamicDowncast<RenderLayerModelObject>(element.renderer());
    CheckedPtr layer = renderer ? renderer->layer() : nullptr;
    if (!layer)
        return notFound;
    auto& references = testingWeakReferences();
    auto& freeSlots = testingFreeWeakReferenceSlots();
    if (freeSlots.isEmpty()) {
        references.append(layer.get());
        return references.size() - 1;
    }
    size_t slot = freeSlots.takeLast();
    WTF::borrow(references)[slot] = layer.get();
    return slot;
}

bool renderLayerWeakReferenceIsNullForTesting(size_t slot)
{
    return !std::as_const(testingWeakReferences())[slot];
}

void renderLayerWeakReferenceReleaseForTesting(size_t slot)
{
    WTF::borrow(testingWeakReferences())[slot] = nullptr;
    testingFreeWeakReferenceSlots().append(slot);
}

bool renderLayerRecreateForTesting(const Element& element)
{
    CheckedPtr renderer = dynamicDowncast<RenderLayerModelObject>(element.renderer());
    if (!renderer || !renderer->layer())
        return false;
    // As a style change that loses the layer does: its children's layers go to its parent, then the owner drops it.
    CheckedPtr { renderer->layer() }->removeOnlyThisLayer();
    CheckedRef currentStyle = renderer->style();
    renderer->styleDidChange(Style::DifferenceResult::Equal, currentStyle.ptr());
    return renderer->layer();
}

void RenderLayer::resize(const PlatformMouseEvent& evt, const LayoutSize& oldOffset)
{
    // FIXME: This should be possible on generated content but is not right now.
    if (!inResizeMode() || !canResize())
        return;

    // FIXME: This should be possible on all elements but is not right now.
    RefPtr styledElement = dynamicDowncast<StyledElement>(renderer().element());
    if (!styledElement)
        return;

    // FIXME: The only case where renderer->element()->renderer() != renderer is with continuations. Do they matter here?
    // If they do it would still be better to deal with them explicitly.
    CheckedPtr renderer = downcast<RenderBox>(styledElement->renderer());

    Ref document = styledElement->document();
    if (!document->frame()->eventHandler().mousePressed())
        return;

    float zoomFactor = renderer->style().usedZoom();

    auto absolutePoint = protect(document->view())->windowToContents(evt.position());
    auto localPoint = roundedIntPoint(absoluteToContents(LayoutPoint(absolutePoint)));

    LayoutSize newOffset = offsetFromResizeCorner(localPoint);
    newOffset.setWidth(newOffset.width() / zoomFactor);
    newOffset.setHeight(newOffset.height() / zoomFactor);

    LayoutSize currentSize = LayoutSize(renderer->borderBoxWidth() / zoomFactor, renderer->borderBoxHeight() / zoomFactor);

    LayoutSize adjustedOldOffset = LayoutSize(oldOffset.width() / zoomFactor, oldOffset.height() / zoomFactor);
    if (renderer->shouldPlaceVerticalScrollbarOnLeft()) {
        newOffset.setWidth(-newOffset.width());
        adjustedOldOffset.setWidth(-adjustedOldOffset.width());
    }

    LayoutSize difference = (currentSize + newOffset - adjustedOldOffset).expandedTo(minimumSizeForResizing(zoomFactor)) - currentSize;

    StyleAttributeMutationScope mutationScope { styledElement.get() };
    bool isBoxSizingBorder = renderer->style().boxSizing() == BoxSizing::BorderBox;

    auto resize = renderer->style().resize();
    bool canResizeWidth = resize == Style::Resize::Horizontal || resize == Style::Resize::Both
        || (renderer->isHorizontalWritingMode() ? resize == Style::Resize::Inline : resize == Style::Resize::Block);
    if (canResizeWidth && difference.width()) {
        if (is<HTMLFormControlElement>(*styledElement)) {
            // Make implicit margins from the theme explicit (see <http://bugs.webkit.org/show_bug.cgi?id=9547>).
            styledElement->setInlineStyleProperty(CSSPropertyID::MarginLeft, renderer->marginLeft() / zoomFactor, CSSUnitType::Px);
            styledElement->setInlineStyleProperty(CSSPropertyID::MarginRight, renderer->marginRight() / zoomFactor, CSSUnitType::Px);
        }
        LayoutUnit baseWidth = renderer->borderBoxWidth() - (isBoxSizingBorder ? 0_lu : renderer->horizontalBorderAndPaddingExtent());
        baseWidth = baseWidth / zoomFactor;
        styledElement->setInlineStyleProperty(CSSPropertyID::Width, roundToInt(baseWidth + difference.width()), CSSUnitType::Px);

        mutationScope.enqueueMutationRecord();
    }

    bool canResizeHeight = resize == Style::Resize::Vertical || resize == Style::Resize::Both
        || (renderer->isHorizontalWritingMode() ? resize == Style::Resize::Block : resize == Style::Resize::Inline);
    if (canResizeHeight && difference.height()) {
        if (is<HTMLFormControlElement>(*styledElement)) {
            // Make implicit margins from the theme explicit (see <http://bugs.webkit.org/show_bug.cgi?id=9547>).
            styledElement->setInlineStyleProperty(CSSPropertyID::MarginTop, renderer->marginTop() / zoomFactor, CSSUnitType::Px);
            styledElement->setInlineStyleProperty(CSSPropertyID::MarginBottom, renderer->marginBottom() / zoomFactor, CSSUnitType::Px);
        }
        LayoutUnit baseHeight = renderer->borderBoxHeight() - (isBoxSizingBorder ? 0_lu : renderer->verticalBorderAndPaddingExtent());
        baseHeight = baseHeight / zoomFactor;
        styledElement->setInlineStyleProperty(CSSPropertyID::Height, roundToInt(baseHeight + difference.height()), CSSUnitType::Px);

        mutationScope.enqueueMutationRecord();
    }

    document->updateLayout();

    // FIXME (Radar 4118564): We should also autoscroll the window as necessary to keep the point under the cursor in view.
}

String RenderLayer::debugDescription() const
{
    String compositedDescription;
    if (isComposited()) {
        TextStream stream;
        stream << " " << *CheckedPtr { backing() };
        compositedDescription = stream.release();
    }

    return makeString("RenderLayer 0x"_s, hex(reinterpret_cast<uintptr_t>(this), Lowercase),
        ' ', size().width(), 'x', size().height(),
        transform() ? " has transform"_s : ""_s,
        hasFilter() ? " has filter"_s : ""_s,
        hasBackdropFilter() ? " has backdrop filter"_s : ""_s,
#if HAVE(CORE_MATERIAL)
        hasAppleVisualEffect() ? " has apple visual effect"_s : ""_s,
#endif
        hasBlendMode() ? " has blend mode"_s : ""_s,
        isolatesBlending() ? " isolates blending"_s : ""_s,
        compositedDescription);
}

std::optional<ScrollbarUpdateScope> RenderLayer::updateScrollInfoAfterLayout()
{
    auto* box = dynamicDowncast<RenderBox>(renderer());
    bool needsScrollableArea = box && box->requiresLayerWithScrollableArea();
    if (needsScrollableArea != !!m_scrollableArea) [[unlikely]]
        updateLayerScrollableArea();
    if (m_scrollableArea)
        return protect(m_scrollableArea)->updateScrollInfoAfterLayout();
    return { };
}

void RenderLayer::paint(GraphicsContext& context, const LayoutRect& damageRect, const LayoutSize& subpixelOffset, OptionSet<PaintBehavior> paintBehavior, RenderObject* subtreePaintRoot, OptionSet<PaintLayerFlag> paintFlags, SecurityOriginPaintPolicy paintPolicy, RegionContext* regionContext)
{
    LayerFreeForbiddenScope layerFreeForbiddenScope;
    OverlapTestRequestMap overlapTestRequests;

    LayerPaintingInfoObjects paintingInfoObjects { subtreePaintRoot, regionContext, &overlapTestRequests };
    LayerPaintingInfo paintingInfo(this, enclosingIntRect(damageRect), paintBehavior, subpixelOffset, paintingInfoObjects, paintPolicy == SecurityOriginPaintPolicy::AccessibleOriginOnly);
    if (is<EventRegionContext>(regionContext))
        paintFlags.add(RenderLayer::PaintLayerFlag::CollectingEventRegion);
    paintLayer(LentGraphicsContext { context }, paintingInfo, paintFlags);

    for (auto& widget : overlapTestRequests.keys())
        widget->setOverlapTestResult(false);
}

static inline DisplayList::RecorderImpl* canvasDrawableRecorder(const RenderLayer& layer, GraphicsContext& context, const RenderLayer* rootLayer)
{
    if (!layer.renderer().isCanvasDrawable())
        return nullptr;

    CheckedPtr canvasRenderer = layer.renderer().drawableCanvas();
    if (!canvasRenderer)
        return nullptr;

    auto elementRelativeBounds = enclosingIntRect(LayoutRect { LayoutPoint { layer.offsetFromAncestor(rootLayer) }, layer.renderer().absoluteBoundingBoxRect().size() });
    return canvasRenderer->canvasDrawableRecorder(layer.renderer(), context, elementRelativeBounds);
}

bool RenderLayer::paintLayerIntoCanvasDrawableRecorder(NOESCAPE LentGraphicsContext context, const LayerPaintingInfo& paintingInfo, PaintLayerFlags paintFlags)
{
    CheckedPtr rootLayer = paintingInfo.rootLayer();
    RefPtr recorder = canvasDrawableRecorder(*this, *context, rootLayer.get());
    if (!recorder)
        return false;
    paintLayerWithEffects(LentGraphicsContext { *recorder }, paintingInfo, paintFlags);
    return true;
}

void RenderLayer::performOverlapTests(const LayerPaintingInfo& paintingInfo) const
{
    if (!paintingInfo.overlapTestRequests() || paintingInfo.overlapTestRequests()->isEmpty())
        return;

    CheckedPtr rootLayer = paintingInfo.rootLayer();
    LayoutRect boundingBox = this->boundingBox(rootLayer.get(), offsetFromAncestor(rootLayer.get()));
    paintingInfo.overlapTestRequests()->removeIf([&](auto& request) {
        if (!boundingBox.intersects(request.value))
            return false;

        request.key->setOverlapTestResult(true);
        return true;
    });
}

bool RenderLayer::documentScrollsOnMainThreadOrIsZooming() const
{
    bool isZooming = !page().chrome().client().hasStablePageScaleFactor();
    if (isZooming)
        return true;
    CheckedRef frameView = renderer().view().frameView();
#if ENABLE(ASYNC_SCROLLING)
    if (RefPtr scrollingCoordinator = protect(page())->scrollingCoordinator())
        return scrollingCoordinator->shouldUpdateScrollLayerPositionSynchronously(frameView);
#endif
    if (frameView->isScrollableOrRubberbandable())
        return true;
    return false;
}

void RenderLayer::clearLayerClipPath()
{
    if (CheckedPtr svgClipper = renderer().legacySVGClipperResourceFromStyle())
        svgClipper->removeClientFromCache(renderer());
}

#if !ASSERT_ENABLED && !ASAN_ENABLED && PLATFORM(MAC) && CPU(ARM64)
static_assert(sizeof(RenderLayer) == 304);
#endif

FloatSize RenderLayer::filterContextScaleAndPreferredModes(NOESCAPE LentGraphicsContext context, uint8_t& modesOut) const
{
    modesOut = protect(page())->preferredFilterRenderingModes(*context).toRaw();
    return (*context).scaleFactor();
}

FloatSize RenderLayer::computeAccumulatedSVGAncestorTransformScale() const
{
    return SVGTransformComputation(renderer()).computeAccumulatedSVGAncestorTransformScale();
}

RenderLayerAttachmentObjects& RenderLayer::ensureAttachmentObjects()
{
    if (!m_attachmentObjects)
        m_attachmentObjects = makeUnique<RenderLayerAttachmentObjects>();
    return *m_attachmentObjects;
}

void RenderLayer::setEnclosingSVGContainerRenderer(RenderElement* renderer)
{
    if (renderer || m_attachmentObjects)
        ensureAttachmentObjects().renderer = renderer;
}

RenderElement* RenderLayer::enclosingSVGContainerRenderer() const
{
    return m_isSVGLayer && m_attachmentObjects ? m_attachmentObjects->renderer.get() : nullptr;
}

void RenderLayer::clearSVGChildRenderers()
{
    if (m_attachmentObjects)
        m_attachmentObjects->svgChildRenderers.shrink(0);
}

void RenderLayer::appendSVGChildRenderer(RenderElement& renderer)
{
    ensureAttachmentObjects().svgChildRenderers.append(renderer);
}

RenderElement* RenderLayer::svgChildRendererAt(size_t index) const
{
    return m_attachmentObjects && index < m_attachmentObjects->svgChildRenderers.size() ? m_attachmentObjects->svgChildRenderers[index].get() : nullptr;
}

RenderLayer::OptionalBool RenderLayer::ensureFilterContextSwitcher(NOESCAPE LentGraphicsContext context, FloatRect sourceImageRect, [[maybe_unused]] bool usesSVGUserSpace)
{
    if (!m_attachmentObjects || !m_attachmentObjects->m_filter)
        return std::nullopt;
    auto colorSpace = ColorSpace::SRGB();
#if !USE(CAIRO)
    if (usesSVGUserSpace)
        colorSpace = ColorSpace::LinearSRGB();
#endif
    Ref filter = *m_attachmentObjects->m_filter;
    m_filterContextSwitcher = GraphicsContextSwitcher::create(*context, sourceImageRect, colorSpace, { WTF::move(filter) });
    if (!m_filterContextSwitcher)
        return std::nullopt;
    return m_filterContextSwitcher->hasSourceImage();
}

RenderLayer::OptionalBool RenderLayer::beginAndPaintFilterSwitcher(NOESCAPE LentGraphicsContext destinationContext, LayoutRect repaintRect, ClipRect backgroundRect, NOESCAPE LayerPaintingInfo paintingInfo, NOESCAPE LayerPaintingInfo localPaintingInfo, PaintLayerFlags localPaintFlags, OptionalPaintOrderItemRange svgPaintOrderItemRange, LayerFragments& layerFragments, PaintBehaviors paintBehavior, LayoutSize offsetFromRoot, LayoutSize columnAwareOffsetFromRoot, LayoutSize svgFilterOffset, bool shouldPaintContent, RenderObject* subtreePaintRootForRenderer)
{
    RELEASE_ASSERT(m_filterContextSwitcher);
    auto& switcher = *m_filterContextSwitcher;
    Function<void(GraphicsContext&)> applyAdditionalDestinationClip;
    if (backgroundRect.affectedByRadius()) {
        applyAdditionalDestinationClip = [protectedThis = CheckedRef { *this }, &paintingInfo](GraphicsContext& context) {
            protectedThis->applyAncestorClippingForBorderRadius(LentGraphicsContext { context }, paintingInfo, paintingInfo.paintBehavior, DoNotIncludeSelfForBorderRadius);
        };
    }
    switcher.beginClipAndDrawSourceImage(*destinationContext, repaintRect, backgroundRect.rect(), applyAdditionalDestinationClip);
    GraphicsContext* filterContext = switcher.drawingContext(*destinationContext);
    if (!filterContext)
        return std::nullopt;
    return paintLayerContentsWithinFilters(destinationContext, LentGraphicsContext { *filterContext }, true, paintingInfo, localPaintingInfo, localPaintFlags, svgPaintOrderItemRange, LayerFragmentsView { &layerFragments }, paintBehavior, offsetFromRoot, columnAwareOffsetFromRoot, svgFilterOffset, shouldPaintContent, subtreePaintRootForRenderer);
}

void RenderLayer::endFilterSwitcherDraw(NOESCAPE LentGraphicsContext destinationContext, [[maybe_unused]] bool useLinearSRGB, bool keepSwitcher)
{
    RELEASE_ASSERT(m_filterContextSwitcher);
    auto colorSpace = ColorSpace::SRGB();
#if !USE(CAIRO)
    if (useLinearSRGB)
        colorSpace = ColorSpace::LinearSRGB();
#endif
    m_filterContextSwitcher->endClipAndDrawSourceImage(*destinationContext, colorSpace);
    if (!keepSwitcher)
        m_filterContextSwitcher = nullptr;
}

void RenderLayer::paintLayerContentsWithClipPathScope(NOESCAPE LentGraphicsContext context, NOESCAPE LayerPaintingInfo paintingInfo, PaintLayerFlags paintFlags, PaintLayerFlags localPaintFlags, OptionalPaintOrderItemRange svgPaintOrderItemRange, LayoutSize offsetFromRoot, LayoutSize columnAwareOffsetFromRoot, LayoutRect clippedContentBounds, bool shouldPaintContent, bool needToAdjustSubpixelQuantization, bool didQuantizeFonts)
{
    CheckedPtr regionContext = paintingInfo.regionContext();
    Paint::ClipPathScope clipPathScope(*context, regionContext.get(), renderer(), columnAwareOffsetFromRoot, paintingInfo.subpixelOffset, clippedContentBounds, localPaintFlags.contains(PaintLayerFlag::CollectingEventRegion), Paint::ClipPathScope::CoordinateMode::LayerPaint);
    LayerFragments layerFragments;
    paintLayerContentsWithinClipPath(context, paintingInfo, paintFlags, localPaintFlags, svgPaintOrderItemRange, LayerFragmentsView { &layerFragments }, offsetFromRoot, columnAwareOffsetFromRoot, clipPathScope.needsMaskClipping(), shouldPaintContent, needToAdjustSubpixelQuantization, didQuantizeFonts);
}

void RenderLayer::paintSVGNonLayerWithClipPath(NOESCAPE LentGraphicsContext context, RenderLayerModelObject& svgChild, LayoutPoint selfPaintOffset, LayoutPoint adjustedPaintOffset, LayoutSize offsetFromRoot, NOESCAPE LayerPaintingInfo paintingInfo, PaintLayerFlags paintFlags, PaintBehaviors paintBehavior, RenderObject* subtreePaintRoot, RenderLayer& hostLayer, StateSavedByCaller stateSavedByCaller, uint8_t callKind, uint32_t itemIndex, LayoutSize accumulatedAncestorOffset, LayerFragments layerFragments, LayoutPoint containerBaseOffset, bool isSVGRoot, bool sharedClipApplied)
{
    CheckedPtr regionContext = paintingInfo.regionContext();
    Paint::ClipPathScope clipPathScope(*context, regionContext.get(), svgChild, offsetFromRoot, { }, { }, paintFlags.contains(PaintLayerFlag::CollectingEventRegion), Paint::ClipPathScope::CoordinateMode::NonLayerPaint, stateSavedByCaller);
    finishSVGNonLayerPaintInClipPathScope(context, svgChild, selfPaintOffset, adjustedPaintOffset, offsetFromRoot, paintingInfo, paintFlags, paintBehavior, subtreePaintRoot, hostLayer, stateSavedByCaller, clipPathScope.needsMaskClipping(), callKind, itemIndex, accumulatedAncestorOffset, LayerFragmentsView { &layerFragments }, containerBaseOffset, isSVGRoot, sharedClipApplied);
}

void RenderLayer::collectFragments(LayerFragments& fragments, const RenderLayer* rootLayer, const LayoutRect& dirtyRect, PaginationInclusionMode inclusionMode,
    ClipRectsType clipRectsType, OptionSet<ClipRectsOption> clipRectOptions, const LayoutSize& offsetFromRoot,
    std::optional<LayoutRect> layerBoundingBox, ShouldApplyRootOffsetToFragments applyRootOffsetToFragments)
{
    collectFragmentsForSwift(LayerFragmentsView { &fragments }, rootLayer, dirtyRect, inclusionMode, clipRectsType, clipRectOptions, offsetFromRoot, layerBoundingBox, applyRootOffsetToFragments);
}

static void paintRendererContent(RenderLayerModelObject& renderer, PaintInfo& paintInfo, const LayoutPoint& paintOffset)
{
    if (renderer.isInlineBox()) {
        // An inline box has no box of its own to paint. Its fragments are part of the containing block's inline content.
        CheckedRef inlineBox = downcast<RenderBoxModelObject>(renderer);
        if (CheckedPtr lineLayout = LayoutIntegration::LineLayout::containing(inlineBox.get()))
            lineLayout->paint(paintInfo, paintOffset, inlineBox.ptr());
        return;
    }

    renderer.paint(paintInfo, paintOffset);
}

void RenderLayer::paintContentForRenderer(NOESCAPE LentGraphicsContext context, NOESCAPE LayerPaintingInfo paintingInfo, LayoutRect paintRect, PaintPhase phase, PaintBehaviors paintBehavior, RenderObject* subtreePaintRoot, const RenderLayerModelObject& paintContainer, LayoutPoint paintOffset, bool isForegroundPhase)
{
    OverlapTestRequestMap* overlapTestRequests = phase == PaintPhase::Foreground ? paintingInfo.overlapTestRequests() : nullptr;
    PaintInfo paintInfo(*context, paintRect, phase, paintBehavior, subtreePaintRoot, nullptr, overlapTestRequests, &paintContainer, this, isForegroundPhase && paintingInfo.requireSecurityOriginAccessForWidgets);
    paintRendererContent(renderer(), paintInfo, paintOffset);
}

void RenderLayer::paintRegionContentForRenderer(NOESCAPE LentGraphicsContext context, NOESCAPE LayerPaintingInfo paintingInfo, LayoutRect paintRect, PaintPhase phase, PaintBehaviors paintBehavior, LayoutPoint paintOffset)
{
    PaintInfo paintInfo(*context, paintRect, phase, paintBehavior);
    paintInfo.setRegionContext(paintingInfo.regionContext());
    paintRendererContent(renderer(), paintInfo, paintOffset);
}

void RenderLayer::paintSVGNonLayerRenderer(RenderElement& child, NOESCAPE LentGraphicsContext context, LayoutRect paintRect, PaintPhase phase, PaintBehaviors paintBehavior, RenderObject* subtreePaintRoot, const RenderLayerModelObject& paintContainer, bool requireSecurityOriginAccessForWidgets, StateSavedByCaller stateSavedByCaller, LayoutPoint paintOffset, bool alsoPaintOutline)
{
    PaintInfo paintInfo(*context, paintRect, phase, paintBehavior, subtreePaintRoot, nullptr, nullptr, &paintContainer, this, requireSecurityOriginAccessForWidgets);
    paintInfo.stateSavedByCaller = stateSavedByCaller;
    child.paint(paintInfo, paintOffset);
    if (alsoPaintOutline) {
        PaintInfo outlinePaintInfo = paintInfo;
        outlinePaintInfo.phase = PaintPhase::Outline;
        child.paint(outlinePaintInfo, paintOffset);
    }
}

void RenderLayer::paintSVGNonLayerChildFragment(RenderElement& child, NOESCAPE LentGraphicsContext context, NOESCAPE LayerPaintingInfo paintingInfo, LayoutRect paintRect, PaintPhase phase, PaintBehaviors paintBehavior, RenderObject* subtreePaintRoot, const RenderLayerModelObject& paintContainer, LayoutPoint paintOffset, bool collectingEventRegion)
{
    OverlapTestRequestMap* overlapTestRequests = phase == PaintPhase::Foreground ? paintingInfo.overlapTestRequests() : nullptr;
    PaintInfo paintInfo(*context, paintRect, phase, paintBehavior, subtreePaintRoot, nullptr, overlapTestRequests, &paintContainer, this, paintingInfo.requireSecurityOriginAccessForWidgets);
    if (collectingEventRegion)
        paintInfo.setRegionContext(paintingInfo.regionContext());
    paintInfo.updateSubtreePaintRootForChildren(&renderer());
    child.paint(paintInfo, paintOffset);
}

bool RenderLayer::isCollectingAXCustomColorBackdrops(const LayerPaintingInfo& paintingInfo) const
{
#if ENABLE(AX_CUSTOM_COLOR_MODE)
    return is<AXCustomColorBackdropContext>(paintingInfo.regionContext());
#else
    UNUSED_PARAM(paintingInfo);
    return false;
#endif
}

void RenderLayer::collectAXCustomColorBackdropsForFragments(const LayerFragments& layerFragments, NOESCAPE LentGraphicsContext context, const LayerPaintingInfo& localPaintingInfo, OptionSet<PaintBehavior> paintBehavior)
{
#if ENABLE(AX_CUSTOM_COLOR_MODE)
    ASSERT(is<AXCustomColorBackdropContext>(localPaintingInfo.regionContext()));

    for (auto phase : { PaintPhase::AXCustomColorCollectBackgrounds, PaintPhase::AXCustomColorComputeBackdrops }) {
        for (const auto& fragment : layerFragments) {
            if (!fragment.shouldPaintContent || fragment.dirtyForegroundRect().isEmpty())
                continue;

            PaintInfo paintInfo(*context, fragment.dirtyForegroundRect().rect(), phase, paintBehavior);
            paintInfo.setRegionContext(localPaintingInfo.regionContext());
            paintInfo.regionContext()->pushClip(enclosingIntRect(fragment.dirtyBackgroundRect().rect()));

            renderer().paint(paintInfo, paintOffsetForRenderer(fragment, localPaintingInfo));
            paintInfo.regionContext()->popClip();
        }
    }
#else
    UNUSED_PARAM(layerFragments);
    UNUSED_PARAM(context);
    UNUSED_PARAM(localPaintingInfo);
    UNUSED_PARAM(paintBehavior);
#endif
}

bool RenderLayer::hitTest(const HitTestRequest& request, HitTestResult& result)
{
    return hitTest(request, result.hitTestLocation(), result);
}

bool RenderLayer::hitTest(const HitTestRequest& request, const HitTestLocation& hitTestLocation, HitTestResult& result)
{
    ASSERT(isSelfPaintingLayer() || hasSelfPaintingLayerDescendant());
    ASSERT(!renderer().view().needsLayout());
    ASSERT(!isRenderFragmentedFlow());
    LayerFreeForbiddenScope layerFreeForbiddenScope;
    return hitTestForSwift(request, hitTestLocation, HitTestResultView { result });
}

#if ENABLE(SPATIAL_PORTAL)
bool RenderLayer::isHostedInSpatialPortalScene() const
{
    return m_backing && m_backing->hostingSpatialPortalController();
}

std::optional<TransformationMatrix> RenderLayer::hostedPortalContentProjection(const RenderLayer& space) const
{
    CheckedPtr controller = m_backing ? m_backing->hostingSpatialPortalController() : nullptr;
    auto* portalLayer = parent();
    if (!controller || !portalLayer)
        return std::nullopt;

    auto portalOffset = offsetFromAncestor(&space) - offsetFromAncestor(portalLayer);
    TransformationMatrix projection;
    projection.translate(portalOffset.width(), portalOffset.height());

    RefPtr element = renderer().element();
    if (auto anchoredProjection = element ? controller->anchoredPromotedChildProjection(element->nodeIdentifier()) : std::nullopt) {
        projection.multiply(*anchoredProjection);
        auto offsetInPortal = offsetFromAncestor(portalLayer);
        projection.translate(-offsetInPortal.width(), -offsetInPortal.height());
    } else
        projection.multiply(controller->hostedContentProjection());

    projection.translate(-portalOffset.width(), -portalOffset.height());
    return projection;
}
#endif

Element* RenderLayer::enclosingElement() const
{
    for (RenderElement* r = &renderer(); r; r = r->parent()) {
        if (Element* e = r->element())
            return e;
    }
    return nullptr;
}

Vector<RenderLayer*> RenderLayer::topLayerRenderLayers(const RenderView& renderView)
{
    Vector<RenderLayer*> layers;
    for (auto& element : renderView.document().topLayerElements()) {
        CheckedPtr renderer = element->renderer();
        if (!renderer)
            continue;

        auto backdropRenderer = renderer->pseudoElementRenderer(PseudoElementType::Backdrop);
        if (backdropRenderer && backdropRenderer->hasLayer() && backdropRenderer->layer()->parent())
            layers.append(backdropRenderer->layer());

        if (renderer->hasLayer()) {
            CheckedRef modelObject = downcast<RenderLayerModelObject>(*renderer);
            if (modelObject->layer()->parent())
                layers.append(modelObject->layer());
        }
    }
    return layers;
}

static RefPtr<Element> flattenedParent(Element* element)
{
    if (!element)
        return nullptr;
    RefPtr parent = element->parentElementInComposedTree();
    while (parent) {
        if (!parent->isConnected() || parent->computedStyle()->display() != Style::DisplayType::Contents)
            break;
        parent = parent->parentElementInComposedTree();
    }
    return parent;
}

bool RenderLayer::ancestorLayerIsDOMParent(const RenderLayer* ancestor) const
{
    if (!ancestor)
        return false;
    RefPtr element = renderer().element();
    auto parent = flattenedParent(element.get());
    if (parent && ancestor->renderer().element() == parent)
        return true;
    if (renderer().style().pseudoElementType()) {
        auto parentPseudoId = parentPseudoElement(*renderer().style().pseudoElementType());
        return parentPseudoId && *parentPseudoId == ancestor->renderer().style().pseudoElementType();
    }
    return false;
}

bool RenderLayer::hitTestContentForRenderer(const HitTestRequest& request, HitTestResult& result, const HitTestLocation& hitTestLocation, const LayoutPoint& accumulatedOffset, HitTestFilter hitTestFilter) const
{
    if (!renderer().isInlineBox())
        return renderer().hitTest(request, result, hitTestLocation, accumulatedOffset, hitTestFilter);

    // An inline box has no box of its own to hit test. Its fragments are part of the containing block's inline content.
    CheckedRef inlineBox = downcast<RenderBoxModelObject>(renderer());
    CheckedPtr lineLayout = LayoutIntegration::LineLayout::containing(inlineBox.get());
    if (!lineLayout)
        return false;

    auto hitTestForAction = [&](HitTestAction hitTestAction) {
        return lineLayout->hitTest(request, result, hitTestLocation, accumulatedOffset, hitTestAction, inlineBox.ptr());
    };

    // See RenderObject::hitTest for the phase order.
    if (hitTestFilter != HitTestFilter::Self) {
        if (hitTestForAction(HitTestAction::Foreground) || hitTestForAction(HitTestAction::Float) || hitTestForAction(HitTestAction::ChildBlockBackgrounds))
            return true;
    }

    if (hitTestFilter != HitTestFilter::Descendants)
        return hitTestForAction(HitTestAction::BlockBackground);

    return false;
}

void RenderLayer::verifyClipRects()
{
#ifdef CHECK_CACHED_CLIP_RECTS
    if (!m_clipRectsCache)
        return;

    for (int i = 0; i < NumCachedClipRectsTypes; ++i) {
        if (!m_clipRectsCache->m_clipRectsRoot[i])
            continue;

        ClipRectsContext clipRectsContext(m_clipRectsCache->m_clipRectsRoot[i], (ClipRectsType)i, { });
        verifyClipRect(clipRectsContext);

        clipRectsContext.options.add(ClipRectsOption::RespectOverflowClip);
        verifyClipRect(clipRectsContext);
    }
#endif
}

void RenderLayer::verifyClipRect(const ClipRectsContext& clipRectsContext)
{
#ifdef CHECK_CACHED_CLIP_RECTS
    ASSERT(m_clipRectsCache);
    if (auto* clipRects = m_clipRectsCache->getClipRects(clipRectsContext.clipRectsType, clipRectsContext.respectOverflowClip())) {

        // This code is useful to check cached clip rects, but is too expensive to leave enabled in debug builds by default.
        ClipRectsContext tempContext(clipRectsContext);
        tempContext.options.add(ClipRectsOption::Temporary);
        Ref<ClipRects> tempClipRects = ClipRects::create();
        calculateClipRects(tempContext.rootLayer, tempContext.clipRectsType, tempContext.options, tempClipRects);
        ASSERT(tempClipRects.get() == *clipRects);
    }
#else
    UNUSED_PARAM(clipRectsContext);
#endif
}

LayoutRect RenderLayer::tableRowBoundingBox() const
{
    LayoutRect result;
    if (CheckedPtr tableRow = dynamicDowncast<RenderTableRow>(renderer())) {
        // Our bounding box is just the union of all of our cells' border/overflow rects.
        for (CheckedPtr cell = tableRow->firstCell(); cell; cell = cell->nextCell()) {
            LayoutRect bbox = cell->borderBoxRect();
            result.unite(bbox);
            LayoutRect overflowRect = tableRow->visualOverflowRect();
            if (bbox != overflowRect)
                result.unite(overflowRect);
        }
    }
    return result;
}

ClipRects* RenderLayer::cachedClipRects(ClipRectsType clipRectsType, bool respectOverflowClip, const RenderLayer* rootLayer) const
{
    if (!m_clipRectsCache)
        return nullptr;
    auto* clipRects = m_clipRectsCache->getClipRects(clipRectsType, respectOverflowClip);
    ASSERT_UNUSED(rootLayer, !clipRects || rootLayer == m_clipRectsCache->m_clipRectsRoot[clipRectsType]);
    return clipRects;
}

void RenderLayer::ensureClipRectsCache(ClipRectsType clipRectsType, const RenderLayer* rootLayer)
{
    if (!m_clipRectsCache)
        m_clipRectsCache = makeUnique<ClipRectsCache>();
#if ASSERT_ENABLED
    m_clipRectsCache->m_clipRectsRoot[clipRectsType] = rootLayer;
#else
    UNUSED_PARAM(clipRectsType);
    UNUSED_PARAM(rootLayer);
#endif
}

void RenderLayer::setCachedClipRects(ClipRectsType clipRectsType, bool respectOverflowClip, ClipRects& clipRects)
{
    m_clipRectsCache->setClipRects(clipRectsType, respectOverflowClip, &clipRects);
}

void RenderLayer::resetClipRectsCache()
{
    m_clipRectsCache = nullptr;
}

void RenderLayer::clearCachedClipRects(ClipRectsType typeToClear)
{
    if (!m_clipRectsCache)
        return;
    m_clipRectsCache->setClipRects(typeToClear, RespectOverflowClip, nullptr);
    m_clipRectsCache->setClipRects(typeToClear, IgnoreOverflowClip, nullptr);
}

RenderLayerBacking* RenderLayer::ensureBacking()
{
    if (!m_backing) {
        m_backing = makeUnique<RenderLayerBacking>(*this);
        compositor().layerBecameComposited(*this);

        updateFilterPaintingStrategy();
    }
    return m_backing.get();
}

void RenderLayer::clearBackingWithoutUpdatingFilterPaintingStrategy(OptionSet<UpdateBackingSharingFlags> flags)
{
    if (!m_backing)
        return;

    if (!renderer().renderTreeBeingDestroyed())
        protect(compositor())->layerBecameNonComposited(*this);

    CheckedPtr { m_backing }->willBeDestroyed(flags);
    auto backing = WTF::move(m_backing);
    CheckedPtr { backing }->tearDownBeforeDestruction();
}

void RenderLayer::clearBacking(OptionSet<UpdateBackingSharingFlags> flags, bool layerBeingDestroyed)
{
    if (!m_backing)
        return;

    clearBackingWithoutUpdatingFilterPaintingStrategy(flags);

    if (!layerBeingDestroyed)
        updateFilterPaintingStrategy();
}

bool rendererHasHDRContent([[maybe_unused]] const RenderElement& renderer)
{
#if HAVE(SUPPORT_HDR_DISPLAY)
    CheckedRef style = renderer.style();

    if (CheckedPtr imageRenderer = dynamicDowncast<RenderImage>(renderer)) {
        if (RefPtr cachedImage = imageRenderer->cachedImage()) {
            if (cachedImage->hasHDRContent())
                return true;
        }
    } else if (CheckedPtr imageRenderer = dynamicDowncast<LegacyRenderSVGImage>(renderer)) {
        if (RefPtr cachedImage = imageRenderer->imageResource().cachedImage()) {
            if (cachedImage->hasHDRContent())
                return true;
        }
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    } else if (CheckedPtr canvasRenderer = dynamicDowncast<RenderHTMLCanvas>(renderer)) {
        if (RefPtr renderingContext = canvasRenderer->canvasElement().renderingContext()) {
            if (renderingContext->isHDR())
                return true;
        }
#endif
    }

    auto styleHasHDRContent = [](const Style::ComputedStyle& style) {
        if (auto& backgroundLayers = style.backgroundLayers(); Style::hasImageInAnyLayer(backgroundLayers) && Style::hasHDRContent(backgroundLayers)) {
            return true;
        }

        if (RefPtr image = style.borderImageSource().tryStyleImage(); image && image->hasHDRContent())
            return true;

        if (RefPtr image = style.listStyleImage().tryStyleImage(); image && image->hasHDRContent())
            return true;

        return false;
    };

    return styleHasHDRContent(style);
#else
    return false;
#endif
}

bool RenderLayer::textChildHasNonWhitespacePaintedContent(const RenderObject& child, bool userSelectIsNone)
{
    CheckedPtr renderText = dynamicDowncast<RenderText>(child);
    if (!renderText || !renderText->hasRenderedText())
        return false;
    if (!userSelectIsNone)
        return true;
    return !renderText->text().containsOnly<isASCIIWhitespace>();
}

bool RenderLayer::imageDocumentDrawsHDRContent() const
{
#if HAVE(SUPPORT_HDR_DISPLAY)
    if (RefPtr imageDocument = dynamicDowncast<ImageDocument>(renderer().document()))
        return imageDocument->drawsHDRContent();
    return WebCore::rendererHasHDRContent(renderer());
#else
    return false;
#endif
}

void RenderLayer::updateReflectionAfterStyleChange()
{
    if (!hasReflection() && m_reflection)
        removeReflection();
    else if (hasReflection()) {
        if (!m_reflection)
            createReflection();
        else
            CheckedPtr { m_reflection }->setStyle(createReflectionStyle());
    }
}

RenderBox* RenderLayer::reflectionForSwift() const
{
    return m_reflection.get();
}

void RenderLayer::createReflection()
{
    ASSERT(!m_reflection);
    m_reflection = createRenderer<RenderReplica>(protect(renderer().document()), createReflectionStyle());
    // FIXME: A renderer should be a child of its parent!
    m_reflection->setParent(&renderer()); // We create a 1-way connection.
    protect(m_reflection)->initializeStyle();
}

void RenderLayer::willBeDropped()
{
    if (inResizeMode())
        CheckedRef { renderer().frame().eventHandler() }->resizeLayerDestroyed();

    if (m_reflection)
        removeReflection();

    clearBackingWithoutUpdatingFilterPaintingStrategy({ });
}

void RenderLayer::removeReflection()
{
    if (!m_reflection->renderTreeBeingDestroyed()) {
        if (CheckedPtr layer = m_reflection->layer())
            removeChild(*layer);
    }

    m_reflection->setParent(nullptr);
    m_reflection = nullptr;
}

UniqueRef<Style::ComputedStyle> RenderLayer::createReflectionStyle()
{
    auto newStyle = Style::ComputedStyle::create();
    newStyle->inheritFrom(protect(renderer().style()));
    
    auto reflection = renderer().style().boxReflect().tryReflection();

    switch (reflection->direction) {
    case ReflectionDirection::Below:
        newStyle->setTransform({
            { Style::TranslateTransformFunction::create(0_css_px, 100_css_percentage, Style::TransformFunctionType::Translate) },
            { Style::TranslateTransformFunction::create(0_css_px, reflection->offset, Style::TransformFunctionType::Translate) },
            { Style::ScaleTransformFunction::create(1_css_number, -1_css_number, Style::TransformFunctionType::Scale) },
        });
        break;
    case ReflectionDirection::Above:
        newStyle->setTransform({
            { Style::ScaleTransformFunction::create(1_css_number, -1_css_number, Style::TransformFunctionType::Scale) },
            { Style::TranslateTransformFunction::create(0_css_px, 100_css_percentage, Style::TransformFunctionType::Translate) },
            { Style::TranslateTransformFunction::create(0_css_px, reflection->offset, Style::TransformFunctionType::Translate) },
        });
        break;
    case ReflectionDirection::Right:
        newStyle->setTransform({
            { Style::TranslateTransformFunction::create(100_css_percentage, 0_css_px, Style::TransformFunctionType::Translate) },
            { Style::TranslateTransformFunction::create(reflection->offset, 0_css_px, Style::TransformFunctionType::Translate) },
            { Style::ScaleTransformFunction::create(-1_css_number, 1_css_number, Style::TransformFunctionType::Scale) },
        });
        break;
    case ReflectionDirection::Left:
        newStyle->setTransform({
            { Style::ScaleTransformFunction::create(-1_css_number, 1_css_number, Style::TransformFunctionType::Scale) },
            { Style::TranslateTransformFunction::create(100_css_percentage, 0_css_px, Style::TransformFunctionType::Translate) },
            { Style::TranslateTransformFunction::create(reflection->offset, 0_css_px, Style::TransformFunctionType::Translate) },
        });
        break;
    }

    // Map in our mask.
    newStyle->setMaskBorder(Style::MaskBorder { reflection->mask });

    // Style has transform and mask, so needs to be stacking context.
    newStyle->setUsedZIndex(0);

    return newStyle;
}

RenderLayerScrollableArea* RenderLayer::ensureLayerScrollableArea()
{
    bool hadScrollableArea = scrollableArea();
    
    if (!m_scrollableArea)
        m_scrollableArea = makeUnique<RenderLayerScrollableArea>(*this);

    if (!hadScrollableArea) {
        if (renderer().settings().asyncOverflowScrollingEnabled())
            setNeedsCompositingConfigurationUpdate();

        protect(m_scrollableArea)->restoreScrollPosition();
    }

    return m_scrollableArea.get();
}

void RenderLayer::clearLayerScrollableArea()
{
    if (m_scrollableArea) {
        protect(m_scrollableArea)->clear();
        m_scrollableArea = nullptr;
    }
}

IntOutsets RenderLayer::calculateStyleFilterOutsets(FloatRect targetBoundingBox) const
{
    return CSSFilterRenderer::calculateOutsets(renderer(), renderer().style().filter(), targetBoundingBox);
}

CSSFilterRenderer* RenderLayer::styleFilterRenderer() const
{
    return m_attachmentObjects ? m_attachmentObjects->m_filter.get() : nullptr;
}

void RenderLayer::clearStyleFilterRenderer()
{
    if (m_attachmentObjects)
        m_attachmentObjects->m_filter = nullptr;
}

void RenderLayer::resetFilterAttachments(bool keepContextSwitcher)
{
    if (!keepContextSwitcher)
        m_filterContextSwitcher = nullptr;
    if (m_attachmentObjects) {
        m_attachmentObjects->m_internalSVGReferences.clear();
        m_attachmentObjects->m_filter = nullptr;
    }
}

void RenderLayer::updateStyleReferenceFilterClients()
{
    ensureAttachmentObjects().updateReferenceFilterClients(this, renderer().style().filter());
}

void RenderLayer::removeStyleReferenceFilterClients()
{
    if (m_attachmentObjects)
        m_attachmentObjects->removeReferenceFilterClients(this);
}

CSSFilterRenderer* RenderLayer::updateStyleFilterRenderer(NOESCAPE LentGraphicsContext context, FloatRect referenceBox, FloatRect filterRegion, FloatSize scale, uint8_t preferredModesRaw, uint8_t renderingOptionsRaw)
{
    ensureAttachmentObjects().m_filter = CSSFilterRenderer::create(renderer(), renderer().style().filter(), FilterGeometry { referenceBox, filterRegion, scale }, OptionSet<FilterRenderingMode>::fromRaw(preferredModesRaw), OptionSet<FilterRenderingOption>::fromRaw(renderingOptionsRaw), *context);
    return m_attachmentObjects->m_filter.get();
}

void RenderLayer::paintResourceLayerForSVG(GraphicsContext& context, const AffineTransform& layerContentTransform)
{
    ASSERT(m_isSVGLayer);
    ASSERT(renderer().document().settings().layerBasedSVGEngineEnabled());

    LayerFreeForbiddenScope layerFreeForbiddenScope;
    paintResourceLayerForSwiftForSVG(LentGraphicsContext { context }, LayerPaintingInfo(this, LayoutRect::infiniteRect(), PaintBehavior::Normal, LayoutSize()), layerContentTransform);
}

bool RenderLayer::filterIsIdentity(const Style::ComputedStyle& style) const
{
    return CSSFilterRenderer::isIdentity(renderer(), style.filter());
}

bool RenderLayer::filterDiffersFromOldStyle(const Style::ComputedStyle& oldStyle) const
{
    return oldStyle.filter() != renderer().style().filter();
}

bool RenderLayer::currentColorChangeRequiresFilterRepaint(const Style::ComputedStyle& oldStyle) const
{
    return oldStyle.color() != renderer().style().color() && oldStyle.filter().hasFilterThatRequiresRepaintForCurrentColorChange();
}

RenderLayerScrollableArea* RenderLayer::scrollableArea() const
{
    return m_scrollableArea.get();
}

TextStream& operator<<(WTF::TextStream& ts, ClipRectsType clipRectsType)
{
    return ts << RenderLayer::clipRectsTypeDescription(clipRectsType);
}

TextStream& operator<<(TextStream& ts, const RenderLayer& layer)
{
    ts << layer.debugDescription();
    return ts;
}

TextStream& operator<<(TextStream& ts, const RenderLayer::ClipRectsContext& context)
{
    ts.dumpProperty("root layer:"_s, context.rootLayer);
    ts.dumpProperty("type:"_s, context.clipRectsType);
    ts.dumpProperty("options:"_s, context.options);

    return ts;
}

TextStream& operator<<(WTF::TextStream& ts, RenderLayer::ClipRectsOption clipRectsOption)
{
    return ts << RenderLayer::clipRectsOptionDescription(clipRectsOption);
}

TextStream& operator<<(TextStream& ts, IndirectCompositingReason reason)
{
    return ts << RenderLayer::indirectCompositingReasonDescription(reason);
}

TextStream& operator<<(TextStream& ts, PaintBehavior behavior)
{
    return ts << RenderLayer::paintBehaviorDescription(behavior);
}

TextStream& operator<<(TextStream& ts, RenderLayer::PaintLayerFlag flag)
{
    return ts << RenderLayer::paintLayerFlagDescription(flag);
}

void RenderLayerPaintOrderListWriter::collectZOrderListsSubtree(RenderLayer& stackingContext, RenderLayer& parent, ZOrderCollectionResult& result, int32_t& lastPosZ, int32_t& lastNegZ, bool pageHasVisibilityAdjustment)
{
    CheckedPtr reflection = parent.m_reflection ? parent.reflectionLayer() : nullptr;
    for (CheckedPtr current = parent.firstChild(); current; current = current->nextSibling()) {
        if (current == reflection)
            continue;
        ASSERT(!current->descendantDependentFlagsAreDirty());
        if (layerIsExcludedFromZOrderCollection(*current))
            continue;

        bool isStacking = current->isStackingContext();
        bool visible = current->hasVisibleContent() || current->hasVisibleDescendant()
            || current->m_alwaysIncludedInZOrderLists || current->m_hasAlwaysIncludedInZOrderListsDescendants
            || pageHasVisibilityAdjustment;
        if (!current->isNormalFlowOnly()) {
            if (visible) {
                int32_t z = current->zIndex();
                if (z >= 0) {
                    if (z < lastPosZ)
                        result.needsPosSort = true;
                    lastPosZ = z;
                    if (!stackingContext.m_posZOrderList)
                        stackingContext.m_posZOrderList = makeUnique<Vector<InlineWeakPtr<RenderLayer>>>();
                    stackingContext.m_posZOrderList->append(current);
                } else {
                    if (z < lastNegZ)
                        result.needsNegSort = true;
                    lastNegZ = z;
                    if (!stackingContext.m_negZOrderList)
                        stackingContext.m_negZOrderList = makeUnique<Vector<InlineWeakPtr<RenderLayer>>>();
                    stackingContext.m_negZOrderList->append(current);
                }
                result.dirtyBits |= current->m_compositingDirtyBits.toRaw();
                if (current->m_wasOmittedFromZOrderTree) [[unlikely]] {
                    current->m_wasOmittedFromZOrderTree = false;
                    current->markNeedsPositionUpdateAndPropagateToAncestors();
                    current->addLayerPositionDirtyBit(RenderLayer::LayerPositionUpdates::DescendantNeedsPositionUpdate);
                    current->addLayerPositionDirtyBit(RenderLayer::LayerPositionUpdates::AllDescendantsNeedPositionUpdate);
                }
            } else if (!current->m_wasOmittedFromZOrderTree) [[unlikely]]
                current->omitFromZOrderTreeFromWriter();
        }
        if (!isStacking)
            collectZOrderListsSubtree(stackingContext, *current, result, lastPosZ, lastNegZ, pageHasVisibilityAdjustment);
    }
}

RenderLayerPaintOrderListWriter::ZOrderCollectionResult RenderLayerPaintOrderListWriter::collectZOrderLists(RenderLayer& stackingContext)
{
    RELEASE_ASSERT(RenderLayer::layerFreeForbidden() && stackingContext.layerListMutationAllowed());
    ZOrderCollectionResult result;
    int32_t lastPosZ = INT32_MIN;
    int32_t lastNegZ = INT32_MIN;
    bool pageHasVisibilityAdjustment = stackingContext.page().hasEverSetVisibilityAdjustment();
    collectZOrderListsSubtree(stackingContext, stackingContext, result, lastPosZ, lastNegZ, pageHasVisibilityAdjustment);
    return result;
}


#undef LAYER_POSITIONS_ASSERT_ENABLED
#undef LAYER_POSITIONS_ASSERT
#undef LAYER_POSITIONS_ASSERT_IMPLIES

} // namespace WebCore

#if ENABLE(TREE_DEBUGGING)

void showLayerTree(const WebCore::RenderLayer* layer)
{
    if (!layer)
        return;

    String output = externalRepresentation(&layer->renderer().frame(), {
        WebCore::RenderAsTextFlag::ShowAllLayers,
        WebCore::RenderAsTextFlag::ShowLayerNesting,
        WebCore::RenderAsTextFlag::ShowCompositedLayers,
        WebCore::RenderAsTextFlag::ShowOverflow,
        WebCore::RenderAsTextFlag::ShowSVGGeometry,
        WebCore::RenderAsTextFlag::ShowLayerFragments,
        WebCore::RenderAsTextFlag::ShowAddresses,
        WebCore::RenderAsTextFlag::ShowIDAndClass,
        WebCore::RenderAsTextFlag::DontUpdateLayout,
        WebCore::RenderAsTextFlag::ShowLayoutState,
    });
    SAFE_FPRINTF(stderr, "\n%s\n", makeUTF8CString(output));
}

void showLayerTree(const WebCore::RenderObject* renderer)
{
    if (!renderer)
        return;
    showLayerTree(renderer->enclosingLayer());
}

void showPaintOrderTree(const WebCore::RenderLayer* layer)
{
    TextStream stream;
    stream.nextLine();
    stream << "(T)op layer, (S)tacking Context/(F)orced SC/O(P)portunistic SC, (N)ormal flow only, (O)verflow clip, (A)lpha (opacity or mask), has (B)lend mode, (I)solates blending, (T)ransform-ish, (F)ilter, Fi(X)ed position, Behaves as fi(x)ed, (C)omposited, (P)rovides backing/uses (p)rovided backing/paints to (a)ncestor, (c)omposited descendant, (s)scrolling ancestor, (t)transformed ancestor\n"
        "Dirty (z)-lists, Dirty (n)ormal flow lists\n"
        "Traversal needs: requirements (t)raversal on descendants, (b)acking or hierarchy traversal on descendants, (r)equirements traversal on all descendants, requirements traversal on all (s)ubsequent layers, (h)ierarchy traversal on all descendants, update of paint (o)rder children\n"
        "Update needs:    post-(l)ayout requirements, (g)eometry, (k)ids geometry, (c)onfig, layer conne(x)ion, (s)crolling tree\n"
        "Scrolling scope: box contents\n";
    stream.nextLine();
    if (layer)
        stream << layer->paintOrderTreeForDebugging();

    SAFE_WTFLOGALWAYS("%s", makeUTF8CString(stream.release()));
}

void showPaintOrderTree(const WebCore::RenderObject* renderer)
{
    if (!renderer)
        return;
    showPaintOrderTree(renderer->enclosingLayer());
}

void showLayerPositionTree(const WebCore::RenderLayer* root, const WebCore::RenderLayer* mark)
{
    TextStream stream;
    stream.nextLine();
    stream << "Dirty flags: NeedsPosition(U)pdate, (D)escendantNeedsPositionUpdate, All(C)hildrenNeedPositionUpdate, (A)llDescendantsNeedPositionUpdate\n";
    stream << "Repaint status: (-)NeedsNormalRepaint, Needs(F)ullRepaint, NeedsFullRepaintFor(P)ositionedMovementLayout\n";
    stream << "Layer state: has(P)aginatedAncestor, has(F)ixedAncestor,  hasFixedContaining(B)lockAncestor, has(T)ransformedAncestor, has(3)DTransformedAncestor, hasComposited(S)crollingAncestor, !is(V)isibilityHiddenOrOpacityZero(), isSelfPainting(L)ayer, (C)omposited, CompositedWithOwn(B)ackingStore\n";
    stream.nextLine();
    if (root)
        stream << root->layerPositionTreeForDebugging(mark);

    SAFE_WTFLOGALWAYS("%s", makeUTF8CString(stream.release()));
}

#endif
