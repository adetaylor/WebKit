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

// An AudioNodeInput represents an input to an AudioNode and can be connected from one or more AudioNodeOutputs.
// In the case of multiple connections, the input will act as a unity-gain summing junction, mixing all the outputs.
// The number of channels of the input's bus is the maximum of the number of channels of all its connections.

class SWIFT_PRIVATE_FILEID("WebCore/NodeAPI.swift") AudioNodeInput final : public AudioSummingJunction, public ThreadSafeRefCounted<AudioNodeInput> {
    WTF_MAKE_NONCOPYABLE(AudioNodeInput);
    WTF_MAKE_TZONE_ALLOCATED(AudioNodeInput);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioNodeInput);
public:
    NODELETE static Ref<AudioNodeInput> create(AudioNode*);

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

    // bus() contains the rendered audio after pull() has been called for each time quantum.
    // Called from context's audio thread.
    SWIFT_UNSAFE NODELETE AudioBus& bus();

    // FIXME: (rdar://192678485) Swift does not import the uniquely owned AudioNodeOutput, so AudioNodeOutput::pull is split over the input.
    // renderingOutputNode/Bus are output(i)->node() and ->bus(); setRenderingOutputInPlaceBus is pull's isInPlace test
    // and m_inPlaceBus store. All audio thread, so SWIFT_UNSAFE.
    SWIFT_UNSAFE AudioNode& renderingOutputNode(unsigned);
    SWIFT_UNSAFE AudioBus& renderingOutputBus(unsigned);
    SWIFT_UNSAFE void setRenderingOutputInPlaceBus(unsigned, AudioBus*);
    SWIFT_UNSAFE NODELETE AudioBus& internalSummingBus();

    // updateInternalBus() updates m_internalSummingBus appropriately for the number of channels.
    // This must be called when we own the context's graph lock in the audio thread at the very start or end of the render quantum.
    SWIFT_UNSAFE void updateInternalBus();

    // The number of channels of the connection with the largest number of channels.
    SWIFT_UNSAFE unsigned numberOfChannels() const;
    
private:
    explicit AudioNodeInput(AudioNode*);

    WeakPtr<AudioNode, WeakPtrImplWithEventTargetData> m_node;

    // m_disabledOutputs contains the AudioNodeOutputs which are disabled (will not be processed) by the audio graph rendering.
    // But, from JavaScript's perspective, these outputs are still connected to us.
    // Generally, these represent disabled connections from "notes" which have finished playing but are not yet garbage collected.
    HashSet<AudioNodeOutput*> m_disabledOutputs;

    // Called from context's audio thread.
    void sumAllConnections(AudioBus& summingBus, size_t framesToProcess);

    Ref<AudioBus> m_internalSummingBus;
} SWIFT_SHARED_REFERENCE(.swiftRef, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

// Inline so Swift can inline them.
inline AudioBus& AudioNodeInput::bus()
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    // Handle single connection specially to allow for in-place processing.
    if (numberOfRenderingConnections() == 1 && node()->channelCountMode() == ChannelCountMode::Max)
        SUPPRESS_UNCHECKED_ARG return renderingOutput(0)->bus();

    // Multiple connections case or complex ChannelCountMode (or no connections).
    return m_internalSummingBus;
}

inline AudioBus& AudioNodeInput::internalSummingBus()
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    return m_internalSummingBus;
}

inline AudioNode& AudioNodeInput::renderingOutputNode(unsigned i)
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    return *renderingOutput(i)->node();
}

inline AudioBus& AudioNodeInput::renderingOutputBus(unsigned i)
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    return renderingOutput(i)->bus();
}

inline void AudioNodeInput::setRenderingOutputInPlaceBus(unsigned i, AudioBus* inPlaceBus)
{
    ASSERT(context());
    ASSERT_WITH_SECURITY_IMPLICATION(context()->isAudioThread());

    CheckedPtr output = renderingOutput(i);
    ASSERT(output->renderingFanOutCount() > 0 || output->renderingParamFanOutCount() > 0);

    bool isInPlace = inPlaceBus && inPlaceBus->numberOfChannels() == output->numberOfChannels() && (output->renderingFanOutCount() + output->renderingParamFanOutCount()) == 1;

    output->m_inPlaceBus = isInPlace ? inPlaceBus : nullptr;
}

} // namespace WebCore
