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

#if ENABLE_VIDEO_PRESENTATION_MODE

import WebKit_Internal

extension WebKit.VideoPresentationManager {
    @inline(always)
    private func ipcIdentifier(_ contextId: WebCore.MediaPlayerClientIdentifier) -> IPCTypes.MediaPlayerClientIdentifier {
        IPCTypes.MediaPlayerClientIdentifier(generated: contextId.toUInt64())
    }

    @cxx
    @implementation
    func hasVideoChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ hasVideo: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        VideoPresentationManagerProxyMessages.setHasVideo(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            hasVideo: hasVideo
        )
    }

    @cxx
    @implementation
    func documentVisibilityChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ isDocumentVisibile: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        VideoPresentationManagerProxyMessages.setDocumentVisibility(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            isDocumentVisible: isDocumentVisibile
        )
    }

    @cxx
    @implementation
    func isChildOfElementFullscreenChanged(
        _ contextId: WebCore.MediaPlayerClientIdentifier,
        _ isChildOfElementFullscreen: Bool
    ) {
        guard let connection = proxyConnection() else {
            return
        }
        VideoPresentationManagerProxyMessages.setIsChildOfElementFullscreen(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            isChildOfElementFullscreen: isChildOfElementFullscreen
        )
    }

    @cxx
    @implementation
    func audioSessionCategoryChanged(
        _ contextId: WebCore.MediaPlayerClientIdentifier,
        _ category: WebCore.AudioSessionCategory,
        _ mode: WebCore.AudioSessionMode,
        _ policy: WebCore.RouteSharingPolicy
    ) {
        guard let connection = proxyConnection(),
            let category = IPCTypes.AudioSessionCategory(rawValue: category.rawValue),
            let mode = IPCTypes.AudioSessionMode(rawValue: mode.rawValue),
            let policy = IPCTypes.RouteSharingPolicy(rawValue: policy.rawValue)
        else {
            return
        }
        VideoPresentationManagerProxyMessages.audioSessionCategoryChanged(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            category: category,
            mode: mode,
            policy: policy
        )
    }

    @cxx
    @implementation
    func hasObjectViewBoxChanged(_ contextId: WebCore.MediaPlayerClientIdentifier, _ hasObjectViewBox: Bool) {
        guard let connection = proxyConnection() else {
            return
        }
        VideoPresentationManagerProxyMessages.setHasObjectViewBox(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            hasObjectViewBox: hasObjectViewBox
        )
    }

    @cxx
    @implementation
    func hasBeenInteractedWith(_ contextId: WebCore.MediaPlayerClientIdentifier) {
        guard let connection = proxyConnection() else {
            return
        }
        VideoPresentationManagerProxyMessages.hasBeenInteractedWith(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId)
        )
    }

    @cxx
    @implementation
    func requestFullscreenMode(
        _ contextId: WebCore.MediaPlayerClientIdentifier,
        _ mode: WebCore.HTMLMediaElementEnums.VideoFullscreenMode,
        _ finishedWithMedia: Bool
    ) {
        let model = ensureModel(contextId)
        withExtendedLifetime(model) {
            model.get().requestFullscreenMode(mode, finishedWithMedia)
        }
    }

    @cxx
    @implementation
    func setTextTrackRepresentationContentScaleForVideoElement(_ videoElement: WebCore.HTMLVideoElement, _ scale: Float) {
        guard let connection = proxyConnection(),
            let contextId = Optional(fromCxx: m_videoElements.get(videoElement))
        else {
            return
        }
        VideoPresentationManagerProxyMessages.textTrackRepresentationSetContentsScale(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            scale: scale
        )
    }

    @cxx
    @implementation
    func setTextTrackRepresentationIsHiddenForVideoElement(_ videoElement: WebCore.HTMLVideoElement, _ hidden: Bool) {
        guard let connection = proxyConnection(),
            let contextId = Optional(fromCxx: m_videoElements.get(videoElement))
        else {
            return
        }
        VideoPresentationManagerProxyMessages.textTrackRepresentationSetHidden(
            on: connection,
            to: proxyDestinationID(),
            identifier: ipcIdentifier(contextId),
            hidden: hidden
        )
    }

    @cxx
    @implementation
    func setPlayerIdentifierForVideoElement(_ videoElement: WebCore.HTMLVideoElement) {
        guard let player = videoElement.player() else {
            return
        }

        let identifier = player.identifier()
        guard Optional(fromCxx: identifier) != nil else {
            return
        }

        let contextId = m_playbackSessionManager.get().contextIdForMediaElement(videoElement)
        setPlayerIdentifier(contextId, identifier)
    }

    @cxx
    @implementation
    func swapFullscreenModes(_ firstElement: WebCore.HTMLVideoElement, _ secondElement: WebCore.HTMLVideoElement) {
        let firstContextId = m_playbackSessionManager.get().contextIdForMediaElement(firstElement)
        let secondContextId = m_playbackSessionManager.get().contextIdForMediaElement(secondElement)

        let firstFullscreenMode = firstElement.fullscreenMode()
        let secondFullscreenMode = secondElement.fullscreenMode()

        firstElement.setFullscreenMode(secondFullscreenMode)
        secondElement.setFullscreenMode(firstFullscreenMode)

        // Do not allow our client context count to get out of sync; this will cause
        // the interfaces to be torn down prematurely. Also, notify the media elements
        // that they either entered or exited fullscreen mode.
        let standard = UInt32(WebCore.MediaPlayerEnums.VideoFullscreenModeStandard)
        swapFullscreenModeChanged(
            firstElement,
            firstContextId,
            wasInFullscreen: firstFullscreenMode & standard != 0,
            isInFullscreen: firstElement.fullscreenMode() & standard != 0
        )
        swapFullscreenModeChanged(
            secondElement,
            secondContextId,
            wasInFullscreen: secondFullscreenMode & standard != 0,
            isInFullscreen: secondElement.fullscreenMode() & standard != 0
        )
    }

    private func swapFullscreenModeChanged(
        _ element: WebCore.HTMLVideoElement,
        _ contextId: WebCore.MediaPlayerClientIdentifier,
        wasInFullscreen: Bool,
        isInFullscreen: Bool
    ) {
        if isInFullscreen == wasInFullscreen {
            return
        }

        if isInFullscreen {
            element.didEnterFullscreenOrPictureInPicture(WebCore.FloatSize())
            addClientForContext(contextId)
        } else {
            element.didExitFullscreenOrPictureInPicture()
            removeClientForContext(contextId)
        }
    }
}

#endif
