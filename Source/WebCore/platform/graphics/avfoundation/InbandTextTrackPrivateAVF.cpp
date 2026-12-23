/*
 * Copyright (C) 2012-2026 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE. 
 */

#include "config.h"
#include "InbandTextTrackPrivateAVF.h"

#if ENABLE(VIDEO) && (USE(AVFOUNDATION) || PLATFORM(IOS_FAMILY))

#include "FourCC.h"
#include "ISOVTTCue.h"
#include "InbandTextTrackPrivateAVFSwift.h"
#include "InbandTextTrackPrivateClient.h"
#include "Logging.h"
#include "MediaPlayer.h"
#include <JavaScriptCore/ArrayBuffer.h>
#include <JavaScriptCore/DataView.h>
#include <JavaScriptCore/Int8Array.h>
#include <array>
#include <pal/avfoundation/MediaTimeAVFoundation.h>
#include <wtf/CrossThreadCopier.h>
#include <wtf/MediaTime.h>
#include <wtf/StringPrintStream.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/cf/TypeCastsCF.h>
#include <wtf/cf/VectorCF.h>
#include <wtf/text/CString.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>
#include <wtf/text/WTFString.h>
#include <wtf/unicode/CharacterNames.h>

#if ENABLE(WEBCORE_SWIFT)
#include "WebCore-Swift.h"
#endif

#include <pal/cf/CoreMediaSoftLink.h>

WebCore::Color inbandGenericCueColorFromARGB(float alpha, float red, float green, float blue)
{
    return WebCore::convertColor<WebCore::SRGBA<uint8_t>>(WebCore::SRGBA<float> { red, green, blue, alpha });
}

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(InbandTextTrackPrivateAVF);

InbandTextTrackPrivateAVF::InbandTextTrackPrivateAVF(TrackID trackID, CueFormat format, ModeChangedCallback&& callback)
    : InbandTextTrackPrivate(format)
    , m_modeChangedCallback(WTF::move(callback))
    , m_pendingCueStatus(None)
    , m_index(0)
    , m_trackID(trackID)
    , m_hasBeenReported(false)
    , m_seeking(false)
    , m_haveReportedVTTHeader(false)
{
}

InbandTextTrackPrivateAVF::~InbandTextTrackPrivateAVF()
{
    // Avoid calling @cxx @implementation disconnect() while m_refCount == 0.
    m_index = 0;
}

void InbandTextTrackPrivateAVF::resetCueValues()
{
    if (m_currentCueEndTime && m_cues.size())
        INFO_LOG(LOGIDENTIFIER, "flushing data for cues: start = ", m_currentCueStartTime);

    auto cues = std::exchange(m_cues, Vector<Ref<InbandGenericCue>> { });
    notifyMainThreadClient([cues = WTF::move(cues)](auto& client) {
        for (auto& cue : cues)
            downcast<InbandTextTrackPrivateClient>(client).removeGenericCue(cue);
    });

    m_pendingCueStatus = None;
    m_currentCueStartTime = MediaTime::zeroTime();
    m_currentCueEndTime = MediaTime::zeroTime();
}

void InbandTextTrackPrivateAVF::setMode(InbandTextTrackPrivate::Mode newMode)
{
    if (newMode == mode())
        return;

    InbandTextTrackPrivate::setMode(newMode);
    m_modeChangedCallback();
}

void InbandTextTrackPrivateAVF::notifyWebVTTFileHeader(CFDataRef webvttHeaderData)
{
    notifyMainThreadClient([webvttHeaderData = RetainPtr { webvttHeaderData }, this, protectedThis = Ref { *this }](auto& client) {
        // A WebVTT header is terminated by "One or more WebVTT line terminators" so append two line feeds to make sure the parser
        // reccognizes this string as a full header.
        auto header = makeString(span(webvttHeaderData.get()), "\n\n"_s);

        INFO_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "processVTTFileHeader"_s, logIdentifier()), "VTT header ", header);
        downcast<InbandTextTrackPrivateClient>(client).parseWebVTTFileHeader(WTF::move(header));
    });
}

#if ENABLE(WEBCORE_SWIFT)

void InbandTextTrackPrivateAVF::processVTTSample(CMSampleBufferRef sampleBuffer, const MediaTime& presentationTime)
{
    if (!readVTTSampleBuffer(sampleBuffer))
        return;

    RetainPtr formatDescription = PAL::CMSampleBufferGetFormatDescription(sampleBuffer);

    CMSampleTimingInfo timingInfo;
    auto status = PAL::CMSampleBufferGetSampleTimingInfo(sampleBuffer, 0, &timingInfo);
    if (status) {
        ERROR_LOG(LOGIDENTIFIER, "CMSampleBufferGetSampleTimingInfo returned error ", status);
        return;
    }

    // ISOVTTCue.swift walks the boxes. Bytes too few for a box header stay for the next sample.
    auto buffer = m_sampleInputBuffer.span();
    unsigned offset = 0;
    ISOWebVTTSampleBox box;
    while (parseWebVTTSampleBoxImpl({ buffer }, offset, box)) {
        ALWAYS_LOG(LOGIDENTIFIER, "chunk type = '", FourCC { box.type }, "', size = ", box.size);

        if (!m_haveReportedVTTHeader && formatDescription)
            m_haveReportedVTTHeader = processVTTFileHeader(formatDescription.get());

        if (!box.isCue)
            continue;

        ISOWebVTTCue cueData { presentationTime, PAL::toMediaTime(timingInfo.duration), buffer, box.cue };
        notifyMainThreadClient([cueData = crossThreadCopy(WTF::move(cueData))](auto& client) mutable {
            downcast<InbandTextTrackPrivateClient>(client).parseWebVTTCueData(WTF::move(cueData));
        });
    }
    m_sampleInputBuffer.removeAt(0, offset);
}

#endif // ENABLE(WEBCORE_SWIFT)

void InbandTextTrackPrivateAVF::logRemovedCue([[maybe_unused]] const InbandGenericCue& cue) const
{
    INFO_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "removeCompletedCues"_s, logIdentifier()), "removing cue ", cue);
}

void InbandTextTrackPrivateAVF::logAddedCues([[maybe_unused]] CFIndex count, [[maybe_unused]] const MediaTime& time) const
{
    INFO_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "processAttributedStrings"_s, logIdentifier()), "added ", count, count > 1 ? " cues" : " cue", " at time ", time);
}

void InbandTextTrackPrivateAVF::logCue([[maybe_unused]] CueLog kind, [[maybe_unused]] const InbandGenericCue& cueData) const
{
    static constexpr std::array messages { "found an extension cue "_s, "updating cue "_s, "ignoring cue delivered during seek "_s, "adding cue "_s };
    INFO_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "processAttributedStrings"_s, logIdentifier()), messages[static_cast<size_t>(kind)], cueData);
}

void InbandTextTrackPrivateAVF::logNegativeLengthCues() const
{
    ERROR_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "processAttributedStrings"_s, logIdentifier()), "negative length cue(s): ", MediaTimeRange { m_currentCueStartTime, m_currentCueEndTime });
}

void InbandTextTrackPrivateAVF::notifyCue(InbandGenericCue& cueData)
{
    notifyMainThreadClient([&cueData](auto& client) {
        if (cueData.status() == GenericCueData::Status::Partial)
            downcast<InbandTextTrackPrivateClient>(client).addGenericCue(cueData);
        else
            downcast<InbandTextTrackPrivateClient>(client).updateGenericCue(cueData);
    });
}

void InbandTextTrackPrivateAVF::logVTTSampleCount([[maybe_unused]] CFIndex count, [[maybe_unused]] const MediaTime& presentationTime) const
{
    ALWAYS_LOG(WTF::Logger::LogSiteIdentifier(logClassName(), "processVTTSamples"_s, logIdentifier()), count, " sample buffers at time ", presentationTime);
}

bool InbandTextTrackPrivateAVF::readVTTSampleBuffer(CMSampleBufferRef sampleBuffer)
{
#if OS(WINDOWS) && HAVE(AVCFPLAYERITEM_CALLBACK_VERSION_2)
    return false;
#else
    RetainPtr blockBuffer = PAL::CMSampleBufferGetDataBuffer(sampleBuffer);
    auto bufferLength = PAL::CMBlockBufferGetDataLength(blockBuffer.get());
    // The size and type of an ISO box header.
    if (bufferLength < 2 * sizeof(uint32_t)) {
        ERROR_LOG(LOGIDENTIFIER, "CMSampleBuffer size length unexpectedly small ", bufferLength);
        return false;
    }

    m_sampleInputBuffer.grow(m_sampleInputBuffer.size() + bufferLength);
    PAL::CMBlockBufferCopyDataBytes(blockBuffer.get(), 0, bufferLength, m_sampleInputBuffer.mutableSpan().last(bufferLength).data());

    return true;
#endif
}

} // namespace WebCore

#endif // ENABLE(VIDEO) && (USE(AVFOUNDATION) || PLATFORM(IOS_FAMILY))
