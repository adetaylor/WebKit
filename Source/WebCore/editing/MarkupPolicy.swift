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

internal import WebCore_Private.Core.CSSOMSwiftInterop
internal import WebCore_Private.Core.MarkupSerializationReads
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

// The seam between the one tree walk and the three serializers built on it (the plain one, the styled one and the page
// one). The walk is `MarkupSerializer<Policy>`; a policy overrides the start and end tag, the extra attributes of a
// start tag, and a text node. The Policy is a generic parameter, so a call to a hook is a direct call the optimizer can
// inline.
//
// The core state and the output are separate stored properties of the serializer, so a hook takes the core and the
// output `inout` together without overlapping access, and a policy's own state stays out of the core.

/// What every serializer has in common and a policy reads: the caller's choices and the walk's counters.
///
/// The default hooks' bodies, which a policy's own hook calls to do the plain serializer's work, are in MarkupSerializer.swift.
struct MarkupCore {
    let resolveURLs: WebCore.ResolveURLs
    let syntax: WebCore.SerializationSyntax
    let serializeShadowRoots: WebCore.SerializeShadowRoots
    let input: WebCore.MarkupSerializationInput
    var result: WebCore.MarkupSerializationResult
    let collectNodes: Bool
    var prefixLevel: Int = 0
    /// What the walk decides when it starts: the XML prefix and attribute name it needs as atoms, whether the input
    /// replaces URLs, and whether any shadow root is serialized.
    var xmlAtom = WTF.AtomString()
    var xmlnsAtom = WTF.AtomString()
    var replacesURLs = false
    var includesShadowRoots = false
    /// Whether the walk never calls the end tag of a void element.
    ///
    /// Without it the walk asks whether each element is one when it enters it, or the XML syntax self-closes it. Only
    /// `MarkupSerializer.serializeNodes` sets it.
    var voidEndTagsAreSkipped = false
    /// Whether the XML syntax resolves and declares namespaces.
    ///
    /// The styled serializer sets it false: it writes the qualified names as they are and declares nothing.
    var usesNamespaces = true
    /// The elements an XML start tag gave a prefix from the namespaces in scope, innermost last, until their end tags.
    var resolvedNames: [ResolvedElementName] = []

    var inXMLFragmentSerialization: Bool { syntax == .XML }

    /// The plain serializer appends no attributes of its own.
    mutating func appendCustomAttributes(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
    }
}

/// The per-node differences between the serializers.
///
/// `element` is a node known to be an element and `text` one known to be a text node; Swift cannot downcast a foreign
/// reference, so the hooks take the node and read it through MarkupSerializationReads.h. Every hook has the base
/// behavior by default.
protocol MarkupPolicy: ~Copyable {
    mutating func appendStartTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    )
    mutating func appendEndTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node
    )
    mutating func appendCustomAttributes(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    )
    mutating func appendText(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ text: borrowing WebCore.Node
    )
}

extension MarkupPolicy where Self: ~Copyable {
    mutating func appendStartTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        core.appendStartTag(&out, element, &namespaces, policy: &self)
    }

    mutating func appendEndTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node
    ) {
        core.appendEndTag(&out, element)
    }

    mutating func appendCustomAttributes(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        core.appendCustomAttributes(&out, element, &namespaces)
    }

    mutating func appendText(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ text: borrowing WebCore.Node
    ) {
        core.appendText(&out, text)
    }
}

/// The plain serializer, which has no hook of its own (innerHTML, outerHTML, XMLSerializer, createFragmentFromMarkup).
struct PlainMarkupPolicy: MarkupPolicy, ~Copyable {}

/// The tree walk. `out` is a Swift-owned local that no one else holds: it is passed to the hooks `inout` and is ended
/// with `cssomStringOf`, so the markup is not copied on the way out.
struct MarkupSerializer<Policy: MarkupPolicy & ~Copyable>: ~Copyable {
    var core: MarkupCore
    var policy: Policy
    var out = WTF.StringBuilder()

    init(core: consuming MarkupCore, policy: consuming Policy) {
        self.core = core
        self.policy = policy
    }

    /// The serialization's result: the output builder ended into the markup string.
    consuming func finish() -> WebCore.MarkupSerializationResult {
        var result = WebCore.MarkupSerializationResult()
        swap(&result, &core.result)
        result.markup = WebCore.cssomStringOf(&out)
        return result
    }
}
