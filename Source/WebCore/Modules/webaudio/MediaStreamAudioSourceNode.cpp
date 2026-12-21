/*
 * Copyright (C) 2012 Google Inc. All rights reserved.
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

#if ENABLE(WEB_AUDIO) && ENABLE(MEDIA_STREAM)

#include "MediaStreamAudioSourceNode.h"

#include "AudioContext.h"
#include "AudioNodeOutput.h"
#include "AudioSourceProvider.h"
#include "AudioUtilities.h"
#include "EventTargetInlines.h"
#include "Logging.h"
#include "MediaStream.h"
#include "MediaStreamAudioSourceOptions.h"
#include "WebAudioSourceProvider.h"
#include "WebCore-Swift.h"
#include <algorithm>
#include <wtf/Locker.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/StringView.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(MediaStreamAudioSourceNode);

ExceptionOr<Ref<MediaStreamAudioSourceNode>> MediaStreamAudioSourceNode::create(BaseAudioContext& context, MediaStreamAudioSourceOptions&& options)
{
    Ref mediaStream = WTF::move(options.mediaStream);

    auto audioTracks = mediaStream->getAudioTracks();
    if (audioTracks.isEmpty())
        return Exception { ExceptionCode::InvalidStateError, "Media stream has no audio tracks"_s };

    // https://webaudio.github.io/web-audio-api/#mediastreamaudiosourcenode: the input track is the
    // first track in the media stream after sorting the audio tracks by their id using a code unit ordering.
    Ref inputTrack = *std::min_element(audioTracks.begin(), audioTracks.end(), [](auto& a, auto& b) {
        return codePointCompareLessThan(a->id(), b->id());
    });

    RefPtr provider = inputTrack->createAudioSourceProvider();
    if (!provider)
        return Exception { ExceptionCode::InvalidStateError, "Could not find an audio track with an audio source provider"_s };

    auto node = adoptRef(*new MediaStreamAudioSourceNode(context, WTF::move(mediaStream), provider.releaseNonNull()));
    node->setFormat(2, context.sampleRate());

    // Context keeps reference until node is disconnected.
    context.sourceNodeWillBeginPlayback(node);

    return node;
}

MediaStreamAudioSourceNode::MediaStreamAudioSourceNode(BaseAudioContext& context, Ref<MediaStream>&& mediaStream, Ref<WebAudioSourceProvider>&& provider)
    : AudioNode(context, NodeTypeMediaStreamAudioSource)
    , m_mediaStream(WTF::move(mediaStream))
    , m_provider(provider)
    , m_io(MediaStreamSourceIO::create(*this))
    , m_swift(makeUnique<AudioDSPSwiftState<MediaStreamAudioSourceKernel>>(makeMediaStreamAudioSourceKernel(m_io.ptr())))
{
    m_provider->setClient(this);
    
    // Default to stereo. This could change depending on the format of the MediaStream's audio track.
    addOutput(2);

    initialize();
}

MediaStreamAudioSourceNode::~MediaStreamAudioSourceNode()
{
    m_io->detach();
    m_provider->setClient(nullptr);
    uninitialize();
}

void MediaStreamAudioSourceNode::setFormat(size_t numberOfChannels, float sourceSampleRate)
{
    // The Swift state synchronizes with process() under its Mutex.
    if (mediaStreamAudioSourceSetFormat(m_swift->kernel, numberOfChannels, sourceSampleRate))
        LOG(Media, "MediaStreamAudioSourceNode::setFormat(%u, %f) - unhandled format change", static_cast<unsigned>(numberOfChannels), sourceSampleRate);
}

void MediaStreamSourceIO::applySourceFormat(unsigned sourceNumberOfChannels, float sourceSampleRate) const
{
    CheckedPtr node = m_node.load(std::memory_order_acquire);
    if (!node)
        return;

    float sampleRate = node->sampleRate();
    if (sourceSampleRate == sampleRate)
        node->m_multiChannelResampler = nullptr;
    else {
        double scaleFactor = sourceSampleRate / sampleRate;
        node->m_multiChannelResampler = makeUnique<MultiChannelResampler>(scaleFactor, sourceNumberOfChannels, AudioUtilities::renderQuantumSize, [checkedNode = CheckedRef { *node }](AudioBus& bus, size_t framesToProcess) {
            checkedNode->provideInput(bus, framesToProcess);
        });
    }

    {
        // The context must be locked when changing the number of output channels.
        Locker contextLocker { node->context().graphLock() };

        // Do any necesssary re-configuration to the output's number of channels.
        protect(node->output(0))->setNumberOfChannels(sourceNumberOfChannels);
    }
}

void MediaStreamSourceIO::render(AudioBus& outputBus, size_t numberOfFrames, float sourceSampleRate) const
{
    CheckedPtr node = m_node.load(std::memory_order_acquire);
    if (!node) {
        outputBus.zero();
        return;
    }

    if (node->m_multiChannelResampler) {
        ASSERT_UNUSED(sourceSampleRate, sourceSampleRate != node->sampleRate());
        node->m_multiChannelResampler->process(outputBus, numberOfFrames);
    } else {
        // Bypass the resampler completely if the source is at the context's sample-rate.
        ASSERT_UNUSED(sourceSampleRate, sourceSampleRate == node->sampleRate());
        node->provideInput(outputBus, numberOfFrames);
    }
}

void MediaStreamAudioSourceNode::provideInput(AudioBus& bus, size_t framesToProcess)
{
    m_provider->provideInput(bus, framesToProcess);
}

void MediaStreamAudioSourceNode::process(size_t numberOfFrames)
{
    mediaStreamAudioSourceProcess(m_swift->kernel, protect(output(0)->bus()).ptr(), numberOfFrames);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO) && ENABLE(MEDIA_STREAM)
