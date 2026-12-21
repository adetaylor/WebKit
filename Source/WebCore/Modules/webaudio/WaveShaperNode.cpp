/*
 * Copyright (C) 2011 Google Inc. All rights reserved.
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
#include "WaveShaperNode.h"

#if ENABLE(WEB_AUDIO)

#include "AudioContext.h"
#include "ExceptionCode.h"
#include "ExceptionOr.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/JSCInlines.h>
#include <JavaScriptCore/TypedArrayInlines.h>
#include <JavaScriptCore/TypedArrays.h>
#include <wtf/Borrow.h>
#include <wtf/MainThread.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(WaveShaperNode);

ExceptionOr<Ref<WaveShaperNode>> WaveShaperNode::create(BaseAudioContext& context, const WaveShaperOptions& options)
{
    RefPtr<Float32Array> curve;
    if (options.curve) {
        curve = Float32Array::tryCreate(borrow(*options.curve)->span());
        if (!curve)
            return Exception { ExceptionCode::InvalidStateError, "Invalid curve parameter"_s };
    }

    auto node = adoptRef(*new WaveShaperNode(context));

    auto result = node->handleAudioNodeOptions(options, { 2, ChannelCountMode::Max, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    if (curve) {
        result = node->setCurveForBindings(WTF::move(curve));
        if (result.hasException())
            return result.releaseException();
    }

    node->setOversampleForBindings(options.oversample);

    return node;
}

WaveShaperNode::WaveShaperNode(BaseAudioContext& context)
    : AudioBasicProcessorNode(context, NodeTypeWaveShaper)
#if USE(SWIFT_EMBEDDED)
    , m_waveShaperProcessor(makeUnique<AudioDSPSwiftState<WaveShaperProcessorHandleBox>>(makeWaveShaperProcessorHandleBox(context.sampleRate(), 1)))
#else
    , m_waveShaperProcessor(makeUnique<AudioDSPSwiftState<WaveShaperProcessorHandle>>(makeWaveShaperProcessorHandle(context.sampleRate(), 1)))
#endif
{
#if USE(SWIFT_EMBEDDED)
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(m_waveShaperProcessor->kernel)));
#else
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(m_waveShaperProcessor->kernel)));
#endif

    initialize();
}

WaveShaperNode::~WaveShaperNode() = default;

ExceptionOr<void> WaveShaperNode::setCurveForBindings(RefPtr<Float32Array>&& curve)
{
    ASSERT(isMainThread());
    DEBUG_LOG(LOGIDENTIFIER);
    return waveShaperNodeSetCurve(m_waveShaperProcessor->kernel, !!curve, curve ? curve->typedSpan() : std::span<const float> { });
}

RefPtr<Float32Array> WaveShaperNode::curveForBindings()
{
    ASSERT(isMainThread());
    size_t length = waveShaperCurveLength(m_waveShaperProcessor->kernel);
    if (!length)
        return nullptr;

    // Make a clone of our internal array so that JS cannot modify our internal array
    // on the main thread while the audio thread is using it for rendering.
    Ref curve = Float32Array::create(length);
    waveShaperCopyCurve(m_waveShaperProcessor->kernel, curve->typedMutableSpan());
    return curve;
}

void WaveShaperNode::setOversampleForBindings(OverSampleType type)
{
    ASSERT(isMainThread());
    INFO_LOG(LOGIDENTIFIER, type);

    // Synchronize with any graph changes or changes to channel configuration.
    Locker contextLocker { context().graphLock() };
    waveShaperSetOversample(m_waveShaperProcessor->kernel, type);
}

auto WaveShaperNode::oversampleForBindings() const -> OverSampleType
{
    ASSERT(isMainThread());
    return waveShaperOversample(m_waveShaperProcessor->kernel);
}

bool WaveShaperNode::propagatesSilence() const
{
    return waveShaperPropagatesSilence(m_waveShaperProcessor->kernel);
}

void WaveShaperNode::processCurveWithData(std::span<const float> source, std::span<float> destination, std::span<const float> curveData)
{
    ASSERT(source.data() && destination.data());
    waveShaperProcessCurve(source, destination, curveData);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
