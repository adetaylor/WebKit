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
#include "ChannelCountMode.h"
#include "ChannelInterpretation.h"
#include "EventTarget.h"
#include "EventTargetInterfaces.h"
#include "ExceptionOr.h"
#include <wtf/CheckedRef.h>
#include <wtf/Forward.h>
#include <wtf/LoggerHelper.h>

#define DEBUG_AUDIONODE_REFERENCES 0

namespace WebCore {

class AudioNodeInput;
class AudioNodeOutput;
class AudioParam;
class BaseAudioContext;
struct AudioNodeOptions;
template<typename> class ExceptionOr;

enum class NoiseInjectionPolicy : uint8_t;

// An AudioNode is the basic building block for handling audio within an AudioContext.
// It may be an audio source, an intermediate processing module, or an audio destination.
// Each AudioNode can have inputs and/or outputs. An AudioSourceNode has no inputs and a single output.
// An AudioDestinationNode has one input and no outputs and represents the final destination to the audio hardware.
// Most processing nodes such as filters will have one input and one output, although multiple inputs and outputs are possible.

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so its signatures name this alias.
using AudioNodeExceptionOrVoid = ExceptionOr<void>;

class SWIFT_PRIVATE_FILEID("WebCore/NodeAPI.swift") WEBCORE_EXPORT AudioNode
    : public EventTarget
    , public CanMakeThreadSafeCheckedPtr<AudioNode>
#if !RELEASE_LOG_DISABLED
    , private LoggerHelper
#endif
{
    WTF_MAKE_NONCOPYABLE(AudioNode);
    WTF_MAKE_TZONE_ALLOCATED(AudioNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioNode);
public:
    enum NodeType {
        NodeTypeDestination,
        NodeTypeOscillator,
        NodeTypeAudioBufferSource,
        NodeTypeMediaElementAudioSource,
        NodeTypeMediaStreamAudioDestination,
        NodeTypeMediaStreamAudioSource,
        NodeTypeJavaScript,
        NodeTypeBiquadFilter,
        NodeTypePanner,
        NodeTypeConvolver,
        NodeTypeDelay,
        NodeTypeGain,
        NodeTypeChannelSplitter,
        NodeTypeChannelMerger,
        NodeTypeAnalyser,
        NodeTypeDynamicsCompressor,
        NodeTypeWaveShaper,
        NodeTypeConstant,
        NodeTypeStereoPanner,
        NodeTypeIIRFilter,
        NodeTypeWorklet,
        NodeTypeLast = NodeTypeWorklet
    };

    AudioNode(BaseAudioContext&, NodeType);
    virtual ~AudioNode();

    // Defined in BaseAudioContext.h, which this header cannot include.
    inline BaseAudioContext& context();
    inline const BaseAudioContext& context() const;

    NodeType nodeType() const { return m_nodeType; }

    // Can be called from main thread or context's audio thread.
    SWIFT_UNSAFE virtual void ref() const;
    SWIFT_UNSAFE virtual void deref() const;
    SWIFT_UNSAFE void incrementConnectionCount();
    SWIFT_UNSAFE void decrementConnectionCount();

    // Can be called from main thread or context's audio thread.  It must be called while the context's graph lock is held.
    SWIFT_UNSAFE void decrementConnectionCountWithLock();
    SWIFT_UNSAFE void derefWithLock() const;

    // FIXME: (rdar://192678485) Swift does not import the uniquely owned AudioNodeOutput, so outputBus is output(i)->bus().
    // What the Swift render path reads and writes of the node: the two times processIfNecessary keeps, and pullInputs,
    // public because the Swift processIfNecessary calls the virtual. All audio thread, so SWIFT_UNSAFE.
    SWIFT_UNSAFE double lastProcessingTime() const { return m_lastProcessingTime; }
    SWIFT_UNSAFE void setLastProcessingTime(double time) { m_lastProcessingTime = time; }
    SWIFT_UNSAFE void setLastNonSilentTime(double time) { m_lastNonSilentTime = time; }
    // Defined in AudioNodeOutput.h, which includes this header.
    SWIFT_UNSAFE inline AudioBus& outputBus(unsigned);
    SWIFT_UNSAFE virtual void pullInputs(size_t framesToProcess);

    // The AudioNodeInput(s) (if any) will already have their input data available when process() is called.
    // Subclasses will take this input data and put the results in the AudioBus(s) of its AudioNodeOutput(s) (if any).
    // Called from context's audio thread.
    SWIFT_UNSAFE virtual void process(size_t framesToProcess) = 0;

    // Like process(), but only causes the automations to process; the
    // normal processing of the node is bypassed. By default, we assume
    // no AudioParams need to be updated.
    SWIFT_UNSAFE virtual void processOnlyAudioParams(size_t) { }

    // No significant resources should be allocated until initialize() is called.
    // Processing may not occur until a node is initialized.
    SWIFT_UNSAFE virtual void initialize();
    SWIFT_UNSAFE virtual void uninitialize();

    bool isInitialized() const { return m_isInitialized; }

    unsigned numberOfInputs() const { return m_inputs.size(); }
    unsigned numberOfOutputs() const { return m_outputs.size(); }

    NODELETE AudioNodeInput* input(unsigned);
    NODELETE AudioNodeOutput* output(unsigned);

    // Called from main thread by corresponding JavaScript methods.
    ExceptionOr<void> connect(AudioNode&, unsigned outputIndex, unsigned inputIndex);
    ExceptionOr<void> connect(AudioParam&, unsigned outputIndex);

    void disconnect();
    ExceptionOr<void> disconnect(unsigned output);
    ExceptionOr<void> disconnect(AudioNode& destinationNode);
    ExceptionOr<void> disconnect(AudioNode& destinationNode, unsigned output);
    ExceptionOr<void> disconnect(AudioNode& destinationNode, unsigned output, unsigned input);
    ExceptionOr<void> disconnect(AudioParam& destinationParam);
    ExceptionOr<void> disconnect(AudioParam& destinationParam, unsigned output);

    // The bodies of connect(), disconnect(), the channel setters and enableOutputsIfNecessary(), implemented in Swift.
    // Each runs with the context's graph lock held: only its C++ forwarder above calls it, after taking the lock.
    // FIXME: Move taking the graph lock to Swift when the graph lock and its deferred deletion move to Swift.
    SWIFT_UNSAFE AudioNodeExceptionOrVoid connectWithLock(AudioNode&, unsigned outputIndex, unsigned inputIndex);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid connectWithLock(AudioParam&, unsigned outputIndex);
    SWIFT_UNSAFE void disconnectWithLock();
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(unsigned outputIndex);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(AudioNode& destinationNode);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(AudioNode& destinationNode, unsigned outputIndex);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(AudioNode& destinationNode, unsigned outputIndex, unsigned inputIndex);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(AudioParam& destinationParam);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid disconnectWithLock(AudioParam& destinationParam, unsigned outputIndex);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid setChannelCountWithLock(unsigned);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid setChannelCountModeWithLock(ChannelCountMode);
    SWIFT_UNSAFE AudioNodeExceptionOrVoid setChannelInterpretationWithLock(ChannelInterpretation);
    SWIFT_UNSAFE void enableOutputsIfNecessaryWithLock();

    // FIXME: (rdar://192678485) Swift does not import the uniquely owned AudioNodeOutput, so it reaches the outputs through these.
    // Each traps unless the caller holds the context's graph lock.
    unsigned outputNumberOfChannels(unsigned outputIndex);
    void connectOutput(unsigned outputIndex, AudioNodeInput&);
    void connectOutput(unsigned outputIndex, AudioParam&);
    bool isOutputConnectedTo(unsigned outputIndex, AudioNodeInput&);
    bool isOutputConnectedTo(unsigned outputIndex, AudioParam&);
    void disconnectOutput(unsigned outputIndex, AudioNodeInput&);
    void disconnectOutput(unsigned outputIndex, AudioParam&);
    void disconnectAllFromOutput(unsigned outputIndex);
    void enableOutput(unsigned outputIndex);

    // Tells the context when this node is about to make the first connection to its default destination. Traps unless
    // the caller holds the context's graph lock.
    void willConnectTo(AudioNode& destination);

    // Queues this node for tail processing in its own context. Traps unless the caller holds the graph lock.
    void addToTailProcessingNodes();

    // Swift does not import the std::atomic connection count, so enableOutputsIfNecessaryWithLock() reads it here.
    int connectionRefCount() const { return m_connectionRefCount; }

    // Sets output 0's channel count. Main thread only; takes the context's graph lock, which may already be held.
    // FIXME: Move taking the graph lock to Swift when the graph lock and its deferred deletion move to Swift.
    void setOutputChannelCountUnderGraphLock(unsigned numberOfChannels);

    virtual float sampleRate() const;

    // processIfNecessary() is called by our output(s) when the rendering graph needs this AudioNode to process.
    // This method ensures that the AudioNode will only process once per rendering time quantum even if it's called repeatedly.
    // This handles the case of "fanout" where an output is connected to multiple AudioNode inputs.
    // Called from context's audio thread.
    SWIFT_UNSAFE void processIfNecessary(size_t framesToProcess);

    // Called when a new connection has been made to one of our inputs or the connection number of channels has changed.
    // This potentially gives us enough information to perform a lazy initialization or, if necessary, a re-initialization.
    // Called from main thread.
    SWIFT_UNSAFE virtual void checkNumberOfChannelsForInput(AudioNodeInput*);

#if DEBUG_AUDIONODE_REFERENCES
    static void printNodeCounts();
#endif

    SWIFT_UNSAFE bool isMarkedForDeletion() const { return m_isMarkedForDeletion; }
    SWIFT_UNSAFE void clearIsMarkedForDeletion() { m_isMarkedForDeletion = false; }
    bool hasReferences() const { return m_normalRefCount || m_connectionRefCount; }

    // tailTime() is the length of time (not counting latency time) where non-zero output may occur after continuous silent input.
    SWIFT_UNSAFE virtual double tailTime() const = 0;
    // latencyTime() is the length of time it takes for non-zero output to appear after non-zero input is provided. This only applies to
    // processing delay which is an artifact of the processing algorithm chosen and is *not* part of the intrinsic desired effect. For 
    // example, a "delay" effect is expected to delay the signal, and thus would not be considered latency.
    SWIFT_UNSAFE virtual double latencyTime() const = 0;

    // True if the node has a tail time or latency time that requires
    // special tail processing to behave properly. Ideally, this can be
    // checked using tailTime and latencyTime, but these aren't
    // available on the main thread, and the tail processing check can
    // happen on the main thread.
    virtual bool requiresTailProcessing() const = 0;

    virtual bool isAudioScheduledSourceNode() const { return false; }

    // propagatesSilence() should return true if the node will generate silent output when given silent input. By default, AudioNode
    // will take tailTime() and latencyTime() into account when determining whether the node will propagate silence.
    SWIFT_UNSAFE virtual bool propagatesSilence() const;
    SWIFT_UNSAFE NODELETE bool inputsAreSilent();
    SWIFT_UNSAFE void silenceOutputs();

    SWIFT_UNSAFE void enableOutputsIfNecessary();
    SWIFT_UNSAFE void disableOutputsIfNecessary();
    void disableOutputs();

    unsigned channelCount() const { return m_channelCount; }
    virtual ExceptionOr<void> setChannelCount(unsigned);

    ChannelCountMode channelCountMode() const { return m_channelCountMode; }
    virtual ExceptionOr<void> setChannelCountMode(ChannelCountMode);

    ChannelInterpretation channelInterpretation() const { return m_channelInterpretation; }
    virtual ExceptionOr<void> setChannelInterpretation(ChannelInterpretation);

    bool isFinishedSourceNode() const { return m_isFinishedSourceNode; }
    SWIFT_UNSAFE void setIsFinishedSourceNode() { m_isFinishedSourceNode = true; }

    // Flag indicating the node is in the context's m_tailProcessingNodes or m_finishTailProcessingNodes.
    // We rely on this flag to avoid unnecessary linear searches in those vectors.
    bool isTailProcessing() const { return m_isTailProcessing; }
    SWIFT_UNSAFE void setIsTailProcessing(bool isTailProcessing) { m_isTailProcessing = isTailProcessing; }

    OptionSet<NoiseInjectionPolicy> noiseInjectionPolicies() const;
    virtual float noiseInjectionMultiplier() const { return 0; }

protected:
    // Inputs and outputs must be created before the AudioNode is initialized.
    void addInput();
    void addOutput(unsigned numberOfChannels);

    void markNodeForDeletionIfNecessary();
    void unmarkNodeForDeletionIfNecessary();

    struct DefaultAudioNodeOptions {
        unsigned channelCount;
        ChannelCountMode channelCountMode;
        ChannelInterpretation channelInterpretation;
    };

    ExceptionOr<void> handleAudioNodeOptions(const AudioNodeOptions&, const DefaultAudioNodeOptions&);
    

    // Force all inputs to take any channel interpretation changes into account.
    void updateChannelsForInputs();

#if !RELEASE_LOG_DISABLED
    const Logger& logger() const final { return m_logger.get(); }
    uint64_t logIdentifier() const final { return m_logIdentifier; }
    ASCIILiteral logClassName() const final { return "AudioNode"_s; }
    NODELETE WTFLogChannel& logChannel() const final;
#endif

    NODELETE void initializeDefaultNodeOptions(unsigned count, ChannelCountMode, ChannelInterpretation);

    virtual void updatePullStatus() { }

private:
    using WeakOrStrongContext = Variant<Ref<BaseAudioContext>, WeakPtr<BaseAudioContext, WeakPtrImplWithEventTargetData>>;
    static WeakOrStrongContext toWeakOrStrongContext(BaseAudioContext&, NodeType);

    // EventTarget
    enum EventTargetInterfaceType eventTargetInterface() const override;
    ScriptExecutionContext* scriptExecutionContext() const final;

    WeakOrStrongContext m_context;

    Vector<Ref<AudioNodeInput>> m_inputs;
    Vector<std::unique_ptr<AudioNodeOutput>> m_outputs;

    double m_lastProcessingTime { -1 };
    double m_lastNonSilentTime { -1 };

#if DEBUG_AUDIONODE_REFERENCES
    static bool s_isNodeCountInitialized;
    static int s_nodeCount[NodeTypeLast + 1];
#endif

    void refEventTarget() override { ref(); }
    void derefEventTarget() override { deref(); }

#if !RELEASE_LOG_DISABLED
    const Ref<const Logger> m_logger;
    const uint64_t m_logIdentifier;
#endif

    // Ref-counting
    // start out with normal refCount == 1 (like WTF::RefCounted class).
    mutable std::atomic<int> m_normalRefCount { 1 };
    std::atomic<int> m_connectionRefCount { 0 };

    unsigned m_channelCount { 2 };
    ChannelCountMode m_channelCountMode { ChannelCountMode::Max };
    ChannelInterpretation m_channelInterpretation { ChannelInterpretation::Speakers };
    NodeType m_nodeType;

    volatile bool m_isInitialized { false };
    bool m_isMarkedForDeletion { false };
    bool m_isDisabled { false };
    bool m_isFinishedSourceNode { false };
    bool m_isTailProcessing { false };
} SWIFT_SHARED_REFERENCE(retainAudioNodeChecked, releaseAudioNodeChecked) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

// Inline so Swift can inline them.
inline AudioNodeInput* AudioNode::input(unsigned i)
{
    if (i < m_inputs.size())
        return m_inputs[i].ptr();
    return nullptr;
}

// FIXME: (rdar://130765784) Swift cannot compare two foreign references for identity, so it calls this.
inline bool isSameAudioNode(const AudioNode& a, const AudioNode& b) { return &a == &b; }

// The render path's node entries, implemented in Swift (RenderPath.swift): AudioNode::processIfNecessary and the
// base pullInputs forward here. Audio thread only (the render quantum's pull).
SWIFT_UNSAFE void audioNodeProcessIfNecessary(AudioNode&, size_t framesToProcess);
SWIFT_UNSAFE void audioNodePullInputs(AudioNode&, size_t framesToProcess);

template<typename T> struct AudioNodeConnectionRefDerefTraits {
    static ALWAYS_INLINE T* refIfNotNull(T* ptr)
    {
        if (ptr) [[likely]]
            ptr->incrementConnectionCount();
        return ptr;
    }

    static ALWAYS_INLINE T& ref(T& ref)
    {
        ref.incrementConnectionCount();
        return ref;
    }

    static ALWAYS_INLINE void derefIfNotNull(T* ptr)
    {
        if (ptr) [[likely]]
            ptr->decrementConnectionCount();
    }
};

template<typename T>
using AudioConnectionRefPtr = RefPtr<T, RawPtrTraits<T>, AudioNodeConnectionRefDerefTraits<T>>;

template<typename T>
using AudioConnectionRef = Ref<T, RawPtrTraits<T>, AudioNodeConnectionRefDerefTraits<T>>;

String convertEnumerationToString(AudioNode::NodeType);

} // namespace WebCore

// Swift holds an AudioNode as a CheckedPtr does: its references are the checked-pointer count, never the node's
// normal or connection counts, so a Swift reference neither keeps a node from being marked for deletion nor takes
// the graph lock. Global, as WebViewImpl.h's are: the importer does not find them inside namespace WebCore.
SWIFT_UNSAFE inline void retainAudioNodeChecked(WebCore::AudioNode* node) { node->incrementCheckedPtrCount(); }
SWIFT_UNSAFE inline void releaseAudioNodeChecked(WebCore::AudioNode* node) { node->decrementCheckedPtrCount(); }

namespace WTF {
    
template<> struct LogArgument<WebCore::AudioNode::NodeType> {
    static String toString(WebCore::AudioNode::NodeType type) { return convertEnumerationToString(type); }
};

} // namespace WTF

SPECIALIZE_TYPE_TRAITS_EVENTTARGET(AudioNode)

#define SPECIALIZE_TYPE_TRAITS_AUDIONODE(ToValueTypeName, NodeTypeName) \
SPECIALIZE_TYPE_TRAITS_BEGIN(WebCore::ToValueTypeName) \
static bool isType(const WebCore::AudioNode& node) { return node.nodeType() == WebCore::AudioNode::NodeTypeName; } \
SPECIALIZE_TYPE_TRAITS_END()
