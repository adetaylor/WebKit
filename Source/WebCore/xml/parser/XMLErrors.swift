// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
// 1. Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//
// THIS SOFTWARE IS PROVIDED BY GOOGLE INC. AND ITS CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL GOOGLE INC.
// OR ITS CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.ContainerNode
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.HTMLBodyElement
internal import WebCore_Private.Core.HTMLDivElement
internal import WebCore_Private.Core.HTMLHeadElement
internal import WebCore_Private.Core.HTMLHeadingElement
internal import WebCore_Private.Core.HTMLHtmlElement
internal import WebCore_Private.Core.HTMLParagraphElement
internal import WebCore_Private.Core.HTMLStyleElement
internal import WebCore_Private.Core.HTMLTreeBuilderSwiftSupport
internal import WebCore_Private.Core.MarkupFragmentReads
internal import WebCore_Private.Core.Text
internal import WebCore_Private.Core.XMLErrors
internal import WebCore_Private.Core.XMLParserNodeSupport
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

// The helpers are members of XMLErrors, as its tree changes (appendChild, insertBefore and removeChild) are private to
// this file, and only a member of an extension in it can call them.
extension WebCore.XMLErrors {
    private static func makeText(_ document: WebCore.Document, _ text: Swift.String) -> WebCore.Text {
        WebCore.Text.create(document, consuming: WTF.String(swiftString: text)).get()
    }

    private static func setStyle(of element: WebCore.Element, to style: Swift.String) {
        var attributes = WebCore.AttributeVector()
        WebCore.appendAttribute(&attributes, makeAttributeName("style"), makeAtomString(style))
        WebCore.parserSetAttributes(element, attributes)
    }

    private static func makeHeading(_ document: WebCore.Document, _ text: Swift.String) -> WebCore.HTMLHeadingElement {
        let heading = WebCore.HTMLHeadingElement.create(WebCore.qualifiedNameForElementName(.HTML_h3), document).get()
        appendChild(heading, makeText(document, text))
        return heading
    }

    private static func makeParserErrorHeader(_ document: WebCore.Document, _ errorMessages: WTF.String) -> WebCore.Element {
        let parserErrorName = WebCore.QualifiedName(WTF.AtomString(), makeAtomString("parsererror"), WebCore.htmlXHTMLNamespaceURI())
        let reportElement = document.createElement(parserErrorName, true, nil).get()
        setStyle(
            of: reportElement,
            to: "display: block; white-space: pre; border: 2px solid #c77; padding: 0 1em 0 1em; margin: 1em; "
                + "background-color: #fdd; color: black"
        )

        appendChild(reportElement, makeHeading(document, "This page contains the following errors:"))

        let fixed = WebCore.HTMLDivElement.create(document).get()
        setStyle(of: fixed, to: "font-family:monospace;font-size:12px")
        appendChild(reportElement, fixed)
        appendChild(fixed, WebCore.Text.create(document, consuming: errorMessages).get())

        appendChild(reportElement, makeHeading(document, "Below is a rendering of the page up to the first error."))

        return reportElement
    }

    /// Shows the errors above the document's content: the block's elements are created by hand for display.
    @cxx
    @implementation
    static func insertParserErrorBlock(_ document: WebCore.Document, _ errorMessages: WTF.String) {
        let contentRoot: WebCore.Element
        if let documentElement = document.documentElement() {
            if WebCore.elementNamespaceURI(documentElement) == WebCore.svgNamespaceURI() {
                let rootElement = WebCore.HTMLHtmlElement.create(document).get()
                let head = WebCore.HTMLHeadElement.create(document).get()
                let style = WebCore.HTMLStyleElement.create(document).get()
                appendChild(head, style)
                appendChild(
                    style,
                    makeText(document, "html, body { height: 100% } parsererror + svg { width: 100%; height: 100% }")
                )
                style.finishParsingChildren()
                appendChild(rootElement, head)
                let body = WebCore.HTMLBodyElement.create(document).get()
                appendChild(rootElement, body)

                removeChild(document.asContainerNode(), documentElement)
                if documentElement.parentNode() == nil {
                    appendChild(body, documentElement)
                }

                appendChild(document.asContainerNode(), rootElement)

                contentRoot = body
            } else {
                contentRoot = documentElement
            }
        } else {
            let rootElement = WebCore.HTMLHtmlElement.create(document).get()
            let body = WebCore.HTMLBodyElement.create(document).get()
            appendChild(rootElement, body)
            appendChild(document.asContainerNode(), rootElement)
            contentRoot = body
        }

        let reportElement = makeParserErrorHeader(document, errorMessages)

        // transformSourceDocument is not there without XSLT.
        #if ENABLE_XSLT
        if document.transformSourceDocument().get() != nil {
            let paragraph = WebCore.HTMLParagraphElement.create(document).get()
            setStyle(of: paragraph, to: "white-space: normal")
            appendChild(
                paragraph,
                makeText(
                    document,
                    "This document was created as the result of an XSL transformation. The line and column numbers given are from the transformed result."
                )
            )
            appendChild(reportElement, paragraph)
        }
        #endif

        if let firstChild = contentRoot.firstChild() {
            insertBefore(contentRoot, reportElement, firstChild)
        } else {
            appendChild(contentRoot, reportElement)
        }

        _ = document.updateStyleIfNeeded()
    }
}
