/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
 * Copyright (C) 2025 Samuel Weinig <sam@webkit.org>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include "ModelPlayer.h"
#include "ModelPlayerClient.h"
#include "ModelPlayerIdentifier.h"
#include <wtf/Forward.h>
#include <wtf/Platform.h>
#include <wtf/WeakPtr.h>

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebCore/DummyModelPlayer.swift") WEBCORE_EXPORT DummyModelPlayer final : public ModelPlayer {
public:
    NODELETE static Ref<DummyModelPlayer> create(ModelPlayerClient&);
    virtual ~DummyModelPlayer();

private:
    DummyModelPlayer(ModelPlayerClient&);

    // ModelPlayer overrides.
    ModelPlayerIdentifier identifier() const final { return m_id; }
    void load(NodeIdentifier, Model&, LayoutSize, bool) override;
    // FIXME: (rdar://193738426) Move this to Swift when a lifetimebound accessor on a foreign reference type imports as a safe read.
    URL urlOfModel(const Model&) const;
    // FIXME: (rdar://192229333) Move configureGraphicsLayer to Swift when an @implementation can take an rvalue reference.
    NODELETE void configureGraphicsLayer(GraphicsLayer&, ModelPlayerGraphicsLayerConfiguration&&) override;
    NODELETE void sizeDidChange(LayoutSize) override;
    NODELETE void enterFullscreen() override;
    NODELETE void getCamera(ModelPlayerCameraHandler) override;
    NODELETE void setCamera(WebCore::HTMLModelElementCamera, ModelPlayerBoolHandler) override;
    NODELETE void isPlayingAnimation(NodeIdentifier, ModelPlayerOptionalBoolHandler) override;
    NODELETE void setAnimationIsPlaying(NodeIdentifier, bool, ModelPlayerBoolHandler) override;
    NODELETE void isLoopingAnimation(NodeIdentifier, ModelPlayerOptionalBoolHandler) override;
    NODELETE void setIsLoopingAnimation(NodeIdentifier, bool, ModelPlayerBoolHandler) override;
    NODELETE void animationDuration(NodeIdentifier, ModelPlayerOptionalSecondsHandler) override;
    NODELETE void animationCurrentTime(NodeIdentifier, ModelPlayerOptionalSecondsHandler) override;
    NODELETE void setAnimationCurrentTime(NodeIdentifier, Seconds, ModelPlayerBoolHandler) override;
#if ENABLE(MODEL_ELEMENT_ACCESSIBILITY)
    ModelPlayerAccessibilityChildren accessibilityChildren() override;
#endif

    WeakPtr<ModelPlayerClient> m_client;
    ModelPlayerIdentifier m_id;
};

}
