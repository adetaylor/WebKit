// Copyright (C) 2004-2026 Apple Inc. All rights reserved.
// Copyright (C) 2008, 2009, 2010 Google Inc. All rights reserved.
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

internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XMLXPathMarkupBoundaryTypes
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

/// Computes serializeFragment's markup: that of the subtree of `node`, or of its children's subtrees, in the requested syntax.
///
/// `syntax` is the document's when the caller gave none.
@cxx
@implementation
func serializeFragmentMarkup(
    _ node: borrowing WebCore.Node,
    _ root: WebCore.SerializedNodes,
    _ collectNodes: Bool,
    _ resolveURLs: WebCore.ResolveURLs,
    _ syntax: WebCore.OptionalSerializationSyntax,
    _ serializeShadowRoots: WebCore.SerializeShadowRoots,
    _ input: WebCore.MarkupSerializationInput
) -> WebCore.MarkupSerializationResult {
    let resolvedSyntax = Optional(fromCxx: syntax) ?? (node.document().isHTMLDocument() ? .HTML : .XML)
    let core = MarkupCore(
        resolveURLs: resolveURLs,
        syntax: resolvedSyntax,
        serializeShadowRoots: serializeShadowRoots,
        input: input,
        result: WebCore.MarkupSerializationResult(),
        collectNodes: collectNodes
    )
    var serializer = MarkupSerializer(core: core, policy: PlainMarkupPolicy())
    serializer.serializeNodes(node, root)
    return serializer.finish()
}
