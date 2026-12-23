/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(WEB_AUDIO)

// The C++ that AudioBufferSourceNode's Swift state calls. It holds the buffer and the channel spans that the Swift
// state's Mutex (the process lock) guards: every member that reads or writes them is SWIFT_UNSAFE, so a Swift caller
// writes unsafe and says why the process lock is held. A ThreadSafeRefCounted SWIFT_SHARED_REFERENCE; the node owns
// it by Ref and its destructor calls detach().
#include "AudioBus.h"
#include "AudioParam.h"
#include "OscillatorScheduling.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <span>
#include <wtf/Assertions.h>
#include <wtf/Lock.h>
#include <wtf/MainThread.h>
#include <wtf/Ref.h>
#include <wtf/RefPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>

namespace WebCore {

class AudioBuffer;
class AudioBufferSourceNode;

class SWIFT_SHARED_REFERENCE(.retainGlue, .releaseGlue) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT BufferSourceIO : public ThreadSafeRefCounted<BufferSourceIO> {
public:
    // The shared-reference import's retain and release: ThreadSafeRefCounted's atomic count.
    SWIFT_UNSAFE void retainGlue() const { ref(); }
    SWIFT_UNSAFE void releaseGlue() const { deref(); }
    SWIFT_UNSAFE static Ref<BufferSourceIO> create(AudioBufferSourceNode& node) { return adoptRef(*new BufferSourceIO(node)); }
    ~BufferSourceIO();
    // Only the node's destructor calls this, when no render quantum is inside process(). After it no member reaches the
    // node, and the span members trap on their channel check.
    SWIFT_UNSAFE void detach()
    {
        m_node.store(nullptr, std::memory_order_release);
        m_sourceChannelCount = 0;
        m_destinationChannelCount = 0;
        m_destinationBus = nullptr;
    }

    // Each out-of-line member reads m_node once and returns early when it is null.

    // Atomic or set once: safe without the process lock.
    bool hasFinished() const;
    bool isPlayingOrScheduled() const;
    double contextSampleRate() const;
    unsigned outputChannels() const;

    // Process-lock state (m_buffer, spans, playback state): SWIFT_UNSAFE; callers hold the Swift Mutex (the process lock).
    SWIFT_UNSAFE SchedulingResult update(size_t framesToProcess, AudioBus& outputBus);
    SWIFT_UNSAFE void finish();
    SWIFT_UNSAFE bool hasBuffer() const { return !!m_buffer; }
    SWIFT_UNSAFE size_t bufferLength() const;
    SWIFT_UNSAFE double bufferSampleRate() const;
    SWIFT_UNSAFE double bufferDuration() const;
    SWIFT_UNSAFE unsigned bufferChannels() const;
    SWIFT_UNSAFE float bufferNoiseInjectionMultiplier() const;
    // startLater's two writes of the scheduled source's state: the start time, no earlier than the context's current
    // time, and then the scheduled state.
    SWIFT_UNSAFE void setStartTime(double when);
    SWIFT_UNSAFE void markScheduled();
    // The destination spans point into the bus, so the bus is kept alive with them until unbindDestination() or
    // detach(): no span outlives its bus, even if the output replaces its bus while the spans are bound.
    SWIFT_UNSAFE void bindDestination(AudioBus& bus)
    {
        if (!node())
            return;
        unsigned numberOfChannels = bus.numberOfChannels();
        RELEASE_ASSERT(numberOfChannels <= AudioContext::maxNumberOfChannels);
        m_destinationBus = &bus;
        for (unsigned i = 0; i < numberOfChannels; ++i)
            m_destinationChannels[i] = bus.mutableChannelSpan(i);
        m_destinationChannelCount = numberOfChannels;
    }
    // Called before the process-lock region that bound the destination ends, so no span outlives the render quantum.
    SWIFT_UNSAFE void unbindDestination()
    {
        m_destinationChannelCount = 0;
        m_destinationBus = nullptr;
    }

    // One call a sample: the channel and the index are checked against the span here, and a negative Swift Int arrives
    // as a huge size_t and traps. LLVM leaves them out of line on its own (the RELEASE_ASSERTs' crash paths count against
    // inlining): ALWAYS_INLINE puts the checks and the access into the Swift loop.
    SWIFT_UNSAFE ALWAYS_INLINE float sourceSample(unsigned channel, size_t index) const
    {
        RELEASE_ASSERT(channel < m_sourceChannelCount);
        // The count is at most the array's size, so the modulo changes nothing and drops std::array's own check.
        std::span<const float> source = m_sourceChannels[channel % AudioContext::maxNumberOfChannels];
        RELEASE_ASSERT(index < source.size());
        return source[index];
    }
    SWIFT_UNSAFE ALWAYS_INLINE void writeDestination(unsigned channel, size_t index, float value)
    {
        RELEASE_ASSERT(channel < m_destinationChannelCount);
        std::span<float> destination = m_destinationChannels[channel % AudioContext::maxNumberOfChannels]; // As sourceSample.
        RELEASE_ASSERT(index < destination.size());
        destination[index] = value;
    }
    // FIXME: These four are C++ glue: the channel spans are stored here because a Span or MutableSpan, being
    // ~Escapable, cannot be stored in the Swift state. Once Swift can hold the channels, AudioBufferSourceState's loops
    // take them and these go, with their U5 sites. writeInterpolated's interpolation is logic moved back from Swift.
    //
    // One call a chunk or a sample for all of a channel's frames. Each checks the channel, as sourceSample does, and then
    // every index and count against the spans with RELEASE_ASSERT, even for no frames, so the bound never rests on the
    // standard library's hardened subscript.
    SWIFT_UNSAFE void copyToDestination(unsigned channel, size_t writeIndex, size_t readIndex, size_t count)
    {
        RELEASE_ASSERT(channel < m_destinationChannelCount && channel < m_sourceChannelCount);
        std::span<float> destination = m_destinationChannels[channel % AudioContext::maxNumberOfChannels];
        std::span<const float> source = m_sourceChannels[channel % AudioContext::maxNumberOfChannels];
        RELEASE_ASSERT(writeIndex <= destination.size() && count <= destination.size() - writeIndex);
        RELEASE_ASSERT(readIndex <= source.size() && count <= source.size() - readIndex);
        memcpySpan(destination.subspan(writeIndex, count), source.subspan(readIndex, count));
    }
    SWIFT_UNSAFE void fillDestination(unsigned channel, size_t index, size_t count, float value)
    {
        RELEASE_ASSERT(channel < m_destinationChannelCount);
        std::span<float> destination = m_destinationChannels[channel % AudioContext::maxNumberOfChannels];
        RELEASE_ASSERT(index <= destination.size() && count <= destination.size() - index);
        std::ranges::fill(destination.subspan(index, count), value);
    }
    SWIFT_UNSAFE void copySample(unsigned channel, size_t writeIndex, size_t readIndex)
    {
        RELEASE_ASSERT(channel < m_destinationChannelCount && channel < m_sourceChannelCount);
        std::span<float> destination = m_destinationChannels[channel % AudioContext::maxNumberOfChannels];
        std::span<const float> source = m_sourceChannels[channel % AudioContext::maxNumberOfChannels];
        RELEASE_ASSERT(writeIndex < destination.size() && readIndex < source.size());
        destination[writeIndex] = source[readIndex];
    }
    SWIFT_UNSAFE void writeInterpolated(unsigned channel, size_t writeIndex, unsigned readIndex, unsigned readIndex2, float interpolationFactor)
    {
        RELEASE_ASSERT(channel < m_destinationChannelCount && channel < m_sourceChannelCount);
        std::span<float> destination = m_destinationChannels[channel % AudioContext::maxNumberOfChannels];
        std::span<const float> source = m_sourceChannels[channel % AudioContext::maxNumberOfChannels];
        RELEASE_ASSERT(writeIndex < destination.size() && readIndex < source.size() && readIndex2 < source.size());
        destination[writeIndex] = computeSampleUsingLinearInterpolation(source, readIndex, readIndex2, interpolationFactor);
    }

    // setBufferForBindings' C++ halves:
    //  - stageBuffer: main thread, outside the process lock. It holds the new buffer until installBuffer takes it.
    //  - installBuffer: inside the process lock. It moves the staged buffer into m_buffer and the GC's copy (taking the
    //    GC lock after the process lock, never the reverse), and points the source spans at its channels.
    //  - updateOutputChannelCountUnderGraphLock: main thread only, inside the process lock. It takes the graph lock
    //    itself, asserts isGraphOwner, then sets the output's channel count. The graph lock nests inside the process lock.
    SWIFT_UNSAFE void stageBuffer(RefPtr<AudioBuffer>&&);
    SWIFT_UNSAFE void installBuffer();
    SWIFT_UNSAFE void updateOutputChannelCountUnderGraphLock()
    {
        RELEASE_ASSERT(isMainThread());
        updateOutputChannelCountOnMainThread();
    }
    SWIFT_UNSAFE void acquireBufferContent();

    // The buffer as the main thread sees it, which is the only thread that sets it.
    SWIFT_UNSAFE AudioBuffer* bufferOnMainThread() const;

    // The GC lock guards the GC's copy of the buffer. The GC marker visits that copy under it with no ref, and process()
    // holds it for the render quantum, so the marker excludes the render as the C++ process lock did.
    SWIFT_UNSAFE Lock& gcLock() LIFETIME_BOUND WTF_RETURNS_LOCK(m_gcLock) { return m_gcLock; }
    SWIFT_UNSAFE AudioBuffer* gcBuffer() const WTF_REQUIRES_LOCK(m_gcLock) { return m_gcBuffer.get(); }

private:
    explicit BufferSourceIO(AudioBufferSourceNode&);
    AudioBufferSourceNode* node() const { return m_node.load(std::memory_order_acquire); }
    static float computeSampleUsingLinearInterpolation(std::span<const float> source, unsigned readIndex, unsigned readIndex2, float interpolationFactor)
    {
        if (readIndex == readIndex2 && readIndex >= 1) {
            // We're at the end of the buffer, so just linearly extrapolate from the last two samples.
            float sample1 = source[readIndex - 1];
            float sample2 = source[readIndex];
            return sample2 + (sample2 - sample1) * interpolationFactor;
        }
        float sample1 = source[readIndex];
        float sample2 = source[readIndex2];
        return sample1 + interpolationFactor * (sample2 - sample1);
    }
    void updateOutputChannelCountOnMainThread();
    std::atomic<AudioBufferSourceNode*> m_node;
    RefPtr<AudioBuffer> m_stagedBuffer;
    RefPtr<AudioBuffer> m_buffer;
    // Inline, so an access loads no pointer to heap storage and checks no null; only the first count entries are read.
    std::array<std::span<const float>, AudioContext::maxNumberOfChannels> m_sourceChannels;
    std::array<std::span<float>, AudioContext::maxNumberOfChannels> m_destinationChannels;
    unsigned m_sourceChannelCount { 0 };
    unsigned m_destinationChannelCount { 0 };
    RefPtr<AudioBus> m_destinationBus;
    mutable Lock m_gcLock;
    RefPtr<AudioBuffer> m_gcBuffer WTF_GUARDED_BY_LOCK(m_gcLock);
};

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
