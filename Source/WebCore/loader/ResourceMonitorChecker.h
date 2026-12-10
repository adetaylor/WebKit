/*
 * Copyright (C) 2024-2025 Apple Inc. All rights reserved.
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

#include <WebCore/ContentExtensionsBackend.h>
#include <wtf/CompletionHandler.h>
#include <wtf/OptionSet.h>
#include <wtf/SwiftBridging.h>

namespace WebCore {

class LocalFrame;
class ResourceMonitor;

enum class ResourceMonitorEligibility : uint8_t { Unsure, NotEligible, Eligible };

class SWIFT_PRIVATE_FILEID("WebCore/ResourceMonitorChecker.swift") ResourceMonitorChecker final {
public:
    using Eligibility = ResourceMonitorEligibility;

    ResourceMonitorChecker() = delete;

    SWIFT_MAIN_ACTOR static void registerResourceMonitor(ResourceMonitor&);

    SWIFT_MAIN_ACTOR static void checkEligibility(ContentExtensions::ResourceLoadInfo&& info, CompletionHandler<void(Eligibility)>&& completionHandler)
    {
        checkEligibility(WTF::move(info), EligibilityCallbackBox::create(WTF::move(completionHandler)).get());
    }

    // Called on the main thread by ResourceMonitor; the box is called on the main thread.
    using EligibilityCallbackBox = CompletionHandlerBox<void(Eligibility)>;
    SWIFT_UNSAFE SWIFT_MAIN_ACTOR WEBCORE_EXPORT static void checkEligibility(ContentExtensions::ResourceLoadInfo, EligibilityCallbackBox&);

    SWIFT_MAIN_ACTOR WEBCORE_EXPORT static void setContentRuleList(ContentExtensions::ContentExtensionsBackend&&);
    // Called on the main thread by setContentRuleList with its isolated copy's rule list, which the checker's work queue
    // takes, one for each call, in order.
    SWIFT_MAIN_ACTOR static void didReceiveContentRuleList(ContentExtensions::ContentRuleListCollection&);
    SWIFT_MAIN_ACTOR WEBCORE_EXPORT static void setNetworkUsageThreshold(size_t threshold, double randomness);

    SWIFT_MAIN_ACTOR NODELETE WEBCORE_EXPORT static size_t networkUsageThreshold();
    SWIFT_MAIN_ACTOR WEBCORE_EXPORT static size_t networkUsageThresholdWithNoise();

#if USE(COCOA_EVENT_LOOP)
    // Runs Swift's jobs on a WorkQueue, whose jobs share one ThreadLike sequence, as a ContentExtension's
    // single-threaded reference count requires.
    static void dispatchOnWorkQueue(void(^ __attribute__((swift_attr("@Sendable"))) _Nonnull job)(void));
    static void dispatchOnWorkQueueAfter(double seconds, void(^ __attribute__((swift_attr("@Sendable"))) _Nonnull job)(void));
#endif

};

} // namespace WebCore

#endif
