// This file is part of the XSL implementation.
//
// Copyright (C) 2004-2025, 2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.CachedResourceLoader
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XSLStyleSheet
// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

extension WebCore.XSLStyleSheet {
    // This sheet, then each sheet that imports the one before it.
    var selfAndAncestors: UnfoldFirstSequence<WebCore.XSLStyleSheet> {
        sequence(first: self) { $0.parentXSLStyleSheet() }
    }

    @cxx
    @implementation
    func checkLoaded() {
        if isLoading() {
            return
        }
        if let styleSheet = parentXSLStyleSheet() {
            styleSheet.checkLoaded()
        }
        if let ownerNode = ownerNode() {
            _ = ownerNode.sheetLoaded()
        }
    }

    @cxx
    @implementation
    func cachedResourceLoader() -> WebCore.RefPtrCachedResourceLoader {
        let owner = ownerDocument()
        guard let document = owner.get() else {
            return WebCore.RefPtrCachedResourceLoader()
        }
        return WebCore.RefPtrCachedResourceLoader(document.cachedResourceLoader())
    }

    @cxx
    @implementation
    func setParentStyleSheet(_ parent: WebCore.XSLStyleSheet?) {
        m_parentStyleSheet = .init(parent)
    }

    @cxx
    @implementation
    func ownerDocument() -> WebCore.RefPtrDocument {
        for styleSheet in selfAndAncestors {
            if let node = styleSheet.ownerNode() {
                return WebCore.RefPtrDocument(node.document())
            }
        }
        return WebCore.RefPtrDocument()
    }

    @cxx
    @implementation
    func markAsProcessed() {
        assert(!m_processed)
        assert(!m_stylesheetDocTaken)
        m_processed = true
        m_stylesheetDocTaken = true
    }
}
