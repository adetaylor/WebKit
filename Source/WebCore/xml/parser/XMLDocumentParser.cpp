/*
 * Copyright (C) 2000 Peter Kelly (pmk@post.com)
 * Copyright (C) 2005-2017 Apple Inc. All rights reserved.
 * Copyright (C) 2006 Alexey Proskuryakov (ap@webkit.org)
 * Copyright (C) 2007 Samuel Weinig (sam@webkit.org)
 * Copyright (C) 2008 Nokia Corporation and/or its subsidiary(-ies)
 * Copyright (C) 2008 Holger Hans Peter Freyther
 * Copyright (C) 2008 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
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
 */

#include "config.h"
#include "XMLDocumentParser.h"

#include "CDATASection.h"
#include "Comment.h"
#include "CommonAtomStrings.h"
#include "Document.h"
#include "DocumentType.h"
#include "FrameLoader.h"
#include "HTMLLinkElement.h"
#include "HTMLNames.h"
#include "HTMLStyleElement.h"
#include "ImageLoader.h"
#include "LocalFrame.h"
#include "LocalFrameView.h"
#include "PendingScript.h"
#include "ProcessingInstruction.h"
#include "ResourceError.h"
#include "ResourceRequest.h"
#include "ResourceResponse.h"
#include "SVGElementTypeHelpers.h"
#include "SVGForeignObjectElement.h"
#include "SVGNames.h"
#include "SVGStyleElement.h"
#include "ScriptElement.h"
#include "ScriptSourceCode.h"
#include "StyleDocumentScope.h"
#include "TextResourceDecoder.h"
#include "XMLNSNames.h"
#include <wtf/Ref.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/Threading.h>
#include <wtf/Vector.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(XMLDocumentParser);

using namespace HTMLNames;

void XMLDocumentParser::appendCurrentNode(ContainerNode& node)
{
    ASSERT(m_currentNode);
    m_currentNodeStack.append(std::exchange(m_ownedCurrentNode, &node != document() ? RefPtr { &node } : nullptr));
    m_currentNode = &node;
}

void XMLDocumentParser::appendParsedChild(ContainerNode& parent, Node& child)
{
    protect(parent)->parserAppendChild(child);
}

void XMLDocumentParser::popCurrentNode()
{
    if (!m_currentNode)
        return;
    ASSERT(m_currentNodeStack.size());

    m_ownedCurrentNode = m_currentNodeStack.takeLast();
    m_currentNode = m_ownedCurrentNode ? m_ownedCurrentNode.get() : document();
}

void XMLDocumentParser::clearCurrentNodeStack()
{
    m_ownedCurrentNode = nullptr;
    m_currentNode = nullptr;
    m_leafTextNode = nullptr;
    // Release the innermost node first, as a parser that aborted holds them all.
    while (!m_currentNodeStack.isEmpty())
        m_currentNodeStack.removeLast();
}

void XMLDocumentParser::insert(SegmentedString&&)
{
    ASSERT_NOT_REACHED();
}

void XMLDocumentParser::append(RefPtr<StringImpl>&& inputSource)
{
    appendSource(String { WTF::move(inputSource) });
}

void XMLDocumentParser::handleError(XMLErrors::Type type, const char* m, TextPosition position)
{
    if (!m_xmlErrors)
        lazyInitialize(m_xmlErrors, makeUnique<XMLErrors>(*protect(document())));
    m_xmlErrors->handleError(type, m, position);
    if (type != XMLErrors::Type::Warning)
        m_sawError = true;
    if (type == XMLErrors::Type::Fatal)
        stopParsing();
}

void XMLDocumentParser::reportError(XMLErrors::Type type, String message, int line, int column)
{
    if (!document())
        return;
    auto utf8 = makeUTF8CString(message);
    handleError(type, utf8.legacyCStringPointer(), TextPosition(OrdinalNumber::fromOneBasedInt(line), OrdinalNumber::fromOneBasedInt(column)));
}

void XMLDocumentParser::reportReplayedError(XMLErrors::Type type, String message, int line, int column)
{
    // handleError needs a document only to make the first XMLErrors, which there is nothing to add to without one.
    if (!m_xmlErrors && !document())
        return;
    auto utf8 = makeUTF8CString(message);
    handleError(type, utf8.legacyCStringPointer(), TextPosition(OrdinalNumber::fromOneBasedInt(line), OrdinalNumber::fromOneBasedInt(column)));
}

void XMLDocumentParser::createLeafTextNode()
{
    if (m_leafTextNode)
        return;

    ASSERT(m_bufferedText.size() == 0);
    ASSERT(!m_leafTextNode);
    m_leafTextNode = Text::create(protect(m_currentNode->document()), String { emptyString() });
    if (RefPtr currentNode = m_currentNode.get())
        currentNode->parserAppendChild(*protect(m_leafTextNode));
}

bool XMLDocumentParser::updateLeafTextNode()
{
    if (isStopped())
        return false;

    if (!m_leafTextNode)
        return true;

    if (isXHTMLDocument()) {
        StringBuilder buffer;
        protect(m_leafTextNode)->parserAppendData(String::fromUTF8(m_bufferedText.span()), buffer);
    } else {
        // This operation might fire mutation event, see below.
        protect(m_leafTextNode)->appendData(String::fromUTF8(m_bufferedText.span()));
    }
    m_bufferedText = { };

    m_leafTextNode = nullptr;

    // Hence, we need to check again whether the parser is stopped, since mutation
    // event handlers executed by appendData might have detached this parser.
    return !isStopped();
}

void XMLDocumentParser::detach()
{
    m_scriptWaitingForStylesheets = nullptr;
    clearCurrentNodeStack();
    ScriptableDocumentParser::detach();
}

void XMLDocumentParser::didChangeStyleSheetEnvironment()
{
    protect(document()->styleScope())->didChangeStyleSheetEnvironment();
}

void XMLDocumentParser::finish()
{
    // FIXME: We should ASSERT(!m_parserStopped) here, since it does not
    // makes sense to call any methods on DocumentParser once it's been stopped.
    // However, FrameLoader::stop calls DocumentParser::finish unconditionally.

    Ref<XMLDocumentParser> protectedThis(*this);

    if (m_parserPaused)
        m_finishCalled = true;
    else
        end();
}

void XMLDocumentParser::insertErrorMessageBlock()
{
    ASSERT(m_xmlErrors);
    m_xmlErrors->insertErrorMessageBlock();
}

void XMLDocumentParser::notifyFinished(PendingScript& pendingScript)
{
    ASSERT(&pendingScript == m_pendingScript.get());

    // JavaScript can detach this parser, make sure it's kept alive even if detached.
    Ref<XMLDocumentParser> protectedThis(*this);

    m_pendingScript = nullptr;
    pendingScript.clearClient();

    pendingScript.element().executePendingScript(pendingScript);

    if (!isDetached() && !m_requestingScript)
        resumeParsing();
}

bool XMLDocumentParser::hasScriptsWaitingForStylesheets() const
{
    return !!m_scriptWaitingForStylesheets;
}

void XMLDocumentParser::executeScriptsWaitingForStylesheets()
{
    ASSERT(!isDetached());

    RefPtr document = this->document();
    if (document->styleScope().hasPendingSheets())
        return;

    ASSERT(m_scriptWaitingForStylesheets);

    RefPtr pendingScript = std::exchange(m_scriptWaitingForStylesheets, nullptr);
    if (!pendingScript)
        return;

    pendingScript->element().executePendingScript(*pendingScript);

    if (!isDetached() && !m_requestingScript)
        resumeParsing();
}

void XMLDocumentParser::pauseParsing()
{
    ASSERT(!m_parserPaused);

    if (m_parsingFragment)
        return;

    m_parserPaused = true;
}

} // namespace WebCore
