/*
 * Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
 * Copyright (C) 2006-2024 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "XPathResult.h"

#include "Attr.h"
#include "Document.h"
#include "ElementInlines.h"
#include "ExceptionOr.h"
#include "TreeScope.h"
#include "WebCoreOpaqueRootInlines.h"
#include "XMLNames.h"
#include "XPathEvaluator.h"
#include <JavaScriptCore/SlotVisitorMacros.h>
#include <unicode/uchar.h>
#include <wtf/Locker.h>

namespace WebCore {

XPathNameCharacterClass xpathNameCharacterClass(char16_t character)
{
    auto mask = U_GET_GC_MASK(character);
    if (mask & (U_GC_LU_MASK | U_GC_LL_MASK | U_GC_LO_MASK | U_GC_LT_MASK | U_GC_NL_MASK))
        return XPathNameCharacterClass::NameStart;
    if (mask & (U_GC_M_MASK | U_GC_LM_MASK | U_GC_ND_MASK))
        return XPathNameCharacterClass::NameContinue;
    return XPathNameCharacterClass::NotPartOfName;
}

unsigned xpathAttributeCount(const Element& element)
{
    return element.hasAttributes() ? element.attributeCount() : 0;
}

RefPtr<Attr> xpathAttrAt(Element& element, unsigned index, XPathAttrCreation creation)
{
    if (!element.elementData() || index >= element.elementData()->length())
        return nullptr;
    QualifiedName name = element.attributeAt(index).name();
    return creation == XPathAttrCreation::IfNeeded ? element.ensureAttr(name) : element.attrIfExists(name);
}

std::optional<String> xpathXMLLangAttribute(const Element& element)
{
    if (!element.hasAttributes())
        return std::nullopt;
    auto* attribute = element.findAttributeByName(XMLNames::langAttr);
    if (!attribute)
        return std::nullopt;
    return String { attribute->value() };
}

RefPtr<Element> xpathOwnerElement(const Node& node)
{
    RefPtr attr = dynamicDowncast<Attr>(node);
    return attr ? attr->ownerElement() : nullptr;
}

AtomString xpathNamespaceURI(const Node& node)
{
    return node.namespaceURI();
}

AtomString xpathLocalName(const Node& node)
{
    return node.localName();
}

AtomString xpathPrefix(const Node& node)
{
    return node.prefix();
}

RefPtr<Element> xpathElementById(const Node& contextNode, const String& id)
{
    Ref contextScope = contextNode.treeScope();
    return contextScope->getElementById(id);
}

XPathResult::~XPathResult() = default;

void XPathResult::setBoolean(bool value)
{
    m_resultType = BOOLEAN_TYPE;
    m_boolean = value;
}

void XPathResult::setNumber(double value)
{
    m_resultType = NUMBER_TYPE;
    m_number = value;
}

void XPathResult::setString(String&& value)
{
    m_resultType = STRING_TYPE;
    m_string = WTF::move(value);
}

void XPathResult::setNodeSet(Document& document, XPathResultType type, XPathNodeList&& nodes, bool isSorted)
{
    RELEASE_ASSERT(!m_document);
    m_resultType = type;
    m_nodeSetPosition = 0;
    {
        Locker locker { m_nodeSetLock };
        m_nodeSet = WTF::move(nodes.m_nodes);
        m_nodeSetIsSorted = isSorted;
    }
    lazyInitialize(m_document, Ref { document });
    m_domTreeVersion = document.domTreeVersion();
}

unsigned short XPathResult::resultType() const
{
    return m_resultType;
}

ExceptionOr<double> XPathResult::numberValue() const
{
    if (resultType() != NUMBER_TYPE)
        return Exception { ExceptionCode::TypeError };
    return m_number;
}

ExceptionOr<String> XPathResult::stringValue() const
{
    if (resultType() != STRING_TYPE)
        return Exception { ExceptionCode::TypeError };
    return String { m_string };
}

ExceptionOr<bool> XPathResult::booleanValue() const
{
    if (resultType() != BOOLEAN_TYPE)
        return Exception { ExceptionCode::TypeError };
    return m_boolean;
}

ExceptionOr<Node*> XPathResult::singleNodeValue() const
{
    if (resultType() != ANY_UNORDERED_NODE_TYPE && resultType() != FIRST_ORDERED_NODE_TYPE)
        return Exception { ExceptionCode::TypeError };

    if (resultType() == FIRST_ORDERED_NODE_TYPE) {
        XPathNodeList unsortedNodes;
        {
            Locker locker { m_nodeSetLock };
            if (m_nodeSet.isEmpty())
                return nullptr;
            if (!m_nodeSetIsSorted) {
                for (auto& node : m_nodeSet)
                    unsortedNodes.append(node);
            }
        }
        if (unsortedNodes.size()) {
            auto sortedNodes = sortedInDocumentOrder(WTF::move(unsortedNodes));
            Locker locker { m_nodeSetLock };
            m_nodeSet = WTF::move(sortedNodes.m_nodes);
            m_nodeSetIsSorted = true;
        }
    }

    auto& nodes = nodeSetOnMainThread();
    if (nodes.isEmpty())
        return nullptr;
    return nodes[0].ptr();
}

bool XPathResult::invalidIteratorState() const
{
    if (resultType() != UNORDERED_NODE_ITERATOR_TYPE && resultType() != ORDERED_NODE_ITERATOR_TYPE)
        return false;

    ASSERT(m_document);
    return m_document->domTreeVersion() != m_domTreeVersion;
}

ExceptionOr<unsigned> XPathResult::snapshotLength() const
{
    if (resultType() != UNORDERED_NODE_SNAPSHOT_TYPE && resultType() != ORDERED_NODE_SNAPSHOT_TYPE)
        return Exception { ExceptionCode::TypeError };

    return nodeSetOnMainThread().size();
}

ExceptionOr<Node*> XPathResult::iterateNext()
{
    if (resultType() != UNORDERED_NODE_ITERATOR_TYPE && resultType() != ORDERED_NODE_ITERATOR_TYPE)
        return Exception { ExceptionCode::TypeError };

    if (invalidIteratorState())
        return Exception { ExceptionCode::InvalidStateError };

    auto& nodes = nodeSetOnMainThread();
    if (m_nodeSetPosition >= nodes.size())
        return nullptr;

    return nodes[m_nodeSetPosition++].ptr();
}

ExceptionOr<Node*> XPathResult::snapshotItem(unsigned index)
{
    if (resultType() != UNORDERED_NODE_SNAPSHOT_TYPE && resultType() != ORDERED_NODE_SNAPSHOT_TYPE)
        return Exception { ExceptionCode::TypeError };

    auto& nodes = nodeSetOnMainThread();
    if (index >= nodes.size())
        return nullptr;

    return nodes[index].ptr();
}

template<typename Visitor>
void XPathResult::visitAdditionalChildrenInGCThread(Visitor& visitor)
{
    Locker locker { m_nodeSetLock };
    for (auto& node : m_nodeSet)
        addWebCoreOpaqueRoot(visitor, node.get());
}

DEFINE_VISIT_ADDITIONAL_CHILDREN_IN_GC_THREAD(XPathResult);

} // namespace WebCore
