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

// What the Swift page serializer policy reads of the DOM and the document, and its entry. Each read takes a Node, answers
// for the node's own type (false, a null RefPtr or a null string when it is of another), and returns by value. They
// hold no logic: a condition the policy tests is read piece by piece and tested in Swift.
// Swift imports this header as WebCore_Private.Core.MarkupPageReads.
// FIXME: Remove this header when PageSerializer is Swift.

#include <WebCore/BlankFrameURLs.h>
#include <WebCore/DocumentInlines.h>
#include <WebCore/ElementInlines.h>
#include <WebCore/HTMLFrameOwnerElement.h>
#include <WebCore/HTMLNames.h>
#include <WebCore/HTMLObjectElement.h>
#include <WebCore/LocalFrameInlines.h>
#include <WebCore/MarkupSerializationTypes.h>
#include <WebCore/Node.h>
#include <wtf/RefPtr.h>
#include <wtf/URL.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// An element the page serializer leaves out: script and noscript, and a meta that specifies a charset (the serializer
// writes its own). The meta's attributes are parsed by HTMLMetaCharsetParser, so the read is defined in PageSerializer.cpp.
inline bool pageIsScriptOrNoscriptElement(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && (element->hasTagName(HTMLNames::scriptTag) || element->hasTagName(HTMLNames::noscriptTag));
}
bool pageIsCharsetSpecifyingMeta(const Node&);

inline bool pageIsHeadElement(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasTagName(HTMLNames::headTag);
}

// The same reads for a node's parent element (false when the parent is not an element).
inline bool pageHasParentElement(const Node& node)
{
    return node.parentElement();
}

inline bool pageParentIsScriptOrNoscriptElement(const Node& node)
{
    auto* parent = node.parentElement();
    return parent && pageIsScriptOrNoscriptElement(*parent);
}

bool pageParentIsCharsetSpecifyingMeta(const Node&);

// The node's document.
inline String pageDocumentCharset(const Node& node)
{
    return node.document().charset();
}

inline bool pageDocumentIsXMLDocument(const Node& node)
{
    return node.document().isXMLDocument();
}

inline bool pageDocumentIsXMLStandalone(const Node& node)
{
    return node.document().xmlStandalone();
}

inline String pageDocumentXMLVersion(const Node& node)
{
    return node.document().xmlVersion();
}

// A frame owner element: its content frame when that is a local frame, the URL of the frame's document, and the
// attribute that names the frame's URL (data on an object, src on the others).
inline LocalFrame* pageLocalContentFrame(const Node& node)
{
    auto* frameOwner = dynamicDowncast<HTMLFrameOwnerElement>(node);
    return frameOwner ? dynamicDowncast<LocalFrame>(frameOwner->contentFrame()) : nullptr;
}

inline bool pageFrameOwnerHasLocalFrame(const Node& node) { return pageLocalContentFrame(node); }

inline bool pageContentFrameURLIsValid(const Node& node)
{
    auto* frame = pageLocalContentFrame(node);
    return frame && frame->document()->url().isValid();
}

inline bool pageContentFrameURLProtocolIsAbout(const Node& node)
{
    auto* frame = pageLocalContentFrame(node);
    return frame && frame->document()->url().protocolIsAbout();
}

inline bool pageFrameOwnerIsObject(const Node& node)
{
    return is<HTMLObjectElement>(node);
}

// The made-up URL of the blank frame in a frame owner, the same one PageSerializer::urlForBlankFrame gives it.
inline String pageBlankFrameURLString(BlankFrameURLs& blankFrameURLs, const Node& node)
{
    auto* frame = pageLocalContentFrame(node);
    return frame ? blankFrameURLs.urlForBlankFrame(frame).string() : String();
}

} // namespace WebCore

// Implemented in PageSerializerMarkup.swift, which matches only a global declaration. The markup of a frame's document
// for PageSerializer: the subtree of `documentElement`, with the nodes it serialized in the result.
WebCore::MarkupSerializationResult serializePageFrameMarkup(const WebCore::Node& documentElement, WebCore::BlankFrameURLs&);
