/*
 * Copyright (C) 2011 Google Inc. All rights reserved.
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

#include "AudioBasicProcessorNode.h"
#include "AudioParam.h"
#include "BiquadFilterOptions.h"
#include "BiquadFilterType.h"

namespace WebCore {

#if USE(SWIFT_EMBEDDED)
class BiquadProcessorHandleBox;
#else
class BiquadProcessorHandle;
#endif

class BiquadFilterNode final : public AudioBasicProcessorNode {
    WTF_MAKE_TZONE_ALLOCATED(BiquadFilterNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(BiquadFilterNode);
public:
    static ExceptionOr<Ref<BiquadFilterNode>> create(BaseAudioContext& context, const BiquadFilterOptions& = { });
    ~BiquadFilterNode();

    NODELETE BiquadFilterType type() const;
    WEBCORE_EXPORT void setType(BiquadFilterType);

    AudioParam& frequency() { return m_frequency.get(); }
    AudioParam& q() { return m_q.get(); }
    AudioParam& gain() { return m_gain.get(); }
    AudioParam& detune() { return m_detune.get(); }

    // Get the magnitude and phase response of the filter at the given
    // set of frequencies (in Hz). The phase response is in radians.
    ExceptionOr<void> getFrequencyResponse(const Ref<Float32Array>& frequencyHz, const Ref<Float32Array>& magResponse, const Ref<Float32Array>& phaseResponse);
    static AudioNodeExceptionOrVoid checkResponseLengths(size_t frequencyLength, size_t magnitudeLength, size_t phaseLength);

private:
    explicit BiquadFilterNode(BaseAudioContext&);

    const Ref<AudioParam> m_frequency;
    const Ref<AudioParam> m_q;
    const Ref<AudioParam> m_gain;
    const Ref<AudioParam> m_detune;
#if USE(SWIFT_EMBEDDED)
    const std::unique_ptr<AudioDSPSwiftState<BiquadProcessorHandleBox>> m_biquadProcessor;
#else
    const std::unique_ptr<AudioDSPSwiftState<BiquadProcessorHandle>> m_biquadProcessor;
#endif
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_AUDIONODE(BiquadFilterNode, NodeTypeBiquadFilter);
