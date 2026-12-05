// Copyright (C) 2014 Apple Inc. All rights reserved.
// Copyright (C) 2015 Apple Inc. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2014, 2015 Apple Inc. All rights reserved.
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

struct ImmutableNFANode {
    var rangesStart: UInt32 = 0
    var rangesEnd: UInt32 = 0
    var epsilonTransitionTargetsStart: UInt32 = 0
    var epsilonTransitionTargetsEnd: UInt32 = 0
    var actionStart: UInt32 = 0
    var actionEnd: UInt32 = 0
}

/// An NFA's tables, in Vectors, so that they come from and go back to WebKit's allocator.
///
/// A node is six words, its fields in `ImmutableNFANode`'s order; a transition is three: its targets' start and end,
/// then its first character in the low byte and its last in the next.
struct NFA: ~Copyable {
    static let wordsPerNode = 6
    static let wordsPerTransition = 3

    private(set) var nodeWords = UInt32Vector()
    private(set) var transitionWords = UInt32Vector()
    private(set) var targets = UInt32Vector()
    private(set) var epsilonTransitionsTargets = UInt32Vector()
    private(set) var actions = UInt64Vector()

    // Scratch for the node builders: each finalized builder leaves its emptied range list and its target sets' tables
    // here, and the next builders take them instead of allocating. A finished NFA hands them to the next one built in
    // the same compile.
    fileprivate var builderScratch = BuilderScratch()

    /// The node builders' scratch of a finished NFA, for the next NFA's builders.
    struct BuilderScratch: ~Copyable {
        fileprivate var rangeLists = UniqueArray<MutableUInt32SetRangeList>()
        // Also the pool of the node sets that converting the NFA to a DFA drops, so that one pool serves the compile.
        var targetTables = ImmutableCharNFANodeBuilder.TargetSet.SpareTables()

        init() {
        }
    }

    init() {
        reserveFirstTransitions()
    }

    /// An empty NFA whose node builders reuse the scratch of an NFA built before it.
    init(reusing builderScratch: consuming BuilderScratch) {
        self.builderScratch = builderScratch
        reserveFirstTransitions()
    }

    /// Reserves 16 transitions up front, as many as WTF::Vector's first growth holds.
    private mutating func reserveFirstTransitions() {
        transitionWords.reserveCapacity(16 * Self.wordsPerTransition)
    }

    /// Keeps the emptied range list of a finalized node builder for the next builder.
    ///
    /// The list of spare range lists starts empty for each compile, so it takes WTF::Vector's first capacity, 16
    /// lists, rather than growing four more times from one list to reach 16.
    fileprivate mutating func reclaimRangeList(_ ranges: consuming MutableUInt32SetRangeList) {
        if builderScratch.rangeLists.capacity == 0 {
            builderScratch.rangeLists.reserveCapacity(16)
        }
        builderScratch.rangeLists.append(ranges)
    }

    /// Takes the node builders' scratch once every node's builder is finalized.
    mutating func takeBuilderScratch() -> BuilderScratch {
        var scratch = BuilderScratch()
        swap(&scratch, &builderScratch)
        return scratch
    }

    var nodeCount: Int {
        nodeWords.count / Self.wordsPerNode
    }

    var transitionCount: Int {
        transitionWords.count / Self.wordsPerTransition
    }

    /// Adds a node with empty transitions and actions, and returns its ID.
    mutating func appendNode() -> UInt32 {
        let nodeID = UInt32(nodeCount)
        for _ in 0..<Self.wordsPerNode {
            nodeWords.append(0)
        }
        return nodeID
    }

    mutating func setNode(_ nodeID: UInt32, to node: ImmutableNFANode) {
        let start = Int(nodeID) * Self.wordsPerNode
        var words = nodeWords.mutableSpan
        words[start] = node.rangesStart
        words[start + 1] = node.rangesEnd
        words[start + 2] = node.epsilonTransitionTargetsStart
        words[start + 3] = node.epsilonTransitionTargetsEnd
        words[start + 4] = node.actionStart
        words[start + 5] = node.actionEnd
    }

    mutating func appendTransition(targetStart: UInt32, targetEnd: UInt32, first: UInt8, last: UInt8) {
        transitionWords.append(targetStart)
        transitionWords.append(targetEnd)
        transitionWords.append(UInt32(first) | UInt32(last) << 8)
    }

    mutating func appendTarget(_ target: UInt32) {
        targets.append(target)
    }

    mutating func appendEpsilonTransitionsTarget(_ target: UInt32) {
        epsilonTransitionsTargets.append(target)
    }

    mutating func appendAction(_ action: UInt64) {
        actions.append(action)
    }
}

/// Builds one node of an NFA.
///
/// The node's transitions and actions are written into the NFA by `finalize(into:)`; the NFA is complete once every
/// node's builder is finalized.
struct ImmutableCharNFANodeBuilder: ~Copyable {
    typealias TargetSet = OrderedUInt32Set

    let nodeID: UInt32
    private var ranges: MutableUInt32SetRangeList
    private var epsilonTransitionTargets = TargetSet()
    private var actions = NoncopyableOrderedUInt64Set()

    init(nfa: inout NFA) {
        nodeID = nfa.appendNode()
        ranges = nfa.builderScratch.rangeLists.popLast() ?? MutableUInt32SetRangeList()
    }

    mutating func addTransition(first: UInt8, last: UInt8, target: UInt32, nfa: inout NFA) {
        ranges.extend(
            CollectionOfOne((first: first, last: last, data: target)),
            reusing: &nfa.builderScratch.targetTables
        ) { target, spareTables in
            var targets = TargetSet()
            targets.insert(target, reusing: &spareTables)
            return targets
        } merge: { existingTargets, target, spareTables in
            existingTargets.insert(target, reusing: &spareTables)
        }
    }

    mutating func addEpsilonTransition(to target: UInt32, nfa: inout NFA) {
        epsilonTransitionTargets.insert(target, reusing: &nfa.builderScratch.targetTables)
    }

    mutating func addActions(_ actions: [UInt64]) {
        self.actions.formUnion(actions)
    }

    mutating func addAction(_ action: UInt64) {
        actions.insert(action)
    }

    consuming func finalize(into nfa: inout NFA) {
        var node = ImmutableNFANode()

        node.actionStart = UInt32(nfa.actions.count)
        actions.forEachElement { nfa.appendAction($0) }
        node.actionEnd = UInt32(nfa.actions.count)

        node.epsilonTransitionTargetsStart = UInt32(nfa.epsilonTransitionsTargets.count)
        epsilonTransitionTargets.forEachElement { nfa.appendEpsilonTransitionsTarget($0) }
        node.epsilonTransitionTargetsEnd = UInt32(nfa.epsilonTransitionsTargets.count)
        nfa.builderScratch.targetTables.reclaim(epsilonTransitionTargets)

        node.rangesStart = UInt32(nfa.transitionCount)
        var nextRangeIndex = ranges.firstRangeIndex
        while let rangeIndex = nextRangeIndex {
            let targetStart = UInt32(nfa.targets.count)
            ranges.ranges[rangeIndex].data.forEachElement { nfa.appendTarget($0) }
            let first = ranges.ranges[rangeIndex].first
            let last = ranges.ranges[rangeIndex].last
            nfa.appendTransition(targetStart: targetStart, targetEnd: UInt32(nfa.targets.count), first: first, last: last)
            nextRangeIndex = ranges.rangeIndex(after: rangeIndex)
        }
        node.rangesEnd = UInt32(nfa.transitionCount)

        nfa.setNode(nodeID, to: node)

        ranges.removeAll(reusing: &nfa.builderScratch.targetTables)
        nfa.reclaimRangeList(ranges)
    }
}
