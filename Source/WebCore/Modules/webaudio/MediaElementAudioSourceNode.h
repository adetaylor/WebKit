/*
 * Copyright (C) 2011 Google Inc. All rights reserved.
 * Copyright (C) 2020 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1.  Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
 * ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(WEB_AUDIO) && ENABLE(VIDEO)

#include "AudioDSPBoundaryTypes.h"
#include "AudioNode.h"
#include "AudioSourceProviderClient.h"
#include "MediaElementSourceIO.h"
#include "MultiChannelResampler.h"
#include <memory>
#include <wtf/Lock.h>

namespace WebCore {

class AudioContext;
class HTMLMediaElement;
class MediaElementAudioSourceKernel;
struct MediaElementAudioSourceOptions;

class MediaElementAudioSourceNode final : public AudioNode, public AudioSourceProviderClient {
    WTF_MAKE_TZONE_ALLOCATED(MediaElementAudioSourceNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(MediaElementAudioSourceNode);
public:
    static ExceptionOr<Ref<MediaElementAudioSourceNode>> create(BaseAudioContext&, MediaElementAudioSourceOptions&&);

    virtual ~MediaElementAudioSourceNode();

    USING_CAN_MAKE_WEAKPTR(AudioNode);

    HTMLMediaElement& mediaElement() LIFETIME_BOUND { return m_mediaElement; }

    // AudioNode
    SWIFT_UNSAFE void process(size_t framesToProcess) final;
    
    // AudioSourceProviderClient
    SWIFT_UNSAFE void setFormat(size_t numberOfChannels, float sampleRate) final;
    SWIFT_UNSAFE void ref() const final { AudioNode::ref(); }
    SWIFT_UNSAFE void deref() const final { AudioNode::deref(); }

    // HTMLMediaElement holds it while its media engine changes; process() outputs silence meanwhile.
    Lock& processLock() LIFETIME_BOUND WTF_RETURNS_LOCK(m_engineLock) { return m_engineLock; }

private:
    friend class MediaElementSourceIO;

    MediaElementAudioSourceNode(BaseAudioContext&, Ref<HTMLMediaElement>&&);
    void provideInput(AudioBus&, size_t framesToProcess);

    double tailTime() const override { return 0; }
    double latencyTime() const override { return 0; }
    bool requiresTailProcessing() const final { return false; }

    // As an audio source, we will never propagate silence.
    bool propagatesSilence() const override { return false; }

    bool wouldTaintOrigin();

    const Ref<HTMLMediaElement> m_mediaElement;
    const Ref<MediaElementSourceIO> m_io;
    const std::unique_ptr<AudioDSPSwiftState<MediaElementAudioSourceKernel>> m_swift;
    Lock m_engineLock;

    // Under the Swift state's Mutex, through m_io.
    // FIXME: Clang's thread-safety analysis cannot see a Swift Mutex, so this has no WTF_GUARDED_BY_LOCK.
    std::unique_ptr<MultiChannelResampler> m_multiChannelResampler;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_AUDIONODE(MediaElementAudioSourceNode, NodeTypeMediaElementAudioSource);

#endif // ENABLE(WEB_AUDIO) && ENABLE(VIDEO)
