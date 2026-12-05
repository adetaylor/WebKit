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

struct DFACombiner: ~Copyable {
    private var dfas = UniqueArray<DFA>()

    mutating func addDFA(_ dfa: consuming DFA) {
        dfa.minimize()
        dfas.append(dfa)
    }

    mutating func combineDFAs(minimumSize: Int, handler: (consuming DFA) -> Void) {
        for index in dfas.indices.reversed() where dfas[index].graphSize > minimumSize {
            handler(dfas.remove(at: index))
        }

        var mergerScratch = DFAMerger.Scratch()
        while let a = dfas.popLast() {
            guard let b = dfas.popLast() else {
                handler(a)
                return
            }

            var c = DFAMerger.merge(a, b, reusing: &mergerScratch)
            if c.graphSize > minimumSize || dfas.isEmpty {
                // Minimizing is somewhat expensive. We only do it in bulk when we reach the threshold
                // to reduce the load.
                c.minimize()
            }

            if c.graphSize > minimumSize {
                handler(c)
            } else {
                dfas.append(c)
            }
        }
    }
}

private struct DFAMerger: ~Copyable {
    private static let invalidNodeIndex: UInt32 = 0xFFFF_FFFF

    /// The lists a merge works in, which one combine reuses from merge to merge: each merge ends with them empty, and
    /// their buffers are kept.
    struct Scratch: ~Copyable {
        // The signature of each output node, by node index.
        fileprivate var nodeSignatures: [UInt64] = []
        fileprivate var unprocessedNodes: [(signature: UInt64, nodeID: UInt32)] = []
        fileprivate var combinedTransitions = MutableUInt64RangeList()
    }

    private let a: DFA
    private let b: DFA
    private var output = DFA()
    // The table that finds a signature's node: hashed as WTF hashes, which costs less per transition than Swift's
    // Hasher. Lookups only, so the table's order is not observed.
    private var nodeSlots = HashTableSlots()
    private var scratch = Scratch()

    static func merge(_ a: consuming DFA, _ b: consuming DFA, reusing scratch: inout Scratch) -> DFA {
        var merger = DFAMerger(a: a, b: b)
        swap(&merger.scratch, &scratch)
        merger.merge()
        merger.scratch.nodeSignatures.removeAll(keepingCapacity: true)
        swap(&merger.scratch, &scratch)
        return merger.output
    }

    private init(a: consuming DFA, b: consuming DFA) {
        self.a = a
        self.b = b
    }

    /// Extends `combinedTransitions` with the transitions of node `nodeIndex` of `dfa`, read in place.
    private static func extend(
        _ combinedTransitions: inout MutableUInt64RangeList,
        withTransitionsOf nodeIndex: UInt32,
        in dfa: borrowing DFA,
        forA: Bool
    ) {
        var indices = dfa.node(at: Int(nodeIndex)).transitionIndices.makeIterator()
        combinedTransitions.extend(
            next: {
                guard let index = indices.next() else {
                    return nil
                }
                let range = dfa.transitionRange(at: index)
                return (first: range.first, last: range.last, data: dfa.transitionDestination(at: index))
            },
            convert: { Self.signature(target: $0, of: .max, forA: forA) },
            merge: { $0 = Self.signature(target: $1, of: $0, forA: forA) }
        )
    }

    private mutating func merge() {
        getOrCreateCombinedNode(Self.signature(a.root, b.root))

        // The list is moved out of the scratch for the merge, so that reading `a` and `b` while extending it does not
        // overlap an access to `self`.
        var combinedTransitions = MutableUInt64RangeList()
        swap(&combinedTransitions, &scratch.combinedTransitions)
        defer {
            swap(&combinedTransitions, &scratch.combinedTransitions)
        }
        while let (unprocessedNode, sourceNodeID) = scratch.unprocessedNodes.popLast() {
            combinedTransitions.removeAll()

            let indexA = Self.indexA(unprocessedNode)
            if indexA != Self.invalidNodeIndex {
                Self.extend(&combinedTransitions, withTransitionsOf: indexA, in: a, forA: true)
            }

            let indexB = Self.indexB(unprocessedNode)
            if indexB != Self.invalidNodeIndex {
                Self.extend(&combinedTransitions, withTransitionsOf: indexB, in: b, forA: false)
            }

            let transitionsStart = output.transitionCount
            var nextRangeIndex = combinedTransitions.firstRangeIndex
            while let rangeIndex = nextRangeIndex {
                let range = combinedTransitions.ranges[rangeIndex]
                let targetNodeID = getOrCreateCombinedNode(range.data)
                output.appendTransition(CharRange(first: range.first, last: range.last), to: targetNodeID)
                nextRangeIndex = combinedTransitions.rangeIndex(after: rangeIndex)
            }
            let transitionsLength = output.transitionCount - transitionsStart

            output.updateNode(at: Int(sourceNodeID)) {
                $0.setTransitions(start: UInt32(transitionsStart), length: UInt8(truncatingIfNeeded: transitionsLength))
            }
        }
    }

    private static func signature(_ indexA: UInt32, _ indexB: UInt32) -> UInt64 {
        UInt64(indexA) << 32 | UInt64(indexB)
    }

    private static func signature(target: UInt32, of signature: UInt64, forA: Bool) -> UInt64 {
        forA ? Self.signature(target, indexB(signature)) : Self.signature(indexA(signature), target)
    }

    private static func indexA(_ signature: UInt64) -> UInt32 {
        UInt32(truncatingIfNeeded: signature >> 32)
    }

    private static func indexB(_ signature: UInt64) -> UInt32 {
        UInt32(truncatingIfNeeded: signature)
    }

    @discardableResult
    private mutating func getOrCreateCombinedNode(_ newNodeSignature: UInt64) -> UInt32 {
        let (entry, isNewEntry) = nodeSlots.findOrInsert(hash: HashTableHashing.intHash(newNodeSignature)) {
            scratch.nodeSignatures[$0] == newNodeSignature
        }
        if !isNewEntry {
            return UInt32(entry)
        }

        output.appendNode(DFANode())
        let newNodeIndex = UInt32(output.nodeCount - 1)
        // Every output node is made here, so a node's entry is its index.
        assert(Int(newNodeIndex) == entry)
        scratch.nodeSignatures.append(newNodeSignature)
        scratch.unprocessedNodes.append((newNodeSignature, newNodeIndex))

        let indexA = Self.indexA(newNodeSignature)
        let nodeA = indexA != Self.invalidNodeIndex ? a.node(at: Int(indexA)) : DFANode()
        let indexB = Self.indexB(newNodeSignature)
        let nodeB = indexB != Self.invalidNodeIndex ? b.node(at: Int(indexB)) : DFANode()

        let actionsStart = output.actions.count
        if Int(nodeA.actionsLength) + Int(nodeB.actionsLength) <= 1 {
            // A set of at most one action iterates as that action, so the node needs no hash table.
            if nodeA.hasActions {
                output.appendActions(CollectionOfOne(nodeA.actions(in: a)[0]))
            }
            if nodeB.hasActions {
                output.appendActions(CollectionOfOne(nodeB.actions(in: b)[0]))
            }
        } else {
            var actions = NoncopyableOrderedUInt64Set()
            actions.formUnion(nodeA.actions(in: a))
            actions.formUnion(nodeB.actions(in: b))
            output.appendActions(of: actions)
        }
        let actionsLength = UInt16(truncatingIfNeeded: output.actions.count - actionsStart)
        output.updateNode(at: Int(newNodeIndex)) { $0.setActions(start: UInt32(actionsStart), length: actionsLength) }
        return newNodeIndex
    }
}
