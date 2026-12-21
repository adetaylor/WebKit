/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) 2022 Apple Inc. All rights reserved.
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

#include "AudioNode.h"

#include "AudioContext.h"
#include "AudioNodeInput.h"
#include "AudioNodeOutput.h"
#include "AudioParam.h"
#include "ContextDestructionObserverInlines.h"
#include "EventTargetInterfaces.h"
#include "ExceptionOr.h"
#include "Logging.h"
#include <wtf/Atomics.h>
#include <wtf/MainThread.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/TZoneMallocInlines.h>

#if DEBUG_AUDIONODE_REFERENCES
#include <stdio.h>
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioNode);

static_assert(BaseAudioContext::maxNumberOfChannels == 32, "Update maxNumberOfChannels in NodeAPI.swift too");

String convertEnumerationToString(AudioNode::NodeType enumerationValue)
{
    static const std::array<NeverDestroyed<String>, 21> values {
        MAKE_STATIC_STRING_IMPL("NodeTypeDestination"),
        MAKE_STATIC_STRING_IMPL("NodeTypeOscillator"),
        MAKE_STATIC_STRING_IMPL("NodeTypeAudioBufferSource"),
        MAKE_STATIC_STRING_IMPL("NodeTypeMediaElementAudioSource"),
        MAKE_STATIC_STRING_IMPL("NodeTypeMediaStreamAudioDestination"),
        MAKE_STATIC_STRING_IMPL("NodeTypeMediaStreamAudioSource"),
        MAKE_STATIC_STRING_IMPL("NodeTypeJavaScript"),
        MAKE_STATIC_STRING_IMPL("NodeTypeBiquadFilter"),
        MAKE_STATIC_STRING_IMPL("NodeTypePanner"),
        MAKE_STATIC_STRING_IMPL("NodeTypeConvolver"),
        MAKE_STATIC_STRING_IMPL("NodeTypeDelay"),
        MAKE_STATIC_STRING_IMPL("NodeTypeGain"),
        MAKE_STATIC_STRING_IMPL("NodeTypeChannelSplitter"),
        MAKE_STATIC_STRING_IMPL("NodeTypeChannelMerger"),
        MAKE_STATIC_STRING_IMPL("NodeTypeAnalyser"),
        MAKE_STATIC_STRING_IMPL("NodeTypeDynamicsCompressor"),
        MAKE_STATIC_STRING_IMPL("NodeTypeWaveShaper"),
        MAKE_STATIC_STRING_IMPL("NodeTypeConstant"),
        MAKE_STATIC_STRING_IMPL("NodeTypeStereoPanner"),
        MAKE_STATIC_STRING_IMPL("NodeTypeIIRFilter"),
        MAKE_STATIC_STRING_IMPL("NodeTypeWorklet"),
    };
    static_assert(static_cast<size_t>(AudioNode::NodeTypeDestination) == 0, "AudioNode::NodeTypeDestination is not 0 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeOscillator) == 1, "AudioNode::NodeTypeOscillator is not 1 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeAudioBufferSource) == 2, "AudioNode::NodeTypeAudioBufferSource is not 2 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeMediaElementAudioSource) == 3, "AudioNode::NodeTypeMediaElementAudioSource is not 3 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeMediaStreamAudioDestination) == 4, "AudioNode::NodeTypeMediaStreamAudioDestination is not 4 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeMediaStreamAudioSource) == 5, "AudioNode::NodeTypeMediaStreamAudioSource is not 5 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeJavaScript) == 6, "AudioNode::NodeTypeJavaScript is not 6 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeBiquadFilter) == 7, "AudioNode::NodeTypeBiquadFilter is not 7 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypePanner) == 8, "AudioNode::NodeTypePanner is not 8 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeConvolver) == 9, "AudioNode::NodeTypeConvolver is not 9 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeDelay) == 10, "AudioNode::NodeTypeDelay is not 10 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeGain) == 11, "AudioNode::NodeTypeGain is not 11 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeChannelSplitter) == 12, "AudioNode::NodeTypeChannelSplitter is not 12 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeChannelMerger) == 13, "AudioNode::NodeTypeChannelMerger is not 13 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeAnalyser) == 14, "AudioNode::NodeTypeAnalyser is not 14 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeDynamicsCompressor) == 15, "AudioNode::NodeTypeDynamicsCompressor is not 15 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeWaveShaper) == 16, "AudioNode::NodeTypeWaveShaper is not 16 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeConstant) == 17, "AudioNode::NodeTypeConstant is not 17 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeStereoPanner) == 18, "AudioNode::NodeTypeStereoPanner is not 18 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeIIRFilter) == 19, "AudioNode::NodeTypeIIRFilter is not 19 as expected");
    static_assert(static_cast<size_t>(AudioNode::NodeTypeWorklet) == 20, "AudioNode::NodeTypeWorklet is not 20 as expected");

    ASSERT(static_cast<size_t>(enumerationValue) < std::size(values));
    
    return values[static_cast<size_t>(enumerationValue)];
}

auto AudioNode::toWeakOrStrongContext(BaseAudioContext& context, NodeType nodeType) -> WeakOrStrongContext
{
    // Destination nodes are owned by the BaseAudioContext so we use WeakPtr to avoid a retain cycle.
    if (nodeType == AudioNode::NodeTypeDestination)
        return WeakPtr { context, EnableWeakPtrThreadingAssertions::No }; // WebAudio code uses locking when accessing the context.
    return Ref { context };
}

AudioNode::AudioNode(BaseAudioContext& context, NodeType type)
    : m_context(toWeakOrStrongContext(context, type))
#if !RELEASE_LOG_DISABLED
    , m_logger(context.logger())
    , m_logIdentifier(context.nextAudioNodeLogIdentifier())
#endif
    , m_nodeType(type)
{
    ALWAYS_LOG(LOGIDENTIFIER);

#if DEBUG_AUDIONODE_REFERENCES
    ++s_nodeCount[type];
    if (!s_isNodeCountInitialized) {
        s_isNodeCountInitialized = true;
        atexit(AudioNode::printNodeCounts);
    }
#endif

    // AudioDestinationNodes are not constructed by JS and should not cause lazy initialization.
    if (type != NodeTypeDestination)
        context.lazyInitialize();
}

AudioNode::~AudioNode()
{
    ALWAYS_LOG(LOGIDENTIFIER);

    RELEASE_ASSERT(isMainThread());
#if DEBUG_AUDIONODE_REFERENCES
    --s_nodeCount[nodeType()];
    fprintf(stderr, "%p: %d: AudioNode::~AudioNode() %d %d\n", this, nodeType(), m_normalRefCount.load(), m_connectionRefCount.load());
#endif
}

void AudioNode::addInput()
{
    ASSERT(isMainThread());
    INFO_LOG(LOGIDENTIFIER);
    m_inputs.append(AudioNodeInput::create(this));
}

void AudioNode::addOutput(unsigned numberOfChannels)
{
    ASSERT(isMainThread());
    INFO_LOG(LOGIDENTIFIER);
    m_outputs.append(makeUnique<AudioNodeOutput>(this, numberOfChannels));
}

AudioNodeOutput* AudioNode::output(unsigned i)
{
    if (i < m_outputs.size())
        return m_outputs[i].get();
    return nullptr;
}

unsigned AudioNode::outputNumberOfChannels(unsigned outputIndex)
{
    RELEASE_ASSERT(context().isGraphOwner());
    return m_outputs[outputIndex]->numberOfChannels();
}

void AudioNode::connectOutput(unsigned outputIndex, AudioNodeInput& input)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    input.connect(output.get());
}

void AudioNode::connectOutput(unsigned outputIndex, AudioParam& param)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    param.connect(output.get());
}

bool AudioNode::isOutputConnectedTo(unsigned outputIndex, AudioNodeInput& input)
{
    RELEASE_ASSERT(context().isGraphOwner());
    return m_outputs[outputIndex]->isConnectedTo(input);
}

bool AudioNode::isOutputConnectedTo(unsigned outputIndex, AudioParam& param)
{
    RELEASE_ASSERT(context().isGraphOwner());
    return m_outputs[outputIndex]->isConnectedTo(param);
}

void AudioNode::disconnectOutput(unsigned outputIndex, AudioNodeInput& input)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    input.disconnect(output.get());
}

void AudioNode::disconnectOutput(unsigned outputIndex, AudioParam& param)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    param.disconnect(output.get());
}

void AudioNode::disconnectAllFromOutput(unsigned outputIndex)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    output->disconnectAll();
}

void AudioNode::enableOutput(unsigned outputIndex)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    output->enable();
}

void AudioNode::disableOutput(unsigned outputIndex)
{
    RELEASE_ASSERT(context().isGraphOwner());
    CheckedPtr output = m_outputs[outputIndex].get();
    output->disable();
}

void AudioNode::willConnectTo(AudioNode& destination)
{
    RELEASE_ASSERT(context().isGraphOwner());
    RefPtr audioContext = dynamicDowncast<AudioContext>(context());
    if (audioContext && &destination == &audioContext->destination() && !audioContext->destination().isConnected())
        audioContext->defaultDestinationWillBecomeConnected();
}

void AudioNode::addToTailProcessingNodes()
{
    protect(context())->addTailProcessingNode(*this);
}

void AudioNode::setOutputChannelCountUnderGraphLock(unsigned numberOfChannels)
{
    RELEASE_ASSERT(isMainThread());
    RELEASE_ASSERT(numberOfChannels && numberOfChannels <= AudioContext::maxNumberOfChannels);
    Locker locker { context().graphLock() };
    CheckedPtr output = m_outputs[0].get();
    output->setNumberOfChannels(numberOfChannels);
}

ExceptionOr<void> AudioNode::connect(AudioNode& destination, unsigned outputIndex, unsigned inputIndex)
{
    ASSERT(isMainThread());
    // connectWithLock() keeps only a checked pointer to destination; hold a reference while it connects.
    Ref protectedDestination { destination };
    Locker locker { context().graphLock() };

    ALWAYS_LOG(LOGIDENTIFIER, destination.nodeType(), ", output = ", outputIndex, ", input = ", inputIndex);
    return connectWithLock(destination, outputIndex, inputIndex);
}

ExceptionOr<void> AudioNode::connect(AudioParam& param, unsigned outputIndex)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };

    INFO_LOG(LOGIDENTIFIER, param.name(), ", output = ", outputIndex);
    return connectWithLock(param, outputIndex);
}

void AudioNode::disconnect()
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    disconnectWithLock();
}

ExceptionOr<void> AudioNode::disconnect(unsigned outputIndex)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(outputIndex);
}

ExceptionOr<void> AudioNode::disconnect(AudioNode& destinationNode)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(destinationNode);
}

ExceptionOr<void> AudioNode::disconnect(AudioNode& destinationNode, unsigned outputIndex)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(destinationNode, outputIndex);
}

ExceptionOr<void> AudioNode::disconnect(AudioNode& destinationNode, unsigned outputIndex, unsigned inputIndex)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(destinationNode, outputIndex, inputIndex);
}

ExceptionOr<void> AudioNode::disconnect(AudioParam& destinationParam)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(destinationParam);
}

ExceptionOr<void> AudioNode::disconnect(AudioParam& destinationParam, unsigned outputIndex)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };
    return disconnectWithLock(destinationParam, outputIndex);
}

ExceptionOr<void> AudioNode::setChannelCount(unsigned channelCount)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };

    ALWAYS_LOG(LOGIDENTIFIER, channelCount);
    return setChannelCountWithLock(channelCount);
}

ExceptionOr<void> AudioNode::setChannelCountMode(ChannelCountMode mode)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };

    ALWAYS_LOG(LOGIDENTIFIER, mode);
    return setChannelCountModeWithLock(mode);
}

ExceptionOr<void> AudioNode::setChannelInterpretation(ChannelInterpretation interpretation)
{
    ASSERT(isMainThread());
    Locker locker { context().graphLock() };

    ALWAYS_LOG(LOGIDENTIFIER, interpretation);
    return setChannelInterpretationWithLock(interpretation);
}

ScriptExecutionContext* AudioNode::scriptExecutionContext() const
{
    return static_cast<const ActiveDOMObject&>(context()).scriptExecutionContext();
}

void AudioNode::enableOutputsIfNecessary()
{
    Ref context = this->context();
    Locker locker { context->graphLock() };
    enableOutputsIfNecessaryWithLock();
}

void AudioNode::incrementConnectionCount()
{
    ++m_connectionRefCount;

    // See the disabling code in decrementConnectionCountWithLock() below. This handles the case where a node
    // is being re-connected after being used at least once and disconnected.
    // In this case, we need to re-enable.
    enableOutputsIfNecessary();

    {
        Locker locker { context().graphLock() };
        unmarkNodeForDeletionIfNecessary();
    }

#if DEBUG_AUDIONODE_REFERENCES
    fprintf(stderr, "%p: %d: AudioNode::incrementConnectionCount() %d %d\n", this, nodeType(), m_normalRefCount.load(), m_connectionRefCount.load());
#endif
}

void AudioNode::decrementConnectionCount()
{
    Ref context = this->context();

    // The actually work for deref happens completely within the audio context's graph lock.
    // In the case of the audio thread, we must use a tryLock to avoid glitches.
    if (auto locker = context->isAudioThread() ? Locker<RecursiveLock>::tryLock(context->graphLock()) : Locker { context->graphLock() }) {
        // This is where the real deref work happens.
        decrementConnectionCountWithLock();
    } else {
        // We were unable to get the lock, so put this in a list to finish up later.
        ASSERT(context->isAudioThread());
        context->addDeferredDecrementConnectionCount(this);
    }

    // Once AudioContext::uninitialize() is called there's no more chances for deleteMarkedNodes() to get called, so we call here.
    // We can't call in AudioContext::~AudioContext() since it will never be called as long as any AudioNode is alive
    // because AudioNodes keep a reference to the context.
    if (context->isAudioThreadFinished())
        context->deleteMarkedNodes();
}

void AudioNode::decrementConnectionRefCountForSwift()
{
    RELEASE_ASSERT(protect(context())->isGraphOwner());

    RELEASE_ASSERT(m_connectionRefCount > 0);
    --m_connectionRefCount;

#if DEBUG_AUDIONODE_REFERENCES
    fprintf(stderr, "%p: %d: AudioNode::decrementConnectionCountWithLock() %d %d\n", this, nodeType(), m_normalRefCount.load(), m_connectionRefCount.load());
#endif
}

void AudioNode::setIsInitialized(bool isInitialized)
{
    m_isInitialized = isInitialized;
}

int AudioNode::connectionRefCountUnderGraphLock() const
{
    return m_connectionRefCount;
}

void AudioNode::logDisconnectFromSwift() const
{
#if !RELEASE_LOG_DISABLED
    INFO_LOG(Logger::LogSiteIdentifier(logClassName(), "disconnect", logIdentifier()), nodeType());
#endif
}

void AudioNode::ref() const
{
    ++m_normalRefCount;

    Ref context = this->context();
    if (auto locker = context->isAudioThread() ? Locker<RecursiveLock>::tryLock(context->graphLock()) : Locker { context->graphLock() })
        const_cast<AudioNode*>(this)->unmarkNodeForDeletionIfNecessary();

#if DEBUG_AUDIONODE_REFERENCES
    fprintf(stderr, "%p: %d: AudioNode::ref() %d %d\n", this, nodeType(), m_normalRefCount.load(), m_connectionRefCount.load());
#endif
}

void AudioNode::deref() const
{
    Ref context = const_cast<BaseAudioContext&>(this->context());

    // The actual work for deref happens completely within the audio context's graph lock.
    // In the case of the audio thread, we must use a tryLock to avoid glitches.
    if (auto locker = context->isAudioThread() ? Locker<RecursiveLock>::tryLock(context->graphLock()) : Locker { context->graphLock() })
        derefWithLock();
    else {
        // We were unable to get the lock, so put this in a list to finish up later.
        ASSERT(context->isAudioThread());
        context->addDeferredDeref(this);
    }

    // Once AudioContext::uninitialize() is called there's no more chances for deleteMarkedNodes() to get called, so we call here.
    // We can't call in AudioContext::~AudioContext() since it will never be called as long as any AudioNode is alive
    // because AudioNodes keep a reference to the context.
    if (context->isAudioThreadFinished())
        context->deleteMarkedNodes();
}

void AudioNode::decrementNormalRefCountForSwift() const
{
    RELEASE_ASSERT(protect(context())->isGraphOwner());

    RELEASE_ASSERT(m_normalRefCount > 0);
    --m_normalRefCount;

#if DEBUG_AUDIONODE_REFERENCES
    fprintf(stderr, "%p: %d: AudioNode::deref() %d %d\n", this, nodeType(), m_normalRefCount.load(), m_connectionRefCount.load());
#endif
}

#if DEBUG_AUDIONODE_REFERENCES

bool AudioNode::s_isNodeCountInitialized = false;
int AudioNode::s_nodeCount[NodeTypeLast + 1];

void AudioNode::printNodeCounts()
{
    fprintf(stderr, "\n\n");
    fprintf(stderr, "===========================\n");
    fprintf(stderr, "AudioNode: reference counts\n");
    fprintf(stderr, "===========================\n");

    for (unsigned i = 0; i <= NodeTypeLast; ++i)
        fprintf(stderr, "%d: %d\n", i, s_nodeCount[i]);

    fprintf(stderr, "===========================\n\n\n");
}

#endif // DEBUG_AUDIONODE_REFERENCES

#if !RELEASE_LOG_DISABLED
WTFLogChannel& AudioNode::logChannel() const
{
    return LogMedia;
}
#endif

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
