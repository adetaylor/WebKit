/*
 * Copyright (C) 2011-2026 Apple Inc. All rights reserved.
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

#if ENABLE(VIDEO) && USE(AVFOUNDATION)

#include "MediaPlayerPrivateAVFoundation.h"

#include "DocumentLoader.h"
#include "FloatConversion.h"
#include "GraphicsContext.h"
#include "InbandTextTrackPrivateAVF.h"
#include "InbandTextTrackPrivateClient.h"
#include "Logging.h"
#include "PlatformLayer.h"
#include "PlatformTimeRanges.h"
#include "Settings.h"
#include <CoreMedia/CoreMedia.h>
#include <JavaScriptCore/DataView.h>
#include <JavaScriptCore/HeapInlines.h>
#include <JavaScriptCore/TypedArrayInlines.h>
#include <JavaScriptCore/Uint16Array.h>
#include <wtf/MainThread.h>
#include <wtf/NativePromise.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/SoftLinking.h>
#include <wtf/SortedArrayMap.h>
#include <wtf/StdLibExtras.h>
#include <wtf/StringPrintStream.h>
#include <wtf/URL.h>
#include <wtf/text/CString.h>

namespace WebCore {

MediaPlayerPrivateAVFoundation::MediaPlayerPrivateAVFoundation(MediaPlayer& player)
    : m_player(player)
    , m_networkState(MediaPlayer::NetworkState::Empty)
    , m_readyState(MediaPlayer::ReadyState::HaveNothing)
    , m_preload(MediaPlayer::Preload::Auto)
#if !RELEASE_LOG_DISABLED
    , m_logger(player.mediaPlayerLogger())
    , m_logIdentifier(player.mediaPlayerLogIdentifier())
#endif
    , m_cachedDuration(MediaTime::invalidTime())
    , m_maxTimeLoadedAtLastDidLoadingProgress(MediaTime::invalidTime())
    , m_delayCharacteristicsChangedNotification(0)
    , m_assetIsPlayable(false)
    , m_pageIsVisible(false)
    , m_loadingMetadata(false)
    , m_isAllowedToRender(false)
    , m_cachedHasAudio(false)
    , m_cachedHasVideo(false)
    , m_cachedHasCaptions(false)
    , m_ignoreLoadStateChanges(false)
    , m_haveReportedFirstVideoFrame(false)
    , m_characteristicsChanged(false)
    , m_shouldMaintainAspectRatio(true)
    , m_seeking(false)
{
    INFO_LOG(LOGIDENTIFIER);
}

MediaPlayerPrivateAVFoundation::~MediaPlayerPrivateAVFoundation()
{
    INFO_LOG(LOGIDENTIFIER);
    setIgnoreLoadStateChanges(true);
}

// FIXME: Move these three to Swift when Swift no longer retains the player around each virtual call (no radar: not yet filed).
MediaPlayerPrivateAVFoundation::MediaRenderingMode MediaPlayerPrivateAVFoundation::currentRenderingMode() const
{
    if (hasVideoInlineLayer())
        return MediaRenderingMode::MediaRenderingToLayer;

    if (hasContextRenderer())
        return MediaRenderingMode::MediaRenderingToContext;

    return MediaRenderingMode::MediaRenderingNone;
}

MediaPlayerPrivateAVFoundation::MediaRenderingMode MediaPlayerPrivateAVFoundation::preferredRenderingMode() const
{
    if (assetStatus() == MediaPlayerAVAssetStatusUnknown)
        return MediaRenderingMode::MediaRenderingNone;

    if (m_readyState >= MediaPlayer::ReadyState::HaveMetadata && !haveBeenAskedToPaint())
        return MediaRenderingMode::MediaRenderingToLayer;

    RefPtr player = m_player.get();
    if (supportsAcceleratedRendering() && player && player->renderingCanBeAccelerated())
        return MediaRenderingMode::MediaRenderingToLayer;

    return MediaRenderingMode::MediaRenderingToContext;
}

MediaPlayerMovieLoadType MediaPlayerPrivateAVFoundation::movieLoadType() const
{
    if (!metaDataAvailable() || assetStatus() == MediaPlayerAVAssetStatusUnknown)
        return MediaPlayer::MovieLoadType::Unknown;

    if (isHLS())
        return MediaPlayer::MovieLoadType::HttpLiveStream;

    return MediaPlayer::MovieLoadType::Download;
}

void MediaPlayerPrivateAVFoundation::setNeedsRenderingModeChanged()
{
    if (m_needsRenderingModeChanged)
        return;
    m_needsRenderingModeChanged = true;

    ALWAYS_LOG(LOGIDENTIFIER);

    queueTaskOnEventLoop([weakThis = ThreadSafeWeakPtr { *this }] {
        if (RefPtr protectedThis = weakThis.get())
            protectedThis->renderingModeChanged();
    });
}

void MediaPlayerPrivateAVFoundation::load(const String& url)
{
    ALWAYS_LOG(LOGIDENTIFIER);

    setNetworkState(m_preload == MediaPlayer::Preload::None ? MediaPlayer::NetworkState::Idle : MediaPlayer::NetworkState::Loading);
    setReadyState(MediaPlayer::ReadyState::HaveNothing);

    m_assetURL = URL({ }, url);
    m_requestedOrigin = SecurityOrigin::create(m_assetURL);

    // Don't do any more work if the url is empty.
    if (!url.length())
        return;

    setPreload(m_preload);
}

void MediaPlayerPrivateAVFoundation::load(const URL& url, const LoadOptions& options)
{
    m_disableTeardownOnVisibilityChange = options.disableTeardownOnVisibilityChange;
    load(url.string());
}

#if ENABLE(MEDIA_SOURCE)
void MediaPlayerPrivateAVFoundation::load(const URL&, const LoadOptions&, MediaSourcePrivateClient&)
{
    setNetworkState(MediaPlayer::NetworkState::FormatError);
}
#endif

Ref<MediaTimePromise> MediaPlayerPrivateAVFoundation::seekToTarget(const SeekTarget& target)
{
    m_seekPromise.emplace(PlatformMediaError::Cancelled);
    if (m_seeking) {
        ALWAYS_LOG(LOGIDENTIFIER, "saving pending seek");
        m_pendingSeek = [weakThis = ThreadSafeWeakPtr { * this }, target] {
            if (RefPtr protectedThis = weakThis.get())
                protectedThis->seekInternal(target);
        };
        return *m_seekPromise;
    }

    Ref promise = m_seekPromise->promise();
    seekInternal(target);
    return promise;
}

const PlatformTimeRanges& MediaPlayerPrivateAVFoundation::buffered() const
{
    return platformBufferedTimeRanges();
}

MediaTime MediaPlayerPrivateAVFoundation::maxTimeSeekable() const
{
    if (!metaDataAvailable())
        return MediaTime::zeroTime();

    if (!m_cachedMaxTimeSeekable)
        m_cachedMaxTimeSeekable = platformMaxTimeSeekable();

    return m_cachedMaxTimeSeekable;
}

MediaTime MediaPlayerPrivateAVFoundation::minTimeSeekable() const
{
    if (!metaDataAvailable())
        return MediaTime::zeroTime();

    if (!m_cachedMinTimeSeekable)
        m_cachedMinTimeSeekable = platformMinTimeSeekable();

    return m_cachedMinTimeSeekable;
}

void MediaPlayerPrivateAVFoundation::setResolvedURL(URL&& resolvedURL)
{
    m_resolvedURL = WTF::move(resolvedURL);
    m_resolvedOrigin = SecurityOrigin::create(m_resolvedURL);
}

void MediaPlayerPrivateAVFoundation::resolveSeekPromiseIfNeeded()
{
    if (m_readyState < MediaPlayer::ReadyState::HaveCurrentData || m_seeking)
        return;
    if (auto seekPromise = std::exchange(m_seekPromise, std::nullopt)) {
        ALWAYS_LOG(LOGIDENTIFIER, "resolving seekPromise at time: ", m_lastSeekTime);
        seekPromise->resolve(m_lastSeekTime);
    }
}

RefPtr<InbandTextTrackPrivateAVF> MediaPlayerPrivateAVFoundation::textTrackAt(size_t index) const
{
    return m_textTracks[index];
}

void MediaPlayerPrivateAVFoundation::clearTextTrackList()
{
    m_textTracks.clear();
}

void MediaPlayerPrivateAVFoundation::queueTaskOnEventLoop(Function<void()>&& task)
{
    ASSERT_WITH_SECURITY_IMPLICATION(isMainThread());
    if (RefPtr player = m_player.get())
        player->queueTaskOnEventLoop(WTF::move(task));
}

bool MediaPlayerPrivateAVFoundation::runPendingSeek()
{
    auto pendingSeek = std::exchange(m_pendingSeek, nullptr);
    if (!pendingSeek)
        return false;
    ALWAYS_LOG(LOGIDENTIFIER, "issuing pending seek");
    pendingSeek();
    return true;
}

bool MediaPlayerPrivateAVFoundation::willLogFromSwift(MediaPlayerAVFoundationLogLevel level, [[maybe_unused]] bool tellsObserversOnce) const
{
#if !RELEASE_LOG_DISABLED
    // The logger filters again, and tells its observers. A line that logFromSwift's macros log tells them there instead,
    // so it is built when the logger would emit it or an observer would take it.
    switch (level) {
    case MediaPlayerAVFoundationLogLevel::Always:
    case MediaPlayerAVFoundationLogLevel::Error:
        return logger().enabled() || (tellsObserversOnce && Logger::hasMessageHandlerObservers());
    case MediaPlayerAVFoundationLogLevel::Info:
        return tellsObserversOnce ? (logger().enabled() && logChannel().state != WTFLogChannelState::Off && logChannel().level >= WTFLogLevel::Info) || Logger::hasMessageHandlerObservers() : logger().willLog(logChannel(), WTFLogLevel::Info, { });
    case MediaPlayerAVFoundationLogLevel::Debug:
        return logger().willLog(logChannel(), WTFLogLevel::Debug, { });
    }
#else
    UNUSED_PARAM(level);
#endif
    return false;
}

void MediaPlayerPrivateAVFoundation::logFromSwift(MediaPlayerAVFoundationLogLevel level, WTF::SpanUInt8 message NOESCAPE) const
{
#if !RELEASE_LOG_DISABLED
    // A message that starts with a unit separator is the log site's method, then each argument the logger takes as a value,
    // each after a unit separator. A method that contains "::" is the whole site name. Any other message is one text, logged under this function's name.
    static constexpr uint8_t separator = 0x1F;
    if (message.empty() || message[0] != separator) {
        auto text = String::fromUTF8(message);
        switch (level) {
        case MediaPlayerAVFoundationLogLevel::Always:
            ALWAYS_LOG(LOGIDENTIFIER, text);
            return;
        case MediaPlayerAVFoundationLogLevel::Error:
            ERROR_LOG(LOGIDENTIFIER, text);
            return;
        case MediaPlayerAVFoundationLogLevel::Info:
            INFO_LOG(LOGIDENTIFIER, text);
            return;
        case MediaPlayerAVFoundationLogLevel::Debug:
            DEBUG_LOG(LOGIDENTIFIER, text);
            return;
        }
        return;
    }

    auto parts = String::fromUTF8(message.subspan(1)).splitAllowingEmptyEntries(separator);
    if (parts.isEmpty())
        return;

    String method = parts[0];
    CString methodName { byteCast<char>(method.utf8().span()) };
    Logger::LogSiteIdentifier identifier = method.contains("::"_s) ? Logger::LogSiteIdentifier(methodName.data(), logIdentifier()) : Logger::LogSiteIdentifier(logClassName(), methodName.data(), logIdentifier());

    auto log = [&](const auto&... arguments) {
        switch (level) {
        case MediaPlayerAVFoundationLogLevel::Always:
            ALWAYS_LOG(identifier, arguments...);
            return;
        case MediaPlayerAVFoundationLogLevel::Error:
            ERROR_LOG(identifier, arguments...);
            return;
        case MediaPlayerAVFoundationLogLevel::Info:
            INFO_LOG(identifier, arguments...);
            return;
        case MediaPlayerAVFoundationLogLevel::Debug:
            DEBUG_LOG(identifier, arguments...);
            return;
        }
    };

    switch (parts.size()) {
    case 1:
        return log();
    case 2:
        return log(parts[1]);
    case 3:
        return log(parts[1], parts[2]);
    case 4:
        return log(parts[1], parts[2], parts[3]);
    case 5:
        return log(parts[1], parts[2], parts[3], parts[4]);
    case 6:
        return log(parts[1], parts[2], parts[3], parts[4], parts[5]);
    case 7:
        return log(parts[1], parts[2], parts[3], parts[4], parts[5], parts[6]);
    case 8:
        return log(parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]);
    default:
        return log(parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7], parts[8]);
    }
#else
    UNUSED_PARAM(level);
    UNUSED_PARAM(message);
#endif
}

#if !RELEASE_LOG_DISABLED
WTFLogChannel& MediaPlayerPrivateAVFoundation::logChannel() const
{
    return LogMedia;
}
#endif


String convertEnumerationToString(MediaPlayerPrivateAVFoundation::MediaRenderingMode enumerationValue)
{
    static const std::array<NeverDestroyed<String>, 3> values {
        MAKE_STATIC_STRING_IMPL("MediaRenderingNone"),
        MAKE_STATIC_STRING_IMPL("MediaRenderingToContext"),
        MAKE_STATIC_STRING_IMPL("MediaRenderingToLayer"),
    };
    static_assert(static_cast<size_t>(MediaPlayerPrivateAVFoundation::MediaRenderingMode::MediaRenderingNone) == 0, "MediaRenderingMode::MediaRenderingNone is not 0 as expected");
    static_assert(static_cast<size_t>(MediaPlayerPrivateAVFoundation::MediaRenderingMode::MediaRenderingToContext) == 1, "MediaRenderingMode::MediaRenderingToContext is not 1 as expected");
    static_assert(static_cast<size_t>(MediaPlayerPrivateAVFoundation::MediaRenderingMode::MediaRenderingToLayer) == 2, "MediaRenderingMode::MediaRenderingToLayer is not 2 as expected");
    ASSERT(static_cast<size_t>(enumerationValue) < std::size(values));
    return values[static_cast<size_t>(enumerationValue)];
}

} // namespace WebCore

#endif
