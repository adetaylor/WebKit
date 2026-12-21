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
#include "PannerNode.h"

#if ENABLE(WEB_AUDIO)

#include "AudioBufferSourceNode.h"
#include "AudioBus.h"
#include "AudioContext.h"
#include "AudioNodeInput.h"
#include "AudioNodeOutput.h"
#include "AudioUtilities.h"
#include "ChannelCountMode.h"
#include "ExceptionOr.h"
#include "HRTFDatabaseLoader.h"
#include "HRTFPanner.h"
#include "ScriptExecutionContext.h"
#include "WebCore-Swift.h"
#include <wtf/MathExtras.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(PannerNode);

static_assert(!static_cast<int>(DistanceModelType::Linear));
static_assert(static_cast<int>(DistanceModelType::Inverse) == 1);
static_assert(static_cast<int>(DistanceModelType::Exponential) == 2);

ExceptionOr<Ref<PannerNode>> PannerNode::create(BaseAudioContext& context, const PannerOptions& options)
{
    auto panner = adoptRef(*new PannerNode(context, options));

    auto result = panner->handleAudioNodeOptions(options, { 2, ChannelCountMode::ClampedMax, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    result = panner->setMaxDistanceForBindings(options.maxDistance);
    if (result.hasException())
        return result.releaseException();

    result = panner->setRefDistanceForBindings(options.refDistance);
    if (result.hasException())
        return result.releaseException();

    result = panner->setRolloffFactorForBindings(options.rolloffFactor);
    if (result.hasException())
        return result.releaseException();

    result = panner->setConeOuterGainForBindings(options.coneOuterGain);
    if (result.hasException())
        return result.releaseException();

    return panner;
}

PannerNode::PannerNode(BaseAudioContext& context, const PannerOptions& options)
    : AudioNode(context, NodeTypePanner)
    // Load the HRTF database asynchronously so we don't block the Javascript thread while creating the HRTF database.
    , m_hrtfDatabaseLoader(HRTFDatabaseLoader::createAndLoadAsynchronouslyIfNecessary(context.sampleRate()))
    , m_positionX(AudioParam::create(context, "positionX"_s, options.positionX, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_positionY(AudioParam::create(context, "positionY"_s, options.positionY, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_positionZ(AudioParam::create(context, "positionZ"_s, options.positionZ, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_orientationX(AudioParam::create(context, "orientationX"_s, options.orientationX, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_orientationY(AudioParam::create(context, "orientationY"_s, options.orientationY, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_orientationZ(AudioParam::create(context, "orientationZ"_s, options.orientationZ, -FLT_MAX, FLT_MAX, AutomationRate::ARate))
    , m_swift(makeUnique<AudioDSPSwiftState<PannerKernel>>(makePannerKernel(options.panningModel)))
{
    setHRTFPanner(pannerKernelID(m_swift->kernel), options.panningModel);
    setDistanceModelForBindings(options.distanceModel);
    setConeInnerAngleForBindings(options.coneInnerAngle);
    setConeOuterAngleForBindings(options.coneOuterAngle);

    addInput();
    addOutput(2);

    initialize();
}

PannerNode::~PannerNode()
{
    uninitialize();
}

void PannerNode::process(size_t framesToProcess)
{
    pannerProcess(m_swift->kernel, this, framesToProcess);
}

void PannerNode::processOnlyAudioParams(size_t framesToProcess)
{
    ASSERT(context().isAudioThread());
    pannerProcessOnlyAudioParams(m_swift->kernel, this, framesToProcess);
}

bool PannerNode::hrtfDatabaseIsLoaded()
{
    if (m_hrtfDatabaseLoader->isLoaded())
        return true;
    if (!protect(context())->isOfflineContext())
        return false;
    m_hrtfDatabaseLoader->waitForLoaderThreadCompletion();
    return true;
}

void PannerNode::copyListenerValues(AudioListener& listener, std::span<float> values NOESCAPE)
{
    constexpr size_t size = AudioUtilities::renderQuantumSize;
    size_t index = 0;
    for (auto listenerValues : { listener.positionXValues(size), listener.positionYValues(size), listener.positionZValues(size), listener.forwardXValues(size), listener.forwardYValues(size), listener.forwardZValues(size), listener.upXValues(size), listener.upYValues(size), listener.upZValues(size) })
        memcpySpan(values.subspan(index++ * size, size), listenerValues);
}

void PannerNode::panHRTF(intptr_t kernelID, double azimuth, double elevation, AudioBus& source, AudioBus& destination, size_t framesToProcess)
{
    RELEASE_ASSERT(kernelID == pannerKernelID(m_swift->kernel) && m_hrtfPanner);
    // Sample-accurate (a-rate) HRTF panner is not implemented, just k-rate: Swift passes the first azimuth and elevation.
    //
    // We are assuming that the inherent smoothing in the HRTF processing is good
    // enough, and we don't want to increase the complexity of the HRTF panner by
    // 15-20 times. (We need to compute one output sample for each possibly
    // different impulse response. That N^2. Previously, we used an FFT to do
    // them all at once for a complexity of N/log2(N). Hence, N/log2(N) times
    // more complex.)
    m_hrtfPanner->pan(azimuth, elevation, source, destination, framesToProcess);
}

void PannerNode::setHRTFPanner(intptr_t kernelID, PanningModelType model)
{
    RELEASE_ASSERT(kernelID == pannerKernelID(m_swift->kernel));
    m_hrtfPanner = model == PanningModelType::HRTF ? makeUnique<HRTFPanner>(sampleRate(), m_hrtfDatabaseLoader.ptr()) : nullptr;
}

AudioListener& PannerNode::listener()
{
    return context().listener();
}

PanningModelType PannerNode::panningModelForBindings() const
{
    return pannerPanningModel(m_swift->kernel);
}

void PannerNode::setPanningModelForBindings(PanningModelType model)
{
    ASSERT(isMainThread());
    pannerSetPanningModel(m_swift->kernel, this, model);
}

ExceptionOr<void> PannerNode::setPosition(float x, float y, float z)
{
    ASSERT(isMainThread());
    return pannerSetValuesAtCurrentTime(m_swift->kernel, this, m_positionX.ptr(), m_positionY.ptr(), m_positionZ.ptr(), x, y, z);
}

ExceptionOr<void> PannerNode::setOrientation(float x, float y, float z)
{
    ASSERT(isMainThread());
    return pannerSetValuesAtCurrentTime(m_swift->kernel, this, m_orientationX.ptr(), m_orientationY.ptr(), m_orientationZ.ptr(), x, y, z);
}

DistanceModelType PannerNode::distanceModelForBindings() const
{
    return pannerDistanceModel(m_swift->kernel);
}

void PannerNode::setDistanceModelForBindings(DistanceModelType model)
{
    pannerSetDistanceModel(m_swift->kernel, model);
}

double PannerNode::refDistanceForBindings() const
{
    return pannerRefDistance(m_swift->kernel);
}

ExceptionOr<void> PannerNode::setRefDistanceForBindings(double refDistance)
{
    return pannerSetRefDistance(m_swift->kernel, refDistance);
}

double PannerNode::maxDistanceForBindings() const
{
    return pannerMaxDistance(m_swift->kernel);
}

ExceptionOr<void> PannerNode::setMaxDistanceForBindings(double maxDistance)
{
    return pannerSetMaxDistance(m_swift->kernel, maxDistance);
}

double PannerNode::rolloffFactorForBindings() const
{
    return pannerRolloffFactor(m_swift->kernel);
}

ExceptionOr<void> PannerNode::setRolloffFactorForBindings(double rolloffFactor)
{
    return pannerSetRolloffFactor(m_swift->kernel, rolloffFactor);
}

double PannerNode::coneInnerAngleForBindings() const
{
    return pannerConeInnerAngle(m_swift->kernel);
}

void PannerNode::setConeInnerAngleForBindings(double angle)
{
    pannerSetConeInnerAngle(m_swift->kernel, angle);
}

double PannerNode::coneOuterAngleForBindings() const
{
    return pannerConeOuterAngle(m_swift->kernel);
}

void PannerNode::setConeOuterAngleForBindings(double angle)
{
    pannerSetConeOuterAngle(m_swift->kernel, angle);
}

double PannerNode::coneOuterGainForBindings() const
{
    return pannerConeOuterGain(m_swift->kernel);
}

ExceptionOr<void> PannerNode::setConeOuterGainForBindings(double gain)
{
    return pannerSetConeOuterGain(m_swift->kernel, gain);
}

bool PannerNode::requiresTailProcessing() const
{
    return pannerRequiresTailProcessing(m_swift->kernel);
}

double PannerNode::tailTime() const
{
    return pannerTailTime(m_swift->kernel, sampleRate(), HRTFPanner::maxDelayTimeSeconds);
}

double PannerNode::latencyTime() const
{
    return pannerLatencyTime(m_swift->kernel, sampleRate());
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
