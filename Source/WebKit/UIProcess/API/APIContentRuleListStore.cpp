/*
 * Copyright (C) 2015-2022 Apple Inc. All rights reserved.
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

#include "config.h"
#include "APIContentRuleListStore.h"

#include <wtf/text/TextStream.h>

#if ENABLE(CONTENT_EXTENSIONS)

#include "APIContentRuleList.h"
#include "Logging.h"
#include "NetworkCacheData.h"
#include "NetworkCacheStorageIO.h"
#include "WebCompiledContentRuleList.h"
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/ContentExtension.h>
#include <WebCore/ContentExtensionCompiler.h>
#include <WebCore/ContentExtensionError.h>
#include <WebCore/ContentExtensionParser.h>
#include <WebCore/QualifiedName.h>
#include <WebCore/SharedBuffer.h>
#include <WebCore/SharedMemory.h>
#include <string>
#include <wtf/Borrow.h>
#include <wtf/CompletionHandler.h>
#include <wtf/CrossThreadCopier.h>
#include <wtf/FileHandle.h>
#include <wtf/FileSystem.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/RunLoop.h>
#include <wtf/StdLibExtras.h>
#include <wtf/text/MakeString.h>

namespace API {
using namespace WebKit::NetworkCache;
using namespace FileSystem;

static WTF::String resolvedStorePath(const WTF::String& storePath)
{
    makeAllDirectories(storePath);
    return realPath(storePath);
}

ContentRuleListStore& ContentRuleListStore::defaultStoreSingleton()
{
    static NeverDestroyed<Ref<ContentRuleListStore>> defaultStore = adoptRef(*new ContentRuleListStore);
    return defaultStore->get();
}

Ref<ContentRuleListStore> ContentRuleListStore::storeWithPath(const WTF::String& storePath)
{
    return adoptRef(*new ContentRuleListStore(storePath));
}

ContentRuleListStore::ContentRuleListStore()
    : ContentRuleListStore(defaultStorePath())
{
}

ContentRuleListStore::ContentRuleListStore(const WTF::String& storePath)
    : m_storePath(resolvedStorePath(storePath))
{
    retainQueueForStorePath(m_storePath);
}

ContentRuleListStore::~ContentRuleListStore()
{
    releaseQueueForStorePath(m_storePath);
}

static constexpr auto constructedPathPrefix { "ContentRuleList-"_s };

static WTF::String constructedPath(const WTF::String& base, const WTF::String& identifier)
{
    RELEASE_ASSERT(!base.isEmpty());
    return pathByAppendingComponent(base, makeString(constructedPathPrefix, encodeForFileName(identifier)));
}

bool ContentRuleListStore::writeSource(FileHandle& fileHandle, const WTF::String& source)
{
    bool is8Bit = source.is8Bit();
    auto sourceBytes = is8Bit ? byteCast<uint8_t>(source.span8()) : asBytes(source.span16());
    return fileHandle.write(asByteSpan(is8Bit)) && fileHandle.write(sourceBytes);
}

Ref<API::ContentRuleList> ContentRuleListStore::createExtension(WTF::String identifier, WebKit::NetworkCache::Data data, const ContentRuleListFileSections& sections)
{
    auto sharedMemory = data.tryCreateSharedMemory();

    // Content extensions are always compiled to files, and at this point the file
    // has been already mapped, therefore tryCreateSharedMemory() cannot fail.
    RELEASE_ASSERT(sharedMemory);

    const size_t actionsOffset = sections.headerAndSourceSize;
    const size_t urlFiltersOffset = actionsOffset + sections.actionsSize;
    const size_t topURLFiltersOffset = urlFiltersOffset + sections.urlFiltersBytecodeSize;
    const size_t frameURLFiltersOffset = topURLFiltersOffset + sections.topURLFiltersBytecodeSize;

    auto compiledContentRuleListData = WebKit::WebCompiledContentRuleListData(
        WTF::move(identifier),
        sharedMemory.releaseNonNull(),
        actionsOffset,
        sections.actionsSize,
        urlFiltersOffset,
        sections.urlFiltersBytecodeSize,
        topURLFiltersOffset,
        sections.topURLFiltersBytecodeSize,
        frameURLFiltersOffset,
        sections.frameURLFiltersBytecodeSize
    );

    RefPtr compiledContentRuleList = WebKit::WebCompiledContentRuleList::create(WTF::move(compiledContentRuleListData));
    ASSERT(compiledContentRuleList);
    return API::ContentRuleList::create(compiledContentRuleList.releaseNonNull(), WTF::move(data));
}

void ContentRuleListStore::lookupContentRuleList(WTF::String&& identifier, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)> completionHandler)
{
    auto filePath = constructedPath(m_storePath, identifier);
    lookupContentRuleListFile(WTF::move(filePath), WTF::move(identifier), WTF::move(completionHandler));
}

void ContentRuleListStore::compileContentRuleList(WTF::String&& identifier, WTF::String&& json, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)> completionHandler)
{
    auto filePath = constructedPath(m_storePath, identifier);
    compileContentRuleListFile(WTF::move(filePath), WTF::move(identifier), WTF::move(json), WebCore::ContentExtensions::CSSSelectorsAllowed::Yes, WTF::move(completionHandler));
}

void ContentRuleListStore::compileContentRuleListFile(WTF::String&& filePath, WTF::String&& identifier, WTF::String&& json, WebCore::ContentExtensions::CSSSelectorsAllowed cssSelectorsAllowed, CompletionHandler<void(RefPtr<API::ContentRuleList>, std::error_code)> completionHandler)
{
    ASSERT(RunLoop::isMain());

    // The CSS parser runs on the main thread, so a rule list that allows selectors is checked here and compiled
    // on the work queue from the selector results.
    Vector<uint8_t> selectorIsValid;
    if (cssSelectorsAllowed == WebCore::ContentExtensions::CSSSelectorsAllowed::Yes) {
        auto checked = checkRuleList(json);
        if (checked.error != WebCore::ContentExtensions::ContentExtensionError::None)
            return completionHandler(nullptr, checked.error);
        selectorIsValid = WTF::move(checked.selectorIsValid);
    }

    compileContentRuleListFile(WTF::move(filePath), WTF::move(identifier), WTF::move(json), cssSelectorsAllowed, WTF::move(selectorIsValid), RuleListCallbackBox::create(WTF::move(completionHandler)).get());
}

void ContentRuleListStore::removeContentRuleList(WTF::String&& identifier, CompletionHandler<void(std::error_code)> completionHandler)
{
    auto filePath = constructedPath(m_storePath, identifier);
    removeContentRuleListFile(WTF::move(filePath), WTF::move(completionHandler));
}

void ContentRuleListStore::callWithError(ErrorCallbackBox& completionHandler, uint8_t error)
{
    if (!error)
        return completionHandler({ });
    completionHandler(static_cast<Error>(error));
}

void ContentRuleListStore::callWithIdentifiers(IdentifiersCallbackBox& completionHandler, ContentRuleListStoreIdentifiers identifiers)
{
    completionHandler(WTF::move(identifiers));
}

void ContentRuleListStore::callWithSource(SourceCallbackBox& completionHandler, WTF::String source)
{
    completionHandler(WTF::move(source));
}

void ContentRuleListStore::logAlways(WTF::String line)
{
    SAFE_WTFLOGALWAYS("%s", makeUTF8CString(line));
}

void ContentRuleListStore::callWithRuleList(RuleListCallbackBox& completionHandler, uint8_t storeError, int32_t compilerError, WTF::String identifier, WebKit::NetworkCache::Data mappedFile, ContentRuleListFileSections sections)
{
    if (storeError)
        return completionHandler(nullptr, static_cast<Error>(storeError));
    if (compilerError)
        return completionHandler(nullptr, static_cast<WebCore::ContentExtensions::ContentExtensionError>(compilerError));
    completionHandler(createExtension(WTF::move(identifier), WTF::move(mappedFile), sections), { });
}

WebCore::ContentExtensions::CheckedContentRuleList ContentRuleListStore::checkRuleList(WTF::String json)
{
    WebCore::initializeCommonAtomStrings();
    WebCore::QualifiedName::init();
    return contentExtensionsCheckRuleList(WTF::move(json));
}

WTF::String ContentRuleListStore::filePathForIdentifier(WTF::String identifier) const
{
    return constructedPath(m_storePath, identifier);
}

void ContentRuleListStore::dispatchOnMainRunLoopForReply(uint64_t token, WebKit::NetworkCache::Data mappedFile)
{
    RunLoop::mainSingleton().dispatch([token, mappedFile = WTF::move(mappedFile)] mutable {
        reply(token, WTF::move(mappedFile));
    });
}

Ref<WebKit::NetworkCache::NetworkCacheQueue> ContentRuleListStore::makeQueue()
{
    return WebKit::NetworkCache::NetworkCacheQueue::create(WorkQueue::create("ContentRuleListStore Queue"_s));
}

void ContentRuleListStore::synchronousRemoveAllContentRuleLists()
{
    for (const auto& fileName : listDirectory(m_storePath))
        deleteFile(FileSystem::pathByAppendingComponent(m_storePath, fileName));
}

void ContentRuleListStore::getContentRuleListSource(WTF::String&& identifier, CompletionHandler<void(WTF::String)> completionHandler)
{
    ASSERT(RunLoop::isMain());
    getContentRuleListSource(constructedPath(m_storePath, identifier), SourceCallbackBox::create(WTF::move(completionHandler)).get());
}

const std::error_category& contentRuleListStoreErrorCategory()
{
    class ContentRuleListStoreErrorCategory : public std::error_category {
        const char* name() const noexcept final
        {
            return "content extension store";
        }

        std::string message(int errorCode) const final
        {
            switch (static_cast<ContentRuleListStore::Error>(errorCode)) {
            case ContentRuleListStore::Error::LookupFailed:
                return "Unspecified error during lookup.";
            case ContentRuleListStore::Error::VersionMismatch:
                return "Version of file does not match version of interpreter.";
            case ContentRuleListStore::Error::CompileFailed:
                return "Unspecified error during compile.";
            case ContentRuleListStore::Error::RemoveFailed:
                return "Unspecified error during remove.";
            }

            return std::string();
        }
    };

    static NeverDestroyed<ContentRuleListStoreErrorCategory> contentRuleListErrorCategory;
    return contentRuleListErrorCategory;
}

} // namespace API

#endif // ENABLE(CONTENT_EXTENSIONS)
