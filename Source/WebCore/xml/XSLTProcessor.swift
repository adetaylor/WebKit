// This file is part of the XSL implementation.
//
// Copyright (C) 2004-2025, 2026 Apple, Inc. All rights reserved.
// Copyright (C) 2005, 2006 Alexey Proskuryakov (ap@webkit.org)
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

internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.DocumentFragment
internal import WebCore_Private.Core.MarkupFragmentReads
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XSLStyleSheet
internal import WebCore_Private.Core.XSLTProcessor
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

extension WebCore.XSLTProcessor {
    /// Transforms `source` with the stylesheet and returns the result as a new document, or null when it fails.
    @cxx
    @implementation
    public func transformToDocument(_ callerDocument: WebCore.Document, _ source: WebCore.Node) -> WebCore.RefPtrDocument {
        callerDocument.logXSLTDeprecationWarningIfNeeded()

        var resultMIMEType = WTF.String()
        var resultString = WTF.String()
        var resultEncoding = WTF.String()
        if !transformToString(source, &resultMIMEType, &resultString, &resultEncoding) {
            return WebCore.RefPtrDocument()
        }
        return WebCore.RefPtrDocument(createDocumentFromSource(resultString, resultEncoding, resultMIMEType, source, nil).get())
    }

    /// Transforms `source` with the stylesheet and returns the result as a fragment of `outputDocument`, or null when it
    /// fails.
    @cxx
    @implementation
    public func transformToFragment(
        _ callerDocument: WebCore.Document,
        _ source: WebCore.Node,
        _ outputDocument: WebCore.Document
    ) -> WebCore.RefPtrDocumentFragment {
        callerDocument.logXSLTDeprecationWarningIfNeeded()

        var resultMIMEType = WTF.String()
        var resultString = WTF.String()
        var resultEncoding = WTF.String()

        // If the output document is HTML, default to HTML method.
        if outputDocument.isHTMLDocument() {
            resultMIMEType = WebCore.fragmentTextHTMLContentType()
        }

        if !transformToString(source, &resultMIMEType, &resultString, &resultEncoding) {
            return WebCore.RefPtrDocumentFragment()
        }
        return createFragmentForTransformToFragment(outputDocument, resultString, resultMIMEType)
    }

    /// Drops the stylesheet, its root node and the parameters set so far.
    @cxx
    @implementation
    public func reset() {
        m_stylesheet = .init()
        m_stylesheetRootNode = .init()
        m_parameters.clear()
    }

    // FIXME: namespace support?
    // should make a QualifiedName here but we'd have to expose the impl
    @cxx
    @implementation
    func setParameterValue(_ localName: WTF.String, _ value: WTF.String) {
        if localName.isNull() || value.isNull() {
            return
        }
        setParameterEntry(localName, value)
    }

    // FIXME: namespace support?
    // should make a QualifiedName here but we'd have to expose the impl
    @cxx
    @implementation
    func parameterValue(_ localName: WTF.String) -> WTF.String {
        if localName.isNull() {
            return WTF.String()
        }
        return m_parameters.get(localName)
    }

    // FIXME: namespace support?
    @cxx
    @implementation
    func removeParameterValue(_ localName: WTF.String) {
        if localName.isNull() {
            return
        }
        _ = m_parameters.remove(localName)
    }
}
