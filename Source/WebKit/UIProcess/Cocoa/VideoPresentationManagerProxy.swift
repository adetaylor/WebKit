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

#if ENABLE_VIDEO_PRESENTATION_MODE

internal import WebCore_Private
internal import WebKit_Internal

extension WebKit.VideoPresentationManagerProxy {
    private func webProcessTarget(
        _ contextId: WebKit.PlaybackSessionContextIdentifier
    ) -> (connection: IPC.Connection, destinationID: UInt64, contextId: IPCTypes.MediaPlayerClientIdentifier)? {
        sharedWebProcessTarget(
            contextId,
            connectionToWebProcess: { self.connectionToWebProcess($0, &$1) },
            elementIdentifier: WebKit.VideoPresentationManagerProxy.elementIdentifier
        )
    }

    // MARK: Messages from the model context to VideoPresentationManager

    @cxx
    @implementation
    func setRequiresTextTrackRepresentation(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ requiresTextTrackRepresentation: Bool
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.setRequiresTextTrackRepresentation(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            requiresTextTrackRepresentation: requiresTextTrackRepresentation
        )
    }

    @cxx
    @implementation
    func setTextTrackRepresentationBounds(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ bounds: WebCore.IntRect
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.setTextTrackRepresentationBounds(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            bounds: IPCTypes.IntRect(
                location: .init(x: bounds.x(), y: bounds.y()),
                size: .init(width: bounds.width(), height: bounds.height())
            )
        )
    }

    @cxx
    @implementation
    func requestFullscreenMode(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ mode: WebCore.HTMLMediaElementEnums.VideoFullscreenMode,
        _ finishedWithMedia: Bool
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.requestFullscreenMode(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            videoFullscreenMode: mode,
            finishedWithMedia: finishedWithMedia
        )
    }

    @cxx
    @implementation
    func requestUpdateInlineRect(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.requestUpdateInlineRect(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func requestVideoContentLayer(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.requestVideoContentLayer(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func returnVideoContentLayer(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.returnVideoContentLayer(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func willExitFullscreen(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.willExitFullscreen(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    @cxx
    @implementation
    func failedToEnterFullscreen(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.failedToEnterFullscreen(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId
        )
    }

    // FIXME: gravity should be sent as an enum instead of an unsigned.
    @cxx
    @implementation
    func setVideoLayerGravity(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ gravity: WebCore.MediaPlayerEnums.VideoGravity
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.setVideoLayerGravityEnum(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            gravity: UInt32(gravity.rawValue)
        )
    }

    @cxx
    @implementation
    func setVideoFullscreenFrame(_ contextId: WebKit.PlaybackSessionContextIdentifier, _ frame: WebCore.FloatRect) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.setVideoFullscreenFrame(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            frame: IPCTypes.FloatRect(
                location: .init(x: frame.x(), y: frame.y()),
                size: .init(width: frame.width(), height: frame.height())
            )
        )
    }

    @cxx
    @implementation
    func fullscreenModeChanged(
        _ contextId: WebKit.PlaybackSessionContextIdentifier,
        _ mode: WebCore.HTMLMediaElementEnums.VideoFullscreenMode
    ) {
        guard let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.fullscreenModeChanged(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            videoFullscreenMode: mode
        )
    }

    @cxx
    @implementation
    func fullscreenMayReturnToInline(_ contextId: WebKit.PlaybackSessionContextIdentifier) {
        guard let page = m_page.get(), let target = webProcessTarget(contextId) else {
            return
        }
        VideoPresentationManagerMessages.fullscreenMayReturnToInline(
            on: target.connection,
            to: target.destinationID,
            contextId: target.contextId,
            isPageVisible: page.isViewVisible()
        )
    }
}

#endif
