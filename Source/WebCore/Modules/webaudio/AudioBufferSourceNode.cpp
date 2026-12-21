/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) 2020-2026 Apple Inc. All rights reserved.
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

#include "AudioBufferSourceNode.h"

#include "AudioBuffer.h"
#include "AudioContext.h"
#include "AudioNodeOutput.h"
#include "AudioParam.h"
#include "ExceptionOr.h"
#include "ScriptExecutionContext.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/JSGenericTypedArrayViewInlines.h>
#include <algorithm>
#include <cmath>
#include <utility>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioBufferSourceNode);

ExceptionOr<Ref<AudioBufferSourceNode>> AudioBufferSourceNode::create(BaseAudioContext& context, AudioBufferSourceOptions&& options)
{
    auto node = adoptRef(*new AudioBufferSourceNode(context));
    node->suspendIfNeeded();

    node->setBufferForBindings(WTF::move(options.buffer));
    node->detune().setValue(options.detune);
    node->setLoopForBindings(options.loop);
    node->setLoopEndForBindings(options.loopEnd);
    node->setLoopStartForBindings(options.loopStart);
    node->playbackRate().setValue(options.playbackRate);

    return node;
}

AudioBufferSourceNode::AudioBufferSourceNode(BaseAudioContext& context)
    : AudioScheduledSourceNode(context, NodeTypeAudioBufferSource)
    , m_detune(AudioParam::create(context, "detune"_s, 0.0, -FLT_MAX, FLT_MAX, AutomationRate::KRate, AutomationRateMode::Fixed))
    , m_playbackRate(AudioParam::create(context, "playbackRate"_s, 1.0, -FLT_MAX, FLT_MAX, AutomationRate::KRate, AutomationRateMode::Fixed))
    , m_io(BufferSourceIO::create(*this))
    , m_swift(makeUnique<AudioDSPSwiftState<AudioBufferSourceKernel>>(makeAudioBufferSourceKernel(m_detune.ptr(), m_playbackRate.ptr(), m_io.ptr())))
{
    // Default to mono.  A call to setBuffer() will set the number of output channels to that of the buffer.
    addOutput(1);

    initialize();
}

AudioBufferSourceNode::~AudioBufferSourceNode()
{
    uninitialize();
    m_io->detach();
}

void AudioBufferSourceNode::process(size_t framesToProcess)
{
    CheckedPtr firstOutput = output(0);
    Ref outputBus = firstOutput->bus();

    if (!isInitialized()) {
        outputBus->zero();
        return;
    }

    // The audio thread can't block on the GC lock, which a GC marker holds while it visits the buffer.
    if (!m_io->gcLock().tryLock()) {
        outputBus->zero();
        return;
    }
    Locker locker { AdoptLock, m_io->gcLock() };
    audioBufferSourceProcess(m_swift->kernel, outputBus.ptr(), framesToProcess);
}

ExceptionOr<void> AudioBufferSourceNode::setBufferForBindings(RefPtr<AudioBuffer>&& buffer)
{
    ASSERT(isMainThread());
    DEBUG_LOG(LOGIDENTIFIER);

    bool hasBuffer = !!buffer;
    m_io->stageBuffer(WTF::move(buffer));
    if (!audioBufferSourceSetBuffer(m_swift->kernel, hasBuffer)) {
        // The rejected buffer is not kept past the call.
        m_io->stageBuffer(nullptr);
        return Exception { ExceptionCode::InvalidStateError, "The buffer was already set"_s };
    }
    return { };
}

ExceptionOr<void> AudioBufferSourceNode::startLater(double when, double grainOffset, std::optional<double> grainDuration)
{
    ASSERT(isMainThread());
    ALWAYS_LOG(LOGIDENTIFIER, "when = ", when, ", offset = ", grainOffset, ", duration = ", grainDuration.value_or(0));

    if (m_playbackState != UNSCHEDULED_STATE)
        return Exception { ExceptionCode::InvalidStateError, "Cannot call start more than once."_s };

    if (!std::isfinite(when) || (when < 0))
        return Exception { ExceptionCode::RangeError, "when value should be positive"_s };

    if (!std::isfinite(grainOffset) || (grainOffset < 0))
        return Exception { ExceptionCode::RangeError, "offset value should be positive"_s };

    if (grainDuration && (!std::isfinite(*grainDuration) || (*grainDuration < 0)))
        return Exception { ExceptionCode::RangeError, "duration value should be positive"_s };

    protect(context())->sourceNodeWillBeginPlayback(*this);
    audioBufferSourceStartPlaying(m_swift->kernel, when, grainOffset, !!grainDuration, grainDuration.value_or(0));
    return { };
}

void AudioBufferSourceNode::setLoopForBindings(bool looping)
{
    ASSERT(isMainThread());
    m_isLooping = looping;
    audioBufferSourceSetLoop(m_swift->kernel, m_isLooping, m_loopStart, m_loopEnd);
}

void AudioBufferSourceNode::setLoopStartForBindings(double loopStart)
{
    ASSERT(isMainThread());
    m_loopStart = loopStart;
    audioBufferSourceSetLoop(m_swift->kernel, m_isLooping, m_loopStart, m_loopEnd);
}

void AudioBufferSourceNode::setLoopEndForBindings(double loopEnd)
{
    ASSERT(isMainThread());
    m_loopEnd = loopEnd;
    audioBufferSourceSetLoop(m_swift->kernel, m_isLooping, m_loopStart, m_loopEnd);
}

float AudioBufferSourceNode::noiseInjectionMultiplier() const
{
    return audioBufferSourceNoiseInjectionMultiplier(m_swift->kernel);
}

BufferSourceIO::BufferSourceIO(AudioBufferSourceNode& node)
    : m_node(&node)
{
}

BufferSourceIO::~BufferSourceIO() = default;

bool BufferSourceIO::hasFinished() const
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    return !node || node->hasFinished();
}

bool BufferSourceIO::isPlayingOrScheduled() const
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    return node && node->isPlayingOrScheduled();
}

double BufferSourceIO::contextSampleRate() const
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    return node ? static_cast<double>(node->sampleRate()) : 0;
}

unsigned BufferSourceIO::outputChannels() const
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    return node ? node->output(0)->numberOfChannels() : 0;
}

SchedulingResult BufferSourceIO::update(size_t framesToProcess, AudioBus& outputBus)
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    return node ? node->schedulingInfo(framesToProcess, outputBus) : SchedulingResult { 0, 0, 0 };
}

void BufferSourceIO::finish()
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    if (node)
        node->finish();
}

size_t BufferSourceIO::bufferLength() const
{
    return m_buffer ? m_buffer->length() : 0;
}

double BufferSourceIO::bufferSampleRate() const
{
    return m_buffer ? m_buffer->sampleRate() : 0;
}

double BufferSourceIO::bufferDuration() const
{
    return m_buffer ? m_buffer->duration() : 0;
}

unsigned BufferSourceIO::bufferChannels() const
{
    return m_buffer ? m_buffer->numberOfChannels() : 0;
}

float BufferSourceIO::bufferNoiseInjectionMultiplier() const
{
    return m_buffer ? m_buffer->noiseInjectionMultiplier() : 0;
}

void BufferSourceIO::setStartTime(double when)
{
    // If 0 is passed in for |when| or if the value is less than currentTime, then the sound will start playing immediately.
    // https://webaudio.github.io/web-audio-api/#dom-audiobuffersourcenode-start-when-offset-duration-when
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    if (node)
        node->m_startTime = std::max(when, protect(node->context())->currentTime());
}

void BufferSourceIO::markScheduled()
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    if (node)
        node->m_playbackState = AudioScheduledSourceNode::SCHEDULED_STATE;
}

void BufferSourceIO::stageBuffer(RefPtr<AudioBuffer>&& buffer)
{
    ASSERT(isMainThread());
    m_stagedBuffer = WTF::move(buffer);
}

void BufferSourceIO::installBuffer()
{
    ASSERT(isMainThread());
    if (!node())
        return;

    RefPtr buffer = std::exchange(m_stagedBuffer, nullptr);
    if (buffer) {
        // Do any necesssary re-configuration to the buffer's number of channels.
        unsigned numberOfChannels = buffer->numberOfChannels();
        RELEASE_ASSERT(numberOfChannels <= AudioContext::maxNumberOfChannels);
        for (unsigned i = 0; i < numberOfChannels; ++i)
            m_sourceChannels[i] = buffer->channelData(i)->typedSpan();
        m_sourceChannelCount = numberOfChannels;
    } else
        m_sourceChannelCount = 0;

    {
        Locker locker { m_gcLock };
        m_gcBuffer = buffer;
    }
    m_buffer = WTF::move(buffer);
}

// https://webaudio.github.io/web-audio-api/#AudioNode-actively-processing
// https://webaudio.github.io/web-audio-api/#AudioBufferSourceNode
void BufferSourceIO::updateOutputChannelCountOnMainThread()
{
    SUPPRESS_UNCOUNTED_LOCAL auto* node = this->node();
    if (!node)
        return;

    // The context must be locked since changing the buffer can re-configure the number of channels that are output.
    Locker contextLocker { node->context().graphLock() };
    RELEASE_ASSERT(protect(node->context())->isGraphOwner());

    unsigned numberOfChannels = 1;
    if (m_buffer && node->isPlayingOrScheduled())
        numberOfChannels = m_buffer->numberOfChannels();

    ASSERT(numberOfChannels <= AudioContext::maxNumberOfChannels);
    if (numberOfChannels == node->output(0)->numberOfChannels())
        return;

    protect(node->output(0))->setNumberOfChannels(numberOfChannels);
}

void BufferSourceIO::acquireBufferContent()
{
    ASSERT(isMainThread());

    // FIXME: We should implement https://www.w3.org/TR/webaudio/#acquire-the-content.
    if (RefPtr buffer = m_buffer)
        buffer->markBuffersAsNonDetachable();
}

AudioBuffer* BufferSourceIO::bufferOnMainThread() const
{
    ASSERT(isMainThread());
    return m_buffer.get();
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
