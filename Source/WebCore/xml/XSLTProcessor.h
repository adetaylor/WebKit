/*
 * This file is part of the XSL implementation.
 *
 * Copyright (C) 2004, 2007, 2008 Apple, Inc. All rights reserved.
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

#if ENABLE(XSLT)

#include "Node.h"
#include "XSLStyleSheet.h"
#include <libxml/xmlversion.h>
#include <wtf/HashMap.h>
#include <wtf/SwiftBridging.h>
#include <wtf/text/StringHash.h>

// Forward declaration: the libxml2 headers are not importable by Swift on every port.
struct _xmlError;
typedef struct _xmlError xmlError;

namespace WebCore {

class Document;
class DocumentFragment;
class LocalFrame;

class SWIFT_PRIVATE_FILEID("WebCore/XSLTProcessor.swift") XSLTProcessor : public RefCounted<XSLTProcessor> {
public:
    static Ref<XSLTProcessor> create() { return adoptRef(*new XSLTProcessor); }
    WEBCORE_EXPORT ~XSLTProcessor();

    void setXSLStyleSheet(RefPtr<XSLStyleSheet>&& styleSheet) { m_stylesheet = WTF::move(styleSheet); }
    WEBCORE_EXPORT bool transformToString(Node& source, String& resultMIMEType, String& resultString, String& resultEncoding);
    WEBCORE_EXPORT Ref<Document> createDocumentFromSource(const String& source, const String& sourceEncoding, const String& sourceMIMEType, Node* sourceNode, LocalFrame*);

    // DOM methods
    void importStylesheet(Ref<Node>&& style)
    {
        m_stylesheetRootNode = WTF::move(style);
    }
    WEBCORE_EXPORT RefPtr<DocumentFragment> transformToFragment(Document& callerDocument, Node& source, Document& ouputDocument);
    WEBCORE_EXPORT RefPtr<Document> transformToDocument(Document& callerDocument, Node& source);

    WEBCORE_EXPORT void setParameter(const String& namespaceURI, const String& localName, const String& value);
    WEBCORE_EXPORT String getParameter(const String& namespaceURI, const String& localName) const;
    WEBCORE_EXPORT void removeParameter(const String& namespaceURI, const String& localName);
    void clearParameters() { m_parameters.clear(); }

    WEBCORE_EXPORT void reset();

#if LIBXML_VERSION >= 21200
    static void parseErrorFunc(void* userData, const xmlError*);
#else
    static void parseErrorFunc(void* userData, xmlError*);
#endif
    NODELETE static void genericErrorFunc(void* userData, const char* msg, ...);
    
    // Only for libXSLT callbacks
    XSLStyleSheet* xslStylesheet() const { return m_stylesheet.get(); }

    using ParameterMap = HashMap<String, String>;

private:
    XSLTProcessor() = default;

    // Implemented in XSLTProcessor.swift, which matches only a member taking its parameters by value: the exported
    // members above forward to these.
    void setParameterValue(String localName, String value);
    String parameterValue(String localName) const;
    void removeParameterValue(String localName);
    // FIXME: Remove when Swift can call HashMap::set.
    void setParameterEntry(String localName, String value) { m_parameters.set(WTF::move(localName), WTF::move(value)); }

    RefPtr<XSLStyleSheet> m_stylesheet;
    RefPtr<Node> m_stylesheetRootNode;
    ParameterMap m_parameters;
};

} // namespace WebCore

#endif // ENABLE(XSLT)
