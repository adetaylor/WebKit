/*
 * Copyright (C) 2000 Peter Kelly (pmk@post.com)
 * Copyright (C) 2005-2016 Apple Inc. All rights reserved.
 * Copyright (C) 2007 Samuel Weinig (sam@webkit.org)
 * Copyright (C) 2008 Nokia Corporation and/or its subsidiary(-ies)
 * Copyright (C) 2008, 2009 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 *
 */

#pragma once

#include "ParserContentPolicy.h"
#include "PendingScriptClient.h"
#include "ScriptableDocumentParser.h"
#include "SegmentedString.h"
#include "XMLErrors.h"
#include "XMLXPathMarkupBoundaryTypes.h"
#include <libxml/tree.h>
#include <libxml/xmlstring.h>
#include <wtf/CheckedRef.h>
#include <wtf/Deque.h>
#include <wtf/HashMap.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/text/AtomStringHash.h>
#include <wtf/text/CString.h>

namespace WebCore {

class ContainerNode;
class CachedResourceLoader;
class DocumentFragment;
class Element;
class Node;
class Text;
struct XMLCustomElementRegion;

class XMLParserContext : public RefCounted<XMLParserContext> {
public:
    static RefPtr<XMLParserContext> createMemoryParser(xmlSAXHandlerPtr, void* userData, const UTF8CString& chunk);
    static Ref<XMLParserContext> createStringParser(xmlSAXHandlerPtr, void* userData);
    XMLParserContext() = delete;
    ~XMLParserContext();
    xmlParserCtxtPtr context() const LIFETIME_BOUND { return m_context; }

private:
    XMLParserContext(xmlParserCtxtPtr context)
        : m_context(context)
    {
    }
    xmlParserCtxtPtr m_context;
};

class SWIFT_PRIVATE_FILEID("WebCore/XMLDocumentParser.swift") XMLDocumentParser final : public ScriptableDocumentParser, public PendingScriptClient, public CanMakeCheckedPtr<XMLDocumentParser> {
    WTF_MAKE_TZONE_ALLOCATED(XMLDocumentParser);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(XMLDocumentParser);
public:
    enum class IsInFrameView : bool { No, Yes };
    static Ref<XMLDocumentParser> create(Document& document, IsInFrameView isInFrameView, OptionSet<ParserContentPolicy> policy = DefaultParserContentPolicy)
    {
        return adoptRef(*new XMLDocumentParser(document, isInFrameView, policy));
    }
    static Ref<XMLDocumentParser> create(DocumentFragment& fragment, HashMap<AtomString, AtomString>&& prefixToNamespaceMap, const AtomString& defaultNamespaceURI, OptionSet<ParserContentPolicy> parserContentPolicy)
    {
        return adoptRef(*new XMLDocumentParser(fragment, WTF::move(prefixToNamespaceMap), defaultNamespaceURI, parserContentPolicy));
    }

    XMLDocumentParser() = delete;
    ~XMLDocumentParser();

    SWIFT_UNSAFE void ref() const final { DocumentParser::ref(); }
    SWIFT_UNSAFE void deref() const final { DocumentParser::deref(); }

    // Exposed for callbacks:
    void handleError(XMLErrors::Type, const char* message, TextPosition);

    void setIsXHTMLDocument(bool isXHTML) { m_isXHTMLDocument = isXHTML; }
    bool isXHTMLDocument() const { return m_isXHTMLDocument; }

    static bool parseDocumentFragment(String, DocumentFragment&, Element* parent = nullptr, OptionSet<ParserContentPolicy> = { ParserContentPolicy::AllowScriptingContent });

    // Used by XMLHttpRequest to check if the responseXML was well formed.
    bool wellFormed() const final { return !m_sawError; }

    static bool supportsXMLVersion(const String&);

private:
    explicit XMLDocumentParser(Document&, IsInFrameView, OptionSet<ParserContentPolicy>);
    XMLDocumentParser(DocumentFragment&, HashMap<AtomString, AtomString>&&, const AtomString&, OptionSet<ParserContentPolicy>);

    // FIXME: Remove when Swift can build and fill a HashMap, and call DocumentParser::detach, without unsafe.
    static Ref<XMLDocumentParser> createForFragmentParsing(DocumentFragment& fragment, AtomString defaultNamespaceURI, OptionSet<ParserContentPolicy> policy) { return create(fragment, { }, defaultNamespaceURI, policy); }
    void addPrefixNamespace(AtomString prefix, AtomString namespaceURI) { m_prefixToNamespaceMap.set(WTF::move(prefix), WTF::move(namespaceURI)); }
    void detachFragmentParser() { detach(); }

    // CheckedPtr interface
    uint32_t checkedPtrCount() const final { return CanMakeCheckedPtr::checkedPtrCount(); }
    uint32_t checkedPtrCountWithoutThreadCheck() const final { return CanMakeCheckedPtr::checkedPtrCountWithoutThreadCheck(); }
    void incrementCheckedPtrCount() const final { CanMakeCheckedPtr::incrementCheckedPtrCount(); }
    void decrementCheckedPtrCount() const final { CanMakeCheckedPtr::decrementCheckedPtrCount(); }
    SWIFT_UNSAFE void poisonCheckedPtrZombie() final { CanMakeCheckedPtr::poisonCheckedPtrZombie(); }
    SWIFT_UNSAFE void setDidBeginCheckedPtrDeletion() final { CanMakeCheckedPtr::setDidBeginCheckedPtrDeletion(); }

    void insert(SegmentedString&&) final;
    void append(RefPtr<StringImpl>&&) final;
    void finish() final;
    void stopParsing() final;
    void detach() final;

    TextPosition textPosition() const final;
    bool shouldAssociateConsoleMessagesWithTextPosition() const final;

    void notifyFinished(PendingScript&) final;

    bool hasScriptsWaitingForStylesheets() const final;
    void executeScriptsWaitingForStylesheets() final;

    void end();

    NODELETE void pauseParsing();
    void resumeParsing();

    bool appendFragmentSource(const String&);

public:
    // Callbacks from parser SAX, and other functions needed inside
    // the parser implementation, but outside this class.

    void error(XMLErrors::Type, const char* message, va_list args) WTF_ATTRIBUTE_PRINTF(3, 0);
    void endElementNs();
    void characters(std::span<const xmlChar>);
    void endDocument();
    void assertNoCustomElementRegion() const { RELEASE_ASSERT(!m_customElementRegion); }
    xmlEntityPtr getEntity(const xmlChar* name);
    void entityDecl(const xmlChar* name, int type, const xmlChar* publicId, const xmlChar* systemId, xmlChar* content);

private:
    // The SAX callbacks: a callback is delivered by value, held back while a script runs, and replayed when parsing
    // resumes. Private, so only the parser delivers one; the SAX handlers in XMLDocumentParserLibxml2.cpp, which are free
    // functions, reach receiveCallback and handleStartDocument through XMLSAXCallbackAccess.
    friend struct XMLSAXCallbackAccess;
    void receiveCallback(XMLPendingCallback);
    // receiveCallback for an end element, which carries nothing: the SAX handler delivers it without a record.
    void receiveEndElement();
    void appendPendingEndElement() { appendPendingRecord({ .kind = XMLPendingCallbackKind::EndElement }); }
    void handleStartDocument(String version, String encoding, int standalone);
    void replayPendingCallbacks();
    void appendPendingRecord(XMLPendingCallback record) { m_pendingRecords.append(WTF::move(record)); }

    void initializeParserContext(const UTF8CString& chunk = UTF8CString());
    void flushDeferredEntityDeclarations();
    uint64_t computeTransitiveEntityReferenceCount(const AtomString& name, const HashMap<AtomString, String>& entityContents, HashSet<AtomString>& visiting);

    // The node stack. m_ownedCurrentNode holds the current node (null while it is the document, which the parser does
    // not retain) and m_currentNodeStack the owned nodes above it, so no node is referenced or released by hand.
    void pushCurrentNode(ContainerNode&);
    void appendCurrentNode(ContainerNode&);
    void popCurrentNode();
    void clearCurrentNodeStack();
    unsigned currentNodeDepth() const { return m_currentNodeStack.size(); }
    ContainerNode* currentNode() const { return m_currentNode.get(); }

    // The tree changes the parser makes: ContainerNode::parserAppendChild can make a cycle when the child is an ancestor
    // of the parent, so nothing else can call these. The parent stays alive while the append runs a mutation event.
    static void appendParsedChild(ContainerNode& parent, Node& child);

    // handleError, with the message and one-based position by value.
    void reportError(XMLErrors::Type, String message, int line, int column);
    // handleError for a held-back error, which is reported even when the document is gone since (a script removed the
    // frame): reportError returns then, which would drop the error and with it the parser error block.
    void reportReplayedError(XMLErrors::Type, String message, int line, int column);

    // The held-back callbacks, taken one record at a time.
    XMLPendingCallback takePendingRecord() { RELEASE_ASSERT(!m_pendingRecords.isEmpty()); return m_pendingRecords.takeFirst(); }
    bool hasPendingRecord() const { return !m_pendingRecords.isEmpty(); }

    // Runs the script an element that has just ended holds, or starts loading it. Returns false when the script
    // detached this parser, in which case the caller returns without popping the node.
    bool runElementScript(Element&);

    // The region held open around creating a custom element in startElement: dynamic markup insertion throws, and
    // reactions are queued until it ends. Enter, arm and leave must be paired by the caller: enter with a region
    // open, arm without one (or twice) and leave without one trap, and the SAX handlers and the destructor check
    // that none is left open.
    void enterCustomElementRegion(Document&);
    void armCustomElementReactions(Document&);
    void leaveCustomElementRegion();
#if ENABLE(XSLT)
    void installTransformSource();
#endif

    // Ends the current element: the caller holds a protector, as the script this can run may detach the parser.
    void finishCurrentElement();

    // What the callbacks read and set of the parser's state.
    bool isParserPaused() const { return m_parserPaused; }
    bool isParsingFragment() const { return m_parsingFragment; }
    bool isInFrameView() const { return m_isInFrameView == IsInFrameView::Yes; }
    bool scriptingContentAllowed() const { return scriptingContentIsAllowed(parserContentPolicy()); }
    // Whether a script element the parser is not going to run is marked already started.
    bool marksInertScriptsAlreadyStarted() const { return !parserContentPolicy().contains(ParserContentPolicy::DoNotMarkAlreadyStarted); }
    // Whether the first element has been seen, and from now on it has.
    bool markFirstElementSeen() { return !std::exchange(m_sawFirstElement, true); }
    void recordScriptStartPosition() { m_scriptStartPosition = textPosition(); }
    // The namespace of an element in a fragment that names none: the nearest ancestor's, else the fragment's default.
    AtomString fragmentNamespaceURI(const AtomString& prefix, bool declaresDefaultNamespace) const;
    void noteProcessingInstruction(bool isCSS, bool isXSL);
    void appendBufferedCharacters(String);

    void insertErrorMessageBlock();

    void createLeafTextNode();
    bool updateLeafTextNode();

    void doWrite(String&&);
    void doEnd();

    // append's state, by value, for appendSource.
    void appendSource(String);
    void didChangeStyleSheetEnvironment();
    bool sawXSLTransform() const { return m_sawXSLTransform; }
    bool sawFirstElement() const { return m_sawFirstElement; }
    void appendOriginalSource(String source) { m_originalSourceForTransform.append(source); }
    void appendPendingSource(String source) { m_pendingSrc.append(source); }
    xmlParserCtxtPtr context() const { return m_context ? m_context->context() : nullptr; };

    IsInFrameView m_isInFrameView { IsInFrameView::No };

    SegmentedString m_originalSourceForTransform;

    RefPtr<XMLParserContext> m_context;
    Vector<xmlChar> m_bufferedText;

    WeakPtr<ContainerNode, WeakPtrImplWithEventTargetData> m_currentNode;
    RefPtr<ContainerNode> m_ownedCurrentNode;
    Vector<RefPtr<ContainerNode>> m_currentNodeStack;
    Deque<XMLPendingCallback> m_pendingRecords;

    std::unique_ptr<XMLCustomElementRegion> m_customElementRegion;

    RefPtr<Text> m_leafTextNode;

    bool m_sawError { false };
    bool m_sawCSS { false };
    bool m_sawXSLTransform { false };
    bool m_sawFirstElement { false };
    bool m_isXHTMLDocument { false };
    bool m_parserPaused { false };
    bool m_requestingScript { false };
    bool m_finishCalled { false };

    const uint64_t m_maxEntityExpansionCount;

    struct DeferredEntityDeclaration {
        String name;
        int type;
        String publicId;
        String systemId;
        String content;
    };
    Vector<DeferredEntityDeclaration> m_deferredEntityDeclarations;
    bool m_deferredEntityDeclarationsFlushed { false };
    HashMap<AtomString, uint64_t> m_entityTransitiveReferenceCounts;

    const std::unique_ptr<XMLErrors> m_xmlErrors;

    RefPtr<PendingScript> m_pendingScript;
    RefPtr<PendingScript> m_scriptWaitingForStylesheets;
    TextPosition m_scriptStartPosition;

    bool m_parsingFragment { false };

    HashMap<AtomString, AtomString> m_prefixToNamespaceMap;
    AtomString m_defaultNamespaceURI;

    SegmentedString m_pendingSrc;
};

#if ENABLE(XSLT)
xmlDocPtr xmlDocPtrForString(CachedResourceLoader&, const String& source, const String& url);
#endif

xmlParserInputPtr externalEntityLoader(const char* url, const char* id, xmlParserCtxtPtr);
void initializeXMLParser();

std::optional<HashMap<String, String>> parseAttributes(CachedResourceLoader&, const String&);

} // namespace WebCore
