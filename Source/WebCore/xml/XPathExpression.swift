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

internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import WebCore_Private.Core.XPathExpression
internal import WebCore_Private.Core.XPathNSResolver
internal import WebCore_Private.Core.XPathResult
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

// What an XPathExpression keeps in Swift: the program parseExpression() compiles and sets, once, and nothing changes
// afterwards.
private final class XPathExpressionState {
    var program: XPathProgram?
}

// The values of XPathResult::XPathResultType (XPathResult.h), the DOM's XPathResult constants.
private enum XPathResultKind {
    static let number = UInt16(WebCore.XPathResult.NUMBER_TYPE.rawValue)
    static let string = UInt16(WebCore.XPathResult.STRING_TYPE.rawValue)
    static let boolean = UInt16(WebCore.XPathResult.BOOLEAN_TYPE.rawValue)
    static let unorderedNodeIterator = UInt16(WebCore.XPathResult.UNORDERED_NODE_ITERATOR_TYPE.rawValue)
    static let orderedNodeIterator = UInt16(WebCore.XPathResult.ORDERED_NODE_ITERATOR_TYPE.rawValue)
    static let unorderedNodeSnapshot = UInt16(WebCore.XPathResult.UNORDERED_NODE_SNAPSHOT_TYPE.rawValue)
    static let orderedNodeSnapshot = UInt16(WebCore.XPathResult.ORDERED_NODE_SNAPSHOT_TYPE.rawValue)
    static let anyUnorderedNode = UInt16(WebCore.XPathResult.ANY_UNORDERED_NODE_TYPE.rawValue)
    static let firstOrderedNode = UInt16(WebCore.XPathResult.FIRST_ORDERED_NODE_TYPE.rawValue)
}

extension WebCore.XPathExpression {
    @cxx
    @implementation
    static func createXPathExpressionState() -> UnsafeMutableRawPointer {
        // Safety: the state is released once, by the facade's destructor through destroyXPathExpressionState().
        unsafe Unmanaged.passRetained(XPathExpressionState()).toOpaque()
    }

    @cxx
    @implementation
    static func destroyXPathExpressionState(_ state: UnsafeMutableRawPointer) {
        // Safety: state is the +1 createXPathExpressionState() made, which only the facade's destructor passes, once.
        unsafe Unmanaged<XPathExpressionState>.fromOpaque(state).release()
    }

    private func borrowedState() -> XPathExpressionState {
        // Safety: m_swiftState is the state retained from the constructor to the destructor; nothing else releases it.
        unsafe Unmanaged<XPathExpressionState>.fromOpaque(m_swiftState).takeUnretainedValue()
    }

    @cxx
    @implementation
    func parseExpression(_ expression: WTF.String, _ resolver: WebCore.XPathNSResolver?) -> WebCore.XPathBoundaryStatus {
        let (program, status) = XPath.compile(source: expression, resolver: resolver)
        borrowedState().program = program
        return status
    }

    // Evaluates, answers a SyntaxError when a type conversion failed, and converts the value to the type asked for.
    @cxx
    @implementation
    func evaluateInSwift(_ contextNode: WebCore.Node, _ type: UInt16, _ result: WebCore.XPathResult) -> WebCore.XPathBoundaryStatus {
        guard let program = borrowedState().program else {
            preconditionFailure("an XPathExpression evaluates only after it parsed")
        }
        var context = XPathEvalContext(node: contextNode, size: 1, position: 1, hadTypeConversionError: false)
        let value = program.evaluate(program.root, &context)
        if context.hadTypeConversionError {
            return xpathFailure(.SyntaxError)
        }
        return result.fill(from: value, type: type, document: contextNode.document())
    }

    // Whether XPath can start from this node: every kind but a document fragment and a document type.
    @cxx
    @implementation
    static func isValidContextNode(_ node: WebCore.Node) -> Bool {
        switch node.nodeType() {
        case .Attribute, .CDATASection, .Comment, .Document, .Element, .ProcessingInstruction, .Text:
            true
        case .DocumentFragment, .DocumentType:
            false
        @unknown default:
            false
        }
    }
}

private func xpathFailure(_ code: WebCore.ExceptionCode) -> WebCore.XPathBoundaryStatus {
    WebCore.XPathBoundaryStatus(code: code, succeeded: false)
}

extension WebCore.XPathResult {
    // A scalar type converts the value, a node-set type needs a node set, and any other type (ANY_TYPE) keeps the
    // value's own type, where a node set is an unordered iterator.
    fileprivate func fill(from value: XPathValue, type: UInt16, document: WebCore.Document) -> WebCore.XPathBoundaryStatus {
        let kind = WebCore.XPathResult.XPathResultType(rawValue: UInt32(type))
        switch type {
        case XPathResultKind.number:
            setNumber(value.toNumber())
        case XPathResultKind.string:
            setString(consuming: value.toString())
        case XPathResultKind.boolean:
            setBoolean(value.toBoolean())
        case XPathResultKind.unorderedNodeIterator,
            XPathResultKind.unorderedNodeSnapshot,
            XPathResultKind.anyUnorderedNode,
            XPathResultKind.firstOrderedNode:
            guard case .nodeSet(let nodeSet) = value else {
                return xpathFailure(.TypeError)
            }
            setNodeSet(document, kind, consuming: Self.nodeList(nodeSet.nodes), nodeSet.isSorted)
        case XPathResultKind.orderedNodeIterator, XPathResultKind.orderedNodeSnapshot:
            guard case .nodeSet(let nodeSet) = value else {
                return xpathFailure(.TypeError)
            }
            let nodes = nodeSet.isSorted ? nodeSet.nodes : XPathNodeSet.sorted(nodeSet.nodes)
            setNodeSet(document, kind, consuming: Self.nodeList(nodes), true)
        default:
            switch value {
            case .boolean(let boolean):
                setBoolean(boolean)
            case .number(let number):
                setNumber(number)
            case .string(let string):
                setString(consuming: string)
            case .nodeSet(let nodeSet):
                let iterator = WebCore.XPathResult.UNORDERED_NODE_ITERATOR_TYPE
                setNodeSet(document, iterator, consuming: Self.nodeList(nodeSet.nodes), nodeSet.isSorted)
            }
        }
        return WebCore.XPathBoundaryStatus()
    }

    private static func nodeList(_ nodes: ContiguousArray<WebCore.Node>) -> WebCore.XPathNodeList {
        var list = WebCore.XPathNodeList()
        list.reserveCapacity(UInt32(nodes.count))
        for node in nodes {
            list.append(node)
        }
        return list
    }

    // The nodes in document order, which is what singleNodeValue() of a FIRST_ORDERED_NODE_TYPE result answers.
    @cxx
    @implementation
    static func sortedInDocumentOrder(_ nodes: WebCore.XPathNodeList) -> WebCore.XPathNodeList {
        if nodes.size() < 2 {
            return nodes
        }
        var nodeArray = ContiguousArray<WebCore.Node>()
        nodeArray.reserveCapacity(Int(nodes.size()))
        for index in 0..<nodes.size() {
            if let node = nodes.at(index).get() {
                nodeArray.append(node)
            }
        }
        return nodeList(XPathNodeSet.sorted(nodeArray))
    }
}
