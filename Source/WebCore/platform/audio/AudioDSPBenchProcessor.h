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

#pragma once

#if ENABLE(WEB_AUDIO)

#include <WebCore/PlatformExportMacros.h>
#include <cstdint>
#include <memory>
#include <span>
#include <wtf/Compiler.h>
#include <wtf/Forward.h>
#include <wtf/Noncopyable.h>
#include <wtf/Ref.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/Vector.h>

// As AudioDSPBoundaryTypes.h declares it.
template<typename Kernel> struct AudioDSPSwiftState;

namespace WebCore {

class AudioBus;
class AudioParam;
#if USE(SWIFT_EMBEDDED)
class AudioProcessorHandleBox;
#else
class AudioProcessorHandle;
#endif
class BaseAudioContext;
#if USE(SWIFT_EMBEDDED)
class BiquadProcessorHandleBox;
#else
class BiquadProcessorHandle;
#endif
class CompressorNodeState;
#if USE(SWIFT_EMBEDDED)
class IIRProcessorHandleBox;
#else
class IIRProcessorHandle;
#endif
#if USE(SWIFT_EMBEDDED)
class WaveShaperProcessorHandleBox;
#else
class WaveShaperProcessorHandle;
#endif
enum class BiquadFilterType;
enum class OverSampleType;

// The audio processors as TestWebKitAPI's DSP benchmarks drive them, through members whose declarations do not
// depend on the classes that implement the processors.
class WEBCORE_EXPORT AudioDSPBenchProcessor {
    WTF_MAKE_TZONE_ALLOCATED(AudioDSPBenchProcessor);
    WTF_MAKE_NONCOPYABLE(AudioDSPBenchProcessor);
public:
    enum class CompressorParameter : uint8_t { Threshold, Knee, Ratio, Attack, Release };

    static std::unique_ptr<AudioDSPBenchProcessor> makeBiquad(BaseAudioContext&, float sampleRate, unsigned numberOfChannels, bool autoInitialize);
    static std::unique_ptr<AudioDSPBenchProcessor> makeIIR(float sampleRate, unsigned numberOfChannels, const Vector<double>& feedforward, const Vector<double>& feedback, bool isFilterStable);
    static std::unique_ptr<AudioDSPBenchProcessor> makeDelay(BaseAudioContext&, float sampleRate, unsigned numberOfChannels, double maxDelayTime);
    // Initialized, with the curve and the oversampling set.
    static std::unique_ptr<AudioDSPBenchProcessor> makeWaveShaper(float sampleRate, unsigned numberOfChannels, Vector<float>&& curve, OverSampleType);
    static std::unique_ptr<AudioDSPBenchProcessor> makeCompressor(float sampleRate, unsigned numberOfChannels);
    // StereoPannerNode's equal-power panning of a block at one pan value; the destination has two channels.
    static void stereoPanToTargetValue(AudioBus& source, AudioBus& destination, float panValue, size_t framesToProcess);

    AudioDSPBenchProcessor();
    ~AudioDSPBenchProcessor();

    void initialize();
    void uninitialize();
    bool isInitialized() const;
    unsigned numberOfChannels() const;
    void reset();
    void process(AudioBus& source, AudioBus& destination, size_t framesToProcess);
    double tailTime() const;
    double latencyTime() const;

    void setBiquadType(BiquadFilterType);
    void setOversample(OverSampleType);
    void getFrequencyResponse(std::span<const float> frequencyHz, std::span<float> magResponse, std::span<float> phaseResponse);
    // A biquad's frequency, Q, gain and detune, or a delay's delay time.
    AudioParam& parameter(unsigned index) LIFETIME_BOUND;
    bool hasSampleAccurateValues() const;
    bool shouldUseARate() const;
    void setParameter(CompressorParameter, float value);

private:
#if USE(SWIFT_EMBEDDED)
    std::unique_ptr<AudioDSPSwiftState<AudioProcessorHandleBox>> m_swiftProcessor;
#else
    std::unique_ptr<AudioDSPSwiftState<AudioProcessorHandle>> m_swiftProcessor;
#endif
#if USE(SWIFT_EMBEDDED)
    std::unique_ptr<AudioDSPSwiftState<BiquadProcessorHandleBox>> m_biquad;
#else
    std::unique_ptr<AudioDSPSwiftState<BiquadProcessorHandle>> m_biquad;
#endif
    // A biquad's frequency, Q, gain and detune, or a delay's delay time.
    Vector<Ref<AudioParam>> m_parameters;
#if USE(SWIFT_EMBEDDED)
    std::unique_ptr<AudioDSPSwiftState<IIRProcessorHandleBox>> m_iir;
#else
    std::unique_ptr<AudioDSPSwiftState<IIRProcessorHandle>> m_iir;
#endif
#if USE(SWIFT_EMBEDDED)
    std::unique_ptr<AudioDSPSwiftState<WaveShaperProcessorHandleBox>> m_waveShaper;
#else
    std::unique_ptr<AudioDSPSwiftState<WaveShaperProcessorHandle>> m_waveShaper;
#endif
    std::unique_ptr<AudioDSPSwiftState<CompressorNodeState>> m_compressor;
};

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
