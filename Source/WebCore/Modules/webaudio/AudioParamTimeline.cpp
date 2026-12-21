/*
 * Copyright (C) 2011 Google Inc. All rights reserved.
 * Copyright (C) 2022-2026 Apple Inc. All rights reserved.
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

#include "config.h"
#include "AudioParamTimeline.h"

#if ENABLE(WEB_AUDIO)

#include "BaseAudioContext.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioParamTimeline);

AudioParamTimeline::AudioParamTimeline()
    : m_swift(makeUnique<AudioDSPSwiftState<AudioParamTimelineKernel>>(makeAudioParamTimelineKernel()))
{
}

AudioParamTimeline::~AudioParamTimeline() = default;

// Each Swift entry that can fail returns false for an overlapping event.
static ExceptionOr<void> overlappingEventsResult(bool succeeded)
{
    if (!succeeded)
        return Exception { ExceptionCode::NotSupportedError, "Events are overlapping"_s };
    return { };
}

ExceptionOr<void> AudioParamTimeline::setValueAtTime(float value, Seconds time)
{
    return overlappingEventsResult(audioParamTimelineSetValueAtTime(m_swift->kernel, value, time.value()));
}

ExceptionOr<void> AudioParamTimeline::linearRampToValueAtTime(float targetValue, Seconds endTime, float currentValue, Seconds currentTime)
{
    return overlappingEventsResult(audioParamTimelineLinearRampToValueAtTime(m_swift->kernel, targetValue, endTime.value(), currentValue, currentTime.value()));
}

ExceptionOr<void> AudioParamTimeline::exponentialRampToValueAtTime(float targetValue, Seconds endTime, float currentValue, Seconds currentTime)
{
    return overlappingEventsResult(audioParamTimelineExponentialRampToValueAtTime(m_swift->kernel, targetValue, endTime.value(), currentValue, currentTime.value()));
}

ExceptionOr<void> AudioParamTimeline::setTargetAtTime(float target, Seconds time, float timeConstant)
{
    return overlappingEventsResult(audioParamTimelineSetTargetAtTime(m_swift->kernel, target, time.value(), timeConstant));
}

ExceptionOr<void> AudioParamTimeline::setValueCurveAtTime(Vector<float>&& curve, Seconds time, Seconds duration)
{
    return overlappingEventsResult(audioParamTimelineSetValueCurveAtTime(m_swift->kernel, curve.span(), time.value(), duration.value()));
}

void AudioParamTimeline::cancelScheduledValues(Seconds cancelTime)
{
    audioParamTimelineCancelScheduledValues(m_swift->kernel, cancelTime.value());
}

ExceptionOr<void> AudioParamTimeline::cancelAndHoldAtTime(Seconds cancelTime)
{
    return overlappingEventsResult(audioParamTimelineCancelAndHoldAtTime(m_swift->kernel, cancelTime.value()));
}

std::optional<float> AudioParamTimeline::valueForContextTime(BaseAudioContext& context, float defaultValue, float minValue, float maxValue)
{
    float value;
    if (!audioParamTimelineValueForContextTime(m_swift->kernel, &context, defaultValue, minValue, maxValue, value))
        return std::nullopt;
    return value;
}

float AudioParamTimeline::valuesForFrameRange(size_t startFrame, size_t endFrame, float defaultValue, float minValue, float maxValue, std::span<float> values, double sampleRate, double controlRate)
{
    return audioParamTimelineValuesForFrameRange(m_swift->kernel, startFrame, endFrame, defaultValue, minValue, maxValue, values, sampleRate, controlRate);
}

bool AudioParamTimeline::hasValues(size_t startFrame, double sampleRate) const
{
    return audioParamTimelineHasValues(m_swift->kernel, startFrame, sampleRate);
}

float AudioParamTimeline::exponentialRampAtTime(Seconds t, float value1, Seconds time1, float value2, Seconds time2)
{
    return audioParamTimelineExponentialRampAtTime(t.value(), value1, time1.value(), value2, time2.value());
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
