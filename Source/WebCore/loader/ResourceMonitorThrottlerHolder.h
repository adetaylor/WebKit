/*
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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

#include <wtf/CompletionHandler.h>
#include <wtf/ContinuousApproximateTime.h>
#include <wtf/ObjectIdentifier.h>
#include <wtf/RefCountable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/WorkQueue.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// The throttler's hosts and database are Swift state (ResourceMonitorThrottler.swift) under the holder's key, used on
// the holder's shared work queue; the holder's destructor marks the key on the main thread.
class SWIFT_PRIVATE_FILEID("WebCore/ResourceMonitorThrottler.swift") ResourceMonitorThrottlerHolder final : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<ResourceMonitorThrottlerHolder, WTF::DestructionThread::Main> {
public:
    WEBCORE_EXPORT static Ref<ResourceMonitorThrottlerHolder> create();
    WEBCORE_EXPORT static Ref<ResourceMonitorThrottlerHolder> create(size_t count, Seconds duration, size_t maxHosts);
    WEBCORE_EXPORT static Ref<ResourceMonitorThrottlerHolder> create(const String& databaseDirectoryPath);
    WEBCORE_EXPORT static Ref<ResourceMonitorThrottlerHolder> create(const String& databaseDirectoryPath, size_t count, Seconds duration, size_t maxHosts);

    WEBCORE_EXPORT ~ResourceMonitorThrottlerHolder();

    // Called on the network main thread by NetworkSession and NetworkConnectionToWebProcess; the handler is called there.
    void tryAccess(const String& host, ContinuousApproximateTime time, CompletionHandler<void(bool)>&& completionHandler)
    {
        tryAccess(swiftKey(), host, time.secondsSinceEpoch().value(), AccessCallbackBox::create(WTF::move(completionHandler)));
    }
    // Called on the network main thread by NetworkSession; the handler is called there.
    void clearAllData(CompletionHandler<void()>&& completionHandler)
    {
        clearAllData(swiftKey(), ClearCallbackBox::create(WTF::move(completionHandler)));
    }

    WEBCORE_EXPORT void setCountPerDuration(size_t, Seconds);

    static constexpr size_t defaultThrottleAccessCount = 5;
    static constexpr Seconds defaultThrottleDuration = 24_h;
    static constexpr size_t defaultMaxHosts = 100;

    // Called on the network main thread by the inline tryAccess, which constructs the handler there; the box is called there.
    using AccessCallbackBox = CompletionHandlerBox<void(bool)>;
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR WEBCORE_EXPORT static void tryAccess(uint64_t swiftKey, String host, double time, AccessCallbackBox&);
    // Called on the network main thread by the inline clearAllData, which constructs the handler there; the box is called there.
    using ClearCallbackBox = CompletionHandlerBox<void()>;
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR WEBCORE_EXPORT static void clearAllData(uint64_t swiftKey, ClearCallbackBox&);

private:
    // The work queue's jobs, in Swift: each does nothing for the key of a destroyed holder, but for the last one,
    // which releases the key's state. The time is ContinuousApproximateTime's seconds since its epoch.
    static void createThrottlerState(uint64_t swiftKey, String databaseDirectoryPath, size_t count, double duration, size_t maxHosts);
    static void setThrottlerCountPerDuration(uint64_t swiftKey, size_t count, double duration);
    static void destroyThrottlerState(uint64_t swiftKey);
    // Called on the main thread by the destructor, before it dispatches destroyThrottlerState.
    static void markHolderDestroyed(uint64_t swiftKey);

    // Shared WorkQueue is used to prevent race condition when delete and create Throttler for same database file.
    static Ref<WorkQueue> sharedWorkQueueSingleton();
#if USE(COCOA_EVENT_LOOP) || (OS(LINUX) && defined(__BLOCKS__))
    // Runs Swift's job on the shared work queue, in order with the C++'s. Off the Apple platforms it is defined in
    // ResourceMonitorDispatch.cpp, which is built with blocks.
    // FIXME: (rdar://191370661) Swift compiles the inline shared-queue getter under ARC and over-releases the queue; call it directly when fixed.
    static void dispatchOnSharedWorkQueue(void(^ __attribute__((swift_attr("@Sendable"))) _Nonnull job)(void));
#endif

    ResourceMonitorThrottlerHolder(const String& databasePath, size_t count, Seconds duration, size_t maxHosts);

    uint64_t swiftKey() const { return m_swiftKey.toUInt64(); }

    const AtomicObjectIdentifier<ResourceMonitorThrottlerHolder> m_swiftKey { AtomicObjectIdentifier<ResourceMonitorThrottlerHolder>::generate() };
};

}
