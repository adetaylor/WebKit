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
#include "BiquadProcessor.h"
#include "DelayProcessor.h"
#include "DynamicsCompressor.h"
#include "IIRProcessor.h"
#include "OverSampleType.h"
#include "WaveShaperProcessor.h"
#include <wtf/CheckedArithmetic.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioDSPBenchProcessor);

static_assert(static_cast<unsigned>(AudioDSPBenchProcessor::CompressorParameter::Threshold) == DynamicsCompressor::ParamThreshold);
static_assert(static_cast<unsigned>(AudioDSPBenchProcessor::CompressorParameter::Release) == DynamicsCompressor::ParamRelease);

static WaveShaperProcessor::OverSampleType benchWaveShaperOversample(OverSampleType type)
{
    switch (type) {
    case OverSampleType::None:
        return WaveShaperProcessor::OverSampleNone;
    case OverSampleType::_2x:
        return WaveShaperProcessor::OverSample2x;
    case OverSampleType::_4x:
        return WaveShaperProcessor::OverSample4x;
    }
    ASSERT_NOT_REACHED();
    return WaveShaperProcessor::OverSampleNone;
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeBiquad(BaseAudioContext& context, float sampleRate, unsigned numberOfChannels, bool autoInitialize)
{
    return makeUnique<AudioDSPBenchProcessor>(makeUnique<BiquadProcessor>(context, sampleRate, numberOfChannels, autoInitialize));
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeIIR(float sampleRate, unsigned numberOfChannels, const Vector<double>& feedforward, const Vector<double>& feedback, bool isFilterStable)
{
    return makeUnique<AudioDSPBenchProcessor>(makeUnique<IIRProcessor>(sampleRate, numberOfChannels, feedforward, feedback, isFilterStable));
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeDelay(BaseAudioContext& context, float sampleRate, unsigned numberOfChannels, double maxDelayTime)
{
    return makeUnique<AudioDSPBenchProcessor>(makeUnique<DelayProcessor>(context, sampleRate, numberOfChannels, maxDelayTime));
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeWaveShaper(float sampleRate, unsigned numberOfChannels, Vector<float>&& curve, OverSampleType oversample)
{
    auto processor = makeUnique<WaveShaperProcessor>(sampleRate, numberOfChannels);
    processor->initialize();
    processor->setCurveForBindings(WTF::move(curve));
    processor->setOversampleForBindings(benchWaveShaperOversample(oversample));
    return makeUnique<AudioDSPBenchProcessor>(WTF::move(processor));
}

std::unique_ptr<AudioDSPBenchProcessor> AudioDSPBenchProcessor::makeCompressor(float sampleRate, unsigned numberOfChannels)
{
    return makeUnique<AudioDSPBenchProcessor>(makeUnique<DynamicsCompressor>(sampleRate, numberOfChannels));
}

AudioDSPBenchProcessor::AudioDSPBenchProcessor(std::unique_ptr<AudioProcessor>&& processor)
    : m_processor(WTF::move(processor))
{
}

AudioDSPBenchProcessor::AudioDSPBenchProcessor(std::unique_ptr<DynamicsCompressor>&& compressor)
    : m_compressor(WTF::move(compressor))
{
}

AudioDSPBenchProcessor::~AudioDSPBenchProcessor() = default;

void AudioDSPBenchProcessor::initialize()
{
    ASSERT(m_processor);
    m_processor->initialize();
}

void AudioDSPBenchProcessor::uninitialize()
{
    ASSERT(m_processor);
    m_processor->uninitialize();
}

bool AudioDSPBenchProcessor::isInitialized() const
{
    ASSERT(m_processor);
    return m_processor->isInitialized();
}

unsigned AudioDSPBenchProcessor::numberOfChannels() const
{
    ASSERT(m_processor);
    return m_processor->numberOfChannels();
}

void AudioDSPBenchProcessor::reset()
{
    if (m_compressor) {
        m_compressor->reset();
        return;
    }
    ASSERT(m_processor);
    m_processor->reset();
}

void AudioDSPBenchProcessor::process(AudioBus& source, AudioBus& destination, size_t framesToProcess)
{
    if (m_compressor) {
        m_compressor->process(source, destination, safeCast<unsigned>(framesToProcess));
        return;
    }
    ASSERT(m_processor);
    m_processor->process(source, destination, framesToProcess);
}

double AudioDSPBenchProcessor::tailTime() const
{
    ASSERT(m_processor);
    return m_processor->tailTime();
}

double AudioDSPBenchProcessor::latencyTime() const
{
    ASSERT(m_processor);
    return m_processor->latencyTime();
}

void AudioDSPBenchProcessor::setBiquadType(BiquadFilterType type)
{
    ASSERT(m_processor);
    downcast<BiquadProcessor>(*m_processor).setType(type);
}

void AudioDSPBenchProcessor::setOversample(OverSampleType oversample)
{
    ASSERT(m_processor);
    downcast<WaveShaperProcessor>(*m_processor).setOversampleForBindings(benchWaveShaperOversample(oversample));
}

void AudioDSPBenchProcessor::getFrequencyResponse(std::span<const float> frequencyHz, std::span<float> magResponse, std::span<float> phaseResponse)
{
    ASSERT(m_processor);
    if (auto* biquad = dynamicDowncast<BiquadProcessor>(*m_processor)) {
        biquad->getFrequencyResponse(frequencyHz, magResponse, phaseResponse);
        return;
    }
    downcast<IIRProcessor>(*m_processor).getFrequencyResponse(frequencyHz, magResponse, phaseResponse);
}

AudioParam& AudioDSPBenchProcessor::parameter(unsigned index)
{
    ASSERT(m_processor);
    if (auto* delay = dynamicDowncast<DelayProcessor>(*m_processor)) {
        RELEASE_ASSERT(!index);
        return delay->delayTime();
    }
    auto& biquad = downcast<BiquadProcessor>(*m_processor);
    switch (index) {
    case 0:
        return biquad.parameter1();
    case 1:
        return biquad.parameter2();
    case 2:
        return biquad.parameter3();
    default:
        RELEASE_ASSERT(index == 3);
        return biquad.parameter4();
    }
}

bool AudioDSPBenchProcessor::hasSampleAccurateValues() const
{
    ASSERT(m_processor);
    return downcast<BiquadProcessor>(*m_processor).hasSampleAccurateValues();
}

bool AudioDSPBenchProcessor::shouldUseARate() const
{
    ASSERT(m_processor);
    return downcast<BiquadProcessor>(*m_processor).shouldUseARate();
}

void AudioDSPBenchProcessor::setParameter(CompressorParameter parameter, float value)
{
    ASSERT(m_compressor);
    m_compressor->setParameterValue(static_cast<unsigned>(parameter), value);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
