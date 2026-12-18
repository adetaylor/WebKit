// Copyright (C) 2025 Apple Inc. All rights reserved.
// Copyright (C) 2025 Samuel Weinig <sam@webkit.org>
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

internal import WebCore_Private

extension WebCore.PlaceholderModelPlayer {
    @cxx
    @implementation
    public override func currentAnimationState(_ nodeID: WebCore.NodeIdentifier) -> WebCore.ModelPlayerOptionalAnimationState {
        guard let lastPausedState = Optional(fromCxx: m_lastPausedStateIfSuspended), !lastPausedState else {
            return .init(m_animationState)
        }

        var unsuspendedAnimationState = m_animationState
        unsuspendedAnimationState.setCurrentTime(unsuspendedAnimationState.currentTime(), WTF.MonotonicTime.now())
        unsuspendedAnimationState.setPaused(false)
        return .init(unsuspendedAnimationState)
    }

    @cxx
    @implementation
    public override func load(_ nodeID: WebCore.NodeIdentifier, _ model: WebCore.Model, _ size: WebCore.LayoutSize, _ unused: Bool) {
        preconditionFailure("PlaceholderModelPlayer cannot load a model")
    }

    // FIXME: Move to ENABLE_MODEL_ELEMENT_ANIMATIONS_CONTROL when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    @cxx
    @implementation
    public override func setAutoplay(_ nodeID: WebCore.NodeIdentifier, _ autoplay: Bool) {
        m_animationState.setAutoplay(autoplay)
    }

    @cxx
    @implementation
    public override func setLoop(_ nodeID: WebCore.NodeIdentifier, _ loop: Bool) {
        m_animationState.setLoop(loop)
    }

    @cxx
    @implementation
    public override func setPlaybackRate(
        _ nodeID: WebCore.NodeIdentifier,
        _ playbackRate: Double,
        _ handler: WebCore.ModelPlayerDoubleHandler
    ) {
        var completionHandler = handler.take()
        if Optional(fromCxx: m_animationState.effectivePlaybackRate()) == playbackRate {
            return completionHandler(playbackRate)
        }

        m_animationState.setCurrentTime(m_animationState.currentTime(), WTF.MonotonicTime.now())
        m_animationState.setPlaybackRate(playbackRate)
        completionHandler(Optional(fromCxx: m_animationState.effectivePlaybackRate()) ?? 1.0)
    }

    @cxx
    @implementation
    public override func duration(_ nodeID: WebCore.NodeIdentifier) -> Double {
        m_animationState.duration().seconds()
    }

    @cxx
    @implementation
    public override func paused(_ nodeID: WebCore.NodeIdentifier) -> Bool {
        m_animationState.paused()
    }

    @cxx
    @implementation
    public override func setPaused(_ nodeID: WebCore.NodeIdentifier, _ paused: Bool, _ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        if m_animationState.paused() != paused {
            m_animationState.setCurrentTime(m_animationState.currentTime(), WTF.MonotonicTime.now())
            m_animationState.setPaused(paused)
        }
        completionHandler(true)
    }

    @cxx
    @implementation
    public override func currentTime(_ nodeID: WebCore.NodeIdentifier) -> WTF.Seconds {
        m_animationState.currentTime()
    }

    @cxx
    @implementation
    public override func setCurrentTime(
        _ nodeID: WebCore.NodeIdentifier,
        _ currentTime: WTF.Seconds,
        _ handler: WebCore.ModelPlayerVoidHandler
    ) {
        if m_animationState.duration().seconds() != 0 {
            m_animationState.setCurrentTime(currentTime, WTF.MonotonicTime.now())
        }

        var completionHandler = handler.take()
        completionHandler()
    }
    #endif

    @cxx
    @implementation
    public override func sizeDidChange(_ size: WebCore.LayoutSize) {
    }

    @cxx
    @implementation
    public override func enterFullscreen() {
    }

    @cxx
    @implementation
    public override func isPlayingAnimation(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    #if ENABLE_MODEL_ELEMENT_ACCESSIBILITY
    @cxx
    @implementation
    public override func accessibilityChildren() -> WebCore.ModelPlayerAccessibilityChildren {
        .init()
    }
    #endif

    #if ENABLE_MODEL_ELEMENT_IMMERSIVE
    @cxx
    @implementation
    public override func ensureImmersivePresentation(_ handler: WebCore.ModelPlayerLayerHostingContextHandler) {
        assertionFailure("PlaceholderModelPlayer cannot provide a layer context identifier")
        var completionHandler = handler.take()
        completionHandler(.init())
    }
    #endif
}
