// Copyright (C) 2014-2021 Apple Inc. All rights reserved.
// Copyright (C) 2014-2025 Apple Inc. All rights reserved.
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

#if ENABLE_VIDEO || ENABLE_WEB_AUDIO

internal import WebCore_Private.Core.Logging
internal import WebCore_Private.Core.PlatformMediaSession
internal import wtf

extension WebCore.PlatformMediaSession {
    /// Adds the session to its manager when it becomes active, and removes it when it stops being active.
    @cxx
    @implementation
    public override func setActive(_ active: Bool) {
        if m_active == active {
            return
        }
        m_active = active

        if let manager = client().sessionManager().get() {
            if m_active {
                manager.addSession(self)
            } else {
                manager.removeSession(self)
            }
        }
    }

    /// Calls setState through the interface, so that MediaElementSession's override runs.
    private func setStateVirtually(_ state: WebCore.PlatformMediaSessionState) {
        let session: WebCore.PlatformMediaSessionInterface = self
        session.setState(state)
    }

    /// Logs the call's name, then the message when there is one.
    private func logCall(_ method: Swift.String, _ message: @autoclosure () -> Swift.String = "") {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .always("\(message())", function: method)
        #endif
    }

    /// Records the session's state, and tells the manager when it changes.
    @cxx
    @implementation
    public override func setState(_ state: WebCore.PlatformMediaSessionState) {
        if state == m_state {
            return
        }

        let canProduceAudio = self.canProduceAudio()
        logCall("setState", "\(stateName(state)), canProduceAudio=\(canProduceAudio)")

        m_state = state
        if m_state == .Playing && canProduceAudio {
            setHasPlayedAudiblySinceLastInterruption(true)
        }

        if let manager = client().sessionManager().get() {
            manager.sessionStateChanged(self)
        }
    }

    /// The number of interruptions on the stack that the session did not ignore.
    @cxx
    @implementation
    public func activeInterruptionCount() -> Int {
        var count = 0
        for interruption in m_interruptionStack where !interruption.ignored {
            count += 1
        }
        return count
    }

    /// The type of the innermost interruption, or NoInterruption when the session is not interrupted.
    @cxx
    @implementation
    public override func interruptionType() -> WebCore.PlatformMediaSessionInterruptionType {
        readCxxContainerInPlace(&m_interruptionStack) { stack in
            if stack.size() == 0 {
                return .NoInterruption
            }
            return stack[Int(stack.size()) - 1].type
        }
    }

    /// Settles an admission that succeeded.
    ///
    /// Returns false, leaving the state alone, when the session was paused while the admission was in flight.
    @cxx
    @implementation
    public override func commitPlaybackAdmission(_ stateAtStart: WebCore.PlatformMediaSessionState) -> Bool {
        m_preparingToPlay = false

        // If the session was paused while the admission was in flight, and was not paused when it started, the pause
        // stands. The play promise still resolves (clientWillBeginPlayback() resolves whatever this returns); false
        // only stops the caller from enforcing exclusivity for a session that never claimed it.
        if state() == .Paused && stateAtStart != .Paused {
            return false
        }

        m_stateToRestore = .Playing
        setStateVirtually(.Playing)
        return true
    }

    /// Records whether the session plays to a wireless target, and tells the manager when that changes.
    @cxx
    @implementation
    public override func isPlayingToWirelessPlaybackTargetChanged(_ isWireless: Bool) {
        if isWireless == m_isPlayingToWirelessPlaybackTarget {
            return
        }

        m_isPlayingToWirelessPlaybackTarget = isWireless

        if let manager = client().sessionManager().get() {
            manager.sessionIsPlayingToWirelessPlaybackTargetChanged(self)
        }
    }

    /// Whether the session needs an active audio session: it has media, is playing, and can produce audio.
    @cxx
    @implementation
    public override func activeAudioSessionRequired() -> Bool {
        if mediaType() == .None {
            return false
        }
        if state() != .Playing {
            return false
        }
        return canProduceAudio()
    }

    /// Records that a playing session has played audibly once it can produce audio, and tells the manager.
    @cxx
    @implementation
    public override func canProduceAudioChanged() {
        if m_state == .Playing && canProduceAudio() {
            setHasPlayedAudiblySinceLastInterruption(true)
        }

        if let manager = client().sessionManager().get() {
            manager.sessionCanProduceAudioChanged()
            // The media type may have changed (typically from Video to VideoAudio once the player has found the audio
            // tracks). The admission looked up the restrictions for the old type, so a playing session claims
            // exclusivity now if the new type does not permit concurrent playback.
            if m_state == .Playing {
                manager.sessionCanProduceAudioChangedWhilePlaying(self)
            }
        }
    }

    /// Whether play is intended while an admission is in flight.
    @cxx
    @implementation
    public override func preparingToPlay() -> Bool {
        m_preparingToPlay
    }

    /// Tells the manager that the client's characteristics, or its position when `positionChanged`, changed.
    @cxx
    @implementation
    public override func clientCharacteristicsChanged(_ positionChanged: Bool) {
        if let manager = client().sessionManager().get() {
            manager.clientCharacteristicsChanged(self, positionChanged)
        }
    }

    /// Records whether the session is the one the system shows as now playing.
    @cxx
    @implementation
    public override func setActiveNowPlayingSession(_ isActiveNowPlayingSession: Bool) {
        if isActiveNowPlayingSession == m_isActiveNowPlayingSession {
            return
        }

        m_isActiveNowPlayingSession = isActiveNowPlayingSession
    }

    /// Whether this session may keep playing while `otherSession` plays.
    ///
    /// Sessions of different types may, unless both play audio; otherwise only sessions of one group where either has a
    /// media stream source.
    @cxx
    @implementation
    public override func canPlayConcurrently(_ otherSession: borrowing WebCore.PlatformMediaSessionInterface) -> Bool {
        let mediaType = self.mediaType()
        let otherMediaType = otherSession.mediaType()
        if otherMediaType != mediaType && (!isPlayingAudio(mediaType) || !isPlayingAudio(otherMediaType)) {
            return true
        }

        let groupID = client().mediaSessionGroupIdentifier()
        let otherGroupID = otherSession.client().mediaSessionGroupIdentifier()
        guard let groupID = groupID.value, let otherGroupID = otherGroupID.value, groupID.isEqual(otherGroupID) else {
            return false
        }

        return client().hasMediaStreamSource() || otherSession.client().hasMediaStreamSource()
    }

    /// Whether the session's innermost active interruption is the system's.
    @cxx
    @implementation
    public override func blockedBySystemInterruption() -> Bool {
        self.activeInterruptionCount() != 0 && self.interruptionType() == .SystemInterruption
    }

    /// Puts an interruption on the stack, ignored when another one is already active.
    @cxx
    @implementation
    public func pushInterruption(_ type: WebCore.PlatformMediaSessionInterruptionType, _ ignored: Bool) {
        var interruption = WebCore.PlatformMediaSession.Interruption()
        interruption.type = type
        interruption.ignored = ignored
        m_interruptionStack.append(consuming: interruption)
    }

    /// The number of interruptions on the stack.
    private func interruptionCount() -> Int {
        readCxxContainerInPlace(&m_interruptionStack) { Int($0.size()) }
    }

    /// Starts an interruption, and suspends the client's playback unless one is already active or the client overrides it.
    @cxx
    @implementation
    public override func beginInterruption(_ type: WebCore.PlatformMediaSessionInterruptionType) {
        assert(type != .NoInterruption)

        logCall(
            "beginInterruption",
            "state = \(stateName(m_state)), interruption count = \(interruptionCount()), type = \(interruptionTypeName(type))"
        )

        if activeInterruptionCount() != 0 {
            pushInterruption(type, true)
            return
        }
        if client().shouldOverrideBackgroundPlaybackRestriction(type) {
            logCall("beginInterruption", "returning early because client says to override interruption")
            pushInterruption(type, true)
            return
        }
        pushInterruption(type, false)

        // A playback admission may still be in flight. If so the session is not in State::Playing yet even though play
        // is intended, and it restores State::Playing when the interruption ends.
        m_stateToRestore = m_preparingToPlay ? .Playing : state()
        m_notifyingClient = true
        setStateVirtually(.Interrupted)
        client().suspendPlayback()
        m_notifyingClient = false
    }

    /// Ends the innermost interruption, and restores the session's state when it was the last active one.
    @cxx
    @implementation
    public override func endInterruption(_ flags: WebCore.PlatformMediaSessionEndInterruptionFlagsSet) {
        if interruptionCount() == 0 {
            logCall("endInterruption", "!! ignoring spurious interruption end !!")
            return
        }

        let ignored = readCxxContainerInPlace(&m_interruptionStack) { stack in
            let ignored = stack[Int(stack.size()) - 1].ignored
            stack.removeLast()
            return ignored
        }
        logCall(
            "endInterruption",
            "flags = \(Int(flags.toRaw())), interruption count = \(interruptionCount()) type = \(interruptionTypeName(self.interruptionType()))"
        )

        if activeInterruptionCount() != 0 || ignored {
            return
        }

        // An admission in flight means play is intended, whatever this session was doing when the interruption began.
        // The same rule as beginInterruption(), which cannot apply it for an admission that only started once the
        // session was already interrupted.
        let stateToRestore = m_preparingToPlay ? WebCore.PlatformMediaSessionState.Playing : m_stateToRestore
        logCall("endInterruption", "restoring state \(stateName(stateToRestore))")

        m_stateToRestore = .Idle
        setStateVirtually(stateToRestore)

        if stateToRestore == .Autoplaying {
            client().resumeAutoplaying()
        }

        let shouldResume = flags.contains(.MayResumePlaying) && stateToRestore == .Playing
        client().mayResumePlayback(shouldResume)
    }

    /// Notes that the client is about to autoplay, or restores it as the state after an interruption.
    @cxx
    @implementation
    public override func clientWillBeginAutoplaying() {
        if m_notifyingClient {
            return
        }

        logCall("clientWillBeginAutoplaying", "state = \(stateName(m_state))")
        if state() == .Interrupted {
            m_stateToRestore = .Autoplaying
            logCall("clientWillBeginAutoplaying", "      setting stateToRestore to \"Autoplaying\"")
            return
        }

        setStateVirtually(.Autoplaying)
    }

    /// Pauses the session, or remembers to restore a pause when an interruption ends; returns whether it paused.
    @cxx
    @implementation
    public func processClientWillPausePlayback(
        _ shouldDelayCallingUpdateNowPlaying: WebCore.DelayCallingUpdateNowPlaying
    ) -> Bool {
        if m_notifyingClient {
            return true
        }

        logCall("processClientWillPausePlayback", "state = \(stateName(m_state))")
        if state() == .Interrupted {
            m_stateToRestore = .Paused
            logCall("processClientWillPausePlayback", "      setting stateToRestore to \"Paused\"")
            return false
        }

        // Clear m_preparingToPlay: if play()'s admission IPC is in flight, this tells the admission callback that the
        // user has paused and the play should not override the pause state.
        m_preparingToPlay = false
        setStateVirtually(.Paused)
        if let manager = client().sessionManager().get() {
            manager.sessionWillEndPlayback(self, shouldDelayCallingUpdateNowPlaying)
        }
        return true
    }

    /// Pauses the session for the client, returning whether the pause took effect.
    @cxx
    @implementation
    public override func clientWillPausePlayback() -> Bool {
        logCall("clientWillPausePlayback")
        return processClientWillPausePlayback(.No)
    }

    /// Pauses the session because the page is being suspended.
    @cxx
    @implementation
    public override func clientWillBeDOMSuspended() {
        logCall("clientWillBeDOMSuspended")
        _ = processClientWillPausePlayback(.Yes)
    }

    /// Suspends the client's playback, and remembers to restore a pause when an interruption ends.
    @cxx
    @implementation
    public override func pauseSession() {
        logCall("pauseSession")

        if state() == .Interrupted {
            m_stateToRestore = .Paused
        }

        client().suspendPlayback()
    }

    /// Suspends the client's playback and takes the session off its manager.
    @cxx
    @implementation
    public override func stopSession() {
        logCall("stopSession")
        client().suspendPlayback()
        if let manager = client().sessionManager().get() {
            manager.removeSession(self)
        }
    }

    #if !RELEASE_LOG_DISABLED
    /// The session's media type and state, for log lines.
    @cxx
    @implementation
    public override func description() -> WTF.String {
        latin1String(mediaTypeName(mediaType()) + ", " + stateName(state()))
    }
    #endif
}

/// Whether a session of `mediaType` plays audio.
private func isPlayingAudio(_ mediaType: WebCore.PlatformMediaSessionMediaType) -> Bool {
    #if ENABLE_VIDEO
    mediaType == .VideoAudio || mediaType == .Audio
    #else
    false
    #endif
}

/// The session state's name.
private func stateName(_ state: WebCore.PlatformMediaSessionState) -> Swift.String {
    switch state {
    case .Idle: "Idle"
    case .Autoplaying: "Autoplaying"
    case .Playing: "Playing"
    case .Paused: "Paused"
    case .Interrupted: "Interrupted"
    @unknown default: preconditionFailure()
    }
}

/// The interruption type's name.
///
/// PageNotVisible traps: it is never logged.
private func interruptionTypeName(_ type: WebCore.PlatformMediaSessionInterruptionType) -> Swift.String {
    switch type {
    case .NoInterruption: "NoInterruption"
    case .SystemSleep: "SystemSleep"
    case .EnteringBackground: "EnteringBackground"
    case .SystemInterruption: "SystemInterruption"
    case .SuspendedUnderLock: "SuspendedUnderLock"
    case .InvisibleAutoplay: "InvisibleAutoplay"
    case .ProcessInactive: "ProcessInactive"
    case .PlaybackSuspended: "PlaybackSuspended"
    default: preconditionFailure()
    }
}

/// The media type's name.
private func mediaTypeName(_ mediaType: WebCore.PlatformMediaSessionMediaType) -> Swift.String {
    switch mediaType {
    case .None: "None"
    case .Video: "Video"
    case .VideoAudio: "VideoAudio"
    case .Audio: "Audio"
    case .WebAudio: "WebAudio"
    case .DOMMediaSession: "DOMMediaSession"
    @unknown default: preconditionFailure()
    }
}

extension WebCore {
    /// The session state's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ state: WebCore.PlatformMediaSessionState) -> WTF.String {
        latin1String(stateName(state))
    }

    /// The interruption type's name, for log lines.
    ///
    /// PageNotVisible traps: it is never logged.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ type: WebCore.PlatformMediaSessionInterruptionType) -> WTF.String {
        latin1String(interruptionTypeName(type))
    }

    /// The media type's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(_ mediaType: WebCore.PlatformMediaSessionMediaType) -> WTF.String {
        latin1String(mediaTypeName(mediaType))
    }

    /// The remote control command's name, for log lines.
    @cxx
    @implementation
    public static func convertEnumerationToString(
        _ command: WebCore.PlatformMediaSessionRemoteControlCommandType
    ) -> WTF.String {
        let name =
            switch command {
            case .NoCommand: "NoCommand"
            case .PlayCommand: "PlayCommand"
            case .PauseCommand: "PauseCommand"
            case .StopCommand: "StopCommand"
            case .TogglePlayPauseCommand: "TogglePlayPauseCommand"
            case .BeginSeekingBackwardCommand: "BeginSeekingBackwardCommand"
            case .EndSeekingBackwardCommand: "EndSeekingBackwardCommand"
            case .BeginSeekingForwardCommand: "BeginSeekingForwardCommand"
            case .EndSeekingForwardCommand: "EndSeekingForwardCommand"
            case .SeekToPlaybackPositionCommand: "SeekToPlaybackPositionCommand"
            case .SkipForwardCommand: "SkipForwardCommand"
            case .SkipBackwardCommand: "SkipBackwardCommand"
            case .NextTrackCommand: "NextTrackCommand"
            case .PreviousTrackCommand: "PreviousTrackCommand"
            case .BeginScrubbingCommand: "BeginScrubbingCommand"
            case .EndScrubbingCommand: "EndScrubbingCommand"
            @unknown default: preconditionFailure()
            }
        return latin1String(name)
    }
}

#endif // ENABLE_VIDEO || ENABLE_WEB_AUDIO
