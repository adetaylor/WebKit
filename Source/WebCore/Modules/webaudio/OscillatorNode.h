/*
 * Copyright (C) 2012 Google Inc. All rights reserved.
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

#include "AudioDSPBoundaryTypes.h"
#include "AudioScheduledSourceNode.h"
#include "OscillatorOptions.h"
#include "OscillatorType.h"
#include "PeriodicWave.h"

namespace WebCore {

class OscillatorKernel;

// OscillatorNode is an audio generator of periodic waveforms.

class SWIFT_PRIVATE_FILEID("WebCore/ScheduledSources.swift") WEBCORE_EXPORT OscillatorNode final : public AudioScheduledSourceNode {
    WTF_MAKE_TZONE_ALLOCATED(OscillatorNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(OscillatorNode);
public:
    static ExceptionOr<Ref<OscillatorNode>> create(BaseAudioContext&, const OscillatorOptions& = { });

    virtual ~OscillatorNode();

    OscillatorType typeForBindings() const { ASSERT(isMainThread()); return m_type; }
    ExceptionOr<void> setTypeForBindings(OscillatorType);
    static AudioNodeExceptionOrVoid checkOptions(OscillatorType, bool hasPeriodicWave);

    AudioParam& frequency() LIFETIME_BOUND { return m_frequency.get(); }
    AudioParam& detune() LIFETIME_BOUND { return m_detune.get(); }

    void setPeriodicWave(PeriodicWave&);

private:
    OscillatorNode(BaseAudioContext&, const OscillatorOptions& = { });

    // The log line of setTypeForBindings(), on the main thread (ALWAYS_LOG is a variadic template); the body is in
    // ScheduledSources.swift.
    void logSetType(OscillatorType) const;

    void process(size_t framesToProcess) final;

    SWIFT_UNSAFE double tailTime() const final { return 0; }
    SWIFT_UNSAFE double latencyTime() const final { return 0; }

    bool propagatesSilence() const final;

    float noiseInjectionMultiplier() const final { return 0.01; }

    // One of the waveform types defined in the enum.
    OscillatorType m_type { OscillatorType::Sine }; // Only used on the main thread.
    
    // Frequency value in Hertz.
    const Ref<AudioParam> m_frequency;

    // Detune value (deviating from the frequency) in Cents.
    const Ref<AudioParam> m_detune;

    // The wave and the render state, under the lock that synchronizes setPeriodicWave() with process().
    std::unique_ptr<AudioDSPSwiftState<OscillatorKernel>> m_swift;
};

String convertEnumerationToString(OscillatorType); // In JSOscillatorNode.cpp

} // namespace WebCore

namespace WTF {

template<> struct LogArgument<WebCore::OscillatorType> {
    static String toString(WebCore::OscillatorType type) { return convertEnumerationToString(type); }
};

} // namespace WTF

SPECIALIZE_TYPE_TRAITS_AUDIONODE(OscillatorNode, NodeTypeOscillator);
