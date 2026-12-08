/*
 * Copyright (C) 2012-2025 Apple Inc. All rights reserved.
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

#import "config.h"
#import "WebCoreAVFResourceLoader.h"

#if ENABLE(VIDEO) && USE(AVFOUNDATION)

#import "CachedRawResource.h"
#import "CachedResourceLoader.h"
#import "CachedResourceRequest.h"
#import "DataURLDecoder.h"
#import "Logging.h"
#import "MediaPlayerPrivateAVFoundationObjC.h"
#import "PlatformMediaResourceLoader.h"
#import "ResourceLoaderOptions.h"
#import "SharedBuffer.h"
#import "UTIUtilities.h"
#import <AVFoundation/AVAssetResourceLoader.h>
#import <WebCore/HTTPStatusCodes.h>
#import <objc/runtime.h>
#import <wtf/LoggerHelper.h>
#import <wtf/Scope.h>
#import <wtf/SoftLinking.h>
#import <wtf/TZoneMallocInlines.h>
#import <wtf/WorkQueue.h>
#import <wtf/cocoa/TypeCastsCocoa.h>
#import <wtf/text/CString.h>
#import <wtf/text/MakeString.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(WebCoreAVFResourceLoader);

// FIXME: Take the PlatformMediaResourceLoader again when Swift can pass a reference to an abstract class (no radar: not yet filed).
RefPtr<PlatformResourceMediaLoader> PlatformResourceMediaLoader::create(WebCoreAVFResourceLoader& parent, ResourceRequest&& request)
{
    RefPtr resource = parent.m_platformMediaLoader->requestResource(WTF::move(request), PlatformMediaResourceLoader::LoadOption::DisallowCaching);
    if (!resource)
        return nullptr;
    Ref client = adoptRef(*new PlatformResourceMediaLoader { parent, *resource });
    resource->setClient(client.copyRef());
    return client;
}

PlatformResourceMediaLoader::PlatformResourceMediaLoader(WebCoreAVFResourceLoader& parent, Ref<PlatformMediaResource>&& resource)
    : m_parent(parent)
    , m_targetDispatcher(parent.m_targetDispatcher)
    , m_resource(WTF::move(resource))
{
}

void PlatformResourceMediaLoader::stop()
{
    assertIsCurrent(m_targetDispatcher.get());

    if (!m_resource)
        return;

    protect(m_resource)->shutdown();
    m_resource = nullptr;
}

void PlatformResourceMediaLoader::responseReceived(PlatformMediaResource&, const ResourceResponse& response, CompletionHandler<void(ShouldContinuePolicyCheck)>&& completionHandler)
{
    assertIsCurrent(m_targetDispatcher.get());

    RefPtr parent = m_parent;
    ASSERT(parent);
    if (!parent)
        return completionHandler(ShouldContinuePolicyCheck::No);
    parent->responseReceived(response.mimeType(), response.httpStatusCode(), response.contentRange(), response.expectedContentLength());
    completionHandler(ShouldContinuePolicyCheck::Yes);
}

void PlatformResourceMediaLoader::dataReceived(PlatformMediaResource&, const SharedBuffer& buffer)
{
    assertIsCurrent(m_targetDispatcher.get());

    m_buffer.append(buffer);
    ASSERT(m_parent.get());
    if (RefPtr parent = m_parent)
        parent->newDataStoredInSharedBuffer(protect(*m_buffer.buffer()));
}

WorkQueue& DataURLResourceMediaLoader::decodeQueue()
{
    static std::once_flag flag;
    static LazyNeverDestroyed<Ref<WorkQueue>> workQueue;
    std::call_once(flag, [] {
        workQueue.construct(WorkQueue::create("DataURLResourceMediaLoader decode queue"_s));
    });
    return workQueue.get();
}

DataURLResourceMediaLoader::DataURLResourceMediaLoader(WebCoreAVFResourceLoader& parent, ResourceRequest&& request)
    : m_parent(parent)
    , m_request { WTF::move(request) }
{
    RELEASE_ASSERT(m_request.url().protocolIsData());
    assertIsCurrent(parent.m_targetDispatcher);

    protect(decodeQueue())->dispatch([protectedThis = Ref { *this }, targetDispatcher = parent.m_targetDispatcher, url = m_request.url().isolatedCopy()] mutable {
        targetDispatcher->dispatch([protectedThis = WTF::move(protectedThis), result = DataURLDecoder::decode(url)] mutable {
            protectedThis->handleDecodeResult(WTF::move(result));
        });
    });
}

void DataURLResourceMediaLoader::handleDecodeResult(std::optional<DataURLDecoder::Result>&& result)
{
    RefPtr parent = m_parent.get();
    if (!parent)
        return;

    if (parent->m_dataURLMediaLoader.get() != this)
        return;

    if (!result) {
        parent->loadFailed(ResourceError(ResourceError::Type::General));
        return;
    }

    auto response = ResourceResponse::dataURLResponse(m_request.url(), *result);
    auto buffer = SharedBuffer::create(WTF::move(result->data));

    if (parent->responseReceived(response.mimeType(), response.httpStatusCode(), response.contentRange(), buffer->size()))
        return;

    if (parent->newDataStoredInSharedBuffer(buffer))
        return;

    parent->loadFinished();
}

Ref<WebCoreAVFResourceLoader> WebCoreAVFResourceLoader::create(MediaPlayerPrivateAVFoundationObjC* parent, AVAssetResourceLoadingRequest *avRequest, Ref<PlatformMediaResourceLoader>&& mediaResourceLoader, GuaranteedSerialFunctionDispatcher& targetQueue)
{
    ASSERT(avRequest);
    ASSERT(parent);
    return adoptRef(*new WebCoreAVFResourceLoader(parent, avRequest, WTF::move(mediaResourceLoader), targetQueue));
}

WebCoreAVFResourceLoader::WebCoreAVFResourceLoader(MediaPlayerPrivateAVFoundationObjC* parent, AVAssetResourceLoadingRequest *avRequest, Ref<PlatformMediaResourceLoader>&& platformMediaLoader, GuaranteedSerialFunctionDispatcher& targetDispatcher)
    : m_parent(parent)
    , m_avRequest(avRequest)
    , m_platformMediaLoader(WTF::move(platformMediaLoader))
    , m_targetDispatcher(targetDispatcher)
#if !RELEASE_LOG_DISABLED
    , m_logger { parent->logger() }
    , m_logIdentifier { parent->logIdentifier() }
#endif
{
}

WebCoreAVFResourceLoader::~WebCoreAVFResourceLoader() = default;

// No code accessing `this` should ever be used after calling stopLoading().
void WebCoreAVFResourceLoader::stopLoading()
{
    assertIsCurrent(m_targetDispatcher.get());

    stopLoadingTimer();

    if (m_loadStartTime)
        ALWAYS_LOG(LOGIDENTIFIER, "duration: ", (MonotonicTime::now() - *m_loadStartTime).millisecondsAs<int>(), "ms");
    else
        ALWAYS_LOG(LOGIDENTIFIER);

    m_dataURLMediaLoader = nullptr;

    if (m_resourceMediaLoader)
        protect(m_resourceMediaLoader)->stop();

    callOnMainThread([weakParent = WTF::move(m_parent), loader = WTF::move(m_resourceMediaLoader), avRequest = WTF::move(m_avRequest)] {
        if (RefPtr parent = weakParent.get(); parent && avRequest)
            parent->didStopLoadingRequest(avRequest.get());
    });
}

void WebCoreAVFResourceLoader::startLoadingTimer()
{
    assertIsCurrent(m_targetDispatcher.get());

    stopLoadingTimer();

    if (!m_loadingTimerCancellationGroup)
        m_loadingTimerCancellationGroup.emplace();

    m_targetDispatcher->dispatchAfter(resourceLoadTimeout(), CancellableTask(*m_loadingTimerCancellationGroup, [weakThis = ThreadSafeWeakPtr { *this }] {
        if (RefPtr protectedThis = weakThis.get())
            protectedThis->loadTimedOut();
    }));
}

void WebCoreAVFResourceLoader::logResponseReceived([[maybe_unused]] int status, [[maybe_unused]] const ParsedContentRange& contentRange, [[maybe_unused]] size_t expectedContentLength) const
{
#if !RELEASE_LOG_DISABLED
    ALWAYS_LOG(Logger::LogSiteIdentifier(logClassName(), "responseReceived", logIdentifier()), "status: ", status, ", range: ", contentRange.firstBytePosition(), "-", contentRange.lastBytePosition(), "/", contentRange.instanceLength(), ", expectedContentLength: ", expectedContentLength);
#endif
}

void WebCoreAVFResourceLoader::logLoadFailed([[maybe_unused]] const ResourceError& error) const
{
#if !RELEASE_LOG_DISABLED
    ERROR_LOG(Logger::LogSiteIdentifier(logClassName(), "loadFailed", logIdentifier()), error.sanitizedDescription());
#endif
}

void WebCoreAVFResourceLoader::logLoadFinished() const
{
#if !RELEASE_LOG_DISABLED
    ALWAYS_LOG(Logger::LogSiteIdentifier(logClassName(), "loadFinished", logIdentifier()));
#endif
}

void WebCoreAVFResourceLoader::logLoadTimedOut() const
{
#if !RELEASE_LOG_DISABLED
    ERROR_LOG(Logger::LogSiteIdentifier(logClassName(), "loadTimedOut", logIdentifier()), "timed out after ", resourceLoadTimeout().seconds());
#endif
}

void WebCoreAVFResourceLoader::logStartResourceLoad([[maybe_unused]] const URL& url, [[maybe_unused]] bool failed) const
{
#if !RELEASE_LOG_DISABLED
    auto site = Logger::LogSiteIdentifier(logClassName(), "startResourceLoad", logIdentifier());
    if (failed)
        ERROR_LOG(site, "Failed to start load for media at url ", url.string());
    else
        ALWAYS_LOG(site, "protocol: ", url.protocol(), ", offset: ", m_currentOffset, ", length: ", m_requestedLength);
#endif
}

#if !RELEASE_LOG_DISABLED
WTFLogChannel& WebCoreAVFResourceLoader::logChannel() const
{
    return LogMedia;
}
#endif

}

#endif // ENABLE(VIDEO) && USE(AVFOUNDATION)
