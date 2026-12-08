/*
 * Copyright (C) 2015 Apple Inc. All rights reserved.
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

#include "APIObject.h"
#include "NetworkCacheData.h"
#include <WebCore/ContentExtensionCompiler.h>
#include <WebCore/ContentExtensionParser.h>
#include <system_error>
#include <wtf/Forward.h>
#include <wtf/ObjectIdentifier.h>
#include <wtf/RefCountable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/text/WTFString.h>

namespace WebCore {
class FragmentedSharedBuffer;
}

namespace WebKit::NetworkCache {
class NetworkCacheQueue;
}

namespace API {

class ContentRuleList;

// Where a rule list file's sections are: the actions start after the header and the source, and each section
// follows the one before it.
struct ContentRuleListFileSections {
    uint64_t headerAndSourceSize;
    uint64_t actionsSize;
    uint64_t urlFiltersBytecodeSize;
    uint64_t topURLFiltersBytecodeSize;
    uint64_t frameURLFiltersBytecodeSize;
};

// FIXME: (rdar://170854276) Swift cannot name a class template specialization, so this alias names the one it needs.
using ContentRuleListStoreIdentifiers = WTF::Vector<WTF::String>;

// Swift holds a ContentRuleListStore only by strong references, counted by refContentRuleListStore() and
// derefContentRuleListStore() on API::Object's count, which is atomic.
class SWIFT_PRIVATE_FILEID("WebKit/APIContentRuleListStore.swift") ContentRuleListStore final : public ObjectImpl<Object::Type::ContentRuleListStore> {
public:
    enum class Error : uint8_t {
        LookupFailed = 1,
        VersionMismatch,
        CompileFailed,
        RemoveFailed
    };

#if ENABLE(CONTENT_EXTENSIONS)
    // This should be incremented every time a functional change is made to the bytecode, file format, etc.
    // to prevent crashing while loading old data.
    // FIXME: (rdar://186743273) Make this constexpr when Swift imports a static constexpr data member.
    static const uint32_t CurrentContentRuleListFileVersion = 22;

    static ContentRuleListStore& defaultStoreSingleton();
    static Ref<ContentRuleListStore> storeWithPath(const WTF::String& storePath);

    explicit ContentRuleListStore();
    explicit ContentRuleListStore(const WTF::String& storePath);
    virtual ~ContentRuleListStore();

    void compileContentRuleList(WTF::String&& identifier, WTF::String&& json, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)>);
    void lookupContentRuleList(WTF::String&& identifier, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)>);
    void removeContentRuleList(WTF::String&& identifier, CompletionHandler<void(std::error_code)>);

    void compileContentRuleListFile(WTF::String&& filePath, WTF::String&& identifier, WTF::String&& json, WebCore::ContentExtensions::CSSSelectorsAllowed, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)>);
    void lookupContentRuleListFile(WTF::String&& filePath, WTF::String&& identifier, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)>&& completionHandler) { lookupContentRuleListFile(WTF::move(filePath), WTF::move(identifier), RuleListCallbackBox::create(WTF::move(completionHandler)).get()); }
    void removeContentRuleListFile(WTF::String&& filePath, CompletionHandler<void(std::error_code)>&& completionHandler) { removeContentRuleListFile(WTF::move(filePath), ErrorCallbackBox::create(WTF::move(completionHandler)).get()); }

    void getAvailableContentRuleListIdentifiers(CompletionHandler<void(WTF::Vector<WTF::String>)>&& completionHandler) { getAvailableContentRuleListIdentifiers(IdentifiersCallbackBox::create(WTF::move(completionHandler)).get()); }

    // Each box is made, kept and called on the main thread, and is called once.
    using RuleListCallbackBox = CompletionHandlerBox<void(RefPtr<API::ContentRuleList>, std::error_code)>;
    using ErrorCallbackBox = CompletionHandlerBox<void(std::error_code)>;
    using IdentifiersCallbackBox = CompletionHandlerBox<void(WTF::Vector<WTF::String>)>;
    using SourceCallbackBox = CompletionHandlerBox<void(WTF::String)>;

    // selectorIsValid is what contentExtensionsCheckRuleList gave for json on the main thread, empty when
    // selectors are not allowed.
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR void compileContentRuleListFile(WTF::String filePath, WTF::String identifier, WTF::String json, WebCore::ContentExtensions::CSSSelectorsAllowed, WTF::Vector<uint8_t> selectorIsValid, RuleListCallbackBox&);
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR void lookupContentRuleListFile(WTF::String filePath, WTF::String identifier, RuleListCallbackBox&);
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR void removeContentRuleListFile(WTF::String filePath, ErrorCallbackBox&);
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR void getAvailableContentRuleListIdentifiers(IdentifiersCallbackBox&);
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR void getContentRuleListSource(WTF::String filePath, SourceCallbackBox&);

    // Call the box with the store error of that value (none for 0), with the identifiers, or with the source.
    SWIFT_UNSAFE static void callWithError(ErrorCallbackBox&, uint8_t error);
    SWIFT_UNSAFE static void callWithIdentifiers(IdentifiersCallbackBox&, ContentRuleListStoreIdentifiers);
    SWIFT_UNSAFE static void callWithSource(SourceCallbackBox&, WTF::String);
    // Calls the box with the store error of storeError when it is not 0, else with the compiler's error of
    // compilerError when it is not 0, else with the rule list named identifier, made from mappedFile and its sections.
    SWIFT_UNSAFE static void callWithRuleList(RuleListCallbackBox&, uint8_t storeError, int32_t compilerError, WTF::String identifier, WebKit::NetworkCache::Data mappedFile, ContentRuleListFileSections);

    // Initializes what the CSS parser needs and checks json, whose selectors it parses, on the main thread.
    SWIFT_MAIN_ACTOR static WebCore::ContentExtensions::CheckedContentRuleList checkRuleList(WTF::String json);
    // Whether every action the URL filters' first DFA matches for every URL is inside the actions section.
    static bool actionsMatchingEverythingAreInRange(WTF::String identifier, WebKit::NetworkCache::Data fileData, ContentRuleListFileSections);
    // The file the store keeps the rule list of identifier in.
    WTF::String filePathForIdentifier(WTF::String identifier) const;
    // Writes whether source is 8-bit, as a byte, then its characters' bytes; false when a write fails.
    static bool writeSource(FileSystem::FileHandle&, const WTF::String& source);

    // WTFLogAlways of the line, for the Swift where os_log is not available.
    static void logAlways(WTF::String line);

    // FIXME: Post the reply from the Swift queue job once a WTF block can enter the main actor synchronously without
    // assumeIsolated.
    static void dispatchOnMainRunLoopForReply(uint64_t token, WebKit::NetworkCache::Data mappedFile);
    // Takes the reply the store's queue left under token and completes its request, with the rule list file the
    // job mapped, if any, in the main run loop job dispatchOnMainRunLoopForReply posted.
    SWIFT_MAIN_ACTOR static void reply(uint64_t token, WebKit::NetworkCache::Data mappedFile);

    // Keeps the queue of the store path, made for its first store, until the last store of the path releases it,
    // on the main thread: stores of one path share a queue, so their work on its files is in call order.
    SWIFT_MAIN_ACTOR static void retainQueueForStorePath(WTF::String);
    SWIFT_MAIN_ACTOR static void releaseQueueForStorePath(WTF::String);
    // A store path's serial queue, for the Swift that has no Dispatch overlay (Embedded Swift).
    static Ref<WebKit::NetworkCache::NetworkCacheQueue> makeQueue();
    uint64_t swiftKey() const { return m_swiftKey.toUInt64(); }

    // For testing only.
    void synchronousRemoveAllContentRuleLists();
    void invalidateContentRuleListVersion(WTF::String identifier);
    void corruptContentRuleListHeader(WTF::String identifier, bool usingCurrentVersion);
    void corruptContentRuleListActionsMatchingEverything(WTF::String identifier);
    void invalidateContentRuleListHeader(WTF::String identifier);
    void getContentRuleListSource(WTF::String&& identifier, CompletionHandler<void(WTF::String)>);

private:
    WTF::String defaultStorePath();

    // The rule list in the mapped rule list file data, whose sections are at sections.
    static Ref<API::ContentRuleList> createExtension(WTF::String identifier, WebKit::NetworkCache::Data, const ContentRuleListFileSections&);

    const WTF::String m_storePath;
    AtomicObjectIdentifier<ContentRuleListStore> m_swiftKey { AtomicObjectIdentifier<ContentRuleListStore>::generate() };
#endif // ENABLE(CONTENT_EXTENSIONS)
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(refContentRuleListStore, derefContentRuleListStore);

NODELETE const std::error_category& contentRuleListStoreErrorCategory();

inline std::error_code make_error_code(ContentRuleListStore::Error error)
{
    return { static_cast<int>(error), contentRuleListStoreErrorCategory() };
}

} // namespace API

#if ENABLE(CONTENT_EXTENSIONS)
// The C API's WKUserContentExtensionStoreResult for the value of a store operation's error code, 0 for no error.
uint32_t toUserContentExtensionStoreResult(int32_t errorValue);
#endif

#if !ENABLE(SWIFT_BASE_CLASS_ANNOTATIONS)
inline void refContentRuleListStore(API::ContentRuleListStore* WTF_NONNULL object)
{
    object->ref();
}

inline void derefContentRuleListStore(API::ContentRuleListStore* WTF_NONNULL object)
{
    object->deref();
}
#endif

SPECIALIZE_TYPE_TRAITS_API_OBJECT(ContentRuleListStore);

namespace std {
template<> struct is_error_code_enum<API::ContentRuleListStore::Error> : public true_type { };
}
