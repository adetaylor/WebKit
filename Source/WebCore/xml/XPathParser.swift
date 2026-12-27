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

internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import WebCore_Private.Core.XPathNSResolver
internal import wtf.Core.text.AtomString
internal import wtf.Core.text.Latin1Character
internal import wtf.Core.text.WTFString

enum XPath {
    // Compiles an expression into an arena. On failure the program is nil and the status says why.
    static func compile(source: WTF.String, resolver: WebCore.XPathNSResolver?) -> (XPathProgram?, WebCore.XPathBoundaryStatus) {
        var parser = XPathParser(source: source, resolver: resolver)
        do throws(XPathParseFailure) {
            let root = try parser.parse()
            return (parser.makeProgram(root: root), WebCore.XPathBoundaryStatus())
        } catch {
            switch error {
            case .syntax:
                return (nil, WebCore.XPathBoundaryStatus(code: .SyntaxError, succeeded: false))
            case .namespace:
                return (nil, WebCore.XPathBoundaryStatus(code: .NamespaceError, succeeded: false))
            }
        }
    }
}

private enum XPathParseFailure: Error {
    case syntax
    case namespace
}

private enum XPathPathKind {
    case relative
    case absolute
    case absoluteDescendants
    case filtered
    case filteredDescendants
}

// What came before the step the path is at: nothing, a slash, or a double slash.
private enum XPathPathJoiner {
    case first
    case slash
    case descendant
}

private struct XPathPathState {
    var kind: XPathPathKind
    // The primary expression of a filtered path.
    var filter: XPathExprIndex
    // Where the path's steps start on the stack of path steps.
    var base: Int
    var joiner = XPathPathJoiner.first
}

// A step whose node test has been read and whose predicates are being read. The predicates are on the shared list
// from the base on.
private struct XPathStepState {
    var axis: XPathAxis
    var hasAxis: Bool
    var kind: XPathNodeTestKind
    // The name test's prefix and local name, or its local name alone.
    var first: Range<Int>
    var second: Range<Int>
    // The literal of a processing instruction test, trimmed.
    var literal: Range<Int>?
    var base: Int
}

private struct XPathFilterState {
    var primary: XPathExprIndex
    var base: Int
}

private enum XPathBinaryOperator {
    case logical(XPathLogicalOp)
    case equality(XPathEqualityOp)
    case numeric(XPathNumericOp)
}

private enum XPathFrame {
    case binary(precedence: Int, op: XPathBinaryOperator, left: XPathExprIndex)
    case negative
    case union(left: XPathExprIndex)
    case parenthesis
    case predicate(base: Int, forStep: Bool)
    case call(first: Range<Int>, second: Range<Int>, base: Int)
}

private enum XPathParseMode {
    // An operand is next.
    case operand
    // The first token of a step is next.
    case stepStart
    // The step on top of the step states has its node test, and a predicate or the end of the step is next.
    case stepPredicates
    // The filter on top of the filter states has a predicate, and another or the end of the filter is next.
    case filterPredicates
    // The step is done, and a slash or the end of the path is next.
    case stepComplete(XPathStepData)
    // The expression is a primary expression, which a predicate or a slash can follow.
    case afterPrimary(XPathExprIndex)
    // The expression is complete, and an operator or the end of an enclosing construct is next.
    case afterOperand(XPathExprIndex)
}

private func startsStep(_ type: XPathTokenType) -> Bool {
    switch type {
    case .nameTest, .axisName, .at, .node, .text, .comment, .processingInstruction, .dot, .dotDot:
        true
    default:
        false
    }
}

private struct XPathParser {
    // An expression that nests deeper than the limit fails to compile. The depth is the height of the stack of an
    // LR parser for the grammar, which the explicit stacks below do not have, so the parser keeps count of that height
    // as it goes. Each shift, and the push of the empty predicate list of a step, adds one entry, and each reduction
    // of a rule of n symbols takes n - 1 away. These are the deepest nestings that compile, for n repetitions of:
    //
    //     (          paren                    9996       -          negation                 9997
    //     a[         predicate in a step      4998       string(    argument                 4998
    //     -a[a       negation, predicate      4997       -string(   negation, argument       4997
    //     1+(        sum, paren               3332       -(         negation, paren          4998
    //     concat(1,  second argument          2499       a/b[       path, predicate          2498
    //
    // A path of any number of steps does not add to the depth.
    private static let maximumParserDepth = 10000
    private static let negativePrecedence = 7
    private static let unionPrecedence = 8

    private static func binaryPrecedence(of type: XPathTokenType) -> Int {
        switch type {
        case .or:
            1
        case .and:
            2
        case .eqOp:
            3
        case .relOp:
            4
        case .plus, .minus:
            5
        case .mulOp:
            6
        case .pipe:
            unionPrecedence
        default:
            0
        }
    }

    private var lexer: XPathLexer
    private let resolver: WebCore.XPathNSResolver?
    private var token = XPathToken(type: .end)
    private var hasToken = false
    private var depth = 1

    private var exprs = ContiguousArray<XPathExprNode>()
    private var steps = ContiguousArray<XPathStepData>()
    // What the expressions and the steps name by index: see XPathProgram.
    private var pool = ContiguousArray<Int32>()
    private var strings = ContiguousArray<WTF.String>()
    private var atoms = ContiguousArray<WTF.AtomString>()

    private var frames = ContiguousArray<XPathFrame>()
    private var paths = ContiguousArray<XPathPathState>()
    // The steps of the paths that are being read, those of the innermost path last. A path is finished before the
    // path it is in adds another step, so the steps of each are one run.
    private var pathSteps = ContiguousArray<XPathStepIndex>()
    private var stepStates = ContiguousArray<XPathStepState>()
    private var filterStates = ContiguousArray<XPathFilterState>()
    // The predicates and the arguments that are being read, those of the innermost construct last.
    private var lists = ContiguousArray<XPathExprIndex>()

    init(source: WTF.String, resolver: WebCore.XPathNSResolver?) {
        var data = ContiguousArray<UInt16>()
        data.reserveCapacity(Int(source.length()))
        if source.is8Bit() {
            let characters: Span<WTF.Latin1Character> = source.span8()
            for index in characters.indices {
                data.append(UInt16(characters[index].value))
            }
        } else {
            let characters: Span<UInt16> = source.checkedSpan16()
            for index in characters.indices {
                data.append(characters[index])
            }
        }
        lexer = XPathLexer(data: data)
        self.resolver = resolver
        // An expression's nodes, steps and open constructs number about as many as its tokens, which are at most
        // as many as its characters, and rarely a third of that.
        let estimate = data.count / 4 + 4
        exprs.reserveCapacity(estimate)
        steps.reserveCapacity(estimate / 2 + 1)
        pool.reserveCapacity(estimate)
        atoms.reserveCapacity(estimate / 2 + 2)
        atoms.append(WTF.AtomString())
        frames.reserveCapacity(estimate / 2 + 1)
        paths.reserveCapacity(8)
        pathSteps.reserveCapacity(estimate / 2 + 1)
        stepStates.reserveCapacity(8)
        filterStates.reserveCapacity(8)
        lists.reserveCapacity(16)
    }

    func makeProgram(root: XPathExprIndex) -> XPathProgram {
        XPathProgram(exprs: exprs, steps: steps, pool: pool, strings: strings, atoms: atoms, root: root)
    }

    // The tokens are read one at a time, and only when the parser needs the next one.
    private mutating func peek() -> XPathTokenType {
        if !hasToken {
            token = lexer.nextToken()
            hasToken = true
        }
        return token.type
    }

    private mutating func bumpDepth() throws(XPathParseFailure) {
        depth += 1
        if depth >= Self.maximumParserDepth {
            throw .syntax
        }
    }

    // Takes the token that peek returned.
    private mutating func shift() throws(XPathParseFailure) {
        try bumpDepth()
        hasToken = false
    }

    private func atom(_ range: Range<Int>) -> WTF.AtomString {
        WTF.AtomString(WTF.makeStringFromUTF16Characters(lexer.data.span.extracting(range)))
    }

    private func string(_ range: Range<Int>) -> WTF.String {
        WTF.makeStringFromUTF16Characters(lexer.data.span.extracting(range))
    }

    private func qualifiedString(_ first: Range<Int>, _ second: Range<Int>) -> WTF.String {
        if second.isEmpty {
            return string(first)
        }
        var name = ContiguousArray<UInt16>()
        name.reserveCapacity(first.count + 1 + second.count)
        name.append(contentsOf: lexer.data[first])
        name.append(UInt16(UInt8(ascii: ":")))
        name.append(contentsOf: lexer.data[second])
        return WTF.makeStringFromUTF16Characters(name.span.extracting(0..<name.count))
    }

    private mutating func add(_ node: XPathExprNode) -> XPathExprIndex {
        let index = XPathExprIndex(raw: Int32(exprs.count))
        exprs.append(node)
        return index
    }

    private mutating func addString(_ value: WTF.String, _ tag: XPathExprTag) -> XPathExprIndex {
        strings.append(value)
        return add(XPathExprNode(tag, first: Int32(strings.count - 1)))
    }

    private func sensitivity(of index: XPathExprIndex) -> XPathSensitivity {
        exprs[Int(index.raw)].sensitivity
    }

    private mutating func makeBinary(_ op: XPathBinaryOperator, _ left: XPathExprIndex, _ right: XPathExprIndex) -> XPathExprIndex {
        let combined = sensitivity(of: left).union(sensitivity(of: right))
        switch op {
        case .logical(let logicalOp):
            return add(XPathExprNode(.logical, sensitivity: combined, detail: logicalOp.rawValue, first: left.raw, second: right.raw))
        case .equality(let equalityOp):
            return add(XPathExprNode(.equality, sensitivity: combined, detail: equalityOp.rawValue, first: left.raw, second: right.raw))
        case .numeric(let numericOp):
            return add(XPathExprNode(.numeric, sensitivity: combined, detail: numericOp.rawValue, first: left.raw, second: right.raw))
        }
    }

    // Moves the predicates or arguments on the list, from the base on, to the pool.
    private mutating func takeList(from base: Int) -> XPathPoolRange {
        let range = XPathPoolRange(start: Int32(pool.count), count: Int32(lists.count - base))
        for position in base..<lists.count {
            pool.append(lists[position].raw)
        }
        lists.removeLast(lists.count - base)
        return range
    }

    private mutating func makeFunction(first: Range<Int>, second: Range<Int>, base: Int) throws(XPathParseFailure) -> XPathExprIndex {
        // A name with a prefix is never one of the functions.
        guard second.isEmpty, let info = XPathFunctionID.lookup(lexer.data[first]) else {
            throw .syntax
        }
        let argumentCount = lists.count - base
        if argumentCount < info.minArguments || argumentCount > info.maxArguments {
            throw .syntax
        }
        var combined = info.id.ownSensitivity(argumentCount: argumentCount)
        for i in base..<lists.count {
            combined.formUnion(sensitivity(of: lists[i]))
        }
        let arguments = takeList(from: base)
        let node = XPathExprNode(
            .function,
            sensitivity: combined,
            detail: info.id.rawValue,
            second: arguments.start,
            third: arguments.count
        )
        return add(node)
    }

    // Adds an atom to the program's, and returns its index.
    private mutating func addAtom(_ atom: WTF.AtomString) -> Int32 {
        atoms.append(atom)
        return Int32(atoms.count - 1)
    }

    private func makeStep(axis: XPathAxis, kind: XPathNodeTestKind) -> XPathStepData {
        XPathStepData(
            axis: axis,
            kind: kind,
            isStar: false,
            name: 0,
            namespaceURI: 0,
            predicates: XPathPoolRange(start: 0, count: 0),
            mergedPredicates: XPathPoolRange(start: 0, count: 0)
        )
    }

    // The prefix has to be one the resolver knows.
    private func namespaceURI(forPrefix prefix: Range<Int>) throws(XPathParseFailure) -> WTF.AtomString {
        guard let resolver else {
            throw .namespace
        }
        let uri = resolver.lookupNamespaceURI(atom(prefix))
        if uri.isNull() {
            throw .namespace
        }
        return uri
    }

    private mutating func finishStep(_ state: XPathStepState) throws(XPathParseFailure) -> XPathStepData {
        let predicates = takeList(from: state.base)
        var step = makeStep(axis: state.axis, kind: state.kind)
        step.predicates = predicates
        if state.kind == .name {
            let name: WTF.AtomString
            if state.second.isEmpty {
                name = atom(state.first)
            } else {
                let uri = try namespaceURI(forPrefix: state.first)
                name = atom(state.second)
                step.namespaceURI = addAtom(uri)
            }
            step.isStar = xpathIsStarAtom(name)
            step.name = addAtom(name)
        } else if let literal = state.literal {
            step.name = addAtom(atom(literal))
        }
        return step
    }

    private mutating func pushPath(_ kind: XPathPathKind, filter: XPathExprIndex = XPathExprIndex(raw: -1)) {
        paths.append(XPathPathState(kind: kind, filter: filter, base: pathSteps.count))
    }

    // The path's steps are on top of the stack of path steps. They move to the pool.
    private mutating func finishPath(_ path: XPathPathState, isAbsolute: Bool) -> XPathExprIndex {
        let range = XPathPoolRange(start: Int32(pool.count), count: Int32(pathSteps.count - path.base))
        var touchesContext = false
        for position in path.base..<pathSteps.count {
            let step = steps[Int(pathSteps[position].raw)]
            pool.append(pathSteps[position].raw)
            if !step.predicates.isEmpty || !step.mergedPredicates.isEmpty {
                touchesContext = true
            }
        }
        pathSteps.removeLast(pathSteps.count - path.base)
        var detail: UInt8 = 0
        if isAbsolute {
            detail |= XPathExprNode.locationPathAbsolute
        }
        if touchesContext {
            detail |= XPathExprNode.locationPathTouchesContext
        }
        return add(XPathExprNode(.locationPath, sensitivity: .node, detail: detail, second: range.start, third: range.count))
    }

    private mutating func reducePath(_ path: XPathPathState) -> XPathExprIndex {
        switch path.kind {
        case .relative:
            return finishPath(path, isAbsolute: false)
        case .absolute:
            depth -= 1
            return finishPath(path, isAbsolute: true)
        case .absoluteDescendants:
            depth -= 1
            prependStep(
                makeStep(axis: .descendantOrSelf, kind: .anyNode),
                pathSteps: &pathSteps,
                base: path.base,
                steps: &steps,
                exprs: exprs,
                pool: &pool
            )
            return finishPath(path, isAbsolute: true)
        case .filtered:
            depth -= 2
            let location = finishPath(path, isAbsolute: true)
            return add(XPathExprNode(.path, sensitivity: sensitivity(of: path.filter), first: path.filter.raw, second: location.raw))
        case .filteredDescendants:
            depth -= 2
            prependStep(
                makeStep(axis: .descendantOrSelf, kind: .anyNode),
                pathSteps: &pathSteps,
                base: path.base,
                steps: &steps,
                exprs: exprs,
                pool: &pool
            )
            let location = finishPath(path, isAbsolute: true)
            return add(XPathExprNode(.path, sensitivity: sensitivity(of: path.filter), first: path.filter.raw, second: location.raw))
        }
    }

    // Trims the white space that deprecatedIsSpaceOrNewline accepts, as String::trim does with it.
    private func trimmed(_ range: Range<Int>) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper && isSpaceOrNewline(lexer.data[lower]) {
            lower += 1
        }
        while upper > lower && isSpaceOrNewline(lexer.data[upper - 1]) {
            upper -= 1
        }
        return lower..<upper
    }

    mutating func parse() throws(XPathParseFailure) -> XPathExprIndex {
        var mode = XPathParseMode.operand
        while true {
            switch mode {
            case .operand:
                mode = try parseOperand()
            case .stepStart:
                mode = try parseStepStart()
            case .stepPredicates:
                mode = try parseStepPredicates()
            case .filterPredicates:
                mode = try parseFilterPredicates()
            case .stepComplete(let step):
                mode = try parseStepComplete(step)
            case .afterPrimary(let current):
                mode = try parseAfterPrimary(current)
            case .afterOperand(let current):
                if let result = try parseAfterOperand(current, &mode) {
                    return result
                }
            }
        }
    }

    private mutating func parseOperand() throws(XPathParseFailure) -> XPathParseMode {
        let type = peek()
        switch type {
        case .minus:
            // A unary minus cannot come right after a union's bar.
            if case .union? = frames.last {
                throw .syntax
            }
            try shift()
            frames.append(.negative)
            return .operand
        case .number:
            let range = token.first
            try shift()
            let value = XPathDecimal.value(ofLiteral: lexer.data[range])
            return .afterPrimary(add(XPathExprNode(number: value)))
        case .literal:
            let range = token.first
            try shift()
            return .afterPrimary(addString(string(range), .stringLiteral))
        case .variableReference:
            let name = token
            try shift()
            return .afterPrimary(addString(qualifiedString(name.first, name.second), .variable))
        case .openParen:
            try shift()
            frames.append(.parenthesis)
            return .operand
        case .functionName:
            let name = token
            try shift()
            if peek() != .openParen {
                throw .syntax
            }
            try shift()
            if peek() == .closeParen {
                try shift()
                depth -= 2
                return .afterPrimary(try makeFunction(first: name.first, second: name.second, base: lists.count))
            }
            frames.append(.call(first: name.first, second: name.second, base: lists.count))
            return .operand
        case .slash:
            try shift()
            if startsStep(peek()) {
                pushPath(.absolute)
                return .stepStart
            }
            return .afterOperand(add(XPathExprNode(.locationPath, sensitivity: .node, detail: XPathExprNode.locationPathAbsolute)))
        case .slashSlash:
            try shift()
            pushPath(.absoluteDescendants)
            return .stepStart
        default:
            if startsStep(type) {
                pushPath(.relative)
                return .stepStart
            }
            throw .syntax
        }
    }

    private mutating func parseStepStart() throws(XPathParseFailure) -> XPathParseMode {
        var type = peek()
        var axis = XPathAxis.child
        var hasAxis = false
        if type == .axisName || type == .at {
            axis = type == .axisName ? token.axis : .attribute
            hasAxis = true
            try shift()
            type = peek()
            if type != .nameTest && type != .node && type != .text && type != .comment && type != .processingInstruction {
                throw .syntax
            }
        }

        let kind: XPathNodeTestKind
        switch type {
        case .nameTest:
            let name = token
            try shift()
            stepStates.append(
                XPathStepState(
                    axis: axis,
                    hasAxis: hasAxis,
                    kind: .name,
                    first: name.first,
                    second: name.second,
                    literal: nil,
                    base: lists.count
                )
            )
            return .stepPredicates
        case .dot:
            try shift()
            return .stepComplete(makeStep(axis: .selfAxis, kind: .anyNode))
        case .dotDot:
            try shift()
            return .stepComplete(makeStep(axis: .parent, kind: .anyNode))
        case .node:
            kind = .anyNode
        case .text:
            kind = .text
        case .comment:
            kind = .comment
        case .processingInstruction:
            kind = .processingInstruction
        default:
            throw .syntax
        }

        try shift()
        if peek() != .openParen {
            throw .syntax
        }
        try shift()
        var literal: Range<Int>?
        var dropped = 2
        if type == .processingInstruction && peek() == .literal {
            literal = trimmed(token.first)
            try shift()
            dropped = 3
        }
        if peek() != .closeParen {
            throw .syntax
        }
        try shift()
        depth -= dropped
        stepStates.append(
            XPathStepState(
                axis: axis,
                hasAxis: hasAxis,
                kind: kind,
                first: 0..<0,
                second: 0..<0,
                literal: literal,
                base: lists.count
            )
        )
        return .stepPredicates
    }

    private mutating func parseStepPredicates() throws(XPathParseFailure) -> XPathParseMode {
        if peek() == .openBracket {
            try shift()
            frames.append(.predicate(base: stepStates[stepStates.count - 1].base, forStep: true))
            return .operand
        }

        let state = stepStates.removeLast()
        // The empty predicate list is pushed the way a token is.
        if lists.count == state.base {
            try bumpDepth()
        }
        depth -= state.hasAxis ? 2 : 1
        return .stepComplete(try finishStep(state))
    }

    private mutating func parseFilterPredicates() throws(XPathParseFailure) -> XPathParseMode {
        if peek() == .openBracket {
            try shift()
            frames.append(.predicate(base: filterStates[filterStates.count - 1].base, forStep: false))
            return .operand
        }

        let state = filterStates.removeLast()
        depth -= 1
        let predicates = takeList(from: state.base)
        return .afterPrimary(
            add(
                XPathExprNode(
                    .filter,
                    sensitivity: sensitivity(of: state.primary),
                    first: state.primary.raw,
                    second: predicates.start,
                    third: predicates.count
                )
            )
        )
    }

    private mutating func parseStepComplete(_ step: XPathStepData) throws(XPathParseFailure) -> XPathParseMode {
        let pathIndex = paths.count - 1
        let joiner = paths[pathIndex].joiner
        let base = paths[pathIndex].base
        if joiner != .first {
            depth -= 2
        }
        if joiner == .descendant {
            appendStep(
                makeStep(axis: .descendantOrSelf, kind: .anyNode),
                pathSteps: &pathSteps,
                base: base,
                steps: &steps,
                exprs: exprs,
                pool: &pool
            )
        }
        appendStep(step, pathSteps: &pathSteps, base: base, steps: &steps, exprs: exprs, pool: &pool)

        let type = peek()
        if type == .slash || type == .slashSlash {
            try shift()
            paths[pathIndex].joiner = type == .slash ? .slash : .descendant
            return .stepStart
        }
        return .afterOperand(reducePath(paths.removeLast()))
    }

    private mutating func parseAfterPrimary(_ current: XPathExprIndex) throws(XPathParseFailure) -> XPathParseMode {
        switch peek() {
        case .openBracket:
            try shift()
            filterStates.append(XPathFilterState(primary: current, base: lists.count))
            frames.append(.predicate(base: lists.count, forStep: false))
            return .operand
        case .slash:
            try shift()
            pushPath(.filtered, filter: current)
            return .stepStart
        case .slashSlash:
            try shift()
            pushPath(.filteredDescendants, filter: current)
            return .stepStart
        default:
            return .afterOperand(current)
        }
    }

    // Reduces what binds at least as tightly as the next token. Returns the root when the expression ends, otherwise
    // sets the mode.
    private mutating func parseAfterOperand(
        _ operand: XPathExprIndex,
        _ mode: inout XPathParseMode
    ) throws(XPathParseFailure) -> XPathExprIndex? {
        var current = operand
        let type = peek()
        let precedence = Self.binaryPrecedence(of: type)

        reducing: while let frame = frames.last {
            switch frame {
            case .binary(let framePrecedence, let op, let left) where framePrecedence >= precedence:
                frames.removeLast()
                depth -= 2
                current = makeBinary(op, left, current)
            case .negative where Self.negativePrecedence >= precedence:
                frames.removeLast()
                depth -= 1
                current = add(XPathExprNode(.negative, sensitivity: sensitivity(of: current), first: current.raw))
            case .union(let left) where Self.unionPrecedence >= precedence:
                frames.removeLast()
                depth -= 2
                current = add(
                    XPathExprNode(
                        .union,
                        sensitivity: sensitivity(of: left).union(sensitivity(of: current)),
                        first: left.raw,
                        second: current.raw
                    )
                )
            default:
                break reducing
            }
        }

        if precedence > 0 {
            let op = token
            try shift()
            switch type {
            case .pipe:
                frames.append(.union(left: current))
            case .or:
                frames.append(.binary(precedence: precedence, op: .logical(.or), left: current))
            case .and:
                frames.append(.binary(precedence: precedence, op: .logical(.and), left: current))
            case .eqOp, .relOp:
                frames.append(.binary(precedence: precedence, op: .equality(op.equalityOp), left: current))
            case .plus:
                frames.append(.binary(precedence: precedence, op: .numeric(.add), left: current))
            case .minus:
                frames.append(.binary(precedence: precedence, op: .numeric(.sub), left: current))
            default:
                frames.append(.binary(precedence: precedence, op: .numeric(op.numericOp), left: current))
            }
            mode = .operand
            return nil
        }

        guard let frame = frames.last else {
            if type == .end {
                return current
            }
            throw .syntax
        }

        switch frame {
        case .parenthesis:
            if type != .closeParen {
                throw .syntax
            }
            try shift()
            depth -= 2
            frames.removeLast()
            mode = .afterPrimary(current)
        case .predicate(let base, let forStep):
            if type != .closeBracket {
                throw .syntax
            }
            try shift()
            depth -= 2
            frames.removeLast()
            if lists.count > base {
                depth -= 1
            }
            lists.append(current)
            mode = forStep ? .stepPredicates : .filterPredicates
        case .call(let first, let second, let base):
            if type != .comma && type != .closeParen {
                throw .syntax
            }
            if lists.count > base {
                depth -= 2
            }
            lists.append(current)
            try shift()
            if type == .comma {
                mode = .operand
            } else {
                depth -= 3
                frames.removeLast()
                mode = .afterPrimary(try makeFunction(first: first, second: second, base: base))
            }
        case .binary, .negative, .union:
            // The loop above took these, as no token ranks below them.
            throw .syntax
        }
        return nil
    }
}
