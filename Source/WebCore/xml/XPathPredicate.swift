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

extension XPathValue {
    // A value that is not a node set becomes an empty one, and the context notes it.
    consuming func nodeSetForModification(_ context: inout XPathEvalContext) -> XPathNodeSet {
        switch consume self {
        case .nodeSet(let nodeSet):
            return nodeSet
        case .boolean, .number, .string:
            context.hadTypeConversionError = true
            return XPathNodeSet()
        }
    }
}

extension XPathProgram {
    func evaluateNegative(_ operand: XPathExprIndex, _ context: inout XPathEvalContext) -> XPathValue {
        .number(-evaluate(operand, &context).toNumber())
    }

    func evaluateNumeric(
        _ op: XPathNumericOp,
        _ lhs: XPathExprIndex,
        _ rhs: XPathExprIndex,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        let clonedContext = context

        let leftValue = evaluate(lhs, &context).toNumber()
        let rightValue = evaluateScoped(rhs, from: clonedContext).toNumber()

        switch op {
        case .add:
            return .number(leftValue + rightValue)
        case .sub:
            return .number(leftValue - rightValue)
        case .mul:
            return .number(leftValue * rightValue)
        case .div:
            return .number(leftValue / rightValue)
        case .mod:
            return .number(leftValue.truncatingRemainder(dividingBy: rightValue))
        }
    }

    func evaluateEquality(
        _ op: XPathEqualityOp,
        _ lhs: XPathExprIndex,
        _ rhs: XPathExprIndex,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        let clonedContext = context

        let leftValue = evaluate(lhs, &context)
        let rightValue = evaluateScoped(rhs, from: clonedContext)

        return .boolean(compare(op, leftValue, rightValue))
    }

    func evaluateLogical(
        _ op: XPathLogicalOp,
        _ lhs: XPathExprIndex,
        _ rhs: XPathExprIndex,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        let clonedContext = context

        // This is not only an optimization, http://www.w3.org/TR/xpath
        // dictates that we must do short-circuit evaluation
        let lhsBool = evaluate(lhs, &context).toBoolean()
        if lhsBool == (op != .and) {
            return .boolean(lhsBool)
        }

        let result = evaluateScoped(rhs, from: clonedContext).toBoolean()
        return .boolean(result)
    }

    func evaluateUnion(
        _ lhs: XPathExprIndex,
        _ rhs: XPathExprIndex,
        _ context: inout XPathEvalContext
    ) -> XPathValue {
        let clonedContext = context
        let lhsResult = evaluate(lhs, &context)
        let rhsResult = evaluateScoped(rhs, from: clonedContext)
        context.hadTypeConversionError = context.hadTypeConversionError || clonedContext.hadTypeConversionError

        var resultSet = lhsResult.nodeSetForModification(&context)
        let rhsNodes = rhsResult.nodeSetForModification(&context).nodes

        var nodes = XPathNodeIdentitySet(minimumCapacity: resultSet.nodes.count + rhsNodes.count)
        for result in resultSet.nodes {
            nodes.insert(result)
        }

        for node in rhsNodes where nodes.insert(node) {
            resultSet.nodes.append(node)
        }

        // It would also be possible to perform a merge sort here to avoid making an unsorted result,
        // but that would waste the time in cases when order is not important.
        resultSet.isSorted = false

        return .nodeSet(resultSet)
    }

    func evaluatePredicate(_ expression: XPathExprIndex, _ context: inout XPathEvalContext) -> Bool {
        // foo[3] means foo[position()=3]
        let node = exprs[Int(expression.raw)]
        if node.tag == .number {
            return Double(context.position) == node.numberValue
        }

        let result = evaluateScoped(expression, from: context)

        if case .number(let number) = result {
            return Double(context.position) == number
        }

        return result.toBoolean()
    }
}

// Whether a predicate depends on the context position, which decides at parse time how a step may be optimized.
func predicateIsContextPositionSensitive(_ expression: XPathExprIndex, in exprs: ContiguousArray<XPathExprNode>) -> Bool {
    let node = exprs[Int(expression.raw)]
    return node.sensitivity.contains(.position) || node.resultType == .number
}

private func compare(_ op: XPathEqualityOp, _ lhs: XPathValue, _ rhs: XPathValue) -> Bool {
    if case .nodeSet(let lhsSet) = lhs {
        switch rhs {
        case .nodeSet(let rhsSet):
            // If both objects to be compared are node-sets, then the comparison will be true if and only if
            // there is a node in the first node-set and a node in the second node-set such that the result of
            // performing the comparison on the string-values of the two nodes is true.
            for lhsNode in lhsSet.nodes {
                for rhsNode in rhsSet.nodes
                where compare(op, .string(lhsNode.xpathStringValue), .string(rhsNode.xpathStringValue)) {
                    return true
                }
            }
            return false
        case .number:
            // If one object to be compared is a node-set and the other is a number, then the comparison will be true
            // if and only if there is a node in the node-set such that the result of performing the comparison on the number
            // to be compared and on the result of converting the string-value of that node to a number using the number function is true.
            for lhsNode in lhsSet.nodes
            where compare(op, .number(XPathValue.string(lhsNode.xpathStringValue).toNumber()), rhs) {
                return true
            }
            return false
        case .string:
            // If one object to be compared is a node-set and the other is a string, then the comparison will be true
            // if and only if there is a node in the node-set such that the result of performing the comparison on
            // the string-value of the node and the other string is true.
            for lhsNode in lhsSet.nodes where compare(op, .string(lhsNode.xpathStringValue), rhs) {
                return true
            }
            return false
        case .boolean:
            // If one object to be compared is a node-set and the other is a boolean, then the comparison will be true
            // if and only if the result of performing the comparison on the boolean and on the result of converting
            // the node-set to a boolean using the boolean function is true.
            return compare(op, .boolean(lhs.toBoolean()), rhs)
        }
    }
    if case .nodeSet(let rhsSet) = rhs {
        switch lhs {
        case .number:
            for rhsNode in rhsSet.nodes
            where compare(op, lhs, .number(XPathValue.string(rhsNode.xpathStringValue).toNumber())) {
                return true
            }
            return false
        case .string:
            for rhsNode in rhsSet.nodes where compare(op, lhs, .string(rhsNode.xpathStringValue)) {
                return true
            }
            return false
        case .boolean:
            return compare(op, lhs, .boolean(rhs.toBoolean()))
        case .nodeSet:
            break
        }
    }

    // Neither side is a NodeSet.
    switch op {
    case .eq, .ne:
        let equal: Bool
        if case .boolean = lhs {
            equal = lhs.toBoolean() == rhs.toBoolean()
        } else if case .boolean = rhs {
            equal = lhs.toBoolean() == rhs.toBoolean()
        } else if case .number = lhs {
            equal = lhs.toNumber() == rhs.toNumber()
        } else if case .number = rhs {
            equal = lhs.toNumber() == rhs.toNumber()
        } else {
            equal = lhs.toString() == rhs.toString()
        }

        if op == .eq {
            return equal
        }
        return !equal
    case .gt:
        return lhs.toNumber() > rhs.toNumber()
    case .ge:
        return lhs.toNumber() >= rhs.toNumber()
    case .lt:
        return lhs.toNumber() < rhs.toNumber()
    case .le:
        return lhs.toNumber() <= rhs.toNumber()
    }
}
