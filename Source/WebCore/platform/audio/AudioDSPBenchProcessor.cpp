/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include "config.h"
#include "AudioDSPBenchProcessor.h"

#if ENABLE(WEB_AUDIO)

#include "AudioBus.h"
#include "AudioDSPBoundaryTypes.h"
#include "AudioParam.h"
#include "OverSampleType.h"
#include "WebCore-Swift.h"
#include <wtf/CheckedArithmetic.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioDSPBenchProcessor);

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeBiquad(BaseAudioContext& context, float sampleRate, unsigned numberOfChannels, bool autoInitialize)
{
    auto bench = makeUnique<AudioDSPBenchProcessor>();
    // BiquadFilterNode's parameters.
    bench->m_parameters = {
        AudioParam::create(context, "frequency"_s, 350.0, 0.0, 0.5 * sampleRate, AutomationRate::ARate),
        AudioParam::create(context, "Q"_s, 1, -FLT_MAX, FLT_MAX, AutomationRate::ARate),
        AudioParam::create(context, "gain"_s, 0.0, -FLT_MAX, 40 * std::log10(std::numeric_limits<float>::max()), AutomationRate::ARate),
        AudioParam::create(context, "detune"_s, 0.0, -153600, 153600, AutomationRate::ARate),
    };
#if USE(SWIFT_EMBEDDED)
    bench->m_biquad = makeUnique<AudioDSPSwiftState<BiquadProcessorHandleBox>>(makeBiquadProcessorHandleBox(sampleRate, numberOfChannels, bench->m_parameters[0].ptr(), bench->m_parameters[1].ptr(), bench->m_parameters[2].ptr(), bench->m_parameters[3].ptr()));
#else
    bench->m_biquad = makeUnique<AudioDSPSwiftState<BiquadProcessorHandle>>(makeBiquadProcessorHandle(sampleRate, numberOfChannels, bench->m_parameters[0].ptr(), bench->m_parameters[1].ptr(), bench->m_parameters[2].ptr(), bench->m_parameters[3].ptr()));
#endif
#if USE(SWIFT_EMBEDDED)
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(bench->m_biquad->kernel));
#else
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(bench->m_biquad->kernel));
#endif
    if (autoInitialize)
        bench->initialize();
    return bench;
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeIIR(float sampleRate, unsigned numberOfChannels, const Vector<double>& feedforward, const Vector<double>& feedback, bool isFilterStable)
{
    auto bench = makeUnique<AudioDSPBenchProcessor>();
#if USE(SWIFT_EMBEDDED)
    bench->m_iir = makeUnique<AudioDSPSwiftState<IIRProcessorHandleBox>>(makeIIRProcessorHandleBox(sampleRate, numberOfChannels, feedforward.span(), feedback.span(), isFilterStable));
#else
    bench->m_iir = makeUnique<AudioDSPSwiftState<IIRProcessorHandle>>(makeIIRProcessorHandle(sampleRate, numberOfChannels, feedforward.span(), feedback.span(), isFilterStable));
#endif
#if USE(SWIFT_EMBEDDED)
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(bench->m_iir->kernel));
#else
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(bench->m_iir->kernel));
#endif
    return bench;
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeDelay(BaseAudioContext& context, float sampleRate, unsigned numberOfChannels, double maxDelayTime)
{
    auto bench = makeUnique<AudioDSPBenchProcessor>();
    // DelayNode's parameter.
    bench->m_parameters = { AudioParam::create(context, "delayTime"_s, 0.0, 0.0, maxDelayTime, AutomationRate::ARate) };
#if USE(SWIFT_EMBEDDED)
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(makeDelayProcessorHandleBox(sampleRate, numberOfChannels, bench->m_parameters[0].ptr()));
#else
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(makeDelayProcessorHandle(sampleRate, numberOfChannels, bench->m_parameters[0].ptr()));
#endif
    return bench;
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeWaveShaper(float sampleRate, unsigned numberOfChannels, Vector<float>&& curve, OverSampleType oversample)
{
    auto bench = makeUnique<AudioDSPBenchProcessor>();
#if USE(SWIFT_EMBEDDED)
    bench->m_waveShaper = makeUnique<AudioDSPSwiftState<WaveShaperProcessorHandleBox>>(makeWaveShaperProcessorHandleBox(sampleRate, numberOfChannels));
#else
    bench->m_waveShaper = makeUnique<AudioDSPSwiftState<WaveShaperProcessorHandle>>(makeWaveShaperProcessorHandle(sampleRate, numberOfChannels));
#endif
#if USE(SWIFT_EMBEDDED)
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(bench->m_waveShaper->kernel));
#else
    bench->m_swiftProcessor = makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(bench->m_waveShaper->kernel));
#endif
    audioProcessorInitialize(bench->m_swiftProcessor->kernel);
    waveShaperSetCurve(bench->m_waveShaper->kernel, curve.span());
    waveShaperSetOversample(bench->m_waveShaper->kernel, oversample);
    return bench;
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeCompressor(float sampleRate, unsigned numberOfChannels)
{
    auto bench = makeUnique<AudioDSPBenchProcessor>();
    bench->m_compressor = makeUnique<AudioDSPSwiftState<CompressorNodeState>>(makeCompressorNodeState(sampleRate, numberOfChannels));
    return bench;
}

void AudioDSPBenchProcessor::stereoPanToTargetValue(AudioBus& source, AudioBus& destination, float panValue, size_t framesToProcess)
{
    WebCore::stereoPanToTargetValue(&source, &destination, panValue, static_cast<ptrdiff_t>(framesToProcess));
}

AudioDSPBenchProcessor::AudioDSPBenchProcessor() = default;

AudioDSPBenchProcessor::~AudioDSPBenchProcessor() = default;

void AudioDSPBenchProcessor::initialize()
{
    ASSERT(m_swiftProcessor);
    audioProcessorInitialize(m_swiftProcessor->kernel);
}

void AudioDSPBenchProcessor::uninitialize()
{
    ASSERT(m_swiftProcessor);
    audioProcessorUninitialize(m_swiftProcessor->kernel);
}

bool AudioDSPBenchProcessor::isInitialized() const
{
    ASSERT(m_swiftProcessor);
    return audioProcessorIsInitialized(m_swiftProcessor->kernel);
}

unsigned AudioDSPBenchProcessor::numberOfChannels() const
{
    ASSERT(m_swiftProcessor);
    return audioProcessorNumberOfChannels(m_swiftProcessor->kernel);
}

void AudioDSPBenchProcessor::reset()
{
    if (m_compressor) {
        compressorNodeReset(m_compressor->kernel);
        return;
    }
    ASSERT(m_swiftProcessor);
    audioProcessorReset(m_swiftProcessor->kernel);
}

void AudioDSPBenchProcessor::process(AudioBus& source, AudioBus& destination, size_t framesToProcess)
{
    if (m_compressor) {
        compressorNodeProcess(m_compressor->kernel, &source, &destination, safeCast<unsigned>(framesToProcess));
        return;
    }
    ASSERT(m_swiftProcessor);
    audioProcessorProcess(m_swiftProcessor->kernel, &source, &destination, framesToProcess);
}

double AudioDSPBenchProcessor::tailTime() const
{
    ASSERT(m_swiftProcessor);
    return audioProcessorTailTime(m_swiftProcessor->kernel);
}

double AudioDSPBenchProcessor::latencyTime() const
{
    ASSERT(m_swiftProcessor);
    return audioProcessorLatencyTime(m_swiftProcessor->kernel);
}

void AudioDSPBenchProcessor::setBiquadType(BiquadFilterType type)
{
    ASSERT(m_biquad);
    biquadProcessorSetType(m_biquad->kernel, type);
}

void AudioDSPBenchProcessor::setOversample(OverSampleType oversample)
{
    ASSERT(m_waveShaper);
    waveShaperSetOversample(m_waveShaper->kernel, oversample);
}

void AudioDSPBenchProcessor::getFrequencyResponse(std::span<const float> frequencyHz, std::span<float> magResponse, std::span<float> phaseResponse)
{
    if (m_iir) {
        computeFrequencyResponseOnDisjointArrays(frequencyHz, magResponse, phaseResponse, [&](auto frequencies, auto magnitudes, auto phases) {
            iirProcessorFrequencyResponse(m_iir->kernel, frequencies, magnitudes, phases);
        });
        return;
    }
    ASSERT(m_biquad);
    auto responseKernel = biquadProcessorResponseKernel(m_biquad->kernel);
    computeFrequencyResponseOnDisjointArrays(frequencyHz, magResponse, phaseResponse, [&](auto frequencies, auto magnitudes, auto phases) {
        biquadFrequencyResponse(responseKernel, frequencies, magnitudes, phases);
    });
}

AudioParam& AudioDSPBenchProcessor::parameter(unsigned index)
{
    return m_parameters[index].get();
}

bool AudioDSPBenchProcessor::hasSampleAccurateValues() const
{
    ASSERT(m_biquad);
    return biquadProcessorHasSampleAccurateValues(m_biquad->kernel);
}

bool AudioDSPBenchProcessor::shouldUseARate() const
{
    ASSERT(m_biquad);
    return biquadProcessorShouldUseARate(m_biquad->kernel);
}

void AudioDSPBenchProcessor::setParameter(CompressorParameter parameter, float value)
{
    ASSERT(m_compressor);
    compressorNodeSetParameter(m_compressor->kernel, static_cast<unsigned>(parameter), value);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
