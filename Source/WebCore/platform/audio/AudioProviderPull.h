// The handle's pull is SWIFT_UNSAFE, so every Swift call writes `unsafe`; create() takes the node (CheckedRef)
// and calls its provideInput member, so the handle cannot outlive a node it does not check.
#pragma once
#include <WebCore/AudioBus.h>
#include <wtf/CheckedRef.h>
#include <wtf/Function.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>
namespace WebCore {
class AudioProviderPull final : public ThreadSafeRefCounted<AudioProviderPull> {
public:
    // Node: MediaElementAudioSourceNode / MediaStreamAudioSourceNode (CanMakeCheckedPtr, a provideInput(AudioBus&, size_t) member).
    template<typename Node>
    static Ref<AudioProviderPull> create(Node& node)
    {
        return adoptRef(*new AudioProviderPull([checkedNode = CheckedRef { node }](AudioBus& bus, size_t frames) { checkedNode->provideInput(bus, frames); }));
    }
    // Render thread only, inside the node's process() under m_processLock (tryLock).
    void pull(AudioBus& bus, size_t framesToProcess) SWIFT_UNSAFE { m_pull(bus, framesToProcess); }
private:
    explicit AudioProviderPull(Function<void(AudioBus&, size_t)>&& pull) : m_pull(WTF::move(pull)) { }
    Function<void(AudioBus&, size_t)> m_pull;
};

// AudioResampler::process's provider call, implemented in Swift (B4_Pull.swift). Render thread only, under the
// node's m_processLock (tryLock); a null provider zeroes the bus.
SWIFT_UNSAFE void audioResamplerProcessEntry(AudioProviderPull* WTF_NULLABLE, AudioBus&, size_t framesToProcess);
}
