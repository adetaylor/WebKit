/*
 * Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
 * Copyright (C) 2006, 2009 Apple Inc. All rights reserved.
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

#pragma once

#include <WebCore/Node.h>
#include <WebCore/XMLXPathMarkupBoundaryTypes.h>
#include <wtf/Lock.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>

namespace WebCore {

template<typename> class ExceptionOr;

// The nodes an XPath evaluation hands Swift and C++ to each other. It keeps its vector private, so Swift can only
// append, count and read it: a raw vector would let safe Swift call reserveInitialCapacity() or grow(). It is not
// Sendable, since the reference counts of its nodes are not atomic.
// FIXME: Remove this when Swift can hold a Vector<Ref<Node>> without an unsafe operation.
class SWIFT_NONSENDABLE XPathNodeList {
public:
    XPathNodeList() = default;

    void append(Node& node) { m_nodes.append(node); }
    void reserveCapacity(unsigned capacity) { m_nodes.reserveCapacity(capacity); }
    unsigned size() const { return m_nodes.size(); }
    RefPtr<Node> at(unsigned index) const
    {
        RELEASE_ASSERT(index < m_nodes.size());
        return m_nodes[index].ptr();
    }

private:
    friend class XPathResult;

    MarkupNodeVector m_nodes;
};

class SWIFT_PRIVATE_FILEID("WebCore/XPathExpression.swift") XPathResult : public RefCounted<XPathResult> {
public:
    enum XPathResultType {
        ANY_TYPE = 0,
        NUMBER_TYPE = 1,
        STRING_TYPE = 2,
        BOOLEAN_TYPE = 3,
        UNORDERED_NODE_ITERATOR_TYPE = 4,
        ORDERED_NODE_ITERATOR_TYPE = 5,
        UNORDERED_NODE_SNAPSHOT_TYPE = 6,
        ORDERED_NODE_SNAPSHOT_TYPE = 7,
        ANY_UNORDERED_NODE_TYPE = 8,
        FIRST_ORDERED_NODE_TYPE = 9
    };

    static Ref<XPathResult> create() { return adoptRef(*new XPathResult); }
    WEBCORE_EXPORT ~XPathResult();

    NODELETE WEBCORE_EXPORT unsigned short resultType() const;

    WEBCORE_EXPORT ExceptionOr<double> numberValue() const;
    WEBCORE_EXPORT ExceptionOr<String> stringValue() const;
    WEBCORE_EXPORT ExceptionOr<bool> booleanValue() const;
    WEBCORE_EXPORT ExceptionOr<Node*> singleNodeValue() const;

    NODELETE WEBCORE_EXPORT bool invalidIteratorState() const;
    WEBCORE_EXPORT ExceptionOr<unsigned> snapshotLength() const;
    WEBCORE_EXPORT ExceptionOr<Node*> iterateNext();
    WEBCORE_EXPORT ExceptionOr<Node*> snapshotItem(unsigned index);

    template<typename Visitor>
    void visitAdditionalChildrenInGCThread(Visitor&);

private:
    XPathResult() = default;

    // The setters XPathExpression.swift fills a result through, each called at most once per result.
    void setBoolean(bool);
    void setNumber(double);
    void setString(String&&);
    void setNodeSet(Document&, XPathResultType, XPathNodeList&&, bool isSorted);

    // Implemented in XPathExpression.swift.
    static XPathNodeList sortedInDocumentOrder(XPathNodeList);

    // The nodes are written under m_nodeSetLock, on the main thread alone, and the GC thread only reads them under the lock.
    // A reader on the main thread cannot meet a write, so it reads them here without the lock.
    SWIFT_UNAVAILABLE_IN_SWIFT const Vector<Ref<Node>>& nodeSetOnMainThread() const WTF_IGNORES_THREAD_SAFETY_ANALYSIS { return m_nodeSet; }

    // Nothing in Swift reads or writes these: the C++ members alone take m_nodeSetLock and keep the fields consistent.
    SWIFT_UNAVAILABLE_IN_SWIFT double m_number { 0 };
    SWIFT_UNAVAILABLE_IN_SWIFT bool m_boolean { false };
    SWIFT_UNAVAILABLE_IN_SWIFT String m_string;
    SWIFT_UNAVAILABLE_IN_SWIFT unsigned m_nodeSetPosition { 0 };
    SWIFT_UNAVAILABLE_IN_SWIFT mutable Lock m_nodeSetLock;
    SWIFT_UNAVAILABLE_IN_SWIFT mutable Vector<Ref<Node>> m_nodeSet WTF_GUARDED_BY_LOCK(m_nodeSetLock);
    SWIFT_UNAVAILABLE_IN_SWIFT mutable bool m_nodeSetIsSorted WTF_GUARDED_BY_LOCK(m_nodeSetLock) { false };
    SWIFT_UNAVAILABLE_IN_SWIFT unsigned short m_resultType { ANY_TYPE };
    SWIFT_UNAVAILABLE_IN_SWIFT RefPtr<Document> m_document;
    SWIFT_UNAVAILABLE_IN_SWIFT uint64_t m_domTreeVersion { 0 };
};

} // namespace WebCore
