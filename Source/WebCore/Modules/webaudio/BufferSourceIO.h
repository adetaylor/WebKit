#pragma once
// The C++ that AudioBufferSourceNode's Swift state calls. It holds state the node's m_processLock guards (m_buffer,
// m_sourceChannels, m_destinationChannels, m_destinationBus): every member that reads or writes that state is
// SWIFT_UNSAFE, so a Swift caller writes `unsafe` and says why the process lock is held. A ThreadSafeRefCounted
// SWIFT_SHARED_REFERENCE; the node owns it by Ref and its destructor calls detach().
#include "AudioBus.h"
#include "AudioParam.h"
#include "OscillatorScheduling.h"
#include <atomic>
#include <span>
#include <wtf/Assertions.h>
#include <wtf/FixedVector.h>
#include <wtf/MainThread.h>
#include <wtf/Ref.h>
#include <wtf/RefPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>

namespace WebCore {

class AudioBufferSourceNode;

class SWIFT_SHARED_REFERENCE(.retainGlue, .releaseGlue) BufferSourceIO : public ThreadSafeRefCounted<BufferSourceIO> {
public:
    // The shared-reference import's retain and release: ThreadSafeRefCounted's atomic count.
    SWIFT_UNSAFE void retainGlue() const { ref(); }
    SWIFT_UNSAFE void releaseGlue() const { deref(); }
    static Ref<BufferSourceIO> create(AudioBufferSourceNode& node) { return adoptRef(*new BufferSourceIO(node)); }
    // Only the node's destructor calls this, when no render quantum is inside process(). After it no member reaches the
    // node, and the span members trap on their channel check.
    SWIFT_UNSAFE void detach()
    {
        m_node.store(nullptr, std::memory_order_release);
        m_sourceChannels = { };
        m_destinationChannels = { };
        m_destinationBus = nullptr;
    }

    // Every member defined out of line loads m_node once, with node(), and uses only that pointer. When it is null
    // (after detach()) the member touches nothing: hasFinished returns true, update returns { 0, 0, 0 }, the other
    // queries return false or 0, and the rest do nothing. installBuffer sets m_buffer and m_sourceChannels only: the
    // destination members belong to bindDestination and unbindDestination.

    // Not process-lock state (atomics / node-const): safe without the lock.
    bool hasFinished() const;
    bool isPlayingOrScheduled() const;
    double contextSampleRate() const;
    unsigned outputChannels() const;

    // Process-lock state (m_buffer, spans, playback state): SWIFT_UNSAFE; callers hold the Swift Mutex (the process lock).
    SWIFT_UNSAFE SchedulingResult update(size_t framesToProcess);    // updateSchedulingInfo without bus writes (see OscillatorScheduling)
    SWIFT_UNSAFE void finish();
    SWIFT_UNSAFE bool hasBuffer() const;
    SWIFT_UNSAFE size_t bufferLength() const;
    SWIFT_UNSAFE double bufferSampleRate() const;
    SWIFT_UNSAFE double bufferDuration() const;
    SWIFT_UNSAFE unsigned bufferChannels() const;
    // The destination spans point into the bus, so the bus is kept alive with them until unbindDestination() or
    // detach(): no span outlives its bus, even if the output replaces its bus while the spans are bound.
    SWIFT_UNSAFE void bindDestination(AudioBus& bus)
    {
        if (!node())
            return;
        m_destinationBus = &bus;
        m_destinationChannels = FixedVector<std::span<float>>::createWithSizeFromGenerator(bus.numberOfChannels(), [&](size_t i) {
            return bus.mutableChannelSpan(i);
        });
    }
    // Called before the process-lock region that bound the destination ends, so no span outlives the render quantum.
    SWIFT_UNSAFE void unbindDestination()
    {
        m_destinationChannels = { };
        m_destinationBus = nullptr;
    }

    // The channel and the index are checked against the span here; a negative Swift Int arrives as a huge size_t and traps.
    SWIFT_UNSAFE float sourceSample(unsigned channel, size_t index) const
    {
        RELEASE_ASSERT(channel < m_sourceChannels.size());
        std::span<const float> source = m_sourceChannels[channel];
        RELEASE_ASSERT(index < source.size());
        return source[index];
    }
    SWIFT_UNSAFE void writeDestination(unsigned channel, size_t index, float value)
    {
        RELEASE_ASSERT(channel < m_destinationChannels.size());
        std::span<float> destination = m_destinationChannels[channel];
        RELEASE_ASSERT(index < destination.size());
        destination[index] = value;
    }
    SWIFT_UNSAFE void zeroDestination(unsigned channel, size_t index, size_t count)
    {
        RELEASE_ASSERT(channel < m_destinationChannels.size());
        std::span<float> destination = m_destinationChannels[channel];
        RELEASE_ASSERT(index <= destination.size() && count <= destination.size() - index);
        for (float& sample : destination.subspan(index, count))
            sample = 0;
    }

    // setBufferForBindings' C++ halves. Both need m_processLock held (the caller's Swift Mutex region):
    //  - installBuffer: m_buffer and the source spans (the AlreadySet check, m_wasBufferSet, is Swift process-lock state) (null buffer clears them).
    //  - updateOutputChannelCountUnderGraphLock: main thread only (setBuffer's caller), checked here. It takes the graph
    //    lock itself (Locker on context().graphLock()), asserts isGraphOwner, then runs updateOutputChannelCount. The
    //    graph lock nests inside the process lock.
    SWIFT_UNSAFE void installBuffer(bool hasBuffer);
    SWIFT_UNSAFE void updateOutputChannelCountUnderGraphLock()
    {
        RELEASE_ASSERT(isMainThread());
        updateOutputChannelCountOnMainThread();
    }
    SWIFT_UNSAFE void acquireBufferContent();                        // markBuffersAsNonDetachable

private:
    explicit BufferSourceIO(AudioBufferSourceNode& node) : m_node(&node) { }
    AudioBufferSourceNode* node() const { return m_node.load(std::memory_order_acquire); }
    void updateOutputChannelCountOnMainThread();
    std::atomic<AudioBufferSourceNode*> m_node;
    FixedVector<std::span<const float>> m_sourceChannels;
    FixedVector<std::span<float>> m_destinationChannels;
    RefPtr<AudioBus> m_destinationBus;
};

} // namespace WebCore
