/*
 * Copyright (C) 2014 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#ifndef InbandMetadataTextTrackPrivateAVF_h
#define InbandMetadataTextTrackPrivateAVF_h

#if ENABLE(VIDEO) && USE(AVFOUNDATION)
#include "InbandTextTrackPrivate.h"
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>

namespace WebCore {

#if ENABLE(DATACUE_VALUE)
struct IncompleteMetaDataCue {
    RefPtr<SerializedPlatformDataCue> cueData;
    MediaTime startTime;
};
#endif

class SWIFT_PRIVATE_FILEID("WebCore/InbandTextTrackPrivateAVF.swift") InbandMetadataTextTrackPrivateAVF : public InbandTextTrackPrivate {
    WTF_MAKE_TZONE_ALLOCATED(InbandMetadataTextTrackPrivateAVF);
public:
    NODELETE static Ref<InbandMetadataTextTrackPrivateAVF> create(Kind, TrackID, CueFormat);

    ~InbandMetadataTextTrackPrivateAVF();

    Kind kind() const override { return m_kind; }
    TrackID id() const override { return m_id; }
    String inBandMetadataTrackDispatchType() const override { return m_inBandMetadataTrackDispatchType; }
    void setInBandMetadataTrackDispatchType(const String& value) { m_inBandMetadataTrackDispatchType = value; }

#if ENABLE(DATACUE_VALUE)
    void addDataCue(const MediaTime& start, const MediaTime& end, Ref<SerializedPlatformDataCue>&&, const String&);
    // Implemented in Swift.
    // FIXME: Take a const MediaTime& again when @implementation can borrow a C++ value type (no radar: not yet filed).
    void updatePendingCueEndTimes(MediaTime);
#endif

    // Implemented in Swift.
    void flushPartialCues();

private:
    InbandMetadataTextTrackPrivateAVF(Kind, TrackID, CueFormat);

#if !RELEASE_LOG_DISABLED
    ASCIILiteral logClassName() const final { return "InbandMetadataTextTrackPrivateAVF"_s; }
#endif

    // FIXME: These go when Swift sees the protected hasClients and hasOneClient as protected, not private (no radar: not yet filed).
    bool hasClientsFromSwift() const { return hasClients(); }
    bool hasOneClientFromSwift() const { return hasOneClient(); }
#if ENABLE(DATACUE_VALUE)
    // FIXME: These go when Swift can call the track's logger from here, so the logs need not stay under the methods that make them (no radar: not yet filed).
    void logNegativeLengthCues(const MediaTime& end) const;
    void logFlushingCues() const;
    // FIXME: These go when Swift can form the Function that notifyMainThreadClient takes; the update's log goes with it (no radar: not yet filed).
    void notifyUpdatedCue(const IncompleteMetaDataCue&, const MediaTime& end);
    void notifyRemovedCue(const IncompleteMetaDataCue&);
#endif

    Kind m_kind;
    TrackID m_id;
    String m_inBandMetadataTrackDispatchType;
    MediaTime m_currentCueStartTime;
#if ENABLE(DATACUE_VALUE)
    Vector<IncompleteMetaDataCue> m_incompleteCues;
#endif
};

} // namespace WebCore

#endif // ENABLE(VIDEO) && USE(AVFOUNDATION)

#endif // InbandMetadataTextTrackPrivateAVF_h
