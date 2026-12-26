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

#if ENABLE_MEDIA_SESSION_COORDINATOR

internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Logging
internal import WebCore_Private.Core.MediaSession
internal import WebCore_Private.Core.MediaSessionCoordinator
internal import WebCore_Private.Core.MediaSessionCoordinatorPrivate
internal import wtf
internal import wtf.Core.text.WTFString

extension WebCore.MediaSessionCoordinator {
    private static let commandTimeTolerance = 0.05

    /// Logs at the always level, as ALWAYS_LOG(LOGIDENTIFIER, ...) does.
    private func alwaysLog(_ message: @autoclosure () -> WTF.LogMessage, function: Swift.String = #function) {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(
            logger: self.logger(),
            channel: WebCore.LogChannel.Media(),
            className: Self.logClassName(),
            identifier: logIdentifier()
        )
        .always(message(), function: function)
        #endif
    }

    /// The name convertEnumerationToString gives the state in the IDL.
    private func stateName(_ state: WebCore.MediaSessionCoordinatorState) -> Swift.String {
        switch state {
        case .Waiting:
            return "waiting"
        case .Joined:
            return "joined"
        case .Closed:
            return "closed"
        @unknown default:
            return ""
        }
    }

    /// Whether a state change listener and a session are both present.
    @cxx
    @implementation
    public func shouldFireEvents() -> Swift.Bool {
        m_hasCoordinatorsStateChangeEventListener && Swift.Bool(fromCxx: m_session)
    }

    /// Whether the session's current position is within 50 milliseconds of the time.
    @cxx
    @implementation
    public func currentPositionApproximatelyEqualTo(_ time: Swift.Double) -> Swift.Bool {
        guard let session = m_session.get() else {
            return false
        }

        let currentPosition = session.currentPositionOrNaN()
        if currentPosition.isNaN {
            return false
        }

        return Swift.abs(currentPosition - time) <= Self.commandTimeTolerance
    }

    /// Closes the coordinator when it is joined, and fails when it is not.
    @cxx
    @implementation
    public func leave() -> WebCore.MediaSessionCoordinatorExceptionOrVoid {
        alwaysLog("")
        if m_state != .Joined {
            return .init(
                consuming: WebCore.Exception(.InvalidStateError, WTF.String("Unable to leave when state is \(stateName(m_state))"))
            )
        }

        close()

        return .init()
    }

    /// Moves to the closed state, and leaves the private coordinator.
    @cxx
    @implementation
    public func close() {
        alwaysLog("")
        coordinatorStateChanged(.Closed)
        let retainedCoordinator = m_privateCoordinator
        guard let privateCoordinator = retainedCoordinator.get() else {
            return
        }

        Swift.withExtendedLifetime(retainedCoordinator) {
            privateCoordinator.leave()
        }
        m_privateCoordinator = .init()
    }

    /// Tells the private coordinator the playback state, when joined.
    @cxx
    @implementation
    public func playbackStateChanged(_ playbackState: WebCore.MediaSessionPlaybackState) {
        alwaysLog("\(m_state), \(WebCore.convertEnumerationToString(playbackState))")

        if m_state != .Joined {
            return
        }

        let retainedCoordinator = m_privateCoordinator
        guard let privateCoordinator = retainedCoordinator.get() else {
            return
        }

        Swift.withExtendedLifetime(retainedCoordinator) {
            privateCoordinator.playbackStateChanged(playbackState)
        }
    }

    /// Tells the private coordinator the ready state, when joined.
    @cxx
    @implementation
    public func readyStateChanged(_ readyState: WebCore.MediaSessionReadyState) {
        alwaysLog("\(m_state), \(readyState)")

        if m_state != .Joined {
            return
        }

        let retainedCoordinator = m_privateCoordinator
        guard let privateCoordinator = retainedCoordinator.get() else {
            return
        }

        Swift.withExtendedLifetime(retainedCoordinator) {
            privateCoordinator.readyStateChanged(readyState)
        }
    }

    /// Calls the session's action handler as C++ does with the default gesture indicator.
    private func callActionHandler(_ session: WebCore.MediaSession, _ details: WebCore.MediaSessionActionDetails) {
        _ = session.callActionHandler(details, .Yes)
    }

    /// Seeks the session to the time, unless it is paused there already, and tells the handler whether it could.
    @cxx
    @implementation
    public func seekSessionToTime(_ time: Swift.Double, _ callback: WebCore.MediaSessionCoordinatorBoolHandlerArgument) {
        alwaysLog("\(m_state), \(time)")

        var handler = callback.take()
        if m_state != .Joined {
            handler(false)
            return
        }

        guard let session = m_session.get() else {
            handler(false)
            return
        }

        let isPaused = session.playbackState() == .Paused

        if isPaused && currentPositionApproximatelyEqualTo(time) {
            handler(true)
            return
        }

        if !isPaused {
            var pause = WebCore.MediaSessionActionDetails()
            pause.action = .Pause
            callActionHandler(session, pause)
        }

        var seek = WebCore.MediaSessionActionDetails()
        seek.action = .Seekto
        seek.seekTime = .init(time)
        callActionHandler(session, seek)
        handler(true)
    }

    /// Plays the session, seeking first when the time differs, and remembers the command for the player.
    @cxx
    @implementation
    public func playSession(
        _ atTime: WebCore.MediaSessionCoordinatorOptionalDouble,
        _ hostTime: WebCore.MediaSessionCoordinatorOptionalMonotonicTime,
        _ callback: WebCore.MediaSessionCoordinatorBoolHandlerArgument
    ) {
        let now = WTF.MonotonicTime.now().secondsSinceEpoch().value()
        let hostSeconds = hostTime.value?.secondsSinceEpoch().value() ?? Swift.Double.nan
        alwaysLog("\(m_state) time: \(atTime.value ?? -1) hostTime: \(hostSeconds) delta: \(hostSeconds - now)")

        var handler = callback.take()
        if m_state != .Joined {
            handler(false)
            return
        }

        guard let session = m_session.get() else {
            handler(false)
            return
        }

        if let time = atTime.value, !currentPositionApproximatelyEqualTo(time) {
            var seek = WebCore.MediaSessionActionDetails()
            seek.action = .Seekto
            seek.seekTime = .init(time)
            callActionHandler(session, seek)
        }

        m_currentPlaySessionCommand = .init(WebCore.MediaSessionCoordinator.PlaySessionCommand(atTime: atTime, hostTime: hostTime))
        var play = WebCore.MediaSessionActionDetails()
        play.action = .Play
        callActionHandler(session, play)
        handler(true)
    }

    /// Pauses the session, and tells the handler whether it could.
    @cxx
    @implementation
    public func pauseSession(_ callback: WebCore.MediaSessionCoordinatorBoolHandlerArgument) {
        alwaysLog("\(m_state)")

        var handler = callback.take()
        if m_state != .Joined {
            handler(false)
            return
        }

        guard let session = m_session.get() else {
            handler(false)
            return
        }

        var pause = WebCore.MediaSessionActionDetails()
        pause.action = .Pause
        callActionHandler(session, pause)
        handler(true)
    }

    /// Sets the session's track, and tells the handler whether it could.
    @cxx
    @implementation
    public func setSessionTrack(_ track: WTF.String, _ callback: WebCore.MediaSessionCoordinatorBoolHandlerArgument) {
        alwaysLog("\(m_state), \(track)")

        var handler = callback.take()
        if m_state != .Joined {
            handler(false)
            return
        }

        guard let session = m_session.get() else {
            handler(false)
            return
        }

        var setTrack = WebCore.MediaSessionActionDetails()
        setTrack.action = .Settrack
        setTrack.trackIdentifier = track
        callActionHandler(session, setTrack)
        handler(true)
    }
}

#endif
