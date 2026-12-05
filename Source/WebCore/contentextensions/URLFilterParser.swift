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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes

typealias URLFilterParseStatus = WebCore.ContentExtensions.URLFilterParseStatus

/// Why a URL filter is not valid.
struct URLFilterParseError: Error {
    let status: URLFilterParseStatus
    /// Whether the pattern still holds the terms sunk before its last term failed to sink, which a set of URL filters
    /// takes as it takes a valid pattern's terms.
    var keepsSunkTerms = false
}

/// What a URL filter's pattern matches.
enum URLFilterMatch {
    /// The URLs the pattern's terms match.
    case terms
    /// Every URL.
    case everyURL
}

/// The terms of one URL filter's pattern, as the combined URL filters take them, in a table reused from pattern to
/// pattern.
struct URLFilterPattern: ~Copyable {
    /// The terms of the pattern and of its groups.
    fileprivate(set) var terms = URLFilterTerms()
    /// The pattern's terms in order.
    fileprivate(set) var sequence = URLFilterTermList()
    // The groups open while parsing, innermost last.
    fileprivate var openGroups = URLFilterTermList()
    // The pattern's characters, kept for the next pattern.
    fileprivate var scalars: [Unicode.Scalar] = []

    init() {}

    fileprivate mutating func removeAll() {
        terms.removeAll()
        sequence.removeAll()
        openGroups.removeAll()
        scalars.removeAll(keepingCapacity: true)
    }
}

extension URLFilterPattern {
    /// Replaces the terms with those of the pattern.
    mutating func parse(_ pattern: [UInt16], isCaseSensitive: Bool) throws(URLFilterParseError) -> URLFilterMatch {
        try parse(isCaseSensitive: isCaseSensitive) { scalars in
            guard pattern.allSatisfy({ $0 < 0x80 }) else {
                return false
            }
            scalars.append(contentsOf: pattern.lazy.map { Unicode.Scalar(UInt8(truncatingIfNeeded: $0)) })
            return true
        }
    }

    /// Replaces the terms with those of the pattern `appendCharacters` appends; it returns false for a non-ASCII
    /// pattern.
    mutating func parse(
        isCaseSensitive: Bool,
        appendingCharacters appendCharacters: (inout [Unicode.Scalar]) -> Bool
    ) throws(URLFilterParseError) -> URLFilterMatch {
        removeAll()
        guard appendCharacters(&scalars) else {
            throw URLFilterParseError(status: .NonASCII)
        }
        let pattern = scalars
        guard !pattern.isEmpty else {
            throw URLFilterParseError(status: .EmptyPattern)
        }

        var parser = RegularExpressionSyntaxParser(
            pattern: pattern,
            delegate: URLFilterTermBuilder(isCaseSensitive: isCaseSensitive, pattern: exchange(&self, with: URLFilterPattern()))
        )
        let hasValidSyntax = (try? parser.parse()) != nil
        var builder = parser.takeDelegate()
        guard hasValidSyntax else {
            self = builder.takePattern()
            throw URLFilterParseError(status: .YarrError)
        }
        let match: URLFilterMatch
        do throws(URLFilterParseError) {
            match = try builder.finalize()
        } catch {
            self = builder.takePattern()
            throw error
        }
        self = builder.takePattern()
        return match
    }
}

extension URLFilterParseStatus {
    /// What the status means, for the compiler's log.
    var message: Swift.String {
        switch self {
        case .Ok:
            "Ok"
        case .MatchesEverything:
            "Matches everything."
        case .NonASCII:
            "Only ASCII characters are supported in pattern."
        case .UnsupportedCharacterClass:
            "Character class is not supported."
        case .BackReference:
            "Patterns cannot contain backreferences."
        case .ForwardReference:
            "Patterns cannot contain forward references."
        case .MisplacedStartOfLine:
            "Start of line assertion can only appear as the first term in a filter."
        case .WordBoundary:
            "Word boundaries assertions are not supported yet."
        case .AtomCharacter:
            "Builtins character class atoms are not supported yet."
        case .Group:
            "Groups are not supported yet."
        case .Disjunction:
            "Disjunctions are not supported yet."
        case .MisplacedEndOfLine:
            "The end of line assertion must be the last term in an expression."
        case .EmptyPattern:
            "Empty pattern."
        case .YarrError:
            "Internal error in YARR."
        case .InvalidQuantifier:
            "Arbitrary atom repetitions are not supported."
        @unknown default:
            fatalError("A URL filter parse status the parser does not know")
        }
    }
}

/// Builds the terms of a URL filter from the parsed regular expression, keeping the first construct the filters do
/// not support.
private struct URLFilterTermBuilder: RegularExpressionSyntaxDelegate, ~Copyable {
    private let isCaseSensitive: Bool
    private var failure: URLFilterParseStatus?
    private var pattern: URLFilterPattern
    private var floatingTerm: Int?
    private var hasBeginningOfLineAssertion = false
    private var hasProcessedEndOfLineAssertion = false

    init(isCaseSensitive: Bool, pattern: consuming URLFilterPattern) {
        self.isCaseSensitive = isCaseSensitive
        self.pattern = pattern
    }

    consuming func takePattern() -> URLFilterPattern {
        pattern
    }

    /// Sinks the last term and simplifies the terms.
    ///
    /// When the last term cannot be sunk, the pattern fails but keeps the terms sunk before it.
    mutating func finalize() throws(URLFilterParseError) -> URLFilterMatch {
        if let failure {
            throw URLFilterParseError(status: failure)
        }

        sinkFloatingTermIfNecessary()

        simplifySunkTerms()

        // Check to see if there are any terms without ? or *.
        let matchesEverything = !pattern.sequence.contains { pattern.terms.matchesAtLeastOneCharacter($0) }
        if let failure {
            throw URLFilterParseError(status: failure, keepsSunkTerms: !matchesEverything)
        }
        return matchesEverything ? .everyURL : .terms
    }

    private var hasError: Bool {
        failure != nil
    }

    private mutating func fail(_ reason: URLFilterParseStatus) {
        failure = failure ?? reason
    }

    private mutating func sinkFloatingTermIfNecessary() {
        guard let term = floatingTerm.take() else {
            return
        }

        if hasProcessedEndOfLineAssertion {
            fail(.MisplacedEndOfLine)
            return
        }

        if pattern.terms.isEndOfLineAssertion(term) {
            hasProcessedEndOfLineAssertion = true
        }

        if let group = pattern.openGroups.last {
            pattern.terms.extendGroup(group, with: term)
        } else {
            pattern.sequence.append(term)
        }
    }

    private mutating func simplifySunkTerms() {
        if pattern.sequence.isEmpty {
            return
        }

        let canonicalDotStar = pattern.terms.appendUniversalTransition()
        pattern.terms.quantify(canonicalDotStar, .zeroOrMore)

        // Replace every ".*"-like terms by our canonical version. Remove any duplicate ".*".
        var simplifiedCount = 0
        var isAfterDotStar = false
        for index in 0..<pattern.sequence.count {
            let term = pattern.sequence[index]
            let matchesAnyString = pattern.terms.isKnownToMatchAnyString(term)
            if isAfterDotStar && matchesAnyString {
                continue
            }
            pattern.sequence[simplifiedCount] = matchesAnyString ? canonicalDotStar : term
            simplifiedCount += 1
            isAfterDotStar = matchesAnyString
        }
        pattern.sequence.removeLast(pattern.sequence.count - simplifiedCount)

        // Add our ".*" in front if needed.
        if !hasBeginningOfLineAssertion && !pattern.terms.isKnownToMatchAnyString(pattern.sequence[0]) {
            pattern.sequence.insertFirst(canonicalDotStar)
        }

        // Remove trailing ".*$".
        let count = pattern.sequence.count
        if count > 2 && pattern.terms.isEndOfLineAssertion(pattern.sequence[count - 1])
            && pattern.terms.isKnownToMatchAnyString(pattern.sequence[count - 2])
        {
            pattern.sequence.removeLast(2)
        }

        // Remove irrelevant terms that can match empty. For example in "foob?", matching "b" is irrelevant.
        if let last = pattern.sequence.last, pattern.terms.isEndOfLineAssertion(last) {
            return
        }
        while let last = pattern.sequence.last, !pattern.terms.matchesAtLeastOneCharacter(last) {
            pattern.sequence.removeLast()
        }
    }

    private mutating func startFloatingTerm(_ term: Int) {
        if hasError {
            return
        }

        sinkFloatingTermIfNecessary()
        floatingTerm = term
    }

    mutating func atomPatternCharacter(_ character: UInt32) {
        if hasError {
            return
        }

        guard character < 0x80 else {
            fail(.NonASCII)
            return
        }

        startFloatingTerm(pattern.terms.appendCharacter(UInt8(character), isCaseSensitive: isCaseSensitive))
    }

    mutating func atomBuiltInCharacterClass(_ characterClass: RegularExpressionBuiltInCharacterClass, inverted: Bool) {
        if hasError {
            return
        }

        sinkFloatingTermIfNecessary()
        if characterClass == .dot && !inverted {
            floatingTerm = pattern.terms.appendUniversalTransition()
        } else {
            fail(.UnsupportedCharacterClass)
        }
    }

    mutating func quantifyAtom(minimum: UInt32, maximum: UInt32, greedy: Bool) {
        if hasError {
            return
        }

        let quantifier: AtomQuantifier
        switch (minimum, maximum) {
        case (0, 1):
            quantifier = .zeroOrOne
        case (0, RegularExpressionSyntax.quantifyInfinite):
            quantifier = .zeroOrMore
        case (1, RegularExpressionSyntax.quantifyInfinite):
            quantifier = .oneOrMore
        default:
            fail(.InvalidQuantifier)
            return
        }
        if let floatingTerm {
            pattern.terms.quantify(floatingTerm, quantifier)
        }
    }

    mutating func atomNamedBackReference(_ name: [UInt32]) {
        fail(.BackReference)
    }

    mutating func assertionBOL() {
        if hasError {
            return
        }

        if floatingTerm != nil || !pattern.sequence.isEmpty || !pattern.openGroups.isEmpty {
            fail(.MisplacedStartOfLine)
            return
        }

        hasBeginningOfLineAssertion = true
    }

    mutating func assertionEOL() {
        startFloatingTerm(pattern.terms.appendEndOfLineAssertion())
    }

    mutating func assertionWordBoundary(inverted: Bool) {
        fail(.WordBoundary)
    }

    mutating func atomCharacterClassBegin(inverted: Bool) {
        startFloatingTerm(pattern.terms.appendCharacterSet(isInverted: inverted))
    }

    mutating func atomCharacterClassAtom(_ character: UInt32) {
        if hasError {
            return
        }

        guard character < 0x80 else {
            fail(.NonASCII)
            return
        }

        if let floatingTerm {
            pattern.terms.addCharacter(UInt8(character), isCaseSensitive: isCaseSensitive, to: floatingTerm)
        }
    }

    mutating func atomCharacterClassRange(_ first: UInt32, _ last: UInt32) {
        if hasError {
            return
        }

        guard let floatingTerm else {
            return
        }
        for character in first...last {
            pattern.terms.addCharacter(UInt8(character), isCaseSensitive: isCaseSensitive, to: floatingTerm)
        }
    }

    mutating func atomCharacterClassBuiltIn(_ characterClass: RegularExpressionBuiltInCharacterClass, inverted: Bool) {
        fail(.AtomCharacter)
    }

    mutating func atomCharacterClassEnd() {
        // Nothing to do here. The character set atom may have a quantifier, we sink the atom lazily.
    }

    mutating func atomParenthesesSubpatternBegin(capturing: Bool, name: [UInt32]?) {
        if hasError {
            return
        }

        sinkFloatingTermIfNecessary()
        let group = pattern.terms.appendGroup()
        pattern.openGroups.append(group)
    }

    mutating func atomParentheticalAssertionBegin(inverted: Bool, backward: Bool) {
        fail(.Group)
    }

    mutating func atomParentheticalModifierBegin() {
        fail(.Group)
    }

    mutating func atomParenthesesEnd() {
        if hasError {
            return
        }

        sinkFloatingTermIfNecessary()
        floatingTerm = pattern.openGroups.popLast()
    }

    mutating func disjunction() {
        fail(.Disjunction)
    }
}
