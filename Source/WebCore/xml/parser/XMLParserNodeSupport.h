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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/Attribute.h>
#include <WebCore/ContainerNode.h>
#include <WebCore/CustomElementRegistry.h>
#include <WebCore/Document.h>
#include <WebCore/Element.h>
#include <WebCore/HTMLNames.h>
#include <WebCore/LocalDOMWindow.h>
#include <WebCore/NameValidation.h>
#include <WebCore/ProcessingInstruction.h>
#include <WebCore/QualifiedName.h>
#include <WebCore/SVGNames.h>
#include <WebCore/ScriptElement.h>
#include <WebCore/TreeScopeInlines.h>
#include <WebCore/XMLNSNames.h>
#include <WebCore/XMLXPathMarkupBoundaryTypes.h>
#include <wtf/Vector.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/MakeString.h>

// What XMLDocumentParser.swift needs from C++ to build nodes from the pending-callback records: by-value forms of
// the attribute checks, the processing instruction and script element casts, and the custom element lookup.

namespace WebCore {

inline AtomString svgNamespaceURI() { return SVGNames::svgNamespaceURI; }

// The attribute checks of handleElementAttributes; false when the element must be dropped as a parse error.
inline bool appendXMLAttribute(XMLParsedAttributes& parsed, const AtomString& namespaceURI, const AtomString& qualifiedName, const AtomString& value)
{
    auto parseResult = NameValidation::parseQualifiedAttributeName(namespaceURI, qualifiedName);
    if (parseResult.hasException())
        return false;
    QualifiedName attributeName { parseResult.releaseReturnValue() };
    if (!NameValidation::hasValidNamespaceForAttributes(attributeName))
        return false;
    if (attributeName == HTMLNames::customelementregistryAttr)
        parsed.usesNullCustomElementRegistry = true;
    parsed.attributes.append(Attribute(attributeName, value));
    return true;
}

// The same for a namespace declaration; a null prefix is the default namespace.
inline bool appendXMLNamespaceAttribute(XMLParsedAttributes& parsed, const AtomString& prefix, const AtomString& namespaceURI)
{
    AtomString qualifiedName = xmlnsAtom();
    if (!prefix.isNull())
        qualifiedName = makeAtomString("xmlns:"_s, prefix);
    return appendXMLAttribute(parsed, XMLNSNames::xmlnsNamespaceURI, qualifiedName, namespaceURI);
}

// The attribute checks for an attribute libxml2 reported: its name is prefix:localName, in the namespace the prefix names.
inline bool appendXMLAttributeRecord(XMLParsedAttributes& parsed, const XMLAttributeRecord& attribute)
{
    if (attribute.prefix.isEmpty())
        return appendXMLAttribute(parsed, nullAtom(), attribute.localName, attribute.value);
    return appendXMLAttribute(parsed, attribute.namespaceURI, makeAtomString(attribute.prefix, ':', attribute.localName), attribute.value);
}

// Sets the attributes on the element, without the ones that run script when scripting is not allowed. The element is one
// the parser has just made: parserSetAttributes replaces its attribute storage without unregistering what an earlier
// attribute set up, so an element in a tree or with attributes would be left inconsistent.
inline void applyXMLAttributes(Element& element, const XMLParsedAttributes& parsed, bool scriptingAllowed)
{
    RELEASE_ASSERT(!element.isConnected() && !element.parentNode() && !element.elementData());
    if (scriptingAllowed) {
        element.parserSetAttributes(parsed.attributes.span());
        return;
    }
    auto stripped = parsed.attributes;
    element.stripScriptingAttributes(stripped);
    element.parserSetAttributes(stripped.span());
}

// The element for a start tag, in the registry of the node it is appended to unless a null registry was asked for.
inline Ref<Element> createXMLElement(Document& document, ContainerNode& currentNode, const QualifiedName& name, bool usesNullCustomElementRegistry)
{
    RefPtr registry = usesNullCustomElementRegistry && name.namespaceURI() == HTMLNames::xhtmlNamespaceURI ? nullptr : CustomElementRegistry::registryForNodeOrTreeScope(currentNode, protect(currentNode.treeScope()));
    Ref newElement = document.createElement(name, true, registry.get());
    if (!registry && document.customElementRegistry() && currentNode.usesNullCustomElementRegistry()) [[unlikely]]
        newElement->setUsesNullCustomElementRegistry();
    return newElement;
}

inline bool shareXMLDocument(const Node& first, const Node& second) { return &first.document() == &second.document(); }

struct XMLProcessingInstructionResult {
    bool created { false };
    bool isCSS { false };
    bool isXSL { false };
};

// Appends a processing instruction to the parent; not created when the target or data is not allowed.
inline XMLProcessingInstructionResult appendXMLProcessingInstruction(Document& document, ContainerNode& parent, String target, String data)
{
    auto result = document.createProcessingInstruction(WTF::move(target), WTF::move(data));
    if (result.hasException())
        return { };
    Ref pi = result.releaseReturnValue();
    pi->setCreatedByParser(true);
    // A processing instruction made here has no parent and no children, so it cannot make a cycle. The parent stays
    // alive while the append runs a mutation event.
    protect(parent)->parserAppendChild(pi);
    pi->setCreatedByParser(false);
#if ENABLE(XSLT)
    return { true, pi->isCSS(), pi->isXSL() };
#else
    return { true, pi->isCSS(), false };
#endif
}

// FIXME: Remove when Swift can read a const AtomString& result without unsafe.
inline AtomString xmlLookupNamespaceURI(const Node& node, const AtomString& prefix) { return node.lookupNamespaceURI(prefix); }

inline bool isXMLScriptElement(Element& element) { return dynamicDowncastScriptElement(element); }

inline void markXMLScriptAlreadyStarted(Element& element)
{
    if (auto* scriptElement = dynamicDowncastScriptElement(element))
        scriptElement->markAlreadyStarted();
}

// Takes a node out of the tree it is in; a failure to remove it is not reported, as the parser does not report it.
inline void removeXMLNode(Node& node) { node.remove(); }

// Whether a custom element definition exists for the name, so that creating the element runs its constructor.
inline bool willConstructXMLCustomElement(Document& document, const AtomString& prefix, const AtomString& localName, const AtomString& namespaceURI)
{
    RefPtr window = document.window();
    if (!window)
        return false;
    return protect(window->customElementRegistry())->findInterface(QualifiedName { prefix, localName, namespaceURI });
}

} // namespace WebCore
