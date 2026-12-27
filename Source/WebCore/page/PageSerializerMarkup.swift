// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.BlankFrameURLs
internal import WebCore_Private.Core.MarkupPageReads
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.markup
internal import wtf.Core.Stopwatch

// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

/// The page serializer's differences from the plain serializer (PageSerializer's SerializerMarkupAccumulator): it leaves
/// out script, noscript and charset-specifying meta elements, writes its own meta charset after `<head>`, gives a blank
/// frame the made-up URL the page serializer refers to it by, and starts an XML document with its prolog.
struct PageMarkupPolicy: MarkupPolicy, ~Copyable {
    let blankFrameURLs: WebCore.BlankFrameURLs
    /// The document's charset, which nothing changes during a serialization.
    let charset: WTF.String

    init(document node: borrowing WebCore.Node, blankFrameURLs: WebCore.BlankFrameURLs) {
        self.blankFrameURLs = blankFrameURLs
        self.charset = WebCore.pageDocumentCharset(node)
    }

    private static func shouldIgnoreElement(_ element: borrowing WebCore.Node) -> Bool {
        WebCore.pageIsScriptOrNoscriptElement(element) || WebCore.pageIsCharsetSpecifyingMeta(element)
    }

    /// Writes the XML prolog the plain serializer does not write, so the encoding is the one the page is saved in.
    ///
    /// The serializer calls it once, before the first node.
    mutating func appendPrologue(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ node: borrowing WebCore.Node
    ) {
        guard WebCore.pageDocumentIsXMLDocument(node) || WebCore.pageDocumentIsXMLStandalone(node) else { return }
        core.appendRaw(&out, "<?xml version=\"")
        core.appendRaw(&out, WebCore.pageDocumentXMLVersion(node))
        core.appendRaw(&out, "\" encoding=\"")
        core.appendRaw(&out, charset)
        core.appendRaw(&out, "\"?>")
    }

    mutating func appendText(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ text: borrowing WebCore.Node
    ) {
        // The text of an ignored element is ignored too, and a text with no parent element is left out.
        if WebCore.pageHasParentElement(text)
            && !WebCore.pageParentIsScriptOrNoscriptElement(text)
            && !WebCore.pageParentIsCharsetSpecifyingMeta(text)
        {
            core.appendText(&out, text)
        }
    }

    mutating func appendStartTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        if !Self.shouldIgnoreElement(element) {
            core.appendStartTag(&out, element, &namespaces, policy: &self)
        }
        if WebCore.pageIsHeadElement(element) {
            core.appendRaw(&out, "<meta charset=\"")
            core.appendRaw(&out, charset)
            core.appendRaw(&out, "\">")
        }
        // FIXME: For object (plugins) tags and video tag we could replace them by an image of their current contents.
    }

    mutating func appendCustomAttributes(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        guard WebCore.pageFrameOwnerHasLocalFrame(element) else { return }
        if WebCore.pageContentFrameURLIsValid(element) && !WebCore.pageContentFrameURLProtocolIsAbout(element) {
            return
        }
        // We need to give a fake location to blank frames so they can be referenced by the serialized frame.
        let url = WebCore.pageBlankFrameURLString(blankFrameURLs, element)
        // FIXME: We should support all frame owners including applets.
        core.appendAttribute(
            &out,
            element,
            localName: WebCore.pageFrameOwnerIsObject(element) ? "data" : "src",
            value: url,
            isURLAttribute: true,
            &namespaces
        )
    }

    mutating func appendEndTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node
    ) {
        if !Self.shouldIgnoreElement(element) {
            core.appendEndTag(&out, element)
        }
    }
}

/// PageSerializer::serializeFrame's serialization of one frame's document: its document element's subtree, with the
/// nodes it serialized in the result.
@cxx
@implementation
func serializePageFrameMarkup(
    _ documentElement: borrowing WebCore.Node,
    _ blankFrameURLs: WebCore.BlankFrameURLs
) -> WebCore.MarkupSerializationResult {
    let syntax: WebCore.SerializationSyntax = documentElement.document().isHTMLDocument() ? .HTML : .XML
    let core = MarkupCore(
        resolveURLs: .YesExcludingURLsForPrivacy,
        syntax: syntax,
        serializeShadowRoots: .Explicit,
        input: WebCore.MarkupSerializationInput(),
        result: WebCore.MarkupSerializationResult(),
        collectNodes: true
    )
    var serializer = MarkupSerializer(
        core: core,
        policy: PageMarkupPolicy(document: documentElement, blankFrameURLs: blankFrameURLs)
    )
    serializer.policy.appendPrologue(&serializer.core, &serializer.out, documentElement)
    serializer.serializeNodes(documentElement, .SubtreeIncludingNode)
    return serializer.finish()
}
