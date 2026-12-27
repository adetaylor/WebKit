// Copyright (C) 2004, 2008, 2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.MarkupSerializationReads
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.XMLSerializer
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

extension WebCore.XMLSerializer {
    // serializeFragment(node, SubtreeIncludingNode, nullptr, NoExcludingURLsForPrivacy, XML): the whole subtree,
    // shadow roots left out, no URL changes, XML syntax.
    @cxx
    @implementation
    static func serializeToString(_ node: WebCore.Node) -> WTF.String {
        let core = MarkupCore(
            resolveURLs: .NoExcludingURLsForPrivacy,
            syntax: .XML,
            serializeShadowRoots: .Explicit,
            input: WebCore.MarkupSerializationInput(),
            result: WebCore.MarkupSerializationResult(),
            collectNodes: false
        )
        var serializer = MarkupSerializer(core: core, policy: PlainMarkupPolicy())
        serializer.serializeNodes(node, .SubtreeIncludingNode)
        return serializer.finish().markup
    }
}
