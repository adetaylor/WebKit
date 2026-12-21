/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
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

#include "AnalyserNode.h"

#include "AudioBus.h"
#include "AudioNodeInput.h"
#include "AudioNodeOutput.h"
#include "AudioUtilities.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/Float32Array.h>
#include <JavaScriptCore/Uint8Array.h>
#include <wtf/TZoneMallocInlines.h>

// The definition that AnalyserNode.h declares.
template<> struct AudioDSPSwiftState<WebCore::AnalyserKernel> {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(AudioDSPSwiftState);
public:
    WebCore::AnalyserKernel kernel;
};

namespace WebCore {

// memcpySpan traps unless the array holds all of source.
void copyToFloat32Array(JSC::Float32Array& array, std::span<const float> source NOESCAPE)
{
    memcpySpan(array.typedMutableSpan(), source);
}

void copyToUint8Array(JSC::Uint8Array& array, std::span<const uint8_t> source NOESCAPE)
{
    memcpySpan(array.typedMutableSpan(), source);
}

WTF_MAKE_TZONE_ALLOCATED_IMPL(AnalyserNode);

ExceptionOr<Ref<AnalyserNode>> AnalyserNode::create(BaseAudioContext& context, const AnalyserOptions& options)
{
    auto analyser = adoptRef(*new AnalyserNode(context));
    
    auto result = analyser->handleAudioNodeOptions(options, { 2, ChannelCountMode::Max, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();
    
    result = analyser->setMinMaxDecibels(options.minDecibels, options.maxDecibels);
    if (result.hasException())
        return result.releaseException();
    
    result = analyser->setFftSize(options.fftSize);
    if (result.hasException())
        return result.releaseException();

    result = analyser->setSmoothingTimeConstant(options.smoothingTimeConstant);
    if (result.hasException())
        return result.releaseException();
    
    return analyser;
}

AnalyserNode::AnalyserNode(BaseAudioContext& context)
    : AudioBasicInspectorNode(context, NodeTypeAnalyser)
    , m_swift(makeUnique<AudioDSPSwiftState<AnalyserKernel>>(makeAnalyserKernel(AudioBus::create(1, AudioUtilities::renderQuantumSize).ptr(), !!context.noiseInjectionPolicies())))
{
    addOutput(1);
    
    initialize();
}

AnalyserNode::~AnalyserNode()
{
    uninitialize();
}

void AnalyserNode::process(size_t framesToProcess)
{
    Ref outputBus = output(0)->bus();

    if (!isInitialized()) {
        outputBus->zero();
        return;
    }

    Ref inputBus = input(0)->bus();

    // Give the analyser the audio which is passing through this AudioNode. This must always
    // be done so that the state of the Analyser reflects the current input.
    analyserWriteInput(m_swift->kernel, inputBus.ptr(), framesToProcess);

    if (!input(0)->isConnected()) {
        outputBus->zero();
        return;
    }

    // For in-place processing, our override of pullInputs() will just pass the audio data through unchanged if the channel count matches from input to output
    // (resulting in inputBus == outputBus). Otherwise, do an up-mix to stereo.
    if (inputBus.ptr() != outputBus.ptr())
        outputBus->copyFrom(inputBus.get());
}

unsigned AnalyserNode::fftSize() const
{
    return analyserFftSize(m_swift->kernel);
}

unsigned AnalyserNode::frequencyBinCount() const
{
    return analyserFrequencyBinCount(m_swift->kernel);
}

double AnalyserNode::minDecibels() const
{
    return analyserMinDecibels(m_swift->kernel);
}

double AnalyserNode::maxDecibels() const
{
    return analyserMaxDecibels(m_swift->kernel);
}

double AnalyserNode::smoothingTimeConstant() const
{
    return analyserSmoothingTimeConstant(m_swift->kernel);
}

void AnalyserNode::getFloatFrequencyData(const Ref<JSC::Float32Array>& array)
{
    analyserGetFloatFrequencyData(m_swift->kernel, array.ptr());
}

void AnalyserNode::getByteFrequencyData(const Ref<JSC::Uint8Array>& array)
{
    analyserGetByteFrequencyData(m_swift->kernel, array.ptr());
}

void AnalyserNode::getFloatTimeDomainData(const Ref<JSC::Float32Array>& array)
{
    analyserGetFloatTimeDomainData(m_swift->kernel, array.ptr());
}

void AnalyserNode::getByteTimeDomainData(const Ref<JSC::Uint8Array>& array)
{
    analyserGetByteTimeDomainData(m_swift->kernel, array.ptr());
}

ExceptionOr<void> AnalyserNode::setFftSize(unsigned size)
{
    if (!analyserSetFftSize(m_swift->kernel, size))
        return Exception { ExceptionCode::IndexSizeError, "fftSize must be power of 2 in the range 32 to 32768."_s };
    return { };
}

ExceptionOr<void> AnalyserNode::setMinMaxDecibels(double minDecibels, double maxDecibels)
{
    if (maxDecibels <= minDecibels)
        return Exception { ExceptionCode::IndexSizeError, "minDecibels must be less than maxDecibels."_s };
    
    analyserSetMinDecibels(m_swift->kernel, minDecibels);
    analyserSetMaxDecibels(m_swift->kernel, maxDecibels);
    return { };
}

ExceptionOr<void> AnalyserNode::setMinDecibels(double k)
{
    if (k >= maxDecibels())
        return Exception { ExceptionCode::IndexSizeError, "minDecibels must be less than maxDecibels."_s };

    analyserSetMinDecibels(m_swift->kernel, k);
    return { };
}

ExceptionOr<void> AnalyserNode::setMaxDecibels(double k)
{
    if (k <= minDecibels())
        return Exception { ExceptionCode::IndexSizeError, "maxDecibels must be greater than minDecibels."_s };

    analyserSetMaxDecibels(m_swift->kernel, k);
    return { };
}

ExceptionOr<void> AnalyserNode::setSmoothingTimeConstant(double k)
{
    if (k < 0 || k > 1)
        return Exception { ExceptionCode::IndexSizeError, "Smoothing time constant needs to be between 0 and 1."_s };

    analyserSetSmoothingTimeConstant(m_swift->kernel, k);
    return { };
}

double AnalyserNode::tailTime() const
{
    return analyserTailTime(protect(context())->sampleRate());
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
