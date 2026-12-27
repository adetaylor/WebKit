// Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
// Copyright (C) 2006, 2009 Apple Inc. All rights reserved.
// Copyright (C) 2019 Google Inc. All rights reserved.
// Copyright (C) 2007 Alexey Proskuryakov <ap@webkit.org>
// Copyright (C) 2012-2025 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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
//
// The node set's layout and its methods also carry this notice:
//
// Copyright (C) 2007 Alexey Proskuryakov <ap@webkit.org>
// Copyright (C) 2013 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.HTMLTreeBuilderSwiftSupport
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.NodeTraversal
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import wtf.Core.text.Latin1Character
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

// Nodes are compared by identity, which a foreign reference type does not offer as a key.
struct XPathNodeKey: Hashable {
    let node: WebCore.Node

    init(_ node: WebCore.Node) {
        self.node = node
    }

    static func == (left: XPathNodeKey, right: XPathNodeKey) -> Bool {
        left.node.isSameNode(right.node)
    }

    func hash(into hasher: inout Swift.Hasher) {
        hasher.combine(WebCore.xpathNodeHash(node))
    }
}

// A set of nodes by identity, which hashes a node's address once and probes linearly. The XPath evaluation builds one
// per step and per sort, where the generic set's keyed hashing dominates the cost.
struct XPathNodeIdentitySet {
    private var slots = ContiguousArray<WebCore.Node?>()
    private var count = 0

    init() {}

    init(minimumCapacity: Int) {
        var capacity = 16
        while capacity < minimumCapacity * 2 {
            capacity *= 2
        }
        slots = ContiguousArray(repeating: nil, count: capacity)
    }

    // Whether the node was not in the set before.
    @discardableResult
    mutating func insert(_ node: WebCore.Node) -> Bool {
        if (count + 1) * 2 > slots.count {
            grow()
        }
        return place(node)
    }

    func contains(_ node: WebCore.Node) -> Bool {
        if slots.isEmpty {
            return false
        }
        let mask = slots.count - 1
        var index = Int(WebCore.xpathNodeHash(node)) & mask
        while let candidate = slots[index] {
            if candidate.isSameNode(node) {
                return true
            }
            index = (index + 1) & mask
        }
        return false
    }

    @discardableResult
    private mutating func place(_ node: WebCore.Node) -> Bool {
        let mask = slots.count - 1
        var index = Int(WebCore.xpathNodeHash(node)) & mask
        while let candidate = slots[index] {
            if candidate.isSameNode(node) {
                return false
            }
            index = (index + 1) & mask
        }
        slots[index] = node
        count += 1
        return true
    }

    private mutating func grow() {
        let previous = slots
        slots = ContiguousArray(repeating: nil, count: max(16, previous.count * 2))
        count = 0
        for case let node? in previous {
            place(node)
        }
    }
}

// The text of the text nodes a subtree holds, joined. One piece is returned as it is, and several are copied once.
private struct XPathTextAccumulator {
    private var firstPiece = WTF.String()
    private var pieceCount = 0
    private var isWide = false
    private var narrow = ContiguousArray<UInt8>()
    private var wide = ContiguousArray<UInt16>()

    mutating func append(_ piece: WTF.String) {
        if piece.isEmpty() {
            return
        }
        pieceCount += 1
        if pieceCount == 1 {
            firstPiece = piece
            return
        }
        if pieceCount == 2 {
            copy(firstPiece)
        }
        copy(piece)
    }

    func joined() -> WTF.String {
        if pieceCount == 0 {
            return makeEmptyString()
        }
        if pieceCount == 1 {
            return firstPiece
        }
        return isWide ? WTF.makeStringFromUTF16Characters(wide.span) : WTF.makeStringFromLatin1Characters(narrow.span)
    }

    private mutating func copy(_ piece: WTF.String) {
        let length = Int(piece.length())
        if !isWide && !piece.is8Bit() {
            wide.reserveCapacity(narrow.count + length)
            for unit in narrow {
                wide.append(UInt16(unit))
            }
            narrow.removeAll()
            isWide = true
        }
        if piece.is8Bit() {
            let characters: Span<WTF.Latin1Character> = piece.span8()
            if isWide {
                for index in characters.indices {
                    wide.append(UInt16(characters[index].value))
                }
            } else {
                for index in characters.indices {
                    narrow.append(UInt8(truncatingIfNeeded: characters[index].value))
                }
            }
        } else {
            let characters: Span<UInt16> = piece.checkedSpan16()
            for index in characters.indices {
                wide.append(characters[index])
            }
        }
    }
}

extension WebCore.Node {
    // The root of the tree the node is in. An attribute belongs to its element's tree.
    var xpathTreeRoot: WebCore.Node {
        if nodeType() == .Attribute {
            if let element = WebCore.xpathOwnerElement(self).get() {
                return element.rootNode()
            }
            return self
        }
        return rootNode()
    }

    // The string-value of the node as XPath defines it.
    var xpathStringValue: WTF.String {
        switch nodeType() {
        case .Attribute, .ProcessingInstruction, .Comment, .Text, .CDATASection:
            return nodeValue()
        case .Element, .Document, .DocumentType, .DocumentFragment:
            break
        @unknown default:
            break
        }
        if parentNode() == nil || isElementNode() {
            return xpathTextContents
        }
        return WTF.String()
    }

    // The text of the text nodes below the node, in document order.
    private var xpathTextContents: WTF.String {
        if nodeType() == .DocumentType {
            return WTF.String()
        }
        var contents = XPathTextAccumulator()
        var current = firstChild()
        while let node = current {
            switch node.nodeType() {
            case .Text, .CDATASection:
                contents.append(node.nodeValue())
            default:
                break
            }
            current = WebCore.NodeTraversal.next(node, self)
        }
        return contents.joined()
    }
}

extension XPathNodeSet {
    // When a node set is large, sorting it by traversing the whole document is better (we can
    // assume that we aren't dealing with documents that we cannot even traverse in reasonable time).
    private static let traversalSortCutoff = 10000

    // The first node in document order, or nil for an empty set. It does not change the set.
    func firstNode() -> WebCore.Node? {
        guard let node = nodes.first else {
            return nil
        }
        if isSorted || nodes.count < 2 {
            return node
        }
        return XPathNodeSet.sorted(nodes)[0]
    }

    // The nodes in document order.
    static func sorted(_ nodes: ContiguousArray<WebCore.Node>) -> ContiguousArray<WebCore.Node> {
        if nodes.count < 2 {
            return nodes
        }
        if allNodesAreInOneTree(nodes) {
            return sortedOneTree(nodes)
        }
        return sortedEachTree(nodes)
    }

    private static func allNodesAreInOneTree(_ nodes: ContiguousArray<WebCore.Node>) -> Bool {
        let root = nodes[0].xpathTreeRoot
        for node in nodes where !node.xpathTreeRoot.isSameNode(root) {
            return false
        }
        return true
    }

    private static func parent(atDepth depth: Int, in parents: ContiguousArray<WebCore.Node>) -> WebCore.Node {
        parents[parents.count - 1 - depth]
    }

    private static func allHaveAncestor(
        _ ancestor: WebCore.Node,
        atDepth depth: Int,
        rows: Range<Int>,
        in parentMatrix: ContiguousArray<ContiguousArray<WebCore.Node>>
    ) -> Bool {
        for index in rows where !ancestor.isSameNode(parent(atDepth: depth, in: parentMatrix[index])) {
            return false
        }
        return true
    }

    private static func sortedOneTree(_ nodes: ContiguousArray<WebCore.Node>) -> ContiguousArray<WebCore.Node> {
        let nodeCount = nodes.count
        if nodeCount <= 1 {
            return nodes
        }
        if nodeCount > traversalSortCutoff {
            return traversalSorted(nodes)
        }

        var containsAttributeNodes = false
        var parentMatrix = ContiguousArray<ContiguousArray<WebCore.Node>>()
        parentMatrix.reserveCapacity(nodeCount)
        // Nodes in a tree tend to be about as deep as the one before.
        var depthEstimate = 8
        for node in nodes {
            var parents = ContiguousArray<WebCore.Node>()
            parents.reserveCapacity(depthEstimate)
            parents.append(node)
            var current = node
            if node.nodeType() == .Attribute, let owner = WebCore.xpathOwnerElement(node).get() {
                parents.append(owner)
                current = owner
                containsAttributeNodes = true
            }
            while let parent = current.parentNode() {
                parents.append(parent)
                current = parent
            }
            depthEstimate = parents.count
            parentMatrix.append(parents)
        }
        sortBlock(0, nodeCount, &parentMatrix, containsAttributeNodes)

        var sortedNodes = ContiguousArray<WebCore.Node>()
        sortedNodes.reserveCapacity(nodeCount)
        for parents in parentMatrix {
            sortedNodes.append(parents[0])
        }
        return sortedNodes
    }

    // Nodes in different trees have no defined order; keep the trees in first-seen order.
    private static func sortedEachTree(_ nodes: ContiguousArray<WebCore.Node>) -> ContiguousArray<WebCore.Node> {
        var treeIndices: [XPathNodeKey: Int] = [:]
        var trees: [ContiguousArray<WebCore.Node>] = []
        for node in nodes {
            let root = XPathNodeKey(node.xpathTreeRoot)
            if let index = treeIndices[root] {
                trees[index].append(node)
            } else {
                treeIndices[root] = trees.count
                trees.append([node])
            }
        }

        var sortedNodes = ContiguousArray<WebCore.Node>()
        sortedNodes.reserveCapacity(nodes.count)
        for tree in trees {
            sortedNodes.append(contentsOf: sortedOneTree(tree))
        }
        return sortedNodes
    }

    private static func traversalSorted(_ nodes: ContiguousArray<WebCore.Node>) -> ContiguousArray<WebCore.Node> {
        var members = XPathNodeIdentitySet(minimumCapacity: nodes.count)
        var containsAttributeNodes = false
        for node in nodes {
            members.insert(node)
            if node.nodeType() == .Attribute {
                containsAttributeNodes = true
            }
        }

        var sortedNodes = ContiguousArray<WebCore.Node>()
        sortedNodes.reserveCapacity(nodes.count)
        var current: WebCore.Node? = nodes[0].xpathTreeRoot
        while let node = current {
            if members.contains(node) {
                sortedNodes.append(node)
            }

            if containsAttributeNodes, let element = WebCore.dynamicDowncastElement(node) {
                let attributeCount = WebCore.xpathAttributeCount(element)
                var index: UInt32 = 0
                while index < attributeCount {
                    // An attribute whose Attr node was never made cannot be in the set; the later ones can.
                    if let attr = WebCore.xpathAttrAt(element, index, .Never).get(), members.contains(attr) {
                        sortedNodes.append(attr)
                    }
                    index += 1
                }
            }
            current = WebCore.NodeTraversal.next(node)
        }
        return sortedNodes
    }

    // Sorts the rows from..<to of parentMatrix, each of which lists a node and then its ancestors up to the tree's root.
    private static func sortBlock(
        _ start: Int,
        _ to: Int,
        _ parentMatrix: inout ContiguousArray<ContiguousArray<WebCore.Node>>,
        _ mayContainAttributeNodes: Bool
    ) {
        var from = start
        while let remainder = sortBlockHead(from, to, &parentMatrix, mayContainAttributeNodes) {
            from = remainder
        }
    }

    // Places the first node or group of the block and sorts the groups inside it. It returns where the rest of the block,
    // which still has at least two nodes to sort, starts.
    private static func sortBlockHead(
        _ from: Int,
        _ to: Int,
        _ parentMatrix: inout ContiguousArray<ContiguousArray<WebCore.Node>>,
        _ mayContainAttributeNodes: Bool
    ) -> Int? {
        var minDepth = Int.max
        for index in from..<to {
            minDepth = min(minDepth, parentMatrix[index].count - 1)
        }

        // Find the common ancestor.
        var commonAncestorDepth = minDepth
        var commonAncestor = parent(atDepth: commonAncestorDepth, in: parentMatrix[from])
        while commonAncestorDepth != 0
            && !allHaveAncestor(commonAncestor, atDepth: commonAncestorDepth, rows: (from + 1)..<to, in: parentMatrix)
        {
            commonAncestorDepth -= 1
            commonAncestor = parent(atDepth: commonAncestorDepth, in: parentMatrix[from])
        }

        if commonAncestorDepth == minDepth {
            // One of the nodes is the common ancestor => it is the first in document order.
            // Find it and move it to the beginning.
            for index in from..<to where commonAncestor.isSameNode(parentMatrix[index][0]) {
                parentMatrix.swapAt(index, from)
                return from + 2 < to ? from + 1 : nil
            }
        }

        if mayContainAttributeNodes && commonAncestor.isElementNode() {
            // The attribute nodes and namespace nodes of an element occur before the children of the element.
            // The namespace nodes are defined to occur before the attribute nodes.
            // The relative order of namespace nodes is implementation-dependent.
            // The relative order of attribute nodes is implementation-dependent.
            var sortedEnd = from
            // FIXME: namespace nodes are not implemented.
            for index in from..<to {
                let node = parentMatrix[index][0]
                if node.nodeType() == .Attribute, let owner = WebCore.xpathOwnerElement(node).get(), owner.isSameNode(commonAncestor) {
                    parentMatrix.swapAt(index, sortedEnd)
                    sortedEnd += 1
                }
            }
            if sortedEnd != from {
                return to - sortedEnd > 1 ? sortedEnd : nil
            }
        }

        // Children nodes of the common ancestor induce a subdivision of our node-set.
        // Sort it according to this subdivision, and recursively sort each group.
        var parentNodes = XPathNodeIdentitySet(minimumCapacity: to - from)
        for index in from..<to {
            parentNodes.insert(parent(atDepth: commonAncestorDepth + 1, in: parentMatrix[index]))
        }

        var previousGroupEnd = from
        var groupEnd = from
        var child = commonAncestor.firstChild()
        while let node = child {
            // If parentNodes contains the node, perform a linear search to move its children in the node-set to the beginning.
            if parentNodes.contains(node) {
                for index in groupEnd..<to where parent(atDepth: commonAncestorDepth + 1, in: parentMatrix[index]).isSameNode(node) {
                    parentMatrix.swapAt(index, groupEnd)
                    groupEnd += 1
                }

                if groupEnd - previousGroupEnd > 1 {
                    sortBlock(previousGroupEnd, groupEnd, &parentMatrix, mayContainAttributeNodes)
                }
                previousGroupEnd = groupEnd
            }
            child = node.nextSibling()
        }
        return nil
    }
}
