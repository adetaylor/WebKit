// Copyright (C) 2012, 2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private

// Can be used while walking the Renderer tree to cache data about offsets and transforms.
struct RenderGeometryMapStorage: ~Copyable {
    // Stores data about how to map from one renderer to its container (transforms live out-of-line).
    // Renderers that own a RenderLayer are identified by their UniqueOwner `layerOwnerHandle` (`UInt64`, zero
    // retain/release traffic on layered steps, and recoverable via `RenderLayer.fromOwnerHandle` when a non-uniform
    // step requires `mapLocalToContainer`). Only unlayered steps retain `unlayeredRenderer` via `CheckedPtr`.
    struct Step {
        var layerOwnerHandle: UInt64
        var unlayeredRenderer: WebCore.RenderObject?
        var offset: WebCore.LayoutSize
        // Index into `transforms`, or -1 when there is no transform.
        var transformIndex: Int32
        var isRenderView: Bool
        var accumulatingTransform: Bool
        // Mapping depends on the input point, e.g. because of CSS columns.
        var isNonUniform: Bool
        var isFixedPosition: Bool
        var hasTransform: Bool
    }

    private var insertionPosition: Int? = nil
    private var nonUniformStepsCount: Int = 0
    private var transformedStepsCount: Int = 0
    private var fixedStepsCount: Int = 0
    private var mapping = UniqueArray<Step>(capacity: 32)
    private var transforms = UniqueArray<WebCore.TransformationMatrix>()
    private var freeTransformIndices = UniqueArray<Int32>()
    private var accumulatedOffset = WebCore.LayoutSize()
    var mapCoordinatesFlagsRaw: UInt8

    init(flags: UInt8 = WebCore.MapCoordinatesMode.UseTransforms.rawValue) {
        self.mapCoordinatesFlagsRaw = flags
    }

    private var hasNonUniformStep: Bool { nonUniformStepsCount != 0 }
    private var hasTransformStep: Bool { transformedStepsCount != 0 }
    private var hasFixedPositionStep: Bool { fixedStepsCount != 0 }

    borrowing func isEmpty() -> Bool {
        mapping.isEmpty
    }

    borrowing func firstRendererIsRenderView() -> Bool {
        !mapping.isEmpty && mapping[0].isRenderView
    }

    @inline(always)
    mutating func beginInsertion() -> Int? {
        let previous = insertionPosition
        insertionPosition = mapping.count
        return previous
    }

    @inline(always)
    mutating func endInsertion(_ previous: Int?) {
        insertionPosition = previous
    }

    @inline(always)
    mutating func beginFlags(_ respectTransforms: Bool) -> UInt8 {
        let previous = mapCoordinatesFlagsRaw
        if !respectTransforms {
            mapCoordinatesFlagsRaw &= ~WebCore.MapCoordinatesMode.UseTransforms.rawValue
        }
        return previous
    }

    @inline(always)
    mutating func endFlags(_ previous: UInt8) {
        mapCoordinatesFlagsRaw = previous
    }

    private mutating func appendTransform(_ transform: WebCore.TransformationMatrix) -> Int32 {
        if let freeIndex = freeTransformIndices.popLast() {
            transforms[Int(freeIndex)] = transform
            return freeIndex
        }
        let index = Int32(transforms.count)
        transforms.append(transform)
        return index
    }

    @inline(always)
    borrowing func absoluteRect(_ rect: WebCore.FloatRect) -> WebCore.FloatRect {
        mapToContainer(rect, nil).boundingBox()
    }

    @inline(always)
    private borrowing func stepRenderer(_ step: Step) -> WebCore.RenderObject? {
        if step.layerOwnerHandle != 0 {
            return WebCore.RenderLayer.fromOwnerHandle(step.layerOwnerHandle)?.renderer()
        }
        return step.unlayeredRenderer
    }

    @inline(always)
    private borrowing func stepMatchesTarget(
        _ step: Step,
        targetOwnerHandle: UInt64,
        targetContainer: borrowing WebCore.RenderLayerModelObject?
    ) -> Bool {
        if targetOwnerHandle != 0 {
            return step.layerOwnerHandle == targetOwnerHandle
        }
        guard let target = copy targetContainer else {
            return false
        }
        return step.layerOwnerHandle == 0 && WebCore.RenderObject.isSameRenderer(step.unlayeredRenderer, target)
    }

    private borrowing func mapToContainer(
        _ transformState: WebCore.TransformStateView,
        _ container: borrowing WebCore.RenderLayerModelObject?
    ) {
        // If the mapping includes something like columns or flipped writing-mode, we have to go via renderers.
        if hasNonUniformStep {
            if !mapping.isEmpty, let lastRenderer = stepRenderer(mapping[mapping.count &- 1]) {
                let flags = mapCoordinatesFlagsRaw | WebCore.MapCoordinatesMode.ApplyContainerFlip.rawValue
                WebCore.RenderGeometryMapBridge.mapLocalToContainer(lastRenderer, copy container, transformState, flags)
            }
            return
        }

        let hasTarget = (copy container) != nil
        let targetOwnerHandle: UInt64 = (copy container)?.layerOwnerHandleForSwift() ?? 0
        var inFixed = false
        var foundContainer =
            !hasTarget
            || (!mapping.isEmpty && stepMatchesTarget(mapping[0], targetOwnerHandle: targetOwnerHandle, targetContainer: container))

        var i = mapping.count
        while i > 0 {
            i &-= 1

            // If container is the RenderView (step 0) we want to apply its scroll offset.
            if i > 0 && stepMatchesTarget(mapping[i], targetOwnerHandle: targetOwnerHandle, targetContainer: container) {
                foundContainer = true
                break
            }

            let step = mapping[i]
            let stepHasTransform = step.hasTransform
            let stepIsFixedPosition = step.isFixedPosition
            let stepTransformIndex = step.transformIndex

            // If this box has a transform, it acts as a fixed position container
            // for fixed descendants, which prevents the propagation of 'fixed'
            // unless the layer itself is also fixed position.
            if i > 0 && stepHasTransform && !stepIsFixedPosition {
                inFixed = false
            } else if stepIsFixedPosition {
                inFixed = true
            }

            if i == 0 {
                // The root gets special treatment for fixed position
                if inFixed {
                    let offset = step.offset
                    transformState.move(offset.width(), offset.height(), WebCore.TransformState.FlattenTransform)
                }

                // A null container indicates mapping through the RenderView, so including its transform (the page scale).
                if !hasTarget && stepTransformIndex >= 0 {
                    transformState.applyTransform(
                        transforms[Int(stepTransformIndex)],
                        WebCore.TransformState.FlattenTransform
                    )
                }
            } else {
                let accumulate: WebCore.TransformState.TransformAccumulation =
                    step.accumulatingTransform
                    ? WebCore.TransformState.AccumulateTransform
                    : WebCore.TransformState.FlattenTransform
                if stepTransformIndex >= 0 {
                    transformState.applyTransform(transforms[Int(stepTransformIndex)], accumulate)
                } else {
                    let offset = step.offset
                    transformState.move(offset.width(), offset.height(), accumulate)
                }
            }
        }

        assert(foundContainer)
    }

    borrowing func mapToContainer(
        _ point: WebCore.FloatPoint,
        _ container: borrowing WebCore.RenderLayerModelObject?
    ) -> WebCore.FloatPoint {
        let hasTarget = (copy container) != nil
        let targetOwnerHandle: UInt64 = (copy container)?.layerOwnerHandleForSwift() ?? 0
        if !hasFixedPositionStep && !hasTransformStep && !hasNonUniformStep
            && (!hasTarget
                || (!mapping.isEmpty
                    && stepMatchesTarget(mapping[0], targetOwnerHandle: targetOwnerHandle, targetContainer: container)))
        {
            var result = point
            result.move(WebCore.FloatSize(accumulatedOffset.width().toFloat(), accumulatedOffset.height().toFloat()))
            return result
        }

        var transformState = WebCore.TransformState(WebCore.TransformState.ApplyTransformDirection, point)
        let view = WebCore.TransformStateView(&transformState)
        mapToContainer(view, container)
        return view.mappedPoint()
    }

    borrowing func mapToContainer(
        _ rect: WebCore.FloatRect,
        _ container: borrowing WebCore.RenderLayerModelObject?
    ) -> WebCore.FloatQuad {
        let hasTarget = (copy container) != nil
        let targetOwnerHandle: UInt64 = (copy container)?.layerOwnerHandleForSwift() ?? 0
        if !hasFixedPositionStep && !hasTransformStep && !hasNonUniformStep
            && (!hasTarget
                || (!mapping.isEmpty
                    && stepMatchesTarget(mapping[0], targetOwnerHandle: targetOwnerHandle, targetContainer: container)))
        {
            var result = WebCore.FloatQuad(rect)
            result.move(WebCore.FloatSize(accumulatedOffset.width().toFloat(), accumulatedOffset.height().toFloat()))
            return result
        }

        var transformState = WebCore.TransformState(
            WebCore.TransformState.ApplyTransformDirection,
            rect.center(),
            WebCore.FloatQuad(rect)
        )
        let view = WebCore.TransformStateView(&transformState)
        mapToContainer(view, container)
        return view.mappedQuad()
    }

    @inline(never)
    private mutating func insertStepSlow(_ step: Step, at index: Int) {
        mapping.append(step)
        var idx = mapping.count &- 1
        while idx > index {
            let prev = idx &- 1
            let tmp = mapping[idx]
            mapping[idx] = mapping[prev]
            mapping[prev] = tmp
            idx = prev
        }
    }

    mutating func push(
        _ renderer: borrowing WebCore.RenderObject?,
        _ offsetFromContainer: WebCore.LayoutSize,
        isRenderView: Bool,
        accumulatingTransform: Bool = false,
        isNonUniform: Bool = false,
        isFixedPosition: Bool = false,
        hasTransform: Bool = false,
        appendToEnd: Bool = false
    ) {
        guard let insertIndex = insertionPosition else {
            preconditionFailure("RenderGeometryMap: push called without active insertion position")
        }

        let ownerHandle = WebCore.RenderObject.layerOwnerHandleIfLayered(copy renderer)
        let step = Step(
            layerOwnerHandle: ownerHandle,
            unlayeredRenderer: ownerHandle == 0 ? (copy renderer) : nil,
            offset: offsetFromContainer,
            transformIndex: -1,
            isRenderView: isRenderView,
            accumulatingTransform: accumulatingTransform,
            isNonUniform: isNonUniform,
            isFixedPosition: isFixedPosition,
            hasTransform: hasTransform
        )
        if appendToEnd || insertIndex == mapping.count {
            mapping.append(step)
        } else {
            insertStepSlow(step, at: insertIndex)
        }
        stepInserted(
            isRenderView: isRenderView,
            offset: offsetFromContainer,
            isNonUniform: isNonUniform,
            hasStepTransform: false,
            isFixedPosition: isFixedPosition
        )
    }

    mutating func push(
        _ renderer: borrowing WebCore.RenderObject?,
        _ transform: WebCore.TransformationMatrix,
        isRenderView: Bool,
        accumulatingTransform: Bool = false,
        isNonUniform: Bool = false,
        isFixedPosition: Bool = false,
        hasTransform: Bool = false,
        appendToEnd: Bool = false
    ) {
        guard let insertIndex = insertionPosition else {
            preconditionFailure("RenderGeometryMap: push called without active insertion position")
        }

        let stepOffset: WebCore.LayoutSize
        let stepTransformIndex: Int32
        if !transform.isIntegerTranslation() {
            stepOffset = WebCore.LayoutSize()
            stepTransformIndex = appendTransform(transform)
        } else {
            stepOffset = WebCore.LayoutSize(WebCore.LayoutUnit(transform.e()), WebCore.LayoutUnit(transform.f()))
            stepTransformIndex = -1
        }

        let ownerHandle = WebCore.RenderObject.layerOwnerHandleIfLayered(copy renderer)
        let step = Step(
            layerOwnerHandle: ownerHandle,
            unlayeredRenderer: ownerHandle == 0 ? (copy renderer) : nil,
            offset: stepOffset,
            transformIndex: stepTransformIndex,
            isRenderView: isRenderView,
            accumulatingTransform: accumulatingTransform,
            isNonUniform: isNonUniform,
            isFixedPosition: isFixedPosition,
            hasTransform: hasTransform
        )
        if appendToEnd || insertIndex == mapping.count {
            mapping.append(step)
        } else {
            insertStepSlow(step, at: insertIndex)
        }
        stepInserted(
            isRenderView: isRenderView,
            offset: stepOffset,
            isNonUniform: isNonUniform,
            hasStepTransform: stepTransformIndex >= 0,
            isFixedPosition: isFixedPosition
        )
    }

    mutating func pushView(
        _ view: borrowing WebCore.RenderObject?,
        _ scrollOffset: WebCore.LayoutSize,
        _ transform: WebCore.TransformationMatrix? = nil,
        appendToEnd: Bool = false
    ) {
        guard let insertIndex = insertionPosition else {
            preconditionFailure("RenderGeometryMap: pushView called without active insertion position")
        }

        let stepTransformIndex: Int32 =
            if let transform {
                appendTransform(transform)
            } else {
                -1
            }

        let isView = (copy view) != nil
        let ownerHandle = WebCore.RenderObject.layerOwnerHandleIfLayered(copy view)
        let step = Step(
            layerOwnerHandle: ownerHandle,
            unlayeredRenderer: ownerHandle == 0 ? (copy view) : nil,
            offset: scrollOffset,
            transformIndex: stepTransformIndex,
            isRenderView: isView,
            accumulatingTransform: false,
            isNonUniform: false,
            isFixedPosition: false,
            hasTransform: stepTransformIndex >= 0
        )
        if appendToEnd || insertIndex == mapping.count {
            mapping.append(step)
        } else {
            insertStepSlow(step, at: insertIndex)
        }
        stepInserted(
            isRenderView: isView,
            offset: scrollOffset,
            isNonUniform: false,
            hasStepTransform: stepTransformIndex >= 0,
            isFixedPosition: false
        )
    }

    mutating func pushRenderFragmentedFlow(_ fragmentedFlow: borrowing WebCore.RenderObject?, isRenderView: Bool) {
        let ownerHandle = WebCore.RenderObject.layerOwnerHandleIfLayered(copy fragmentedFlow)
        let step = Step(
            layerOwnerHandle: ownerHandle,
            unlayeredRenderer: ownerHandle == 0 ? (copy fragmentedFlow) : nil,
            offset: WebCore.LayoutSize(),
            transformIndex: -1,
            isRenderView: isRenderView,
            accumulatingTransform: false,
            isNonUniform: false,
            isFixedPosition: false,
            hasTransform: false
        )
        mapping.append(step)
        stepInserted(
            isRenderView: isRenderView,
            offset: WebCore.LayoutSize(),
            isNonUniform: false,
            hasStepTransform: false,
            isFixedPosition: false
        )
    }

    mutating func pushMappingsToAncestor(
        _ layerArg: WebCore.RenderLayer,
        _ ancestorLayer: WebCore.RenderLayer?,
        _ respectTransforms: Bool = true
    ) {
        guard let ancestorLayer else {
            assert(isEmpty())
            pushMappingsToAncestorElementSwift(layerArg.renderer().view(), nil)

            let previousInsertionPosition = beginInsertion()
            defer { endInsertion(previousInsertionPosition) }

            var layer = layerArg
            while let parent = layer.parent() {
                pushMappingsToAncestor(layer, parent, respectTransforms)
                layer = parent
            }
            assert(firstRendererIsRenderView())
            return
        }

        let previousFlags = beginFlags(respectTransforms)
        defer { endFlags(previousFlags) }

        let renderer = layerArg.renderer()
        let ancestorRenderer = ancestorLayer.renderer()

        // Visit the ancestor chain in C++ to detect flipped blocks or transforms without crossing into Swift per step.
        if WebCore.canMapBetweenRenderersViaLayersForSwift(renderer, ancestorRenderer) {
            let layerOffset = layerArg.offsetFromAncestorSwift(ancestorLayer, WebCore.RenderLayer.DontAdjustForColumns)

            // The RenderView must be pushed first.
            if isEmpty() {
                assert(ancestorRenderer.isRenderView())
                pushMappingsToAncestorElementSwift(ancestorRenderer, nil)
            }

            let previousInsertionPosition = beginInsertion()
            defer { endInsertion(previousInsertionPosition) }
            push(
                renderer,
                layerOffset,
                isRenderView: renderer.isRenderView(),
                accumulatingTransform: true,
                isNonUniform: false,
                isFixedPosition: false,
                hasTransform: false
            )
            return
        }

        pushMappingsToAncestorElementSwift(renderer, ancestorRenderer)
    }

    private mutating func pushBoxModelOntoGeometryMap(
        _ current: WebCore.RenderElement,
        _ repaintContainer: WebCore.RenderLayerModelObject?,
        _ container: WebCore.RenderElement,
        _ containerSkipped: Bool,
        appendToEnd: Bool
    ) {
        let isFixedPos = current.isFixedPositioned()
        var adjustmentForSkippedAncestor = WebCore.LayoutSize()
        if containerSkipped, let rc = copy repaintContainer {
            let delta = rc.offsetFromAncestorContainerSwift(container)
            adjustmentForSkippedAncestor = WebCore.LayoutSize(
                WebCore.LayoutUnit() - delta.width(),
                WebCore.LayoutUnit() - delta.height()
            )
        }

        let offsetDependsOnPoint =
            (container.isRenderBox() && container.writingMode().isBlockFlipped())
            || container.isRenderFragmentedFlow()
        var containerOffset = current.offsetFromContainerSwift(container, WebCore.LayoutPoint())

        let preserve3D = current.participatesInPreserve3DSwift()
        let useTransforms = (mapCoordinatesFlagsRaw & WebCore.MapCoordinatesMode.UseTransforms.rawValue) != 0
        let isView = current.isRenderView()
        if useTransforms && current.shouldUseTransformFromContainerSwift(container) {
            var transform = WebCore.TransformationMatrix()
            current.computeTransformFromContainerSwift(containerOffset, into: &transform)
            if !adjustmentForSkippedAncestor.isZero() {
                transform.translateRightBy(
                    adjustmentForSkippedAncestor.width().toDouble(),
                    adjustmentForSkippedAncestor.height().toDouble()
                )
            }
            push(
                current,
                transform,
                isRenderView: isView,
                accumulatingTransform: preserve3D,
                isNonUniform: offsetDependsOnPoint,
                isFixedPosition: isFixedPos,
                hasTransform: current.isTransformed(),
                appendToEnd: appendToEnd
            )
        } else {
            containerOffset = containerOffset + adjustmentForSkippedAncestor
            push(
                current,
                containerOffset,
                isRenderView: isView,
                accumulatingTransform: preserve3D,
                isNonUniform: offsetDependsOnPoint,
                isFixedPosition: isFixedPos,
                hasTransform: current.isTransformed(),
                appendToEnd: appendToEnd
            )
        }
    }

    fileprivate mutating func pushNonSVGMappingToContainer(
        _ current: WebCore.RenderElement,
        _ ancestorRenderer: WebCore.RenderLayerModelObject?,
        appendToEnd: Bool
    ) -> WebCore.RenderElement? {
        if current.isRenderView(), let renderView = current.asRenderView() {
            assert(ancestorRenderer == nil || WebCore.isSameLayerModelContainer(ancestorRenderer, current))
            let scrollPosition = renderView.frameView().scrollPositionRespectingCustomFixedPosition()
            let scrollOffset = WebCore.toLayoutSize(scrollPosition)
            if ancestorRenderer == nil && current.shouldUseTransformFromContainerSwift(nil) {
                pushView(current, scrollOffset, renderView.transformFromContainerForViewSwift(), appendToEnd: appendToEnd)
            } else {
                pushView(current, scrollOffset, nil, appendToEnd: appendToEnd)
            }
            return nil
        }

        if current.isRenderBoxModelObject() {
            assert(!WebCore.isSameLayerModelContainer(ancestorRenderer, current))
            var ancestorSkipped = false
            guard let container = current.containerSwift(ancestorRenderer, &ancestorSkipped) else {
                return nil
            }
            pushBoxModelOntoGeometryMap(current, ancestorRenderer, container, ancestorSkipped, appendToEnd: appendToEnd)
            return ancestorSkipped ? (copy ancestorRenderer) : container
        }

        assert(!WebCore.isSameLayerModelContainer(ancestorRenderer, current))
        guard let container = parentRendererOfRenderObject(current) else {
            return nil
        }
        var offset = WebCore.LayoutSize()
        if container.isRenderBox(), let box = container.asRenderBox() {
            let scrollPos = box.scrollPositionSwift()
            offset = WebCore.LayoutSize(
                WebCore.LayoutUnit(-scrollPos.x()),
                WebCore.LayoutUnit(-scrollPos.y())
            )
        }
        push(current, offset, isRenderView: false, accumulatingTransform: false, appendToEnd: appendToEnd)
        return container
    }

    @inline(always)
    fileprivate mutating func reverseAppendedSteps(from startIndex: Int) {
        var lo = startIndex
        var hi = mapping.count &- 1
        while lo < hi {
            let tmp = mapping[lo]
            mapping[lo] = mapping[hi]
            mapping[hi] = tmp
            lo &+= 1
            hi &-= 1
        }
    }

    mutating func pushMappingsToAncestorElementSwift(
        _ rendererArg: WebCore.RenderElement?,
        _ ancestorRenderer: WebCore.RenderLayerModelObject?
    ) {
        guard let initialRenderer = rendererArg else {
            return
        }
        let startIndex = mapping.count
        let previousInsertionPosition = beginInsertion()
        defer { endInsertion(previousInsertionPosition) }

        var appendingForReverse = true
        var renderer: WebCore.RenderElement? = initialRenderer
        while let current = renderer {
            if current.isSVGRenderer() || current.isRenderFragmentedFlow() {
                if appendingForReverse {
                    reverseAppendedSteps(from: startIndex)
                    appendingForReverse = false
                }
                renderer = pushSingleMappingViaBridge(current, ancestorRenderer)
            } else {
                renderer = pushNonSVGMappingToContainer(current, ancestorRenderer, appendToEnd: appendingForReverse)
            }
            if renderer == nil || WebCore.RenderObject.isSameRenderer(renderer, ancestorRenderer) {
                break
            }
        }

        if appendingForReverse {
            reverseAppendedSteps(from: startIndex)
        }

        assert(isEmpty() || firstRendererIsRenderView())
    }

    @inline(never)
    private mutating func pushSingleMappingViaBridge(
        _ current: WebCore.RenderElement,
        _ ancestorRenderer: WebCore.RenderLayerModelObject?
    ) -> WebCore.RenderElement? {
        var captured = WebCore.RenderGeometryMapBridge.CapturedStepData()
        let nextRenderer = WebCore.RenderGeometryMapBridge.pushMappingToContainer(
            current,
            ancestorRenderer,
            mapCoordinatesFlagsRaw,
            &captured
        )
        switch captured.kind {
        case .None:
            break
        case .Offset:
            push(
                current,
                captured.offset,
                isRenderView: captured.isRenderView,
                accumulatingTransform: captured.accumulatingTransform,
                isNonUniform: captured.isNonUniform,
                isFixedPosition: captured.isFixedPosition,
                hasTransform: captured.hasTransform
            )
        case .Transform:
            push(
                current,
                captured.transform,
                isRenderView: captured.isRenderView,
                accumulatingTransform: captured.accumulatingTransform,
                isNonUniform: captured.isNonUniform,
                isFixedPosition: captured.isFixedPosition,
                hasTransform: captured.hasTransform
            )
        case .View:
            pushView(
                current,
                captured.offset,
                captured.hasTransform ? captured.transform : nil
            )
        case .FragmentedFlow:
            pushRenderFragmentedFlow(current, isRenderView: captured.isRenderView)
        @unknown default:
            preconditionFailure()
        }
        return nextRenderer
    }

    @inline(always)
    mutating func popMappingsToAncestor(_ ancestorRenderer: borrowing WebCore.RenderLayerModelObject?) {
        assert(!mapping.isEmpty)
        let targetOwnerHandle: UInt64 = (copy ancestorRenderer)?.layerOwnerHandleForSwift() ?? 0
        while !mapping.isEmpty
            && !stepMatchesTarget(
                mapping[mapping.count &- 1],
                targetOwnerHandle: targetOwnerHandle,
                targetContainer: ancestorRenderer
            )
        {
            let removed = mapping.removeLast()
            stepRemoved(removed)
        }
    }

    @inline(always)
    mutating func popMappingsToAncestor(_ ancestorLayer: WebCore.RenderLayer?) {
        guard let ancestorLayer else {
            while !mapping.isEmpty {
                let removed = mapping.removeLast()
                stepRemoved(removed)
            }
            return
        }
        let targetOwnerHandle = ancestorLayer.ownerHandleValue
        assert(targetOwnerHandle != 0)
        while !mapping.isEmpty && mapping[mapping.count &- 1].layerOwnerHandle != targetOwnerHandle {
            let removed = mapping.removeLast()
            stepRemoved(removed)
        }
    }

    @inline(always)
    private mutating func stepInserted(
        isRenderView: Bool,
        offset: WebCore.LayoutSize,
        isNonUniform: Bool,
        hasStepTransform: Bool,
        isFixedPosition: Bool
    ) {
        // RenderView's offset is only applied when we have fixed-positions.
        if !isRenderView {
            accumulatedOffset = accumulatedOffset + offset
        }

        if isNonUniform {
            nonUniformStepsCount &+= 1
        }

        if hasStepTransform {
            transformedStepsCount &+= 1
        }

        if isFixedPosition {
            fixedStepsCount &+= 1
        }
    }

    @inline(always)
    private mutating func stepRemoved(_ step: Step) {
        // RenderView's offset is only applied when we have fixed-positions.
        if !step.isRenderView {
            accumulatedOffset = accumulatedOffset - step.offset
        }

        if step.isNonUniform {
            assert(nonUniformStepsCount > 0)
            nonUniformStepsCount &-= 1
        }

        if step.transformIndex >= 0 {
            assert(transformedStepsCount > 0)
            transformedStepsCount &-= 1
            if transformedStepsCount == 0 {
                transforms.removeAll()
                freeTransformIndices.removeAll()
            } else if Int(step.transformIndex) == transforms.count &- 1 {
                _ = transforms.removeLast()
            } else {
                freeTransformIndices.append(step.transformIndex)
            }
        }

        if step.isFixedPosition {
            assert(fixedStepsCount > 0)
            fixedStepsCount &-= 1
        }
    }
}

// WebCore.RenderGeometryMapBridge names this file in SWIFT_PRIVATE_FILEID: only this file can
// access its private static C++ bridge methods.
extension WebCore.RenderGeometryMapBridge {
    @inline(always)
    fileprivate static func pushMappingToContainer(
        _ renderer: WebCore.RenderElement,
        _ ancestorRenderer: WebCore.RenderLayerModelObject?,
        _ rawFlags: UInt8,
        _ captured: inout WebCore.RenderGeometryMapBridge.CapturedStepData
    ) -> WebCore.RenderElement? {
        callPushMappingToContainer(renderer, ancestorRenderer, rawFlags, &captured)
    }

    @inline(always)
    fileprivate static func mapLocalToContainer(
        _ renderer: WebCore.RenderObject,
        _ container: WebCore.RenderLayerModelObject?,
        _ transformState: WebCore.TransformStateView,
        _ rawFlags: UInt8
    ) {
        mapRendererLocalToContainer(renderer, container, transformState, rawFlags)
    }
}
