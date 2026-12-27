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

internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.ElementInlines
internal import WebCore_Private.Core.HTMLTreeBuilderSwiftSupport
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.NodeTraversal
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import wtf.Core.text.AtomString
internal import wtf.Core.text.WTFString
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
    // The one dispatch over the arena, which is recursive. A step or a filter that changes the context restores it.
    func evaluate(_ expression: XPathExprIndex, _ context: inout XPathEvalContext) -> XPathValue {
        let node = exprs[Int(expression.raw)]
        switch node.tag {
        case .number:
            return .number(node.numberValue)
        case .stringLiteral:
            return .string(strings[Int(node.first)])
        case .variable:
            // FIXME: Is this the right thing to do if an unknown variable is referenced?
            // A string literal converts to the boolean Value constructor, so an unbound variable is true.
            return .boolean(true)
        case .negative:
            return evaluateNegative(node.firstIndex, &context)
        case .numeric:
            return evaluateNumeric(node.numericOp, node.firstIndex, node.secondIndex, &context)
        case .equality:
            return evaluateEquality(node.equalityOp, node.firstIndex, node.secondIndex, &context)
        case .logical:
            return evaluateLogical(node.logicalOp, node.firstIndex, node.secondIndex, &context)
        case .union:
            return evaluateUnion(node.firstIndex, node.secondIndex, &context)
        case .filter:
            return evaluateFilter(node.firstIndex, node.list, &context)
        case .locationPath:
            return evaluateLocationPath(
                isAbsolute: node.detail & XPathExprNode.locationPathAbsolute != 0,
                touchesContext: node.detail & XPathExprNode.locationPathTouchesContext != 0,
                node.list,
                &context
            )
        case .path:
            return evaluatePath(filter: node.firstIndex, locationPath: node.secondIndex, &context)
        case .function:
            return evaluateFunction(node.functionID, node.list, &context)
        }
    }

    // The node test of a step, with its atoms read from the program. A test that names nothing has the null atoms.
    func nodeTest(of step: XPathStepData) -> XPathNodeTest {
        let data = step.name == 0 ? WTF.AtomString() : atoms[Int(step.name)]
        let namespaceURI = step.namespaceURI == 0 ? WTF.AtomString() : atoms[Int(step.namespaceURI)]
        return XPathNodeTest(
            kind: step.kind,
            isStar: step.isStar,
            data: data,
            namespaceURI: namespaceURI,
            mergedPredicates: step.mergedPredicates
        )
    }

    func evaluateStep(
        _ stepIndex: XPathStepIndex,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        let step = steps[Int(stepIndex.raw)]
        context.position = 0

        nodesInAxis(step.axis, nodeTest(of: step), contextNode, &nodes, &context)

        // Check predicates that couldn't be merged into node test.
        if step.predicates.isEmpty {
            return
        }
        filterByPredicates(step.predicates, &nodes, &context)
    }

    // Keeps the nodes each predicate holds for, one predicate after another.
    @inline(never)
    private func filterByPredicates(
        _ predicates: XPathPoolRange,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        for position in 0..<Int(predicates.count) {
            let predicate = expression(predicates, position)
            let count = nodes.nodes.count
            let size = UInt32(count)
            var kept = 0
            for index in 0..<count {
                let node = nodes.nodes[index]
                context.node = node
                context.size = size
                context.position = UInt32(index) + 1
                if evaluatePredicate(predicate, &context) {
                    nodes.nodes.swapAt(kept, index)
                    kept += 1
                }
            }
            nodes.nodes.removeLast(count - kept)
            // A set of fewer than two nodes is in document order. What is kept keeps its order otherwise.
            if count < 2 {
                nodes.isSorted = true
            }
            nodes.subtreesAreDisjoint = false
        }
    }

    // Evaluate NodeTest without considering merged predicates.
    @inline(always)
    private func nodeMatchesBasicTest(_ node: WebCore.Node, _ axis: XPathAxis, _ test: XPathNodeTest) -> Bool {
        switch test.kind {
        case .text:
            return node.nodeType() == .Text || node.nodeType() == .CDATASection
        case .comment:
            return node.nodeType() == .Comment
        case .processingInstruction:
            return node.nodeType() == .ProcessingInstruction && (test.data.isEmpty() || test.data == node.nodeName())
        case .anyNode:
            return true
        case .name:
            if axis == .attribute {
                return attributeMatchesNameTest(node, test)
            }
            // Node test on the namespace axis is not implemented yet, the caller has a check for it.
            return WebCore.xpathElementNameMatches(node, test.data, test.namespaceURI)
        }
    }

    private func attributeMatchesNameTest(_ node: WebCore.Node, _ test: XPathNodeTest) -> Bool {
        let name = test.data
        let namespaceURI = test.namespaceURI
        let attributeNamespaceURI = WebCore.xpathNamespaceURI(node)

        // In XPath land, namespace nodes are not accessible on the attribute axis.
        if isXMLNSNamespace(attributeNamespaceURI) {
            return false
        }

        if test.isStar {
            return namespaceURI.isEmpty() || attributeNamespaceURI == namespaceURI
        }

        if node.document().isHTMLDocument(), let owner = WebCore.xpathOwnerElement(node).get(), owner.isHTMLElement(),
            namespaceURI.isNull(), attributeNamespaceURI.isNull()
        {
            return WTF.equalIgnoringASCIICase(WebCore.xpathLocalName(node), name)
        }

        return WebCore.xpathLocalName(node) == name && attributeNamespaceURI == namespaceURI
    }

    // The hot path of the loops over the nodes of an axis: the basic test, which most nodes fail, and the position.
    @inline(always)
    private func nodeMatchesInline(
        _ node: WebCore.Node,
        _ axis: XPathAxis,
        _ test: XPathNodeTest,
        _ context: inout XPathEvalContext
    ) -> Bool {
        if !nodeMatchesBasicTest(node, axis, test) {
            return false
        }

        // Only the first merged predicate may depend on position.
        context.position &+= 1

        if test.mergedPredicates.isEmpty {
            return true
        }
        return mergedPredicatesHold(node, test.mergedPredicates, &context)
    }

    private func nodeMatches(
        _ node: WebCore.Node,
        _ axis: XPathAxis,
        _ test: XPathNodeTest,
        _ context: inout XPathEvalContext
    ) -> Bool {
        nodeMatchesInline(node, axis, test, &context)
    }

    @inline(never)
    private func mergedPredicatesHold(
        _ node: WebCore.Node,
        _ predicates: XPathPoolRange,
        _ context: inout XPathEvalContext
    ) -> Bool {
        for position in 0..<Int(predicates.count) {
            // No need to set context size - we only get here when evaluating predicates that do not depend on it.
            context.node = node
            if !evaluatePredicate(expression(predicates, position), &context) {
                return false
            }
        }

        return true
    }

    // Result nodes are ordered in axis order. Node test (including merged predicates) is applied.
    private func nodesInAxis(
        _ axis: XPathAxis,
        _ test: XPathNodeTest,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        let contextIsAttribute = contextNode.nodeType() == .Attribute
        switch axis {
        case .child:
            if contextIsAttribute { // In XPath model, attribute nodes do not have children.
                return
            }
            guard var current = contextNode.firstChild() else {
                return
            }
            while true {
                if nodeMatchesInline(current, axis, test, &context) {
                    nodes.nodes.append(current)
                }
                guard let next = current.nextSibling() else {
                    break
                }
                current = next
            }
        case .descendant:
            if contextIsAttribute { // In XPath model, attribute nodes do not have children.
                return
            }
            guard var current = contextNode.firstChild() else {
                return
            }
            while true {
                if nodeMatchesInline(current, axis, test, &context) {
                    nodes.nodes.append(current)
                }
                guard let next = WebCore.NodeTraversal.next(current, contextNode) else {
                    break
                }
                current = next
            }
        case .parent:
            var parent: WebCore.Node?
            if contextIsAttribute {
                parent = WebCore.xpathOwnerElement(contextNode).get()
            } else {
                parent = contextNode.parentNode()
            }
            if let parent, nodeMatches(parent, axis, test, &context) {
                nodes.nodes.append(parent)
            }
        case .ancestor, .ancestorOrSelf:
            appendAncestors(axis, test, contextNode, &nodes, &context)
        case .followingSibling:
            if contextIsAttribute {
                return
            }
            var node = contextNode.nextSibling()
            while let current = node {
                if nodeMatches(current, axis, test, &context) {
                    nodes.nodes.append(current)
                }
                node = current.nextSibling()
            }
        case .precedingSibling:
            if contextIsAttribute {
                return
            }
            var node = contextNode.previousSibling()
            while let current = node {
                if nodeMatches(current, axis, test, &context) {
                    nodes.nodes.append(current)
                }
                node = current.previousSibling()
            }
            nodes.isSorted = false
        case .following:
            appendFollowing(test, contextNode, &nodes, &context)
        case .preceding:
            appendPreceding(test, contextNode, &nodes, &context)
        case .attribute:
            appendAttributes(test, contextNode, &nodes, &context)
        case .namespace:
            // XPath namespace nodes are not implemented yet.
            return
        case .selfAxis:
            if nodeMatches(contextNode, axis, test, &context) {
                nodes.nodes.append(contextNode)
            }
        case .descendantOrSelf:
            if nodeMatches(contextNode, axis, test, &context) {
                nodes.nodes.append(contextNode)
            }
            if contextIsAttribute { // In XPath model, attribute nodes do not have children.
                return
            }
            guard var current = contextNode.firstChild() else {
                return
            }
            while true {
                if nodeMatchesInline(current, axis, test, &context) {
                    nodes.nodes.append(current)
                }
                guard let next = WebCore.NodeTraversal.next(current, contextNode) else {
                    break
                }
                current = next
            }
        }
    }

    // Both ancestor axes: the or-self one also tests the context node first.
    private func appendAncestors(
        _ axis: XPathAxis,
        _ test: XPathNodeTest,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        if axis == .ancestorOrSelf && nodeMatches(contextNode, axis, test, &context) {
            nodes.nodes.append(contextNode)
        }
        var node = contextNode
        if contextNode.nodeType() == .Attribute {
            guard let owner = WebCore.xpathOwnerElement(contextNode).get() else {
                return
            }
            node = owner
            if nodeMatches(node, axis, test, &context) {
                nodes.nodes.append(node)
            }
        }
        var ancestor = node.parentNode()
        while let current = ancestor {
            if nodeMatches(current, axis, test, &context) {
                nodes.nodes.append(current)
            }
            ancestor = current.parentNode()
        }
        nodes.isSorted = false
    }

    private func appendFollowing(
        _ test: XPathNodeTest,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        if contextNode.nodeType() == .Attribute {
            guard let owner = WebCore.xpathOwnerElement(contextNode).get() else {
                return
            }
            var node = WebCore.NodeTraversal.next(owner, nil)
            while let current = node {
                if nodeMatches(current, .following, test, &context) {
                    nodes.nodes.append(current)
                }
                node = WebCore.NodeTraversal.next(current, nil)
            }
            return
        }

        var parent: WebCore.Node? = contextNode
        while let current = parent, current.parentNode() != nil {
            var sibling = current.nextSibling()
            while let node = sibling {
                if nodeMatches(node, .following, test, &context) {
                    nodes.nodes.append(node)
                }
                var child = node.firstChild()
                while let descendant = child {
                    if nodeMatches(descendant, .following, test, &context) {
                        nodes.nodes.append(descendant)
                    }
                    child = WebCore.NodeTraversal.next(descendant, node)
                }
                sibling = node.nextSibling()
            }
            parent = current.parentNode()
        }
    }

    private func appendPreceding(
        _ test: XPathNodeTest,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        var node = contextNode
        if contextNode.nodeType() == .Attribute {
            guard let owner = WebCore.xpathOwnerElement(contextNode).get() else {
                return
            }
            node = owner
        }
        while let parent = node.parentNode() {
            var previous = WebCore.NodeTraversal.previous(node, nil)
            while let current = previous, !current.isSameNode(parent) {
                if nodeMatches(current, .preceding, test, &context) {
                    nodes.nodes.append(current)
                }
                previous = WebCore.NodeTraversal.previous(current, nil)
            }
            node = parent
        }
        nodes.isSorted = false
    }

    private func appendAttributes(
        _ test: XPathNodeTest,
        _ contextNode: WebCore.Node,
        _ nodes: inout XPathNodeSet,
        _ context: inout XPathEvalContext
    ) {
        guard let contextElement = WebCore.dynamicDowncastElement(contextNode) else {
            return
        }

        // Avoid lazily creating attribute nodes for attributes that we do not need anyway.
        if test.kind == .name && !test.isStar {
            let name = test.data
            let namespaceURI = test.namespaceURI
            let attr: WebCore.Attr?
            // We need this branch because getAttributeNodeNS() doesn't do
            // ignore-case matching even for an HTML element in an HTML document.
            if namespaceURI.isNull() {
                attr = contextElement.getAttributeNode(name).get()
            } else {
                attr = contextElement.getAttributeNodeNS(namespaceURI, name).get()
            }
            // In XPath land, namespace nodes are not accessible on the attribute axis.
            if let attr, !isXMLNSNamespace(WebCore.xpathNamespaceURI(attr)) {
                // Still need to check merged predicates.
                if nodeMatches(attr, .attribute, test, &context) {
                    nodes.nodes.append(attr)
                }
            }
            return
        }

        let attributeCount = WebCore.xpathAttributeCount(contextElement)
        var index: UInt32 = 0
        while index < attributeCount {
            guard let attr = WebCore.xpathAttrAt(contextElement, index, .IfNeeded).get() else {
                return
            }
            if nodeMatches(attr, .attribute, test, &context) {
                nodes.nodes.append(attr)
            }
            index += 1
        }
    }
}

// MARK: - The parse-time optimisation

func optimizeStep(_ step: inout XPathStepData, exprs: ContiguousArray<XPathExprNode>, pool: inout ContiguousArray<Int32>) {
    // Evaluate predicates as part of node test if possible to avoid building unnecessary NodeSets.
    // E.g., there is no need to build a set of all "foo" nodes to evaluate "foo[@bar]", we can check the predicate while enumerating.
    // This optimization can be applied to predicates that are not context node list sensitive, or to first predicate that is only context position sensitive, e.g. foo[position() mod 2 = 0].
    // The predicates that merge are a prefix of the list: once one stays, so do all after it.
    let count = Int(step.predicates.count)
    var merging = 0
    while merging < count {
        let predicate = XPathExprIndex(raw: pool[Int(step.predicates.start) + merging])
        let mergedIsEmpty = step.mergedPredicates.isEmpty && merging == 0
        guard !predicateIsContextPositionSensitive(predicate, in: exprs) || mergedIsEmpty else {
            break
        }
        guard !exprs[Int(predicate.raw)].sensitivity.contains(.size) else {
            break
        }
        merging += 1
    }
    if merging == 0 {
        return
    }

    if step.mergedPredicates.isEmpty {
        // The merged predicates are the front of the list the step had.
        step.mergedPredicates = XPathPoolRange(start: step.predicates.start, count: Int32(merging))
    } else {
        // They follow the predicates already merged, so both are copied to be one run.
        let start = Int32(pool.count)
        for offset in 0..<Int(step.mergedPredicates.count) {
            pool.append(pool[Int(step.mergedPredicates.start) + offset])
        }
        for offset in 0..<merging {
            pool.append(pool[Int(step.predicates.start) + offset])
        }
        step.mergedPredicates = XPathPoolRange(start: start, count: step.mergedPredicates.count + Int32(merging))
    }
    step.predicates = XPathPoolRange(
        start: step.predicates.start + Int32(merging),
        count: step.predicates.count - Int32(merging)
    )
}

// Whether the second step was merged into the first, which the caller then drops.
func optimizeStepPair(
    _ first: inout XPathStepData,
    _ second: XPathStepData,
    exprs: ContiguousArray<XPathExprNode>,
    pool: inout ContiguousArray<Int32>
) -> Bool {
    if first.axis != .descendantOrSelf {
        return false
    }

    if first.kind != .anyNode {
        return false
    }

    if !first.predicates.isEmpty {
        return false
    }

    if !first.mergedPredicates.isEmpty {
        return false
    }

    // Optimize the common case of "//" AKA /descendant-or-self::node()/child::NodeTest to /descendant::NodeTest.
    if second.axis != .child {
        return false
    }

    if !predicatesAreContextListInsensitive(second, exprs: exprs, pool: pool) {
        return false
    }

    first = second
    first.axis = .descendant
    optimizeStep(&first, exprs: exprs, pool: &pool)
    return true
}

private func predicatesAreContextListInsensitive(
    _ step: XPathStepData,
    exprs: ContiguousArray<XPathExprNode>,
    pool: ContiguousArray<Int32>
) -> Bool {
    for offset in 0..<Int(step.predicates.count) {
        let predicate = XPathExprIndex(raw: pool[Int(step.predicates.start) + offset])
        if predicateIsContextPositionSensitive(predicate, in: exprs)
            || exprs[Int(predicate.raw)].sensitivity.contains(.size)
        {
            return false
        }
    }

    for offset in 0..<Int(step.mergedPredicates.count) {
        let predicate = XPathExprIndex(raw: pool[Int(step.mergedPredicates.start) + offset])
        if predicateIsContextPositionSensitive(predicate, in: exprs)
            || exprs[Int(predicate.raw)].sensitivity.contains(.size)
        {
            return false
        }
    }

    return true
}

// MARK: - Atom comparisons

func xpathIsStarAtom(_ atom: WTF.AtomString) -> Bool {
    atom.length() == 1 && atom[0] == 0x2A
}
