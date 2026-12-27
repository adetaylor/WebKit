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

// How the Swift markup serializer reads the DOM where a member does not import safely: a Swift foreign reference
// cannot be downcast, and a member that returns a reference or a pointer into DOM storage is unsafe in Swift. Each read
// takes a Node, answers for the node's own type (a null atom or string when it is of another), and returns by value, so
// nothing it hands back refers into the DOM. They are inline: the serializer calls them once per node or attribute.
// Swift imports this header as WebCore_Private.Core.MarkupSerializationReads.
// FIXME: Remove this header when Swift can downcast a node and read DOM storage without an unsafe operation.

#include <WebCore/Attr.h>
#include <WebCore/Attribute.h>
#include <WebCore/CharacterData.h>
#include <WebCore/CustomElementRegistry.h>
#include <WebCore/DocumentFragment.h>
#include <WebCore/DocumentLoader.h>
#include <WebCore/DocumentType.h>
#include <WebCore/Element.h>
#include <WebCore/ElementInlines.h>
#include <WebCore/FrameDestructionObserverInlines.h>
#include <WebCore/FrameLoader.h>
#include <WebCore/HTMLFrameElement.h>
#include <WebCore/HTMLFrameElementBase.h>
#include <WebCore/HTMLFrameOwnerElement.h>
#include <WebCore/HTMLIFrameElement.h>
#include <WebCore/HTMLLinkElement.h>
#include <WebCore/HTMLStyleElement.h>
#include <WebCore/HTMLTemplateElement.h>
#include <WebCore/LocalFrame.h>
#include <WebCore/MarkupSerializationTypes.h>
#include <WebCore/NodeName.h>
#include <WebCore/ProcessingInstruction.h>
#include <WebCore/ScriptController.h>
#include <WebCore/ShadowRoot.h>
#include <WebCore/TemplateContentDocumentFragment.h>
#include <wtf/RefPtr.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// An element's names: the qualified name's parts, which Element returns by reference, and the element's own name, which is
// NodeName::Unknown for a node that is not an element.
inline NodeName markupElementName(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? element->elementName() : NodeName::Unknown;
}

inline AtomString markupElementLocalName(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? element->localName() : AtomString();
}

inline AtomString markupElementPrefix(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? element->prefix() : AtomString();
}

inline AtomString markupElementNamespaceURI(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? element->namespaceURI() : AtomString();
}

inline bool markupElementHasAttribute(const Node& node, const AtomString& qualifiedName)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasAttribute(qualifiedName);
}

// An element's attributes, one at a time: the attribute storage can change between two reads, so no reference into it
// is held, and an index at or past the count is a crash, as an out-of-range Vector index is.
inline unsigned markupAttributeCount(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasAttributes() ? element->attributeCount() : 0;
}

SWIFT_UNAVAILABLE_IN_SWIFT inline const Attribute& markupAttributeAt(const Node& node, unsigned index)
{
    auto* element = dynamicDowncast<Element>(node);
    RELEASE_ASSERT(element && element->elementData() && index < element->elementData()->length());
    return element->elementData()->attributeAt(index);
}

inline AtomString markupAttributeLocalName(const Node& node, unsigned index)
{
    return markupAttributeAt(node, index).localName();
}

inline AtomString markupAttributePrefix(const Node& node, unsigned index)
{
    return markupAttributeAt(node, index).prefix();
}

inline AtomString markupAttributeNamespaceURI(const Node& node, unsigned index)
{
    return markupAttributeAt(node, index).namespaceURI();
}

inline String markupAttributeValue(const Node& node, unsigned index)
{
    return markupAttributeAt(node, index).value();
}

// What the HTML serializer reads of an element's custom element registry to decide whether to append customelementregistry:
// whether the element has a registry that is not scoped.
inline bool markupElementHasGlobalCustomElementRegistry(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    if (!element)
        return false;
    auto* registry = CustomElementRegistry::registryForElement(*element);
    return registry && !registry->isScoped();
}

// Whether the element's registry is the one its parent scope gives it: the registry of the parent element or tree
// scope, or the document's when the element has no parent or its parent is a fragment that is not a shadow root. Swift
// can hold a registry but cannot compare two: a foreign reference is neither Equatable nor AnyObject, so this compares
// them.
inline bool markupElementRegistryIsParentScopeRegistry(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    if (!element)
        return false;
    RefPtr parent = element->parentNode();
    if (parent && parent->isDocumentFragment() && !parent->isShadowRoot())
        parent = nullptr;
    CustomElementRegistry* parentRegistry = nullptr;
    if (!parent)
        parentRegistry = element->document().customElementRegistry();
    else if (auto* parentElement = dynamicDowncast<Element>(*parent))
        parentRegistry = CustomElementRegistry::registryForElement(*parentElement);
    else if (parent->isTreeScope())
        parentRegistry = parent->treeScope().customElementRegistry();
    return CustomElementRegistry::registryForElement(*element) == parentRegistry;
}

inline bool markupElementHasCustomElementRegistryAttribute(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasAttributeWithoutSynchronization(HTMLNames::customelementregistryAttr);
}

// The data of a text, comment, CDATA section or processing instruction, the target of an instruction, the three names
// of a document type and the value of an attribute node, which each return a reference to their storage.
inline String markupCharacterData(const Node& node)
{
    auto* data = dynamicDowncast<CharacterData>(node);
    return data ? data->data() : String();
}

inline String markupProcessingInstructionTarget(const Node& node)
{
    auto* instruction = dynamicDowncast<ProcessingInstruction>(node);
    return instruction ? instruction->target() : String();
}

inline String markupDocumentTypeName(const Node& node)
{
    auto* documentType = dynamicDowncast<DocumentType>(node);
    return documentType ? documentType->name() : String();
}

inline String markupDocumentTypePublicId(const Node& node)
{
    auto* documentType = dynamicDowncast<DocumentType>(node);
    return documentType ? documentType->publicId() : String();
}

inline String markupDocumentTypeSystemId(const Node& node)
{
    auto* documentType = dynamicDowncast<DocumentType>(node);
    return documentType ? documentType->systemId() : String();
}

inline String markupAttrValue(const Node& node)
{
    auto* attr = dynamicDowncast<Attr>(node);
    return attr ? String { attr->value() } : String();
}

// The element a text node is in, by name, and whether scripts run in its frame: what decides how a text is escaped.
inline NodeName markupParentElementName(const Node& node)
{
    auto* parent = node.parentElement();
    return parent ? parent->elementName() : NodeName::Unknown;
}

inline bool markupScriptsEnabled(const Node& node)
{
    RefPtr frame = node.document().frame();
    return frame && protect(frame->script())->canExecuteScripts(ReasonForCallingCanExecuteScripts::NotAboutToExecuteScript);
}

// The shadow root of an element, and the host of a shadow root.
inline RefPtr<ShadowRoot> markupShadowRoot(const Node& node)
{
    return node.shadowRoot();
}

inline RefPtr<Node> markupShadowHost(const Node& node)
{
    return node.shadowHost();
}

// What a shadow root serializes as, and the registry facts that decide whether its serialization names a custom element
// registry.
struct MarkupShadowRootAttributes {
    ShadowRootMode mode { ShadowRootMode::Open };
    bool delegatesFocus { false };
    bool serializable { false };
    bool manualSlotAssignment { false };
    bool clonable { false };
    bool documentUsesNullRegistry { false };
    bool shadowRootUsesNullRegistry { false };
    bool documentHasGlobalRegistry { false };
    bool shadowRootHasGlobalRegistry { false };
};

inline MarkupShadowRootAttributes markupShadowRootAttributes(const ShadowRoot& shadowRoot)
{
    auto& document = shadowRoot.document();
    auto* documentRegistry = document.customElementRegistry();
    auto* shadowRegistry = shadowRoot.customElementRegistry();
    return { shadowRoot.mode(), shadowRoot.delegatesFocus(), shadowRoot.serializable(), shadowRoot.slotAssignmentMode() == SlotAssignmentMode::Manual, shadowRoot.isClonable(),
        document.usesNullCustomElementRegistry(), shadowRoot.usesNullCustomElementRegistry(),
        documentRegistry && !documentRegistry->isScoped(), shadowRegistry && !shadowRegistry->isScoped() };
}

// A template element's content is its children for serialization, and the content's host is the element it came from.
inline bool markupIsTemplateElement(const Node& node)
{
    return is<HTMLTemplateElement>(node);
}

inline RefPtr<Node> markupTemplateContentFirstChild(const Node& node)
{
    auto* element = dynamicDowncast<HTMLTemplateElement>(node);
    return element ? element->content().firstChild() : nullptr;
}

inline RefPtr<const Node> markupTemplateContentHost(const Node& node)
{
    auto* fragment = dynamicDowncast<TemplateContentDocumentFragment>(node);
    return fragment ? fragment->host() : nullptr;
}

// What URL replacement reads of an element and its frame, style sheet and attributes, which are virtual members taking
// an Attribute or chains through a frame's document loader. They are used only when the caller asked for replacement.
inline bool markupIsURLAttribute(const Node& node, unsigned index)
{
    auto& attribute = markupAttributeAt(node, index);
    return uncheckedDowncast<Element>(node).isURLAttribute(attribute);
}

inline bool markupIsHTMLContentAttribute(const Node& node, unsigned index)
{
    auto& attribute = markupAttributeAt(node, index);
    return uncheckedDowncast<Element>(node).isHTMLContentAttribute(attribute);
}

inline String markupResolvedURLString(const Node& node, const String& url, ResolveURLs resolveURLs)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? element->resolveURLStringIfNeeded(url, resolveURLs) : url;
}

// A frame element's frame: whether it holds one, and its identifier, which the replacement map is keyed by as a string.
struct MarkupContentFrame {
    bool hasFrame { false };
    uint64_t identifier { 0 };
};

inline MarkupContentFrame markupContentFrame(const Node& node)
{
    auto* frameElement = dynamicDowncast<HTMLFrameElementBase>(node);
    auto* frame = frameElement ? frameElement->contentFrame() : nullptr;
    if (!frame)
        return { };
    return { true, frame->frameID().toUInt64() };
}

// Whether a frame element holds a frame whose document is an about:srcdoc one.
inline bool markupContentFrameIsAboutSrcDoc(const Node& node)
{
    auto* frameElement = dynamicDowncast<HTMLFrameElementBase>(node);
    RefPtr frame = frameElement ? dynamicDowncast<LocalFrame>(frameElement->contentFrame()) : nullptr;
    return frame && frame->loader().documentLoader()->response().url().isAboutSrcDoc();
}

// The value URL replacement gives an attribute, which the caller compares with the attribute's own value.
inline String markupReplacedAttributeValue(const Node& node, unsigned index, const MarkupSerializationInput& input)
{
    auto& attribute = markupAttributeAt(node, index);
    auto replaced = uncheckedDowncast<Element>(node).replaceURLsInAttributeValue(attribute, input.serializationContext());
    return String { replaced.value() };
}

// The replacement URL for a link element's style sheet, or the empty string.
inline String markupLinkSheetReplacementURL(const Node& node, const MarkupSerializationInput& input)
{
    auto* link = dynamicDowncast<HTMLLinkElement>(node);
    RefPtr sheet = link ? link->sheet() : nullptr;
    return sheet ? input.replacementURLStringForStyleSheet(*sheet) : String();
}

// The text of a style element's sheet with its URLs replaced: a null string when the node has none.
inline String markupStyleElementCSSText(const Node& node, const MarkupSerializationInput& input)
{
    auto* styleElement = dynamicDowncast<HTMLStyleElement>(node);
    RefPtr sheet = styleElement ? styleElement->sheet() : nullptr;
    return sheet ? sheet->cssText(input.serializationContext()) : String();
}

} // namespace WebCore
