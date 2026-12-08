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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include "Helpers/PlatformUtilities.h"
#include "Helpers/cocoa/TestNSBundleExtras.h"
#include <WebCore/MediaPlayerPrivateAVFoundationObjC.h>
#include <cstdio>
#include <wtf/HashSet.h>
#include <wtf/Identified.h>
#include <wtf/StdLibExtras.h>
#include <wtf/text/StringBuilder.h>

namespace TestWebKitAPI {

// Drives MediaPlayerPrivateAVFoundationObjC through loading, exact and tolerant seeks, rate changes, play, pause and
// playing to the end, and prints each checkpoint's state and the MediaPlayerClient callbacks since the previous one. The
// expected checkpoints were recorded from the C++ implementation, so any implementation of the player's state, time,
// seek and rate handling is held to them.
class MediaPlayerPrivateAVFoundationObjCReplayClient
    : public WebCore::MediaPlayerClient
    , public Identified<WebCore::MediaPlayerClientIdentifier> {
public:
    void ref() const final { }
    void deref() const final { }

    WebCore::MediaPlayerClientIdentifier mediaPlayerClientIdentifier() const { return identifier(); }

    void createPlayer()
    {
        mediaPlayer = WebCore::MediaPlayer::create(*this, WebCore::MediaPlayerMediaEngineIdentifier::AVFoundation);
    }

    void mediaPlayerNetworkStateChanged() final { m_events.add("network"_s); }
    void mediaPlayerReadyStateChanged() final { m_events.add("ready"_s); }
    void mediaPlayerTimeChanged() final { m_events.add("time"_s); }
    void mediaPlayerDurationChanged() final { m_events.add("duration"_s); }
    void mediaPlayerRateChanged() final { m_events.add("rate"_s); }
    void mediaPlayerPlaybackStateChanged() final { m_events.add("playbackState"_s); }
    void mediaPlayerResourceNotSupported() final { m_events.add("notSupported"_s); }
    void mediaPlayerSizeChanged() final { m_events.add("size"_s); }
    void mediaPlayerFirstVideoFrameAvailable() final { m_events.add("firstFrame"_s); }
    void mediaPlayerCharacteristicChanged() final
    {
        ++m_characteristicChanges;
        m_events.add("characteristic"_s);
    }
    void mediaPlayerBufferedTimeRangesChanged() final { m_events.add("buffered"_s); }
    void mediaPlayerSeekableTimeRangesChanged() final { m_events.add("seekable"_s); }
    void mediaPlayerRenderingModeChanged() final
    {
        if (m_recordsRenderingModeChanges)
            m_events.add("renderingMode"_s);
    }
    void mediaPlayerEngineFailedToLoad() final
    {
        if (m_recordsRenderingModeChanges)
            m_events.add("engineFailed"_s);
    }
    bool mediaPlayerIsVideo() const final { return m_isVideo; }
    bool mediaPlayerShouldDisableHDR() const final { return m_shouldDisableHDR; }

    URL videoWithAudioURL() const
    {
        return [NSBundle.test_resourcesBundle URLForResource:@"video-with-audio" withExtension:@"mp4"];
    }

    static URL resourceURL(NSString *name, NSString *extension)
    {
        return [NSBundle.test_resourcesBundle URLForResource:name withExtension:extension];
    }

    static String timeString(const MediaTime& time)
    {
        if (!time.isValid())
            return "invalid"_s;
        if (time.isPositiveInfinite())
            return "+inf"_s;
        return String::number(std::round(time.toDouble() * 1000) / 1000);
    }

    static String rangesString(const WebCore::PlatformTimeRanges& ranges)
    {
        StringBuilder builder;
        builder.append('[');
        for (unsigned i = 0; i < ranges.length(); ++i)
            builder.append(i ? " "_s : ""_s, timeString(ranges.start(i)), '-', timeString(ranges.end(i)));
        builder.append(']');
        return builder.toString();
    }

    // The current time only when it can't depend on how long playback ran; otherwise whether it passed `after`.
    void checkpoint(ASCIILiteral label, std::optional<MediaTime> after = std::nullopt)
    {
        StringBuilder builder;
        builder.append(label, ": ready="_s, static_cast<unsigned>(mediaPlayer->readyState()), " network="_s, static_cast<unsigned>(mediaPlayer->networkState()),
            " paused="_s, mediaPlayer->paused(), " rate="_s, mediaPlayer->rate(), " effectiveRate="_s, mediaPlayer->effectiveRate());
        if (after)
            builder.append(" time>"_s, timeString(*after), '=', mediaPlayer->currentTime() > *after);
        else
            builder.append(" time="_s, timeString(mediaPlayer->currentTime()));
        auto size = mediaPlayer->naturalSize();
        builder.append(" duration="_s, timeString(mediaPlayer->duration()), " size="_s, size.width(), 'x', size.height(), " video="_s, mediaPlayer->hasVideo(), " audio="_s, mediaPlayer->hasAudio(),
            " buffered="_s, rangesString(mediaPlayer->buffered()), " seekable="_s, rangesString(mediaPlayer->seekable()), " events={"_s);
        Vector<String> events = copyToVector(m_events);
        std::sort(events.begin(), events.end(), codePointCompareLessThan);
        for (size_t i = 0; i < events.size(); ++i)
            builder.append(i ? ","_s : ""_s, events[i]);
        builder.append('}');
        m_events.clear();
        auto line = builder.toString();
        SAFE_FPRINTF(stderr, "AV4-REPLAY %s\n", makeUTF8CString(line));
        m_checkpoints.append(WTF::move(line));
    }

    String seek(const WebCore::SeekTarget& target)
    {
        bool done = false;
        String result;
        mediaPlayer->seekToTarget(target)->whenSettled(RunLoop::mainSingleton(), [&](auto&& settled) {
            result = settled ? makeString("seeked to "_s, timeString(*settled)) : "seek rejected"_s;
            done = true;
        });
        Util::run(&done);
        return result;
    }

    void expectCheckpoints(std::initializer_list<ASCIILiteral> expected)
    {
        ASSERT_EQ(m_checkpoints.size(), expected.size());
        size_t index = 0;
        for (auto& line : expected)
            EXPECT_STREQ(Util::toSTD(m_checkpoints[index++]).c_str(), line.characters());
    }

    // The engine's own readiness and asset answers, read from the engine that the load created even if the media player
    // later moves on to another engine.
    void engineCheckpoint(ASCIILiteral label, WebCore::MediaPlayerPrivateInterface& engine)
    {
        StringBuilder builder;
        auto size = engine.naturalSize();
        bool progressed = false;
        bool answered = false;
        engine.didLoadingProgressAsync([&](bool value) {
            progressed = value;
            answered = true;
        });
        Util::run(&answered);
        builder.append(label, ": ready="_s, static_cast<unsigned>(engine.readyState()), " network="_s, static_cast<unsigned>(engine.networkState()),
            " paused="_s, engine.paused(), " duration="_s, timeString(engine.duration()),
            " size="_s, size.width(), 'x', size.height(), " video="_s, engine.hasVideo(), " audio="_s, engine.hasAudio(),
            // No hasClosedCaptions(): it is AVFoundation's answer about the asset's legible media-selection group,
            // read by C++ the port leaves unchanged, and AVFoundation gives the same file a legible option in some
            // processes and not in others, so the replay does not hold the engine to it.
            " loadType="_s, static_cast<unsigned>(engine.movieLoadType()),
            " minSeekable="_s, timeString(engine.minTimeSeekable()), " maxSeekable="_s, timeString(engine.maxTimeSeekable()),
            " progressed="_s, progressed, " fileSize="_s, engine.fileSize(), " errorCode="_s, engine.platformErrorCode(),
            " startDate="_s, timeString(engine.getStartDate()), " layer="_s, !!engine.platformLayer(),
            " frame="_s, engine.hasAvailableVideoFrame(), " fullscreen="_s, engine.supportsFullscreen(), " events={"_s);
        Vector<String> events = copyToVector(m_events);
        std::sort(events.begin(), events.end(), codePointCompareLessThan);
        for (size_t i = 0; i < events.size(); ++i)
            builder.append(i ? ","_s : ""_s, events[i]);
        builder.append('}');
        m_events.clear();
        auto line = builder.toString();
        SAFE_FPRINTF(stderr, "AV4D-REPLAY %s\n", makeUTF8CString(line));
        m_checkpoints.append(WTF::move(line));
    }

    RefPtr<WebCore::MediaPlayerPrivateInterface> loadAVFoundation(const URL& url)
    {
        mediaPlayer->load(url, { });
        return mediaPlayer->playerPrivate();
    }

    RefPtr<WebCore::MediaPlayer> mediaPlayer;
    HashSet<String> m_events;
    Vector<String> m_checkpoints;
    uint64_t m_characteristicChanges { 0 };
    bool m_recordsRenderingModeChanges { false };
    bool m_isVideo { false };
    bool m_shouldDisableHDR { false };
};

// A test fixture that makes the client's player before each test and drops it after. The benchmark uses the client alone.
class MediaPlayerPrivateAVFoundationObjCReplay
    : public testing::Test
    , public MediaPlayerPrivateAVFoundationObjCReplayClient {
public:
    void SetUp() final { createPlayer(); }
    void TearDown() final { mediaPlayer = nullptr; }
};

} // namespace TestWebKitAPI
