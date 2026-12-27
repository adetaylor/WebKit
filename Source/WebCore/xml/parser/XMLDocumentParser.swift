// Copyright (C) 2000 Peter Kelly (pmk@post.com)
// Copyright (C) 2005, 2006, 2008, 2014, 2026 Apple Inc. All rights reserved.
// Copyright (C) 2006 Alexey Proskuryakov (ap@webkit.org)
// Copyright (C) 2007 Samuel Weinig (sam@webkit.org)
// Copyright (C) 2008 Nikolas Zimmermann <zimmermann@kde.org>
// Copyright (C) 2008, 2009 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
// Copyright (C) 2010 Patrick Gansterer <paroga@paroga.com>
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.

internal import WebCore_Private.Core.CDATASection
internal import WebCore_Private.Core.Comment
internal import WebCore_Private.Core.ContainerNode
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.DocumentFragment
internal import WebCore_Private.Core.DocumentType
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.HTMLTemplateElement
internal import WebCore_Private.Core.HTMLTreeBuilderSwiftSupport
internal import WebCore_Private.Core.MarkupFragmentReads
internal import WebCore_Private.Core.MarkupSerializationReads
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.QualifiedName
internal import WebCore_Private.Core.Text
internal import WebCore_Private.Core.XMLDocumentParser
internal import WebCore_Private.Core.XMLErrors
internal import WebCore_Private.Core.XMLParserNodeSupport
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
internal import wtf.Core.Stopwatch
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

/// XMLDocumentParser::textPosition's body: where the libxml2 parser context is in its input.
@_expose(Cxx)
func xmlTextPosition(_ view: WebCore.XMLParserContextView) -> WebCore.XMLTextPosition {
    WebCore.XMLTextPosition(line: view.line, column: view.column)
}

/// The deepest tree the parser builds: the element that nests deeper is a fatal error.
private let maximumXMLTreeDepth: UInt32 = 5000

extension WebCore.XMLDocumentParser {
    /// The node stack push: the stack helper appends, then a tree nested deeper than maximumXMLTreeDepth is a fatal error.
    @cxx
    @implementation
    func pushCurrentNode(_ node: WebCore.ContainerNode) {
        appendCurrentNode(node)
        if currentNodeDepth() > maximumXMLTreeDepth {
            let position = textPosition()
            reportError(
                .Fatal,
                WTF.String(swiftString: "Excessive node nesting."),
                position.m_line.oneBasedInt(),
                position.m_column.oneBasedInt()
            )
        }
    }

    /// XMLDocumentParser::append's body: keep the source for a transform, hold it while paused, else parse it.
    @cxx
    @implementation
    func appendSource(_ source: WTF.String) {
        if sawXSLTransform() || !sawFirstElement() {
            appendOriginalSource(source)
        }
        if isStopped() || sawXSLTransform() {
            return
        }
        if isParserPaused() {
            appendPendingSource(source)
            return
        }
        doWrite(consuming: source)
    }

    /// XMLDocumentParser::end's body: finish the libxml2 input, then show the error block or settle the document.
    @cxx
    @implementation
    func end() {
        assert(!isParsingFragment())
        doEnd()

        // doEnd can detach the parser and null out its document, or process a script and pause parsing.
        if isDetached() || isParserPaused() {
            return
        }

        if !wellFormed() && !isStopped() {
            insertErrorMessageBlock()
            // Inserting an error message may have run arbitrary scripts.
            if isDetached() {
                return
            }
        } else {
            updateLeafTextNode()

            // Appending to the leaf text node may have fired mutation events, which can run arbitrary scripts.
            if isDetached() {
                return
            }
            didChangeStyleSheetEnvironment()
        }

        if isParsing() {
            prepareToStopParsing()
        }

        guard let document = documentIfNotDetached() else {
            return
        }
        document.setReadyState(.Interactive)

        // Setting the ready state dispatches readystatechange, which can run arbitrary scripts.
        if isDetached() {
            return
        }

        clearCurrentNodeStack()
        document.finishedParsing()
    }

    /// XMLDocumentParser::parseDocumentFragment's body: `chunk` parsed into `fragment`, in the namespaces that
    /// `contextElement` and its ancestors declare.
    @cxx
    @implementation
    static func parseDocumentFragment(
        _ chunk: WTF.String,
        _ fragment: WebCore.DocumentFragment,
        _ contextElement: WebCore.Element?,
        _ policy: WebCore.OptionSetParserContentPolicy
    ) -> Bool {
        if chunk.isEmpty() {
            return true
        }

        // FIXME: We need to implement the HTML5 XML Fragment parsing algorithm:
        // http://www.whatwg.org/specs/web-apps/current-work/multipage/the-xhtml-syntax.html#xml-fragment-parsing-algorithm
        // For now we have a hack for script/style innerHTML support:
        if let contextElement {
            let localName = WebCore.elementLocalName(contextElement)
            if localName == makeAtomString("script") || localName == makeAtomString("style") {
                appendParsedChild(fragment, WebCore.Text.create(fragment.document(), consuming: chunk).get())
                return true
            }
        }

        var defaultNamespace = WTF.AtomString()
        if let contextElement {
            defaultNamespace = WebCore.xmlLookupNamespaceURI(contextElement, WTF.AtomString())
        }
        let parser = WebCore.XMLDocumentParser.createForFragmentParsing(fragment, defaultNamespace, policy).get()
        let xmlns = makeAtomString("xmlns")
        var element = contextElement
        while let current = element {
            for index in 0..<WebCore.markupAttributeCount(current) where WebCore.markupAttributePrefix(current, index) == xmlns {
                parser.addPrefixNamespace(
                    WebCore.markupAttributeLocalName(current, index),
                    WTF.AtomString(WebCore.markupAttributeValue(current, index))
                )
            }
            element = current.parentElement()
        }

        let wellFormed = parser.appendFragmentSource(chunk)
        // Do not call finish(). The finish() and doEnd() implementations touch the main document and loader and can cause crashes in the fragment case.
        parser.detachFragmentParser() // Allows ~DocumentParser to assert it was detached before destruction.
        return wellFormed // appendFragmentSource()'s wellFormed is more permissive than Document::wellFormed().
    }
}

// The DOCTYPE public identifiers of the XHTML, MathML and WAP document types.
private let xhtmlPublicIDs: [Swift.String] = [
    "-//W3C//DTD XHTML 1.0 Transitional//EN",
    "-//W3C//DTD XHTML 1.1//EN",
    "-//W3C//DTD XHTML 1.0 Strict//EN",
    "-//W3C//DTD XHTML 1.0 Frameset//EN",
    "-//W3C//DTD XHTML Basic 1.0//EN",
    "-//W3C//DTD XHTML 1.1 plus MathML 2.0//EN",
    "-//W3C//DTD XHTML 1.1 plus MathML 2.0 plus SVG 1.1//EN",
    "-//W3C//DTD MathML 2.0//EN",
    "-//WAPFORUM//DTD XHTML Mobile 1.0//EN",
    "-//WAPFORUM//DTD XHTML Mobile 1.1//EN",
    "-//WAPFORUM//DTD XHTML Mobile 1.2//EN",
]

/// Whether a DOCTYPE public identifier names an XHTML, MathML or WAP document type: libxml2 then replaces entities
/// as XHTML does (the body of externalSubsetHandler's test).
@_expose(Cxx)
func isXHTMLDoctypePublicID(_ publicID: consuming WTF.String) -> Bool {
    xhtmlPublicIDs.contains { publicID == WTF.String($0) }
}

// The entity type libxml2 gives an internal general entity.
private let internalGeneralEntity = Int32(XML_INTERNAL_GENERAL_ENTITY.rawValue)

// The code unit that starts an entity reference.
private let ampersand = UInt16(Unicode.Scalar("&").value)

/// Whether entityDecl holds an entity declaration back instead of handing it to libxml2: an internal general entity
/// whose content refers to other entities is declared after the rest, so their expansion can be counted first.
@_expose(Cxx)
func shouldDeferEntityDeclaration(_ type: Int32, _ content: consuming WTF.String) -> Bool {
    type == internalGeneralEntity && content.contains(ampersand)
}

// The standalone values libxml2 passes to startDocument, which it gives no names: -1 when there is no XML declaration,
// -2 when the declaration has no standalone pseudo-attribute, and 1 or 0 for its value "yes" or "no".
private let standaloneUnspecified: Int32 = -2
private let noXMLDeclaration: Int32 = -1
private let standaloneYes: Int32 = 1

extension WebCore.XMLDocumentParser {
    /// What libxml2 reported, or the parser held back while a script ran and replays now: dropped when the parser has
    /// stopped, held back while it is paused, delivered otherwise.
    @cxx
    @implementation
    func receiveCallback(_ record: WebCore.XMLPendingCallback) {
        if isStopped() {
            return
        }
        if isParserPaused() {
            appendPendingRecord(record)
            return
        }
        switch record.kind {
        case .StartElement:
            startElement(record)
        case .EndElement:
            endElementNs()
        case .Characters:
            appendBufferedCharacters(record.text)
        case .ProcessingInstruction:
            processingInstruction(record)
        case .CDATABlock:
            appendCharacterData(record) { document, text in WebCore.CDATASection.create(document, consuming: text).get() }
        case .Comment:
            appendCharacterData(record) { document, text in WebCore.Comment.create(document, consuming: text).get() }
        case .InternalSubset:
            internalSubset(record)
        case .Error:
            // An error is reported live by error(), or held back and reported by replayPendingCallbacks: it is never
            // delivered here.
            preconditionFailure("an error is not a callback to deliver")
        @unknown default:
            preconditionFailure("unknown pending callback kind")
        }
    }

    /// receiveCallback for an end element, which the SAX handler delivers without a record: dropped when the parser has
    /// stopped, held back while it is paused, delivered otherwise.
    @cxx
    @implementation
    func receiveEndElement() {
        if isStopped() {
            return
        }
        if isParserPaused() {
            appendPendingEndElement()
            return
        }
        endElementNs()
    }

    /// Replays the held-back callbacks in order until they run out or one pauses the parser again.
    @cxx
    @implementation
    func replayPendingCallbacks() {
        while hasPendingRecord() {
            let record = takePendingRecord()
            // An error held back is reported even when the parser has stopped, or its document has gone, since.
            if record.kind == .Error {
                reportReplayedError(record.errorType, record.text, record.line, record.column)
            } else {
                receiveCallback(record)
            }
            if isParserPaused() {
                return
            }
        }
    }

    @cxx
    @implementation
    func handleStartDocument(_ version: WTF.String, _ encoding: WTF.String, _ standalone: Int32) {
        guard let document = documentIfNotDetached() else {
            preconditionFailure("a document starts with a document")
        }
        if standalone == noXMLDeclaration {
            document.setHasXMLDeclaration(false)
            return
        }
        if !version.isNull() {
            _ = document.setXMLVersion(version)
        }
        if standalone != standaloneUnspecified {
            document.setXMLStandalone(standalone == standaloneYes)
        }
        if !encoding.isNull() {
            document.setXMLEncoding(encoding)
        }
        document.setHasXMLDeclaration(true)
    }

    private func startElement(_ record: borrowing WebCore.XMLPendingCallback) {
        if !updateLeafTextNode() {
            return
        }
        guard let currentNode = self.currentNode() else {
            preconditionFailure("an element starts inside a node")
        }
        let document = currentNode.document()
        var namespaceURI = record.namespaceURI
        if isParsingFragment() && namespaceURI.isNull() {
            namespaceURI = fragmentNamespaceURI(record.prefix, record.declaresDefaultNamespace)
        }

        let isFirstElement = markFirstElementSeen()
        let qualifiedName = WebCore.QualifiedName(record.prefix, record.localName, namespaceURI)
        // Not &&: its right side is an autoclosure, which cannot use the borrowed record.
        var willConstructCustomElement = false
        if !isParsingFragment() {
            willConstructCustomElement = WebCore.willConstructXMLCustomElement(document, record.prefix, record.localName, namespaceURI)
        }

        var inCustomElementRegion = false
        defer {
            if inCustomElementRegion {
                leaveCustomElementRegion()
            }
        }
        if willConstructCustomElement {
            enterCustomElementRegion(document)
            inCustomElementRegion = true
            // Draining the microtask queue may have stopped or detached this parser, in which case we must not keep
            // building the tree.
            if isStopped() {
                return
            }
            armCustomElementReactions(document)
        }

        let usesNullRegistry = record.attributes.usesNullCustomElementRegistry
        let newElement = WebCore.createXMLElement(document, currentNode, qualifiedName, usesNullRegistry).get()
        WebCore.applyXMLAttributes(newElement, record.attributes, scriptingContentAllowed())
        if !record.attributesValid {
            stopParsing()
            return
        }

        if willConstructCustomElement {
            leaveCustomElementRegion()
            inCustomElementRegion = false
            // Draining the reaction stack runs the custom element constructor, which may have re-parented newElement,
            // adopted it into another document, or detached the current parser node. parserAppendChild requires its
            // argument to have no parent and to share our document.
            // FIXME: We are misusing the upgrade-an-element machinery here to emulate synchronous custom element
            // construction. Per HTML's "create an element for a token" with willExecuteScript=true we should run the
            // constructor inside Document::createElement (via constructElementWithFallback), which post-validates
            // parent/children/attributes/document and falls back to HTMLUnknownElement on violation, like
            // HTMLDocumentParser does in runScriptsForPausedTreeBuilder. Switching to that would also fix the
            // spec-incorrect attribute-ordering above (we currently set attributes before the constructor runs).
            guard let liveNode = self.currentNode(),
                newElement.parentNode() == nil,
                WebCore.shareXMLDocument(newElement, liveNode)
            else {
                stopParsing()
                return
            }
        }

        newElement.beginParsingChildren()

        if WebCore.isXMLScriptElement(newElement) {
            recordScriptStartPosition()
        }

        Self.appendParsedChild(currentNode, newElement)
        // Synchronous DOM events may have removed the current node.
        if self.currentNode() == nil {
            return
        }

        if let templateElement = WebCore.dynamicDowncastHTMLTemplateElement(newElement) {
            pushCurrentNode(templateElement.content())
        } else {
            pushCurrentNode(newElement)
        }

        if !isParsingFragment() && isFirstElement {
            WebCore.injectDocumentStartUserScripts(document)
        }
    }

    private func processingInstruction(_ record: borrowing WebCore.XMLPendingCallback) {
        if !updateLeafTextNode() {
            return
        }
        guard let currentNode = self.currentNode() else {
            preconditionFailure("a processing instruction appears inside a node")
        }
        let result = WebCore.appendXMLProcessingInstruction(currentNode.document(), currentNode, record.text, record.data)
        if result.created {
            noteProcessingInstruction(result.isCSS, result.isXSL)
        }
    }

    /// Appends the character data node make() builds from the record's text to the current node.
    private func appendCharacterData(
        _ record: borrowing WebCore.XMLPendingCallback,
        _ make: (WebCore.Document, consuming WTF.String) -> WebCore.Node
    ) {
        if !updateLeafTextNode() {
            return
        }
        guard let currentNode = self.currentNode() else {
            preconditionFailure("character data appears inside a node")
        }
        Self.appendParsedChild(currentNode, make(currentNode.document(), record.text))
    }

    private func internalSubset(_ record: borrowing WebCore.XMLPendingCallback) {
        guard let document = documentIfNotDetached() else {
            return
        }
        let doctype = WebCore.DocumentType.create(document, record.text, record.data, record.systemID).get()
        Self.appendParsedChild(document.asContainerNode(), doctype)
    }

    /// Ends the current element.
    ///
    /// Running the script an element holds can detach the parser, so endElementNs calls
    /// this holding a protector.
    @cxx
    @implementation
    func finishCurrentElement() {
        if !updateLeafTextNode() {
            return
        }
        guard let node = currentNode() else {
            preconditionFailure("an element ends inside a node")
        }
        let element = WebCore.dynamicDowncastElement(node)
        if let element {
            element.finishParsingChildren()
        }

        // Only a script element needs more than its node popped.
        guard let element, WebCore.isXMLScriptElement(element) else {
            popCurrentNode()
            return
        }

        if !scriptingContentAllowed() {
            popCurrentNode()
            WebCore.removeXMLNode(node)
            return
        }

        guard isInFrameView() else {
            // Scripts are never prepared when parsing a fragment or a document without a frame view (a DOMParser
            // document). They are marked already started so they stay inert when cloned or adopted into a document
            // that does execute scripts, as the HTML fragment parser's construction site does.
            if marksInertScriptsAlreadyStarted() {
                WebCore.markXMLScriptAlreadyStarted(element)
            }
            popCurrentNode()
            return
        }

        // The element's parent may have been removed from the document. Parsing continues, but scripts do not run.
        if !element.isConnected() {
            popCurrentNode()
            return
        }

        // The script detached this parser: leave without popping the node.
        if !runElementScript(element) {
            return
        }
        popCurrentNode()
    }
}
