/*
* Copyright (C) 2022 Apple Inc. All rights reserved.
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

#include "FloatRect.h"
#include "ScrollTypes.h"
#include "ScrollableArea.h"
#include <wtf/ApproximateTime.h>
#include <wtf/CheckedRef.h>
#include <wtf/Markable.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/WeakPtr.h>
#include <wtf/text/TextStream.h>

namespace WebCore {

class Document;
class LocalFrameView;
class RenderBox;
class RenderElement;
class RenderObject;
class ScrollableArea;
class WeakPtrImplWithEventTargetData;

enum class AnchorSearchStatus : uint8_t {
    // Exclude this node from anchoring.
    Exclude,
    // Check children; if no anchor found, keep traversing later siblings.
    Continue,
    // Check children; if no anchor found, choose this node.
    Constrain,
    // Choose this node.
    Choose,
};

class ScrollAnchoringController : public CanMakeCheckedPtr<ScrollAnchoringController> {
    WTF_MAKE_TZONE_ALLOCATED(ScrollAnchoringController);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(ScrollAnchoringController);
public:
    explicit ScrollAnchoringController(ScrollableArea&);
    ~ScrollAnchoringController();

    bool shouldMaintainScrollAnchor() const;

    void scrollPositionDidChange();
    void scrollerDidLayout();

    void clearAnchor(bool includeAncestors = false);
    void updateBeforeLayout();
    void adjustScrollPositionForAnchoring();

    NODELETE void willDispatchScrollEvent();
    NODELETE void didDispatchScrollEvent();

    NODELETE void notifyChildHadSuppressingStyleChange(RenderElement&);

    bool hasAnchorElement() const { return !!m_anchorObject; }

    // These nest.
    NODELETE void startSuppressingScrollAnchoring();
    NODELETE void stopSuppressingScrollAnchoring();

    // Public for Embedded Swift, which serializes the Swift that uses it and cannot refer to a private C++ type there.
    class DisablementHeuristic {
    public:
        bool disabledByHeuristic(IntSize adjustment);
        NODELETE void reset();

    private:
        Markable<ApproximateTime> m_nextEnablementTime;

        Markable<ApproximateTime> m_samplingStartTime;
        float m_accumulatedAdjustment { 0 };
        unsigned m_samplingAdjustmentCount { 0 };
    };

private:
    static bool isViableStatus(AnchorSearchStatus status)
    {
        return status == AnchorSearchStatus::Constrain || status == AnchorSearchStatus::Choose;
    }

    NODELETE LocalFrameView& frameView() const;

    bool findPriorityCandidate(Document&);

    AnchorSearchStatus examineAnchorCandidate(RenderObject&) const;
    AnchorSearchStatus examinePriorityCandidate(RenderElement&) const;

    AnchorSearchStatus findAnchorInOutOfFlowObjects(RenderObject&);
    AnchorSearchStatus findAnchorRecursive(RenderObject*);

    NODELETE RenderBox* scrollableAreaBox() const;

public:
    // Public for Embedded Swift, which serializes the Swift that uses it and cannot refer to a private C++ type there.
    struct Rects {
        FloatRect boundsRelativeToScrolledContent;
        FloatRect scrollerContentsVisibleRect;
    };

    enum class RespectScrollPadding : bool { No, Yes };
private:
    Rects computeScrollerRelativeRects(RenderObject&, RespectScrollPadding) const;

    FloatPoint computeOffsetFromOwningScroller(RenderObject&, RenderBox& scrollerBox) const;

    void invalidate();
    void chooseAnchorElement(Document&, RenderBox& scrollerBox);
    NODELETE bool anchoringSuppressedByStyleChange() const;
    void updateScrollableAreaRegistration();

    // Swift imports ScrollableArea as a value type, so it reaches the owning scrollable area through these.
    ScrollPosition owningScrollPosition() const { return m_owningScrollableArea->scrollPosition(); }
    ScrollPosition owningConstrainedScrollPosition(ScrollPosition position) const { return m_owningScrollableArea->constrainedScrollPosition(position); }
    ScrollType owningScrollType() const { return m_owningScrollableArea->currentScrollType(); }
    bool owningScrollableAreaIsScrollView() const { return m_owningScrollableArea->isScrollView(); }
    bool owningScrollableAreaIsRenderLayer() const { return m_owningScrollableArea->isRenderLayer(); }
    void queueForScrollPositionUpdate();
    void scrollOwningScrollableArea(ScrollPosition, FloatSize originalScrollDelta);

    // Swift has no address of a foreign reference to log.
    void writeAddress(TextStream& ts) const { ts << this; }

    // Swift cannot read RenderStyle or Quirks, or downcast to RenderBlockFlow.
    static bool hasOverflowAnchorNone(const RenderElement&);
    static bool shouldDisableScrollAnchoringQuirk(const RenderBox&);
    static bool shouldDescendIntoObjectWithEmptyLayoutOverflow(const RenderObject&);

    // Swift finds FrameView::frame(), not the LocalFrame& override, so it cannot reach the frame's document.
    Document* frameDocument() const;

    // Swift emits dynamic exclusivity checks when reading or writing fields of a shared reference directly;
    // reach these main-thread members through inline accessors instead.
    ALWAYS_INLINE RenderObject* anchorObjectField() const { return m_anchorObject.get(); }
    ALWAYS_INLINE void setAnchorObjectField(RenderObject* object) { m_anchorObject = object; }
    ALWAYS_INLINE FloatPoint lastAnchorOffsetField() const { return m_lastAnchorOffset; }
    ALWAYS_INLINE void setLastAnchorOffsetField(FloatPoint offset) { m_lastAnchorOffset = offset; }
    ALWAYS_INLINE void clearAnchorFields() { m_anchorObject = nullptr; m_lastAnchorOffset = { }; }
    ALWAYS_INLINE bool isUpdatingScrollPositionForAnchoringField() const { return m_isUpdatingScrollPositionForAnchoring; }
    ALWAYS_INLINE void setIsUpdatingScrollPositionForAnchoringField(bool value) { m_isUpdatingScrollPositionForAnchoring = value; }
    ALWAYS_INLINE bool exchangeIsUpdatingScrollPositionForAnchoringField(bool value) { return std::exchange(m_isUpdatingScrollPositionForAnchoring, value); }
    ALWAYS_INLINE bool isQueuedForScrollPositionUpdateField() const { return m_isQueuedForScrollPositionUpdate; }
    ALWAYS_INLINE void setIsQueuedForScrollPositionUpdateField(bool value) { m_isQueuedForScrollPositionUpdate = value; }
    ALWAYS_INLINE bool exchangeIsQueuedForScrollPositionUpdateField(bool value) { return std::exchange(m_isQueuedForScrollPositionUpdate, value); }
    ALWAYS_INLINE bool isAnchoringSuppressedByStyleChangeField() const { return m_anchoringSuppressedByStyleChange; }
    ALWAYS_INLINE void setAnchoringSuppressedByStyleChangeField(bool value) { m_anchoringSuppressedByStyleChange = value; }
    ALWAYS_INLINE unsigned inScrollEventCountField() const { return m_inScrollEventCount; }
    ALWAYS_INLINE void incrementInScrollEventCountField() { ++m_inScrollEventCount; }
    ALWAYS_INLINE void decrementInScrollEventCountField() { ASSERT(m_inScrollEventCount); --m_inScrollEventCount; }
    ALWAYS_INLINE unsigned suppressionCountField() const { return m_suppressionCount; }
    ALWAYS_INLINE void incrementSuppressionCountField() { ++m_suppressionCount; }
    ALWAYS_INLINE void decrementSuppressionCountField() { ASSERT(m_suppressionCount); --m_suppressionCount; }
    ALWAYS_INLINE void resetDisablementHeuristicField() { m_disablementHeuristic.reset(); }
    ALWAYS_INLINE bool disabledByHeuristicField(IntSize adjustment) { return m_disablementHeuristic.disabledByHeuristic(adjustment); }

    CheckedRef<ScrollableArea> m_owningScrollableArea;
    SingleThreadWeakPtr<RenderObject> m_anchorObject;
    FloatPoint m_lastAnchorOffset;

    DisablementHeuristic m_disablementHeuristic;

    bool m_isUpdatingScrollPositionForAnchoring { false };
    bool m_isQueuedForScrollPositionUpdate { false };
    bool m_anchoringSuppressedByStyleChange { false };
    unsigned m_inScrollEventCount { 0 };
    unsigned m_suppressionCount { 0 };
} SWIFT_SHARED_REFERENCE(.incrementCheckedPtrCount, .decrementCheckedPtrCount) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT SWIFT_PRIVATE_FILEID("WebCore/ScrollAnchoringController.swift");

} // namespace WebCore
