// This file is part of the XSL implementation.
//
// Copyright (C) 2004-2017, 2026 Apple Inc. All rights reserved.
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
internal import WebCore_Private.Core.XSLImportRule
internal import WebCore_Private.Core.XSLStyleSheet
internal import wtf.Core.URL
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

extension WebCore.XSLImportRule {
    @cxx
    @implementation
    func isLoading() -> Bool {
        m_loading || (m_styleSheet.get()?.isLoading() ?? false)
    }

    @cxx
    @implementation
    func applyStyleSheet(
        _ href: WTF.String,
        _ baseURL: WTF.URL,
        _ sheet: WTF.String,
        _ parent: WebCore.XSLStyleSheet?
    ) {
        if let oldStyleSheet = m_styleSheet.get() {
            oldStyleSheet.setParentStyleSheet(nil)
        }

        let styleSheet = WebCore.XSLStyleSheet.create(parent, href, baseURL)
        m_styleSheet = .init(styleSheet.ptr())

        _ = styleSheet.ptr().parseString(sheet)
        m_loading = false
    }

    // FIXME: A null parent or loader traps.
    @cxx
    @implementation
    func loadSheet() {
        guard let parentSheet = parentStyleSheet() else {
            preconditionFailure("an import rule has a parent sheet when it loads")
        }
        let rootSheet = parentSheet.selfAndAncestors.reduce(parentSheet) { $1 }
        let loader = rootSheet.cachedResourceLoader()

        // use parent styleheet's URL as the base URL
        let absHref = parentSheet.baseURL().isNull() ? m_strHref : absoluteHref()

        // Check for a cycle in our import chain.  If we encounter a stylesheet
        // in our parent chain with the same URL, then just bail.
        if parentSheet.selfAndAncestors.contains(where: { absHref == $0.baseURL().stringCopy() }) {
            return
        }

        guard let cachedResourceLoader = loader.get() else {
            preconditionFailure("an import rule's root sheet has a loader when it loads")
        }
        requestSheet(cachedResourceLoader, absHref)
    }
}
