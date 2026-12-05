/*
 * Copyright (C) 2015-2025 Apple Inc. All rights reserved.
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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(CONTENT_EXTENSIONS)

#include <WebCore/ContentExtensionsSwiftTypes.h>
#include <WebCore/StyleSheetContents.h>
#include <wtf/ObjectIdentifier.h>
#include <wtf/Ref.h>
#include <wtf/RefCounted.h>
#include <wtf/RefPtr.h>
#include <wtf/SwiftBridging.h>

namespace WebCore {

namespace ContentExtensions {

class CompiledContentExtension;
class ContentExtensionMatchingData;

// Swift holds a ContentExtension only by strong references, counted by ref() and deref(). The count is not atomic, so
// Swift does not treat the type as Sendable, and uses each one only on the thread of the ContentRuleListCollection that
// holds it; ContentRuleListCollection::isolatedCopy() moves the references to another thread, leaving none behind.
class SWIFT_PRIVATE_FILEID("WebCore/ContentExtension.swift") ContentExtension : public RefCounted<ContentExtension> {
public:
    enum class ShouldCompileCSS : bool { No, Yes };
    WEBCORE_EXPORT static Ref<ContentExtension> create(const String& identifier, Ref<CompiledContentExtension>&&, URL&&, ShouldCompileCSS);

    const String& identifier() const LIFETIME_BOUND { return m_identifier; }
    const URL& extensionBaseURL() const LIFETIME_BOUND { return m_extensionBaseURL; }
    const CompiledContentExtension& compiledExtension() const { return m_compiledExtension.get(); }
    NODELETE StyleSheetContents* globalDisplayNoneStyleSheet();
    const Vector<uint64_t>& universalActions() const LIFETIME_BOUND { return m_universalActions; }

    // Tells this object from any other, as a collection's Swift matchers do: never reused, unlike an address.
    uint64_t swiftKey() const { return m_swiftKey.toUInt64(); }

    // What the Swift global display-none style sheet reads of this list, outside any collection: its collectionKey()
    // is 0, which no collection's key is.
    inline ContentExtensionMatchingData matchingData();

private:
    ContentExtension(const String& identifier, Ref<CompiledContentExtension>&&, URL&&);
    ActionLocations actionsMatchingEverything();
    GlobalDisplayNoneSelectors globalDisplayNoneSelectors();

    String m_identifier;
    const Ref<CompiledContentExtension> m_compiledExtension;
    URL m_extensionBaseURL;

    const RefPtr<StyleSheetContents> m_globalDisplayNoneStyleSheet;
    void compileGlobalDisplayNoneStyleSheet();

    Vector<uint64_t> m_universalActions;
    AtomicObjectIdentifier<ContentExtension> m_swiftKey { AtomicObjectIdentifier<ContentExtension>::generate() };
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

// What a rule-list collection's Swift matcher reads of a list, and the keys of its matchers. It is a value type because
// Swift reads a std::span accessor of CompiledContentExtension, a foreign reference type, as a std::span rather than a
// Span, and a const Vector& accessor of ContentExtension as an UnsafePointer.
// FIXME: Read these from ContentExtension when Swift reads a foreign reference type's accessors as Spans.
class ContentExtensionMatchingData {
public:
    ContentExtensionMatchingData(ContentExtension& contentExtension, uint64_t collectionKey)
        : m_contentExtension(contentExtension)
        , m_collectionKey(collectionKey)
    {
    }

    uint64_t collectionKey() const { return m_collectionKey; }
    uint64_t contentExtensionKey() const { return m_contentExtension->swiftKey(); }

    std::span<const uint8_t> urlFiltersBytecode() const LIFETIME_BOUND;
    std::span<const uint8_t> topURLFiltersBytecode() const LIFETIME_BOUND;
    std::span<const uint8_t> frameURLFiltersBytecode() const LIFETIME_BOUND;
    std::span<const uint8_t> serializedActions() const LIFETIME_BOUND;
    std::span<const uint64_t> universalActions() const LIFETIME_BOUND { return m_contentExtension->universalActions().span(); }

private:
    Ref<ContentExtension> m_contentExtension;
    uint64_t m_collectionKey;
};

inline ContentExtensionMatchingData ContentExtension::matchingData()
{
    return ContentExtensionMatchingData { *this, 0 };
}

// The actions every URL matches in a rule list's URL filters bytecode, as a rule list's file is checked before it is
// used: the actions without flags on the first DFA's root.
WEBCORE_EXPORT ActionLocations actionsMatchingEverythingForURLFilters(DFABytecodeVector urlFiltersBytecode);

} // namespace ContentExtensions
} // namespace WebCore

#endif // ENABLE(CONTENT_EXTENSIONS)
