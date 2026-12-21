/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) 2016-2020 Apple Inc. All rights reserved.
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

#include "ConvolverNode.h"

#include "AudioBuffer.h"
#include "AudioNodeInput.h"
#include "AudioNodeOutput.h"
#include "AudioUtilities.h"
#include "ExceptionCode.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/TypedArrays.h>
#include <bit>
#include <wtf/TZoneMallocInlines.h>

// Note about empirical tuning:
// The maximum FFT size affects reverb performance and accuracy.
// If the reverb is single-threaded and processes entirely in the real-time audio thread,
// it's important not to make this too high.  In this case 8192 is a good value.
// But, the Reverb object is multi-threaded, so we want this as high as possible without losing too much accuracy.
// Very large FFTs will have worse phase errors. Given these constraints 32768 is a good compromise.
constexpr size_t MaxFFTSize = 32768;

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(ConvolverNode);

ExceptionOr<Ref<ConvolverNode>> ConvolverNode::create(BaseAudioContext& context, ConvolverOptions&& options)
{
    auto node = adoptRef(*new ConvolverNode(context));

    auto result = node->handleAudioNodeOptions(options, { 2, ChannelCountMode::ClampedMax, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    node->setNormalizeForBindings(!options.disableNormalization);

    result = node->setBufferForBindings(WTF::move(options.buffer));
    if (result.hasException())
        return result.releaseException();

    return node;
}

ConvolverNode::ConvolverNode(BaseAudioContext& context)
    : AudioNode(context, NodeTypeConvolver)
    , m_swift(makeUnique<AudioDSPSwiftState<ConvolverKernel>>(makeConvolverKernel()))
{
    addInput();
    addOutput(1);
    
    initialize();
}

ConvolverNode::~ConvolverNode()
{
    uninitialize();
}

void ConvolverNode::process(size_t framesToProcess)
{
    CheckedPtr firstOutput = output(0);
    Ref outputBus = firstOutput->bus();

    // Note that we can handle the case where nothing is connected to the input, in which case we'll just feed silence into the convolver.
    // FIXME: If we wanted to get fancy we could try to factor in the 'tail time' and stop processing once the tail dies down if
    // we keep getting fed silence.
    if (!isInitialized() || !convolverProcess(m_swift->kernel, protect(input(0)->bus()).ptr(), outputBus.ptr(), framesToProcess))
        outputBus->zero();
}

ExceptionOr<void> ConvolverNode::setBufferForBindings(RefPtr<AudioBuffer>&& buffer)
{
    ASSERT(isMainThread());

    if (!buffer) {
        convolverClearBuffer(m_swift->kernel);
        m_buffer = nullptr;
        return { };
    }

    unsigned numberOfChannels = buffer->numberOfChannels();
    size_t bufferLength = buffer->length();

    if (auto check = checkBuffer(buffer->sampleRate(), protect(context())->sampleRate(), numberOfChannels); check.hasException())
        return check.releaseException();

    // Wrap the AudioBuffer by an AudioBus. It's an efficient pointer set and not a memcpySpan().
    // This memory is simply used in the Reverb constructor and no reference to it is kept for later use in that class.
    auto bufferBus = AudioBus::create(numberOfChannels, bufferLength, false);
    std::array<intptr_t, 4> alignments { };
    for (unsigned i = 0; i < numberOfChannels; ++i) {
        bufferBus->setChannelMemory(i, buffer->channelData(i)->typedMutableSpan().first(bufferLength));
        alignments[i] = (std::bit_cast<uintptr_t>(buffer->channelData(i)->typedMutableSpan().data()) / sizeof(float)) % 4;
    }

    bufferBus->setSampleRate(buffer->sampleRate());

    // Create the reverb with the given impulse response.
    bool useBackgroundThreads = !protect(context())->isOfflineContext();
    convolverPrepareBuffer(m_swift->kernel, bufferBus.ptr(), alignments[0], alignments[1], alignments[2], alignments[3], AudioUtilities::renderQuantumSize, MaxFFTSize, useBackgroundThreads, m_normalize);

    {
        // The context must be locked since changing the buffer can re-configure the number of channels that are output.
        Locker contextLocker { context().graphLock() };

        // Synchronize with process().
        convolverInstallBuffer(m_swift->kernel);
        m_buffer = WTF::move(buffer);

        // This will propagate the channel count to any nodes connected further downstream in the graph.
        protect(output(0))->setNumberOfChannels(outputChannelsFor(protect(input(0))->numberOfChannels(), m_buffer->numberOfChannels()));
    }

    return { };
}

NODELETE AudioBuffer* ConvolverNode::bufferForBindings() WTF_IGNORES_THREAD_SAFETY_ANALYSIS
{
    ASSERT(isMainThread());
    return m_buffer.get();
}

double ConvolverNode::tailTime() const
{
    ASSERT(context().isAudioThread());
    return convolverTailTime(m_swift->kernel, sampleRate());
}

double ConvolverNode::latencyTime() const
{
    ASSERT(context().isAudioThread());
    return convolverLatencyTime(m_swift->kernel, sampleRate());
}

void ConvolverNode::checkNumberOfChannelsForInput(AudioNodeInput* input)
{
    convolverNodeCheckNumberOfChannelsForInput(m_swift->kernel, this, input);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
