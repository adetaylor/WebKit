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

#include "AudioBus.h"
#include "AudioNode.h"
#include "AudioNodeOutput.h"
#include "AudioSummingJunction.h"
#include "BaseAudioContext.h"
#include <wtf/CheckedPtr.h>
#include <wtf/HashSet.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/WeakPtr.h>

namespace WebCore {

class AudioNode;
class AudioNodeOutput;

// What pull() reads of the input and its node to choose how to render.
struct AudioNodeInputRenderState {
    unsigned numberOfRenderingConnections;
    ChannelCountMode channelCountMode;
    ChannelInterpretation channelInterpretation;
};

// An AudioNodeInput represents an input to an AudioNode and can be connected from one or more AudioNodeOutputs.
// In the case of multiple connections, the input will act as a unity-gain summing junction, mixing all the outputs.
// The number of channels of the input's bus is the maximum of the number of channels of all its connections.

class SWIFT_PRIVATE_FILEID("WebCore/NodeAPI.swift") AudioNodeInput final : public AudioSummingJunction, public ThreadSafeRefCounted<AudioNodeInput> {
    WTF_MAKE_NONCOPYABLE(AudioNodeInput);
    WTF_MAKE_TZONE_ALLOCATED(AudioNodeInput);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioNodeInput);
public:
    NODELETE static Ref<AudioNodeInput> create(AudioNode*);
    // FIXME: Declared out of line so that the destructor, not didUpdate (which Swift implements), is the key function.
    // Otherwise the link fails with an undefined typeinfo for AudioSummingJunction, referenced from NodeAPI.swift.o.
    ~AudioNodeInput() override;

    // AudioSummingJunction
    SWIFT_UNSAFE bool canUpdateState() override { return !node()->isMarkedForDeletion(); }
    SWIFT_UNSAFE void didUpdate() override;

    // Can be called from any thread.
    AudioNode* node() const { return m_node.get(); }

    // Must be called with the context's graph lock.
    // Checks only this context's lock, not the output's node's: SWIFT_UNSAFE; Swift connects through AudioNode::connectOutput.
    SWIFT_UNSAFE void connect(AudioNodeOutput*);
    SWIFT_UNSAFE void disconnect(AudioNodeOutput*);

    // disable() will take the output out of the active connections list and set aside in a disabled list.
    // enable() will put the output back into the active connections list.
    // Must be called with the context's graph lock.
    // Whether the output is in the disabled list is only an ASSERT.
    SWIFT_UNSAFE void enable(AudioNodeOutput*);
    SWIFT_UNSAFE void disable(AudioNodeOutput*);

    // pull() processes all of the AudioNodes connected to us.
    // In the case of multiple connections it sums the result into an internal summing bus.
    // In the single connection case, it allows in-place processing where possible using inPlaceBus.
    // It returns the bus which it rendered into, returning inPlaceBus if in-place processing was performed.
    // Called from context's audio thread.
    SWIFT_UNSAFE AudioBus& pull(AudioBus* inPlaceBus, size_t framesToProcess);
    // pull() less its result, implemented in Swift (RenderPath.swift).
    // FIXME: Swift cannot implement a member that returns a foreign reference type without
    // SWIFT_RETURNS_RETAINED ("which is not yet supported").
    SWIFT_UNSAFE void pullConnections(AudioNodeInputRenderState, AudioBus* inPlaceBus, size_t framesToProcess);

    // bus() contains the rendered audio after pull() has been called for each time quantum.
    // Called from context's audio thread.
    SWIFT_UNSAFE NODELETE AudioBus& bus() LIFETIME_BOUND;
    // The bus pull() rendered into, chosen by the state pull() branched on rather than by what the input reads now.
    SWIFT_UNSAFE ALWAYS_INLINE AudioBus& renderedBus(AudioNodeInputRenderState);

    // FIXME: (rdar://192678485) Swift reaches the uniquely owned AudioNodeOutput only through unsafe pointers, so the
    // input calls its AudioNodeOutput::pull: pullRenderingOutput is that of the rendering output at the index. Audio
    // thread.
    SWIFT_UNSAFE ALWAYS_INLINE void pullRenderingOutput(unsigned, AudioBus* inPlaceBus, size_t framesToProcess);
    // FIXME: (rdar://191135319) Swift retains a reference it holds across a second C++ call, so pull() reads the input's
    // state in one call and reaches the summing bus through these.
    SWIFT_UNSAFE ALWAYS_INLINE AudioNodeInputRenderState renderState();
    SWIFT_UNSAFE ALWAYS_INLINE void zeroInternalSummingBus();
    SWIFT_UNSAFE ALWAYS_INLINE void sumRenderingOutput(unsigned, ChannelInterpretation);

    // updateInternalBus() updates m_internalSummingBus appropriately for the number of channels.
    // This must be called when we own the context's graph lock in the audio thread at the very start or end of the render quantum.
    SWIFT_UNSAFE void updateInternalBus();

    // The number of channels of the connection with the largest number of channels.
    SWIFT_UNSAFE unsigned numberOfChannels() const;
    
private:
    explicit AudioNodeInput(AudioNode*);

    // FIXME: DisableMallocRestrictionsForCurrentThreadScope (wtf/MallocCommon.h:83) has deleted copy and move constructors,
    // so Swift does not import it, and reallocateInternalSummingBus stays C++.
    SWIFT_UNSAFE void reallocateInternalSummingBus(unsigned numberOfChannels);

    WeakPtr<AudioNode, WeakPtrImplWithEventTargetData> m_node;

    // m_disabledOutputs contains the AudioNodeOutputs which are disabled (will not be processed) by the audio graph rendering.
    // But, from JavaScript's perspective, these outputs are still connected to us.
    // Generally, these represent disabled connections from "notes" which have finished playing but are not yet garbage collected.
    HashSet<AudioNodeOutput*> m_disabledOutputs;

    Ref<AudioBus> m_internalSummingBus;
} SWIFT_SHARED_REFERENCE(.swiftRef, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

// Inline so Swift can inline them.
inline AudioBus& AudioNodeInput::bus() LIFETIME_BOUND
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    // Handle single connection specially to allow for in-place processing.
    if (numberOfRenderingConnections() == 1 && node()->channelCountMode() == ChannelCountMode::Max)
        SUPPRESS_UNCHECKED_ARG return renderingOutput(0)->bus();

    // Multiple connections case or complex ChannelCountMode (or no connections).
    return m_internalSummingBus;
}

ALWAYS_INLINE AudioBus& AudioNodeInput::renderedBus(AudioNodeInputRenderState state)
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    if (state.numberOfRenderingConnections == 1 && state.channelCountMode == ChannelCountMode::Max)
        SUPPRESS_UNCHECKED_ARG return renderingOutput(0)->bus();

    return m_internalSummingBus;
}

ALWAYS_INLINE void AudioNodeInput::pullRenderingOutput(unsigned i, AudioBus* inPlaceBus, size_t framesToProcess)
{
    SUPPRESS_UNCHECKED_ARG renderingOutput(i)->pull(inPlaceBus, framesToProcess);
}

ALWAYS_INLINE AudioNodeInputRenderState AudioNodeInput::renderState()
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    // Only the audio thread changes the rendering connections, in its pre- and post-render tasks.
    return { numberOfRenderingConnections(), node()->channelCountMode(), node()->channelInterpretation() };
}

ALWAYS_INLINE void AudioNodeInput::zeroInternalSummingBus()
{
    m_internalSummingBus->zero();
}

ALWAYS_INLINE void AudioNodeInput::sumRenderingOutput(unsigned i, ChannelInterpretation interpretation)
{
    SUPPRESS_UNCHECKED_ARG m_internalSummingBus->sumFrom(renderingOutput(i)->bus(), interpretation);
}

ALWAYS_INLINE AudioNodeContextTime AudioNode::contextTime() const
{
    auto& context = this->context();
    return { context.currentTime(), context.currentSampleFrame(), context.sampleRate() };
}

ALWAYS_INLINE AudioNodeInput& AudioNode::inputAt(unsigned i)
{
    return m_inputs[i].get();
}

ALWAYS_INLINE AudioBus& AudioNode::inputBus(unsigned i)
{
    return inputAt(i).bus();
}

ALWAYS_INLINE AudioBus& AudioNode::inputRenderedBus(unsigned i, AudioNodeInputRenderState state)
{
    return inputAt(i).renderedBus(state);
}

} // namespace WebCore
