// Copyright (C) 2015 Apple Inc. All rights reserved.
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

/// The URL filters of a rule list, merged into a prefix tree, from which they are turned into NFAs.
///
/// The tree is held in tables of vertices, edges and actions, so it is not copyable. A vertex's edges and its actions
/// are lists linked through those tables, in the order they were added.
struct CombinedURLFilters: ~Copyable {
    /// The suffixes of one NFA's leaves, merged from the leaves back.
    ///
    /// The tree is held in tables like the prefix tree's. A vertex's edges are a list linked through the edge table,
    /// in the order they were added.
    private struct ReverseSuffixTree: ~Copyable {
        // The vertices, by index: the NFA node, and the first and last edge.
        private var nodeIDs = UInt32Vector()
        private var firstEdge = UInt32Vector()
        private var lastEdge = UInt32Vector()

        // The edges, by index: the term, the child, and the next edge in the list.
        private var edgeTerm = UInt32Vector()
        private var edgeChild = UInt32Vector()
        private var nextEdge = UInt32Vector()

        func nodeID(of vertex: Int) -> UInt32 {
            nodeIDs[vertex]
        }

        mutating func appendVertex(nodeID: UInt32) -> Int {
            let vertex = nodeIDs.count
            nodeIDs.append(nodeID)
            firstEdge.append(CombinedURLFilters.endOfList)
            lastEdge.append(CombinedURLFilters.endOfList)
            return vertex
        }

        func child(of vertex: Int, termIndex: Int) -> Int? {
            var edge = firstEdge[vertex]
            while edge != CombinedURLFilters.endOfList {
                if Int(edgeTerm[Int(edge)]) == termIndex {
                    return Int(edgeChild[Int(edge)])
                }
                edge = nextEdge[Int(edge)]
            }
            return nil
        }

        mutating func appendEdge(from vertex: Int, termIndex: Int, to child: Int) {
            let edge = UInt32(edgeTerm.count)
            let tail = lastEdge[vertex]
            edgeTerm.append(UInt32(termIndex))
            edgeChild.append(UInt32(child))
            nextEdge.append(CombinedURLFilters.endOfList)
            if tail == CombinedURLFilters.endOfList {
                firstEdge[vertex] = edge
            } else {
                nextEdge[Int(tail)] = edge
            }
            lastEdge[vertex] = edge
        }
    }

    /// The reverse suffix tree's roots, by the sorted actions of the leaves that end at them.
    ///
    /// The keys are held end to end in one table, an entry's from its start for its count. The map is only looked up,
    /// so its hash decides nothing the compiler writes.
    private struct ReverseSuffixTreeRoots: ~Copyable {
        private var slots = HashTableSlots()
        private var keyValues = UInt64Vector()
        private var keyStart = UInt32Vector()
        private var keyCount = UInt32Vector()
        private var roots = UInt32Vector()

        /// Returns the root for `actions`, or else adds the one `makeRoot` returns as the root for them.
        mutating func root(forActions actions: [UInt64], orAdd makeRoot: () -> Int) -> Int {
            let (entry, isNewEntry) = slots.findOrInsert(hash: HashTableHashing.superFastHash(actions)) { entry in
                guard Int(keyCount[entry]) == actions.count else {
                    return false
                }
                let start = Int(keyStart[entry])
                let values = keyValues.span
                for index in actions.indices where values[start + index] != actions[index] {
                    return false
                }
                return true
            }
            if !isNewEntry {
                return Int(roots[entry])
            }

            let root = makeRoot()
            keyStart.append(UInt32(keyValues.count))
            keyCount.append(UInt32(actions.count))
            for action in actions {
                keyValues.append(action)
            }
            roots.append(UInt32(root))
            return root
        }
    }

    private struct ActiveSubtree: ~Copyable {
        let vertex: Int
        var nfaNode: ImmutableCharNFANodeBuilder?
        // The vertex's edge the walk is at, or nil once it is past the last one.
        var edge: UInt32?

        // The edge the walk is at, for a subtree the walk is below, which is never past its last edge.
        var currentEdge: UInt32 {
            guard let edge else {
                preconditionFailure("The walk is past the subtree's last edge.")
            }
            return edge
        }

        mutating func withNFANode<Result: ~Copyable>(_ body: (inout ImmutableCharNFANodeBuilder) -> Result) -> Result {
            guard var node = nfaNode.take() else {
                preconditionFailure("The subtree has no NFA node yet.")
            }
            let result = body(&node)
            nfaNode = consume node
            return result
        }

        /// Writes the subtree's NFA node, if it has one, into `nfa`.
        mutating func finalizeNFANode(into nfa: inout NFA) {
            if let node = nfaNode.take() {
                node.finalize(into: &nfa)
            }
        }
    }

    // The next index after the last edge or action of a list.
    private static let endOfList = UInt32.max
    // The bit of an edge's term that marks the edge for deleting once its vertex has been walked.
    private static let markedForDeletion: UInt32 = 1 << 31

    // The distinct terms of the patterns, with their groups' terms; edges refer to a term by its index in
    // alphabetRoots, which holds the term's index in alphabet. alphabetSlots finds a term by its atom and quantifier.
    private var alphabet = URLFilterTerms()
    private var alphabetRoots = UInt32Vector()
    private var alphabetSlots = HashTableSlots()

    // The prefix tree's vertices, by index; the root is the first.
    private var firstEdge = UInt32Vector()
    private var lastEdge = UInt32Vector()
    private var actionsHead = UInt32Vector()
    private var actionsTail = UInt32Vector()

    // The prefix tree's edges, by index: the term (with markedForDeletion), the child, and the neighbours in the list.
    private var edgeTerm = UInt32Vector()
    private var edgeChild = UInt32Vector()
    private var nextEdge = UInt32Vector()
    private var previousEdge = UInt32Vector()

    // The entries of the vertices' action lists, by index.
    private var actionID = UInt64Vector()
    private var nextAction = UInt32Vector()

    private static var root: Int {
        0
    }

    init() {
        _ = appendVertex()
    }

    var isEmpty: Bool {
        !hasEdges(Self.root)
    }

    mutating func addPattern(actionID: UInt64, pattern: borrowing URLFilterPattern) {
        assert(!pattern.sequence.isEmpty, "The parser should have excluded empty patterns before reaching CombinedURLFilters.")

        if pattern.sequence.isEmpty {
            return
        }

        // Extend the prefix tree with the new pattern.
        var lastPrefixTree = Self.root

        for position in 0..<pattern.sequence.count {
            let termIndex = intern(pattern.sequence[position], from: pattern.terms)
            if let edge = edge(from: lastPrefixTree, termIndex: termIndex) {
                lastPrefixTree = childVertex(of: edge)
            } else {
                let child = appendVertex()
                appendEdge(from: lastPrefixTree, termIndex: termIndex, to: child)
                lastPrefixTree = child
            }
        }

        if !hasAction(actionID, at: lastPrefixTree) {
            appendAction(actionID, to: lastPrefixTree)
        }
    }

    /// Gives each NFA to `handler`, with the pool of hash tables its node builders used, and stops when it returns
    /// false.
    mutating func processNFAs(maxNFASize: Int, handler: (consuming NFA, inout OrderedUInt32Set.SpareTables) -> Bool) -> Bool {
        releaseBuildOnlyStorage()

        // Both stacks are emptied for each NFA but keep their buffers for the next, as does the NFA node builders' scratch.
        var stack: [Int] = []
        var subtreeStack = UniqueArray<ActiveSubtree>()
        var builderScratch = NFA.BuilderScratch()
        while true {
            // Traverse out to a leaf.
            stack.removeAll(keepingCapacity: true)
            var vertex = Self.root
            while true {
                stack.append(vertex)
                guard let edge = lastEdge(of: vertex) else {
                    break
                }
                vertex = childVertex(of: edge)
            }
            if stack.count == 1 {
                // We're done once we have processed and removed all the edges in the prefix tree.
                break
            }

            // Find the prefix root for this NFA. This is the vertex after the last term with a quantifier if there is one,
            // or the root if there are no quantifiers left.
            while stack.count > 1 {
                if !alphabet.hasFixedLength(alphabetTerm(termIndex(of: lastEdge[stack[stack.count - 2]]))) {
                    break
                }
                stack.removeLast()
            }

            // Make an NFA with the subtrees for whom this is also the last quantifier (or who also have no quantifier).
            var nfa = NFA(reusing: consume builderScratch)

            // Put the prefix into the NFA.
            var lastNode = ImmutableCharNFANodeBuilder(nfa: &nfa)
            for vertex in stack.dropLast() {
                let edge = lastEdge[vertex]
                var newNode = alphabet.generateGraph(
                    alphabetTerm(termIndex(of: edge)),
                    nfa: &nfa,
                    source: &lastNode,
                    finalActions: []
                )
                addActions(of: childVertex(of: edge), to: &newNode)
                lastNode.finalize(into: &nfa)
                lastNode = newNode
            }

            // Put the non-quantified vertices in the subtree into the NFA and delete them.
            generateNFAForSubtree(
                nfa: &nfa,
                subtreeRoot: lastNode,
                root: stack[stack.count - 1],
                maxNFASize: maxNFASize,
                stack: &subtreeStack
            )

            // Moved, so the NFA is freed once the handler has serialized it.
            builderScratch = nfa.takeBuilderScratch()
            if !handler(consume nfa, &builderScratch.targetTables) {
                return false
            }

            // Clean up any processed leaf nodes.
            while stack.count > 1 && !hasEdges(stack[stack.count - 1]) {
                let parent = stack[stack.count - 2]
                unlink(lastEdge[parent], from: parent)
                stack.removeLast()
            }
        }
        return true
    }

    // The index of a pattern's term in the alphabet, which gets a copy of the term if it has none.
    private mutating func intern(_ term: Int, from terms: borrowing URLFilterTerms) -> Int {
        var slots = HashTableSlots()
        swap(&slots, &alphabetSlots)
        let (index, isNewEntry) = slots.findOrInsert(hash: terms.structuralHash(term)) { entry in
            terms.isEqual(term, to: alphabetTerm(entry), in: alphabet)
        }
        swap(&slots, &alphabetSlots)
        if isNewEntry {
            precondition(index < Self.markedForDeletion, "Too many distinct terms in the URL filters.")
            alphabetRoots.append(UInt32(alphabet.appendCopy(of: term, from: terms)))
        }
        return index
    }

    private func alphabetTerm(_ termIndex: Int) -> Int {
        Int(alphabetRoots[termIndex])
    }

    private mutating func generateNFAForSubtree(
        nfa: inout NFA,
        subtreeRoot: consuming ImmutableCharNFANodeBuilder,
        root: Int,
        maxNFASize: Int,
        stack: inout UniqueArray<ActiveSubtree>
    ) {
        // This recurses the subtree of the prefix tree.
        // For each edge that has fixed length (no quantifiers like ?, *, or +) it generates the nfa graph,
        // recurses into children, and deletes any processed leaf nodes.

        var reverseSuffixTree = ReverseSuffixTree()
        var reverseSuffixTreeRoots = ReverseSuffixTreeRoots()
        assert(stack.isEmpty)
        var subtreeRoot = Optional(subtreeRoot)
        if hasEdges(root) {
            stack.append(ActiveSubtree(vertex: root, nfaNode: subtreeRoot.take(), edge: firstEdge(of: root)))
        }

        var nfaTooBig = false

        // Generate graphs for each subtree that does not contain any quantifiers.
        while !stack.isEmpty {
            let vertex = stack[stack.count - 1].vertex
            if let edge = stack[stack.count - 1].edge {
                // Clean up any processed leaves and return early if we are past the maxNFASize.
                if nfaTooBig {
                    stack[stack.count - 1].edge = nil
                    continue
                }

                // Quantified edges in the subtree will be a part of another NFA.
                if !alphabet.hasFixedLength(alphabetTerm(termIndex(of: edge))) {
                    stack[stack.count - 1].edge = edgeFollowing(edge)
                    continue
                }

                let child = childVertex(of: edge)
                stack.append(ActiveSubtree(vertex: child, nfaNode: nil, edge: firstEdge(of: child)))
            } else {
                let isLeaf = !hasEdges(vertex)

                removeEdgesMarkedForDeletion(from: vertex)

                if isLeaf {
                    generateInfixUnsuitableForReverseSuffixTree(nfa: &nfa, stack: &stack)
                    generateSuffixWithReverseSuffixTree(
                        nfa: &nfa,
                        stack: &stack,
                        reverseSuffixTree: &reverseSuffixTree,
                        reverseSuffixTreeRoots: &reverseSuffixTreeRoots
                    )

                    // Only stop generating an NFA at a leaf to ensure we have a correct NFA. We could go slightly over the maxNFASize.
                    if nfa.nodeCount > maxNFASize {
                        nfaTooBig = true
                    }
                } else {
                    var removed = stack.removeLast()
                    removed.finalizeNFANode(into: &nfa)
                }

                if !stack.isEmpty {
                    let parentEdge = stack[stack.count - 1].currentEdge
                    if !hasEdges(childVertex(of: parentEdge)) {
                        // Mark this leaf for deleting.
                        markForDeletion(parentEdge)
                    }
                    stack[stack.count - 1].edge = edgeFollowing(parentEdge)
                }
            }
        }
        if let subtreeRoot = subtreeRoot.take() {
            subtreeRoot.finalize(into: &nfa)
        }
    }

    private func generateInfixUnsuitableForReverseSuffixTree(nfa: inout NFA, stack: inout UniqueArray<ActiveSubtree>) {
        // To avoid conflicts, we use the reverse suffix tree for subtrees that do not merge
        // in the prefix tree.
        //
        // We only unify the suffixes to the actions on the leaf.
        // If there are actions inside the tree, we generate the part of the subtree up to the action.
        //
        // If we accidentally insert a node with action inside the reverse-suffix-tree, we would create
        // new actions on unrelated pattern when unifying their suffixes.
        for i in stride(from: stack.count - 2, through: 0, by: -1) {
            if stack[i].nfaNode != nil {
                return
            }

            precondition(
                i > 0,
                "The bottom of the stack must be the root of our fixed-length subtree. It should have it the isValid() case above."
            )

            let vertex = stack[i].vertex
            let hasActionInsideTree = hasActions(vertex)

            // Stricto sensu, we should count the number of exit edges with fixed length.
            // That is costly and unlikely to matter in practice.
            let hasSingleOutcome = hasSingleEdge(vertex)

            if hasActionInsideTree || !hasSingleOutcome {
                // Go back to the end of the subtree that has already been generated.
                // From there, generate everything up to the vertex we found.
                let end = i
                var beginning = end - 1
                while stack[beginning].nfaNode == nil {
                    beginning -= 1
                }

                var source = beginning
                for destination in (beginning + 1)...end {
                    let term = alphabetTerm(termIndex(of: stack[source].currentEdge))
                    let destinationVertex = stack[destination].vertex
                    stack[destination].nfaNode = stack[source]
                        .withNFANode { sourceNode in
                            var newNode = alphabet.generateGraph(term, nfa: &nfa, source: &sourceNode, finalActions: [])
                            addActions(of: destinationVertex, to: &newNode)
                            return newNode
                        }
                    source = destination
                }

                return
            }
        }
    }

    private mutating func generateSuffixWithReverseSuffixTree(
        nfa: inout NFA,
        stack: inout UniqueArray<ActiveSubtree>,
        reverseSuffixTree: inout ReverseSuffixTree,
        reverseSuffixTreeRoots: inout ReverseSuffixTreeRoots
    ) {
        let leafVertex = stack[stack.count - 1].vertex
        assert(
            stack[stack.count - 1].nfaNode == nil,
            "The leaf should never be generated by the code above, it should always be inserted into the prefix tree."
        )

        let actionList = actions(of: leafVertex)
        assert(!actionList.isEmpty, "Our prefix tree should always have actions on the leaves by construction.")

        var activeReverseSuffixTreeVertex = reverseSuffixTreeRoots.root(forActions: actionList.sorted()) {
            var newNode = ImmutableCharNFANodeBuilder(nfa: &nfa)
            newNode.addActions(actionList)
            let root = reverseSuffixTree.appendVertex(nodeID: newNode.nodeID)
            newNode.finalize(into: &nfa)
            return root
        }

        var destinationNodeID = reverseSuffixTree.nodeID(of: activeReverseSuffixTreeVertex)

        var stackPosition = stack.count - 2
        while true {
            let sourceVertex = stack[stackPosition].vertex
            let term = termIndex(of: stack[stackPosition].currentEdge)

            // This is the end condition: when we meet a node that has already been generated,
            // we just need to connect our backward tree to the forward tree.
            //
            // We *must not* add this last node to the reverse-suffix tree. That node can have
            // transitions back to earlier part of the prefix tree. If the prefix tree "caches"
            // such node, it would create new transitions that did not exist in the source language.
            if stack[stackPosition].nfaNode != nil {
                // In stack order, as the nodes' transitions are written into the NFA in the order they finalize.
                for index in (stackPosition + 1)..<stack.count {
                    stack[index].finalizeNFANode(into: &nfa)
                }
                stack.removeSubrange((stackPosition + 1)...)
                stack[stackPosition]
                    .withNFANode { sourceNode in
                        alphabet.generateGraph(alphabetTerm(term), nfa: &nfa, source: &sourceNode, destination: destinationNodeID)
                    }
                return
            }
            stackPosition -= 1

            assert(
                !hasActions(sourceVertex),
                "Any node with final actions should have been created before hitting the reverse suffix-tree."
            )

            if let child = reverseSuffixTree.child(of: activeReverseSuffixTreeVertex, termIndex: term) {
                activeReverseSuffixTreeVertex = child
            } else {
                var newNode = ImmutableCharNFANodeBuilder(nfa: &nfa)
                alphabet.generateGraph(alphabetTerm(term), nfa: &nfa, source: &newNode, destination: destinationNodeID)
                let newVertex = reverseSuffixTree.appendVertex(nodeID: newNode.nodeID)
                reverseSuffixTree.appendEdge(from: activeReverseSuffixTreeVertex, termIndex: term, to: newVertex)
                activeReverseSuffixTreeVertex = newVertex
                newNode.finalize(into: &nfa)
            }
            destinationNodeID = reverseSuffixTree.nodeID(of: activeReverseSuffixTreeVertex)

            assert(hasSingleEdge(sourceVertex))
            removeEdges(of: sourceVertex)
        }
    }

    // The prefix tree stops growing once the patterns are added: its columns are cut to their counts, and the action
    // lists' tails, which only adding an action reads, are dropped.
    private mutating func releaseBuildOnlyStorage() {
        firstEdge.shrinkToFit()
        lastEdge.shrinkToFit()
        actionsHead.shrinkToFit()
        actionsTail = UInt32Vector()
        edgeTerm.shrinkToFit()
        edgeChild.shrinkToFit()
        nextEdge.shrinkToFit()
        previousEdge.shrinkToFit()
    }

    // MARK: Vertices

    private mutating func appendVertex() -> Int {
        let vertex = firstEdge.count
        firstEdge.append(Self.endOfList)
        lastEdge.append(Self.endOfList)
        actionsHead.append(Self.endOfList)
        actionsTail.append(Self.endOfList)
        return vertex
    }

    private func hasEdges(_ vertex: Int) -> Bool {
        firstEdge[vertex] != Self.endOfList
    }

    private func hasSingleEdge(_ vertex: Int) -> Bool {
        hasEdges(vertex) && firstEdge[vertex] == lastEdge[vertex]
    }

    private func firstEdge(of vertex: Int) -> UInt32? {
        let edge = firstEdge[vertex]
        return edge == Self.endOfList ? nil : edge
    }

    private func lastEdge(of vertex: Int) -> UInt32? {
        let edge = lastEdge[vertex]
        return edge == Self.endOfList ? nil : edge
    }

    // Takes every edge off the vertex's list; the edges stay in the tables.
    private mutating func removeEdges(of vertex: Int) {
        firstEdge[vertex] = Self.endOfList
        lastEdge[vertex] = Self.endOfList
    }

    private func hasActions(_ vertex: Int) -> Bool {
        actionsHead[vertex] != Self.endOfList
    }

    // MARK: Edges

    private func edgeFollowing(_ edge: UInt32) -> UInt32? {
        let next = nextEdge[Int(edge)]
        return next == Self.endOfList ? nil : next
    }

    // Marks the edge for removeEdgesMarkedForDeletion(from:) to take off its vertex's list.
    private mutating func markForDeletion(_ edge: UInt32) {
        edgeTerm[Int(edge)] |= Self.markedForDeletion
    }

    private func termIndex(of edge: UInt32) -> Int {
        Int(edgeTerm[Int(edge)] & ~Self.markedForDeletion)
    }

    private func childVertex(of edge: UInt32) -> Int {
        Int(edgeChild[Int(edge)])
    }

    private func edge(from vertex: Int, termIndex: Int) -> UInt32? {
        var edge = firstEdge[vertex]
        while edge != Self.endOfList {
            if self.termIndex(of: edge) == termIndex {
                return edge
            }
            edge = nextEdge[Int(edge)]
        }
        return nil
    }

    private mutating func appendEdge(from vertex: Int, termIndex: Int, to child: Int) {
        let edge = UInt32(edgeTerm.count)
        let tail = lastEdge[vertex]
        edgeTerm.append(UInt32(termIndex))
        edgeChild.append(UInt32(child))
        nextEdge.append(Self.endOfList)
        previousEdge.append(tail)
        if tail == Self.endOfList {
            firstEdge[vertex] = edge
        } else {
            nextEdge[Int(tail)] = edge
        }
        lastEdge[vertex] = edge
    }

    private mutating func unlink(_ edge: UInt32, from vertex: Int) {
        let previous = previousEdge[Int(edge)]
        let next = nextEdge[Int(edge)]
        if previous == Self.endOfList {
            firstEdge[vertex] = next
        } else {
            nextEdge[Int(previous)] = next
        }
        if next == Self.endOfList {
            lastEdge[vertex] = previous
        } else {
            previousEdge[Int(next)] = previous
        }
    }

    private mutating func removeEdgesMarkedForDeletion(from vertex: Int) {
        var edge = firstEdge[vertex]
        while edge != Self.endOfList {
            let next = nextEdge[Int(edge)]
            if edgeTerm[Int(edge)] & Self.markedForDeletion != 0 {
                unlink(edge, from: vertex)
            }
            edge = next
        }
    }

    // MARK: Actions

    private func hasAction(_ action: UInt64, at vertex: Int) -> Bool {
        let actionIDs = actionID.span
        var entry = actionsHead[vertex]
        while entry != Self.endOfList {
            if actionIDs[Int(entry)] == action {
                return true
            }
            entry = nextAction[Int(entry)]
        }
        return false
    }

    private mutating func appendAction(_ action: UInt64, to vertex: Int) {
        let entry = UInt32(nextAction.count)
        let tail = actionsTail[vertex]
        actionID.append(action)
        nextAction.append(Self.endOfList)
        if tail == Self.endOfList {
            actionsHead[vertex] = entry
        } else {
            nextAction[Int(tail)] = entry
        }
        actionsTail[vertex] = entry
    }

    private func forEachAction(of vertex: Int, _ body: (UInt64) -> Void) {
        let actionIDs = actionID.span
        var entry = actionsHead[vertex]
        while entry != Self.endOfList {
            body(actionIDs[Int(entry)])
            entry = nextAction[Int(entry)]
        }
    }

    private func addActions(of vertex: Int, to node: inout ImmutableCharNFANodeBuilder) {
        forEachAction(of: vertex) { node.addAction($0) }
    }

    private func actions(of vertex: Int) -> [UInt64] {
        var actions: [UInt64] = []
        forEachAction(of: vertex) { actions.append($0) }
        return actions
    }
}
