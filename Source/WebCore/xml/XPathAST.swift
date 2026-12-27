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

internal import WebCore_Private.Core.Node
internal import wtf.Core.text.AtomString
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

// The shared types of the XPath engine: the compiled program, the values it computes and the context it runs in.
// Only the stored layouts live here; the methods are in the files named for what they do.

// MARK: - The compiled program

// An index into XPathProgram.exprs.
struct XPathExprIndex {
    var raw: Int32
}

// An index into XPathProgram.steps.
struct XPathStepIndex {
    var raw: Int32
}

// The axes of XPath 1.0.
enum XPathAxis: UInt8 {
    case ancestor
    case ancestorOrSelf
    case attribute
    case child
    case descendant
    case descendantOrSelf
    case following
    case followingSibling
    case namespace
    case parent
    case preceding
    case precedingSibling
    case selfAxis
}

// What a step's node test matches.
enum XPathNodeTestKind: UInt8 {
    case text
    case comment
    case processingInstruction
    case anyNode
    case name
}

// A run of indices in XPathProgram.pool: the predicates of a step or a filter, the arguments of a call, the steps of a path.
struct XPathPoolRange {
    var start: Int32
    var count: Int32

    var isEmpty: Bool {
        count == 0
    }
}

// The node test of the step being evaluated. The atoms are read from XPathProgram.atoms once for the step.
struct XPathNodeTest {
    var kind: XPathNodeTestKind
    // Whether the name is "*".
    var isStar: Bool
    // The name, or the processing instruction's target.
    var data: AtomString
    var namespaceURI: AtomString
    // The predicates optimizeStepPair merged into this test.
    var mergedPredicates: XPathPoolRange
}

// Trivially copyable. Mutated in place by index while the parser optimizes, and never after XPathProgram is made.
struct XPathStepData {
    var axis: XPathAxis
    var kind: XPathNodeTestKind
    // Whether the name is "*".
    var isStar: Bool
    // Indices into XPathProgram.atoms, where 0 is the null atom.
    var name: Int32
    var namespaceURI: Int32
    var predicates: XPathPoolRange
    // The predicates optimizeStepPair merged into the node test.
    var mergedPredicates: XPathPoolRange
}

// What an expression depends on in the context. A binary operator and a function have the union of their operands' flags
// (a function adds its own), a filter has those of its primary and a path those of its filter, since the predicates and
// the steps run in a context of their own, and a location path depends on the node.
struct XPathSensitivity: OptionSet {
    var rawValue: UInt8

    static let node = XPathSensitivity(rawValue: 1)
    static let position = XPathSensitivity(rawValue: 2)
    static let size = XPathSensitivity(rawValue: 4)
}

enum XPathNumericOp: UInt8 {
    case add
    case sub
    case mul
    case div
    case mod
}

// The comparisons of XPath 1.0.
enum XPathEqualityOp: UInt8 {
    case eq
    case ne
    case gt
    case lt
    case ge
    case le
}

enum XPathLogicalOp: UInt8 {
    case and
    case or
}

// The type an expression produces.
enum XPathValueType: UInt8 {
    case nodeSet
    case boolean
    case number
    case string
}

// What an expression is. The operands are indices into the program's arrays, so an expression chain tears down flat.
enum XPathExprTag: UInt8 {
    case number
    case stringLiteral
    case variable
    case negative
    case numeric
    case equality
    case logical
    case union
    case filter
    case locationPath
    // The second operand is a locationPath expression.
    case path
    case function
}

// Trivially copyable, so a read of one copies no array and retains nothing. What the operands mean depends on the tag:
//   number         first and second hold the bits of the Double
//   stringLiteral  first is an index into XPathProgram.strings
//   variable       first is an index into XPathProgram.strings
//   negative       first is the operand
//   numeric        detail is the XPathNumericOp, first and second the operands
//   equality       detail is the XPathEqualityOp, first and second the operands
//   logical        detail is the XPathLogicalOp, first and second the operands
//   union          first and second are the operands
//   filter         first is the operand, second and third the predicates as an XPathPoolRange
//   locationPath   detail has locationPathAbsolute, and locationPathTouchesContext when a step has a predicate,
//                  second and third the steps as an XPathPoolRange
//   path           first is the filter, second the locationPath
//   function       detail is the XPathFunctionID, second and third the arguments as an XPathPoolRange
struct XPathExprNode {
    var tag: XPathExprTag
    var sensitivity: XPathSensitivity
    var detail: UInt8
    var first: Int32
    var second: Int32
    var third: Int32

    static let locationPathAbsolute: UInt8 = 1
    static let locationPathTouchesContext: UInt8 = 2

    init(
        _ tag: XPathExprTag,
        sensitivity: XPathSensitivity = [],
        detail: UInt8 = 0,
        first: Int32 = 0,
        second: Int32 = 0,
        third: Int32 = 0
    ) {
        self.tag = tag
        self.sensitivity = sensitivity
        self.detail = detail
        self.first = first
        self.second = second
        self.third = third
    }

    init(number: Double) {
        let bits = number.bitPattern
        self.init(
            .number,
            first: Int32(truncatingIfNeeded: bits),
            second: Int32(truncatingIfNeeded: bits >> 32)
        )
    }

    var numberValue: Double {
        Double(
            bitPattern: UInt64(UInt32(truncatingIfNeeded: first)) | UInt64(UInt32(truncatingIfNeeded: second)) << 32
        )
    }

    var firstIndex: XPathExprIndex {
        XPathExprIndex(raw: first)
    }

    var secondIndex: XPathExprIndex {
        XPathExprIndex(raw: second)
    }

    var list: XPathPoolRange {
        XPathPoolRange(start: second, count: third)
    }

    var numericOp: XPathNumericOp {
        guard let op = XPathNumericOp(rawValue: detail) else {
            preconditionFailure("A numeric expression has a numeric operator")
        }
        return op
    }

    var equalityOp: XPathEqualityOp {
        guard let op = XPathEqualityOp(rawValue: detail) else {
            preconditionFailure("An equality expression has a comparison")
        }
        return op
    }

    var logicalOp: XPathLogicalOp {
        guard let op = XPathLogicalOp(rawValue: detail) else {
            preconditionFailure("A logical expression has a logical operator")
        }
        return op
    }

    var functionID: XPathFunctionID {
        guard let id = XPathFunctionID(rawValue: detail) else {
            preconditionFailure("A function expression has a function")
        }
        return id
    }

    var resultType: XPathValueType {
        switch tag {
        case .number, .negative, .numeric:
            .number
        case .stringLiteral:
            .string
        case .equality, .logical:
            .boolean
        case .union, .filter, .locationPath, .path:
            .nodeSet
        case .function:
            functionID.resultType
        case .variable:
            // A variable reference has no type of its own; it answers number.
            .number
        }
    }
}

// The arena. The parser builds the arrays, then makes the program, and nothing changes it after that.
final class XPathProgram {
    let exprs: ContiguousArray<XPathExprNode>
    let steps: ContiguousArray<XPathStepData>
    // The lists the expressions and the steps name by XPathPoolRange: raw indices of expressions or of steps.
    let pool: ContiguousArray<Int32>
    let strings: ContiguousArray<WTF.String>
    // Index 0 is the null atom.
    let atoms: ContiguousArray<WTF.AtomString>
    let root: XPathExprIndex

    init(
        exprs: ContiguousArray<XPathExprNode>,
        steps: ContiguousArray<XPathStepData>,
        pool: ContiguousArray<Int32>,
        strings: ContiguousArray<WTF.String>,
        atoms: ContiguousArray<WTF.AtomString>,
        root: XPathExprIndex
    ) {
        self.exprs = exprs
        self.steps = steps
        self.pool = pool
        self.strings = strings
        self.atoms = atoms
        self.root = root
    }

    // The expression the list has at the position.
    func expression(_ list: XPathPoolRange, _ position: Int) -> XPathExprIndex {
        precondition(position >= 0 && position < Int(list.count), "a list position is within the list")
        return XPathExprIndex(raw: pool[Int(list.start) + position])
    }

    func step(_ list: XPathPoolRange, _ position: Int) -> XPathStepIndex {
        precondition(position >= 0 && position < Int(list.count), "a list position is within the list")
        return XPathStepIndex(raw: pool[Int(list.start) + position])
    }
}

// MARK: - Functions

// What the function table says about one function.
struct XPathFunctionInfo {
    var id: XPathFunctionID
    var minArguments: Int
    var maxArguments: Int
}

// The functions of XPath 1.0, in alphabetical order.
enum XPathFunctionID: UInt8, CaseIterable {
    case boolean
    case ceiling
    case concat
    case contains
    case count
    case falseConstant
    case floor
    case id
    case lang
    case last
    case localName
    case name
    case namespaceURI
    case normalizeSpace
    case not
    case number
    case position
    case round
    case startsWith
    case string
    case stringLength
    case substring
    case substringAfter
    case substringBefore
    case sum
    case translate
    case trueConstant

    // The maximum number of arguments of a function that takes any number.
    static let unbounded = Int.max

    // The name the expression text uses.
    var functionName: Swift.String {
        switch self {
        case .boolean: "boolean"
        case .ceiling: "ceiling"
        case .concat: "concat"
        case .contains: "contains"
        case .count: "count"
        case .falseConstant: "false"
        case .floor: "floor"
        case .id: "id"
        case .lang: "lang"
        case .last: "last"
        case .localName: "local-name"
        case .name: "name"
        case .namespaceURI: "namespace-uri"
        case .normalizeSpace: "normalize-space"
        case .not: "not"
        case .number: "number"
        case .position: "position"
        case .round: "round"
        case .startsWith: "starts-with"
        case .string: "string"
        case .stringLength: "string-length"
        case .substring: "substring"
        case .substringAfter: "substring-after"
        case .substringBefore: "substring-before"
        case .sum: "sum"
        case .translate: "translate"
        case .trueConstant: "true"
        }
    }

    var minArguments: Int {
        switch self {
        case .falseConstant, .last, .localName, .name, .namespaceURI, .normalizeSpace, .number, .position, .string,
            .stringLength, .trueConstant:
            0
        case .boolean, .ceiling, .count, .floor, .id, .lang, .not, .round, .sum: 1
        case .concat, .contains, .startsWith, .substring, .substringAfter, .substringBefore: 2
        case .translate: 3
        }
    }

    var maxArguments: Int {
        switch self {
        case .falseConstant, .last, .position, .trueConstant: 0
        case .boolean, .ceiling, .count, .floor, .id, .lang, .localName, .name, .namespaceURI, .normalizeSpace, .not,
            .number, .round, .string, .stringLength, .sum:
            1
        case .contains, .startsWith, .substringAfter, .substringBefore: 2
        case .substring, .translate: 3
        case .concat: XPathFunctionID.unbounded
        }
    }

    // Finds a function by the UTF-16 code units of its name. Nothing is found when the name is unknown.
    // The arity is the caller's to check against minArguments and maxArguments.
    static func lookup(_ name: ArraySlice<UInt16>) -> XPathFunctionInfo? {
        guard let first = name.first else {
            return nil
        }
        // Every name starts with a lowercase letter, so the first code unit leaves a few candidates at most.
        switch first {
        case 0x62: // b
            return match(name, .boolean)
        case 0x63: // c
            return match(name, .ceiling) ?? match(name, .concat) ?? match(name, .contains) ?? match(name, .count)
        case 0x66: // f
            return match(name, .falseConstant) ?? match(name, .floor)
        case 0x69: // i
            return match(name, .id)
        case 0x6C: // l
            return match(name, .lang) ?? match(name, .last) ?? match(name, .localName)
        case 0x6E: // n
            return match(name, .name) ?? match(name, .namespaceURI) ?? match(name, .normalizeSpace)
                ?? match(name, .not) ?? match(name, .number)
        case 0x70: // p
            return match(name, .position)
        case 0x72: // r
            return match(name, .round)
        case 0x73: // s
            return match(name, .startsWith) ?? match(name, .string) ?? match(name, .stringLength)
                ?? match(name, .substring) ?? match(name, .substringAfter) ?? match(name, .substringBefore)
                ?? match(name, .sum)
        case 0x74: // t
            return match(name, .translate) ?? match(name, .trueConstant)
        default:
            return nil
        }
    }

    private static func match(_ name: ArraySlice<UInt16>, _ candidate: XPathFunctionID) -> XPathFunctionInfo? {
        let candidateName = candidate.functionName
        let start = name.startIndex
        guard equalsASCII(candidateName, count: name.count, unit: { name[start + $0] }) else {
            return nil
        }
        return XPathFunctionInfo(
            id: candidate,
            minArguments: candidate.minArguments,
            maxArguments: candidate.maxArguments
        )
    }

    var resultType: XPathValueType {
        switch self {
        case .id:
            .nodeSet
        case .localName, .name, .namespaceURI, .string, .concat, .substringBefore, .substringAfter, .substring, .normalizeSpace, .translate:
            .string
        case .startsWith, .contains, .boolean, .not, .trueConstant, .falseConstant, .lang:
            .boolean
        case .last, .position, .count, .stringLength, .number, .sum, .floor, .ceiling, .round:
            .number
        }
    }

    // What the function itself depends on once it has `argumentCount` arguments, before the arguments' own flags are
    // added. A function that takes the context node as an implicit argument depends on it only with no arguments,
    // except lang(), which always does.
    func ownSensitivity(argumentCount: Int) -> XPathSensitivity {
        switch self {
        case .last:
            .size
        case .position:
            .position
        case .lang:
            .node
        case .localName, .name, .namespaceURI, .string, .stringLength, .normalizeSpace, .number:
            argumentCount == 0 ? .node : []
        default:
            []
        }
    }
}

// MARK: - Evaluation

// The context node, size and position an expression is evaluated in, and whether a type conversion failed. It is passed
// inout. A step or a filter that changes the node, the size or the position saves a copy and restores it.
struct XPathEvalContext {
    var node: WebCore.Node?
    var size: UInt32
    var position: UInt32
    var hadTypeConversionError: Bool
}

// The layout of a node set.
struct XPathNodeSet {
    var nodes: ContiguousArray<WebCore.Node> = []
    // NodeSet starts out sorted, and trivially so below two nodes.
    var isSorted = true
    var subtreesAreDisjoint = false
}

// The layout of a value.
enum XPathValue {
    case boolean(Bool)
    case number(Double)
    case string(WTF.String)
    case nodeSet(XPathNodeSet)
}
