// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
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

#if WTF_PLATFORM_IOS_FAMILY || (WTF_PLATFORM_MAC && ENABLE_VIDEO_PRESENTATION_MODE)

import WebKit_Internal

extension WebKit.PlaybackSessionManager {
    @inline(always)
    private func ipcIdentifier(_ contextId: WebCore.MediaPlayerClientIdentifier) -> IPCTypes.MediaPlayerClientIdentifier {
        IPCTypes.MediaPlayerClientIdentifier(generated: contextId.toUInt64())
    }

    @cxx
    @implementation
    func contextIdForMediaElement(_ mediaElement: WebCore.HTMLMediaElement) -> WebCore.HTMLMediaElementIdentifier {
        let contextId = mediaElement.mediaPlayerClientIdentifier()
        ensureModel(contextId).get().setMediaElement(mediaElement)
        return contextId
    }

    @cxx
    @implementation
    func durationChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ duration: Double) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.durationChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            duration: duration
        )
    }

    @cxx
    @implementation
    func bufferedTimeChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ bufferedTime: Double) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.bufferedTimeChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            bufferedTime: bufferedTime
        )
    }

    @cxx
    @implementation
    func playbackStartedTimeChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ playbackStartedTime: Double) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.playbackStartedTimeChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            playbackStartedTime: playbackStartedTime
        )
    }

    @cxx
    @implementation
    func canPlayFastReverseChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ value: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.canPlayFastReverseChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            value: value
        )
    }

    @cxx
    @implementation
    func audioMediaSelectionIndexChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ selectedIndex: UInt64) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.audioMediaSelectionIndexChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            selectedIndex: selectedIndex
        )
    }

    @cxx
    @implementation
    func legibleMediaSelectionIndexChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ selectedIndex: UInt64) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.legibleMediaSelectionIndexChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            selectedIndex: selectedIndex
        )
    }

    @cxx
    @implementation
    func wirelessVideoPlaybackDisabledChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ disabled: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.wirelessVideoPlaybackDisabledChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            disabled: disabled
        )
    }

    @cxx
    @implementation
    func mutedChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ muted: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.mutedChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            muted: muted
        )
    }

    @cxx
    @implementation
    func volumeChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ volume: Double) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.volumeChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            volume: volume
        )
    }

    @cxx
    @implementation
    func isPictureInPictureSupportedChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ supported: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.pictureInPictureSupportedChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            pictureInPictureSupported: supported
        )
    }

    @cxx
    @implementation
    func isInWindowFullscreenActiveChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ inWindow: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        PlaybackSessionManagerProxyMessages.isInWindowFullscreenActiveChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            isInWindow: inWindow
        )
    }

    @cxx
    @implementation
    func externalPlaybackChanged(
        _ contextId: WebCore.MediaPlayerClientIdentifier,
        _ enabled: Bool,
        _ targetType: WebCore.PlaybackSessionModelExternalPlaybackTargetType,
        _ localizedDeviceName: WTF.String,
        _ localizedRouteName: WTF.String
    ) {
        guard let connection = proxyConnection() else {
            return
        }
        guard let targetType = IPCTypes.PlaybackSessionModelExternalPlaybackTargetType(rawValue: targetType.rawValue) else {
            assertionFailure()
            return
        }
        PlaybackSessionManagerProxyMessages.externalPlaybackPropertiesChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            enabled: enabled,
            targetType: targetType,
            localizedDeviceName: IPCCoding.WTFString.swiftString(localizedDeviceName),
            localizedRouteName: IPCCoding.WTFString.swiftString(localizedRouteName)
        )
    }
}

#endif
