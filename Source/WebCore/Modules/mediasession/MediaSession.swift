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

#if ENABLE_MEDIA_SESSION

internal import WebCore_Private.Core.MediaSession
internal import WebCore_Private.Core.MediaSessionCaptionTrack
internal import WebCore_Private.Core.MediaSessionCoordinator
internal import WebCore_Private.Core.MediaMetadata
internal import WebCore_Private.Core.HTMLMediaElement
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.ExceptionOr

extension WebCore.MediaSession {
    /// Whether the session's playback state is playing.
    @cxx
    @implementation
    public func isPlaying() -> Swift.Bool {
        m_playbackState == .Playing
    }

    /// Whether the session is playing and its position has reached its duration.
    @cxx
    @implementation
    public func isEnded() -> Swift.Bool {
        if m_playbackState == .Playing, let positionState = m_positionState.value {
            return positionState.position >= positionState.duration
        }
        return false
    }

    /// Records the current position as the last reported one, when the session has a position state.
    @cxx
    @implementation
    public func updateReportedPosition() {
        if var positionState = m_positionState.value, let currentPosition = currentPosition().value {
            positionState.position = currentPosition
            m_positionState = .init(positionState)
            m_lastReportedPosition = .init(currentPosition)
            m_timeAtLastPositionUpdate = WTF.MonotonicTime.now()
        }
    }

    /// Reports the position, sets the playing state, and notifies the position state observers.
    @cxx
    @implementation
    public func willBeginPlayback() {
        updateReportedPosition()
        m_playbackState = .Playing
        notifyPositionStateObservers()
    }

    /// Reports the position, sets the paused state, and notifies the position state observers.
    @cxx
    @implementation
    public func willPausePlayback() {
        updateReportedPosition()
        m_playbackState = .Paused
        notifyPositionStateObservers()
    }

    /// Leaves the coordinator when the page enters the back/forward cache.
    @cxx
    @implementation
    public func suspend(_ reason: WebCore.ReasonForSuspension) {
        #if ENABLE_MEDIA_SESSION_COORDINATOR
        if reason == .BackForwardCache {
            _ = m_coordinator.get().leave()
        }
        #endif
    }

    /// Closes the coordinator.
    @cxx
    @implementation
    public func stop() {
        #if ENABLE_MEDIA_SESSION_COORDINATOR
        m_coordinator.get().close()
        #endif
    }

    /// The reported position advanced by the time elapsed at the playback rate and clamped to the duration, or NaN when unknown.
    @cxx
    @implementation
    public func currentPositionOrNaN() -> Swift.Double {
        guard let positionState = m_positionState.value, let lastReportedPosition = m_lastReportedPosition.value else {
            return .nan
        }
        let actualPlaybackRate = m_playbackState == .Playing ? positionState.playbackRate : 0
        let now = WTF.MonotonicTime.now().secondsSinceEpoch().value()
        let elapsedTime = (now - m_timeAtLastPositionUpdate.secondsSinceEpoch().value()) * actualPlaybackRate
        let candidate = lastReportedPosition + elapsedTime
        let bounded = positionState.duration < candidate ? positionState.duration : candidate
        return 0 < bounded ? bounded : 0
    }

    /// The position state's duration, or zero without one.
    @cxx
    @implementation
    public func mediaSessionDuration() -> WTF.MediaTime {
        if let positionState = m_positionState.value {
            return WTF.MediaTime.createWithDouble(positionState.duration)
        }
        return WTF.MediaTime.zero
    }

    /// The cached caption display mode, read from the caption preferences the first time.
    @cxx
    @implementation
    public func captionDisplayMode() -> WebCore.CaptionUserPreferencesDisplayMode {
        if let displayMode = m_captionDisplayMode.value {
            return displayMode
        }
        if let captionPreferences = captionPreferences().get() {
            let displayMode = captionPreferences.captionDisplayMode()
            m_captionDisplayMode = .init(displayMode)
            return displayMode
        }
        return .ForcedOnly
    }

    /// Logs a line at the always level, as C++'s ALWAYS_LOG(LOGIDENTIFIER, ...) does.
    private func alwaysLog(_ message: @autoclosure () -> WTF.LogMessage, function: Swift.String = #function) {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: "MediaSession", identifier: logIdentifier())
            .always(message(), function: function)
        #endif
    }

    /// Calls the action handler for the action, without the optional details.
    private func callActionHandler(
        action: WebCore.MediaSessionAction,
        triggerGestureIndicator: WebCore.MediaSession.TriggerGestureIndicator
    ) {
        var details = WebCore.MediaSessionActionDetails()
        details.action = action
        _ = callActionHandler(details, triggerGestureIndicator)
    }

    #if ENABLE_MEDIA_SESSION_COORDINATOR
    /// Records the ready state, and notifies the observers when it changes.
    @cxx
    @implementation
    public func setReadyState(_ state: WebCore.MediaSessionReadyState) {
        if m_readyState == state {
            return
        }

        // MediaSessionReadyState has no LogArgument specialization, so C++ logs its integer value.
        alwaysLog("\(state.rawValue)")

        m_readyState = state
        notifyReadyStateObservers()
    }
    #endif

    /// Records the playback state, and tells the platform session when playback starts or stops.
    @cxx
    @implementation
    public func setPlaybackState(_ state: WebCore.MediaSessionPlaybackState) {
        if m_playbackState == state {
            return
        }

        // C++'s LogArgument<MediaSessionPlaybackState> prints the enumeration's name.
        alwaysLog("\(WebCore.convertEnumerationToString(state))")

        updateReportedPosition()

        if state == .Playing {
            // Registers this session in the manager's sessions() set synchronously, the same way
            // HTMLMediaElement::playInternal() already does, independent of whether the admission below
            // ever completes, so beginInterruption()'s forEachSession() can find this session immediately,
            // not just once its (now always asynchronous) admission settles.
            m_platformSession.get().setActive(true)
            _ = m_platformSession.get().clientWillBeginPlayback()
        } else if m_playbackState == .Playing {
            _ = m_platformSession.get().clientWillPausePlayback()
        }

        m_playbackState = state
        notifyPlaybackStateObservers()
    }

    /// Calls the play action handler when the interruption ended in a way that allows resuming.
    @cxx
    @implementation
    public func mayResumePlayback(_ shouldResume: Swift.Bool) {
        alwaysLog("shouldResume: \(shouldResume)")
        if shouldResume {
            callActionHandler(action: .Play, triggerGestureIndicator: .Yes)
        }
    }

    /// Calls the pause action handler, unless the session suppresses it on interruption.
    @cxx
    @implementation
    public func suspendPlayback() {
        #if WTF_PLATFORM_COCOA
        if m_shouldSuppressMediaSessionPauseActionOnInterruption {
            return
        }
        #endif

        alwaysLog("")
        callActionHandler(action: .Pause, triggerGestureIndicator: .Yes)
    }

    /// Sends the toggle captions action for the YouTube quirk when the display mode and the enabled state disagree.
    @cxx
    @implementation
    public func captionPreferencesChanged() {
        guard let captionPreferences = captionPreferences().get() else {
            return
        }

        let newDisplayMode = captionPreferences.captionDisplayMode()
        if m_captionDisplayMode.value == newDisplayMode {
            return
        }
        m_captionDisplayMode = .init(newDisplayMode)

        if !m_needsYouTubeCaptionsQuirk {
            return
        }

        switch newDisplayMode {
        case .AlwaysOn:
            if m_captionsEnabled {
                break
            }

            // CaptionUserPreferencesDisplayMode has no LogArgument specialization, so C++ logs its integer value.
            alwaysLog("newMode: \(newDisplayMode.rawValue), sending toggle action")
            // C++ passes `{ }` for the second argument, which is TriggerGestureIndicator::No.
            callActionHandler(action: .Togglecaptions, triggerGestureIndicator: .No)
        case .ForcedOnly:
            if !m_captionsEnabled {
                break
            }

            alwaysLog("newMode: \(newDisplayMode.rawValue), sending toggle action")
            callActionHandler(action: .Togglecaptions, triggerGestureIndicator: .No)
        default:
            // Automatic and Manual do nothing.
            break
        }
    }

    /// Records whether captions are enabled, and tells the active media element when that changes.
    @cxx
    @implementation
    public func setCaptionsEnabled(_ enabled: Swift.Bool) {
        if m_captionsEnabled == enabled {
            return
        }
        m_captionsEnabled = enabled

        alwaysLog("\(enabled)")

        if let mediaElement = activeMediaElement().get() {
            mediaElement.mediaSessionCaptionsEnabledChanged()
        }
    }

    /// Sends the toggle captions action when the active media element is in a presentation mode and the captions are off.
    @cxx
    @implementation
    public func presentationModeChanged() {
        guard let mediaElement = activeMediaElement().get() else {
            return
        }

        // MediaPlayerEnums::VideoFullscreenMode is a uint32_t, and VideoFullscreenModeNone is zero.
        let fullscreenMode = mediaElement.fullscreenMode()
        if fullscreenMode == 0 {
            return
        }

        if captionDisplayMode() == .AlwaysOn && !m_captionsEnabled {
            alwaysLog("newMode: \(fullscreenMode), sending toggle action")
            callActionHandler(action: .Togglecaptions, triggerGestureIndicator: .No)
        } else if captionDisplayMode() == .ForcedOnly && !m_captionsEnabled {
            alwaysLog("newMode: \(fullscreenMode), sending toggle action")
            callActionHandler(action: .Togglecaptions, triggerGestureIndicator: .No)
        }
    }

    /// Replaces the metadata, detaching the old one from this session and attaching the new one.
    @cxx
    @implementation
    public func setMetadata(_ metadata: WebCore.RefPtrMediaMetadata) {
        alwaysLog("")
        if let current = m_metadata.get() {
            current.resetMediaSession()
        }
        m_metadata = metadata
        if let current = m_metadata.get() {
            current.setMediaSession(self)
        }
        notifyMetadataObservers(m_metadata)
    }

    /// Records the position state, or clears it, and notifies the observers; a state that is not valid is a type error.
    @cxx
    @implementation
    public func setPositionState(_ state: WebCore.OptionalMediaPositionState) -> WebCore.MediaSessionExceptionOrVoid {
        guard let positionState = state.value else {
            alwaysLog("{ }")
            m_positionState = nil
            notifyPositionStateObservers()
            return .init()
        }

        alwaysLog("\(positionState.toJSONString())")

        if !(positionState.duration >= 0
            && positionState.position >= 0
            && positionState.position <= positionState.duration
            && positionState.playbackRate.isFinite
            && positionState.playbackRate != 0)
        {
            return .init(consuming: WebCore.Exception(.TypeError, WTF.String()))
        }

        m_positionState = .init(positionState)
        m_lastReportedPosition = .init(positionState.position)
        m_timeAtLastPositionUpdate = WTF.MonotonicTime.now()
        notifyPositionStateObservers()

        return .init()
    }

    /// Replaces the caption tracks and tells the active media element.
    @cxx
    @implementation
    public func setCaptionTracks(_ tracks: WebCore.MediaSessionCaptionTrackVector) {
        alwaysLog("count: \(tracks.size())")
        m_captionTracks = tracks
        if let mediaElement = activeMediaElement().get() {
            mediaElement.mediaSessionCaptionTracksChanged()
        }
    }
}

#endif
