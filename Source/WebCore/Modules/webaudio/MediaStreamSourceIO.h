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

#if ENABLE(WEB_AUDIO) && ENABLE(MEDIA_STREAM)

#include <atomic>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>

namespace WebCore {

class AudioBus;
class MediaStreamAudioSourceNode;

// Only the node makes it. After detach(), which the node's destructor calls, no member reaches the node.
class SWIFT_SHARED_REFERENCE(.retainGlue, .releaseGlue) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT MediaStreamSourceIO : public ThreadSafeRefCounted<MediaStreamSourceIO> {
public:
    SWIFT_UNSAFE void retainGlue() const { ref(); }
    SWIFT_UNSAFE void releaseGlue() const { deref(); }
    SWIFT_UNSAFE void detach() { m_node.store(nullptr, std::memory_order_release); }

    // Both need the node's Swift Mutex held, which guards the resampler.
    // Main thread: the resampler update, then the output's channel count under the graph lock, which nests inside the Mutex.
    SWIFT_UNSAFE void applySourceFormat(unsigned sourceNumberOfChannels, float sourceSampleRate) const;
    // Audio thread: the resampler, or the provider directly when the source is at the context's sample rate.
    // sourceSampleRate is the format's, for the debug checks against the context's rate.
    SWIFT_UNSAFE void render(AudioBus& outputBus, size_t numberOfFrames, float sourceSampleRate) const;

private:
    friend class MediaStreamAudioSourceNode;
    static Ref<MediaStreamSourceIO> create(MediaStreamAudioSourceNode& node) { return adoptRef(*new MediaStreamSourceIO(node)); }
    explicit MediaStreamSourceIO(MediaStreamAudioSourceNode& node)
        : m_node(&node)
    {
    }

    std::atomic<MediaStreamAudioSourceNode*> m_node;
};

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO) && ENABLE(MEDIA_STREAM)
