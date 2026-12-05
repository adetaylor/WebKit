// Copyright (C) 2014, 2015 Apple Inc. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import wtf

enum NFAToDFA {
    /// A set of NFA nodes, held as `OrderedUInt32Set` holds one, that adds up its nodes' table hashes as it inserts them,
    /// so that the table of DFA nodes hashes it without a pass over its nodes.
    ///
    /// Only the conversion's sets keep the sum: the NFA's target sets and the action sets, `OrderedUInt32Set` and
    /// `NoncopyableOrderedUInt64Set`, would pay for it at every insertion and never read it.
    fileprivate struct NodeIDSet: OrderedIntegerSet, MutableRangeData, ~Copyable {
        typealias Element = UInt32
        typealias Table = UniqueArray<UInt32>
        typealias SpareTables = OrderedUInt32Set.SpareTables

        var keys = UniqueArray<UInt32>()
        var count = 0
        /// The sum of the nodes' `HashTableHashing.intHash`.
        ///
        /// It does not depend on the order the table holds the nodes in, so a copy, which adds the nodes up again,
        /// has the same sum.
        private(set) var nodeHashSum: UInt32 = 0

        var slots: Span<UInt32> {
            @_lifetime(borrow self)
            borrowing get {
                keys.span
            }
        }

        init() {
        }

        static func makeEmpty() -> Self {
            Self()
        }

        mutating func elementWasInserted(hash: Int) {
            nodeHashSum &+= UInt32(truncatingIfNeeded: hash)
        }

        func copy(reusing spareTables: inout SpareTables) -> Self {
            copy(reusingTablesOf: &spareTables)
        }

        consuming func discard(into spareTables: inout SpareTables) {
            spareTables.reclaim(self)
        }
    }

    /// `MutableUInt32SetRangeList` of `NodeIDSet`: the combined transitions of a DFA node.
    fileprivate struct NodeIDSetRangeList: MutableRangeList, ~Copyable {
        typealias Data = NodeIDSet

        struct Range: MutableRangeListRange, ~Copyable {
            var data: Data
            var nextRangeIndex: UInt32
            var first: UInt8
            var last: UInt8

            static func make(data: consuming Data, nextRangeIndex: UInt32, first: UInt8, last: UInt8) -> Self {
                assert(first <= last)
                return Self(data: data, nextRangeIndex: nextRangeIndex, first: first, last: last)
            }

            consuming func takeData() -> Data {
                data
            }
        }

        var ranges = UniqueArray<Range>()
    }

    /// The NFA node set of each DFA node, indexed by DFA node ID, and the table that finds a set's DFA node.
    ///
    /// A set's nodes are kept in the order the set iterated them when its DFA node was made. The tables are Vectors, so
    /// what they free at the end of a conversion goes back to fastMalloc.
    private struct UniqueNodeIDSets: ~Copyable {
        private static var minimumTableSize: Int { 128 }
        private static var emptySlot: UInt32 { .max }

        private var slots = UInt32Vector(repeating: emptySlot, count: minimumTableSize)
        private var hashes = UInt32Vector()
        private var nodeIDEnds = UInt32Vector(repeating: 0, count: 1)
        private(set) var nodeIDs = UInt32Vector()

        var count: Int {
            hashes.count
        }

        func nodeIDRange(ofDFANode dfaNodeID: UInt32) -> Range<Int> {
            Int(nodeIDEnds[Int(dfaNodeID)])..<Int(nodeIDEnds[Int(dfaNodeID) + 1])
        }

        /// Returns the DFA node of `nodeSet`, adding the set as the next DFA node if it is new.
        mutating func findOrAdd(_ nodeSet: borrowing NodeIDSet) -> (dfaNodeID: UInt32, isNewNode: Bool) {
            // A sum, so the hash does not depend on the order the set iterates its nodes in. No DFA node's ID depends on
            // the hash: IDs are given in the order the sets are first found.
            let hash = nodeSet.nodeHashSum
            let mask = slots.count - 1
            var index = Int(hash) & mask
            var probeCount = 0
            while true {
                let dfaNodeID = slots[index]
                if dfaNodeID == Self.emptySlot {
                    break
                }
                if hashes[Int(dfaNodeID)] == hash && contains(nodeSet, asDFANode: dfaNodeID) {
                    return (dfaNodeID, false)
                }
                index = HashTableHashing.nextProbeIndex(index, probeCount: &probeCount, mask: mask)
            }

            let dfaNodeID = UInt32(hashes.count)
            slots[index] = dfaNodeID
            hashes.append(hash)
            nodeSet.forEachElement { nodeIDs.append($0) }
            nodeIDEnds.append(UInt32(nodeIDs.count))
            if hashes.count * 2 >= slots.count {
                rehash(tableSize: slots.count * 2)
            }
            return (dfaNodeID, true)
        }

        private func contains(_ nodeSet: borrowing NodeIDSet, asDFANode dfaNodeID: UInt32) -> Bool {
            let range = nodeIDRange(ofDFANode: dfaNodeID)
            guard range.count == nodeSet.count else {
                return false
            }
            let nodeIDs = nodeIDs.span
            for index in range where !nodeSet.contains(nodeIDs[index]) {
                return false
            }
            return true
        }

        private mutating func rehash(tableSize: Int) {
            slots = UInt32Vector(repeating: Self.emptySlot, count: tableSize)
            let mask = tableSize - 1
            let hashes = hashes.span
            for dfaNodeID in hashes.indices {
                let hash = hashes[dfaNodeID]
                var index = Int(hash) & mask
                var probeCount = 0
                while slots[index] != Self.emptySlot {
                    index = HashTableHashing.nextProbeIndex(index, probeCount: &probeCount, mask: mask)
                }
                slots[index] = UInt32(dfaNodeID)
            }
        }
    }

    private struct State: ~Copyable {
        /// The epsilon closure of node `n`, excluding `n`, is `closureTargets[closureBounds[n]..<closureBounds[n + 1]]`.
        private let closureTargets: UInt32Vector
        private let closureBounds: UInt32Vector
        var dfa = DFA()
        var nodeSets = UniqueNodeIDSets()
        var unprocessedNodes: [UInt32] = []
        private var transitions: [(first: UInt8, last: UInt8, data: Range<UInt32>)] = []

        init(nfa: borrowing SerializedNFA.View, nodeCount: Int) {
            var closureTargets = UInt32Vector()
            var closureBounds = UInt32Vector()
            closureBounds.reserveCapacity(nodeCount + 1)
            closureBounds.append(0)

            // Node n is in the closure being built when closureOwners[n] is the node whose closure it is, so one table,
            // and one stack of unprocessed nodes, serve every node's closure.
            var closureOwners = UInt32Vector(repeating: UInt32.max, count: nodeCount)
            var owners = closureOwners.mutableSpan
            var unprocessedNodes: [UInt32] = []
            for nodeID in 0..<UInt32(nodeCount) {
                owners[Int(nodeID)] = nodeID
                unprocessedNodes.append(nodeID)
                while let unprocessedNodeID = unprocessedNodes.popLast() {
                    let node = nfa.node(at: unprocessedNodeID)
                    for epsilonTargetIndex in node.epsilonTransitionTargetsStart..<node.epsilonTransitionTargetsEnd {
                        let targetNodeID = nfa.epsilonTransitionsTarget(at: epsilonTargetIndex)
                        if owners[Int(targetNodeID)] != nodeID {
                            owners[Int(targetNodeID)] = nodeID
                            unprocessedNodes.append(targetNodeID)
                            closureTargets.append(targetNodeID)
                        }
                    }
                }
                closureBounds.append(UInt32(closureTargets.count))
            }
            self.closureTargets = closureTargets
            self.closureBounds = closureBounds
        }

        @_lifetime(borrow self)
        borrowing func closure(of nodeID: UInt32) -> Span<UInt32> {
            let closureBounds = closureBounds.span
            return closureTargets.span.extracting(Int(closureBounds[Int(nodeID)])..<Int(closureBounds[Int(nodeID) + 1]))
        }

        mutating func dfaNode(for nodeSet: borrowing NodeIDSet, in nfa: borrowing SerializedNFA.View) -> UInt32 {
            let (dfaNodeID, isNewNode) = nodeSets.findOrAdd(nodeSet)
            guard isNewNode else {
                return dfaNodeID
            }

            var actions = NoncopyableOrderedUInt64Set()
            nodeSet.forEachElement { nfaNodeID in
                let nfaNode = nfa.node(at: nfaNodeID)
                for actionIndex in nfaNode.actionStart..<nfaNode.actionEnd {
                    actions.insert(nfa.action(at: actionIndex))
                }
            }

            let actionsStart = UInt32(dfa.actions.count)
            dfa.appendActions(of: actions)
            guard let actionsLength = UInt16(exactly: actions.count) else {
                preconditionFailure("Too many actions for the current DFANode size.")
            }
            var newDFANode = DFANode()
            newDFANode.setActions(start: actionsStart, length: actionsLength)

            assert(dfa.nodeCount + 1 == nodeSets.count)
            dfa.appendNode(newDFANode)
            unprocessedNodes.append(dfaNodeID)
            return dfaNodeID
        }

        mutating func combinedTransition(
            of dfaNodeID: UInt32,
            in nfa: borrowing SerializedNFA.View,
            into combinedRangeList: inout NodeIDSetRangeList,
            reusing spareTables: inout NodeIDSet.SpareTables
        ) {
            combinedRangeList.removeAll(reusing: &spareTables)
            let closureTargets = closureTargets.span
            let closureBounds = closureBounds.span

            for index in nodeSets.nodeIDRange(ofDFANode: dfaNodeID) {
                let node = nfa.node(at: nodeSets.nodeIDs[index])
                transitions.removeAll(keepingCapacity: true)
                for transitionIndex in node.rangesStart..<node.rangesEnd {
                    transitions.append(nfa.transition(at: transitionIndex))
                }
                combinedRangeList.extend(transitions, reusing: &spareTables) { targets, spareTables in
                    var result = NodeIDSet()
                    for targetIndex in targets {
                        let target = nfa.target(at: targetIndex)
                        result.insert(target, reusing: &spareTables)
                        result.formUnion(
                            closureTargets.extracting(Int(closureBounds[Int(target)])..<Int(closureBounds[Int(target) + 1])),
                            reusing: &spareTables
                        )
                    }
                    return result
                } merge: { destination, targets, spareTables in
                    for targetIndex in targets {
                        let target = nfa.target(at: targetIndex)
                        if destination.insert(target, reusing: &spareTables) {
                            destination.formUnion(
                                closureTargets.extracting(Int(closureBounds[Int(target)])..<Int(closureBounds[Int(target) + 1])),
                                reusing: &spareTables
                            )
                        }
                    }
                }
            }
        }
    }

    /// The storage `convert` builds a DFA in and keeps for the next NFA's.
    ///
    /// It holds the buffer of an image small enough to be read from memory and the combined transitions of the DFA
    /// node being processed. Its owner keeps one for the NFAs of one compile, never across compiles.
    struct Scratch: ~Copyable {
        fileprivate var imageBuffer = ByteVector()
        fileprivate var combinedRangeList = NodeIDSetRangeList()

        init() {
        }
    }

    /// Returns nil when the NFA cannot be written to its temporary file.
    ///
    /// The node sets it drops leave their tables in
    /// `spareTables`, the pool the NFA's node builders used.
    static func convert(
        _ nfa: consuming NFA,
        folder: inout TemporaryNFAFolder,
        scratch: inout Scratch,
        spareTables: inout OrderedUInt32Set.SpareTables
    ) -> DFA? {
        guard let serializedNFA = SerializedNFA(nfa, folder: &folder, imageBuffer: &scratch.imageBuffer) else {
            return nil
        }
        let dfa = Self.dfa(of: serializedNFA, combinedRangeList: &scratch.combinedRangeList, spareTables: &spareTables)
        scratch.imageBuffer = (consume serializedNFA).takeImageBuffer()
        return dfa
    }

    private static func dfa(
        of serializedNFA: borrowing SerializedNFA,
        combinedRangeList: inout NodeIDSetRangeList,
        spareTables: inout NodeIDSet.SpareTables
    ) -> DFA {
        let nfa = serializedNFA.view
        var state = State(nfa: nfa, nodeCount: serializedNFA.nodeCount)
        let root = serializedNFA.root
        var initialSet = NodeIDSet()
        initialSet.insert(root)
        initialSet.formUnion(state.closure(of: root))
        _ = state.dfaNode(for: initialSet, in: nfa)

        // Grows only for the first NFA of the group; the later ones reuse its storage.
        combinedRangeList.reserveCapacity(128)
        while let dfaNodeID = state.unprocessedNodes.popLast() {
            state.combinedTransition(of: dfaNodeID, in: nfa, into: &combinedRangeList, reusing: &spareTables)

            let transitionsStart = UInt32(state.dfa.transitionCount)
            var nextRangeIndex = combinedRangeList.firstRangeIndex
            while let rangeIndex = nextRangeIndex {
                let targetNodeID = state.dfaNode(for: combinedRangeList.ranges[rangeIndex].data, in: nfa)
                let range = CharRange(first: combinedRangeList.ranges[rangeIndex].first, last: combinedRangeList.ranges[rangeIndex].last)
                state.dfa.appendTransition(range, to: targetNodeID)
                nextRangeIndex = combinedRangeList.rangeIndex(after: rangeIndex)
            }
            let transitionsLength = UInt8(truncatingIfNeeded: state.dfa.transitionCount - Int(transitionsStart))

            state.dfa.updateNode(at: Int(dfaNodeID)) { $0.setTransitions(start: transitionsStart, length: transitionsLength) }
        }
        combinedRangeList.removeAll(reusing: &spareTables)

        return state.dfa
    }
}
