// Copyright (C) 2021 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

#if ENABLE_ROUTING_ARBITRATION && HAVE_AVAUDIO_ROUTING_ARBITER

internal import AVFAudio
internal import Synchronization
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.SharedRoutingArbitrator

/// The tokens in arbitration, keyed by logIdentifier(), and the handlers waiting for the arbiter's answer.
///
/// Main thread only.
final class SharedRoutingArbitratorState: Sendable {
    static let shared = SharedRoutingArbitratorState()

    private struct Pending {
        let token: UInt64
        let box: WebCore.SharedRoutingArbitrationCallbackBox
    }

    private struct Tables {
        /// Tokens not yet destroyed that have joined arbitration.
        var alive = Set<UInt64>()
        /// Tokens in arbitration.
        var live = Set<UInt64>()
        var pending: [Pending] = []
        var setupOngoing = false
    }

    private let tables = Mutex<Tables>(Tables())

    private init() {}

    fileprivate func isLive(token: UInt64) -> Bool {
        tables.withLock { $0.live.contains(token) }
    }

    fileprivate var isSetupOngoing: Bool {
        tables.withLock { $0.setupOngoing }
    }

    fileprivate func addLive(token: UInt64) {
        tables.withLock {
            _ = $0.alive.insert(token)
            _ = $0.live.insert(token)
        }
    }

    fileprivate func tokenDestroyed(token: UInt64) {
        tables.withLock {
            _ = $0.alive.remove(token)
            _ = $0.live.remove(token)
        }
    }

    fileprivate func enqueue(token: UInt64, box: WebCore.SharedRoutingArbitrationCallbackBox) {
        tables.withLock {
            _ = $0.alive.insert(token)
            $0.pending.append(Pending(token: token, box: box))
            $0.setupOngoing = true
        }
    }

    fileprivate func complete(error: WebCore.AudioSessionRoutingArbitrationError, routeChanged: Bool) {
        let changed: WebCore.SharedRoutingArbitrator.DefaultRouteChanged = routeChanged ? .Yes : .No
        let batch = tables.withLock { exchange(&$0.pending, with: []) }
        for pending in batch {
            if error == .None {
                tables.withLock {
                    if $0.alive.contains(pending.token) {
                        _ = $0.live.insert(pending.token)
                    }
                }
            }
            let box = pending.box
            unsafe box(error, changed) // U5(main): the handler beginRoutingArbitrationForToken enqueued, on main.
        }
        tables.withLock { $0.setupOngoing = false }
    }

    fileprivate func end(token: UInt64) -> Bool {
        let taken = tables.withLock { (state: inout Tables) -> [Pending]? in
            _ = state.live.remove(token)
            if !state.live.isEmpty {
                return nil
            }
            return exchange(&state.pending, with: [])
        }
        guard let cancelled = taken else {
            return false
        }
        for pending in cancelled {
            let box = pending.box
            unsafe box(.Cancelled, .No) // U5(main): the handler beginRoutingArbitrationForToken enqueued, on main.
        }
        return true
    }
}

extension SharedRoutingArbitratorState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension WebCore {
    /// Enqueues an arbitration handler until the arbiter answers.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationEnqueue(_ token: UInt64, _ box: WebCore.SharedRoutingArbitrationCallbackBox) {
        SharedRoutingArbitratorState.shared.enqueue(token: token, box: box)
    }

    /// Calls every enqueued handler with the arbiter's answer, marking each surviving token live on success.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationComplete(
        _ error: WebCore.AudioSessionRoutingArbitrationError,
        _ routeChanged: Bool
    ) {
        SharedRoutingArbitratorState.shared.complete(error: error, routeChanged: routeChanged)
    }

    /// Takes the token out of arbitration; when none is left, cancels every enqueued handler and returns true.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationEnd(_ token: UInt64) -> Bool {
        SharedRoutingArbitratorState.shared.end(token: token)
    }

    /// Whether the token is in arbitration.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationIsLive(_ token: UInt64) -> Bool {
        SharedRoutingArbitratorState.shared.isLive(token: token)
    }

    /// Whether an arbitration is waiting for the arbiter.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationIsSetupOngoing() -> Bool {
        SharedRoutingArbitratorState.shared.isSetupOngoing
    }

    /// When the current category covers the request, puts the token in arbitration, calls the handler at once and
    /// returns true; otherwise leaves the handler in the argument for the caller and returns false.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationGrantIfCovered(
        _ token: UInt64,
        _ current: WebCore.SharedRoutingArbitrationOptionalCategory,
        _ requested: WebCore.AudioSessionCategory,
        _ argument: WebCore.SharedRoutingArbitrationCallbackArgument
    ) -> Bool {
        guard let current = Optional(fromCxx: current), current.rawValue >= requested.rawValue else {
            return false
        }
        SharedRoutingArbitratorState.shared.addLive(token: token)
        var handler = argument.take()
        handler(.None, .No)
        return true
    }

    /// The AVAudioRoutingArbiter category that arbitrating for a session category asks for, as its raw value.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationArbiterCategory(_ category: WebCore.AudioSessionCategory) -> Int32 {
        let arbiterCategory: AVAudioRoutingArbiter.Category
        switch category {
        case .RecordAudio:
            arbiterCategory = .playAndRecord
        case .PlayAndRecord:
            arbiterCategory = .playAndRecordVoice
        case .MediaPlayback:
            arbiterCategory = .playback
        default:
            assertionFailure()
            arbiterCategory = .playback
        }
        return Int32(arbiterCategory.rawValue)
    }

    /// Forgets a destroyed token.
    ///
    /// Main thread.
    @cxx
    @implementation
    public static func sharedRoutingArbitrationTokenDestroyed(_ token: UInt64) {
        SharedRoutingArbitratorState.shared.tokenDestroyed(token: token)
    }
}

#endif
