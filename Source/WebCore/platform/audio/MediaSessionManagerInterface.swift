// Copyright (C) 2025 Apple Inc. All rights reserved.
// Copyright (C) 2025-2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.MediaSessionManagerInterface
internal import wtf

/// An 8-bit string of an ASCII literal.
func latin1String(_ literal: Swift.String) -> WTF.String {
    WTF.makeStringFromLatin1Characters(literal.utf8.span)
}

/// Reads a C++ container member in place.
///
/// A const member function called on the member itself, or on the member passed borrowing, copies the whole container
/// first; passed inout, the member is read where it is. `read` must not change it.
@inline(always)
func readCxxContainerInPlace<Container, Result>(
    _ container: inout Container,
    _ read: (inout Container) -> Result
) -> Result {
    read(&container)
}

/// The index of a media type's restrictions in `m_restrictions`.
@inline(always)
private func restrictionsIndex(_ type: WebCore.PlatformMediaSessionMediaType) -> Int {
    Int(type.rawValue)
}

extension WebCore.MediaSessionManagerInterface {
    /// Logs the call's name, then the argument when there is one; builds nothing when it would not log.
    private func logCall(_ method: Swift.String, _ argument: Bool? = nil) {
        #if !RELEASE_LOG_DISABLED
        guard willLog(.Always) else {
            return
        }
        if let argument {
            logFromSwift(latin1String(method), argument)
        } else {
            logFromSwift(latin1String(method))
        }
        #endif
    }

    /// Clears the restrictions of every media type but None.
    @cxx
    @implementation
    public func resetRestrictions() {
        m_restrictions[restrictionsIndex(.Video)] = WebCore.MediaSessionRestrictions()
        m_restrictions[restrictionsIndex(.Audio)] = WebCore.MediaSessionRestrictions()
        m_restrictions[restrictionsIndex(.VideoAudio)] = WebCore.MediaSessionRestrictions()
        m_restrictions[restrictionsIndex(.WebAudio)] = WebCore.MediaSessionRestrictions()
        m_restrictions[restrictionsIndex(.DOMMediaSession)] = WebCore.MediaSessionRestrictions()
    }

    /// Adds `restriction` to the restrictions of media of `type`.
    @cxx
    @implementation
    public func addRestriction(
        _ type: WebCore.PlatformMediaSessionMediaType,
        _ restriction: WebCore.MediaSessionRestrictions
    ) {
        m_restrictions[restrictionsIndex(type)].add(restriction)
    }

    /// Removes `restriction` from the restrictions of media of `type`.
    @cxx
    @implementation
    public func removeRestriction(
        _ type: WebCore.PlatformMediaSessionMediaType,
        _ restriction: WebCore.MediaSessionRestrictions
    ) {
        m_restrictions[restrictionsIndex(type)].remove(restriction)
    }

    /// The restrictions of media of `type`.
    @cxx
    @implementation
    public func restrictions(_ type: WebCore.PlatformMediaSessionMediaType) -> WebCore.MediaSessionRestrictions {
        readCxxContainerInPlace(&m_restrictions) { $0[restrictionsIndex(type)] }
    }

    /// Whether this is the GLib platform's manager, which overrides this; no other manager is.
    @cxx
    @implementation
    public func isMediaSessionManagerGLib() -> Bool {
        false
    }

    /// Whether this manager has activated the audio session; true where the platform has none.
    @cxx
    @implementation
    public func hasActiveAudioSession(_: WebCore.PlatformMediaSessionInterface) -> Bool {
        #if USE_AUDIO_SESSION
        m_becameActive
        #else
        true
        #endif
    }

    /// Updates the now playing info at the next session status update.
    @cxx
    @implementation
    public func updateNowPlayingInfoIfNecessary() {
        scheduleSessionStatusUpdate()
    }

    /// Updates the now playing info, by default as updateNowPlayingInfoIfNecessary() does.
    @cxx
    @implementation
    public func updateNowPlayingInfo() {
        self.updateNowPlayingInfoIfNecessary()
    }

    /// The now playing info's update interval, in seconds: none here; a platform's manager overrides it.
    @cxx
    @implementation
    public func nowPlayingUpdateInterval() -> Double {
        0
    }

    /// Updates the audio session's category at the next session state update.
    @cxx
    @implementation
    public func updateAudioSessionCategoryIfNecessary() {
        scheduleUpdateSessionState()
    }

    /// Updates the session state when a session's state changes: at once when it starts playing, so the audio
    /// session is active with the right category before playback starts, else at the next update.
    @cxx
    @implementation
    public func sessionStateChanged(_ session: WebCore.PlatformMediaSessionInterface) {
        if session.state() == .Playing {
            updateSessionState()
        } else {
            scheduleUpdateSessionState()
        }

        #if !RELEASE_LOG_DISABLED
        scheduleStateLog()
        #endif
    }

    /// Interrupts a session that may not play in the background when, in the background, its wireless playback
    /// target changes.
    @cxx
    @implementation
    public func sessionIsPlayingToWirelessPlaybackTargetChanged(_ session: WebCore.PlatformMediaSessionInterface) {
        if !m_isApplicationInBackground
            || !self.restrictions(session.mediaType()).contains(.BackgroundProcessPlaybackRestricted)
        {
            return
        }

        if session.state() != .Interrupted {
            session.beginInterruption(.EnteringBackground)
        }
    }

    /// Whether the current session supports seeking; false when there is none.
    @cxx
    @implementation
    public func computeSupportsSeeking() -> Bool {
        if let activeSession = currentSession().get() {
            return activeSession.supportsSeeking()
        }

        return false
    }

    /// Whether any session can produce audio.
    @cxx
    @implementation
    public func canProduceAudio() -> Bool {
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get(), session.canProduceAudio() {
                return true
            }
        }

        return false
    }

    /// Tells each session's client that the process is no longer suspended, and activates the audio session if this
    /// manager has not.
    @cxx
    @implementation
    public func processDidResume() {
        if !m_processIsSuspended {
            return
        }
        m_processIsSuspended = false

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.client().processIsSuspendedChanged()
            }
        }
        #endif

        #if USE_AUDIO_SESSION
        if !m_becameActive {
            _ = self.maybeActivateAudioSession()
        }
        #endif
    }

    /// Stops every session.
    @cxx
    @implementation
    public func stopAllMediaPlaybackForProcess() {
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.stopSession()
            }
        }
        #endif
    }

    /// Interrupts every session for the system's sleep, unless the sessions are already interrupted.
    @cxx
    @implementation
    public func processSystemWillSleep() {
        if m_currentInterruption.value != nil {
            return
        }

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.beginInterruption(.SystemSleep)
            }
        }
        #endif
    }

    /// Ends every session's interruption for the system's sleep, letting it resume, unless the sessions are
    /// otherwise interrupted.
    @cxx
    @implementation
    public func processSystemDidWake() {
        if m_currentInterruption.value != nil {
            return
        }

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
            }
        }
        #endif
    }

    /// Ends the interruptions of the sessions that the background or lock restricted, once the application is in the
    /// foreground.
    @cxx
    @implementation
    public func applicationWillEnterForeground(_ suspendedUnderLock: Bool) {
        logCall("applicationWillEnterForeground", suspendedUnderLock)

        if !m_isApplicationInBackground {
            return
        }

        m_isApplicationInBackground = false

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        visitMatchingSessions { session in
            let restrictions = self.restrictions(session.mediaType())
            return (suspendedUnderLock && restrictions.contains(.SuspendedUnderLockPlaybackRestricted))
                || restrictions.contains(.BackgroundProcessPlaybackRestricted)
        } visit: { session in
            session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
        }
        #endif
    }

    /// Interrupts the sessions that the background or lock restricts, once the application is in the background.
    @cxx
    @implementation
    public func applicationDidEnterBackground(_ suspendedUnderLock: Bool) {
        logCall("applicationDidEnterBackground", suspendedUnderLock)

        if m_isApplicationInBackground {
            return
        }

        m_isApplicationInBackground = true

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                let restrictions = self.restrictions(session.mediaType())
                if suspendedUnderLock && restrictions.contains(.SuspendedUnderLockPlaybackRestricted) {
                    session.beginInterruption(.SuspendedUnderLock)
                } else if restrictions.contains(.BackgroundProcessPlaybackRestricted) {
                    session.beginInterruption(.EnteringBackground)
                }
            }
        }
        #endif
    }

    /// Interrupts the sessions that an inactive process restricts.
    @cxx
    @implementation
    public func applicationWillBecomeInactive() {
        logCall("applicationWillBecomeInactive")

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        visitMatchingSessions { session in
            self.restrictions(session.mediaType()).contains(.InactiveProcessPlaybackRestricted)
        } visit: { session in
            session.beginInterruption(.ProcessInactive)
        }
        #endif
    }

    /// Ends the interruptions of the sessions that an inactive process restricted.
    @cxx
    @implementation
    public func applicationDidBecomeActive() {
        logCall("applicationDidBecomeActive")

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        visitMatchingSessions { session in
            self.restrictions(session.mediaType()).contains(.InactiveProcessPlaybackRestricted)
        } visit: { session in
            session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
        }
        #endif
    }

    /// Records whether the device plays to an automotive head unit.
    @cxx
    @implementation
    public func setIsPlayingToAutomotiveHeadUnit(_ isPlayingToAutomotiveHeadUnit: Bool) {
        if isPlayingToAutomotiveHeadUnit == m_isPlayingToAutomotiveHeadUnit {
            return
        }

        logCall("setIsPlayingToAutomotiveHeadUnit", isPlayingToAutomotiveHeadUnit)
        m_isPlayingToAutomotiveHeadUnit = isPlayingToAutomotiveHeadUnit
    }

    /// Whether any session of the group `mediaSessionGroupIdentifier` is paused; false without a group.
    @cxx
    @implementation
    public func mediaPlaybackIsPaused(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) -> Bool {
        var mediaPlaybackIsPaused = false
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            if session.state() == .Paused {
                mediaPlaybackIsPaused = true
            }
        }
        return mediaPlaybackIsPaused
    }

    /// Pauses each session of the group `mediaSessionGroupIdentifier`.
    @cxx
    @implementation
    public func pauseAllMediaPlaybackForGroup(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) {
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            session.pauseSession()
        }
    }

    /// Interrupts each session of the group `mediaSessionGroupIdentifier` as suspended.
    @cxx
    @implementation
    public func suspendAllMediaPlaybackForGroup(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) {
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            session.beginInterruption(.PlaybackSuspended)
        }
        #endif
    }

    /// Ends the interruption of each session of the group `mediaSessionGroupIdentifier`, letting it resume.
    @cxx
    @implementation
    public func resumeAllMediaPlaybackForGroup(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) {
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
        }
        #endif
    }

    /// Suspends the buffering of each session of the group `mediaSessionGroupIdentifier`.
    @cxx
    @implementation
    public func suspendAllMediaBufferingForGroup(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) {
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            session.suspendBuffering()
        }
    }

    /// Resumes the buffering of each session of the group `mediaSessionGroupIdentifier`.
    @cxx
    @implementation
    public func resumeAllMediaBufferingForGroup(_ mediaSessionGroupIdentifier: OptionalMediaSessionGroupIdentifier) {
        visitSessions(inGroup: mediaSessionGroupIdentifier) { session in
            session.resumeBuffering()
        }
    }

    /// Pauses every other playing session that may not play beside `newSession`, when `newSession` is the current
    /// session and its media may not play concurrently.
    @cxx
    @implementation
    public func enforceConcurrentPlaybackRestriction(_ newSession: WebCore.PlatformMediaSessionInterface) {
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        let restrictions = self.restrictions(newSession.mediaType())
        if !restrictions.contains(.ConcurrentPlaybackNotPermitted) {
            return
        }

        // Only the current session claims exclusivity. A session that stopped being current while its admission was
        // in flight, or whose mediaType changed after another session started, would otherwise pause the session that
        // started last.
        guard let current = currentSession().get(), Self.isSameSession(current, newSession) else {
            return
        }

        visitMatchingSessions { otherSession in
            let isNewSession = Self.isSameSession(otherSession, newSession)
            // Only sessions that reached Playing are candidates. A session with preparingToPlay() set hasn't earned
            // that yet, whether it's merely queued behind another admission (sessionWillBeginPlayback() serializes
            // those) or a call from outside that chain (canProduceAudioChanged()) catches it mid-admission, and
            // evicting it here preempts its own admission, which is the only place that should decide its fate.
            let isPlaying = otherSession.state() == .Playing
            let canPlayConcurrently = otherSession.canPlayConcurrently(newSession)
            if isNewSession {
                return false
            }
            if !isPlaying {
                return false
            }
            return !canPlayConcurrently
        } visit: { session in
            session.pauseSession()
        }
        #endif
    }

    /// Enforces the concurrent playback restriction for `session`, whose ability to produce audio changed while it
    /// played.
    @cxx
    @implementation
    public func sessionCanProduceAudioChangedWhilePlaying(_ session: WebCore.PlatformMediaSessionInterface) {
        self.enforceConcurrentPlaybackRestriction(session)
    }

    /// Runs performSessionStatusUpdate() on the main thread's next turn, once for however many requests come before it.
    @cxx
    @implementation
    public func scheduleSessionStatusUpdate() {
        if m_sessionStatusUpdateIsPending {
            return
        }

        m_sessionStatusUpdateIsPending = true
        // The task keeps this manager alive.
        enqueueTaskOnMainThread(
            consuming: .init { [self] in
                m_sessionStatusUpdateIsPending = false
                m_sessionStatusUpdateCountForTesting += 1
                performSessionStatusUpdate()
            }
        )
    }

    /// Runs updateSessionState() on the main thread's next turn, once for however many requests come before it.
    @cxx
    @implementation
    public func scheduleUpdateSessionState() {
        if m_hasScheduledSessionStateUpdate {
            return
        }

        m_hasScheduledSessionStateUpdate = true
        enqueueTaskOnMainThread(
            consuming: .init { [self] in
                updateSessionState()
                m_hasScheduledSessionStateUpdate = false
            }
        )
    }

    /// Activates the audio session now if a session needs it, and again, with a session state update, on the main
    /// thread's next turn.
    @cxx
    @implementation
    public func sessionCanProduceAudioChanged() {
        logSessionCanProduceAudioChanged()

        // Activate synchronously so isActive() reflects the newly-audible state immediately: the WebContent process
        // always holds a RemoteAudioSession, whose tryToSetActive sets m_active optimistically and synchronously, so
        // a 'playing' handler reads the right state without waiting for the task below, which can land after the
        // 'playing' event. A no-op unless activeAudioSessionRequired(); the task's own call coalesces at
        // RemoteAudioSession's IPC FIFO.
        _ = self.maybeActivateAudioSession()

        if m_alreadyScheduledSessionStatedUpdate {
            return
        }

        m_alreadyScheduledSessionStatedUpdate = true
        enqueueTaskOnMainThread(
            consuming: .init { [self] in
                m_alreadyScheduledSessionStatedUpdate = false
                _ = self.maybeActivateAudioSession()
                updateSessionState()
            }
        )
    }

    /// Interrupts every session, and each session added until the interruption ends.
    @cxx
    @implementation
    public func beginInterruption(_ type: WebCore.PlatformMediaSessionInterruptionType) {
        logCall("beginInterruption")

        m_currentInterruption = .init(type)
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.beginInterruption(type)
            }
        }
        #endif
        scheduleUpdateSessionState()
    }

    /// Ends every session's interruption.
    @cxx
    @implementation
    public func endInterruption(_ flags: WebCore.PlatformMediaSessionEndInterruptionFlags) {
        logCall("endInterruption")

        m_currentInterruption = .init()
        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        for weakSession in self.copySessionsToVector() {
            if let session = weakSession.get() {
                session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(flags))
            }
        }
        #endif
    }

    /// Interrupts a session added during an interruption, and updates the session state.
    @cxx
    @implementation
    public func addSession(_ session: WebCore.PlatformMediaSessionInterface) {
        logSessionChange(.Added, session)

        #if ENABLE_VIDEO || ENABLE_WEB_AUDIO
        if let interruption = m_currentInterruption.value {
            session.beginInterruption(interruption)
        }
        #endif

        scheduleUpdateSessionState()
    }

    /// Gives up the audio session when the last session goes, and updates the session state.
    @cxx
    @implementation
    public func removeSession(_ session: WebCore.PlatformMediaSessionInterface) {
        logSessionChange(.Removed, session)

        if hasNoSession() {
            maybeDeactivateAudioSession(.Yes)
        }

        logSessionChange(.LoggerRemoved, session)

        scheduleUpdateSessionState()
    }

    /// Visits each session `isMatching` accepts, as PlatformMediaSessionManager's final forEachMatchingSession() does:
    /// every session is tested before any is visited, and a session that goes away in between is skipped.
    private func visitMatchingSessions(
        _ isMatching: (WebCore.PlatformMediaSessionInterface) -> Bool,
        visit: (WebCore.PlatformMediaSessionInterface) -> Void
    ) {
        // The matching sessions are held weakly, as sessionsMatching() holds them.
        let sessions = self.copySessionsToVector()
        var isMatchingSession: [Bool] = []
        for weakSession in sessions {
            if let session = weakSession.get() {
                isMatchingSession.append(isMatching(session))
            } else {
                isMatchingSession.append(false)
            }
        }
        var index = 0
        for weakSession in sessions {
            defer { index += 1 }
            if isMatchingSession[index] {
                // A matching session is only gone if an earlier visit destroyed it, which cannot happen; a release build
                // skips it.
                let session = weakSession.get()
                assert(session != nil)
                if let session {
                    visit(session)
                }
            }
        }
    }

    /// Visits each session whose client is in the group `groupIdentifier`; none without a group.
    private func visitSessions(
        inGroup groupIdentifier: OptionalMediaSessionGroupIdentifier,
        _ visit: (WebCore.PlatformMediaSessionInterface) -> Void
    ) {
        guard let groupIdentifier = groupIdentifier.value else {
            return
        }

        visitMatchingSessions { session in
            guard let sessionGroupIdentifier = session.client().mediaSessionGroupIdentifier().value else {
                return false
            }
            return sessionGroupIdentifier.isEqual(groupIdentifier)
        } visit: { session in
            visit(session)
        }
    }
}
