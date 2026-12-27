/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

// Value types for the XPath, markup, XML parser and XSLT Swift boundary.
// Swift imports this header as WebCore_Private.Core.XMLXPathMarkupBoundaryTypes.
// FIXME: Remove this header when the XML, XPath and markup code that crosses it is Swift on both sides.

#include "CommonAtomStrings.h"
#include "Document.h"
#include "Element.h"
#include "ExceptionCode.h"
#include "NodeDocument.h"
#include "XMLErrors.h"
#include <cstdint>
#include <optional>
#include <wtf/Forward.h>
#include <wtf/HashFunctions.h>
#include <wtf/Ref.h>
#include <wtf/RefPtr.h>
#include <wtf/Vector.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

class Attr;
class Node;
class ShadowRoot;
struct MarkupExclusionRule;

// Swift cannot spell a C++ class template instantiation, so it names these vectors through aliases.
using MarkupNodeVector = Vector<Ref<Node>>;
using MarkupShadowRootVector = Vector<Ref<ShadowRoot>>;
using MarkupExclusionRuleVector = Vector<MarkupExclusionRule>;

// How an XPath Swift entry ended. ExceptionOr cannot cross, so the C++ forwarder turns this into one.
struct XPathBoundaryStatus {
    ExceptionCode code { ExceptionCode::SyntaxError };
    bool succeeded { true };
};

// A line and column in the XML source, which the XML parser's Swift members hand back.
struct XMLTextPosition {
    int line { 0 };
    int column { 0 };
};

// What the XML parser's Swift members read of the libxml2 parser context, which they never hold.
struct XMLParserContextView {
    int line { 0 };
    int column { 0 };
    int64_t byteOffset { 0 };
    bool wellFormed { true };
    bool hasLastError { false };
    bool stopped { false };
};

// A libxml2 SAX callback the XML parser holds back while a script runs. The libxml2 trampolines convert what they are
// given to these values, so the queue holds no libxml2 memory. Which fields a record uses depends on its kind:
//   StartElement: localName, prefix, namespaceURI, attributes, attributesValid, declaresDefaultNamespace
//   Characters, CDATABlock, Comment: text
//   ProcessingInstruction: text is the target, data the data
//   InternalSubset: text is the name, data the external ID, systemID the system ID
//   Error: text is the message, errorType, line and column (one-based)
enum class XMLPendingCallbackKind : uint8_t { StartElement, EndElement, Characters, ProcessingInstruction, CDATABlock, Comment, InternalSubset, Error };

// An attribute libxml2 reported: its name is prefix:localName, in the namespace the prefix names.
struct XMLAttributeRecord {
    AtomString localName;
    AtomString prefix;
    AtomString namespaceURI;
    AtomString value;
};

// The attributes of a start tag, checked and ready to set on the element.
struct XMLParsedAttributes {
    Vector<Attribute> attributes;
    bool usesNullCustomElementRegistry { false };
};

struct XMLPendingCallback {
    XMLPendingCallbackKind kind { XMLPendingCallbackKind::EndElement };
    AtomString localName;
    AtomString prefix;
    AtomString namespaceURI;
    // The namespace declarations then the attributes, up to the first that is not allowed; attributesValid is false then.
    XMLParsedAttributes attributes;
    bool attributesValid { true };
    bool declaresDefaultNamespace { false };
    String text;
    String data;
    String systemID;
    XMLErrors::Type errorType { XMLErrors::Type::Warning };
    int line { 0 };
    int column { 0 };
};

// Which part of an XPath name a character at or above U+0080 can be. Swift cannot call the ICU predicate that decides
// it, so this is defined in XPathResult.cpp.
// FIXME: Remove this when Swift can classify a UTF-16 code unit the way ICU does.
enum class XPathNameCharacterClass : uint8_t { NameStart, NameContinue, NotPartOfName };
XPathNameCharacterClass xpathNameCharacterClass(char16_t);

// How the XPath Swift code reads an element's attributes. Each reads the element's attribute storage at the moment
// it is called, so no reference into it outlives the call. They are defined in XPathResult.cpp.
// FIXME: Remove these when the DOM's attribute storage is reachable from Swift.
unsigned xpathAttributeCount(const Element&);
enum class XPathAttrCreation : uint8_t { IfNeeded, Never };
RefPtr<Attr> xpathAttrAt(Element&, unsigned index, XPathAttrCreation);
std::optional<String> xpathXMLLangAttribute(const Element&);

// Swift cannot downcast a foreign reference, so this answers what dynamicDowncast<Attr> does.
// FIXME: Remove this when Swift can downcast a node to an attribute.
RefPtr<Element> xpathOwnerElement(const Node&);

// Node returns these atoms by const reference, which Swift imports as unsafe, so these return them by value.
// FIXME: Remove these when Swift can read an atom returned by reference.
AtomString xpathNamespaceURI(const Node&);
AtomString xpathLocalName(const Node&);
AtomString xpathPrefix(const Node&);

// id() looks the ids up in the context node's tree scope, a type Swift cannot name.
// FIXME: Remove this when Swift can name TreeScope.
RefPtr<Element> xpathElementById(const Node& contextNode, const String& id);

// A hash of a node's identity, which Swift pairs with Node::isSameNode() to key a Set or Dictionary by node: a
// foreign reference type has no ObjectIdentifier.
// FIXME: Remove this when Swift can key a collection by a foreign reference.
inline unsigned xpathNodeHash(const Node& node) { return PtrHash<const Node*>::hash(&node); }

// Whether a node is an element that an XPath name test for name and namespaceURI selects. It is evaluated once per
// node the step visits, so it is inline: a crossing per accessor would cost more than the test.
// FIXME: Remove this when Swift can downcast a node to an element and read its names without a crossing.
inline bool xpathElementNameMatches(const Node& node, const AtomString& name, const AtomString& namespaceURI)
{
    auto* element = dynamicDowncast<Element>(node);
    if (!element)
        return false;
    if (name == starAtom())
        return namespaceURI.isEmpty() || namespaceURI == element->namespaceURI();
    if (node.document().isHTMLDocument()) {
        if (element->isHTMLElement()) {
            // Paths without namespaces should match HTML elements in HTML documents despite those having an XHTML namespace. Names are compared case-insensitively.
            return equalIgnoringASCIICase(element->localName(), name) && (namespaceURI.isNull() || namespaceURI == element->namespaceURI());
        }
        // An expression without any prefix shouldn't match no-namespace nodes (because HTML5 says so).
        return element->hasLocalName(name) && namespaceURI == element->namespaceURI() && !namespaceURI.isNull();
    }
    return element->hasLocalName(name) && namespaceURI == element->namespaceURI();
}

} // namespace WebCore
