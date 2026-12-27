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

// How the Swift fragment builders (MarkupFragments.swift) read and change the DOM where a member does not import
// safely: a Swift foreign reference cannot be downcast, Swift cannot spell a RefPtr argument or construct an
// ExceptionOr, and a global QualifiedName is not a Swift value. Each helper is one DOM call (or one type test) taking
// and returning values, with no condition of its own: the builders' decisions are in Swift.
// Swift imports this header as WebCore_Private.Core.MarkupFragmentReads.
// FIXME: Remove this header when Swift can downcast a node, spell a RefPtr argument and construct an ExceptionOr.

#include <WebCore/Attribute.h>
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/CustomElementRegistry.h>
#include <WebCore/Document.h>
#include <WebCore/DocumentFragment.h>
#include <WebCore/Editing.h>
#include <WebCore/Element.h>
#include <WebCore/ElementInlines.h>
#include <WebCore/File.h>
#include <WebCore/HTMLAttachmentElement.h>
#include <WebCore/HTMLBRElement.h>
#include <WebCore/HTMLBodyElement.h>
#include <WebCore/HTMLDivElement.h>
#include <WebCore/HTMLElement.h>
#include <WebCore/HTMLFrameElement.h>
#include <WebCore/HTMLHeadElement.h>
#include <WebCore/HTMLHtmlElement.h>
#include <WebCore/HTMLIFrameElement.h>
#include <WebCore/HTMLImageElement.h>
#include <WebCore/HTMLInterchange.h>
#include <WebCore/HTMLNames.h>
#include <WebCore/HTMLSourceElement.h>
#include <WebCore/HTMLTemplateElement.h>
#include <WebCore/HTMLTextFormControlElement.h>
#include <WebCore/MarkupSerializationReads.h>
#include <WebCore/ParserContentPolicy.h>
#include <WebCore/PasteboardItemInfo.h>
#include <WebCore/Position.h>
#include <WebCore/RenderElementInlines.h>
#include <WebCore/RenderObjectStyle.h>
#include <WebCore/SimpleRange.h>
#include <WebCore/Text.h>
#include <WebCore/VisiblePosition.h>
#include <wtf/OptionSet.h>
#include <wtf/RefPtr.h>
#include <wtf/URL.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// Swift cannot spell these instantiations.
using RefDocumentFragment = Ref<DocumentFragment>;
using RefPtrDocumentFragment = RefPtr<DocumentFragment>;
using OptionSetParserContentPolicy = OptionSet<ParserContentPolicy>;
using HashMapAtomStringAtomString = HashMap<AtomString, AtomString>;
using RefPtrCustomElementRegistry = RefPtr<CustomElementRegistry>;

inline bool fragmentIsHTMLElement(const Node& node) { return is<HTMLElement>(node); }
inline ContainerNode& fragmentAsContainer(Node& node) { return downcast<ContainerNode>(node); }

// Type tests.
inline bool fragmentIsHTMLDivElement(const Node& node) { return is<HTMLDivElement>(node); }
inline bool fragmentHasAttributes(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasAttributes();
}
inline bool fragmentIsHTMLHtmlElement(const Node& node) { return is<HTMLHtmlElement>(node); }
inline bool fragmentIsHTMLHeadOrBodyElement(const Node& node) { return isAnyOf<HTMLHeadElement, HTMLBodyElement>(node); }
inline bool fragmentIsBodyElement(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasTagName(HTMLNames::bodyTag);
}
inline bool fragmentIsHTMLTagElement(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasTagName(HTMLNames::htmlTag);
}
inline bool fragmentIsHTMLImageElement(const Node& node) { return is<HTMLImageElement>(node); }
inline bool fragmentIsHTMLSourceElement(const Node& node) { return is<HTMLSourceElement>(node); }

// Whether a node's nearest tab span ancestor-or-self exists, as parentTabSpanNode() answers, for isPlainTextMarkup().
inline bool fragmentHasTabSpanParent(Node* node) { return parentTabSpanNode(node); }

inline bool fragmentPolicyAlwaysParsesAsHTML(OptionSet<ParserContentPolicy> policy) { return policy.contains(ParserContentPolicy::AlwaysParseAsHTML); }
inline OptionSet<ParserContentPolicy> fragmentTransformToFragmentPolicy() { return { ParserContentPolicy::AllowScriptingContent, ParserContentPolicy::DoNotMarkAlreadyStarted }; }

// createFragmentFromMarkup()'s base URL tests, which compare a String with a URL.
inline bool fragmentBaseURLIsAboutBlank(const String& baseURL) { return baseURL == aboutBlankURL(); }
inline bool fragmentBaseURLIsDocumentBaseURL(const Document& document, const String& baseURL) { return baseURL == document.baseURL(); }
inline URL fragmentParseBaseURL(const String& baseURL) { return URL({ }, baseURL); }
inline String fragmentURLString(const URL& url) { return url.string(); }

// Attributes whose values hold URLs, read and completed by the element's virtual members.
inline bool fragmentAttributeContainsURL(const Node& node, unsigned index)
{
    return downcast<Element>(node).attributeContainsURL(markupAttributeAt(node, index));
}
inline String fragmentCompletedURLAttributeValue(const Node& node, unsigned index, const URL& base)
{
    return downcast<Element>(node).completeURLsInAttributeValue(base, markupAttributeAt(node, index));
}
inline void fragmentSetAttribute(Node& node, const AtomString& prefix, const AtomString& localName, const AtomString& namespaceURI, const String& value)
{
    if (auto* element = dynamicDowncast<Element>(node))
        element->setAttribute(QualifiedName { prefix, localName, namespaceURI }, AtomString { value });
}
// The replacement for a URL, null when the map has none.
inline String fragmentReplacementURL(const HashMap<AtomString, AtomString>& map, const String& url) { return map.get(AtomString { url }); }

// Named attributes of the fragments the builders make.
inline void fragmentSetSrcAttribute(Element& element, const String& value) { element.setAttributeWithoutSynchronization(HTMLNames::srcAttr, AtomString { value }); }
inline void fragmentSetWidthAttribute(Element& element, double value) { element.setAttributeWithoutSynchronization(HTMLNames::widthAttr, AtomString::number(value)); }
inline void fragmentSetHeightAttribute(Element& element, double value) { element.setAttributeWithoutSynchronization(HTMLNames::heightAttr, AtomString::number(value)); }
inline void fragmentMarkInterchangeNewline(Element& element) { element.setAttributeWithoutSynchronization(HTMLNames::classAttr, AppleInterchangeNewline); }

// A PresentationSize's optional sides.
inline bool fragmentHasPresentationWidth(PresentationSize size) { return !!size.width; }
inline bool fragmentHasPresentationHeight(PresentationSize size) { return !!size.height; }
inline double fragmentPresentationWidth(PresentationSize size) { return size.width.value_or(0); }
inline double fragmentPresentationHeight(PresentationSize size) { return size.height.value_or(0); }

// createFragmentForTransformToFragment()'s source types.
inline bool fragmentMIMETypeIsHTML(const String& type) { return type == "text/html"_s; }
inline bool fragmentMIMETypeIsPlainText(const String& type) { return type == textPlainContentTypeAtom(); }

// XSLTProcessor::transformToFragment()'s result type for an HTML output document.
inline String fragmentTextHTMLContentType() { return textHTMLContentTypeAtom(); }

// DOM changes whose result is an ExceptionOr the callers ignore, or that take an rvalue reference.
inline void fragmentAppendChild(ContainerNode& parent, Node& child) { parent.appendChild(child); }
inline void fragmentRemoveChild(ContainerNode& parent, Node& child) { parent.removeChild(child); }
inline void fragmentInsertBefore(ContainerNode& parent, Node& child, Node* before) { parent.insertBefore(child, RefPtr<Node> { before }); }
// ContainerNode::parserAppendChild can make a cycle when the child is an ancestor of the parent, so Swift may only
// reach it with a child that cannot be one: a Text has no children, so it is no ancestor.
inline void fragmentParserAppendText(DocumentFragment& parent, Text& child) { parent.parserAppendChild(Ref { child }); }

// createFragmentFromText()'s reads of the position the text is inserted at: the container and offset of the context
// range's start.
inline Position fragmentLegacyPosition(Node& container, unsigned offset)
{
    RELEASE_ASSERT(offset <= container.length());
    return makeDeprecatedLegacyPosition(BoundaryPoint { Ref { container }, offset });
}
inline bool fragmentContextPreservesNewline(Node& container, unsigned offset)
{
    RefPtr node = VisiblePosition(fragmentLegacyPosition(container, offset)).deepEquivalent().containerNode();
    return node && node->renderer() && node->renderer()->style().preserveNewline();
}
inline RefPtr<Element> fragmentEnclosingBlock(Node& container, unsigned offset)
{
    return enclosingBlock(fragmentLegacyPosition(container, offset).firstNode().get());
}
inline bool fragmentIsRenderedTable(const Node& node) { return isRenderedTable(&node); }
inline bool fragmentIsEditableRoot(const Node& block, Node& container, unsigned offset)
{
    return &block == editableRootForPosition(fragmentLegacyPosition(container, offset)).get();
}
inline bool fragmentInTextFormControl(Node& container, unsigned offset)
{
    return enclosingTextFormControl(fragmentLegacyPosition(container, offset));
}

// createContextualFragment()'s registry for a context element, which is its template content's for a template.
inline Ref<Node> fragmentRegistryContainer(Element& element)
{
    if (RefPtr templateElement = dynamicDowncast<HTMLTemplateElement>(element))
        return templateElement->content();
    return element;
}
inline bool fragmentContextUsesNullRegistry(Element& element) { return fragmentRegistryContainer(element)->usesNullCustomElementRegistry(); }
inline RefPtr<CustomElementRegistry> fragmentContextRegistry(Element& element)
{
    Ref registryContainer = fragmentRegistryContainer(element);
    return CustomElementRegistry::registryForNodeOrTreeScope(registryContainer, protect(registryContainer->treeScope()));
}

// The attachment element's restoration (ENABLE_ATTACHMENT_ELEMENT), one DOM change each.
inline String fragmentAttachmentIdentifier(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? String { element->attributeWithoutSynchronization(HTMLNames::webkitattachmentidAttr) } : String();
}
#if ENABLE(ATTACHMENT_ELEMENT)
inline void fragmentSetAttachmentUniqueIdentifier(Node& node, const String& identifier) { downcast<HTMLAttachmentElement>(node).setUniqueIdentifier(identifier); }
inline String fragmentAttachmentPath(const Node& node) { return downcast<HTMLAttachmentElement>(node).attachmentPath(); }
inline URL fragmentAttachmentBlobURL(const Node& node) { return downcast<HTMLAttachmentElement>(node).blobURL(); }
inline void fragmentSetAttachmentFileFromPath(Node& node, Document* document, const String& path) { downcast<HTMLAttachmentElement>(node).setFile(File::create(document, path)); }
inline void fragmentSetAttachmentFileFromBlobURL(Node& node, Document* document, const URL& blobURL)
{
    auto& attachment = downcast<HTMLAttachmentElement>(node);
    attachment.setFile(File::deserialize(document, { }, blobURL, attachment.attachmentType(), attachment.attachmentTitle()));
}
inline void fragmentRemoveAttachmentTemporaryAttributes(Node& node)
{
    auto& attachment = downcast<HTMLAttachmentElement>(node);
    attachment.removeAttribute(HTMLNames::webkitattachmentidAttr);
    attachment.removeAttribute(HTMLNames::webkitattachmentpathAttr);
    attachment.removeAttribute(HTMLNames::webkitattachmentbloburlAttr);
}
inline void fragmentAssociateAttachmentElement(Node& node, Document& document, const String& identifier)
{
    Ref element = downcast<Element>(node);
    Ref attachment = HTMLAttachmentElement::create(HTMLNames::attachmentTag, document);
    attachment->setUniqueIdentifier(identifier);
    if (auto* image = dynamicDowncast<HTMLImageElement>(node))
        image->setAttachmentElement(WTF::move(attachment));
    else
        downcast<HTMLSourceElement>(node).setAttachmentElement(WTF::move(attachment));
    element->removeAttribute(HTMLNames::webkitattachmentidAttr);
}
#endif

} // namespace WebCore
