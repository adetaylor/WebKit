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

#pragma once

#if ENABLE(WEB_AUDIO)

#include "AudioContext.h"
#include "AudioDSPBoundaryTypes.h"
#include "AudioListener.h"
#include "AudioNode.h"
#include "AudioParam.h"
#include "AudioUtilities.h"
#include "Distance.h"
#include "FloatPoint3D.h"
#include "Panner.h"
#include "PannerOptions.h"
#include <memory>
#include <wtf/HashSet.h>

namespace WebCore {

class HRTFDatabaseLoader;
class HRTFPanner;
class BaseAudioContext;
class PannerKernel;

// PannerNode is an AudioNode with one input and one output.
// It positions a sound in 3D space, with the exact effect dependent on the panning model.
// It has a position and an orientation in 3D space which is relative to the position and orientation of the context's AudioListener.
// A distance effect will attenuate the gain as the position moves away from the listener.
// A cone effect will attenuate the gain as the orientation moves away from the listener.
// All of these effects follow the OpenAL specification very closely.

class WEBCORE_EXPORT PannerNode final : public AudioNode {
    WTF_MAKE_TZONE_ALLOCATED(PannerNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(PannerNode);
public:
    static ExceptionOr<Ref<PannerNode>> create(BaseAudioContext&, const PannerOptions& = { });

    virtual ~PannerNode();

    // AudioNode
    SWIFT_UNSAFE void process(size_t framesToProcess) override;
    SWIFT_UNSAFE void processOnlyAudioParams(size_t framesToProcess) final;

    // Listener
    AudioListener& listener();

    // Panning model
    PanningModelType panningModelForBindings() const;
    void setPanningModelForBindings(PanningModelType);

    // Position
    ExceptionOr<void> setPosition(float x, float y, float z);
    AudioParam& positionX() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_positionX.get(); }
    AudioParam& positionY() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_positionY.get(); }
    AudioParam& positionZ() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_positionZ.get(); }

    // Orientation
    ExceptionOr<void> setOrientation(float x, float y, float z);
    AudioParam& orientationX() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_orientationX.get(); }
    AudioParam& orientationY() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_orientationY.get(); }
    AudioParam& orientationZ() WTF_IGNORES_THREAD_SAFETY_ANALYSIS { ASSERT(isMainThread()); return m_orientationZ.get(); }

    // Distance parameters
    DistanceModelType distanceModelForBindings() const;
    void setDistanceModelForBindings(DistanceModelType);

    double refDistanceForBindings() const;
    ExceptionOr<void> setRefDistanceForBindings(double);

    double maxDistanceForBindings() const;
    ExceptionOr<void> setMaxDistanceForBindings(double);

    double rolloffFactorForBindings() const;
    ExceptionOr<void> setRolloffFactorForBindings(double);

    // Sound cones - angles in degrees
    double coneInnerAngleForBindings() const;
    void setConeInnerAngleForBindings(double);

    double coneOuterAngleForBindings() const;
    void setConeOuterAngleForBindings(double);

    double coneOuterGainForBindings() const;
    ExceptionOr<void> setConeOuterGainForBindings(double);

    ExceptionOr<void> setChannelCount(unsigned) final;
    ExceptionOr<void> setChannelCountMode(ChannelCountMode) final;

    SWIFT_UNSAFE double tailTime() const final;
    SWIFT_UNSAFE double latencyTime() const final;

    // What PannerGeometry.swift's PannerState reads and calls under its Mutex. The inlines read the params directly, so
    // Swift takes no retain for each.
    FloatPoint3D position() const;
    FloatPoint3D orientation() const;
    inline bool hasSampleAccurateValues() const;
    NODELETE inline bool shouldUseARate() const;
    // Six regions of a render quantum: position x, y and z, then orientation x, y and z.
    inline void calculateSampleAccurateValues(std::span<float> values NOESCAPE, size_t framesToProcess);
    // Waits for the HRTF database in an offline context; false if it is not loaded in a realtime one.
    bool hrtfDatabaseIsLoaded();
    // Nine regions of a render quantum: the listener's position, forward and up values, copied because Swift cannot
    // safely receive a returned std::span.
    static void copyListenerValues(AudioListener&, std::span<float> values NOESCAPE);
    // The only readers and writers of m_hrtfPanner; Swift calls them only inside the Mutex of the state whose ID they pass.
    // A call with the ID of any other node's state traps, so no safe caller can use this node's panner under another lock.
    SWIFT_UNSAFE void panHRTF(intptr_t kernelID, double azimuth, double elevation, AudioBus& source, AudioBus& destination, size_t framesToProcess);
    SWIFT_UNSAFE void setHRTFPanner(intptr_t kernelID, PanningModelType);

private:
    PannerNode(BaseAudioContext&, const PannerOptions&);

    bool requiresTailProcessing() const final;

    const Ref<HRTFDatabaseLoader> m_hrtfDatabaseLoader;
    // Null for the equal-power model, which has no state.
    std::unique_ptr<HRTFPanner> m_hrtfPanner;

    const Ref<AudioParam> m_positionX;
    const Ref<AudioParam> m_positionY;
    const Ref<AudioParam> m_positionZ;

    const Ref<AudioParam> m_orientationX;
    const Ref<AudioParam> m_orientationY;
    const Ref<AudioParam> m_orientationZ;

    // The panning model, the distance and cone parameters and the caches, under the Mutex that synchronizes process()
    // with setting them and the source's location.
    std::unique_ptr<AudioDSPSwiftState<PannerKernel>> m_swift;
};

inline FloatPoint3D PannerNode::position() const
{
    return FloatPoint3D(m_positionX->value(), m_positionY->value(), m_positionZ->value());
}

inline FloatPoint3D PannerNode::orientation() const
{
    return FloatPoint3D(m_orientationX->value(), m_orientationY->value(), m_orientationZ->value());
}

inline bool PannerNode::hasSampleAccurateValues() const
{
    return m_positionX->hasSampleAccurateValues()
        || m_positionY->hasSampleAccurateValues()
        || m_positionZ->hasSampleAccurateValues()
        || m_orientationX->hasSampleAccurateValues()
        || m_orientationY->hasSampleAccurateValues()
        || m_orientationZ->hasSampleAccurateValues();
}

inline bool PannerNode::shouldUseARate() const
{
    return m_positionX->automationRate() == AutomationRate::ARate
        || m_positionY->automationRate() == AutomationRate::ARate
        || m_positionZ->automationRate() == AutomationRate::ARate
        || m_orientationX->automationRate() == AutomationRate::ARate
        || m_orientationY->automationRate() == AutomationRate::ARate
        || m_orientationZ->automationRate() == AutomationRate::ARate;
}

// Each region's first(framesToProcess) traps where the single-array form's did.
inline void PannerNode::calculateSampleAccurateValues(std::span<float> values NOESCAPE, size_t framesToProcess)
{
    constexpr size_t size = AudioUtilities::renderQuantumSize;
    size_t index = 0;
    for (auto* param : { m_positionX.ptr(), m_positionY.ptr(), m_positionZ.ptr(), m_orientationX.ptr(), m_orientationY.ptr(), m_orientationZ.ptr() })
        param->calculateSampleAccurateValues(values.subspan(index++ * size, size).first(framesToProcess));
}

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_AUDIONODE(PannerNode, NodeTypePanner);

#endif
