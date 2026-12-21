/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 * 1.  Redistributions of source code must retain the above copyright
 *     notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *     notice, this list of conditions and the following disclaimer in the
 *     documentation and/or other materials provided with the distribution.
 * 3.  Neither the name of Apple Inc. ("Apple") nor the names of
 *     its contributors may be used to endorse or promote products derived
 *     from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include "AudioContext.h"
#include "AudioParamTimeline.h"
#include "AudioSummingJunction.h"
#include "AutomationRate.h"
#include <JavaScriptCore/Forward.h>
#include <sys/types.h>
#include <wtf/LoggerHelper.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

class AudioNodeOutput;

enum class AutomationRateMode : bool { Fixed, Variable };

// What Swift's AudioParam::smooth() and hasSampleAccurateValues() read, in one C++ call each.
struct AudioParamSmoothInput { bool hasContext; std::optional<float> timelineValue; };

class SWIFT_PRIVATE_FILEID("WebCore/AudioParam.swift") WEBCORE_EXPORT AudioParam final
    : public AudioSummingJunction
    , public ThreadSafeRefCounted<AudioParam, WTF::DestructionThread::Main>
#if !RELEASE_LOG_DISABLED
    , private LoggerHelper
#endif
{
    WTF_MAKE_TZONE_ALLOCATED(AudioParam);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioParam);
public:
    static Ref<AudioParam> create(BaseAudioContext& context, const String& name, float defaultValue, float minValue, float maxValue, AutomationRate automationRate, AutomationRateMode automationRateMode = AutomationRateMode::Variable)
    {
        return adoptRef(*new AudioParam(context, name, defaultValue, minValue, maxValue, automationRate, automationRateMode));
    }
    ~AudioParam();

    // AudioSummingJunction
    SWIFT_UNSAFE bool canUpdateState() override { return true; }
    SWIFT_UNSAFE void didUpdate() override { }

    // Intrinsic value.
    float value();
    void setValue(float);

    NODELETE float valueForBindings() const;
    ExceptionOr<void> setValueForBindings(float);

    AutomationRate automationRate() const { return m_automationRate; }
    ExceptionOr<void> setAutomationRate(AutomationRate);

    // Final value for k-rate parameters, otherwise use calculateSampleAccurateValues() for a-rate.
    // Must be called in the audio thread.
    float finalValue();

    const String& name() const LIFETIME_BOUND { return m_name; }

    float minValue() const { return m_minValue; }
    float maxValue() const { return m_maxValue; }
    float defaultValue() const { return m_defaultValue; }

    // Value smoothing:

    // When a new value is set with setValue(), in our internal use of the parameter we don't immediately jump to it.
    // Instead we smoothly approach this value to avoid glitching.
    float smoothedValue() const { return m_smoothedValue; }

    // Smoothly exponentially approaches to (de-zippers) the desired value.
    // Returns true if smoothed value has already snapped exactly to value.
    bool smooth();

    void resetSmoothedValue() { m_smoothedValue = m_value; }

    // Parameter automation.    
    ExceptionOr<Ref<AudioParam>> setValueAtTime(float value, double startTime);
    ExceptionOr<Ref<AudioParam>> linearRampToValueAtTime(float value, double endTime);
    ExceptionOr<Ref<AudioParam>> exponentialRampToValueAtTime(float value, double endTime);
    ExceptionOr<Ref<AudioParam>> setTargetAtTime(float target, double startTime, float timeConstant);
    ExceptionOr<Ref<AudioParam>> setValueCurveAtTime(Vector<float>&& curve, double startTime, double duration);
    ExceptionOr<Ref<AudioParam>> cancelScheduledValues(double cancelTime);
    ExceptionOr<Ref<AudioParam>> cancelAndHoldAtTime(double cancelTime);

    bool hasSampleAccurateValues() const;

    ALWAYS_INLINE AudioParamSmoothInput smoothInputFromSwift() { auto* c = context(); return c ? AudioParamSmoothInput { true, timelineValueForContextTime(*c) } : AudioParamSmoothInput { false, std::nullopt }; }
    ALWAYS_INLINE bool timelineHasValuesFromSwift() const { auto* c = context(); return c && m_timeline.hasValues(c->currentSampleFrame(), c->sampleRate()); }

    // Calculates numberOfValues parameter values starting at the context's current time.
    // Must be called in the context's render thread.
    void calculateSampleAccurateValues(std::span<float> values NOESCAPE);
    // FIXME: Remove this overload when Swift's MutableSpan has a sub-span that is neither deprecated nor underscored.
    void calculateSampleAccurateValues(std::span<float> values NOESCAPE, size_t count);

    // Connect an audio-rate signal to control this parameter.
    // Checks only this context's lock, not the output's node's: SWIFT_UNSAFE; Swift connects through AudioNode::connectOutput.
    SWIFT_UNSAFE void connect(AudioNodeOutput*);
    SWIFT_UNSAFE void disconnect(AudioNodeOutput*);

protected:
    AudioParam(BaseAudioContext&, const String&, float defaultValue, float minValue, float maxValue, AutomationRate, AutomationRateMode);

private:
    // FIXME: INFO_LOG is a variadic template, which Swift cannot call: these are connect()'s and disconnect()'s lines.
    void logConnectFromSwift(AudioNodeOutput&);
    void logDisconnectFromSwift(AudioNodeOutput&);

    // sampleAccurate corresponds to a-rate (audio rate) vs. k-rate in the Web Audio specification.
    void calculateFinalValues(std::span<float> values, bool sampleAccurate);
    void calculateTimelineValues(std::span<float> values);

    // FIXME: Swift cannot see m_timeline, since AudioParamTimeline.h is excluded from the WebCore_Private module.
    std::optional<float> timelineValueForContextTime(BaseAudioContext&);

    // The automation setters' calls into m_timeline, which Swift cannot see, each returning this parameter or the timeline's exception.
    ExceptionOr<Ref<AudioParam>> timelineSetValueAtTime(float value, double startTime);
    ExceptionOr<Ref<AudioParam>> timelineLinearRampToValueAtTime(float value, double endTime, double currentTime);
    ExceptionOr<Ref<AudioParam>> timelineExponentialRampToValueAtTime(float value, double endTime, double currentTime);
    ExceptionOr<Ref<AudioParam>> timelineSetTargetAtTime(float target, double startTime, float timeConstant);
    ExceptionOr<Ref<AudioParam>> timelineCancelScheduledValues(double cancelTime);
    ExceptionOr<Ref<AudioParam>> timelineCancelAndHoldAtTime(double cancelTime);
    ExceptionOr<Ref<AudioParam>> timelineResult(ExceptionOr<void>&&);

#if !RELEASE_LOG_DISABLED
    const Logger& logger() const final { return m_logger.get(); }
    uint64_t logIdentifier() const final { return m_logIdentifier; }
    ASCIILiteral logClassName() const final { return "AudioParam"_s; }
    NODELETE WTFLogChannel& logChannel() const final;
#endif
    
    String m_name;
    float m_value;
    float m_defaultValue;
    float m_minValue;
    float m_maxValue;
    AutomationRate m_automationRate;
    AutomationRateMode m_automationRateMode;

    // Smoothing (de-zippering)
    float m_smoothedValue;
    
    AudioParamTimeline m_timeline;
    const Ref<AudioBus> m_summingBus;

#if !RELEASE_LOG_DISABLED
    const Ref<const Logger> m_logger;
    const uint64_t m_logIdentifier;
#endif
} SWIFT_SHARED_REFERENCE(.swiftRef, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so its signatures name this alias.
using AudioParamExceptionOr = ExceptionOr<Ref<AudioParam>>;

} // namespace WebCore
