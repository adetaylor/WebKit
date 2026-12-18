// Copyright (C) 2021 Apple Inc. All rights reserved.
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

extension WebCore.DummyModelPlayer {
    @cxx
    @implementation
    public override func load(_ nodeID: WebCore.NodeIdentifier, _ model: WebCore.Model, _ size: WebCore.LayoutSize, _ unused: Bool) {
        if let client = m_client.get() {
            let url = urlOfModel(model)
            client.didFailLoading(
                self,
                nodeID,
                WebCore.ResourceError(
                    WTF.String(WebCore.errorDomainWebKitInternal),
                    0,
                    url,
                    WTF.String("Trying to load model via DummyModelPlayer"),
                    .General,
                    .No
                )
            )
        }
    }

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
    public override func getCamera(_ handler: WebCore.ModelPlayerCameraHandler) {
    }

    @cxx
    @implementation
    public override func setCamera(_ camera: WebCore.HTMLModelElementCamera, _ handler: WebCore.ModelPlayerBoolHandler) {
    }

    @cxx
    @implementation
    public override func isPlayingAnimation(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalBoolHandler) {
    }

    @cxx
    @implementation
    public override func setAnimationIsPlaying(
        _ nodeID: WebCore.NodeIdentifier,
        _ isPlaying: Bool,
        _ handler: WebCore.ModelPlayerBoolHandler
    ) {
    }

    @cxx
    @implementation
    public override func isLoopingAnimation(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalBoolHandler) {
    }

    @cxx
    @implementation
    public override func setIsLoopingAnimation(
        _ nodeID: WebCore.NodeIdentifier,
        _ isLooping: Bool,
        _ handler: WebCore.ModelPlayerBoolHandler
    ) {
    }

    @cxx
    @implementation
    public override func animationDuration(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalSecondsHandler) {
    }

    @cxx
    @implementation
    public override func animationCurrentTime(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalSecondsHandler) {
    }

    @cxx
    @implementation
    public override func setAnimationCurrentTime(
        _ nodeID: WebCore.NodeIdentifier,
        _ time: WTF.Seconds,
        _ handler: WebCore.ModelPlayerBoolHandler
    ) {
    }

    #if ENABLE_MODEL_ELEMENT_ACCESSIBILITY
    @cxx
    @implementation
    public override func accessibilityChildren() -> WebCore.ModelPlayerAccessibilityChildren {
        .init()
    }
    #endif
}

extension WebCore.DummyModelPlayerProvider {
    @cxx
    @implementation
    public override func deleteModelPlayer(_ player: WebCore.ModelPlayer) {
    }
}
