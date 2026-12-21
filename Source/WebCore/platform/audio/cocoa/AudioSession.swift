// Copyright (C) 2013-2019 Apple Inc. All rights reserved.
// Copyright (C) 2023 Apple Inc. All rights reserved.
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

#if USE_AUDIO_SESSION

internal import Foundation
internal import Synchronization
internal import os
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.AudioSessionCocoa
internal import WebCore_Private.Core.Logging
internal import WebCore_Private.Core.PlatformMediaSessionTypes
internal import wtf

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

private let mediaLogger = Logger(subsystem: "com.apple.WebKit", category: "Media")
private let webRTCLogger = Logger(subsystem: "com.apple.WebKit", category: "WebRTC")

/// A Swift string as a WTF string.
func wtfStringFromSwift(_ string: Swift.String) -> WTF.String {
    WTF.String(Array(string.utf16).span)
}

extension WebCore.AudioSession {
    /// ALWAYS_LOG(LOGIDENTIFIER, message), where function is the C++ member's name.
    private func logAlways(_ function: Swift.String, _ message: @autoclosure () -> Swift.String = "") {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .always("\(message())", function: function)
        #endif
    }

    /// The number of times the session became active, for tests.
    @cxx
    @implementation
    public func activationCountForTesting() -> UInt64 {
        m_activationCountForTesting
    }

    /// Records whether the session is active.
    @cxx
    @implementation
    public func setActive(_ active: Bool) {
        m_active = active
    }

    /// The route sharing policy of a session that does not pick one.
    @cxx
    @implementation
    public func routeSharingPolicy() -> WebCore.RouteSharingPolicy {
        .Default
    }

    /// Marks the session interrupted and tells the interruption observers.
    @cxx
    @implementation
    public func beginInterruption() {
        logAlways("beginInterruption")
        if m_isInterrupted {
            webRTCLogger.error("AudioSession::beginInterruption but session is already interrupted!")
            return
        }
        m_isInterrupted = true
        WebCore.AudioSession.notifyInterruptionObserversOfBegin()
        notifyAudioSessionObservers { $0.beginAudioSessionInterruption() }
    }

    /// Marks the session uninterrupted and tells the interruption observers whether playback may resume.
    @cxx
    @implementation
    public func endInterruption(_ mayResume: WebCore.AudioSessionMayResume) {
        logAlways("endInterruption")
        if !m_isInterrupted {
            webRTCLogger.error("AudioSession::endInterruption but session is already uninterrupted!")
            return
        }
        m_isInterrupted = false

        WebCore.AudioSession.notifyInterruptionObserversOfEnd(mayResume)
        notifyAudioSessionObservers { $0.endAudioSessionInterruption(mayResume: mayResume == .Yes) }
    }

    /// Sets the category that overrides the requested one, and applies it unless it is None.
    @cxx
    @implementation
    public func setCategoryOverride(_ category: WebCore.AudioSession.CategoryType) {
        if m_categoryOverride == category {
            return
        }

        logAlways("setCategoryOverride")

        m_categoryOverride = category
        if category != .None {
            setCategory(category, category == .PlayAndRecord ? .VideoChat : .Default, .Default)
        }
    }

    /// The category that overrides the requested one, or None.
    @cxx
    @implementation
    public func categoryOverride() -> WebCore.AudioSession.CategoryType {
        m_categoryOverride
    }
}

// MARK: Observers in Swift

/// What the shared audio session tells an observer in Swift.
///
/// A Swift observer cannot subclass the session's C++ observer classes. It hears the session's interruptions and, on
/// macOS, changes to its hardware muted state, buffer size or sample rate. Each call is on the main thread, after the
/// session's C++ observers have been told.
@_spi(WebKitGPU)
@MainActor
public protocol AudioSessionObserver: AnyObject, Sendable {
    /// The session was interrupted.
    func beginAudioSessionInterruption()
    /// The session's interruption ended, and whether playback may resume.
    func endAudioSessionInterruption(mayResume: Bool)
    /// The session's hardware muted state, buffer size or sample rate changed.
    func audioSessionConfigurationDidChange()
}

/// An observer's registration with the shared audio session.
///
/// It lasts from `observeAudioSession(_:)` until it is destroyed. Only that function makes one, and it cannot be
/// copied, so the observer is unregistered exactly once.
@_spi(WebKitGPU)
public struct AudioSessionObservation: ~Copyable {
    private let identifier: UInt64

    fileprivate init(identifier: UInt64) {
        self.identifier = identifier
    }

    deinit {
        dispatchPrecondition(condition: .onQueue(.main))
        WebCore.AudioSession.singleton().observerWillBeRemoved()
        audioSessionObservers.withLock { observers in
            observers.entries.removeAll { $0.identifier == identifier }
        }
    }
}

extension WebCore.AudioSession {
    // Swift reaches the session's private entries only from an extension in this file.
    fileprivate func observerWasAdded() {
        swiftObserverWasAdded()
    }

    fileprivate func observerWillBeRemoved() {
        swiftObserverWillBeRemoved()
    }
}

private struct AudioSessionObservers {
    struct Entry {
        let identifier: UInt64
        weak var observer: (any AudioSessionObserver)?
    }

    var entries: [Entry] = []
    var nextIdentifier: UInt64 = 1
}

/// The registered observers, held weakly, so no observer's last reference drops while the lock is held.
private let audioSessionObservers = Mutex(AudioSessionObservers())

/// Registers the observer with the shared audio session, which holds it weakly, until the observation is destroyed.
@_spi(WebKitGPU)
@MainActor
public func observeAudioSession(_ observer: any AudioSessionObserver) -> AudioSessionObservation {
    let identifier = audioSessionObservers.withLock { observers in
        let identifier = observers.nextIdentifier
        observers.nextIdentifier += 1
        observers.entries.append(AudioSessionObservers.Entry(identifier: identifier, observer: observer))
        return identifier
    }
    WebCore.AudioSession.singleton().observerWasAdded()
    return AudioSessionObservation(identifier: identifier)
}

/// How many observers are registered, which a session counts with its C++ configuration observers.
func audioSessionObserverCount() -> Int {
    audioSessionObservers.withLock { $0.entries.count }
}

/// Tells each registered observer.
///
/// The list is taken under the lock and called after it is released, so an observer may register or unregister one
/// from its call. As with the C++ observers, one unregistered during the round is still told in it, and one registered
/// during it is not. With no observer, it does not require the main thread.
func notifyAudioSessionObservers(_ notify: @MainActor (any AudioSessionObserver) -> Void) {
    let observers = audioSessionObservers.withLock { observers in
        observers.entries.compactMap(\.observer)
    }
    if observers.isEmpty {
        return
    }
    MainActor.assumeIsolated {
        for observer in observers {
            notify(observer)
        }
    }
}

// FIXME: Move these to Swift when PAL's module declares the smart routing SPI, which AVFoundationSPI.h declares outside it.
@objc
private protocol AudioSessionSmartRoutingSPI {
    @objc(eligibleForBTSmartRoutingConsideration)
    var audioSessionIsEligibleForBTSmartRouting: Bool { get }
    @objc(setEligibleForBTSmartRoutingConsideration:error:)
    func setAudioSessionEligibleForBTSmartRouting(_ inValue: Bool, error outError: AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
}

@objc
private protocol AudioSessionSharedInstance {
    @objc(sharedInstance)
    static func sharedAudioSessionForSmartRouting() -> AnyObject
}

private func audioSessionClassSupportingSmartRouting() -> AnyClass? {
    guard AVFoundationFrameworkIsAvailable, let audioSessionClass = NSClassFromString("AVAudioSession") as? NSObject.Type else {
        return nil
    }
    guard audioSessionClass.instancesRespond(to: NSSelectorFromString("setEligibleForBTSmartRoutingConsideration:error:")),
        audioSessionClass.instancesRespond(to: NSSelectorFromString("eligibleForBTSmartRoutingConsideration"))
    else {
        return nil
    }
    return audioSessionClass
}

/// AVAudioSession, where it has the smart routing SPI.
private let smartRoutingAudioSessionClass: AnyClass? = audioSessionClassSupportingSmartRouting()

#if HAVE_AVAUDIOSESSION_SMARTROUTING
/// Asks the session to be eligible for Smart Routing or not, and logs the error it returns, which may be nil, on failure.
private func setSessionEligibleForSmartRouting(_ session: AnyObject, _ eligible: Bool) {
    var error: NSError?
    // U7: the setter writes an autoreleased NSError, or nothing, through a pointer to this local, which outlives the call.
    if unsafe session.setAudioSessionEligibleForBTSmartRouting?(eligible, error: &error) == false {
        let description = error?.localizedDescription ?? "(null)"
        mediaLogger.error("failed to set eligible to \(eligible ? 1 : 0) with error: \(description, privacy: .private)")
    }
}
#endif

extension WebCore.AudioSessionCocoa {
    @cxx
    @implementation
    static func setEligibleForSmartRoutingInternal(_ eligible: Bool) {
        #if HAVE_AVAUDIOSESSION_SMARTROUTING
        guard WebCore.AudioSession.shouldManageAudioSessionCategory(), let audioSessionClass = smartRoutingAudioSessionClass else {
            return
        }

        mediaLogger.log("AudioSession::setEligibleForSmartRouting() \(eligible)")

        guard let session = audioSessionClass.sharedAudioSessionForSmartRouting?() else {
            return
        }
        guard session.audioSessionIsEligibleForBTSmartRouting != eligible else {
            return
        }

        setSessionEligibleForSmartRouting(session, eligible)
        #endif
    }

    @cxx
    @implementation
    func setCategory(_ newCategory: WebCore.AudioSession.CategoryType, _: WebCore.AudioSession.Mode, _: WebCore.RouteSharingPolicy) {
        // Disclaim support for Smart Routing when we are not generating audio.
        setEligibleForSmartRouting(isActive() && newCategory != WebCore.AudioSessionCategory.None, .No)
    }

    /// Records whether the session is eligible for Smart Routing, and tells the system on the activation queue.
    @cxx
    @implementation
    public func setEligibleForSmartRouting(_ isEligible: Bool, _ forceUpdate: WebCore.AudioSessionCocoa.ForceUpdate) {
        if forceUpdate == .No && m_isEligibleForSmartRouting == isEligible {
            return
        }

        m_isEligibleForSmartRouting = isEligible
        // U6: the activation queue makes the system call off the caller's thread. The closure captures
        // only a Bool and calls a static member, so nothing it touches is shared.
        m_workQueue.get().dispatch(consuming: .init { WebCore.AudioSessionCocoa.setEligibleForSmartRoutingInternal(isEligible) })
    }
}

extension WebCore.RouteSharingPolicy {
    var logName: Swift.String {
        switch self {
        case .Default: "Default"
        case .LongFormAudio: "LongFormAudio"
        case .Independent: "Independent"
        case .LongFormVideo: "LongFormVideo"
        @unknown default: preconditionFailure()
        }
    }
}

extension WebCore.AudioSession.CategoryType {
    var logName: Swift.String {
        switch self {
        case .None: "None"
        case .AmbientSound: "AmbientSound"
        case .SoloAmbientSound: "SoloAmbientSound"
        case .MediaPlayback: "MediaPlayback"
        case .RecordAudio: "RecordAudio"
        case .PlayAndRecord: "PlayAndRecord"
        case .AudioProcessing: "AudioProcessing"
        @unknown default: preconditionFailure()
        }
    }
}

extension WebCore.AudioSession.Mode {
    var logName: Swift.String {
        switch self {
        case .Default: "Default"
        case .VideoChat: "VideoChat"
        case .MoviePlayback: "MoviePlayback"
        @unknown default: preconditionFailure()
        }
    }
}

extension WebCore.AudioSessionRoutingArbitrationError {
    var logName: Swift.String {
        switch self {
        case .None: "None"
        case .Failed: "Failed"
        case .Cancelled: "Cancelled"
        @unknown default: preconditionFailure()
        }
    }
}

extension WebCore {
    /// The route sharing policy's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ policy: WebCore.RouteSharingPolicy) -> WTF.String {
        latin1String(policy.logName)
    }

    /// The category's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ category: WebCore.AudioSession.CategoryType) -> WTF.String {
        latin1String(category.logName)
    }

    /// The mode's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ mode: WebCore.AudioSession.Mode) -> WTF.String {
        latin1String(mode.logName)
    }

    /// The routing arbitration error's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ error: WebCore.AudioSessionRoutingArbitrationError) -> WTF.String {
        latin1String(error.logName)
    }

    /// Whether the default route changed, as No or Yes, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(
        _ changed: WebCore.AudioSessionRoutingArbitrationDefaultRouteChanged
    ) -> WTF.String {
        switch changed {
        case .No: latin1String("No")
        case .Yes: latin1String("Yes")
        @unknown default: preconditionFailure()
        }
    }

    /// The sound stage size's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ size: WebCore.AudioSession.SoundStageSize) -> WTF.String {
        switch size {
        case .Automatic: latin1String("Automatic")
        case .Small: latin1String("Small")
        case .Medium: latin1String("Medium")
        case .Large: latin1String("Large")
        @unknown default: preconditionFailure()
        }
    }
}

#endif // USE_AUDIO_SESSION
