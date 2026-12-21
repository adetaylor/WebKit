/*
 * Copyright (C) 2010-2014 Google Inc. All rights reserved.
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

#include "DelayNode.h"

#include "AudioBus.h"
#include "DelayOptions.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <bit>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(DelayNode);

inline DelayNode::DelayNode(BaseAudioContext& context, double maxDelayTime)
    : AudioBasicProcessorNode(context, NodeTypeDelay)
    , m_delayTime(AudioParam::create(context, "delayTime"_s, 0.0, 0.0, maxDelayTime, AutomationRate::ARate))
{
#if USE(SWIFT_EMBEDDED)
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(makeDelayProcessorHandleBox(context.sampleRate(), 1, m_delayTime.ptr())));
#else
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(makeDelayProcessorHandle(context.sampleRate(), 1, m_delayTime.ptr())));
#endif

    // Initialize so that AudioParams can be processed.
    initialize();
}

ExceptionOr<Ref<DelayNode>> DelayNode::create(BaseAudioContext& context, const DelayOptions& options)
{
    if (auto check = checkMaxDelayTime(options.maxDelayTime); check.hasException())
        return check.releaseException();

    auto delayNode = adoptRef(*new DelayNode(context, options.maxDelayTime));

    auto result = delayNode->handleAudioNodeOptions(options, { 2, ChannelCountMode::Max, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    protect(delayNode->delayTime())->setValue(options.delayTime);

    return delayNode;
}

DelayNode::~DelayNode() = default;

AudioParam& DelayNode::delayTime()
{
    return m_delayTime.get();
}

size_t audioBusChannelAlignment(const AudioBus& bus, unsigned channel)
{
    return (std::bit_cast<uintptr_t>(bus.channel(channel)->data()) / sizeof(float)) % 4;
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
