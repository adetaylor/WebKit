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

#include "AudioBasicProcessorNode.h"

#include "AudioBus.h"
#include "AudioContext.h"
#include "AudioNodeInput.h"
#include "AudioNodeOutput.h"
#include "WebCore-Swift.h"
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioBasicProcessorNode);

AudioBasicProcessorNode::AudioBasicProcessorNode(BaseAudioContext& context, NodeType type)
    : AudioNode(context, type)
{
    addInput();
    addOutput(1);

    // The subclass must create m_swiftProcessor.
}

AudioBasicProcessorNode::~AudioBasicProcessorNode() = default;

void AudioBasicProcessorNode::setProcessorInitialized(bool initialized)
{
    ASSERT(hasProcessor());
    if (initialized)
        audioProcessorInitialize(m_swiftProcessor->kernel);
    else
        audioProcessorUninitialize(m_swiftProcessor->kernel);
}

unsigned AudioBasicProcessorNode::processorNumberOfChannels() const
{
    return audioProcessorNumberOfChannels(m_swiftProcessor->kernel);
}

bool AudioBasicProcessorNode::hasProcessor() const
{
    return !!m_swiftProcessor;
}

void AudioBasicProcessorNode::process(size_t framesToProcess)
{
    CheckedPtr firstOutput = output(0);
    Ref destinationBus = firstOutput->bus();

    if (!isInitialized() || !hasProcessor() || processorNumberOfChannels() != numberOfChannels())
        destinationBus->zero();
    else {
        CheckedPtr firstInput = input(0);
        Ref sourceBus = firstInput->bus();

        // FIXME: if we take "tail time" into account, then we can avoid calling audioProcessorProcess() once the tail dies down.
        if (!firstInput->isConnected())
            sourceBus->zero();

        audioProcessorProcess(m_swiftProcessor->kernel, sourceBus.ptr(), destinationBus.ptr(), framesToProcess);
    }
}

void AudioBasicProcessorNode::processOnlyAudioParams(size_t framesToProcess)
{
    if (!isInitialized() || !hasProcessor())
        return;

    audioProcessorProcessOnlyAudioParams(m_swiftProcessor->kernel, framesToProcess);
}

// As soon as we know the channel count of our input, we can lazily initialize.
// Sometimes this may be called more than once with different channel counts, in which case we must safely
// uninitialize and then re-initialize with the new channel count.
void AudioBasicProcessorNode::checkNumberOfChannelsForInput(AudioNodeInput* input)
{
    RELEASE_ASSERT(protect(context())->isAudioThread() && protect(context())->isGraphOwner());
    
    ASSERT(input == this->input(0));
    if (input != this->input(0))
        return;

    ASSERT(hasProcessor());
    if (!hasProcessor())
        return;

    unsigned numberOfChannels = input->numberOfChannels();
    
    if (isInitialized() && numberOfChannels != output(0)->numberOfChannels()) {
        // We're already initialized but the channel count has changed.
        uninitialize();
    }
    
    if (!isInitialized()) {
        // This will propagate the channel count to any nodes connected further down the chain...
        protect(output(0))->setNumberOfChannels(numberOfChannels);

        // Re-initialize the processor with the new channel count.
        audioProcessorSetNumberOfChannels(m_swiftProcessor->kernel, numberOfChannels);
        initialize();
    }

    AudioNode::checkNumberOfChannelsForInput(input);
}

unsigned AudioBasicProcessorNode::numberOfChannels()
{
    return output(0)->numberOfChannels();
}

double AudioBasicProcessorNode::tailTime() const
{
    return audioProcessorTailTime(m_swiftProcessor->kernel);
}

double AudioBasicProcessorNode::latencyTime() const
{
    return audioProcessorLatencyTime(m_swiftProcessor->kernel);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
