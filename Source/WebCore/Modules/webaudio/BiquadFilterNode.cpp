/*
 * Copyright (C) 2011 Google Inc. All rights reserved.
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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

#include "config.h"

#if ENABLE(WEB_AUDIO)

#include "BiquadFilterNode.h"

#include "BaseAudioContext.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/Float32Array.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(BiquadFilterNode);

ExceptionOr<Ref<BiquadFilterNode>> BiquadFilterNode::create(BaseAudioContext& context, const BiquadFilterOptions& options)
{
    auto node = adoptRef(*new BiquadFilterNode(context));

    auto result = node->handleAudioNodeOptions(options, { 2, ChannelCountMode::Max, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    node->setType(options.type);
    Ref { node->q() }->setValue(options.Q);
    Ref { node->detune() }->setValue(options.detune);
    Ref { node->frequency() }->setValue(options.frequency);
    Ref { node->gain() }->setValue(options.gain);

    return node;
}

BiquadFilterNode::BiquadFilterNode(BaseAudioContext& context)
    : AudioBasicProcessorNode(context, NodeTypeBiquadFilter)
    , m_frequency(AudioParam::create(context, "frequency"_s, 350.0, 0.0, 0.5 * context.sampleRate(), AutomationRate::ARate))
    , m_q(AudioParam::create(context, "Q"_s, 1, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_gain(AudioParam::create(context, "gain"_s, 0.0, -FLT_MAX, 40 * std::log10(std::numeric_limits<float>::max()), AutomationRate::ARate))
    , m_detune(AudioParam::create(context, "detune"_s, 0.0, -153600, 153600, AutomationRate::ARate))
#if USE(SWIFT_EMBEDDED)
    , m_biquadProcessor(makeUnique<AudioDSPSwiftState<BiquadProcessorHandleBox>>(makeBiquadProcessorHandleBox(context.sampleRate(), 1, m_frequency.ptr(), m_q.ptr(), m_gain.ptr(), m_detune.ptr())))
#else
    , m_biquadProcessor(makeUnique<AudioDSPSwiftState<BiquadProcessorHandle>>(makeBiquadProcessorHandle(context.sampleRate(), 1, m_frequency.ptr(), m_q.ptr(), m_gain.ptr(), m_detune.ptr())))
#endif
{
    // Initially setup as lowpass filter.
#if USE(SWIFT_EMBEDDED)
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(m_biquadProcessor->kernel)));
#else
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(m_biquadProcessor->kernel)));
#endif

    // Initialize so that AudioParams can be processed.
    initialize();
}

BiquadFilterNode::~BiquadFilterNode() = default;

BiquadFilterType BiquadFilterNode::type() const
{
    return biquadProcessorType(m_biquadProcessor->kernel);
}

void BiquadFilterNode::setType(BiquadFilterType type)
{
    ASSERT(isMainThread());

    // Synchronize with any graph changes or changes to channel configuration since
    // the processor's setType may iterate its kernels via reset().
    Locker contextLocker { context().graphLock() };
    biquadProcessorSetType(m_biquadProcessor->kernel, type);
}

ExceptionOr<void> BiquadFilterNode::getFrequencyResponse(const Ref<Float32Array>& frequencyHz, const Ref<Float32Array>& magResponse, const Ref<Float32Array>& phaseResponse)
{
    auto length = frequencyHz->length();
    if (auto check = checkResponseLengths(length, magResponse->length(), phaseResponse->length()); check.hasException())
        return check.releaseException();

    if (!length)
        return { };

    // A kernel apart from the rendering thread's, with the coefficients of the parameters' current values.
    auto responseKernel = biquadProcessorResponseKernel(m_biquadProcessor->kernel);
    computeFrequencyResponseOnDisjointArrays(frequencyHz->typedSpan(), magResponse->typedMutableSpan(), phaseResponse->typedMutableSpan(), [&](auto frequencies, auto magnitudes, auto phases) {
        biquadFrequencyResponse(responseKernel, frequencies, magnitudes, phases);
    });
    return { };
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
