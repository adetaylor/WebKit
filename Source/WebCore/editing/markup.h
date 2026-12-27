/*
 * Copyright (C) 2004-2024 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE. 
 */

#pragma once

#include <WebCore/CSSStyleSheet.h>
#include <WebCore/Element.h>
#include <WebCore/FloatSize.h>
#include <WebCore/HTMLInterchange.h>
#include <WebCore/MarkupExclusionRule.h>
#include <WebCore/MarkupSerializationTypes.h>
#include <WebCore/PageConfiguration.h>
#include <WebCore/ParserContentPolicy.h>
#include <WebCore/Position.h>
#include <WebCore/ShadowRoot.h>
#include <WebCore/XMLXPathMarkupBoundaryTypes.h>
#include <wtf/Forward.h>
#include <wtf/Function.h>
#include <wtf/HashMap.h>

namespace WebCore {

class ArchiveResource;
class ContainerNode;
class CustomElementRegistry;
class Document;
class DocumentFragment;
class Element;
class HTMLElement;
class LocalFrame;
class Node;
class Page;
class QualifiedName;
class VisibleSelection;

struct PresentationSize;
struct SimpleRange;

template<typename> class ExceptionOr;

void replaceSubresourceURLs(Ref<DocumentFragment>&&, HashMap<AtomString, AtomString>&&);
void removeSubresourceURLAttributes(Ref<DocumentFragment>&&, Function<bool(const URL&)> shouldRemoveURL);

Ref<Page> createPageForSanitizingWebContent(Document* destinationDocument, std::optional<PageConfiguration>&& = { });
enum class MSOListQuirks : bool { CheckIfNeeded, Disabled };
String sanitizeMarkup(const String&, Document* destinationDocument, MSOListQuirks = MSOListQuirks::Disabled, NOESCAPE const Function<void(DocumentFragment&)>& fragmentSanitizer = nullptr, NOESCAPE const Function<void(Element& stagingBody)>& postLayoutSanitizer = nullptr);
WEBCORE_EXPORT String sanitizeSVG(const String& svg, Document* destinationDocument);
String sanitizedMarkupForFragmentInDocument(Ref<DocumentFragment>&&, Document&, MSOListQuirks, const String& originalMarkup, NOESCAPE const Function<void(Element& stagingBody)>& postLayoutSanitizer = nullptr);

class UserSelectNoneStateCache {
public:
    explicit UserSelectNoneStateCache(TreeType);

    bool nodeOnlyContainsUserSelectNone(Node& node) { return computeState(node) == State::OnlyUserSelectNone; }

private:
    NODELETE ContainerNode* parentNode(Node&);
    Node* firstChild(Node&);
    Node* nextSibling(Node&);

    enum class State : uint8_t { NotUserSelectNone, Mixed, OnlyUserSelectNone };
    State computeState(Node&);

    HashMap<Ref<Node>, State> m_cache;
    bool m_useComposedTree;
};

WEBCORE_EXPORT Ref<DocumentFragment> createFragmentFromText(const SimpleRange& context, const String& text);
WEBCORE_EXPORT Ref<DocumentFragment> createFragmentFromMarkup(Document&, const String& markup, const String& baseURL, OptionSet<ParserContentPolicy> = { ParserContentPolicy::AllowScriptingContent });
ExceptionOr<Ref<DocumentFragment>> createFragmentForInnerOuterHTML(Element&, const String& markup, OptionSet<ParserContentPolicy>, CustomElementRegistry*, Element::CustomElementRegistryKind = Element::CustomElementRegistryKind::Window);
Ref<DocumentFragment> createFragmentForImageAndURL(Document&, const String&, PresentationSize preferredSize);
ExceptionOr<Ref<DocumentFragment>> createContextualFragment(Element&, const String& markup, OptionSet<ParserContentPolicy>);

bool isPlainTextMarkup(Node*);

// These methods are used by HTMLElement & ShadowRoot to replace the children with respected fragment/text.
ExceptionOr<void> replaceChildrenWithFragment(ContainerNode&, Ref<DocumentFragment>&&);

enum class ConvertBlocksToInlines : bool { No, Yes };
enum class SerializeComposedTree : bool { No, Yes };
enum class IgnoreUserSelectNone : bool { No, Yes };
enum class PreserveBaseElement : bool { No, Yes };
enum class PreserveDirectionForInlineText : bool { No, Yes };
WEBCORE_EXPORT String serializePreservingVisualAppearance(const SimpleRange&, Vector<Ref<Node>>* = nullptr, AnnotateForInterchange = AnnotateForInterchange::No, ConvertBlocksToInlines = ConvertBlocksToInlines::No, ResolveURLs = ResolveURLs::NoExcludingURLsForPrivacy);
String serializePreservingVisualAppearance(const VisibleSelection&, ResolveURLs = ResolveURLs::NoExcludingURLsForPrivacy, SerializeComposedTree = SerializeComposedTree::No,
    IgnoreUserSelectNone = IgnoreUserSelectNone::Yes, PreserveBaseElement = PreserveBaseElement::No, PreserveDirectionForInlineText = PreserveDirectionForInlineText::No, Vector<Ref<Node>>* = nullptr);

enum class SerializedNodes : uint8_t { SubtreeIncludingNode, SubtreesOfChildren };
enum class SerializationSyntax : bool { HTML, XML };
enum class SerializeShadowRoots : uint8_t { Explicit, Serializable, AllForInterchange };
WEBCORE_EXPORT String serializeFragment(const Node&, SerializedNodes, Vector<Ref<Node>>* = nullptr, ResolveURLs = ResolveURLs::NoExcludingURLsForPrivacy, std::optional<SerializationSyntax> = std::nullopt, SerializeShadowRoots = SerializeShadowRoots::Explicit, Vector<Ref<ShadowRoot>>&& explicitShadowRoots = { }, const Vector<MarkupExclusionRule>& exclusionRules = { });
using OptionalSerializationSyntax = std::optional<SerializationSyntax>; // Swift cannot spell the instantiation.
WEBCORE_EXPORT String serializeFragmentWithURLReplacement(const Node&, SerializedNodes, Vector<Ref<Node>>*, ResolveURLs, std::optional<SerializationSyntax>, HashMap<String, String>&& replacementURLStrings, HashMap<Ref<CSSStyleSheet>, String>&& replacementURLStringsForCSSStyleSheet, SerializeShadowRoots = SerializeShadowRoots::Explicit, Vector<Ref<ShadowRoot>>&& explicitShadowRoots = { }, const Vector<MarkupExclusionRule>& exclusionRules = { });

String urlToMarkup(const URL&, const String& title);

WEBCORE_EXPORT String documentTypeString(const Document&);

}

// Implemented in MarkupFragments.swift, which matches only a global declaration: the functions of the same names in
// markup.cpp forward to these, so the declarations above keep their signatures. A by-value parameter replaces each
// const reference, which Swift cannot take safely.
WTF::String urlToMarkupSwift(WTF::URL, WTF::String title);
WTF::String documentTypeStringSwift(const WebCore::Document&);
bool isPlainTextMarkupSwift(WebCore::Node*);
// Implemented in MarkupSerializer.swift: the text escaped as the content of an HTML element (TypingCommand's input event data).
WTF::String markupEscapedHTMLText(WTF::String);
// replaceSubresourceURLs() takes a Ref and a HashMap by rvalue reference, which Swift cannot spell: it forwards here.
void replaceSubresourceURLsInFragment(Ref<WebCore::DocumentFragment>, HashMap<AtomString, AtomString>);
Ref<WebCore::DocumentFragment> createFragmentFromMarkupSwift(WebCore::Document&, WTF::String markup, WTF::String baseURL, OptionSet<WebCore::ParserContentPolicy>);
Ref<WebCore::DocumentFragment> createFragmentForImageAndURLSwift(WebCore::Document&, WTF::String, WebCore::PresentationSize preferredSize);
// createFragmentFromText() takes a SimpleRange and the ExceptionOr functions return a sum type Swift cannot make
// (Swift cannot construct ExceptionOr): each forwards to one of these, whose results are null for the SyntaxError.
Ref<WebCore::DocumentFragment> createFragmentFromTextInContext(WebCore::Node& startContainer, unsigned startOffset, WTF::String text);
RefPtr<WebCore::DocumentFragment> createFragmentForInnerOuterHTMLOrNull(WebCore::Element&, WTF::String markup, OptionSet<WebCore::ParserContentPolicy>, WebCore::CustomElementRegistry*, bool usesNullRegistry);
RefPtr<WebCore::DocumentFragment> createContextualFragmentOrNull(WebCore::Element&, WTF::String markup, OptionSet<WebCore::ParserContentPolicy>);

// Implemented in MarkupSerialization.swift, which matches only a global declaration. The serialization syntax is the
// node's document's when the caller gives none.
WebCore::MarkupSerializationResult serializeFragmentMarkup(const WebCore::Node&, WebCore::SerializedNodes, bool collectNodes, WebCore::ResolveURLs, WebCore::OptionalSerializationSyntax, WebCore::SerializeShadowRoots, WebCore::MarkupSerializationInput);

// Implemented in StyledMarkup.swift. The markup of the range between two positions that keeps how it looks, and the nodes it came
// from when the caller asks. The flags are, in order: collect the nodes, serialize the composed tree, ignore user-select:none,
// annotate for interchange, convert blocks to inlines, strip the standard font family, preserve the lists of Microsoft Office,
// preserve the base element, and preserve the direction of inline text.
WebCore::MarkupSerializationResult serializeStyledMarkup(WebCore::Position start, WebCore::Position end, bool collectNodes, WebCore::ResolveURLs, bool serializeComposedTree, bool ignoreUserSelectNone, bool annotate, bool convertBlocksToInlines, bool stripStandardFontFamily, bool preserveMSOList, bool preserveBaseElement, bool preserveDirectionForInlineText);
