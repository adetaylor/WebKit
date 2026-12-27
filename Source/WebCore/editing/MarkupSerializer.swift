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
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.MarkupSerializationReads
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.NodeName
internal import WebCore_Private.Core.markup
internal import wtf.Core.Stopwatch
internal import wtf.Core.text.AtomString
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

// The serializer of the plain markup: the escaper, the tags and attributes, the namespaces of the XML syntax, URL
// replacement and the tree walk.

// MARK: Output

@inline(always)
private func appendByte(_ out: inout WTF.StringBuilder, _ byte: UInt8) {
    var character = WTF.Latin1Character()
    character.value = byte
    out.append(character)
}

@inline(always)
private func appendLiteral<let N: Int>(_ out: inout WTF.StringBuilder, _ bytes: InlineArray<N, UInt8>) {
    // A literal of up to three bytes is appended as its bytes, which StringBuilder appends inline; a longer one is one
    // call that appends the whole run. The size is a constant of each call, so the branch is gone once it is inlined.
    if N <= 3 {
        var index = 0
        while index < N {
            appendByte(&out, bytes[index])
            index += 1
        }
    } else {
        WebCore.cssomAppendLatin1(&out, bytes.span)
    }
}

// The ASCII helpers below are shared with StyledMarkup.swift.
func appendASCII(_ out: inout WTF.StringBuilder, _ text: Swift.String) {
    // A run of up to three bytes is appended as its bytes, which StringBuilder appends inline; a longer one is one call.
    let utf8 = text.utf8
    if utf8.count <= 3 {
        for byte in utf8 {
            appendByte(&out, byte)
        }
    } else {
        WebCore.cssomAppendLatin1(&out, text.utf8Span.span)
    }
}

func markupASCIIString(_ text: Swift.String) -> WTF.String {
    var builder = WTF.StringBuilder()
    appendASCII(&builder, text)
    return WebCore.cssomStringOf(&builder)
}

func asciiAtom(_ text: Swift.String) -> WTF.AtomString {
    WTF.AtomString(markupASCIIString(text))
}

private func decimalString(_ value: UInt64) -> WTF.String {
    var builder = WTF.StringBuilder()
    appendASCII(&builder, Swift.String(value))
    return WebCore.cssomStringOf(&builder)
}

private func joinedString(_ prefix: WTF.AtomString, _ local: WTF.AtomString) -> WTF.String {
    var builder = WTF.StringBuilder()
    builder.append(prefix)
    appendByte(&builder, UInt8(ascii: ":"))
    builder.append(local)
    return WebCore.cssomStringOf(&builder)
}

// MARK: Comparisons

@inline(always)
private func isXMLNamespace(_ namespaceURI: WTF.AtomString) -> Bool {
    namespaceURI.length() == 36 && equalsASCII(namespaceURI, "http://www.w3.org/XML/1998/namespace")
}

@inline(always)
private func isXLinkNamespace(_ namespaceURI: WTF.AtomString) -> Bool {
    namespaceURI.length() == 28 && equalsASCII(namespaceURI, "http://www.w3.org/1999/xlink")
}

// MARK: Element names

// https://html.spec.whatwg.org/#void-elements and https://html.spec.whatwg.org/#serializes-as-void
private func elementCannotHaveEndTag(_ node: borrowing WebCore.Node) -> Bool {
    switch WebCore.markupElementName(node) {
    case .HTML_area, .HTML_base, .HTML_br, .HTML_col, .HTML_embed, .HTML_hr, .HTML_img, .HTML_input, .HTML_link,
        .HTML_meta, .HTML_source, .HTML_track, .HTML_wbr, .HTML_basefont, .HTML_bgsound, .HTML_frame, .HTML_keygen,
        .HTML_param:
        return true
    default:
        return false
    }
}

// Rules of self-closure
// 1. No elements in HTML documents use the self-closing syntax.
// 2. Elements w/ children never self-close because they use a separate end tag.
// 3. HTML elements which do not have a "forbidden" end tag will close with a separate end tag.
// 4. Other elements self-close.
private func shouldSelfClose(_ element: borrowing WebCore.Node, _ syntax: WebCore.SerializationSyntax) -> Bool {
    if syntax != .XML {
        return false
    }
    if element.hasChildNodes() {
        return false
    }
    if element.isHTMLElement() && !elementCannotHaveEndTag(element) {
        return false
    }
    return true
}

private func isHeadElement(_ element: borrowing WebCore.Node) -> Bool {
    WebCore.markupElementName(element) == .HTML_head
}

// MARK: Entities

enum EntityMask {
    static var cdata: UInt8 { 0 }
    static var pcdata: UInt8 { 1 | 2 | 4 }
    static var htmlPCDATA: UInt8 { 1 | 2 | 4 | 16 }
    static var attributeValue: UInt8 { 1 | 2 | 4 | 8 | 32 | 64 | 128 }
    static var htmlAttributeValue: UInt8 { 1 | 2 | 4 | 8 | 16 }
}

// The bit of the entity that replaces the character, or zero when none does. Amp 1, Lt 2, Gt 4, Quot 8, Nbsp 16, Tab 32,
// LineFeed 64, CarriageReturn 128.
@inline(always)
private func entityBit(_ character: UInt16) -> UInt8 {
    if character > 0x3E {
        return character == 0xA0 ? 16 : 0
    }
    switch character {
    case 0x26: return 1
    case 0x3C: return 2
    case 0x3E: return 4
    case 0x22: return 8
    case 0x09: return 32
    case 0x0A: return 64
    case 0x0D: return 128
    default: return 0
    }
}

private func appendEntity(_ out: inout WTF.StringBuilder, _ bit: UInt8) {
    switch bit {
    case 1: appendLiteral(&out, [0x26, 0x61, 0x6D, 0x70, 0x3B])
    case 2: appendLiteral(&out, [0x26, 0x6C, 0x74, 0x3B])
    case 4: appendLiteral(&out, [0x26, 0x67, 0x74, 0x3B])
    case 8: appendLiteral(&out, [0x26, 0x71, 0x75, 0x6F, 0x74, 0x3B])
    case 16: appendLiteral(&out, [0x26, 0x6E, 0x62, 0x73, 0x70, 0x3B])
    case 32: appendLiteral(&out, [0x26, 0x23, 0x39, 0x3B])
    case 64: appendLiteral(&out, [0x26, 0x23, 0x31, 0x30, 0x3B])
    default: appendLiteral(&out, [0x26, 0x23, 0x31, 0x33, 0x3B])
    }
}

/// Appends the characters of `source`, given as `characters`, with each one that the mask names replaced by its entity.
@inline(always)
private func appendReplacingEntities<Unit: BitwiseCopyable>(
    _ out: inout WTF.StringBuilder,
    _ source: WTF.String,
    _ characters: Span<Unit>,
    _ mask: UInt8,
    _ unit: (Unit) -> UInt16
) {
    let length = characters.count
    var positionAfterLastEntity = 0
    var index = 0
    while index < length {
        let bit = entityBit(unit(characters[index]))
        if bit & mask != 0 {
            out.appendSubstring(source, UInt32(positionAfterLastEntity), UInt32(index - positionAfterLastEntity))
            appendEntity(&out, bit)
            positionAfterLastEntity = index + 1
        }
        index += 1
    }
    if positionAfterLastEntity == 0 {
        out.append(source)
    } else {
        out.appendSubstring(source, UInt32(positionAfterLastEntity), UInt32(length - positionAfterLastEntity))
    }
}

func appendCharactersReplacingEntities(_ out: inout WTF.StringBuilder, _ source: WTF.String, _ mask: UInt8) {
    if source.length() == 0 {
        return
    }
    if source.is8Bit() {
        appendReplacingEntities(&out, source, source.span8(), mask) { UInt16($0.value) }
    } else {
        appendReplacingEntities(&out, source, source.checkedSpan16(), mask) { $0 }
    }
}

/// The text escaped as the content of an HTML element, for the input event data of TypingCommand.
@cxx
@implementation
func markupEscapedHTMLText(_ text: WTF.String) -> WTF.String {
    var out = WTF.StringBuilder()
    appendCharactersReplacingEntities(&out, text, EntityMask.htmlPCDATA)
    return WebCore.cssomStringOf(&out)
}

/// An anchor to `url` (as it is, not escaped) titled `title`, whose text is escaped as PCDATA.
func anchorMarkup(_ url: WTF.String, _ title: WTF.String) -> WTF.String {
    var out = WTF.StringBuilder()
    appendASCII(&out, "<a href=\"")
    out.append(url)
    appendASCII(&out, "\">")
    appendCharactersReplacingEntities(&out, title, EntityMask.pcdata)
    appendASCII(&out, "</a>")
    return WebCore.cssomStringOf(&out)
}

// MARK: Namespaces

private struct MarkupNamespaceEntry {
    var key: WTF.AtomString
    var value: WTF.AtomString
}

/// The namespace declarations in scope at the node being appended: prefix to namespace URI, and namespace URI to prefix.
///
/// It keeps one array of entries and, for each element on the walk's path, where its own entries start, so no element
/// copies the whole map. A lookup runs from the newest entry back, so an entry of a nearer element hides an
/// older one with the same key. The empty key is the default namespace, and a null key is the empty key.
struct MarkupNamespaces {
    private var entries: [MarkupNamespaceEntry] = []
    // Where each pushed element's entries start. The outermost frame starts at 0 and is not stored, so that a
    // serialization that pushes none (the styled one) allocates nothing.
    private var frames: [Int] = []

    @inline(always)
    private static func sameKey(_ a: WTF.AtomString, _ b: WTF.AtomString) -> Bool {
        (a.isEmpty() && b.isEmpty()) || a == b
    }

    @inline(always)
    private var currentFrameStart: Int {
        frames.last ?? 0
    }

    mutating func addXMLNamespace(_ xml: WTF.AtomString, _ xmlNamespaceURI: WTF.AtomString) {
        entries.append(MarkupNamespaceEntry(key: xml, value: xmlNamespaceURI))
        entries.append(MarkupNamespaceEntry(key: xmlNamespaceURI, value: xml))
    }

    @inline(always)
    mutating func pushFrame() {
        frames.append(entries.count)
    }

    @inline(always)
    mutating func popFrame() {
        let start = frames.removeLast()
        entries.removeLast(entries.count - start)
    }

    @inline(always)
    mutating func replaceFrame() {
        entries.removeLast(entries.count - currentFrameStart)
    }

    /// The value for `key`, or a null atom.
    func get(_ key: WTF.AtomString) -> WTF.AtomString {
        var index = entries.count
        while index > 0 {
            index -= 1
            if Self.sameKey(entries[index].key, key) {
                return entries[index].value
            }
        }
        return WTF.AtomString()
    }

    mutating func set(_ key: WTF.AtomString, _ value: WTF.AtomString) {
        let start = currentFrameStart
        var index = entries.count
        while index > start {
            index -= 1
            if Self.sameKey(entries[index].key, key) {
                entries[index].value = value
                return
            }
        }
        entries.append(MarkupNamespaceEntry(key: key, value: value))
    }
}

/// An element whose start tag was written with a prefix the namespaces gave it, and the name it was written with.
struct ResolvedElementName {
    let element: WebCore.Node
    let name: WTF.String
}

// MARK: Tags and attributes

extension MarkupCore {
    // https://html.spec.whatwg.org/#serialising-html-fragments
    private func shouldAppendCustomElementRegistryAttribute(_ element: borrowing WebCore.Node) -> Bool {
        if !element.isHTMLElement() {
            return false
        }
        if WebCore.markupElementHasGlobalCustomElementRegistry(element) {
            return false
        }
        if WebCore.markupElementRegistryIsParentScopeRegistry(element) {
            return false
        }
        return !WebCore.markupElementHasCustomElementRegistryAttribute(element)
    }

    private func shouldAddNamespaceElement(_ element: borrowing WebCore.Node, _ prefix: WTF.AtomString) -> Bool {
        // Don't add namespace attribute if it is already defined for this elem.
        if prefix.isEmpty() {
            return !WebCore.markupElementHasAttribute(element, xmlnsAtom)
        }
        var builder = WTF.StringBuilder()
        appendASCII(&builder, "xmlns:")
        builder.append(prefix)
        return !WebCore.markupElementHasAttribute(element, WTF.AtomString(WebCore.cssomStringOf(&builder)))
    }

    private mutating func shouldAddNamespaceAttribute(
        _ localName: WTF.AtomString,
        _ prefix: WTF.AtomString,
        _ namespaceURI: WTF.AtomString,
        _ value: WTF.String,
        _ namespaces: inout MarkupNamespaces
    ) -> Bool {
        // Don't add namespace attributes twice
        // HTML Parser will create xmlns attributes without namespace for HTML elements, allow those as well.
        if equalsASCII(localName, "xmlns") && (namespaceURI.isEmpty() || isXMLNSNamespace(namespaceURI)) {
            namespaces.set(WTF.AtomString(), WTF.AtomString(value))
            return false
        }

        if equalsASCII(prefix, "xmlns") && isXMLNSNamespace(namespaceURI) {
            namespaces.set(localName, WTF.AtomString(value))
            namespaces.set(WTF.AtomString(value), localName)
            return false
        }

        return true
    }

    private mutating func appendNamespace(
        _ out: inout WTF.StringBuilder,
        _ prefix: WTF.AtomString,
        _ namespaceURI: WTF.AtomString,
        _ namespaces: inout MarkupNamespaces,
        _ allowEmptyDefaultNS: Bool
    ) {
        if namespaceURI.isEmpty() {
            // https://html.spec.whatwg.org/multipage/xhtml.html#xml-fragment-serialisation-algorithm
            if allowEmptyDefaultNS {
                let currentDefaultNamespace = namespaces.get(WTF.AtomString())
                if !currentDefaultNamespace.isNull() && !currentDefaultNamespace.isEmpty() {
                    appendASCII(&out, " xmlns=\"\"")
                }
            }
            return
        }

        let existing = namespaces.get(prefix)
        if !existing.isNull() && existing == namespaceURI {
            return
        }
        namespaces.set(prefix, namespaceURI)

        // Add namespace to prefix pair so we can do constraint checking later.
        if inXMLFragmentSerialization && !prefix.isEmpty() {
            namespaces.set(namespaceURI, prefix)
        }

        // Make sure xml prefix and namespace are always known to uphold the constraints listed at http://www.w3.org/TR/xml-names11/#xmlReserved.
        if isXMLNamespace(namespaceURI) {
            return
        }

        appendLiteral(&out, [0x20, 0x78, 0x6D, 0x6C, 0x6E, 0x73])
        if !prefix.isEmpty() {
            appendByte(&out, UInt8(ascii: ":"))
            out.append(prefix)
        }
        appendLiteral(&out, [0x3D, 0x22])
        appendAttributeValue(&out, atomStringValue(namespaceURI))
        appendByte(&out, UInt8(ascii: "\""))
    }

    mutating func appendAttributeValue(_ out: inout WTF.StringBuilder, _ value: WTF.String) {
        appendCharactersReplacingEntities(
            &out,
            value,
            syntax == .XML ? EntityMask.attributeValue : EntityMask.htmlAttributeValue
        )
    }

    mutating func appendOpenTag(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        appendByte(&out, UInt8(ascii: "<"))
        let prefix = WebCore.markupElementPrefix(element)
        let localName = WebCore.markupElementLocalName(element)
        if !inXMLFragmentSerialization {
            if prefix.isNull() {
                out.append(localName)
            } else {
                out.append(joinedString(prefix, localName))
            }
            return
        }
        let namespaceURI = WebCore.markupElementNamespaceURI(element)
        if usesNamespaces && prefix.isEmpty() {
            // According to http://www.w3.org/TR/DOM-Level-3-Core/namespaces-algorithms.html#normalizeDocumentAlgo we now should create
            // a default namespace declaration to make this namespace well-formed. However, http://www.w3.org/TR/xml-names11/#xmlReserved states
            // "The prefix xml MUST NOT be declared as the default namespace.", so use the xml prefix explicitly.
            if isXMLNamespace(namespaceURI) {
                let qualifiedName = joinedString(xmlAtom, localName)
                out.append(qualifiedName)
                resolvedNames.append(ResolvedElementName(element: copy element, name: qualifiedName))
                return
            } else if !namespaceURI.isEmpty() && !WebCore.markupElementHasAttribute(element, xmlnsAtom) {
                // If the element doesn't carry its own default namespace declaration,
                // look for an existing prefix mapped to this namespace URI in an ancestor
                // and use it instead of emitting a new default namespace declaration.
                let inheritedDefaultNS = namespaces.get(WTF.AtomString())
                if inheritedDefaultNS.isNull() || !(inheritedDefaultNS == namespaceURI) {
                    let existingPrefix = namespaces.get(namespaceURI)
                    if !existingPrefix.isEmpty() {
                        let qualifiedName = joinedString(existingPrefix, localName)
                        out.append(qualifiedName)
                        resolvedNames.append(ResolvedElementName(element: copy element, name: qualifiedName))
                        return
                    }
                }
            }
        }
        if prefix.isNull() {
            out.append(localName)
        } else {
            out.append(joinedString(prefix, localName))
        }
        if usesNamespaces && shouldAddNamespaceElement(element, prefix) {
            appendNamespace(&out, prefix, namespaceURI, &namespaces, true)
        }
    }

    func appendCloseTag(_ out: inout WTF.StringBuilder, _ element: borrowing WebCore.Node) {
        if shouldSelfClose(element, syntax) {
            if element.isHTMLElement() {
                appendLiteral(&out, [0x20, 0x2F, 0x3E]) // " />": the space is for XHTML 1.0 <-> HTML compatibility.
            } else {
                appendLiteral(&out, [0x2F, 0x3E])
            }
            return
        }
        appendByte(&out, UInt8(ascii: ">"))
    }

    private mutating func generateUniquePrefix(_ namespaces: MarkupNamespaces) -> WTF.AtomString {
        // http://www.w3.org/TR/DOM-Level-3-Core/namespaces-algorithms.html#normalizeDocumentAlgo
        // Find a prefix following the pattern "NS" + index (starting at 1) and make sure this
        // prefix is not declared in the current scope.
        var name = WTF.AtomString()
        repeat {
            prefixLevel += 1
            name = asciiAtom("ns" + Swift.String(prefixLevel))
        } while !namespaces.get(name).isNull()
        return name
    }

    // https://w3c.github.io/DOM-Parsing/#dfn-xml-serialization-of-the-attributes
    private mutating func xmlAttributePrefix(
        _ localName: WTF.AtomString,
        _ prefix: WTF.AtomString,
        _ namespaceURI: WTF.AtomString,
        _ namespaces: MarkupNamespaces
    ) -> WTF.AtomString {
        if namespaceURI.isEmpty() {
            return prefix
        }
        if isXMLNamespace(namespaceURI) {
            // Always use xml as prefix if the namespace is the XML namespace.
            return xmlAtom
        }
        if !usesNamespaces {
            return prefix
        }
        let foundNS = prefix.isNull() ? WTF.AtomString() : namespaces.get(prefix)
        let prefixIsAlreadyMappedToOtherNS = !foundNS.isNull() && !(foundNS == namespaceURI)
        if prefix.isEmpty() || foundNS.isNull() || prefixIsAlreadyMappedToOtherNS {
            let mappedPrefix = namespaces.get(namespaceURI)
            if !mappedPrefix.isNull() {
                return mappedPrefix
            }
            let shouldBeDeclaredUsingAppendNamespace = !prefix.isEmpty() && foundNS.isNull()
            if !shouldBeDeclaredUsingAppendNamespace && !equalsASCII(localName, "xmlns") {
                return generateUniquePrefix(namespaces)
            }
        }
        return prefix
    }

    /// Whether the value of the attribute is a URL that was replaced by the caller's replacement URLs.
    @discardableResult
    mutating func appendAttribute(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        localName: WTF.AtomString,
        prefix: WTF.AtomString,
        namespaceURI: WTF.AtomString,
        value: WTF.String,
        isURLAttribute: Bool,
        _ namespaces: inout MarkupNamespaces
    ) -> Bool {
        let isSerializingHTML = !inXMLFragmentSerialization

        var effectivePrefix = prefix

        // Per https://w3c.github.io/DOM-Parsing/#dfn-xml-serialization-of-the-attributes the xmlns attribute is serialized first
        if !isSerializingHTML {
            effectivePrefix = xmlAttributePrefix(localName, prefix, namespaceURI, namespaces)
            if usesNamespaces && shouldAddNamespaceAttribute(localName, prefix, namespaceURI, value, &namespaces) {
                appendNamespace(&out, effectivePrefix, namespaceURI, &namespaces, false)
            }
        }

        appendByte(&out, UInt8(ascii: " "))

        if isSerializingHTML {
            // https://html.spec.whatwg.org/#attribute's-serialised-name
            if namespaceURI.isEmpty() {
                out.append(localName)
            } else if isXMLNamespace(namespaceURI) {
                appendLiteral(&out, [0x78, 0x6D, 0x6C, 0x3A])
                out.append(localName)
            } else if isXMLNSNamespace(namespaceURI) {
                if equalsASCII(localName, "xmlns") {
                    out.append(localName)
                } else {
                    appendLiteral(&out, [0x78, 0x6D, 0x6C, 0x6E, 0x73, 0x3A])
                    out.append(localName)
                }
            } else if isXLinkNamespace(namespaceURI) {
                appendLiteral(&out, [0x78, 0x6C, 0x69, 0x6E, 0x6B, 0x3A])
                out.append(localName)
            } else if prefix.isNull() {
                out.append(localName)
            } else {
                out.append(joinedString(prefix, localName))
            }
        } else if effectivePrefix.isNull() {
            out.append(localName)
        } else {
            out.append(joinedString(effectivePrefix, localName))
        }

        appendLiteral(&out, [0x3D, 0x22])
        var isURLAttributeValueReplaced = false
        if isURLAttribute {
            // FIXME: This does not fully match other browsers. Firefox percent-escapes
            // non-ASCII characters for innerHTML.
            let (resolvedURL, isCreatedByURLReplacement) = resolveURLIfNeeded(element, value)
            appendAttributeValue(&out, resolvedURL)
            isURLAttributeValueReplaced = isCreatedByURLReplacement
        } else {
            appendAttributeValue(&out, value)
        }
        appendByte(&out, UInt8(ascii: "\""))

        return isURLAttributeValueReplaced
    }

    /// Appends an attribute that has no prefix and no namespace to an element's start tag.
    ///
    /// It writes `localName="value"`: escaped for the syntax, with the namespace
    /// bookkeeping. A value of a URL attribute is resolved.
    mutating func appendAttribute(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        localName: Swift.String,
        value: WTF.String,
        isURLAttribute: Bool,
        _ namespaces: inout MarkupNamespaces
    ) {
        appendAttribute(
            &out,
            element,
            localName: asciiAtom(localName),
            prefix: WTF.AtomString(),
            namespaceURI: WTF.AtomString(),
            value: value,
            isURLAttribute: isURLAttribute,
            &namespaces
        )
    }

    /// Appends `text` as it is, with no escaping.
    ///
    /// A literal is a String, not a StaticString, which copies into a new String when its description is 16 bytes or
    /// longer.
    mutating func appendRaw(_ out: inout WTF.StringBuilder, _ text: Swift.String) {
        appendASCII(&out, text)
    }

    /// Appends `text` as it is, with no escaping.
    mutating func appendRaw(_ out: inout WTF.StringBuilder, _ text: WTF.String) {
        out.append(text)
    }

    private func replacementURL(forFrame identifier: UInt64) -> WTF.String {
        input.replacementURLString(decimalString(identifier))
    }

    private func resolveURLIfNeeded(_ element: borrowing WebCore.Node, _ urlString: WTF.String) -> (WTF.String, Bool) {
        if replacesURLs {
            let sheetReplacementURL = WebCore.markupLinkSheetReplacementURL(element, input)
            if !sheetReplacementURL.isEmpty() {
                return (sheetReplacementURL, true)
            }

            if syntax != .XML {
                let frame = WebCore.markupContentFrame(element)
                if frame.hasFrame {
                    let frameReplacementURL = replacementURL(forFrame: frame.identifier)
                    if !frameReplacementURL.isEmpty() {
                        return (frameReplacementURL, true)
                    }
                }
            }

            let resolvedURLString = WebCore.markupResolvedURLString(element, urlString, .YesExcludingURLsForPrivacy)
            let replacementURLString = input.replacementURLString(resolvedURLString)
            if !replacementURLString.isEmpty() {
                return (replacementURLString, true)
            }
        }

        return (WebCore.markupResolvedURLString(element, urlString, resolveURLs), false)
    }

    // An attribute of the element, read once and appended.
    mutating func appendAttribute(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        index: UInt32,
        _ namespaces: inout MarkupNamespaces
    ) {
        let namespaceURI = WebCore.markupAttributeNamespaceURI(element, index)
        let localName = WebCore.markupAttributeLocalName(element, index)
        let isURLAttribute = (replacesURLs || resolveURLs != .No) && WebCore.markupIsURLAttribute(element, index)
        if syntax != .XML && namespaceURI.isEmpty() {
            appendByte(&out, UInt8(ascii: " "))
            out.append(localName)
            appendLiteral(&out, [0x3D, 0x22])
            let value = WebCore.markupAttributeValue(element, index)
            if isURLAttribute {
                appendAttributeValue(&out, resolveURLIfNeeded(element, value).0)
            } else {
                appendAttributeValue(&out, value)
            }
            appendByte(&out, UInt8(ascii: "\""))
            return
        }
        appendAttribute(
            &out,
            element,
            localName: localName,
            prefix: WebCore.markupAttributePrefix(element, index),
            namespaceURI: namespaceURI,
            value: WebCore.markupAttributeValue(element, index),
            isURLAttribute: isURLAttribute,
            &namespaces
        )
    }

    private mutating func appendStartTagWithURLReplacement(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        var hasURLAttribute = false
        var isURLReplaced = false
        var attributesToAppendIfURLNotReplaced: [UInt32] = []

        let count = WebCore.markupAttributeCount(element)
        var index: UInt32 = 0
        while index < count {
            let localName = WebCore.markupAttributeLocalName(element, index)
            let prefix = WebCore.markupAttributePrefix(element, index)
            let namespaceURI = WebCore.markupAttributeNamespaceURI(element, index)
            if prefix.isNull() && namespaceURI.isNull()
                && (equalsASCII(localName, "crossorigin") || equalsASCII(localName, "integrity"))
            {
                attributesToAppendIfURLNotReplaced.append(index)
                index += 1
                continue
            }

            if !hasURLAttribute
                && (WebCore.markupIsURLAttribute(element, index) || WebCore.markupIsHTMLContentAttribute(element, index))
            {
                hasURLAttribute = true
            }

            // replaceAttributeIfNecessary
            var updatedLocalName = localName
            var updatedPrefix = prefix
            var updatedNamespaceURI = namespaceURI
            var updatedValue: WTF.String
            var isURLAttribute = WebCore.markupIsURLAttribute(element, index)
            if WebCore.markupIsHTMLContentAttribute(element, index) {
                updatedValue = WebCore.markupAttributeValue(element, index)
                if syntax != .XML && WebCore.markupContentFrameIsAboutSrcDoc(element) {
                    let frameReplacementURL = replacementURL(forFrame: WebCore.markupContentFrame(element).identifier)
                    if !frameReplacementURL.isEmpty() {
                        updatedLocalName = asciiAtom("src")
                        updatedPrefix = WTF.AtomString()
                        updatedNamespaceURI = WTF.AtomString()
                        updatedValue = frameReplacementURL
                        isURLAttribute = true
                    }
                }
            } else {
                updatedValue = WebCore.markupReplacedAttributeValue(element, index, input)
            }

            if appendAttribute(
                &out,
                element,
                localName: updatedLocalName,
                prefix: updatedPrefix,
                namespaceURI: updatedNamespaceURI,
                value: updatedValue,
                isURLAttribute: isURLAttribute,
                &namespaces
            ) {
                isURLReplaced = true
            }
            index += 1
        }

        if !hasURLAttribute && appendURLAttributeForReplacementIfNecessary(&out, element, &namespaces) {
            isURLReplaced = true
        }

        if isURLReplaced {
            return
        }

        for deferred in attributesToAppendIfURLNotReplaced {
            appendAttribute(
                &out,
                element,
                localName: WebCore.markupAttributeLocalName(element, deferred),
                prefix: WebCore.markupAttributePrefix(element, deferred),
                namespaceURI: WebCore.markupAttributeNamespaceURI(element, deferred),
                value: WebCore.markupAttributeValue(element, deferred),
                isURLAttribute: WebCore.markupIsURLAttribute(element, deferred),
                &namespaces
            )
        }
    }

    private mutating func appendURLAttributeForReplacementIfNecessary(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) -> Bool {
        if syntax == .XML {
            return false
        }

        let frame = WebCore.markupContentFrame(element)
        if !frame.hasFrame {
            return false
        }

        let frameReplacementURL = replacementURL(forFrame: frame.identifier)
        if frameReplacementURL.isEmpty() {
            return false
        }

        appendAttribute(
            &out,
            element,
            localName: asciiAtom("src"),
            prefix: WTF.AtomString(),
            namespaceURI: WTF.AtomString(),
            value: frameReplacementURL,
            isURLAttribute: true,
            &namespaces
        )
        return true
    }

    /// The default start tag: the open tag, the attributes, what the policy adds to them and the close tag.
    mutating func appendStartTag<P: MarkupPolicy & ~Copyable>(
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces,
        policy: inout P
    ) {
        appendOpenTag(&out, element, &namespaces)

        if shouldAppendCustomElementRegistryAttribute(element) {
            appendASCII(&out, " customelementregistry=\"\"")
        }

        if replacesURLs {
            // This function might change ordering of attributes in markup, so it should only be used for URL replacement case.
            appendStartTagWithURLReplacement(&out, element, &namespaces)
        } else {
            let count = WebCore.markupAttributeCount(element)
            var index: UInt32 = 0
            while index < count {
                appendAttribute(&out, element, index: index, &namespaces)
                index += 1
            }
        }

        // The policy may add its own attributes.
        policy.appendCustomAttributes(&self, &out, element, &namespaces)

        appendCloseTag(&out, element)
    }

    mutating func appendEndTag(_ out: inout WTF.StringBuilder, _ element: borrowing WebCore.Node) {
        // Only the XML syntax records resolved names, so the HTML syntax reads nothing here. The name is a String and a
        // flag, not an Optional<String>, whose destruction goes through outlined code that calls into the runtime.
        var hasResolvedName = false
        var resolvedQualifiedName = WTF.String()
        if !resolvedNames.isEmpty && resolvedNames[resolvedNames.count - 1].element.isSameNode(copy element) {
            resolvedQualifiedName = resolvedNames.removeLast().name
            hasResolvedName = true
        }

        if shouldSelfClose(element, syntax)
            || (!voidEndTagsAreSkipped && !element.hasChildNodes() && elementCannotHaveEndTag(element))
        {
            return
        }

        appendLiteral(&out, [0x3C, 0x2F])
        if hasResolvedName {
            out.append(resolvedQualifiedName)
        } else {
            let prefix = WebCore.markupElementPrefix(element)
            if prefix.isNull() {
                out.append(WebCore.markupElementLocalName(element))
            } else {
                out.append(joinedString(prefix, WebCore.markupElementLocalName(element)))
            }
        }
        appendByte(&out, UInt8(ascii: ">"))
    }

    // MARK: Text and the other nodes

    func entityMaskForText(_ text: borrowing WebCore.Node) -> UInt8 {
        if inXMLFragmentSerialization {
            return EntityMask.pcdata
        }

        switch WebCore.markupParentElementName(text) {
        case .HTML_noscript:
            return WebCore.markupScriptsEnabled(text) ? EntityMask.cdata : EntityMask.htmlPCDATA
        case .HTML_iframe, .HTML_noembed, .HTML_noframes, .HTML_plaintext, .HTML_script, .HTML_style, .HTML_xmp:
            return EntityMask.cdata
        default:
            return EntityMask.htmlPCDATA
        }
    }

    mutating func appendText(_ out: inout WTF.StringBuilder, _ text: borrowing WebCore.Node) {
        appendCharactersReplacingEntities(&out, WebCore.markupCharacterData(text), entityMaskForText(text))
    }

    private func appendXMLDeclaration(_ out: inout WTF.StringBuilder, _ document: borrowing WebCore.Node) {
        let document = document.document()
        if !document.hasXMLDeclaration() {
            return
        }

        let encoding = document.xmlEncoding()
        let isStandaloneSpecified = document.xmlStandaloneStatus() != .Unspecified

        appendASCII(&out, "<?xml version=\"")
        out.append(document.xmlVersion())
        if !encoding.isEmpty() {
            appendASCII(&out, "\" encoding=\"")
            out.append(encoding)
        }
        if isStandaloneSpecified {
            appendASCII(&out, document.xmlStandalone() ? "\" standalone=\"yes" : "\" standalone=\"no")
        }
        appendASCII(&out, "\"?>")
    }

    private func appendDocumentType(_ out: inout WTF.StringBuilder, _ documentType: borrowing WebCore.Node) {
        let name = WebCore.markupDocumentTypeName(documentType)
        if name.isEmpty() {
            return
        }

        let publicId = WebCore.markupDocumentTypePublicId(documentType)
        let systemId = WebCore.markupDocumentTypeSystemId(documentType)
        appendASCII(&out, "<!DOCTYPE ")
        out.append(name)
        if !publicId.isEmpty() {
            appendASCII(&out, " PUBLIC \"")
            out.append(publicId)
            appendByte(&out, UInt8(ascii: "\""))
        }
        if !systemId.isEmpty() {
            appendASCII(&out, publicId.isEmpty() ? " SYSTEM \"" : " \"")
            out.append(systemId)
            appendASCII(&out, "\">")
        } else {
            appendByte(&out, UInt8(ascii: ">"))
        }
    }

    /// Appends a node that is not an element, one of the hooks' `text` included.
    mutating func appendNonElementNode<P: MarkupPolicy & ~Copyable>(
        _ out: inout WTF.StringBuilder,
        _ node: borrowing WebCore.Node,
        _ type: WebCore.NodeType,
        policy: inout P
    ) {
        switch type {
        case .Text:
            policy.appendText(&self, &out, node)
        case .Comment:
            // FIXME: Comment content is not escaped, but that may be OK because XMLSerializer (and possibly other callers) should raise an exception if it includes "-->".
            appendLiteral(&out, [0x3C, 0x21, 0x2D, 0x2D])
            out.append(WebCore.markupCharacterData(node))
            appendLiteral(&out, [0x2D, 0x2D, 0x3E])
        case .Document:
            appendXMLDeclaration(&out, node)
        case .DocumentFragment:
            break
        case .DocumentType:
            appendDocumentType(&out, node)
        case .ProcessingInstruction:
            // FIXME: PI data is not escaped, but XMLSerializer (and possibly other callers) this should raise an exception if it includes "?>".
            appendLiteral(&out, [0x3C, 0x3F])
            out.append(WebCore.markupProcessingInstructionTarget(node))
            appendByte(&out, UInt8(ascii: " "))
            out.append(WebCore.markupCharacterData(node))
            appendLiteral(&out, [0x3F, 0x3E])
        case .Element:
            preconditionFailure("an element is appended by its start tag")
        case .CDATASection:
            if inXMLFragmentSerialization {
                // FIXME: CDATA content is not escaped, but XMLSerializer (and possibly other callers) should raise an exception if it includes "]]>".
                appendASCII(&out, "<![CDATA[")
                out.append(WebCore.markupCharacterData(node))
                appendLiteral(&out, [0x5D, 0x5D, 0x3E])
            } else {
                policy.appendText(&self, &out, node)
            }
        case .Attribute:
            appendAttributeValue(&out, WebCore.markupAttrValue(node))
        @unknown default:
            break
        }
    }
}

// MARK: Exclusion rules

private func isElementExcludedByRule(
    _ input: borrowing WebCore.MarkupSerializationInput,
    _ rule: UInt32,
    _ element: borrowing WebCore.Node
) -> Bool {
    let elementLocalName = input.exclusionRuleElementLocalName(rule)
    if !elementLocalName.isNull()
        && !WTF.equalIgnoringASCIICase(elementLocalName, WebCore.markupElementLocalName(element))
    {
        return false
    }

    let ruleAttributeCount = input.exclusionRuleAttributeCount(rule)
    var matchedAttributes: UInt32 = 0
    let attributeCount = WebCore.markupAttributeCount(element)
    if attributeCount > 0 {
        var ruleAttribute: UInt32 = 0
        while ruleAttribute < ruleAttributeCount {
            let attributeLocalName = input.exclusionRuleAttributeName(rule, ruleAttribute)
            let attributeValue = input.exclusionRuleAttributeValue(rule, ruleAttribute)
            ruleAttribute += 1
            if attributeLocalName.isNull() {
                matchedAttributes += 1
                continue
            }

            // FIXME: We might optimize this by using a HashMap when there are too many attributes.
            var index: UInt32 = 0
            while index < attributeCount {
                defer { index += 1 }
                if !WTF.equalIgnoringASCIICase(WebCore.markupAttributeLocalName(element, index), attributeLocalName) {
                    continue
                }
                if attributeValue.isNull()
                    || WTF.equalIgnoringASCIICase(WebCore.markupAttributeValue(element, index), atomStringValue(attributeValue))
                {
                    matchedAttributes += 1
                    break
                }
            }
        }
    }
    return matchedAttributes == ruleAttributeCount
}

private func shouldExcludeElement(
    _ input: borrowing WebCore.MarkupSerializationInput,
    _ element: borrowing WebCore.Node
) -> Bool {
    let count = input.exclusionRuleCount()
    var rule: UInt32 = 0
    while rule < count {
        if isElementExcludedByRule(input, rule, element) {
            return true
        }
        rule += 1
    }
    return false
}

// MARK: The walk

extension MarkupSerializer where Policy: ~Copyable {
    private func includeShadowRoot(_ shadowRoot: WebCore.ShadowRoot) -> Bool {
        let attributes = WebCore.markupShadowRootAttributes(shadowRoot)
        if attributes.mode == .UserAgent {
            return false
        }

        if core.serializeShadowRoots == .AllForInterchange {
            return true
        }

        if core.serializeShadowRoots == .Serializable && attributes.serializable {
            return true
        }

        let count = core.input.shadowRootCount()
        var index: UInt32 = 0
        while index < count {
            if let explicitShadowRoot = core.input.shadowRootAt(index).get(), explicitShadowRoot.isSameNode(shadowRoot) {
                return true
            }
            index += 1
        }

        return false
    }

    private func suitableShadowRoot(_ node: borrowing WebCore.Node, _ type: WebCore.NodeType) -> WebCore.ShadowRoot? {
        if !core.includesShadowRoots || type != .DocumentFragment || !node.isShadowRoot() {
            return nil
        }
        guard let host = WebCore.markupShadowHost(node).get(), let shadowRoot = WebCore.markupShadowRoot(host).get() else {
            return nil
        }
        return includeShadowRoot(shadowRoot) ? shadowRoot : nil
    }

    mutating func startAppendingNode(
        _ node: borrowing WebCore.Node,
        _ type: WebCore.NodeType,
        _ namespaces: inout MarkupNamespaces
    ) {
        if type == .Element {
            policy.appendStartTag(&core, &out, node, &namespaces)

            // Currently URL Replacement only happens when saving markup to disk and the file uses UTF-8 encoding.
            // To ensure the file can be loaded correctly, change the specified encoding to UTF-8.
            // FIXME: This can be dropped when file encoding matches declared encoding.
            if core.replacesURLs && isHeadElement(node) {
                appendASCII(&out, "<meta charset=\"UTF-8\"><!-- Encoding specified by WebKit -->")
            }
        } else if let shadowRoot = suitableShadowRoot(node, type) {
            let attributes = WebCore.markupShadowRootAttributes(shadowRoot)
            appendASCII(&out, attributes.mode == .Open ? "<template shadowrootmode=\"open\"" : "<template shadowrootmode=\"closed\"")
            if attributes.delegatesFocus {
                appendASCII(&out, " shadowrootdelegatesfocus=\"\"")
            }
            if attributes.serializable {
                appendASCII(&out, " shadowrootserializable=\"\"")
            }
            if attributes.manualSlotAssignment {
                appendASCII(&out, " shadowrootslotassignment=\"manual\"")
            }
            if attributes.clonable {
                appendASCII(&out, " shadowrootclonable=\"\"")
            }
            let shouldAppendRegistryAttribute: Bool
            if attributes.documentUsesNullRegistry && attributes.shadowRootUsesNullRegistry {
                shouldAppendRegistryAttribute = false
            } else {
                shouldAppendRegistryAttribute = !(attributes.documentHasGlobalRegistry && attributes.shadowRootHasGlobalRegistry)
            }
            if shouldAppendRegistryAttribute {
                appendASCII(&out, " shadowrootcustomelementregistry=\"\"")
            }
            appendByte(&out, UInt8(ascii: ">"))
        } else {
            core.appendNonElementNode(&out, node, type, policy: &policy)
        }

        if core.collectNodes {
            core.result.appendNode(node)
        }
    }

    mutating func endAppendingNode(_ node: borrowing WebCore.Node, _ type: WebCore.NodeType) {
        if type == .Element {
            policy.appendEndTag(&core, &out, node)
        } else if suitableShadowRoot(node, type) != nil {
            appendASCII(&out, "</template>")
        }
    }

    // The first node of what `current` contains: a style element's sheet takes the place of its children when the
    // caller replaces URLs, and a template's content is its children.
    private mutating func firstChild(_ current: borrowing WebCore.Node, _ type: WebCore.NodeType) -> WebCore.Node? {
        if type == .Element {
            if core.replacesURLs {
                let cssText = WebCore.markupStyleElementCSSText(current, core.input)
                if !cssText.isNull() {
                    out.append(cssText)
                    return nil
                }
            }
            if WebCore.markupIsTemplateElement(current) {
                return WebCore.markupTemplateContentFirstChild(current).get()
            }
        }
        return current.firstChild()
    }

    /// The walk of `node` (the subtree including it, or the subtrees of its children).
    mutating func serializeNodes(_ targetNode: borrowing WebCore.Node, _ root: WebCore.SerializedNodes) {
        let xml = core.syntax == .XML
        let isHTMLTargetDocument = targetNode.document().isHTMLDocument()
        let includesTarget = root == .SubtreeIncludingNode
        let allForInterchange = core.serializeShadowRoots == .AllForInterchange
        core.includesShadowRoots = core.serializeShadowRoots != .Explicit || core.input.shadowRootCount() > 0
        core.replacesURLs = core.input.replacesURLs()
        // In an HTML document the walk below asks once per element whether it is a void element and then writes no end tag
        // for it; in the XML syntax shouldSelfClose answers for the elements that have no children.
        core.voidEndTagsAreSkipped = xml || isHTMLTargetDocument
        let includesShadowRoots = core.includesShadowRoots
        let hasExclusionRules = core.input.exclusionRuleCount() > 0

        var namespaces = MarkupNamespaces()
        if xml {
            // Make sure xml prefix and namespace are always known to uphold the constraints listed at http://www.w3.org/TR/xml-names11/#xmlReserved.
            core.xmlAtom = asciiAtom("xml")
            core.xmlnsAtom = asciiAtom("xmlns")
            namespaces.addXMLNamespace(core.xmlAtom, asciiAtom("http://www.w3.org/XML/1998/namespace"))
        }

        // The walk is at the target when depth is zero.
        var depth = 0
        var current = copy targetNode
        repeat {
            let type = current.nodeType()
            var shouldSkipNode = false
            if hasExclusionRules && type == .Element && shouldExcludeElement(core.input, current) {
                shouldSkipNode = true
            }

            var shouldAppendNode = !shouldSkipNode && !(depth == 0 && !includesTarget)
            if shouldAppendNode {
                startAppendingNode(current, type, &namespaces)
            }

            let shouldEmitCloseTag = xml || !(isHTMLTargetDocument && type == .Element && elementCannotHaveEndTag(current))
            shouldSkipNode = shouldSkipNode || !shouldEmitCloseTag
            if !shouldSkipNode {
                if includesShadowRoots && type == .Element {
                    if let shadowRoot = WebCore.markupShadowRoot(current).get(), includeShadowRoot(shadowRoot) {
                        current = shadowRoot
                        depth += 1
                        if xml {
                            namespaces.pushFrame()
                        }
                        continue
                    }
                }

                if let child = firstChild(current, type) {
                    current = child
                    depth += 1
                    if xml {
                        namespaces.pushFrame()
                    }
                    continue
                }
            }

            if shouldAppendNode && shouldEmitCloseTag {
                endAppendingNode(current, type)
            }

            while depth != 0 {
                if let nextSibling = current.nextSibling() {
                    current = nextSibling
                    if xml {
                        namespaces.replaceFrame()
                    }
                    break
                }

                if includesShadowRoots && current.isShadowRoot() {
                    guard let host = WebCore.markupShadowHost(current).get() else {
                        return
                    }
                    current = host
                    depth -= 1
                    if !allForInterchange {
                        let hostType = current.nodeType()
                        if let child = firstChild(current, hostType) {
                            current = child
                            depth += 1
                            if xml {
                                namespaces.pushFrame()
                            }
                            break
                        }
                    }
                } else {
                    guard let parent = current.parentNode() else {
                        return
                    }
                    current = parent
                    depth -= 1
                }

                if xml {
                    namespaces.popFrame()
                }
                let currentType = current.nodeType()
                if currentType == .DocumentFragment && (depth != 0 || WebCore.markupTemplateContentHost(targetNode).get() == nil) {
                    if let host = WebCore.markupTemplateContentHost(current).get() {
                        current = host
                    }
                }

                shouldAppendNode = !(depth == 0 && !includesTarget)
                let endType = current.nodeType()
                // The walk went into this node, so it did not skip its end tag: the walk does not enter the children of
                // an HTML void element, and an element that is not one has an end tag.
                if shouldAppendNode {
                    endAppendingNode(current, endType)
                }
            }
        } while depth != 0
    }
}
