/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/AffineTransform.h>
#include <WebCore/FloatPoint.h>
#include <WebCore/FloatQuad.h>
#include <WebCore/HitTestLocation.h>
#include <WebCore/IntRect.h>
#include <WebCore/LayoutRect.h>
#include <WebCore/LayoutSize.h>
#include <WebCore/LayoutUnit.h>
#include <WebCore/LocalFrameViewInlines.h>
#include <WebCore/LocalFrameViewLayoutContext.h>
#include <WebCore/RenderBlockFlow.h>
#include <WebCore/RenderBox.h>
#include <WebCore/RenderFlexibleBox.h>
#include <WebCore/RenderLayer.h>
#include <WebCore/RenderLayerScrollableArea.h>
#include <WebCore/RenderLayerStyleInlines.h>
#include <WebCore/RenderObjectInlines.h>
#include <WebCore/RenderReplaced.h>
#include <WebCore/RenderView.h>
#include <WebCore/Settings.h>
#include <WebCore/StylePrimitiveNumericTypes+Evaluation.h>
#include <WebCore/StylePrimitiveNumericTypes+EvaluationMinimum.h>
#include <WebCore/TransformState.h>
#include <WebCore/TransformationMatrix.h>
#include <WebCore/VisibleRectContext.h>
#include <span>
#include <wtf/SwiftBridging.h>
#include <wtf/text/TextStream.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

class RenderLayer;
class RenderObject;

// FIXME: Drop TransformStateView and TextStreamView when WebKit's C++ callers of
// TransformState and TextStream move to Swift.
// Safety: VisibleRectContextView is non-escapable (SWIFT_VIEW), non-Sendable (SWIFT_NONSENDABLE),
// non-default-constructible, and bound via LIFETIME_BOUND to a stack VisibleRectContext& that outlives
// every NOESCAPE traversal call; its raw m_context pointer is SWIFT_UNAVAILABLE_IN_SWIFT.
class SWIFT_VIEW SWIFT_NONSENDABLE SWIFT_SAFE VisibleRectContextView {
public:
    VisibleRectContextView() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT explicit VisibleRectContextView(const VisibleRectContext& context LIFETIME_BOUND)
        : m_context(&context)
    {
    }

    SWIFT_UNAVAILABLE_IN_SWIFT
    const VisibleRectContext& operator*() const LIFETIME_BOUND
    {
        return *m_context;
    }

    uint8_t optionsRaw() const { return m_context->options.toRaw(); }
    bool hasScrollContainerClipRectAdjuster() const { return static_cast<bool>(m_context->scrollContainerClipRectAdjuster); }
    std::optional<LayoutRect> adjustScrollContainerClipRect(const RenderBox& scrollContainer, LayoutRect scrollportRect) const;

private:
    const VisibleRectContext* m_context;
};

class SWIFT_VIEW SWIFT_NONSENDABLE TransformStateView {
public:
    TransformStateView() = delete;
    explicit TransformStateView(TransformState& state LIFETIME_BOUND)
        : m_state(&state)
    {
    }

    SWIFT_UNAVAILABLE_IN_SWIFT
    TransformState& operator*() const LIFETIME_BOUND
    {
        return *m_state;
    }

    FloatPoint mappedPoint() const
    {
        return m_state->mappedPoint();
    }

    FloatQuad mappedQuad() const
    {
        return m_state->mappedQuad();
    }

    void move(LayoutUnit x, LayoutUnit y, TransformState::TransformAccumulation accumulate = TransformState::FlattenTransform) const
    {
        m_state->move(x, y, accumulate);
    }

    void move(LayoutSize offset, TransformState::TransformAccumulation accumulate = TransformState::FlattenTransform) const
    {
        m_state->move(offset, accumulate);
    }

    void applyTransform(const AffineTransform& transform, TransformState::TransformAccumulation accumulate = TransformState::FlattenTransform) const
    {
        m_state->applyTransform(transform, accumulate);
    }

    void applyTransform(const TransformationMatrix& matrix, TransformState::TransformAccumulation accumulate = TransformState::FlattenTransform) const
    {
        m_state->applyTransform(matrix, accumulate);
    }

private:
    TransformState* m_state;
};

class SWIFT_VIEW SWIFT_NONSENDABLE HitTestLocationView {
public:
    HitTestLocationView() = delete;
    explicit HitTestLocationView(const HitTestLocation& location LIFETIME_BOUND)
        : m_location(&location)
    {
    }

    const HitTestLocation& operator*() const LIFETIME_BOUND
    {
        return *m_location;
    }

    LayoutPoint point() const
    {
        return m_location->point();
    }

    bool intersects(const LayoutRect& rect) const
    {
        return m_location->intersects(rect);
    }

private:
    const HitTestLocation* m_location;
};

class SWIFT_VIEW SWIFT_NONSENDABLE TextStreamView {
public:
    TextStreamView() = delete;
    explicit TextStreamView(WTF::TextStream& stream LIFETIME_BOUND)
        : m_stream(&stream)
    {
    }

    SWIFT_UNAVAILABLE_IN_SWIFT
    WTF::TextStream& operator*() const LIFETIME_BOUND
    {
        return *m_stream;
    }

    void increaseIndent(int amount = 1) const
    {
        m_stream->increaseIndent(amount);
    }

    void decreaseIndent(int amount = 1) const
    {
        m_stream->decreaseIndent(amount);
    }

    void writeIndent() const
    {
        m_stream->writeIndent();
    }

    void appendUTF8([[clang::noescape]] std::span<const uint8_t> characters) const
    {
        m_stream->appendUTF8(characters);
    }

    void writeString(const String& value) const
    {
        *m_stream << value;
    }

    void writeBool(bool value) const
    {
        *m_stream << value;
    }

    void writeInt(int value) const
    {
        *m_stream << value;
    }

    void writeUInt(unsigned value) const
    {
        *m_stream << value;
    }

    void writeUInt64(uint64_t value) const
    {
        *m_stream << static_cast<unsigned long long>(value);
    }

    void writeLayoutUnit(LayoutUnit value) const
    {
        *m_stream << value;
    }

    void writeIntRect(IntRect value) const
    {
        *m_stream << value;
    }

    void writeLayoutRect(LayoutRect value) const
    {
        *m_stream << value;
    }

    void writeRendererAddress(const RenderObject& renderer) const
    {
        *m_stream << static_cast<const void*>(&renderer);
    }

    void writeLayerAddress(const RenderLayer& layer) const
    {
        *m_stream << static_cast<const void*>(&layer);
    }

private:
    WTF::TextStream* m_stream;
};

inline const RenderView* RenderObject::asRenderView() const
{
    return dynamicDowncast<RenderView>(*this);
}

inline const RenderBlock* RenderObject::asRenderBlock() const
{
    return dynamicDowncast<RenderBlock>(*this);
}

inline bool renderLayerHasTransform(const RenderLayer& layer)
{
    return layer.transform();
}

inline bool RenderBoxModelObject::isPaintOffsetCacheEnabled() const
{
    return view().frameView().layoutContext().isPaintOffsetCacheEnabled();
}

inline LayoutSize RenderBoxModelObject::layerOffsetForInFlowPosition() const
{
    auto* layer = this->layer();
    return layer ? layer->offsetForInFlowPosition() : LayoutSize { };
}

inline FloatRect RenderBoxModelObject::localToContainerBoundingBox(const RenderObject& renderer, LayoutRect rect, const RenderBox* container, OptionSet<MapCoordinatesMode> mode)
{
    return renderer.localToContainerQuad(FloatRect(rect), container, mode).boundingBox();
}

ALWAYS_INLINE bool isSameLayerModelContainer(const RenderLayerModelObject* container, const RenderObject* other)
{
    return container == other;
}

ALWAYS_INLINE LayoutSize RenderObject::layoutDelta() const
{
    return view().frameView().layoutContext().layoutDelta();
}

ALWAYS_INLINE uint16_t RenderBox::boxStyleFlags() const
{
    const auto& s = style();
    return ((!s.logicalLeft().isAuto() && !s.logicalRight().isAuto()) ? 1 : 0)
        | ((!s.logicalTop().isAuto() && !s.logicalBottom().isAuto()) ? 2 : 0)
        | (s.aspectRatio().hasRatio() ? 4 : 0)
        | (s.aspectRatio().isRatio() ? 8 : 0)
        | ((s.paddingStart().isPercentOrCalculated() || s.paddingEnd().isPercentOrCalculated()) ? 16 : 0)
        | (s.marqueeBehavior() != MarqueeBehavior::None ? 32 : 0)
        | ((s.pseudoElementType() == PseudoElementType::FirstLetter && s.initialLetter().drop() > 0) ? 64 : 0);
}

inline ScrollPosition RenderBox::layerScrollPositionForSwift() const
{
    if (CheckedPtr layer = this->layer()) {
        if (CheckedPtr scrollableArea = layer->scrollableAreaForSwift())
            return scrollableArea->scrollPosition();
    }
    return { };
}

inline LayoutSize RenderBox::layerSizeForOverflowClipForSwift() const
{
    auto* layer = this->layer();
    return layer ? layer->rect().size() : LayoutSize { };
}

inline bool RenderBox::layerUsesCompositedScrollingForSwift() const
{
    auto* layer = this->layer();
    return layer && layer->usesCompositedScrolling();
}

ALWAYS_INLINE bool RenderBox::layerHasOverlayScrollbarsForSwift() const
{
    if (CheckedPtr layer = this->layer()) {
        if (CheckedPtr scrollableArea = layer->scrollableAreaForSwift())
            return scrollableArea->hasOverlayScrollbarsForSwift();
    }
    return false;
}

inline int RenderBox::layerVerticalScrollbarWidthForSwift() const
{
    if (CheckedPtr layer = this->layer()) {
        if (CheckedPtr scrollableArea = layer->scrollableAreaForSwift())
            return scrollableArea->verticalScrollbarWidth(OverlayScrollbarSizeRelevancy::IgnoreOverlayScrollbarSize, isHorizontalWritingMode());
    }
    return 0;
}

inline int RenderBox::layerHorizontalScrollbarHeightForSwift() const
{
    if (CheckedPtr layer = this->layer()) {
        if (CheckedPtr scrollableArea = layer->scrollableAreaForSwift())
            return scrollableArea->horizontalScrollbarHeight(OverlayScrollbarSizeRelevancy::IgnoreOverlayScrollbarSize, isHorizontalWritingMode());
    }
    return 0;
}

template<typename SizeType>
NODELETE ALWAYS_INLINE RenderBox::FastStyleSize unpackFastStyleSizeForBox(const SizeType& size)
{
    using Kind = RenderBox::FastStyleSizeKind;
    if (size.isCalcSize() || size.isStretchFunction() || size.isFitContentFunction() || size.isCalculated()) [[unlikely]]
        return { 0, Kind::Complex };
    if constexpr (std::same_as<SizeType, Style::MaximumSize>) {
        if (size.isNone()) [[likely]]
            return { 0, Kind::AutoOrNone };
    } else {
        if (size.isAuto()) [[likely]]
            return { 0, Kind::AutoOrNone };
    }
    if (auto fixed = size.tryFixed())
        return { fixed->unresolvedValue(), Kind::Fixed };
    if (auto pct = size.tryPercentage())
        return { pct->unresolvedValue(), Kind::Percent };
    if (size.isMinContent())
        return { 0, Kind::MinContent };
    if (size.isMaxContent())
        return { 0, Kind::MaxContent };
    if (size.isFitContent())
        return { 0, Kind::FitContentKeyword };
    if (size.isFillAvailable())
        return { 0, Kind::FillAvailable };
    if (size.isStretch())
        return { 0, Kind::StretchKeyword };
    if (size.isIntrinsicKeyword())
        return { 0, Kind::IntrinsicKeyword };
    if (size.isMinIntrinsic())
        return { 0, Kind::MinIntrinsicKeyword };
    return { 0, Kind::Complex };
}

ALWAYS_INLINE RenderBox::FastStyleSize RenderBox::fastStylePreferredSize(bool isLogical, bool isWidth) const
{
    if (isLogical)
        return unpackFastStyleSizeForBox(isWidth ? style().logicalWidth() : style().logicalHeight());
    return unpackFastStyleSizeForBox(isWidth ? style().width() : style().height());
}

ALWAYS_INLINE RenderBox::FastStyleSize RenderBox::fastStyleMinimumSize(bool isLogical, bool isWidth) const
{
    if (isLogical)
        return unpackFastStyleSizeForBox(isWidth ? style().logicalMinWidth() : style().logicalMinHeight());
    return unpackFastStyleSizeForBox(isWidth ? style().minWidth() : style().minHeight());
}

ALWAYS_INLINE RenderBox::FastStyleSize RenderBox::fastStyleMaximumSize(bool isLogical, bool isWidth) const
{
    if (isLogical)
        return unpackFastStyleSizeForBox(isWidth ? style().logicalMaxWidth() : style().logicalMaxHeight());
    return unpackFastStyleSizeForBox(isWidth ? style().maxWidth() : style().maxHeight());
}

ALWAYS_INLINE uint8_t RenderBox::relativeSizingFlagsForSwift() const
{
    auto isRelative = [](const auto& sz) {
        return sz.isPercentOrCalculated() || sz.isStretch();
    };
    const bool relW = isRelative(style().width()) || isRelative(style().minWidth()) || isRelative(style().maxWidth());
    const bool relH = isRelative(style().height()) || isRelative(style().minHeight()) || isRelative(style().maxHeight());
    const bool horiz = isHorizontalWritingMode();
    return static_cast<uint8_t>((relW || relH ? 1 : 0) | ((horiz ? relH : relW) ? 2 : 0) | ((horiz ? relW : relH) ? 4 : 0));
}

ALWAYS_INLINE RenderBoxModelObject* RenderBox::containingBlockForBoxResolution() const
{
    if (isOutOfFlowPositioned()) [[unlikely]] {
        // CheckedPtr::get() is LIFETIME_BOUND; `isInlineBox()` is a side-effect-free const bitfield check.
        SUPPRESS_UNCHECKED_LOCAL auto* c = container();
        if (c && c->isInlineBox())
            return uncheckedDowncast<RenderBoxModelObject>(c);
    }
    return containingBlock();
}

ALWAYS_INLINE Style::ZoomFactor RenderBox::styleUsedZoomForLength() const
{
    return style().usedZoomForLength();
}

ALWAYS_INLINE LayoutUnit RenderBox::resolveNonnegativeLengthZoom(NonnegativeLength length, Style::ZoomFactor zoom)
{
    return LayoutUnit { length.resolveZoom(zoom) };
}

ALWAYS_INLINE LayoutUnit RenderBox::resolveFixedFloatZoom(float value, Style::ZoomFactor zoom)
{
    return LayoutUnit { NonnegativeLength { value }.resolveZoom(zoom) };
}

ALWAYS_INLINE LayoutUnit RenderBox::evaluatePercentageFloat(float value, LayoutUnit ref)
{
    return Style::evaluate<LayoutUnit>(NonnegativePercentage { value }, ref);
}

ALWAYS_INLINE Style::ScrollbarGutter RenderBox::styleScrollbarGutter() const
{
    return style().scrollbarGutter();
}

ALWAYS_INLINE LayoutUnit RenderBox::evaluatedMinimumMargin(LogicalBoxSide side, LayoutUnit availableWidth) const
{
    switch (side) {
    case LogicalBoxSide::InlineStart: {
        const auto& m = style().marginStart();
        if (m.isAuto() || m.isKnownZero()) [[likely]]
            return 0_lu;
        CheckedRef s = style();
        return Style::evaluateMinimum<LayoutUnit>(s->marginStart(), availableWidth, s->usedZoomForLength());
    }
    case LogicalBoxSide::InlineEnd: {
        const auto& m = style().marginEnd();
        if (m.isAuto() || m.isKnownZero()) [[likely]]
            return 0_lu;
        CheckedRef s = style();
        return Style::evaluateMinimum<LayoutUnit>(s->marginEnd(), availableWidth, s->usedZoomForLength());
    }
    case LogicalBoxSide::BlockStart: {
        const auto& m = style().marginBefore();
        if (m.isAuto() || m.isKnownZero()) [[likely]]
            return 0_lu;
        CheckedRef s = style();
        return Style::evaluateMinimum<LayoutUnit>(s->marginBefore(), availableWidth, s->usedZoomForLength());
    }
    case LogicalBoxSide::BlockEnd: {
        const auto& m = style().marginAfter();
        if (m.isAuto() || m.isKnownZero()) [[likely]]
            return 0_lu;
        CheckedRef s = style();
        return Style::evaluateMinimum<LayoutUnit>(s->marginAfter(), availableWidth, s->usedZoomForLength());
    }
    default:
        ASSERT_NOT_REACHED();
        return 0_lu;
    }
}

ALWAYS_INLINE const RenderReplaced* RenderBox::asReplacedBox() const { return dynamicDowncast<RenderReplaced>(*this); }
ALWAYS_INLINE const RenderBlockFlow* RenderBox::asRenderBlockFlowBoxModel(const RenderBoxModelObject& renderer) { return dynamicDowncast<RenderBlockFlow>(renderer); }
ALWAYS_INLINE const RenderFlexibleBox* RenderBox::asRenderFlexibleBoxElement(const RenderElement& renderer) { return dynamicDowncast<RenderFlexibleBox>(renderer); }
ALWAYS_INLINE WritingMode RenderBox::boxWritingMode() const { return writingMode(); }
ALWAYS_INLINE bool RenderBox::isHorizontalBox() const { return isHorizontalWritingMode(); }
ALWAYS_INLINE bool RenderBox::isBlockFlippedBox() const { return writingMode().isBlockFlipped(); }
ALWAYS_INLINE bool RenderBox::isReplacedBox() const { return isRenderReplaced(); }
ALWAYS_INLINE bool RenderBox::isOutOfFlowBox() const { return isOutOfFlowPositioned(); }
ALWAYS_INLINE bool RenderBox::isFloatingBox() const { return isFloating(); }
ALWAYS_INLINE bool RenderBox::isFloatingOrOutOfFlowBox() const { return isFloatingOrOutOfFlowPositioned(); }
ALWAYS_INLINE bool RenderBox::isInlineBoxFlag() const { return isInline(); }
ALWAYS_INLINE bool RenderBox::isAnonymousBox() const { return isAnonymous(); }
ALWAYS_INLINE bool RenderBox::isNonReplacedAtomicInlineBox() const { return isNonReplacedAtomicInlineLevelBox(); }
ALWAYS_INLINE bool RenderBox::isRenderViewBox() const { return isRenderView(); }
ALWAYS_INLINE bool RenderBox::isRenderListBoxFlag() const { return isRenderListBox(); }
ALWAYS_INLINE bool RenderBox::isTableCellBox() const { return isRenderTableCell(); }
ALWAYS_INLINE bool RenderBox::isTableBox() const { return isRenderTable(); }
ALWAYS_INLINE bool RenderBox::isTablePartBox() const { return isTablePart(); }
ALWAYS_INLINE bool RenderBox::isImageBox() const { return isRenderImage(); }
ALWAYS_INLINE bool RenderBox::isGridBox() const { return isRenderGrid(); }
ALWAYS_INLINE bool RenderBox::isFlexibleBoxIncludingDeprecatedBox() const { return isFlexibleBoxIncludingDeprecated(); }
ALWAYS_INLINE bool RenderBox::isInFlowBox() const { return isInFlow(); }
ALWAYS_INLINE bool RenderBox::inQuirksModeBox() const { return document().inQuirksMode(); }
ALWAYS_INLINE bool RenderBox::hasFilterOnBox() const { return hasFilter(); }
ALWAYS_INLINE RenderElement* RenderBox::parentOfBox() const { return parent(); }
ALWAYS_INLINE RenderView& RenderBox::viewOfBox() const { return view(); }
ALWAYS_INLINE RenderBlock* RenderBox::containingBlockOfBox() const { return containingBlock(); }
ALWAYS_INLINE Overflow RenderBox::effectiveOverflowInlineBox() const { return effectiveOverflowInlineDirection(); }
ALWAYS_INLINE Overflow RenderBox::effectiveOverflowBlockBox() const { return effectiveOverflowBlockDirection(); }
ALWAYS_INLINE bool RenderBox::shouldMarginInlineEndContributeToScrollableOverflowForSwift() const
{
    const auto* p = parent();
    if (!p)
        return false;
    auto ox = p->style().overflowX();
    auto oy = p->style().overflowY();
    if ((ox == Overflow::Visible || ox == Overflow::Clip) && (oy == Overflow::Visible || oy == Overflow::Clip)) [[likely]]
        return false;
    return isGridItem() || isFlexItemIncludingDeprecated() || (isInFlow() && p->isBlockContainer());
}
ALWAYS_INLINE bool RenderBox::documentPrintingForBox() const { return document().printing(); }
ALWAYS_INLINE bool RenderBox::isWritingModeRootBox() const { return isWritingModeRoot(); }
ALWAYS_INLINE bool RenderBox::shouldApplySizeContainmentForBox() const { return shouldApplySizeContainment(); }
ALWAYS_INLINE bool RenderBox::isBlockLevelReplacedOrAtomicInlineBox() const { return isBlockLevelReplacedOrAtomicInline(); }
ALWAYS_INLINE bool RenderBox::isVisibleNonSVGLayerBox() const { return !isSVGLayerAwareRenderer() && usedVisibility() == UsedVisibility::Visible; }
ALWAYS_INLINE LayoutSize RenderBox::layoutDeltaForBox() const { return layoutDelta(); }
ALWAYS_INLINE LayoutUnit RenderBox::callAdjustBorderBoxLogicalHeightForBoxSizing(LayoutUnit height) const { return adjustBorderBoxLogicalHeightForBoxSizing(height); }
ALWAYS_INLINE uint8_t RenderBox::elementLayoutFlags(const RenderElement& element)
{
    const auto& s = element.style();
    auto display = s.display();
    auto dir = s.marqueeDirection();
    return ((display == Style::DisplayType::BlockFlow || display == Style::DisplayType::InlineFlowRoot) ? 1 : 0)
        | (s.logicalWidth().isFixed() ? 2 : 0)
        | ((dir == MarqueeDirection::Auto || dir == MarqueeDirection::Forward || dir == MarqueeDirection::Backward || dir == MarqueeDirection::Left || dir == MarqueeDirection::Right) ? 4 : 0)
        | (s.flexWrap().isMultiline() ? 8 : 0)
        | ((s.boxOrient() == BoxOrient::Vertical && s.boxAlign() == BoxAlignment::Stretch) ? 16 : 0)
        | ((s.boxOrient() == BoxOrient::Horizontal || s.boxAlign() != BoxAlignment::Stretch) ? 32 : 0);
}

ALWAYS_INLINE bool RenderObject::documentPrintingForObject() const { return document().printing(); }
ALWAYS_INLINE float RenderObject::documentDeviceScaleFactorForObject() const { return document().deviceScaleFactor(); }
ALWAYS_INLINE bool RenderObject::layerBasedSVGEngineEnabledForObject() const { return document().settings().layerBasedSVGEngineEnabled(); }
ALWAYS_INLINE bool RenderObject::isPaintOffsetCacheEnabledForObject() const { return view().frameView().layoutContext().isPaintOffsetCacheEnabled(); }
ALWAYS_INLINE uint64_t RenderObject::layerOwnerHandleIfLayered(const RenderObject* renderer)
{
    if (!renderer || !renderer->hasLayer())
        return 0;
    return uncheckedDowncast<const RenderLayerModelObject>(*renderer).layerOwnerHandleForSwift();
}

ALWAYS_INLINE bool RenderObject::renderViewHasLayerTransformForObject() const
{
    const auto* viewLayer = view().layer();
    return viewLayer && viewLayer->transform();
}
ALWAYS_INLINE bool RenderObject::isWritingModeRootForObject() const
{
    const auto* el = dynamicDowncast<RenderElement>(*this);
    return el && el->isWritingModeRoot();
}

ALWAYS_INLINE bool RenderElement::documentPrintingForElement() const { return document().printing(); }
ALWAYS_INLINE bool RenderElement::layerBasedSVGEngineEnabledForElement() const { return document().settings().layerBasedSVGEngineEnabled(); }

ALWAYS_INLINE WritingMode RenderBoxModelObject::boxModelWritingMode() const { return writingMode(); }
ALWAYS_INLINE bool RenderBoxModelObject::documentIsImageDocumentForBoxModel() const { return document().isImageDocument(); }
ALWAYS_INLINE float RenderBoxModelObject::documentDeviceScaleFactorForBoxModel() const { return document().deviceScaleFactor(); }
ALWAYS_INLINE bool RenderBoxModelObject::isFlexibleBoxIncludingDeprecatedBoxModel() const { return isFlexibleBoxIncludingDeprecated(); }
ALWAYS_INLINE bool RenderBoxModelObject::isHorizontalBoxModel() const { return isHorizontalWritingMode(); }
ALWAYS_INLINE bool RenderBoxModelObject::isBlockFlippedBoxModel() const { return writingMode().isBlockFlipped(); }
ALWAYS_INLINE bool RenderBoxModelObject::isInlineBoxModel() const { return isInlineBox(); }
ALWAYS_INLINE bool RenderBoxModelObject::isRelativelyPositionedBoxModel() const { return isRelativelyPositioned(); }
ALWAYS_INLINE bool RenderBoxModelObject::isStickilyPositionedBoxModel() const { return isStickilyPositioned(); }
ALWAYS_INLINE bool RenderBoxModelObject::isRenderViewBoxModel() const { return isRenderView(); }
ALWAYS_INLINE bool RenderBoxModelObject::isMultiColumnFlowBoxModel() const { return isRenderMultiColumnFlow(); }
ALWAYS_INLINE const RenderBlock* RenderBoxModelObject::asRenderBlockBoxModel() const { return dynamicDowncast<RenderBlock>(*this); }
ALWAYS_INLINE const RenderBlockFlow* RenderBoxModelObject::asRenderBlockFlowBoxModel() const { return dynamicDowncast<RenderBlockFlow>(*this); }

ALWAYS_INLINE bool RenderView::documentPrintingForView() const { return document().printing(); }
ALWAYS_INLINE bool RenderView::isHorizontalView() const { return isHorizontalWritingMode(); }
ALWAYS_INLINE bool RenderView::isBlockFlippedView() const { return writingMode().isBlockFlipped(); }
ALWAYS_INLINE float RenderView::usedZoomForView() const { return style().usedZoom(); }

} // namespace WebCore
