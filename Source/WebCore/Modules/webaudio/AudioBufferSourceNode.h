/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) 2020-2025 Apple Inc. All rights reserved.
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

#include "AudioBufferSourceOptions.h"
#include "AudioDSPBoundaryTypes.h"
#include "AudioScheduledSourceNode.h"
#include "BufferSourceIO.h"
#include <memory>

namespace WebCore {

class AudioBuffer;
class AudioBufferSourceKernel;
struct AudioBufferSourceOptions;

// AudioBufferSourceNode is an AudioNode representing an audio source from an in-memory audio asset represented by an AudioBuffer.
// It generally will be used for short sounds which require a high degree of scheduling flexibility (can playback in rhythmically perfect ways).

class SWIFT_PRIVATE_FILEID("WebCore/AudioBufferSourceState.swift") WEBCORE_EXPORT AudioBufferSourceNode final : public AudioScheduledSourceNode {
    WTF_MAKE_TZONE_ALLOCATED(AudioBufferSourceNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioBufferSourceNode);
public:
    static ExceptionOr<Ref<AudioBufferSourceNode>> create(BaseAudioContext&, AudioBufferSourceOptions&& = { });

    virtual ~AudioBufferSourceNode();

    // AudioNode
    void process(size_t framesToProcess) final;

    // setBufferForBindings() is called on the main thread. This is the buffer we use for playback.
    ExceptionOr<void> setBufferForBindings(RefPtr<AudioBuffer>&&);

    // The GC marker's view of the buffer, under the IO's GC lock.
    SWIFT_UNSAFE BufferSourceIO& bufferSourceIO() LIFETIME_BOUND { return m_io.get(); }

    // This function does not lock before accessing the buffer and should therefore only be called on the main thread.
    AudioBuffer* bufferForBindings() { RELEASE_ASSERT(isMainThread()); return m_io->bufferOnMainThread(); }

    // Play-state
    ExceptionOr<void> startLater(double when, double grainOffset, std::optional<double> grainDuration);

    // The main thread's copies of the loop state, which the Swift state holds under its process lock for the render.
    bool loopForBindings() const { ASSERT(isMainThread()); return m_isLooping; }
    void setLoopForBindings(bool);

    // Loop times in seconds.
    double loopStartForBindings() const { ASSERT(isMainThread()); return m_loopStart; }
    double loopEndForBindings() const { ASSERT(isMainThread()); return m_loopEnd; }
    void setLoopStartForBindings(double);
    void setLoopEndForBindings(double);

    AudioParam& detune() LIFETIME_BOUND { return m_detune.get(); }
    AudioParam& playbackRate() LIFETIME_BOUND { return m_playbackRate.get(); }

    // If we are no longer playing, propogate silence ahead to downstream nodes.
    bool propagatesSilence() const final;

private:
    friend class BufferSourceIO;

    AudioBufferSourceNode(BaseAudioContext&);

    double tailTime() const final { return 0; }
    double latencyTime() const final { return 0; }

    float noiseInjectionMultiplier() const final;

    const Ref<AudioParam> m_detune;
    const Ref<AudioParam> m_playbackRate;
    const Ref<BufferSourceIO> m_io;
    std::unique_ptr<AudioDSPSwiftState<AudioBufferSourceKernel>> m_swift;

    bool m_isLooping { false }; // Only used on the main thread.
    double m_loopStart { 0 }; // Only used on the main thread.
    double m_loopEnd { 0 }; // Only used on the main thread.
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_BEGIN(WebCore::AudioBufferSourceNode)
    static bool isType(const WebCore::AudioNode& node) { return node.nodeType() == WebCore::AudioNode::NodeTypeAudioBufferSource; }
SPECIALIZE_TYPE_TRAITS_END()
