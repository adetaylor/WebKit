/*
 * Copyright 2016 The Chromium Authors. All rights reserved.
 * Copyright (C) 2020-2022 Apple Inc. All rights reserved.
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
#include "IIRFilterNode.h"

#include "BaseAudioContext.h"
#include "ExceptionCode.h"
#include "ExceptionOr.h"
#include "IIRFilter.h"
#include "ScriptExecutionContext.h"
#include "WebCore-Swift.h"
#include <JavaScriptCore/ConsoleTypes.h>
#include <JavaScriptCore/TypedArrays.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(IIRFilterNode);

// The Swift kernels' ring buffers have 32 entries.
static_assert(IIRFilter::maxOrder == 20); // iirCheckCoefficients
static_assert(IIRFilter::maxOrder < 32);

ExceptionOr<Ref<IIRFilterNode>> IIRFilterNode::create(ScriptExecutionContext& scriptExecutionContext, BaseAudioContext& context, IIRFilterOptions&& options)
{
    if (auto check = iirCheckCoefficients(options.feedforward.span(), options.feedback.span()); check.hasException())
        return check.releaseException();

    bool isFilterStable = iirIsFilterStable(options.feedback.span());
    if (!isFilterStable)
        scriptExecutionContext.addConsoleMessage(MessageSource::Media, MessageLevel::Warning, "IIRFilter is unstable with provided feedback coefficients"_s);

    auto node = adoptRef(*new IIRFilterNode(context, options.feedforward, options.feedback, isFilterStable));

    auto result = node->handleAudioNodeOptions(options, { 2, ChannelCountMode::Max, ChannelInterpretation::Speakers });
    if (result.hasException())
        return result.releaseException();

    return node;
}

IIRFilterNode::IIRFilterNode(BaseAudioContext& context, const Vector<double>& feedforward, const Vector<double>& feedback, bool isFilterStable)
    : AudioBasicProcessorNode(context, NodeTypeIIRFilter)
#if USE(SWIFT_EMBEDDED)
    , m_iirProcessor(makeUnique<AudioDSPSwiftState<IIRProcessorHandleBox>>(makeIIRProcessorHandleBox(context.sampleRate(), 1, feedforward.span(), feedback.span(), isFilterStable)))
#else
    , m_iirProcessor(makeUnique<AudioDSPSwiftState<IIRProcessorHandle>>(makeIIRProcessorHandle(context.sampleRate(), 1, feedforward.span(), feedback.span(), isFilterStable)))
#endif
{
#if USE(SWIFT_EMBEDDED)
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandleBox>>(audioProcessorHandle(m_iirProcessor->kernel)));
#else
    lazyInitialize(m_swiftProcessor, makeUnique<AudioDSPSwiftState<AudioProcessorHandle>>(audioProcessorHandle(m_iirProcessor->kernel)));
#endif

    initialize();
}

IIRFilterNode::~IIRFilterNode() = default;

ExceptionOr<void> IIRFilterNode::getFrequencyResponse(Float32Array& frequencyHz, Float32Array& magResponse, Float32Array& phaseResponse)
{
    auto expectedLength = frequencyHz.length();
    if (auto check = checkResponseLengths(expectedLength, magResponse.length(), phaseResponse.length()); check.hasException())
        return check.releaseException();

    // Nothing to do if the length is 0.
    if (expectedLength > 0) {
        computeFrequencyResponseOnDisjointArrays(frequencyHz.typedSpan(), magResponse.typedMutableSpan(), phaseResponse.typedMutableSpan(), [&](auto frequencies, auto magnitudes, auto phases) {
            iirProcessorFrequencyResponse(m_iirProcessor->kernel, frequencies, magnitudes, phases);
        });
    }

    return { };
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
