// Copyright (C) 2024-2025 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if !hasFeature(Embedded)
internal import Dispatch
#else
internal import WebCore_Private.Core.ResourceMonitorDispatch
#endif
internal import WebCore_Private.Core.ContentRuleListCollection
internal import WebCore_Private.Core.ResourceLoadInfo
internal import WebCore_Private.Core.ResourceMonitor
internal import WebCore_Private.Core.ResourceMonitorChecker
#if canImport(os)
internal import os
#endif
#if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
internal import wtf.Core.cocoa.MainThreadBlocks
#endif

/// The network usage threshold the checker gives resource monitors, and the monitors, on the main thread.
@MainActor
private final class ResourceMonitorCheckerState {
    static let shared = ResourceMonitorCheckerState()

    private static let defaultNetworkUsageThreshold = 4 * 1024 * 1024
    private static let defaultNetworkUsageThresholdRandomness = 0.0325

    var threshold = defaultNetworkUsageThreshold
    var randomness = defaultNetworkUsageThresholdRandomness

    // Each monitor's entry is null once it is destroyed; the null entries are removed when a monitor is registered.
    private var resourceMonitors: [WebCore.WeakPtrResourceMonitor] = []
    private var resourceMonitorCountAfterRemovingNullEntries = 0

    private init() {
        // The rule list's timeout starts with the work queue, at the checker's first use.
        _ = ResourceMonitorCheckerQueue.shared
    }

    var withNoise: Int {
        let unit = WTF.cryptographicallyRandomUnitInterval()
        #if arch(arm64)
        let noise = (1.0).addingProduct(randomness, unit)
        #else
        let noise = 1 + randomness * unit
        #endif
        let product = Double(UInt(bitPattern: threshold)) * noise
        // static_cast<size_t> of a double: arm64's fcvtzu gives 0 for NaN and negatives, UInt.max from 2^64.
        let saturated: UInt = product.isNaN || product <= 0 ? 0 : product >= 0x1p64 ? .max : UInt(product)
        return Int(bitPattern: saturated)
    }

    var liveResourceMonitors: [WebCore.ResourceMonitor] {
        resourceMonitors.compactMap { $0.get() }
    }

    func register(_ resourceMonitor: WebCore.ResourceMonitor) {
        if resourceMonitors.count >= 2 * max(resourceMonitorCountAfterRemovingNullEntries, 4) {
            resourceMonitors.removeAll { $0.get() == nil }
            resourceMonitorCountAfterRemovingNullEntries = resourceMonitors.count
        }
        resourceMonitors.append(WebCore.WeakPtrResourceMonitor(resourceMonitor, .Yes))
    }
}

extension WebCore.ResourceMonitorChecker {
    /// The network usage threshold, in bytes.
    @cxx
    @implementation
    @MainActor
    public static func networkUsageThreshold() -> Int {
        ResourceMonitorCheckerState.shared.threshold
    }

    /// The threshold raised by a random fraction of its randomness, drawn on each call.
    @cxx
    @implementation
    @MainActor
    public static func networkUsageThresholdWithNoise() -> Int {
        ResourceMonitorCheckerState.shared.withNoise
    }

    /// Changes the threshold and its randomness, and gives each resource monitor a new threshold with noise.
    @cxx
    @implementation
    @MainActor
    public static func setNetworkUsageThreshold(_ threshold: Int, _ randomness: Double) {
        let state = ResourceMonitorCheckerState.shared
        if state.threshold == threshold && state.randomness == randomness {
            return
        }

        resourceMonitoringLogger.log(
            "ResourceMonitorChecker::setNetworkUsageThreshold: Update network usage threshold: threshold=\(UInt(bitPattern: threshold), privacy: .public), randomness=\(randomness, format: .fixed(precision: 3), privacy: .public)"
        )

        state.threshold = threshold
        state.randomness = randomness
        for resourceMonitor in state.liveResourceMonitors {
            resourceMonitor.updateNetworkUsageThreshold(state.withNoise)
        }
    }

    /// Called by the inline `checkEligibility`, which ResourceMonitor calls on the main thread, where the box's
    /// handler was constructed and is called.
    @cxx
    @implementation
    @MainActor
    public static func checkEligibility(
        _ info: WebCore.ContentExtensions.ResourceLoadInfo,
        _ completionHandler: WebCore.ResourceMonitorChecker.EligibilityCallbackBox
    ) {
        let owner = ResourceMonitorCheckerEligibilityCallbackHolder.checkerOwner
        let request = ResourceMonitorCheckerEligibilityCallbackHolder.shared.park(completionHandler, owner: owner)
        let query = ResourceMonitorCheckerQuery(
            request: request,
            load: ContentRuleListLoadInfo(
                info,
                resourceURL: info.resourceURL.stringCopy(),
                mainDocumentURL: info.mainDocumentURL.stringCopy(),
                frameURL: info.frameURL.stringCopy()
            ),
            resourceURLIsMatchable: info.resourceURL.isValid() && !info.resourceURL.protocolIsData()
        )
        ResourceMonitorCheckerQueue.shared.checkEligibility(query)
    }

    /// Called by `setContentRuleList` with its isolated copy's rule list.
    @cxx
    @implementation
    @MainActor
    public static func didReceiveContentRuleList(_ ruleList: WebCore.ContentExtensions.ContentRuleListCollection) {
        ResourceMonitorCheckerQueue.shared.setContentRuleList(ruleList)
    }

    /// Adds a resource monitor to those given a new threshold when it changes.
    @cxx
    @implementation
    @MainActor
    public static func registerResourceMonitor(_ resourceMonitor: WebCore.ResourceMonitor) {
        ResourceMonitorCheckerState.shared.register(resourceMonitor)
    }
}

/// A query in flight: its box's request, and the load as the rule list matches it, made on the main thread.
struct ResourceMonitorCheckerQuery: Sendable {
    let request: UInt64
    let load: ContentRuleListLoadInfo
    /// Whether the load's URL is valid and not a data URL, which no list applies to.
    let resourceURLIsMatchable: Bool
}

/// The checker's serial work queue: a WTF::WorkQueue (ResourceMonitorChecker.cpp, or under Embedded Swift, which has
/// no Dispatch overlay, ResourceMonitorDispatch.cpp), or elsewhere a DispatchQueue.
private struct ResourceMonitorCheckerWorkQueue: Sendable {
    #if !hasFeature(Embedded) && !canImport(Darwin)
    private let queue = DispatchQueue(label: "ResourceMonitorChecker Work Queue", qos: .default)
    #endif

    func async(_ job: @escaping @Sendable () -> Void) {
        #if hasFeature(Embedded)
        WebCore.dispatchOnResourceMonitorCheckerQueue(job)
        #elseif canImport(Darwin)
        WebCore.ResourceMonitorChecker.dispatchOnWorkQueue(job)
        #else
        queue.async(execute: job)
        #endif
    }

    func async(afterSeconds seconds: Int, _ job: @escaping @Sendable () -> Void) {
        #if hasFeature(Embedded)
        WebCore.dispatchOnResourceMonitorCheckerQueueAfter(Double(seconds), job)
        #elseif canImport(Darwin)
        WebCore.ResourceMonitorChecker.dispatchOnWorkQueueAfter(Double(seconds), job)
        #else
        queue.asyncAfter(deadline: .now() + .seconds(seconds), execute: job)
        #endif
    }
}

/// The checker's work queue and the rule list state its jobs match loads against.
private final class ResourceMonitorCheckerQueue: Sendable {
    static let shared = ResourceMonitorCheckerQueue()

    private static let ruleListPreparationTimeoutSeconds = 10
    private static let defaultEligibility = WebCore.ResourceMonitorEligibility.NotEligible

    // FIXME: Move this queue's work to an actor when an actor can take a DispatchQueue as its executor without unsafe
    // code (UnownedSerialExecutor is unsafe).
    private let queue = ResourceMonitorCheckerWorkQueue()
    private let state = ResourceMonitorCheckerRuleListState()

    private init() {
        // Sends only self, which is Sendable.
        queue.async(afterSeconds: Self.ruleListPreparationTimeoutSeconds) { [self] in
            state.withLock { state in
                guard state.ruleList == nil else {
                    return
                }

                resourceMonitoringLogger.log(
                    "ResourceMonitorChecker::ResourceMonitorChecker: Did not receive rule list in time, using default eligibility"
                )

                state.ruleListIsPreparing = false
                Self.finishPendingQueries(state, ruleList: nil)
            }
        }
    }

    /// Called on the main thread: answers `query` on the queue, or keeps it there until the rule list is set or its timeout passes.
    func checkEligibility(_ query: ResourceMonitorCheckerQuery) {
        // Sends only self and query, which are Sendable and hold no C++ value.
        queue.async { [self] in
            let eligibility = state.withLock { state -> WebCore.ResourceMonitorEligibility? in
                if state.ruleList == nil && state.ruleListIsPreparing {
                    state.pendingQueries.append(query)
                    return nil
                }

                return state.ruleList.map { Self.eligibility(query, $0) } ?? Self.defaultEligibility
            }
            if let eligibility {
                Self.reply(query.request, eligibility)
            }
        }
    }

    /// Called on the main thread: keeps `ruleList` for the queue, whose job then makes it the rule list and answers the queries waiting.
    ///
    /// Each call's job takes the rule list of that call, as the calls and the jobs both keep their order.
    func setContentRuleList(_ ruleList: WebCore.ContentExtensions.ContentRuleListCollection) {
        state.withLock { $0.receive(ruleList) }
        // Sends only self, which is Sendable: the rule list reaches the queue through the state its lock guards.
        queue.async { [self] in
            state.withLock { state in
                state.takeReceivedRuleList()
                state.ruleListIsPreparing = false

                resourceMonitoringLogger.log("ResourceMonitorChecker::ContentExtensionsBackend: Content rule list is set")

                if !state.pendingQueries.isEmpty {
                    Self.finishPendingQueries(state, ruleList: state.ruleList)
                }
            }
        }
    }

    /// Answers the pending queries in the order they came, by `ruleList`, or with the default eligibility if none.
    private static func finishPendingQueries(
        _ state: borrowing ResourceMonitorCheckerRuleListState.Locked,
        ruleList: WebCore.ContentExtensions.ContentRuleListCollection?
    ) {
        let count = UInt(state.pendingQueries.count)
        resourceMonitoringLogger.log(
            "ResourceMonitorChecker::finishPendingQueries: Finish pending queries: count=\(count, privacy: .public)"
        )

        for query in state.pendingQueries {
            reply(query.request, ruleList.map { eligibility(query, $0) } ?? defaultEligibility)
        }
        state.pendingQueries.removeAll()
    }

    /// Whether the load of `query` makes its frame eligible for monitoring, which is whether `ruleList` blocks it.
    private static func eligibility(
        _ query: ResourceMonitorCheckerQuery,
        _ ruleList: WebCore.ContentExtensions.ContentRuleListCollection
    ) -> WebCore.ResourceMonitorEligibility {
        let load = query.load
        let matched =
            query.resourceURLIsMatchable
            && ruleList.shouldBlockLoad(
                url: load.resourceURL,
                mainDocumentURL: load.mainDocumentURL,
                frameURL: load.frameURL,
                resourceFlags: load.resourceFlags
            )

        // The strings are made only when the line is logged, as RELEASE_LOG makes its arguments.
        let eligibilityName = matched ? "eligible" : "not eligible"
        let resourceTypeName = ContentRuleListLoadInfo.resourceTypeName(load.type)
        resourceMonitoringLogger.log(
            "ResourceMonitorChecker::checkEligibility: The url is \(eligibilityName, privacy: .public): \(resourceMonitorLogString(load.resourceURL), privacy: .sensitive) (\(resourceTypeName.description, privacy: .public))"
        )

        return matched ? .Eligible : .NotEligible
    }

    /// Calls the box parked for `request` with `eligibility` in a main run loop job.
    private static func reply(_ request: UInt64, _ eligibility: WebCore.ResourceMonitorEligibility) {
        WTF.callOnMainRunLoopWithBlock {
            ResourceMonitorCheckerEligibilityCallbackHolder.shared.complete(
                owner: ResourceMonitorCheckerEligibilityCallbackHolder.checkerOwner,
                request: request,
                eligibility: eligibility
            )
        }
    }
}
