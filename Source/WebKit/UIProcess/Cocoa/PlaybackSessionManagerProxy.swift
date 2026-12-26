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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if WTF_PLATFORM_IOS_FAMILY || (WTF_PLATFORM_MAC && ENABLE_VIDEO_PRESENTATION_MODE)

internal import WebCore_Private
internal import WebKit_Internal

// FIXME: Remove this when PlaybackSessionManagerProxy and VideoPresentationManagerProxy share one C++ base that declares connectionToWebProcess and elementIdentifier.
func sharedWebProcessTarget(
    _ contextId: WebKit.PlaybackSessionContextIdentifier,
    connectionToWebProcess: (WebKit.PlaybackSessionContextIdentifier, inout UInt64) -> IPC.Connection?,
    elementIdentifier: (WebKit.PlaybackSessionContextIdentifier) -> UInt64
) -> (connection: IPC.Connection, destinationID: UInt64, contextId: IPCTypes.MediaPlayerClientIdentifier)? {
    var destinationID: UInt64 = 0
    guard let connection = connectionToWebProcess(contextId, &destinationID) else {
        return nil
    }
    return (connection, destinationID, IPCTypes.MediaPlayerClientIdentifier(generated: elementIdentifier(contextId)))
}

extension WebKit.PlaybackSessionManagerProxy {
    private func webProcessTarget(
        _ contextId: WebKit.PlaybackSessionContextIdentifier
    ) -> (connection: IPC.Connection, destinationID: UInt64, contextId: IPCTypes.MediaPlayerClientIdentifier)? {
        sharedWebProcessTarget(
            contextId,
            connectionToWebProcess: { self.connectionToWebProcess($0, &$1) },
            elementIdentifier: WebKit.PlaybackSessionManagerProxy.elementIdentifier
        )
    }

    // MARK: Messages to PlaybackSessionManager

    @cxx
    @implementation
    func play(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.play(on: target.connection, to: target.destinationID, contextId: target.contextId)
    }

    @cxx
    @implementation
    func pause(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.pause(on: target.connection, to: target.destinationID, contextId: target.contextId)
    }

    @cxx
    @implementation
    func togglePlayState(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.togglePlayState(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func beginScrubbing(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.beginScrubbing(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func endScrubbing(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.endScrubbing(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func seekToTime(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ time: Double,
        _ toleranceBefore: Double,
        _ toleranceAfter: Double
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.seekToTime(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            time: time,
            toleranceBefore: toleranceBefore,
            toleranceAfter: toleranceAfter
        )
    }

    @cxx
    @implementation
    func fastSeek(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ time: Double) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.fastSeek(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            time: time
        )
    }

    @cxx
    @implementation
    func beginScanningForward(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.beginScanningForward(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func beginScanningBackward(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.beginScanningBackward(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func endScanning(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.endScanning(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func setDefaultPlaybackRate(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ defaultPlaybackRate: Double) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setDefaultPlaybackRate(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            defaultPlaybackRate: Float(defaultPlaybackRate)
        )
    }

    @cxx
    @implementation
    func setPlaybackRate(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ playbackRate: Double) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setPlaybackRate(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            playbackRate: Float(playbackRate)
        )
    }

    @cxx
    @implementation
    func selectAudioMediaOption(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ index: UInt64) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.selectAudioMediaOption(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            index: index
        )
    }

    @cxx
    @implementation
    func selectLegibleMediaOption(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ index: UInt64) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.selectLegibleMediaOption(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            index: index
        )
    }

    @cxx
    @implementation
    func togglePictureInPicture(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.togglePictureInPicture(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func enterFullscreen(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.enterFullscreen(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func setPlayerIdentifierForVideoElement(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setPlayerIdentifierForVideoElement(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func exitFullscreen(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.exitFullscreen(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func enterInWindow(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.enterInWindow(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func exitInWindow(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.exitInWindow(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func toggleMuted(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.toggleMuted(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func setMuted(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ muted: Bool) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setMuted(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            muted: muted
        )
    }

    @cxx
    @implementation
    func setVolume(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ volume: Double) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setVolume(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            volume: volume
        )
    }

    @cxx
    @implementation
    func setPlayingOnSecondScreen(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ value: Bool) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        PlaybackSessionManagerMessages.setPlayingOnSecondScreen(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            value: value
        )
    }

    @cxx
    @implementation
    func sendRemoteCommand(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ command: WebCore.PlatformMediaSessionRemoteControlCommandType,
        _ argument: WebCore.PlatformMediaSessionRemoteCommandArgument
    ) {
        guard let target = webProcessTarget(contextId),
            let type = IPCTypes.PlatformMediaSessionRemoteControlCommandType(rawValue: UInt8(command.rawValue))
        else {
            return
        }
        PlaybackSessionManagerMessages.sendRemoteCommand(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            type: type,
            argument: IPCTypes.PlatformMediaSessionRemoteCommandArgument(
                time: Optional(fromCxx: argument.time),
                fastSeek: Optional(fromCxx: argument.fastSeek)
            )
        )
    }

    @cxx
    @implementation
    func setSoundStageSize(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ size: WebCore.AudioSessionSoundStageSize
    ) {
        guard let target = webProcessTarget(contextId),
            let ipcSize = IPCTypes.AudioSessionSoundStageSize(rawValue: UInt8(size.rawValue))
        else {
            return
        }
        PlaybackSessionManagerMessages.setSoundStageSize(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            size: ipcSize
        )
    }
}

#endif
