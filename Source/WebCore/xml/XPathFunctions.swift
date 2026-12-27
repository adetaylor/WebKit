// Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
// Copyright (C) 2006-2025 Apple Inc. All rights reserved.
// Copyright (C) 2019 Google Inc. All rights reserved.
// Copyright (C) 2007 Alexey Proskuryakov <ap@webkit.org>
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

internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.HTMLTreeBuilderSwiftSupport
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import wtf.Core.text.AtomString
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

@inline(always)
private func contextNode(_ context: XPathEvalContext) -> WebCore.Node {
    guard let node = context.node else {
        preconditionFailure("A function is evaluated with a context node")
    }
    return node
}

// Joins strings and code units, in 8 bits until one needs 16.
private struct XPathStringAssembler {
    private var narrow = ContiguousArray<UInt8>()
    private var wide = ContiguousArray<UInt16>()
    private var isWide = false

    mutating func reserveCapacity(_ capacity: Int) {
        narrow.reserveCapacity(capacity)
    }

    mutating func append(_ unit: UInt16) {
        if !isWide {
            if unit <= 0xFF {
                narrow.append(UInt8(truncatingIfNeeded: unit))
                return
            }
            widen(extra: 1)
        }
        wide.append(unit)
    }

    mutating func append(_ string: WTF.String) {
        if !isWide && !string.is8Bit() {
            widen(extra: Int(string.length()))
        }
        if string.is8Bit() {
            let characters: Span<WTF.Latin1Character> = string.span8()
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
            let characters: Span<UInt16> = string.checkedSpan16()
            for index in characters.indices {
                wide.append(characters[index])
            }
        }
    }

    func finish() -> WTF.String {
        isWide ? WTF.makeStringFromUTF16Characters(wide.span) : WTF.makeStringFromLatin1Characters(narrow.span)
    }

    private mutating func widen(extra: Int) {
        wide.reserveCapacity(narrow.count + extra)
        for unit in narrow {
            wide.append(UInt16(unit))
        }
        narrow.removeAll()
        isWide = true
    }
}

// Computes the 1-based start and end (exclusive) string indices for
// substring. This is all the positions [1, maxLen (inclusive)] where
// start <= position < start + len
private func substringBounds(start: Double, len: Double, maxLen: Double) -> (start: UInt32, end: UInt32) {
    let end = start + len
    if start.isNaN || end.isNaN {
        return (1, 1)
    }

    // Neither start nor end are NaN, but may still be +/- Inf
    let clampedStart = clamp(start, 1, maxLen + 1)
    let clampedEnd = clamp(end, clampedStart, maxLen + 1)
    return (UInt32(clampedStart), UInt32(clampedEnd))
}

private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    value < low ? low : (high < value ? high : value)
}

private func round(_ value: Double) -> Double {
    guard value.isFinite else {
        return value
    }
    if value.sign == .minus && value >= -0.5 {
        return value * 0 // negative zero
    }
    return (value + 0.5).rounded(.down)
}

extension XPathProgram {
    private static let hyphen: UInt16 = 0x2D
    private static let colon: UInt16 = 0x3A
    private static let notFound = -1

    // The longest needle a search compares unit by unit from each candidate position.
    private static let longestDirectNeedle: UInt32 = 16

    // FIXME: Call String::startsWith and String::find, and drop startsWith, find and findLong, when Swift can make the
    // StringView they take from a String without `unsafe`. Making it is unsafe today, and these read the characters of
    // the two strings through safe subscripts instead.

    // String::startsWith for a needle that is not empty.
    private func startsWith(_ string: WTF.String, _ prefix: WTF.String) -> Bool {
        let prefixLength = prefix.length()
        if string.length() < prefixLength {
            return false
        }
        for index in 0..<prefixLength where string[index] != prefix[index] {
            return false
        }
        return true
    }

    // String::find of a string: the index of the first match, an empty needle matching at 0, or notFound. A null
    // string matches nothing, and nothing matches in one.
    private func find(_ needle: WTF.String, in string: WTF.String) -> Int {
        if string.isNull() || needle.isNull() {
            return Self.notFound
        }
        let needleLength = needle.length()
        if needleLength > string.length() {
            return Self.notFound
        }
        if needleLength == 0 {
            return 0
        }
        if needleLength > Self.longestDirectNeedle {
            return findLong(needle, in: string)
        }
        let first = needle[0]
        let lastStart = Int(string.length() - needleLength)
        var start: UInt32 = 0
        while true {
            let candidate = Int(string.find(first, start))
            if candidate == Self.notFound || candidate > lastStart {
                return Self.notFound
            }
            var offset: UInt32 = 1
            while offset < needleLength && string[UInt32(candidate) + offset] == needle[offset] {
                offset += 1
            }
            if offset == needleLength {
                return candidate
            }
            start = UInt32(candidate) + 1
        }
    }

    // Reads each unit of the string once, so a long needle that nearly matches many times costs no more than a short
    // one.
    private func findLong(_ needle: WTF.String, in string: WTF.String) -> Int {
        let needleLength = Int(needle.length())
        var pattern = ContiguousArray<UInt16>()
        pattern.reserveCapacity(needleLength)
        for index in 0..<needle.length() {
            pattern.append(needle[index])
        }

        var fallback = ContiguousArray<Int>(repeating: 0, count: needleLength)
        var matched = 0
        for index in 1..<needleLength {
            while matched > 0 && pattern[index] != pattern[matched] {
                matched = fallback[matched - 1]
            }
            if pattern[index] == pattern[matched] {
                matched += 1
            }
            fallback[index] = matched
        }

        matched = 0
        for index in 0..<string.length() {
            let unit = string[index]
            while matched > 0 && unit != pattern[matched] {
                matched = fallback[matched - 1]
            }
            if unit == pattern[matched] {
                matched += 1
            }
            if matched == needleLength {
                return Int(index) - needleLength + 1
            }
        }
        return Self.notFound
    }

    private func expandedNameLocalPart(_ node: WebCore.Node) -> WTF.String {
        if node.nodeType() == .ProcessingInstruction {
            return node.nodeName()
        }
        return atomStringValue(WebCore.xpathLocalName(node))
    }

    private func expandedName(_ node: WebCore.Node) -> WTF.String {
        let prefix = atomStringValue(WebCore.xpathPrefix(node))
        if prefix.isEmpty() {
            return expandedNameLocalPart(node)
        }
        var name = XPathStringAssembler()
        name.append(prefix)
        name.append(Self.colon)
        name.append(expandedNameLocalPart(node))
        return name.finish()
    }

    // Evaluates one call of a core function. The arguments are evaluated here, in order, as each function needs them.
    func evaluateFunction(
        _ function: XPathFunctionID,
        _ arguments: XPathPoolRange,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        switch function {
        case .boolean:
            return .boolean(evaluate(expression(arguments, 0), &context).toBoolean())
        case .ceiling:
            return .number(evaluate(expression(arguments, 0), &context).toNumber().rounded(.up))
        case .concat:
            return evaluateConcat(arguments, context)
        case .contains:
            let clonedContext = context
            let string = evaluate(expression(arguments, 0), &context).toString()
            let needle = evaluateScoped(expression(arguments, 1), from: clonedContext).toString()
            if needle.isEmpty() {
                return .boolean(true)
            }
            return .boolean(find(needle, in: string) != Self.notFound)
        case .count:
            guard case .nodeSet(let nodes) = evaluate(expression(arguments, 0), &context) else {
                context.hadTypeConversionError = true
                return .number(0)
            }
            return .number(Double(nodes.nodes.count))
        case .falseConstant:
            return .boolean(false)
        case .floor:
            return .number(evaluate(expression(arguments, 0), &context).toNumber().rounded(.down))
        case .id:
            return evaluateID(expression(arguments, 0), &context)
        case .lang:
            return evaluateLang(expression(arguments, 0), &context)
        case .last:
            return .number(Double(context.size))
        case .localName:
            guard let node = nameSubject(arguments, &context) else {
                return .string(makeEmptyString())
            }
            return .string(expandedNameLocalPart(node))
        case .name:
            guard let node = nameSubject(arguments, &context) else {
                return .string(makeEmptyString())
            }
            return .string(expandedName(node))
        case .namespaceURI:
            guard let node = nameSubject(arguments, &context) else {
                return .string(makeEmptyString())
            }
            return .string(atomStringValue(WebCore.xpathNamespaceURI(node)))
        case .normalizeSpace:
            // https://www.w3.org/TR/1999/REC-xpath-19991116/#function-normalize-space
            let string = arguments.isEmpty ? contextNode(context).xpathStringValue : evaluate(expression(arguments, 0), &context).toString()
            return .string(string.simplifyWhiteSpace(isXMLWhitespace))
        case .not:
            return .boolean(!evaluate(expression(arguments, 0), &context).toBoolean())
        case .number:
            if arguments.isEmpty {
                return .number(XPathValue.string(contextNode(context).xpathStringValue).toNumber())
            }
            return .number(evaluate(expression(arguments, 0), &context).toNumber())
        case .position:
            return .number(Double(context.position))
        case .round:
            return .number(round(evaluate(expression(arguments, 0), &context).toNumber()))
        case .startsWith:
            let clonedContext = context
            let string = evaluate(expression(arguments, 0), &context).toString()
            let prefix = evaluateScoped(expression(arguments, 1), from: clonedContext).toString()
            if prefix.isEmpty() {
                return .boolean(true)
            }
            return .boolean(startsWith(string, prefix))
        case .string:
            if arguments.isEmpty {
                return .string(contextNode(context).xpathStringValue)
            }
            return .string(evaluate(expression(arguments, 0), &context).toString())
        case .stringLength:
            if arguments.isEmpty {
                return .number(Double(contextNode(context).xpathStringValue.length()))
            }
            return .number(Double(evaluate(expression(arguments, 0), &context).toString().length()))
        case .substring:
            return evaluateSubstring(arguments, context)
        case .substringAfter:
            let clonedContext = context
            let string = evaluate(expression(arguments, 0), &context).toString()
            let needle = evaluateScoped(expression(arguments, 1), from: clonedContext).toString()
            let index = find(needle, in: string)
            if index == Self.notFound {
                return .string(makeEmptyString())
            }
            return .string(string.substring(UInt32(index) + needle.length()))
        case .substringBefore:
            let clonedContext = context
            let string = evaluate(expression(arguments, 0), &context).toString()
            let needle = evaluateScoped(expression(arguments, 1), from: clonedContext).toString()
            if needle.isEmpty() {
                return .string(makeEmptyString())
            }
            let index = find(needle, in: string)
            if index == Self.notFound {
                return .string(makeEmptyString())
            }
            return .string(string.left(UInt32(index)))
        case .sum:
            guard case .nodeSet(let nodes) = evaluate(expression(arguments, 0), &context) else {
                return .number(0)
            }
            var sum = 0.0
            // To be really compliant, we should sort the node-set, as floating point addition is not associative.
            // However, this is unlikely to ever become a practical issue, and sorting is slow.
            for node in nodes.nodes {
                sum += XPathValue.string(node.xpathStringValue).toNumber()
            }
            return .number(sum)
        case .translate:
            return evaluateTranslate(arguments, &context)
        case .trueConstant:
            return .boolean(true)
        }
    }

    // Evaluates in a copy of the context, so the context it started from is as it was.
    func evaluateScoped(_ expression: XPathExprIndex, from start: XPathEvalContext) -> XPathValue {
        var scoped = start
        return evaluate(expression, &scoped)
    }

    // The node a name function describes: the first node of its argument, or the context node when it has none.
    // No node means the empty string.
    private func nameSubject(_ arguments: XPathPoolRange, _ context: inout XPathEvalContext) -> WebCore.Node? {
        if arguments.isEmpty {
            return contextNode(context)
        }
        guard case .nodeSet(let nodes) = evaluate(expression(arguments, 0), &context) else {
            return nil
        }
        return nodes.firstNode()
    }

    private func evaluateConcat(_ arguments: XPathPoolRange, _ context: XPathEvalContext) -> XPathValue {
        var result = XPathStringAssembler()
        result.reserveCapacity(1024)

        for position in 0..<Int(arguments.count) {
            result.append(evaluateScoped(expression(arguments, position), from: context).toString())
        }

        return .string(result.finish())
    }

    private func evaluateID(_ argument: XPathExprIndex, _ context: inout XPathEvalContext) -> XPathValue {
        let value = evaluate(argument, &context)
        let idList: WTF.String // A whitespace-separated list of IDs
        if case .nodeSet(let nodes) = value {
            var list = XPathStringAssembler()
            for node in nodes.nodes {
                list.append(node.xpathStringValue)
                list.append(0x20)
            }
            idList = list.finish()
        } else {
            idList = value.toString()
        }

        let scopeNode = contextNode(context)
        var result = ContiguousArray<WebCore.Node>()
        var resultSet = XPathNodeIdentitySet()

        var startPos: UInt32 = 0
        let length = idList.length()
        while true {
            while startPos < length && isXMLWhitespace(idList[startPos]) {
                startPos += 1
            }

            if startPos == length {
                break
            }

            var endPos = startPos
            while endPos < length && !isXMLWhitespace(idList[endPos]) {
                endPos += 1
            }

            // If there are several nodes with the same id, id() should return the first one.
            // In WebKit, getElementById behaves so, too, although its behavior in this case is formally undefined.
            if let element = WebCore.xpathElementById(scopeNode, idList.substring(startPos, endPos - startPos)).get() {
                if resultSet.insert(element) {
                    result.append(element)
                }
            }

            startPos = endPos
        }

        return .nodeSet(XPathNodeSet(nodes: result, isSorted: false))
    }

    // substring(string, number pos, number? len)
    //
    // Characters in string are indexed from 1. Numbers are doubles and
    // substring is specified to work with IEEE-754 infinity, NaN, and
    // XPath's bespoke rounding function, round.
    //
    // <https://www.w3.org/TR/xpath/#function-substring>
    private func evaluateSubstring(_ arguments: XPathPoolRange, _ context: XPathEvalContext) -> XPathValue {
        let sourceString = evaluateScoped(expression(arguments, 0), from: context).toString()
        let pos = round(evaluateScoped(expression(arguments, 1), from: context).toNumber())
        let len = arguments.count == 3 ? round(evaluateScoped(expression(arguments, 2), from: context).toNumber()) : Double.infinity

        let bounds = substringBounds(start: pos, len: len, maxLen: Double(sourceString.length()))
        if bounds.end <= bounds.start {
            return .string(makeEmptyString())
        }

        return .string(sourceString.substring(bounds.start - 1, bounds.end - bounds.start))
    }

    private func evaluateTranslate(_ arguments: XPathPoolRange, _ context: inout XPathEvalContext) -> XPathValue {
        let clonedContext = context

        let s1 = evaluate(expression(arguments, 0), &context).toString()
        let s2 = evaluateScoped(expression(arguments, 1), from: clonedContext).toString()
        let s3 = evaluateScoped(expression(arguments, 2), from: clonedContext).toString()

        var result = XPathStringAssembler()
        let replacementCount = Int(s3.length())

        for index in 0..<s1.length() {
            let character = s1[index]
            let position = Int(s2.find(character, 0))

            if position == Self.notFound {
                result.append(character)
            } else if position < replacementCount {
                result.append(s3[UInt32(position)])
            }
        }

        return .string(result.finish())
    }

    private func evaluateLang(_ argument: XPathExprIndex, _ context: inout XPathEvalContext) -> XPathValue {
        let lang = evaluate(argument, &context).toString()

        var languageValue: WTF.String?
        var node = context.node
        while let current = node {
            if let element = WebCore.dynamicDowncastElement(current) {
                languageValue = Optional(fromCxx: WebCore.xpathXMLLangAttribute(element))
            }
            if languageValue != nil {
                break
            }
            node = current.parentNode()
        }

        guard var langValue = languageValue else {
            return .boolean(false)
        }

        while true {
            if WTF.equalIgnoringASCIICase(langValue, lang) {
                return .boolean(true)
            }

            // Remove suffixes one by one.
            let index = Int(langValue.reverseFind(Self.hyphen))
            if index == Self.notFound {
                break
            }
            langValue = langValue.left(UInt32(index))
        }

        return .boolean(false)
    }
}
