// Copyright (C) 2015 Apple Inc. All rights reserved.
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

struct CharRange {
    var first: UInt8
    var last: UInt8

    var size: Int {
        Int(last) - Int(first) + 1
    }
}

// A DFANode abstract the transition table out of a DFA state. If a state is accepting, the DFANode also have
// the actions for that state.
struct DFANode {
    private(set) var actionsStart: UInt32 = 0
    private(set) var transitionsStart: UInt32 = 0
    private(set) var actionsLength: UInt16 = 0
    private(set) var transitionsLength: UInt8 = 0
    private(set) var isKilled = false

    init() {}

    // A node is three words in its DFA's table: its actions' start, its transitions' start, and its actions' length,
    // transitions' length and killed flag.
    fileprivate init(words: Span<UInt32>, at index: Int) {
        actionsStart = words[index]
        transitionsStart = words[index + 1]
        let lengths = words[index + 2]
        actionsLength = UInt16(truncatingIfNeeded: lengths)
        transitionsLength = UInt8(truncatingIfNeeded: lengths >> 16)
        isKilled = lengths >> 24 != 0
    }

    fileprivate func write(to words: inout MutableSpan<UInt32>, at index: Int) {
        words[index] = actionsStart
        words[index + 1] = transitionsStart
        words[index + 2] = UInt32(actionsLength) | UInt32(transitionsLength) << 16 | (isKilled ? 1 << 24 : 0)
    }

    var hasActions: Bool {
        actionsLength != 0
    }

    var transitionIndices: Range<Int> {
        Int(transitionsStart)..<Int(transitionsStart) + Int(transitionsLength)
    }

    var actionIndices: Range<Int> {
        Int(actionsStart)..<Int(actionsStart) + Int(actionsLength)
    }

    mutating func setActions(start: UInt32, length: UInt16) {
        assert(actionsLength == 0)
        actionsStart = start
        actionsLength = length
    }

    mutating func setTransitions(start: UInt32, length: UInt8) {
        assert(transitionsStart == 0)
        assert(transitionsLength == 0)
        transitionsStart = start
        transitionsLength = length
    }

    /// The node's actions, read in place.
    @_lifetime(borrow dfa)
    func actions(in dfa: borrowing DFA) -> Span<UInt64> {
        dfa.actions.span.extracting(actionIndices)
    }

    func containsTransition(_ character: UInt8, in dfa: borrowing DFA) -> Bool {
        // Called from DFAMinimizer, this loops though a maximum of 128 transitions, so it's not too slow.
        assert(transitionsLength <= 128)
        for index in transitionIndices {
            let range = dfa.transitionRange(at: index)
            if range.first <= character && range.last >= character {
                return true
            }
        }
        return false
    }

    fileprivate mutating func markKilled() {
        assert(!isKilled)
        isKilled = true
        actionsStart = 0
        actionsLength = 0
        transitionsStart = 0
        transitionsLength = 0
    }

    func canUseFallbackTransition(in dfa: borrowing DFA) -> Bool {
        // Transitions can contain '\0' if the expression has a end-of-line marker.
        // Fallback transitions cover 1-127. We have to be careful with the first.
        var indices = transitionIndices[...]
        guard let firstIndex = indices.first else {
            return false
        }

        var lastSeenCharacter: UInt8 = 0
        let firstRange = dfa.transitionRange(at: firstIndex)
        if firstRange.first == 0 {
            lastSeenCharacter = firstRange.last
            if lastSeenCharacter == 127 {
                return true
            }
            indices = indices.dropFirst()
        }

        for index in indices {
            let range = dfa.transitionRange(at: index)
            assert(range.first > lastSeenCharacter)
            if range.first != lastSeenCharacter + 1 {
                return false
            }
            if range.last == 127 {
                return true
            }
            lastSeenCharacter = range.last
        }
        return false
    }

    /// The target that most of the node's characters go to. `histogram` is scratch space, which a caller asking for many
    /// nodes' targets keeps so that no call allocates its own.
    func bestFallbackTarget(in dfa: borrowing DFA, histogram: inout [(target: UInt32, score: Int)]) -> UInt32 {
        assert(canUseFallbackTransition(in: dfa))

        var indices = transitionIndices[...]
        assert(!indices.isEmpty, "An empty range list cannot use a fallback transition.")
        if let firstIndex = indices.first, dfa.transitionRange(at: firstIndex).first == 0, dfa.transitionRange(at: firstIndex).last == 0 {
            indices = indices.dropFirst()
        }
        assert(!indices.isEmpty, "An empty range list matching only zero cannot use a fallback transition.")

        let firstIndex = indices.removeFirst()
        let firstRange = dfa.transitionRange(at: firstIndex)
        var bestTarget = dfa.transitionDestination(at: firstIndex)
        var bestTargetScore = firstRange.first == 0 ? firstRange.size - 1 : firstRange.size
        // A node has at most 256 ranges and few distinct targets, so the histogram is searched in order rather than
        // hashed; the first target to reach the best score wins either way.
        histogram.removeAll(keepingCapacity: true)
        histogram.reserveCapacity(indices.count + 1)
        histogram.append((target: bestTarget, score: bestTargetScore))

        for index in indices {
            let target = dfa.transitionDestination(at: index)
            let score: Int
            if let slot = histogram.firstIndex(where: { $0.target == target }) {
                histogram[slot].score += dfa.transitionRange(at: index).size
                score = histogram[slot].score
            } else {
                score = dfa.transitionRange(at: index).size
                histogram.append((target: target, score: score))
            }
            if score > bestTargetScore {
                bestTargetScore = score
                bestTarget = target
            }
        }
        return bestTarget
    }
}

// The DFA abstract a partial DFA graph in a compact form.
//
// Its tables are Vectors, so it is not copyable: a DFA moves from the converter to the minimizer,
// the combiner and the bytecode compiler, and is never copied whole.
struct DFA: ~Copyable {
    private var nodeWords = UInt32Vector()
    private(set) var actions = UInt64Vector()
    private var transitionRanges = CharRangeVector()
    private var transitionDestinations = UInt32Vector()
    var root: UInt32 = 0

    private static let wordsPerNode = 3

    init() {}

    static var empty: DFA {
        var dfa = DFA()
        dfa.appendNode(DFANode())
        return dfa
    }

    var nodeCount: Int { nodeWords.count / Self.wordsPerNode }
    var nodeIndices: Range<Int> { 0..<nodeCount }

    func node(at index: Int) -> DFANode {
        DFANode(words: nodeWords.span, at: index * Self.wordsPerNode)
    }

    mutating func appendNode(_ node: DFANode) {
        for _ in 0..<Self.wordsPerNode {
            nodeWords.append(0)
        }
        var words = nodeWords.mutableSpan
        node.write(to: &words, at: words.count - Self.wordsPerNode)
    }

    mutating func updateNode(at index: Int, _ update: (inout DFANode) -> Void) {
        var node = node(at: index)
        update(&node)
        var words = nodeWords.mutableSpan
        node.write(to: &words, at: index * Self.wordsPerNode)
    }

    var transitionCount: Int { transitionDestinations.count }

    func transitionRange(at index: Int) -> CharRange {
        transitionRanges[index]
    }

    func transitionDestination(at index: Int) -> UInt32 {
        transitionDestinations[index]
    }

    mutating func setTransitionDestination(at index: Int, to destination: UInt32) {
        transitionDestinations[index] = destination
    }

    mutating func appendTransition(_ range: CharRange, to destination: UInt32) {
        transitionRanges.append(range)
        transitionDestinations.append(destination)
    }

    mutating func appendActions(_ newActions: some Sequence<UInt64>) {
        for action in newActions {
            actions.append(action)
        }
    }

    /// Appends the actions of `newActions` in its iteration order.
    mutating func appendActions(of newActions: borrowing NoncopyableOrderedUInt64Set) {
        newActions.forEachElement { actions.append($0) }
    }

    var graphSize: Int {
        nodeIndices.count { !node(at: $0).isKilled }
    }

    mutating func minimize() {
        DFAMinimizer.minimize(&self)
    }

    // FIXME: Stop minimizing killed nodes and add ASSERT(!isKilled()) in many functions here.
    mutating func killNode(at index: Int) {
        let node = node(at: index)
        updateNode(at: index) { $0.markKilled() }

        // Invalidate the now-unused memory in the DFA to make finding bugs easier.
        for index in node.transitionIndices {
            transitionRanges[index] = CharRange(first: 0xFF, last: 0xFF)
            transitionDestinations[index] = .max
        }
        var actionElements = actions.mutableSpan
        for index in node.actionIndices {
            actionElements[index] = .max
        }
    }
}
