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

// Value types for the markup serialization Swift boundary: what the C++ callers of serializeFragment() and
// serializePreservingVisualAppearance() hand the Swift serializer, and what they get back.
// Swift imports this header as WebCore_Private.Core.MarkupSerializationTypes.
// FIXME: Remove this header when the callers that pass these types are Swift.

#include <WebCore/CSSSerializationContext.h>
#include <WebCore/CSSStyleSheet.h>
#include <WebCore/MarkupExclusionRule.h>
#include <WebCore/Node.h>
#include <WebCore/ShadowRoot.h>
#include <WebCore/XMLXPathMarkupBoundaryTypes.h>
#include <wtf/HashMap.h>
#include <wtf/Ref.h>
#include <wtf/RefPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// What a caller asks the serializer to leave out or replace, and the shadow roots it asks to serialize. The serializer
// reads the roots and the rules once, at entry; it asks for a replacement URL once per URL it replaces. The vectors and
// the maps stay private, so safe Swift can only count and read them: a raw vector would let it call reserveInitialCapacity()
// or grow(). It is not Sendable, since the reference counts of its nodes are not atomic.
// FIXME: Remove this when Swift can hold these vectors and maps without an unsafe operation.
class SWIFT_NONSENDABLE MarkupSerializationInput {
public:
    MarkupSerializationInput() = default;
    MarkupSerializationInput(MarkupShadowRootVector&& shadowRoots, const MarkupExclusionRuleVector& exclusionRules)
        : m_shadowRoots(WTF::move(shadowRoots))
        , m_exclusionRules(exclusionRules)
    {
    }
    MarkupSerializationInput(MarkupShadowRootVector&& shadowRoots, const MarkupExclusionRuleVector& exclusionRules, HashMap<String, String>&& replacementURLStrings, HashMap<Ref<CSSStyleSheet>, String>&& replacementURLStringsForCSSStyleSheet)
        : m_shadowRoots(WTF::move(shadowRoots))
        , m_exclusionRules(exclusionRules)
        , m_replacesURLs(true)
        , m_serializationContext(WTF::move(replacementURLStrings), WTF::move(replacementURLStringsForCSSStyleSheet), true)
    {
    }

    unsigned shadowRootCount() const { return m_shadowRoots.size(); }
    RefPtr<ShadowRoot> shadowRootAt(unsigned index) const
    {
        RELEASE_ASSERT(index < m_shadowRoots.size());
        return m_shadowRoots[index].ptr();
    }

    unsigned exclusionRuleCount() const { return m_exclusionRules.size(); }
    AtomString exclusionRuleElementLocalName(unsigned rule) const
    {
        RELEASE_ASSERT(rule < m_exclusionRules.size());
        return m_exclusionRules[rule].elementLocalName;
    }
    unsigned exclusionRuleAttributeCount(unsigned rule) const
    {
        RELEASE_ASSERT(rule < m_exclusionRules.size());
        return m_exclusionRules[rule].attributes.size();
    }
    AtomString exclusionRuleAttributeName(unsigned rule, unsigned attribute) const
    {
        RELEASE_ASSERT(rule < m_exclusionRules.size() && attribute < m_exclusionRules[rule].attributes.size());
        return m_exclusionRules[rule].attributes[attribute].first;
    }
    AtomString exclusionRuleAttributeValue(unsigned rule, unsigned attribute) const
    {
        RELEASE_ASSERT(rule < m_exclusionRules.size() && attribute < m_exclusionRules[rule].attributes.size());
        return m_exclusionRules[rule].attributes[attribute].second;
    }

    // Whether the caller asked for URL replacement, even with no URL to replace.
    bool replacesURLs() const { return m_replacesURLs; }
    // The empty string when there is no replacement, as HashMap::get() answers.
    String replacementURLString(const String& url) const { return m_serializationContext.replacementURLStrings.get(url); }
    String replacementURLStringForStyleSheet(const CSSStyleSheet& styleSheet) const { return m_serializationContext.replacementURLStringsForCSSStyleSheet.get(styleSheet); }

    SWIFT_UNAVAILABLE_IN_SWIFT const MarkupShadowRootVector& shadowRoots() const { return m_shadowRoots; }
    SWIFT_UNAVAILABLE_IN_SWIFT const MarkupExclusionRuleVector& exclusionRules() const { return m_exclusionRules; }
    SWIFT_UNAVAILABLE_IN_SWIFT const CSS::SerializationContext& serializationContext() const { return m_serializationContext; }

private:
    MarkupShadowRootVector m_shadowRoots;
    MarkupExclusionRuleVector m_exclusionRules;
    bool m_replacesURLs { false };
    CSS::SerializationContext m_serializationContext;
};

// The markup and, when the caller asked for them, the nodes it came from, in the order they were serialized. The nodes
// stay private for the reason the input's vectors do.
class SWIFT_NONSENDABLE MarkupSerializationResult {
public:
    MarkupSerializationResult() = default;

    String markup;

    void appendNode(Node& node) { m_nodes.append(node); }
    SWIFT_UNAVAILABLE_IN_SWIFT MarkupNodeVector takeNodes() { return WTF::move(m_nodes); }

private:
    MarkupNodeVector m_nodes;
};

} // namespace WebCore
