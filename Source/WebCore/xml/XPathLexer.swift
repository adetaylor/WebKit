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

internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

enum XPathTokenType: UInt8 {
    case end
    case mulOp
    case relOp
    case eqOp
    case minus
    case plus
    case and
    case or
    case functionName
    case literal
    case nameTest
    case number
    case variableReference
    case axisName
    case comment
    case dotDot
    case processingInstruction
    case node
    case slashSlash
    case text
    case error
    case slash
    case at
    case openParen
    case closeParen
    case openBracket
    case closeBracket
    case dot
    case comma
    case pipe
}

// A token holds no strings, only where they are in the source. A name is the first range, or the first and the second
// range with a colon between them.
struct XPathToken {
    var type: XPathTokenType
    var axis = XPathAxis.child
    var numericOp = XPathNumericOp.mul
    var equalityOp = XPathEqualityOp.eq
    var first = 0..<0
    var second = 0..<0
}

// The code units below 0x80 are classified here; the others by WebCore's classification of the Unicode name characters.
private func characterClass(_ character: UInt16) -> WebCore.XPathNameCharacterClass {
    if character < 0x80 {
        switch character {
        case 0x41...0x5A, 0x61...0x7A, 0x5F:
            return .NameStart
        case 0x30...0x39, 0x2E, 0x2D:
            return .NameContinue
        default:
            return .NotPartOfName
        }
    }
    return WebCore.xpathNameCharacterClass(character)
}

private let axisNames: [(name: Swift.String, axis: XPathAxis)] = [
    ("ancestor", .ancestor),
    ("ancestor-or-self", .ancestorOrSelf),
    ("attribute", .attribute),
    ("child", .child),
    ("descendant", .descendant),
    ("descendant-or-self", .descendantOrSelf),
    ("following", .following),
    ("following-sibling", .followingSibling),
    ("namespace", .namespace),
    ("parent", .parent),
    ("preceding", .preceding),
    ("preceding-sibling", .precedingSibling),
    ("self", .selfAxis),
]

private func isASCIIDigit(_ character: UInt16) -> Bool {
    character >= 0x30 && character <= 0x39
}

@inline(always)
private func isASCII(_ character: UInt16) -> Bool {
    character < 0x80
}

// Whether an ASCII code unit can follow the first of a name: the name start characters and the NameContinue ones.
@inline(always)
private func isASCIINameCharacter(_ character: UInt16) -> Bool {
    switch character {
    case 0x41...0x5A, 0x61...0x7A, 0x5F, 0x30...0x39, 0x2E, 0x2D:
        true
    default:
        false
    }
}

struct XPathLexer {
    let data: ContiguousArray<UInt16>
    private var nextPosition = 0
    private var lastTokenType = XPathTokenType.end

    init(data: ContiguousArray<UInt16>) {
        self.data = data
    }

    mutating func nextToken() -> XPathToken {
        let token = nextTokenInternal()
        lastTokenType = token.type
        return token
    }

    // Returns whether the current token can possibly be a binary operator, given
    // the previous token. Necessary to disambiguate some of the operators
    // (* (multiply), div, and, or, mod) in the [32] Operator rule
    // (check http://www.w3.org/TR/xpath#exprlex).
    private var isBinaryOperatorContext: Bool {
        switch lastTokenType {
        case .end, .at, .axisName, .openParen, .openBracket, .comma, .and, .or, .mulOp, .slash, .slashSlash, .pipe,
            .plus, .minus, .eqOp, .relOp:
            false
        default:
            true
        }
    }

    private mutating func skipWhitespace() {
        while nextPosition < data.count && isXMLWhitespace(data[nextPosition]) {
            nextPosition += 1
        }
    }

    private mutating func makeTokenAndAdvance(_ type: XPathTokenType, advance: Int = 1) -> XPathToken {
        nextPosition += advance
        return XPathToken(type: type)
    }

    private mutating func makeTokenAndAdvance(_ type: XPathTokenType, _ value: XPathNumericOp, advance: Int = 1) -> XPathToken {
        nextPosition += advance
        return XPathToken(type: type, numericOp: value)
    }

    private mutating func makeTokenAndAdvance(_ type: XPathTokenType, _ value: XPathEqualityOp, advance: Int = 1) -> XPathToken {
        nextPosition += advance
        return XPathToken(type: type, equalityOp: value)
    }

    // Returns next char if it's there and interesting, 0 otherwise.
    private func peekAhead() -> UInt8 {
        if nextPosition + 1 >= data.count {
            return 0
        }
        let next = data[nextPosition + 1]
        if next >= 0xff {
            return 0
        }
        return UInt8(truncatingIfNeeded: next)
    }

    private func peekCurrent() -> UInt8 {
        if nextPosition >= data.count {
            return 0
        }
        let next = data[nextPosition]
        if next >= 0xff {
            return 0
        }
        return UInt8(truncatingIfNeeded: next)
    }

    // The names compared with are ASCII, so a code unit of the source equals a byte of the name.
    private func matches(_ range: Range<Int>, _ name: Swift.String) -> Bool {
        equalsASCII(name, count: range.count, unit: { data[range.lowerBound + $0] })
    }

    private mutating func lexString() -> XPathToken {
        let delimiter = data[nextPosition]
        let startPosition = nextPosition + 1

        nextPosition = startPosition
        while nextPosition < data.count {
            if data[nextPosition] == delimiter {
                let token = XPathToken(type: .literal, first: startPosition..<nextPosition)
                nextPosition += 1 // Consume the char.
                return token
            }
            nextPosition += 1
        }

        // Ouch, went off the end -- report error.
        return XPathToken(type: .error)
    }

    private mutating func lexNumber() -> XPathToken {
        let startPosition = nextPosition
        var seenDot = false

        // Go until end or a non-digits character.
        while nextPosition < data.count {
            let character = data[nextPosition]
            if character >= 0xff {
                break
            }

            if !isASCIIDigit(character) {
                guard character == 0x2E && !seenDot else {
                    break
                }
                seenDot = true
            }
            nextPosition += 1
        }

        return XPathToken(type: .number, first: startPosition..<nextPosition)
    }

    private mutating func lexNCName() -> Range<Int>? {
        let startPosition = nextPosition
        if nextPosition >= data.count {
            return nil
        }

        if characterClass(data[nextPosition]) != .NameStart {
            return nil
        }

        // Keep going until we get a character that's not good for names.
        while nextPosition < data.count {
            let character = data[nextPosition]
            if isASCII(character) {
                if !isASCIINameCharacter(character) {
                    break
                }
            } else if characterClass(character) == .NotPartOfName {
                break
            }
            nextPosition += 1
        }

        return startPosition..<nextPosition
    }

    private mutating func lexQName() -> (first: Range<Int>, second: Range<Int>)? {
        guard let first = lexNCName() else {
            return nil
        }

        skipWhitespace()

        // If the next character is :, what we just got it the prefix, if not,
        // it's the whole thing.
        if peekAhead() != UInt8(ascii: ":") {
            return (first, 0..<0)
        }

        guard let second = lexNCName() else {
            return nil
        }

        return (first, second)
    }

    private mutating func nextTokenInternal() -> XPathToken {
        skipWhitespace()

        if nextPosition >= data.count {
            return XPathToken(type: .end)
        }

        // A code unit of 0x80 or more matches no case.
        switch peekCurrent() {
        case UInt8(ascii: "("):
            return makeTokenAndAdvance(.openParen)
        case UInt8(ascii: ")"):
            return makeTokenAndAdvance(.closeParen)
        case UInt8(ascii: "["):
            return makeTokenAndAdvance(.openBracket)
        case UInt8(ascii: "]"):
            return makeTokenAndAdvance(.closeBracket)
        case UInt8(ascii: "@"):
            return makeTokenAndAdvance(.at)
        case UInt8(ascii: ","):
            return makeTokenAndAdvance(.comma)
        case UInt8(ascii: "|"):
            return makeTokenAndAdvance(.pipe)
        case UInt8(ascii: "'"), UInt8(ascii: "\""):
            return lexString()
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return lexNumber()
        case UInt8(ascii: "."):
            let next = peekAhead()
            if next == UInt8(ascii: ".") {
                return makeTokenAndAdvance(.dotDot, advance: 2)
            }
            if isASCIIDigit(UInt16(next)) {
                return lexNumber()
            }
            return makeTokenAndAdvance(.dot)
        case UInt8(ascii: "/"):
            if peekAhead() == UInt8(ascii: "/") {
                return makeTokenAndAdvance(.slashSlash, advance: 2)
            }
            return makeTokenAndAdvance(.slash)
        case UInt8(ascii: "+"):
            return makeTokenAndAdvance(.plus)
        case UInt8(ascii: "-"):
            return makeTokenAndAdvance(.minus)
        case UInt8(ascii: "="):
            return makeTokenAndAdvance(.eqOp, XPathEqualityOp.eq)
        case UInt8(ascii: "!"):
            if peekAhead() == UInt8(ascii: "=") {
                return makeTokenAndAdvance(.eqOp, XPathEqualityOp.ne, advance: 2)
            }
            return XPathToken(type: .error)
        case UInt8(ascii: "<"):
            if peekAhead() == UInt8(ascii: "=") {
                return makeTokenAndAdvance(.relOp, XPathEqualityOp.le, advance: 2)
            }
            return makeTokenAndAdvance(.relOp, XPathEqualityOp.lt)
        case UInt8(ascii: ">"):
            if peekAhead() == UInt8(ascii: "=") {
                return makeTokenAndAdvance(.relOp, XPathEqualityOp.ge, advance: 2)
            }
            return makeTokenAndAdvance(.relOp, XPathEqualityOp.gt)
        case UInt8(ascii: "*"):
            if isBinaryOperatorContext {
                return makeTokenAndAdvance(.mulOp, XPathNumericOp.mul)
            }
            nextPosition += 1
            return XPathToken(type: .nameTest, first: (nextPosition - 1)..<nextPosition)
        case UInt8(ascii: "$"): // $ QName
            nextPosition += 1
            guard let name = lexQName() else {
                return XPathToken(type: .error)
            }
            return XPathToken(type: .variableReference, first: name.first, second: name.second)
        default:
            break
        }

        guard var name = lexNCName() else {
            return XPathToken(type: .error)
        }
        var qualifier = 0..<0

        skipWhitespace()
        // If we're in an operator context, check for any operator names
        if isBinaryOperatorContext {
            if matches(name, "and") { // ### hash?
                return XPathToken(type: .and)
            }
            if matches(name, "or") {
                return XPathToken(type: .or)
            }
            if matches(name, "mod") {
                return XPathToken(type: .mulOp, numericOp: .mod)
            }
            if matches(name, "div") {
                return XPathToken(type: .mulOp, numericOp: .div)
            }
        }

        // See whether we are at a :
        if peekCurrent() == UInt8(ascii: ":") {
            nextPosition += 1
            // Any chance it's an axis name?
            if peekCurrent() == UInt8(ascii: ":") {
                nextPosition += 1

                //It might be an axis name.
                for candidate in axisNames where matches(name, candidate.name) {
                    return XPathToken(type: .axisName, axis: candidate.axis)
                }
                // Ugh, :: is only valid in axis names -> error
                return XPathToken(type: .error)
            }

            // Seems like this is a fully qualified qname, or perhaps the * modified one from NameTest
            skipWhitespace()
            if peekCurrent() == UInt8(ascii: "*") {
                nextPosition += 1
                return XPathToken(type: .nameTest, first: name, second: (nextPosition - 1)..<nextPosition)
            }

            // Make a full qname.
            guard let local = lexNCName() else {
                return XPathToken(type: .error)
            }

            qualifier = name
            name = local
        }

        skipWhitespace()

        if peekCurrent() == UInt8(ascii: "(") {
            // note: we don't swallow the '(' here!

            // Either node type oor function name.
            if qualifier.isEmpty {
                if matches(name, "processing-instruction") {
                    return XPathToken(type: .processingInstruction)
                }
                if matches(name, "node") {
                    return XPathToken(type: .node)
                }
                if matches(name, "text") {
                    return XPathToken(type: .text)
                }
                if matches(name, "comment") {
                    return XPathToken(type: .comment)
                }
            }

            return qualifiedNameToken(.functionName, qualifier: qualifier, name: name)
        }

        // At this point, it must be NAMETEST.
        return qualifiedNameToken(.nameTest, qualifier: qualifier, name: name)
    }

    // The ranges of a name with no prefix are the name and nothing.
    private func qualifiedNameToken(_ type: XPathTokenType, qualifier: Range<Int>, name: Range<Int>) -> XPathToken {
        if qualifier.isEmpty {
            return XPathToken(type: type, first: name)
        }
        return XPathToken(type: type, first: qualifier, second: name)
    }
}
