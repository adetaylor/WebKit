// Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
// Copyright (C) 2006, 2009, 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
// IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
// OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
// IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
// INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
// NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

extension XPathProgram {
    func evaluateFilter(
        _ expression: XPathExprIndex,
        _ predicates: XPathPoolRange,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        var nodes = evaluate(expression, &context).nodeSetForModification(&context)
        if !nodes.isSorted {
            nodes.nodes = XPathNodeSet.sorted(nodes.nodes)
            nodes.isSorted = true
        }

        for position in 0..<Int(predicates.count) {
            let predicate = self.expression(predicates, position)
            var newNodes = XPathNodeSet()
            context.size = UInt32(nodes.nodes.count)
            context.position = 0

            for node in nodes.nodes {
                context.node = node
                context.position += 1

                if evaluatePredicate(predicate, &context) {
                    newNodes.nodes.append(node)
                }
            }
            nodes = newNodes
        }

        return .nodeSet(nodes)
    }

    // The axes whose nodes are not repeated when the context nodes are not nested.
    @inline(always)
    private func axisKeepsNodesUnique(_ axis: XPathAxis) -> Bool {
        axis == .child || axis == .selfAxis || axis == .descendant || axis == .descendantOrSelf || axis == .attribute
    }

    // A path none of whose steps has a predicate leaves the context node and size alone, and only the position
    // changes, so only that is saved. Otherwise the context is saved whole.
    func evaluateLocationPath(
        isAbsolute: Bool,
        touchesContext: Bool,
        _ stepList: XPathPoolRange,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        // https://www.w3.org/TR/xpath-10/#location-paths
        // "A / by itself selects the root node of the document containing the context node."
        // For a node in a detached or shadow tree, / selects the root of that tree instead, like Firefox.
        // An attribute is in its owner element's tree, so without an owner element there is no root to select.
        guard var contextNode = context.node else {
            preconditionFailure("A location path is evaluated with a context node")
        }
        if isAbsolute {
            if contextNode.nodeType() == .Attribute && WebCore.xpathOwnerElement(contextNode).get() == nil {
                return .nodeSet(XPathNodeSet())
            }
            contextNode = contextNode.xpathTreeRoot
        }

        var nodes = XPathNodeSet()
        if touchesContext {
            let backupContext = context
            evaluatePathSteps(from: contextNode, stepList, &nodes, &context)
            context = backupContext
        } else {
            let backupPosition = context.position
            evaluatePathSteps(from: contextNode, stepList, &nodes, &context)
            context.position = backupPosition
        }
        return .nodeSet(nodes)
    }

    // The steps of a path that starts at one node. The first step goes from that node into the result, and no set
    // of one node is made for it, when its axis cannot repeat a node.
    private func evaluatePathSteps(
        from contextNode: WebCore.Node,
        _ stepList: XPathPoolRange,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        var resultIsSorted = true
        var firstUncheckedStep = 0
        if !stepList.isEmpty {
            let firstStep = step(stepList, 0)
            let axis = steps[Int(firstStep.raw)].axis
            if axisKeepsNodesUnique(axis) {
                // The matches of the only context node are the step's result as they are.
                evaluateStep(firstStep, contextNode, &nodes, &context)
                if !nodes.isSorted && nodes.nodes.count >= 2 {
                    resultIsSorted = false
                }
                nodes.isSorted = true
                // This is a simplified check that can be improved to handle more cases.
                nodes.subtreesAreDisjoint = axis == .child || axis == .selfAxis
                firstUncheckedStep = 1
            }
        }
        if firstUncheckedStep == 0 {
            nodes.nodes.append(contextNode)
        }
        evaluateSteps(stepList, from: firstUncheckedStep, resultIsSorted: resultIsSorted, &nodes, &context)
    }

    func evaluatePath(
        filter: XPathExprIndex,
        locationPath: XPathExprIndex,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        var nodes = evaluate(filter, &context).nodeSetForModification(&context)
        let location = exprs[Int(locationPath.raw)]
        guard location.tag == .locationPath else {
            preconditionFailure("A path's second expression is a location path")
        }
        let resultIsSorted = nodes.isSorted || nodes.nodes.count < 2
        evaluateSteps(location.list, from: 0, resultIsSorted: resultIsSorted, &nodes, &context)
        return .nodeSet(nodes)
    }

    private func evaluateSteps(
        _ stepList: XPathPoolRange,
        from firstStep: Int,
        resultIsSorted startedSorted: Bool,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        var resultIsSorted = startedSorted

        for position in firstStep..<Int(stepList.count) {
            let stepIndex = step(stepList, position)
            let axis = steps[Int(stepIndex.raw)].axis
            let subtreesAreDisjoint = nodes.subtreesAreDisjoint || nodes.nodes.count < 2

            let needToCheckForDuplicateNodes = !subtreesAreDisjoint || !axisKeepsNodesUnique(axis)

            if needToCheckForDuplicateNodes {
                resultIsSorted = false
            }

            var newNodes = XPathNodeSet()
            if !needToCheckForDuplicateNodes && nodes.nodes.count == 1 {
                // The matches of the only context node are the step's result as they are.
                evaluateStep(stepIndex, nodes.nodes[0], &newNodes, &context)
                if !newNodes.isSorted && newNodes.nodes.count >= 2 {
                    resultIsSorted = false
                }
                newNodes.isSorted = true
            } else {
                var newNodesSet = XPathNodeIdentitySet()
                var matches = XPathNodeSet()
                for node in nodes.nodes {
                    matches.nodes.removeAll(keepingCapacity: true)
                    matches.isSorted = true
                    matches.subtreesAreDisjoint = false
                    evaluateStep(stepIndex, node, &matches, &context)

                    if !matches.isSorted && matches.nodes.count >= 2 {
                        resultIsSorted = false
                    }

                    if needToCheckForDuplicateNodes {
                        for match in matches.nodes where newNodesSet.insert(match) {
                            newNodes.nodes.append(match)
                        }
                    } else {
                        newNodes.nodes.append(contentsOf: matches.nodes)
                    }
                }
            }

            // This is a simplified check that can be improved to handle more cases.
            if subtreesAreDisjoint && (axis == .child || axis == .selfAxis) {
                newNodes.subtreesAreDisjoint = true
            }

            nodes = newNodes
        }

        nodes.isSorted = resultIsSorted
    }
}

// Adds a step to the path on top of the stack of path steps, which starts at the base. The step is added to the arena
// unless the path's last step absorbs it.
func appendStep(
    _ step: XPathStepData,
    pathSteps: inout ContiguousArray<XPathStepIndex>,
    base: Int,
    steps: inout ContiguousArray<XPathStepData>,
    exprs: ContiguousArray<XPathExprNode>,
    pool: inout ContiguousArray<Int32>
) {
    var step = step
    if pathSteps.count > base {
        let last = pathSteps[pathSteps.count - 1]
        if optimizeStepPair(&steps[Int(last.raw)], step, exprs: exprs, pool: &pool) {
            return
        }
    }
    optimizeStep(&step, exprs: exprs, pool: &pool)
    pathSteps.append(XPathStepIndex(raw: Int32(steps.count)))
    steps.append(step)
}

// Puts a step in front of the path on top of the stack of path steps. A step the path's first step is absorbed into
// takes that step's place.
func prependStep(
    _ step: XPathStepData,
    pathSteps: inout ContiguousArray<XPathStepIndex>,
    base: Int,
    steps: inout ContiguousArray<XPathStepData>,
    exprs: ContiguousArray<XPathExprNode>,
    pool: inout ContiguousArray<Int32>
) {
    var step = step
    if pathSteps.count > base {
        let first = pathSteps[base]
        if optimizeStepPair(&step, steps[Int(first.raw)], exprs: exprs, pool: &pool) {
            steps[Int(first.raw)] = step
            return
        }
    }
    optimizeStep(&step, exprs: exprs, pool: &pool)
    pathSteps.insert(XPathStepIndex(raw: Int32(steps.count)), at: base)
    steps.append(step)
}
