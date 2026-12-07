// Copyright (C) 2014-2015 Apple Inc. All rights reserved.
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

enum AtomQuantifier: UInt8 {
    case one
    case zeroOrOne
    case zeroOrMore
    case oneOrMore
}

/// The terms of URL filters, each an atom with its quantifier: a set of ASCII characters, or a group of terms.
///
/// A term is its index. The terms are held in columns of scalars, and a group's terms in a linked list, so that a
/// table reused from pattern to pattern holds them all with no allocation of its own per term. The end of line
/// assertion is the set holding only the NUL character.
struct URLFilterTerms: ~Copyable {
    // The next index after the last child of a list.
    private static let endOfList = UInt32.max
    private static let quantifierMask: UInt32 = 0b11
    private static let isGroupBit: UInt32 = 1 << 2
    private static let isInvertedBit: UInt32 = 1 << 3

    // The terms, by index: the quantifier and kind, the characters 0-63 and 64-127 of a set, and a group's children.
    private var shape = UInt32Vector()
    private var charactersLow = UInt64Vector()
    private var charactersHigh = UInt64Vector()
    private var firstChild = UInt32Vector()
    private var lastChild = UInt32Vector()
    private var nextSibling = UInt32Vector()

    // The terms in use; the columns can hold more, kept from earlier patterns.
    private(set) var count = 0

    init() {}

    /// Forgets every term, keeping the columns' capacity.
    mutating func removeAll() {
        count = 0
    }

    mutating func appendCharacter(_ character: UInt8, isCaseSensitive: Bool) -> Int {
        let term = appendCharacterSet(isInverted: false)
        addCharacter(character, isCaseSensitive: isCaseSensitive, to: term)
        return term
    }

    mutating func appendCharacterSet(isInverted: Bool) -> Int {
        append(shape: isInverted ? Self.isInvertedBit : 0, low: 0, high: 0)
    }

    mutating func appendUniversalTransition() -> Int {
        // Every character but NUL.
        append(shape: 0, low: ~1, high: ~0)
    }

    mutating func appendEndOfLineAssertion() -> Int {
        append(shape: 0, low: 1, high: 0)
    }

    mutating func appendGroup() -> Int {
        append(shape: Self.isGroupBit, low: 0, high: 0)
    }

    /// Appends a copy of a term of `terms` and of its children, returning the copy.
    mutating func appendCopy(of term: Int, from terms: borrowing URLFilterTerms) -> Int {
        let copy = append(shape: terms.shape[term], low: terms.charactersLow.span[term], high: terms.charactersHigh.span[term])
        var child = terms.firstChild[term]
        while child != Self.endOfList {
            let childCopy = appendCopy(of: Int(child), from: terms)
            link(childCopy, into: copy)
            child = terms.nextSibling[Int(child)]
        }
        return copy
    }

    private mutating func append(shape value: UInt32, low: UInt64, high: UInt64) -> Int {
        let term = count
        precondition(term < Int(Self.endOfList), "Too many terms in a URL filter.")
        if term < shape.count {
            shape[term] = value
            var lows = charactersLow.mutableSpan
            lows[term] = low
            var highs = charactersHigh.mutableSpan
            highs[term] = high
            firstChild[term] = Self.endOfList
            lastChild[term] = Self.endOfList
            nextSibling[term] = Self.endOfList
        } else {
            shape.append(value)
            charactersLow.append(low)
            charactersHigh.append(high)
            firstChild.append(Self.endOfList)
            lastChild.append(Self.endOfList)
            nextSibling.append(Self.endOfList)
        }
        count += 1
        return term
    }

    /// Adds `character` to `term`, a character set term.
    mutating func addCharacter(_ character: UInt8, isCaseSensitive: Bool, to term: Int) {
        if isGroup(term) {
            return
        }

        let isASCIIAlpha = (0x61...0x7A).contains(character | 0x20)
        if isCaseSensitive || !isASCIIAlpha {
            insert(character, into: term)
        } else {
            insert(character & ~0x20, into: term)
            insert(character | 0x20, into: term)
        }
    }

    private mutating func insert(_ character: UInt8, into term: Int) {
        precondition(character < 128)
        if character < 64 {
            var lows = charactersLow.mutableSpan
            lows[term] |= 1 << character
        } else {
            var highs = charactersHigh.mutableSpan
            highs[term] |= 1 << (character - 64)
        }
    }

    /// Links `term` into `group`, a group term; `term` must not be linked anywhere else or changed afterwards.
    mutating func extendGroup(_ group: Int, with term: Int) {
        if isGroup(group) {
            link(term, into: group)
        }
    }

    private mutating func link(_ term: Int, into group: Int) {
        let last = lastChild[group]
        if last == Self.endOfList {
            firstChild[group] = UInt32(term)
        } else {
            nextSibling[Int(last)] = UInt32(term)
        }
        lastChild[group] = UInt32(term)
    }

    mutating func quantify(_ term: Int, _ quantifier: AtomQuantifier) {
        assert(self.quantifier(of: term) == .one, "Transition to quantified term should only happen once.")
        shape[term] = shape[term] & ~Self.quantifierMask | UInt32(quantifier.rawValue)
    }

    func quantifier(of term: Int) -> AtomQuantifier {
        // The mask keeps only the four raw values.
        AtomQuantifier(rawValue: UInt8(shape[term] & Self.quantifierMask)) ?? .one
    }

    private func isGroup(_ term: Int) -> Bool {
        shape[term] & Self.isGroupBit != 0
    }

    private func isInverted(_ term: Int) -> Bool {
        shape[term] & Self.isInvertedBit != 0
    }

    private func contains(_ character: UInt8, in term: Int) -> Bool {
        precondition(character < 128)
        return character < 64
            ? charactersLow.span[term] & 1 << character != 0 : charactersHigh.span[term] & 1 << (character - 64) != 0
    }

    /// The index of the first set bit at or after `index` in the 128 bits `low` then `high`, or 128 when there is none.
    private static func firstSetBit(_ low: UInt64, _ high: UInt64, from index: Int) -> Int {
        if index < 64 {
            let lowBits = low & (~0 &<< UInt64(index))
            if lowBits != 0 {
                return lowBits.trailingZeroBitCount
            }
            return high == 0 ? 128 : 64 + high.trailingZeroBitCount
        }
        if index >= 128 {
            return 128
        }
        let highBits = high & (~0 &<< UInt64(index - 64))
        return highBits == 0 ? 128 : 64 + highBits.trailingZeroBitCount
    }

    private func characterCount(_ term: Int) -> Int {
        charactersLow.span[term].nonzeroBitCount + charactersHigh.span[term].nonzeroBitCount
    }

    // The only child of a group with one child.
    private func onlyChild(_ term: Int) -> Int? {
        let first = firstChild[term]
        return first != Self.endOfList && first == lastChild[term] ? Int(first) : nil
    }

    /// Whether a term of this table and a term of `other` are the same atom with the same quantifier.
    func isEqual(_ term: Int, to otherTerm: Int, in other: borrowing URLFilterTerms) -> Bool {
        guard shape[term] == other.shape[otherTerm], charactersLow.span[term] == other.charactersLow.span[otherTerm],
            charactersHigh.span[term] == other.charactersHigh.span[otherTerm]
        else {
            return false
        }
        var child = firstChild[term]
        var otherChild = other.firstChild[otherTerm]
        while child != Self.endOfList && otherChild != Self.endOfList {
            if !isEqual(Int(child), to: Int(otherChild), in: other) {
                return false
            }
            child = nextSibling[Int(child)]
            otherChild = other.nextSibling[Int(otherChild)]
        }
        return child == otherChild
    }

    /// A hash of the term's atom and quantifier, for lookup only.
    func structuralHash(_ term: Int) -> UInt32 {
        var hash = Self.mix(0, UInt64(shape[term]))
        hash = Self.mix(hash, charactersLow.span[term])
        hash = Self.mix(hash, charactersHigh.span[term])
        var child = firstChild[term]
        while child != Self.endOfList {
            hash = Self.mix(hash, UInt64(structuralHash(Int(child))))
            child = nextSibling[Int(child)]
        }
        return UInt32(truncatingIfNeeded: hash ^ hash >> 32)
    }

    private static func mix(_ hash: UInt64, _ value: UInt64) -> UInt64 {
        // Wraps on purpose: a multiplicative hash.
        let mixed = (hash ^ value) &* 0x9E37_79B9_7F4A_7C15
        return mixed ^ mixed >> 29
    }

    func isEndOfLineAssertion(_ term: Int) -> Bool {
        !isGroup(term) && charactersLow.span[term] == 1 && charactersHigh.span[term] == 0
    }

    func matchesAtLeastOneCharacter(_ term: Int) -> Bool {
        let quantifier = quantifier(of: term)
        if quantifier == .zeroOrOne || quantifier == .zeroOrMore {
            return false
        }
        if isEndOfLineAssertion(term) {
            return false
        }

        guard isGroup(term) else {
            return true
        }
        var child = firstChild[term]
        while child != Self.endOfList {
            if matchesAtLeastOneCharacter(Int(child)) {
                return true
            }
            child = nextSibling[Int(child)]
        }
        return false
    }

    // Matches any string, the empty string included.
    // This is very conservative. Patterns matching any string can return false here.
    func isKnownToMatchAnyString(_ term: Int) -> Bool {
        guard isGroup(term) else {
            // ".*" is the only simple term matching any string.
            return isUniversalTransition(term) && quantifier(of: term) == .zeroOrMore
        }

        // There are infinitely many ways to match anything with groups, we just handle simple cases
        guard let firstTermInGroup = onlyChild(term) else {
            return false
        }

        // -(.*) with any quantifier.
        if isKnownToMatchAnyString(firstTermInGroup) {
            return true
        }

        guard isUniversalTransition(firstTermInGroup) else {
            return false
        }
        switch (quantifier(of: term), quantifier(of: firstTermInGroup)) {
        case (.zeroOrMore, _):
            // -(.)*, (.+)*, (.?)* etc.
            return true
        case (.zeroOrOne, .oneOrMore):
            // -(.+)?.
            return true
        case (.oneOrMore, .zeroOrOne):
            // -(.?)+.
            return true
        default:
            return false
        }
    }

    // Return true if the term can only match input of a single fixed length.
    func hasFixedLength(_ term: Int) -> Bool {
        guard quantifier(of: term) == .one else {
            return false
        }
        var child = firstChild[term]
        while child != Self.endOfList {
            if !hasFixedLength(Int(child)) {
                return false
            }
            child = nextSibling[Int(child)]
        }
        return true
    }

    // This is exact for character sets but conservative for groups.
    // The return value can be false for a group equivalent to a universal transition.
    private func isUniversalTransition(_ term: Int) -> Bool {
        guard isGroup(term) else {
            return isInverted(term) ? characterCount(term) == 0 : characterCount(term) == 127 && !contains(0, in: term)
        }
        guard let child = onlyChild(term) else {
            return false
        }
        return isUniversalTransition(child)
    }
}

extension URLFilterTerms {
    func generateGraph(
        _ term: Int,
        nfa: inout NFA,
        source: inout ImmutableCharNFANodeBuilder,
        finalActions: [UInt64]
    ) -> ImmutableCharNFANodeBuilder {
        var newEnd = ImmutableCharNFANodeBuilder(nfa: &nfa)
        generateGraph(term, nfa: &nfa, source: &source, destination: newEnd.nodeID)
        newEnd.addActions(finalActions)
        return newEnd
    }

    func generateGraph(_ term: Int, nfa: inout NFA, source: inout ImmutableCharNFANodeBuilder, destination: UInt32) {
        let quantifier = quantifier(of: term)
        switch quantifier {
        case .one:
            generateSubgraphForAtom(term, nfa: &nfa, source: &source, destination: destination)
        case .zeroOrOne:
            generateSubgraphForAtom(term, nfa: &nfa, source: &source, destination: destination)
            source.addEpsilonTransition(to: destination, nfa: &nfa)
        case .zeroOrMore, .oneOrMore:
            var repeatStart = ImmutableCharNFANodeBuilder(nfa: &nfa)
            source.addEpsilonTransition(to: repeatStart.nodeID, nfa: &nfa)

            var repeatEnd = ImmutableCharNFANodeBuilder(nfa: &nfa)
            generateSubgraphForAtom(term, nfa: &nfa, source: &repeatStart, destination: repeatEnd.nodeID)
            repeatEnd.addEpsilonTransition(to: repeatStart.nodeID, nfa: &nfa)

            repeatEnd.addEpsilonTransition(to: destination, nfa: &nfa)
            if quantifier == .zeroOrMore {
                source.addEpsilonTransition(to: destination, nfa: &nfa)
            }

            repeatEnd.finalize(into: &nfa)
            repeatStart.finalize(into: &nfa)
        }
    }

    private func generateSubgraphForAtom(
        _ term: Int,
        nfa: inout NFA,
        source: inout ImmutableCharNFANodeBuilder,
        destination: UInt32
    ) {
        guard isGroup(term) else {
            // The characters the set matches, as two words; an inverted set never matches the end of line assertion.
            var low = charactersLow.span[term]
            var high = charactersHigh.span[term]
            if isInverted(term) {
                low = ~low & ~1
                high = ~high
            }
            // Each run of matched characters, in order, is one transition.
            var character = Self.firstSetBit(low, high, from: 0)
            while character < 128 {
                let end = Self.firstSetBit(~low, ~high, from: character)
                source.addTransition(first: UInt8(character), last: UInt8(end - 1), target: destination, nfa: &nfa)
                character = Self.firstSetBit(low, high, from: end)
            }
            return
        }

        let firstTerm = firstChild[term]
        let lastTerm = lastChild[term]
        if firstTerm == Self.endOfList {
            // FIXME: any kind of empty term could be avoided in the parser. This case should turned into an assertion.
            source.addEpsilonTransition(to: destination, nfa: &nfa)
            return
        }

        if firstTerm == lastTerm {
            generateGraph(Int(firstTerm), nfa: &nfa, source: &source, destination: destination)
            return
        }

        var lastTarget = generateGraph(Int(firstTerm), nfa: &nfa, source: &source, finalActions: [])
        var currentTerm = nextSibling[Int(firstTerm)]
        while currentTerm != lastTerm {
            let newNode = generateGraph(Int(currentTerm), nfa: &nfa, source: &lastTarget, finalActions: [])
            lastTarget.finalize(into: &nfa)
            lastTarget = newNode
            currentTerm = nextSibling[Int(currentTerm)]
        }
        generateGraph(Int(lastTerm), nfa: &nfa, source: &lastTarget, destination: destination)
        lastTarget.finalize(into: &nfa)
    }
}

/// A list of terms by index, whose storage is kept when it is emptied.
///
/// The storage is a WTF Vector, so the terms are in fastMalloc memory as the compiler's other state is.
struct URLFilterTermList: ~Copyable {
    private var storage = UInt32Vector()
    private(set) var count = 0

    init() {}

    var isEmpty: Bool {
        count == 0
    }

    var last: Int? {
        count == 0 ? nil : self[count - 1]
    }

    func contains(where predicate: (Int) -> Bool) -> Bool {
        for index in 0..<count where predicate(self[index]) {
            return true
        }
        return false
    }

    subscript(index: Int) -> Int {
        get {
            precondition(index < count)
            return Int(storage[index])
        }
        set {
            precondition(index < count)
            storage[index] = UInt32(newValue)
        }
    }

    mutating func append(_ term: Int) {
        if count < storage.count {
            storage[count] = UInt32(term)
        } else {
            storage.append(UInt32(term))
        }
        count += 1
    }

    mutating func insertFirst(_ term: Int) {
        append(term)
        for index in stride(from: count - 1, to: 0, by: -1) {
            storage[index] = storage[index - 1]
        }
        storage[0] = UInt32(term)
    }

    mutating func removeLast(_ removedCount: Int = 1) {
        precondition(removedCount <= count)
        count -= removedCount
    }

    mutating func popLast() -> Int? {
        let last = last
        if last != nil {
            count -= 1
        }
        return last
    }

    mutating func removeAll() {
        count = 0
    }
}
