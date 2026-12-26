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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.Color
import WebCore_Private.Core.CompositeOperation
import WebCore_Private.Core.DisplayListRecorder
import WebCore_Private.Core.DisplayListRecorderImpl
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.GraphicsTypes

extension WebCore.DisplayList {
    @cxx
    @implementation
    static func inverseMappedRect(_ transform: WebCore.AffineTransform, _ rect: WebCore.FloatRect) -> WebCore.FloatRect {
        // If the CTM is not invertible, return the original rect.
        // This matches CGRectApplyInverseAffineTransform behavior.
        guard let inverse = transform.inverse().value else {
            return rect
        }
        return inverse.mapRect(rect)
    }
}

extension WebCore.DisplayList {
    /// Recorder::updateStateForSave(): the changes are recorded, then the state is saved, and what the state has committed so far
    /// starts over.
    @cxx
    @implementation
    static func updateStateForSaveOfRecorder(
        _ recorder: WebCore.DisplayList.LentRecorder,
        _ purpose: WebCore.GraphicsContextState.Purpose
    ) {
        assert(purpose == .SaveRestore)
        recorder.appendStateChangeItemIfNecessary()
        recorder.saveBase(purpose)
        recorder.clearCommittedChanges()
    }

    /// Recorder::updateStateForRestore(): the changes are recorded, then the state is restored, and the committed state takes the
    /// properties that the save level had committed.
    @cxx
    @implementation
    static func updateStateForRestoreOfRecorder(
        _ recorder: WebCore.DisplayList.LentRecorder,
        _ purpose: WebCore.GraphicsContextState.Purpose
    ) -> Bool {
        if !recorder.canRestore(purpose) {
            return false
        }
        assert(purpose == .SaveRestore)
        recorder.appendStateChangeItemIfNecessary()
        let committedChanges = recorder.committedChanges()
        _ = recorder.restoreBase(purpose)
        recorder.takeCommittedProperties(committedChanges)
        return true
    }

    /// Recorder::updateStateForRestoreTransform(): restores the state, which restores the CTM, and not the context's
    /// restoreTransform(), whose virtual setCTM() would record the CTM as an absolute value.
    @cxx
    @implementation
    static func updateStateForRestoreTransformOfRecorder(_ recorder: WebCore.DisplayList.LentRecorder) -> Bool {
        if !recorder.canRestore(.Transform) {
            return false
        }
        _ = recorder.restoreBase(.Transform)
        return true
    }

    /// Recorder::updateStateForBeginTransparencyLayer(float): the layer begins in the context, the changes are recorded, and the state
    /// is saved for the layer, whose properties it commits as a whole.
    @cxx
    @implementation
    static func updateStateForBeginTransparencyLayerOfRecorder(_ recorder: WebCore.DisplayList.LentRecorder, _ opacity: Float) {
        recorder.beginTransparencyLayerBase(opacity)
        recorder.appendStateChangeItemIfNecessary()
        recorder.saveBase(.TransparencyLayer)
        recorder.pushStateForTransparencyLayer()
    }

    /// Recorder::updateStateForBeginTransparencyLayer(CompositeOperator, BlendMode), as above.
    @cxx
    @implementation
    static func updateStateForBeginCompositedTransparencyLayerOfRecorder(
        _ recorder: WebCore.DisplayList.LentRecorder,
        _ compositeOperator: WebCore.CompositeOperator,
        _ blendMode: WebCore.BlendMode
    ) {
        recorder.beginTransparencyLayerBase(compositeOperator, blendMode)
        recorder.appendStateChangeItemIfNecessary()
        recorder.saveBase(.TransparencyLayer)
        recorder.pushStateForTransparencyLayer()
    }

    /// Recorder::updateStateForEndTransparencyLayer(): the layer ends in the context, the changes are recorded, and the state is
    /// restored, the committed state taking the properties the layer had committed.
    @cxx
    @implementation
    static func updateStateForEndTransparencyLayerOfRecorder(_ recorder: WebCore.DisplayList.LentRecorder) -> Bool {
        if !recorder.canRestore(.TransparencyLayer) {
            return false
        }
        recorder.endTransparencyLayerBase()
        recorder.appendStateChangeItemIfNecessary()
        let committedChanges = recorder.committedChanges()
        _ = recorder.restoreBase(.TransparencyLayer)
        recorder.takeCommittedProperties(committedChanges)
        return true
    }
}

extension WebCore.DisplayList {
    /// RecorderImpl::appendStateChangeItemIfNecessary(): what the state changed since the last item is recorded as one item.
    ///
    /// Changes of the brushes and the stroke thickness alone, with brushes that are plain colors, are recorded as the inline items that
    /// hold the colors and the thickness, and the others as the whole state.
    @cxx
    @implementation
    static func appendStateChangeItemIfNecessaryOfRecorderImpl(_ recorder: WebCore.DisplayList.LentRecorderImpl) {
        let changes = recorder.computeStateChanges()
        if changes.isEmpty() {
            return
        }

        func recordFullItem() {
            recorder.appendState()
            recorder.commitStateChanges(changes)
        }

        if !recorder.changesAreBasic(changes) {
            recordFullItem()
            return
        }
        var fillColor: WebCore.PackedColor.RGBA?
        if changes.contains(.FillBrush) {
            fillColor = Optional(fromCxx: recorder.fillPackedColor())
            if fillColor == nil {
                recordFullItem()
                return
            }
        }
        var strokeColor: WebCore.PackedColor.RGBA?
        if changes.contains(.StrokeBrush) {
            strokeColor = Optional(fromCxx: recorder.strokePackedColor())
            if strokeColor == nil {
                recordFullItem()
                return
            }
        }
        let strokeThickness: Float? = changes.contains(.StrokeThickness) ? recorder.strokeThickness() : nil

        if let fillColor {
            recorder.appendInlineFillColor(fillColor)
        }
        if strokeColor != nil || strokeThickness != nil {
            recorder.appendInlineStroke(
                strokeColor != nil,
                strokeColor ?? WebCore.PackedColor.RGBA(0),
                strokeThickness != nil,
                strokeThickness ?? 0
            )
        }
        recorder.commitStateChanges(changes)
    }
}

/// SetInlineStroke::apply(): sets the stroke color and the stroke thickness that the item has.
///
/// `color` is borrowed. It is the temporary of `color.value_or(Color { })` in SetInlineStroke::apply()'s call,
/// which lives to the end of that call. setStrokeColor() copies the Color into the context's state and does not keep the
/// borrow, and nothing else can reach the temporary.
@_expose(Cxx)
func setInlineStrokeApply(
    _ context: borrowing WebCore.GraphicsContextView,
    _ hasColor: Bool,
    _ color: borrowing WebCore.Color,
    _ hasThickness: Bool,
    _ thickness: Float
) {
    if hasColor {
        context.setStrokeColor(color)
    }
    if hasThickness {
        context.setStrokeThickness(thickness)
    }
}

/// Recorder::commitStateChanges(): the changes are written out to the recording, so the committed state takes them and the state
/// knows their values until the enclosing save() is restored.
///
/// `committedState` is Recorder::m_committedState and `state` is GraphicsContext::m_state, both members of the
/// recorder that called, which owns them and passes them by reference. The calls Swift makes here are copyPropertiesFrom() and
/// three setters of GraphicsContextState, none of which reaches the recorder, its context or a callback, so nothing but this
/// function reaches either argument until it returns. This function does no saveBase() or restoreBase(), which reassign m_state.
@_expose(Cxx)
func commitRecordedStateChanges(
    _ committedState: inout WebCore.GraphicsContextState,
    _ state: inout WebCore.GraphicsContextState,
    _ changes: WebCore.GraphicsContextState.ChangeFlags
) {
    committedState.copyPropertiesFrom(state, changes)
    state.addCommittedChanges(changes)
    // These properties have now been written out, so their value in the target is known until the enclosing save() is
    // restored.
    state.markDeterminate(changes)
    state.didApplyChanges()
}

#endif // ENABLE_WEBCORE_SWIFT
