#pragma once
// The C++ that the node-owned Swift state calls. A ThreadSafeRefCounted SWIFT_SHARED_REFERENCE with a real retain and
// release, not a SWIFT_IMMORTAL_REFERENCE. The node owns it by Ref<OscillatorScheduling>; the node's destructor calls
// detach() (clears the back-pointer), and every method that needs the node returns early when it is null.
#include "AudioBus.h"
#include "AudioParam.h"
#include <array>
#include <atomic>
#include <span>
#include <wtf/Assertions.h>
#include <wtf/FixedVector.h>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>

namespace WebCore {

class AudioScheduledSourceNode;

// updateSchedulingInfo's three out-parameters, as a by-value result: a @cxx function takes no reference parameters.
struct SchedulingResult {
    size_t quantumFrameOffset;
    size_t nonSilentFramesToProcess;
    double startFrameOffset;
};

class SWIFT_SHARED_REFERENCE(.retainGlue, .releaseGlue) OscillatorScheduling : public ThreadSafeRefCounted<OscillatorScheduling> {
public:
    // The shared-reference import's retain and release: ThreadSafeRefCounted's atomic count.
    SWIFT_UNSAFE void retainGlue() const { ref(); }
    SWIFT_UNSAFE void releaseGlue() const { deref(); }
    static Ref<OscillatorScheduling> create(AudioScheduledSourceNode& node, size_t scratchFrames) { return adoptRef(*new OscillatorScheduling(node, scratchFrames)); }
    // Node destructor (graph lock held, process not running): after this no call here reaches the node.
    void detach() { m_node.store(nullptr, std::memory_order_release); }

    // AudioScheduledSourceNode::updateSchedulingInfo with the bus writes removed: it only decides. Swift zeroes
    // [0, quantumFrameOffset) and [quantumFrameOffset + nonSilentFramesToProcess, framesToProcess) through its own span;
    // the "output silence" returns leave nonSilentFramesToProcess == 0 and Swift calls AudioBus::zero() (no span live then).
    // Returns {0,0,0} when detached. Out of line (needs the node).
    SWIFT_UNSAFE SchedulingResult update(size_t framesToProcess);
    SWIFT_UNSAFE void finish();

    // No span crosses to Swift: C++ fills the node's scratch slot, Swift reads it by element.
    void calculate(AudioParam& param, size_t framesToProcess, unsigned slot)
    {
        RELEASE_ASSERT(slot < m_scratch.size());
        RELEASE_ASSERT(framesToProcess <= m_scratch[slot].size());
        param.calculateSampleAccurateValues(m_scratch[slot].mutableSpan().first(framesToProcess));
    }
    // FixedVector::operator[] is hardened (at()); slot and index are checked here, not left to the caller.
    float scratchAt(unsigned slot, size_t index) const
    {
        RELEASE_ASSERT(slot < m_scratch.size());
        return m_scratch[slot][index];
    }

private:
    OscillatorScheduling(AudioScheduledSourceNode& node, size_t scratchFrames)
        : m_node(&node)
        , m_scratch { FixedVector<float>(scratchFrames), FixedVector<float>(scratchFrames) }
    {
    }
    std::atomic<AudioScheduledSourceNode*> m_node;
    std::array<FixedVector<float>, 2> m_scratch;
};

} // namespace WebCore
