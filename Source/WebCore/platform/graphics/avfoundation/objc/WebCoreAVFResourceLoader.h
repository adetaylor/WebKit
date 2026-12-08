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

#pragma once

#if ENABLE(VIDEO) && USE(AVFOUNDATION)

#include "DataURLDecoder.h"
#include "PlatformMediaResourceLoader.h"
#include "ResourceError.h"
#include "ResourceRequest.h"
#include "SharedBuffer.h"
#include <CoreFoundation/CoreFoundation.h>
#include <wtf/CancellableTask.h>
#include <wtf/Forward.h>
#include <wtf/MonotonicTime.h>
#include <wtf/Noncopyable.h>
#include <wtf/Ref.h>
#include <wtf/RefCounted.h>
#include <wtf/RetainPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/WorkQueue.h>

OBJC_CLASS AVAssetResourceLoadingRequest;

namespace WebCore {

class DataURLResourceMediaLoader;
class MediaPlayerPrivateAVFoundationObjC;
class ParsedContentRange;
class PlatformResourceMediaLoader;

// Answers an AVAssetResourceLoadingRequest from WebCore's media resource loader. WebCoreAVFResourceLoader.swift implements
// the members this doesn't define: what it reads of and tells the AVFoundation request.
class SWIFT_PRIVATE_FILEID("WebCore/WebCoreAVFResourceLoader.swift") WebCoreAVFResourceLoader : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<WebCoreAVFResourceLoader> {
    WTF_MAKE_TZONE_ALLOCATED(WebCoreAVFResourceLoader);
    WTF_MAKE_NONCOPYABLE(WebCoreAVFResourceLoader);
public:
    NODELETE static Ref<WebCoreAVFResourceLoader> create(MediaPlayerPrivateAVFoundationObjC* parent, AVAssetResourceLoadingRequest*, Ref<PlatformMediaResourceLoader>&&, GuaranteedSerialFunctionDispatcher&);
    virtual ~WebCoreAVFResourceLoader();

    void startLoading();
    void stopLoading();

    // FIXME: Make LoadStart private when Swift can serialize a module that names a private nested C++ type (no radar: not yet filed).
    enum class LoadStart : uint8_t {
        Loading,
        LoadingDataURL,
        Failed,
    };

#if !RELEASE_LOG_DISABLED
    void setLogIdentifier(uint64_t logIdentifier) { m_logIdentifier = logIdentifier; }
    uint64_t logIdentifier() const { return m_logIdentifier; }
#endif

private:
    WebCoreAVFResourceLoader(MediaPlayerPrivateAVFoundationObjC* parent, AVAssetResourceLoadingRequest*, Ref<PlatformMediaResourceLoader>&&, GuaranteedSerialFunctionDispatcher&);

    friend class DataURLResourceMediaLoader;
    friend class PlatformResourceMediaLoader;

    // Return true if stopLoading() got called, indicating that no further processing should occur.
    // FIXME: Take const references again when @implementation can borrow a C++ value type (no radar: not yet filed).
    bool responseReceived(String, int, ParsedContentRange, size_t);
    bool newDataStoredInSharedBuffer(const FragmentedSharedBuffer&);

    // FIXME: Take a const ResourceError& again when @implementation can borrow a C++ value type (no radar: not yet filed).
    void loadFailed(ResourceError);
    void loadFinished();
    // FIXME: Move this logging to Swift when WebCore's logging has a Swift form.
    void logResponseReceived(int, const ParsedContentRange&, size_t) const;
    void logLoadFailed(const ResourceError&) const;
    void logLoadFinished() const;
    void logLoadTimedOut() const;
    void logStartResourceLoad(const URL&, bool failed) const;

    // Implemented in Swift. didReceiveResponse() and respondWithData() return true when no further processing should occur.
    bool didReceiveResponse(int status, uint64_t responseOffset, int64_t contentLength, CFStringRef contentType, bool isLoadingDataURL);
    bool respondWithData(CFArrayRef segments);
    void failLoading(CFErrorRef);

    LoadStart startResourceLoad(bool requestsRange, bool requestsAllDataToEndOfResource);
    bool isLoadingDataURL() const;
    void finishRequestLoading();

    // FIXME: These go when Swift can form the CancellableTask that startLoadingTimer hands the dispatcher, and the timer moves to Swift with it (no radar: not yet filed).
    static Seconds resourceLoadTimeout();
    void startLoadingTimer();
    void stopLoadingTimer();
    void loadTimedOut();

#if !RELEASE_LOG_DISABLED
    const Logger& logger() const LIFETIME_BOUND { return m_logger.get(); }
    ASCIILiteral logClassName() const { return "WebCoreAVFResourceLoader"_s; }
    NODELETE WTFLogChannel& logChannel() const;
#endif

    ThreadSafeWeakPtr<MediaPlayerPrivateAVFoundationObjC> m_parent;
    RetainPtr<AVAssetResourceLoadingRequest> m_avRequest;
    RefPtr<DataURLResourceMediaLoader> m_dataURLMediaLoader;
    RefPtr<PlatformResourceMediaLoader> m_resourceMediaLoader;
    const Ref<PlatformMediaResourceLoader> m_platformMediaLoader;
    size_t m_responseOffset { 0 };
    int64_t m_requestedLength { 0 };
    int64_t m_requestedOffset { 0 };
    int64_t m_currentOffset { 0 };

    const Ref<GuaranteedSerialFunctionDispatcher> m_targetDispatcher;
    std::optional<MonotonicTime> m_loadStartTime;

    std::optional<TaskCancellationGroup> m_loadingTimerCancellationGroup;

#if !RELEASE_LOG_DISABLED
    const Ref<const Logger> m_logger;
    uint64_t m_logIdentifier;
#endif
};

class SWIFT_PRIVATE_FILEID("WebCore/WebCoreAVFResourceLoader.swift") PlatformResourceMediaLoader final : public PlatformMediaResourceClient {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(PlatformResourceMediaLoader);
public:
    // FIXME: Take the PlatformMediaResourceLoader again when Swift can pass a reference to an abstract class (no radar: not yet filed).
    static RefPtr<PlatformResourceMediaLoader> create(WebCoreAVFResourceLoader&, ResourceRequest&&);
    ~PlatformResourceMediaLoader() = default;

    void stop();

private:
    PlatformResourceMediaLoader(WebCoreAVFResourceLoader&, Ref<PlatformMediaResource>&&);

    // Implemented in Swift.
    // FIXME: Take a const ResourceError& again when @implementation can borrow a C++ value type (no radar: not yet filed).
    void loadFailed(ResourceError);
    void loadFinished();

    // PlatformMediaResourceClient
    void responseReceived(PlatformMediaResource&, const ResourceResponse&, CompletionHandler<void(ShouldContinuePolicyCheck)>&&) final;
    void redirectReceived(PlatformMediaResource&, ResourceRequest&& request, const ResourceResponse&, CompletionHandler<void(ResourceRequest&&)>&& completionHandler) final { completionHandler(WTF::move(request)); }
    bool shouldCacheResponse(PlatformMediaResource&, const ResourceResponse&) final { return false; }
    void dataSent(PlatformMediaResource&, unsigned long long, unsigned long long) final { }
    void dataReceived(PlatformMediaResource&, const SharedBuffer&) final;
    void accessControlCheckFailed(PlatformMediaResource&, const ResourceError& error) final { loadFailed(error); }
    void loadFailed(PlatformMediaResource&, const ResourceError& error) final { loadFailed(error); }
    void loadFinished(PlatformMediaResource&, const NetworkLoadMetrics&) final { loadFinished(); }

    ThreadSafeWeakPtr<WebCoreAVFResourceLoader> m_parent;
    const Ref<GuaranteedSerialFunctionDispatcher> m_targetDispatcher;
    RefPtr<PlatformMediaResource> m_resource WTF_GUARDED_BY_CAPABILITY(m_targetDispatcher.get());
    SharedBufferBuilder m_buffer WTF_GUARDED_BY_CAPABILITY(m_targetDispatcher.get());
};

class DataURLResourceMediaLoader : public ThreadSafeRefCounted<DataURLResourceMediaLoader> {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(DataURLResourceMediaLoader);
public:
    // FIXME: Return Ref again when Swift can assign a Ref to a RefPtr member (no radar: not yet filed).
    static RefPtr<DataURLResourceMediaLoader> create(WebCoreAVFResourceLoader& loader, ResourceRequest&& request)
    {
        return adoptRef(*new DataURLResourceMediaLoader(loader, WTF::move(request)));
    }

private:
    DataURLResourceMediaLoader(WebCoreAVFResourceLoader&, ResourceRequest&&);
    void handleDecodeResult(std::optional<DataURLDecoder::Result>&&);

    static WorkQueue& decodeQueue();

    ThreadSafeWeakPtr<WebCoreAVFResourceLoader> m_parent;
    ResourceRequest m_request;
};

}

#endif // ENABLE(VIDEO) && USE(AVFOUNDATION)
