/*
 * Copyright (C) 2014-2026 Apple Inc. All rights reserved.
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

#include "config.h"
#include "MediaElementSession.h"

#if ENABLE(VIDEO)

#include "AudioTrack.h"
#include "AudioTrackConfiguration.h"
#include "AudioTrackList.h"
#include "Chrome.h"
#include "ChromeClient.h"
#include "DocumentFullscreen.h"
#include "DocumentLoader.h"
#include "DocumentQuirks.h"
#include "DocumentView.h"
#include "ElementInlines.h"
#include "HTMLAudioElement.h"
#include "HTMLMediaElement.h"
#include "HTMLNames.h"
#include "HTMLVideoElement.h"
#include "HitTestResult.h"
#include "LocalFrame.h"
#include "LocalFrameView.h"
#include "Logging.h"
#include "MediaUsageInfo.h"
#include "Navigator.h"
#include "NowPlayingInfo.h"
#include "Page.h"
#include "PlatformMediaSessionManager.h"
#include "RenderBoxInlines.h"
#include "RenderMediaInlines.h"
#include "RenderObjectInlines.h"
#include "RenderView.h"
#include "ScriptController.h"
#include "Settings.h"
#include "SourceBuffer.h"
#include "TextTrack.h"
#include "TextTrackList.h"
#include "UserGestureIndicator.h"
#include "VideoTrack.h"
#include "VideoTrackConfiguration.h"
#include "VideoTrackList.h"
#include <wtf/CryptographicallyRandomNumber.h>
#include <wtf/RunLoop.h>
#include <wtf/RuntimeApplicationChecks.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/StringBuilder.h>

#if ENABLE(MEDIA_SESSION)
#include "MediaMetadata.h"
#include "MediaPositionState.h"
#include "MediaSession.h"
#include "MediaSessionPlaybackState.h"
#include "NavigatorMediaSession.h"
#endif

#if PLATFORM(IOS_FAMILY)
#include "AudioSession.h"
#include "EventTarget.h"
#include <wtf/cocoa/RuntimeApplicationChecksCocoa.h>
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(MediaElementSession);

static const Seconds clientDataBufferingTimerThrottleDelay { 100_ms };
static const Seconds elementMainContentCheckInterval { 250_ms };

static bool isElementRectMostlyInMainFrame(const HTMLMediaElement&);

#if !RELEASE_LOG_DISABLED

static String restrictionNames(MediaElementSession::BehaviorRestrictions restriction)
{
    StringBuilder restrictionBuilder;
#define CASE(restrictionType) \
    if (restriction & MediaElementSession::restrictionType) { \
        if (!restrictionBuilder.isEmpty()) \
            restrictionBuilder.append(", "_s); \
        restrictionBuilder.append(#restrictionType ## _s); \
    } \

    CASE(NoRestrictions)
    CASE(RequireUserGestureForLoad)
    CASE(RequireUserGestureForVideoRateChange)
    CASE(RequireUserGestureForAudioRateChange)
    CASE(RequireUserGestureForFullscreen)
    CASE(RequirePageConsentToLoadMedia)
    CASE(RequirePageConsentToResumeMedia)
    CASE(RequireUserGestureToShowPlaybackTargetPicker)
    CASE(WirelessVideoPlaybackDisabled)
    CASE(RequireUserGestureToAutoplayToExternalDevice)
    CASE(AutoPreloadingNotPermitted)
    CASE(InvisibleAutoplayNotPermitted)
    CASE(OverrideUserGestureRequirementForMainContent)
    CASE(RequireUserGestureToControlControlsManager)
    CASE(RequirePlaybackToControlControlsManager)
    CASE(RequireUserGestureForVideoDueToLowPowerMode)
    CASE(RequireUserGestureForVideoDueToAggressiveThermalMitigation)
    CASE(RequireUserGestureToStartAudiblePlaybackWhenHidden)

    return restrictionBuilder.toString();
}

#endif

NODELETE static bool pageExplicitlyAllowsElementToAutoplayInline(const HTMLMediaElement& element)
{
    auto& document = element.document();
    auto* page = document.page();
    return document.isMediaDocument() && !document.ownerElement() && page && page->allowsMediaDocumentInlinePlayback();
}

#if ENABLE(MEDIA_SESSION)
class MediaElementSessionObserver : public MediaSessionObserver, public RefCounted<MediaElementSessionObserver> {
    WTF_MAKE_TZONE_ALLOCATED(MediaElementSessionObserver);
public:
    static Ref<MediaElementSessionObserver> create(MediaElementSession& session, const Ref<MediaSession>& mediaSession)
    {
        return adoptRef(*new MediaElementSessionObserver(session, mediaSession));
    }

    ~MediaElementSessionObserver()
    {
        m_mediaSession->removeObserver(*this);
    }

    NODELETE void ref() const final { RefCounted::ref(); }
    void deref() const final { RefCounted::deref(); }

    void metadataChanged(const RefPtr<MediaMetadata>& metadata) final
    {
        if (m_session)
            protect(m_session)->metadataChanged(metadata);
    }
    void positionStateChanged(const std::optional<MediaPositionState>& state) final
    {
        if (m_session)
            protect(m_session)->positionStateChanged(state);
    }
    void playbackStateChanged(MediaSessionPlaybackState state) final
    {
        if (m_session)
            m_session->playbackStateChanged(state);
    }
    void actionHandlersChanged()
    {
        if (m_session)
            protect(m_session)->actionHandlersChanged();
    }
private:
    MediaElementSessionObserver(MediaElementSession& session, const Ref<MediaSession>& mediaSession)
        : m_session(session), m_mediaSession(mediaSession)
    {
        m_mediaSession->addObserver(*this);
    }

    WeakPtr<MediaElementSession> m_session;
    const Ref<MediaSession> m_mediaSession;
};

WTF_MAKE_TZONE_ALLOCATED_IMPL(MediaElementSessionObserver);
#endif

MediaElementSession::MediaElementSession(HTMLMediaElement& element)
    : PlatformMediaSession(element)
    , m_element(element)
    , m_restrictions(NoRestrictions)
#if ENABLE(WIRELESS_PLAYBACK_TARGET)
    , m_targetAvailabilityChangedTimer(*this, &MediaElementSession::targetAvailabilityChangedTimerFired)
#endif
    , m_mainContentCheckTimer(*this, &MediaElementSession::mainContentCheckTimerFired)
    , m_clientDataBufferingTimer(*this, &MediaElementSession::clientDataBufferingTimerFired)
{
}

MediaElementSession::~MediaElementSession()
{
#if ENABLE(MEDIA_USAGE)
    RefPtr element = m_element.get();
    if (!element)
        return;

    RefPtr page = element->document().page();
    if (page && m_haveAddedMediaUsageManagerSession)
        page->chrome().client().removeMediaUsageManagerSession(mediaSessionIdentifier());
#endif
}

void MediaElementSession::addMediaUsageManagerSessionIfNecessary()
{
#if ENABLE(MEDIA_USAGE)
    RefPtr element = m_element.get();
    if (!element)
        return;

    if (m_haveAddedMediaUsageManagerSession)
        return;

    RefPtr page = element->document().page();
    if (!page)
        return;

    m_haveAddedMediaUsageManagerSession = true;
    page->chrome().client().addMediaUsageManagerSession(mediaSessionIdentifier(), element->sourceApplicationIdentifier(), element->document().url());
#endif
}

void MediaElementSession::registerWithDocument(Document& document)
{
#if ENABLE(WIRELESS_PLAYBACK_TARGET)
    document.addPlaybackTargetPickerClient(*this);
#else
    UNUSED_PARAM(document);
#endif
    ensureIsObservingMediaSession();
}

void MediaElementSession::unregisterWithDocument(Document& document)
{
    if (RefPtr manager = sessionManager())
        manager->removeSession(*this);

#if ENABLE(WIRELESS_PLAYBACK_TARGET)
    document.removePlaybackTargetPickerClient(*this);
#else
    UNUSED_PARAM(document);
#endif
#if ENABLE(MEDIA_SESSION)
    m_observer = nullptr;
#endif
}

Ref<GenericPromise> MediaElementSession::clientWillBeginPlayback()
{
    return PlatformMediaSession::clientWillBeginPlayback()->whenSettled(RunLoop::mainSingleton(), [weakThis = WeakPtr { *this }](auto&& result) {
        RefPtr protectedThis = weakThis.get();
        if (!protectedThis || !result)
            return GenericPromise::createAndReject();

        protectedThis->m_elementIsHiddenBecauseItWasRemovedFromDOM = false;
        protectedThis->updateClientDataBuffering();

#if ENABLE(MEDIA_SESSION)
        if (RefPtr session = protectedThis->mediaSession())
            session->willBeginPlayback();
#endif

        return GenericPromise::createAndResolve();
    });
}

void MediaElementSession::scheduleClientDataBufferingCheck()
{
    if (!m_clientDataBufferingTimer.isActive())
        m_clientDataBufferingTimer.startOneShot(clientDataBufferingTimerThrottleDelay);
}

void MediaElementSession::addBehaviorRestriction(BehaviorRestrictions restrictions)
{
    if (restrictions & ~m_restrictions)
        INFO_LOG(LOGIDENTIFIER, "adding ", restrictionNames(restrictions & ~m_restrictions));

    m_restrictions |= restrictions;

    if (restrictions & OverrideUserGestureRequirementForMainContent)
        m_mainContentCheckTimer.startRepeating(elementMainContentCheckInterval);
}

#if !RELEASE_LOG_DISABLED

static ASCIILiteral mediaGestureReasonString(Document::MediaGestureReason reason)
{
    switch (reason) {
    case Document::MediaGestureReason::None: return "None"_s;
    case Document::MediaGestureReason::ActiveToken: return "ActiveToken"_s;
    case Document::MediaGestureReason::TransientActivation: return "TransientActivation"_s;
    case Document::MediaGestureReason::MediaFinishedGrace: return "MediaFinishedGrace"_s;
    case Document::MediaGestureReason::InheritsFromDocumentSetting: return "InheritsFromDocumentSetting"_s;
    case Document::MediaGestureReason::InheritedUserGesturesQuirk: return "InheritedUserGesturesQuirk"_s;
    }
    return "Unknown"_s;
}

#endif

std::expected<void, MediaPlaybackDenialExplanation> MediaElementSession::playbackStateChangePermitted(MediaPlaybackState state, ForAutoplay forAutoplay) const
{
    RefPtr element = m_element.get();
    auto makeUnexpectedDenial = [](MediaPlaybackDenialReason reason, const String& explanation) {
        return makeUnexpected<MediaPlaybackDenialExplanation>({ reason, explanation });
    };

    if (!element || element->isSuspended())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::InvalidState, "Element is suspended"_s);

    Ref document = element->document();
    RefPtr page = document->page();
    if (!page || page->mediaPlaybackIsSuspended())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::PageConsentRequired, "Playback is suspended"_s);

    if (document->isMediaDocument() && !document->ownerElement())
        return { };

    if (startingAudiblePlaybackWhileHiddenRequiresUserGesture(state, forAutoplay, *element, document))
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "User gesture required to start audible playback when not visible"_s);

    RefPtr mainFrameDocument = document->mainFrameDocument();

    // Deny an audible element from starting while another element in the document is already playing audio,
    // unless a user gesture is being directly processed.
    if (mainFrameDocument && mainFrameDocument->quirks().shouldBlockAudiblePlaybackWhileAudioIsPlaying()
        && state == MediaPlaybackState::Playing
        && !element->muted() && element->volume() && element->hasAudio() && !element->isPlaying()
        && document->mediaState().contains(MediaProducerMediaState::IsPlayingAudio)
        && document->mediaUserGestureReason() != Document::MediaGestureReason::ActiveToken) {
        ALWAYS_LOG(LOGIDENTIFIER, "denying audible playback while another element is playing audio; gesture reason = ", mediaGestureReasonString(document->mediaUserGestureReason()));
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Another audible media element is already playing"_s);
    }

    if (pageExplicitlyAllowsElementToAutoplayInline(*element))
        return { };

    if (requiresFullscreenForVideoPlayback() && !fullscreenPermitted())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::FullscreenRequired, "Fullscreen restriction"_s);

    if (m_restrictions & OverrideUserGestureRequirementForMainContent && updateIsMainContent())
        return { };

#if ENABLE(MEDIA_STREAM)
    if (element->hasMediaStreamSrcObject()) {
        if (document->isCapturing())
            return { };
        if (document->mediaState() & MediaProducerMediaState::IsPlayingAudio)
            return { };
    }
#endif

    // FIXME: Why are we checking top-level document only for PerDocumentAutoplayBehavior?
    if (!mainFrameDocument) {
        LOG_ONCE(SiteIsolation, "Unable to properly calculate MediaElementSession::playbackStateChangePermitted() without access to the main frame document ");
    }

    if (mainFrameDocument
        && mainFrameDocument->quirks().requiresUserGestureToPauseInPictureInPicture()
        && element->fullscreenMode() & HTMLMediaElementEnums::VideoFullscreenModePictureInPicture
        && !element->paused() && state == MediaPlaybackState::Paused
        && !document->processingUserGestureForMedia())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Quirk requires user gesture to pause in Picture-in-Picture"_s);

#if ENABLE(VIDEO_PRESENTATION_MODE)
    if (document->quirks().requiresUserGestureToPauseInFullscreenAfterOrientationChange()
        && element->fullscreenMode() & HTMLMediaElementEnums::VideoFullscreenModeStandard
        && !element->paused() && state == MediaPlaybackState::Paused
        && !UserGestureIndicator::processingUserGestureForMedia()
        && (MonotonicTime::now() - page->lastOrientationChangeTime()) < 500_ms)
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Quirk requires user gesture to pause in fullscreen after an orientation change"_s);
#endif

#if ENABLE(FULLSCREEN_API)
    if (mainFrameDocument && mainFrameDocument->quirks().requiresUserGestureToPlayInFullscreen() && protect(document->fullscreen())->fullscreenElement() && state == MediaPlaybackState::Playing && element->paused()) {
        auto lastPause = element->lastUserPauseTime();
        bool reboundFromRecentPause = lastPause.isFinite() && (MonotonicTime::now() - lastPause) < 500_ms;
        if (!document->processingUserGestureForMedia() || reboundFromRecentPause)
            return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Quirk requires user gesture to play while in fullscreen"_s);
    }
#endif
    if (mainFrameDocument
        && mainFrameDocument->mediaState() & MediaProducerMediaState::HasUserInteractedWithMediaElement
        && mainFrameDocument->quirks().needsPerDocumentAutoplayBehavior())
        return { };

    if (document->quirks().needsYouTubeEmbedAutoplayQuirk())
        return { };

    if (m_restrictions & RequireUserGestureForVideoRateChange && element->isVideo() && !document->processingUserGestureForMedia())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "User gesture required for video rate change"_s);

    if (m_restrictions & RequireUserGestureForAudioRateChange && (!element->isVideo() || element->hasAudio()) && !element->muted() && element->volume() && !document->processingUserGestureForMedia())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "User gesture required for audio rate change"_s);

    if (m_restrictions & RequirePageVisibilityToPlayAudio && (!element->isVideo() || element->hasAudio()) && !element->muted() && element->volume() && element->elementIsHidden())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Page visibility required for audio rate change"_s);

    if (m_restrictions & RequireUserGestureForVideoDueToLowPowerMode && element->isVideo() && !document->processingUserGestureForMedia())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Video low power mode restriction"_s);

    if (m_restrictions & RequireUserGestureForVideoDueToAggressiveThermalMitigation && element->isVideo() && !document->processingUserGestureForMedia())
        return makeUnexpectedDenial(MediaPlaybackDenialReason::UserGestureRequired, "Video aggressive thermal mitigation"_s);

    return { };
}

bool MediaElementSession::autoplayPermitted() const
{
    RefPtr element = m_element.get();
    if (!element)
        return false;

    Ref document = element->document();
    if (document->backForwardCacheState() != Document::NotInBackForwardCache)
        return false;
    if (document->activeDOMObjectsAreSuspended())
        return false;

    if (!hasBehaviorRestriction(MediaElementSession::InvisibleAutoplayNotPermitted))
        return true;

    if (autoplayPermittedWhileInvisible(*element))
        return true;

    CheckedPtr renderer = element->renderer();
    if (!renderer) {
        ALWAYS_LOG(LOGIDENTIFIER, "Returning FALSE because element has no renderer");
        return false;
    }
    if (renderer->style().visibility() != Visibility::Visible) {
        ALWAYS_LOG(LOGIDENTIFIER, "Returning FALSE because element is not visible");
        return false;
    }
    if (protect(renderer->view().frameView())->isOffscreen()) {
        ALWAYS_LOG(LOGIDENTIFIER, "Returning FALSE because frame is offscreen");
        return false;
    }
    if (renderer->visibleInViewportState() != VisibleInViewportState::Yes) {
        ALWAYS_LOG(LOGIDENTIFIER, "Returning FALSE because element is not visible in the viewport");
        return false;
    }
    return true;
}

bool MediaElementSession::canShowControlsManager(PlaybackControlsPurpose purpose) const
{
    RefPtr element = m_element.get();
    if (!element)
        return false;

    if (element->isSuspended() || !element->inActiveDocument()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: isSuspended()");
        return false;
    }

    if (element->isFullscreen()) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE: is fullscreen");
        return true;
    }

#if PLATFORM(APPLETV)
    if (purpose == MediaElementSession::PlaybackControlsPurpose::NowPlaying
        && hasBehaviorRestriction(RequirePageVisibilityForVideoToBeNowPlaying)
        && element->isVideo()
        && !protect(protect(element->document())->page())->isVisibleAndActive()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: NowPlaying restricted for video in a page that is not visible");
        return false;
    }
#endif

    if (element->muted()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: muted");
        return false;
    }

    if (element->document().isMediaDocument() && (element->document().frame() && element->document().frame()->isMainFrame())) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE: is media document");
        return true;
    }

    RefPtr manager = sessionManager();
    bool registeredAsNowPlayingApplication = manager && manager->registeredAsNowPlayingApplication();
    if (protect(client())->presentationType() == MediaType::Audio && purpose == PlaybackControlsPurpose::NowPlaying) {
        if (!element->hasSource()
            || element->error()
            || (!isLongEnoughForMainContent() && !registeredAsNowPlayingApplication)) {
            INFO_LOG(LOGIDENTIFIER, "returning FALSE: audio too short for NowPlaying");
            return false;
        }
    }

    if (protect(client())->presentationType() == MediaType::Audio && (purpose == PlaybackControlsPurpose::ControlsManager || purpose == PlaybackControlsPurpose::MediaSession)) {
        if (!hasBehaviorRestriction(RequireUserGestureToControlControlsManager) || protect(element->document())->processingUserGestureForMedia()) {
            INFO_LOG(LOGIDENTIFIER, "returning TRUE: audio element with user gesture");
            return true;
        }

        if (element->isPlaying() && allowsPlaybackControlsForAutoplayingAudio()) {
            INFO_LOG(LOGIDENTIFIER, "returning TRUE: user has played media before");
            return true;
        }

        INFO_LOG(LOGIDENTIFIER, "returning FALSE: audio element is not suitable");
        return false;
    }

    if (purpose == PlaybackControlsPurpose::ControlsManager && !isElementRectMostlyInMainFrame(*element)) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: not in main frame");
        return false;
    }

    if (!element->hasAudio() && !element->hasEverHadAudio()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: no audio");
        return false;
    }

    if (!playbackStateChangePermitted(MediaPlaybackState::Playing)) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: playback not permitted");
        return false;
    }

    if (!hasBehaviorRestriction(RequireUserGestureToControlControlsManager) || protect(element->document())->processingUserGestureForMedia()) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE: no user gesture required");
        return true;
    }

    if (purpose == PlaybackControlsPurpose::ControlsManager && hasBehaviorRestriction(RequirePlaybackToControlControlsManager) && !element->isPlaying()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: needs to be playing");
        return false;
    }

    if (purpose != PlaybackControlsPurpose::MediaSession && !element->hasEverNotifiedAboutPlaying()) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE: hasn't fired playing notification");
        return false;
    }

#if ENABLE(FULLSCREEN_API)
    // Elements which are not descendants of the current fullscreen element cannot be main content.
    if (RefPtr documentFullscreen = element->document().fullscreenIfExists()) {
        RefPtr fullscreenElement = documentFullscreen->fullscreenElement();
        if (fullscreenElement && !element->isDescendantOf(*fullscreenElement)) {
            INFO_LOG(LOGIDENTIFIER, "returning FALSE: outside of full screen");
            return false;
        }
    }
#endif

    // Only allow the main content heuristic to forbid videos from showing up if our purpose is the controls manager.
    if (purpose == PlaybackControlsPurpose::ControlsManager && element->isVideo()) {
        if (!element->renderer()) {
            INFO_LOG(LOGIDENTIFIER, "returning FALSE: no renderer");
            return false;
        }

        if (!element->hasVideo() && !element->hasEverHadVideo()) {
            INFO_LOG(LOGIDENTIFIER, "returning FALSE: no video");
            return false;
        }

        if (isLargeEnoughForMainContent(MediaSessionMainContentPurpose::MediaControls)) {
            INFO_LOG(LOGIDENTIFIER, "returning TRUE: is main content");
            return true;
        }
    }

    if (purpose == PlaybackControlsPurpose::NowPlaying || purpose == PlaybackControlsPurpose::MediaSession) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE: potentially plays audio");
        return true;
    }

    INFO_LOG(LOGIDENTIFIER, "returning FALSE: no user gesture");
    return false;
}

Markable<MonotonicTime> MediaElementSession::mostRecentUserInteractionTime() const
{
    return m_mostRecentUserInteractionTime;
}

#if ENABLE(WIRELESS_PLAYBACK_TARGET)
void MediaElementSession::showPlaybackTargetPicker()
{
    ALWAYS_LOG(LOGIDENTIFIER);

    RefPtr element = m_element.get();
    if (!element)
        return;

    Ref document = element->document();
    if (m_restrictions & RequireUserGestureToShowPlaybackTargetPicker && !document->processingUserGestureForMedia()) {
        ALWAYS_LOG(LOGIDENTIFIER, "returning early because of permissions");
        return;
    }

    if (!document->page()) {
        ALWAYS_LOG(LOGIDENTIFIER, "returning early because page is NULL");
        return;
    }

#if !PLATFORM(IOS_FAMILY)
    if (element->readyState() < HTMLMediaElementEnums::HAVE_METADATA) {
        ALWAYS_LOG(LOGIDENTIFIER, "returning early because element is not playable");
        return;
    }
#endif

    auto& audioSession = AudioSession::singleton();
    document->showPlaybackTargetPicker(*this, is<HTMLVideoElement>(m_element), audioSession.routeSharingPolicy(), audioSession.routingContextUID());
}

bool MediaElementSession::wirelessVideoPlaybackDisabled() const
{
    RefPtr element = m_element.get();
    if (!element)
        return true;

    if (!element->document().settings().allowsAirPlayForMediaPlayback()) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE because of settings");
        return true;
    }

    if (element->hasAttributeWithoutSynchronization(HTMLNames::webkitwirelessvideoplaybackdisabledAttr)) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE because of attribute");
        return true;
    }

#if PLATFORM(IOS_FAMILY)
    auto& legacyAirplayAttributeValue = element->attributeWithoutSynchronization(HTMLNames::webkitairplayAttr);
    if (equalLettersIgnoringASCIICase(legacyAirplayAttributeValue, "deny"_s)) {
        INFO_LOG(LOGIDENTIFIER, "returning TRUE because of legacy attribute");
        return true;
    }
    if (equalLettersIgnoringASCIICase(legacyAirplayAttributeValue, "allow"_s)) {
        INFO_LOG(LOGIDENTIFIER, "returning FALSE because of legacy attribute");
        return false;
    }
#endif

    if (element->document().settings().remotePlaybackEnabled() && element->hasAttributeWithoutSynchronization(HTMLNames::disableremoteplaybackAttr)) {
        LOG(Media, "MediaElementSession::wirelessVideoPlaybackDisabled - returning TRUE because of RemotePlayback attribute");
        return true;
    }

    RefPtr player = element->player();
    if (!player)
        return true;

    bool disabled = player->wirelessVideoPlaybackDisabled();
    INFO_LOG(LOGIDENTIFIER, "returning ", disabled, " because media engine says so");

    return disabled;
}

void MediaElementSession::setHasPlaybackTargetAvailabilityListeners(bool hasListeners)
{
    INFO_LOG(LOGIDENTIFIER, hasListeners);

#if PLATFORM(IOS_FAMILY)
    m_hasPlaybackTargetAvailabilityListeners = hasListeners;
    if (RefPtr manager = sessionManager())
        manager->configureWirelessTargetMonitoring();
#else
    UNUSED_PARAM(hasListeners);
    if (RefPtr element = m_element.get())
        protect(element->document())->playbackTargetPickerClientStateDidChange(*this, element->mediaState());
#endif
}

void MediaElementSession::setPlaybackTarget(Ref<MediaPlaybackTarget>&& device)
{
    m_playbackTarget = WTF::move(device);
    protect(client())->setWirelessPlaybackTarget(*m_playbackTarget.copyRef());
}

void MediaElementSession::externalOutputDeviceAvailableDidChange(bool hasTargets)
{
    if (m_hasPlaybackTargets == hasTargets)
        return;

    INFO_LOG(LOGIDENTIFIER, hasTargets);

    m_hasPlaybackTargets = hasTargets;
    m_targetAvailabilityChangedTimer.startOneShot(0_s);
}

void MediaElementSession::mediaStateDidChange(MediaProducerMediaStateFlags state)
{
    if (RefPtr element = m_element.get())
        protect(element->document())->playbackTargetPickerClientStateDidChange(*this, state);
}

#endif // ENABLE(WIRELESS_PLAYBACK_TARGET)

bool MediaElementSession::requiresFullscreenForVideoPlayback() const
{
    RefPtr element = m_element.get();
    if (!element)
        return false;

    if (pageExplicitlyAllowsElementToAutoplayInline(*element))
        return false;

    if (is<HTMLAudioElement>(*element))
        return false;

    if (element->document().isMediaDocument()) {
        Ref videoElement = downcast<const HTMLVideoElement>(*element);
        if (element->readyState() < HTMLVideoElement::HAVE_METADATA || !videoElement->hasEverHadVideo())
            return false;
    }

    if (element->isTemporarilyAllowingInlinePlaybackAfterFullscreen())
        return false;

    if (!element->document().settings().allowsInlineMediaPlayback())
        return true;

    if (!element->document().settings().inlineMediaPlaybackRequiresPlaysInlineAttribute())
        return false;

#if ENABLE(MEDIA_STREAM)
    if (element->hasMediaStreamSrcObject())
        return false;
#endif

    if (protect(element->document())->quirks().shouldIgnorePlaysInlineRequirementQuirk())
        return false;

#if PLATFORM(IOS_FAMILY)
    if (WTF::CocoaApplication::isAppleBooks())
        return !element->hasAttributeWithoutSynchronization(HTMLNames::webkit_playsinlineAttr) && !element->hasAttributeWithoutSynchronization(HTMLNames::playsinlineAttr);
    if (!linkedOnOrAfterSDKWithBehavior(SDKAlignedBehavior::UnprefixedPlaysInlineAttribute))
        return !element->hasAttributeWithoutSynchronization(HTMLNames::webkit_playsinlineAttr);
#endif

    if (element->document().isMediaDocument() && element->document().ownerElement())
        return false;

    return !element->hasAttributeWithoutSynchronization(HTMLNames::playsinlineAttr);
}

void MediaElementSession::mediaEngineUpdated()
{
    INFO_LOG(LOGIDENTIFIER);

#if ENABLE(WIRELESS_PLAYBACK_TARGET)
    if (m_restrictions & WirelessVideoPlaybackDisabled)
        setWirelessVideoPlaybackDisabled(true);
    CheckedRef client = this->client();
    if (m_playbackTarget)
        client->setWirelessPlaybackTarget(*m_playbackTarget.copyRef());
    client->setShouldPlayToPlaybackTarget(m_shouldPlayToPlaybackTarget);
#endif

}

bool MediaElementSession::isWithinGracePeriodForResumingPlaybackInBackground(const Document& document) const
{
    auto now = MonotonicTime::now();
    auto isWithinGracePeriod = [&now, this](const Markable<MonotonicTime>& time) {
        return time && now - *time <= m_gracePeriodForResumingPlaybackInBackground;
    };
    return isWithinGracePeriod(m_mostRecentPlaybackEndedTime) || isWithinGracePeriod(document.mostRecentAudiblePlaybackEndedTime());
}

// A gesture inherited from an earlier interaction with the document does not count.
static bool isProcessingUserGestureForStartingPlaybackWhileHidden(const Document& document)
{
    switch (document.mediaUserGestureReason()) {
    case Document::MediaGestureReason::ActiveToken:
    case Document::MediaGestureReason::TransientActivation:
    case Document::MediaGestureReason::MediaFinishedGrace:
        return true;
    case Document::MediaGestureReason::None:
    case Document::MediaGestureReason::InheritsFromDocumentSetting:
    case Document::MediaGestureReason::InheritedUserGesturesQuirk:
        return false;
    }
    ASSERT_NOT_REACHED();
    return false;
}

bool MediaElementSession::startingAudiblePlaybackWhileHiddenRequiresUserGesture(MediaPlaybackState state, ForAutoplay forAutoplay, const HTMLMediaElement& element, const Document& document) const
{
    if (!(m_restrictions & RequireUserGestureToStartAudiblePlaybackWhenHidden) || state != MediaPlaybackState::Playing)
        return false;

    // Only starting playback is restricted. Media that is playing, or whose play request was already accepted
    // and is waiting for data, is never denied. A session restored to Playing when an interruption ends was
    // admitted before the interruption began and may resume.
    if (!element.paused() || this->state() == State::Playing)
        return false;

    if (!document.hidden() || isProcessingUserGestureForStartingPlaybackWhileHidden(document))
        return false;

#if ENABLE(MEDIA_STREAM)
    if (element.hasMediaStreamSrcObject())
        return false;
#endif

    if (element.muted() || !element.volume())
        return false;

    // Tracks are unknown until metadata is available, so the element is treated as audible until then.
    if (element.isVideo() && element.readyState() >= HTMLMediaElement::HAVE_METADATA && !element.hasAudio())
        return false;

    if (forAutoplay == ForAutoplay::Yes && m_startPlaybackWhenHiddenGranted)
        return false;

    // Another element of this document playing audio may hand over to this one (a crossfade).
    if (document.mediaState().contains(MediaProducerMediaState::IsPlayingAudio))
        return false;

    return !isWithinGracePeriodForResumingPlaybackInBackground(document);
}

#if PLATFORM(IOS_FAMILY)
bool MediaElementSession::requiresPlaybackTargetRouteMonitoring() const
{
    RefPtr element = m_element.get();
    if (element)
        return m_hasPlaybackTargetAvailabilityListeners && !element->elementIsHidden();
    return false;
}
#endif

bool isElementMainContentForPurposesOfAutoplay(const HTMLMediaElement& element, bool shouldHitTestMainFrame)
{
    Ref document = element.document();
    if (document->renderTreeState() != Document::RenderTreeState::Built || document->activeDOMObjectsAreStopped() || element.isSuspended() || !element.hasAudio() || !element.hasVideo())
        return false;

    // Elements which have not yet been laid out, or which are not yet in the DOM, cannot be main content.
    {
        CheckedPtr renderer = element.renderer();
        if (!renderer)
            return false;

        if (!isElementLargeEnoughForMainContent(element, MediaSessionMainContentPurpose::Autoplay))
            return false;

        // Elements which are hidden by style, or have been scrolled out of view, cannot be main content.
        // But elements which have audio & video and are already playing should not stop playing because
        // they are scrolled off the page.
        if (renderer->style().visibility() != Visibility::Visible)
            return false;
        if (renderer->visibleInViewportState() != VisibleInViewportState::Yes && !element.isPlaying())
            return false;
    }

    // Main content elements must be in the main frame.
    if (!document->frame() || !document->frame()->isMainFrame())
        return false;

    RefPtr localMainFrame = document->localMainFrame();
    if (!localMainFrame)
        return false;

    if (!localMainFrame->view() || !localMainFrame->view()->renderView())
        return false;

    if (!shouldHitTestMainFrame)
        return true;

    if (!localMainFrame->document())
        return false;

    // Hit test the area of the main frame where the element appears, to determine if the element is being obscured.
    // Elements which are obscured by other elements cannot be main content.
    IntRect rectRelativeToView = element.boundingBoxInRootViewCoordinates();
    ScrollPosition scrollPosition = protect(localMainFrame->view())->documentScrollPositionRelativeToViewOrigin();
    IntRect rectRelativeToTopDocument(rectRelativeToView.location() + scrollPosition, rectRelativeToView.size());
    OptionSet<HitTestRequest::Type> hitType { HitTestRequest::Type::ReadOnly, HitTestRequest::Type::Active, HitTestRequest::Type::AllowChildFrameContent, HitTestRequest::Type::IgnoreClipping, HitTestRequest::Type::DisallowUserAgentShadowContent };
    HitTestResult result(rectRelativeToTopDocument.center());

    protect(localMainFrame->document())->hitTest(hitType, result);
    result.setToNonUserAgentShadowAncestor();
    return result.targetElement() == &element;
}

static bool isElementRectMostlyInMainFrame(const HTMLMediaElement& element)
{
    CheckedPtr renderer = element.renderer();
    if (!renderer)
        return false;

    RefPtr documentFrame = element.document().frame();
    if (!documentFrame)
        return false;

    RefPtr documentView = documentFrame->virtualView();
    if (!documentView)
        return false;

    RefPtr mainFrameView = protect(documentFrame->mainFrame())->virtualView();
    if (!mainFrameView)
        return false;

    IntRect mainFrameRect { -mainFrameView->documentScrollPositionRelativeToViewOrigin(), mainFrameView->contentsSize() };

    IntRect elementRectInMainFrame = enclosingIntRect(documentView->convertToRootViewAcrossIsolatedFrames(FloatRect { renderer->absoluteBoundingBoxRect() }));

    auto totalElementArea = elementRectInMainFrame.area<RecordOverflow>();
    if (totalElementArea.hasOverflowed())
        return false;

    elementRectInMainFrame.intersect(mainFrameRect);

    return elementRectInMainFrame.area() > totalElementArea / 2;
}

static bool isElementLargeRelativeToMainFrame(const HTMLMediaElement& element)
{
    static const double minimumPercentageOfMainFrameAreaForMainContent = 0.9;
    CheckedPtr renderer = element.renderer();
    if (!renderer)
        return false;

    RefPtr documentFrame = element.document().frame();
    if (!documentFrame)
        return false;

    RefPtr mainFrameView = protect(documentFrame->mainFrame())->virtualView();
    if (!mainFrameView)
        return false;

    auto maxVisibleClientWidth = std::min(renderer->paddingBoxWidth().toInt(), mainFrameView->visibleWidth());
    auto maxVisibleClientHeight = std::min(renderer->paddingBoxHeight().toInt(), mainFrameView->visibleHeight());

    return maxVisibleClientWidth * maxVisibleClientHeight > minimumPercentageOfMainFrameAreaForMainContent * mainFrameView->visibleWidth() * mainFrameView->visibleHeight();
}

bool isElementLargeEnoughForMainContent(const HTMLMediaElement& element, MediaSessionMainContentPurpose purpose)
{
    static const double elementMainContentAreaMinimum = 400 * 300;
    static const double minimumAspectRatio = .5; // Slightly smaller than 9:16.
    const double maximumAspectRatio = purpose == MediaSessionMainContentPurpose::MediaControls ? 3 : 1.8;

    // Elements which have not yet been laid out, or which are not yet in the DOM, cannot be main content.
    CheckedPtr renderer = element.renderer();
    if (!renderer)
        return false;

    double width = renderer->paddingBoxWidth();
    double height = renderer->paddingBoxHeight();
    double area = width * height;
    double aspectRatio = width / height;

    if (area < elementMainContentAreaMinimum)
        return false;

    if (aspectRatio >= minimumAspectRatio && aspectRatio <= maximumAspectRatio)
        return true;

    return isElementLargeRelativeToMainFrame(element);
}

#if ENABLE(MEDIA_SESSION)
#if ENABLE(MEDIA_STREAM)
NODELETE static bool isDocumentPlayingSeveralMediaStreamsAndCapturing(Document& document)
{
    // We restrict to capturing document for now, until we have a good way to state to the UIProcess application that audio rendering is muted from here.
    auto* page = document.page();
    return document.activeMediaElementsWithMediaStreamCount() > 1 && page && MediaProducer::isCapturing(page->mediaState());
}

static bool processRemoteControlCommandIfPlayingMediaStreams(Document& document, PlatformMediaSession::RemoteControlCommandType commandType)
{
    RefPtr page = document.page();
    if (!page)
        return false;

    if (!isDocumentPlayingSeveralMediaStreamsAndCapturing(document))
        return false;

    WebCore::MediaProducerMutedStateFlags mutedState;
    mutedState.add(WebCore::MediaProducerMutedState::AudioIsMuted);
    mutedState.add(WebCore::MediaProducer::AudioAndVideoCaptureIsMuted);
    mutedState.add(WebCore::MediaProducerMutedState::ScreenCaptureIsMuted);

    switch (commandType) {
    case PlatformMediaSession::RemoteControlCommandType::PlayCommand:
        page->setMuted({ });
        return true;
    case PlatformMediaSession::RemoteControlCommandType::StopCommand:
    case PlatformMediaSession::RemoteControlCommandType::PauseCommand:
        page->setMuted(mutedState);
        return true;
    case PlatformMediaSession::RemoteControlCommandType::TogglePlayPauseCommand:
        if (page->mutedState().containsAny(mutedState))
            page->setMuted({ });
        else
            page->setMuted(mutedState);
        return true;
    default:
        break;
    }
    return false;
}
#endif

void MediaElementSession::didReceiveRemoteControlCommand(RemoteControlCommandType commandType, const RemoteCommandArgument& argument)
{
    RefPtr element = m_element.get();
    if (!element)
        return;

    RefPtr session = mediaSession();
    if (!session || !session->hasActiveActionHandlers()) {
#if ENABLE(MEDIA_STREAM)
        if (processRemoteControlCommandIfPlayingMediaStreams(protect(element->document()), commandType))
            return;
#endif
        PlatformMediaSession::didReceiveRemoteControlCommand(commandType, argument);
        return;
    }

    MediaSessionActionDetails actionDetails;
    switch (commandType) {
    case RemoteControlCommandType::NoCommand:
        return;
    case RemoteControlCommandType::PlayCommand:
        actionDetails.action = MediaSessionAction::Play;
        break;
    case RemoteControlCommandType::PauseCommand:
        actionDetails.action = MediaSessionAction::Pause;
        break;
    case RemoteControlCommandType::StopCommand:
        actionDetails.action = MediaSessionAction::Stop;
        break;
    case RemoteControlCommandType::TogglePlayPauseCommand:
        actionDetails.action = element->paused() ? MediaSessionAction::Play : MediaSessionAction::Pause;
        break;
    case RemoteControlCommandType::BeginScrubbingCommand:
        m_isScrubbing = true;
        return;
    case RemoteControlCommandType::EndScrubbingCommand:
        m_isScrubbing = false;
        return;
    case RemoteControlCommandType::SeekToPlaybackPositionCommand:
        ASSERT(argument.time);
        if (!argument.time)
            return;
        actionDetails.action = MediaSessionAction::Seekto;
        actionDetails.seekTime = argument.time.value();
        actionDetails.fastSeek = m_isScrubbing;
        break;
    case RemoteControlCommandType::SkipForwardCommand:
        if (argument.time)
            actionDetails.seekOffset = argument.time.value();
        actionDetails.action = MediaSessionAction::Seekforward;
        break;
    case RemoteControlCommandType::SkipBackwardCommand:
        if (argument.time)
            actionDetails.seekOffset = argument.time.value();
        actionDetails.action = MediaSessionAction::Seekbackward;
        break;
    case RemoteControlCommandType::NextTrackCommand:
        actionDetails.action = MediaSessionAction::Nexttrack;
        break;
    case RemoteControlCommandType::PreviousTrackCommand:
        actionDetails.action = MediaSessionAction::Previoustrack;
        break;
    case RemoteControlCommandType::BeginSeekingBackwardCommand:
    case RemoteControlCommandType::EndSeekingBackwardCommand:
    case RemoteControlCommandType::BeginSeekingForwardCommand:
    case RemoteControlCommandType::EndSeekingForwardCommand:
        ASSERT_NOT_REACHED();
        return;
    }

    session->callActionHandler(actionDetails);
}
#endif

bool MediaElementSession::hasNowPlayingInfo() const
{
    RefPtr element = m_element.get();
    if (!element)
        return false;

#if ENABLE(MEDIA_SESSION)
    if (!canShowControlsManager(MediaElementSession::PlaybackControlsPurpose::NowPlaying))
        return false;

#if ENABLE(MEDIA_STREAM)
    if (RefPtr session = mediaSession()) {
        auto isActiveMediaElementPreventingNowPlayingInfo = [&] {
            RefPtr activeMediaElement = session->activeMediaElement();
            if (!activeMediaElement || activeMediaElement.get() == element.get())
                return false;
            return activeMediaElement->hasMediaStreamSrcObject() && (!session->hasActiveActionHandlers() && !session->metadata());
        };
        if (element->hasMediaStreamSrcObject()) {
            if (!session->hasActiveActionHandlers() && !session->metadata())
                return false;
        } else if (isActiveMediaElementPreventingNowPlayingInfo()) {
            ALWAYS_LOG(LOGIDENTIFIER, "MediaElementSession::hasNowPlayingInfo returning false due to active media element");
            return false;
        }
    }
#endif // ENABLE(MEDIA_STREAM)
#endif // ENABLE(MEDIA_SESSION)

    return true;
}

std::optional<NowPlayingInfo> MediaElementSession::computeNowPlayingInfo() const
{
    if (!hasNowPlayingInfo())
        return { };

    RefPtr element = m_element.get();
    if (!element)
        return { };

    RefPtr page = element->document().page();
    if (!page)
        return { };

    bool allowsNowPlayingControlsVisibility = !page->isVisibleAndActive();
    bool isPlaying = state() == PlatformMediaSession::State::Playing;

    bool supportsSeeking = element->supportsSeeking();
    double rate = element->playbackRate();
    // Report position independently of seekability.
    double duration = element->duration();
    double currentTime = element->currentTime();
    if (!std::isfinite(currentTime))
        currentTime = std::numeric_limits<double>::quiet_NaN();
    auto sourceApplicationIdentifier = element->sourceApplicationIdentifier();
#if PLATFORM(COCOA)
    // FIXME: Eventually, this should be moved into HTMLMediaElement, so all clients
    // will use the same bundle identifier (the presentingApplication, rather than the
    // sourceApplication).
    if (!page->presentingApplicationBundleIdentifier().isNull())
        sourceApplicationIdentifier = page->presentingApplicationBundleIdentifier();
#endif

    MediaPlayerEnums::VideoFullscreenMode fullscreenMode = MediaPlayerEnums::VideoFullscreenModeNone;
#if HAVE(AVEXPERIENCECONTROLLER)
    if (element->document().settings().isAVExperienceControllerFullscreenEnabled())
        fullscreenMode = element->fullscreenMode();
#endif

    NowPlayingInfo info {
        {
            element->mediaSessionTitle(),
            emptyString(),
            emptyString(),
            sourceApplicationIdentifier,
            { }
        },
        cryptographicallyRandomNumber<uint64_t>(),
        duration,
        currentTime,
        rate,
        supportsSeeking,
        element->mediaUniqueIdentifier(),
        isPlaying,
        allowsNowPlayingControlsVisibility,
        element->isVideo(),
        fullscreenMode
    };

    if (page->usesEphemeralSession() && !element->document().settings().allowPrivacySensitiveOperationsInNonPersistentDataStores()) {
        info.metadata = { };
        return info;
    }

#if ENABLE(MEDIA_SESSION)
    if (RefPtr session = mediaSession())
        session->updateNowPlayingInfo(info);
#endif

    return info;
}

void MediaElementSession::updateMediaUsageIfChanged()
{
    RefPtr element = m_element.get();
    if (!element)
        return;

    Ref document = element->document();
    RefPtr page = document->page();
    if (!page || page->sessionID().isEphemeral())
        return;

    // Bail out early if the element currently has no source (currentSrc or
    // srcObject) and neither did the previous state, to avoid doing a large
    // amount of unnecessary work below.
    if (!element->hasSource() && (!m_mediaUsageInfo || !m_mediaUsageInfo->hasSource))
        return;

    bool isOutsideOfFullscreen = false;
#if ENABLE(FULLSCREEN_API)
    if (RefPtr documentFullscreen = document->fullscreenIfExists()) {
        if (RefPtr fullscreenElement = protect(document->fullscreen())->fullscreenElement())
            isOutsideOfFullscreen = !element->isDescendantOf(*fullscreenElement);
    }
#endif
    auto presentationType = protect(client())->presentationType();
    bool isAudio = presentationType == MediaType::Audio;
    bool isVideo = presentationType == MediaType::Video;
    bool processingUserGesture = document->processingUserGestureForMedia();
    bool isPlaying = element->isPlaying();

    MediaUsageInfo usage = {
        element->currentSrc(),
        element->hasSource(),
        isPlaying,
        canShowControlsManager(PlaybackControlsPurpose::ControlsManager),
        !page->isVisibleAndActive(),
        element->isSuspended(),
        element->inActiveDocument(),
        element->isFullscreen(),
        element->muted(),
        document->isMediaDocument() && (document->frame() && document->frame()->isMainFrame()),
        isVideo,
        isAudio,
        element->hasVideo(),
        element->hasAudio(),
        element->hasRenderer(),
        isAudio && hasBehaviorRestriction(RequireUserGestureToControlControlsManager) && !processingUserGesture,
        element->hasAudio() && isPlaying && allowsPlaybackControlsForAutoplayingAudio(), // userHasPlayedAudioBefore
        isElementRectMostlyInMainFrame(*element),
        !!playbackStateChangePermitted(MediaPlaybackState::Playing),
        page->mediaPlaybackIsSuspended(),
        document->isMediaDocument() && !document->ownerElement(),
        pageExplicitlyAllowsElementToAutoplayInline(*element),
        requiresFullscreenForVideoPlayback() && !fullscreenPermitted(),
        isVideo && hasBehaviorRestriction(RequireUserGestureForVideoRateChange) && !processingUserGesture,
        isAudio && hasBehaviorRestriction(RequireUserGestureForAudioRateChange) && !processingUserGesture && !element->muted() && element->volume(),
        isVideo && hasBehaviorRestriction(RequireUserGestureForVideoDueToLowPowerMode) && !processingUserGesture,
        isVideo && hasBehaviorRestriction(RequireUserGestureForVideoDueToAggressiveThermalMitigation) && !processingUserGesture,
        !hasBehaviorRestriction(RequireUserGestureToControlControlsManager) || processingUserGesture,
        hasBehaviorRestriction(RequirePlaybackToControlControlsManager) && !isPlaying,
        element->hasEverNotifiedAboutPlaying(),
        isOutsideOfFullscreen,
        isLargeEnoughForMainContent(MediaSessionMainContentPurpose::MediaControls),
#if PLATFORM(COCOA) && !HAVE(CGS_FIX_FOR_RADAR_97530095)
        element->isVisibleInViewport()
#endif
    };

    if (m_mediaUsageInfo && *m_mediaUsageInfo == usage)
        return;

    m_mediaUsageInfo = WTF::move(usage);

#if ENABLE(MEDIA_USAGE)
    addMediaUsageManagerSessionIfNecessary();
    page->chrome().client().updateMediaUsageManagerSessionState(mediaSessionIdentifier(), *m_mediaUsageInfo);
#endif
}

String convertEnumerationToString(const MediaPlaybackDenialReason enumerationValue)
{
    static const std::array<NeverDestroyed<String>, 5> values {
        MAKE_STATIC_STRING_IMPL("Unknown"),
        MAKE_STATIC_STRING_IMPL("UserGestureRequired"),
        MAKE_STATIC_STRING_IMPL("FullscreenRequired"),
        MAKE_STATIC_STRING_IMPL("PageConsentRequired"),
        MAKE_STATIC_STRING_IMPL("InvalidState"),
    };
    static_assert(!static_cast<size_t>(MediaPlaybackDenialReason::Unknown), "MediaPlaybackDenialReason::Unknown is not 0 as expected");
    static_assert(static_cast<size_t>(MediaPlaybackDenialReason::UserGestureRequired) == 1, "MediaPlaybackDenialReason::UserGestureRequired is not 1 as expected");
    static_assert(static_cast<size_t>(MediaPlaybackDenialReason::FullscreenRequired) == 2, "MediaPlaybackDenialReason::FullscreenRequired is not 2 as expected");
    static_assert(static_cast<size_t>(MediaPlaybackDenialReason::PageConsentRequired) == 3, "MediaPlaybackDenialReason::PageConsentRequired is not 3 as expected");
    static_assert(static_cast<size_t>(MediaPlaybackDenialReason::InvalidState) == 4, "MediaPlaybackDenialReason::InvalidState is not 4 as expected");
    ASSERT(static_cast<size_t>(enumerationValue) < std::size(values));
    return values[static_cast<size_t>(enumerationValue)];
}

MediaSession* MediaElementSession::mediaSession() const
{
#if ENABLE(MEDIA_SESSION)
    RefPtr element = m_element.get();
    if (!element)
        return nullptr;

    RefPtr window = element->document().window();
    if (!window)
        return nullptr;
    return &NavigatorMediaSession::mediaSession(protect(window->navigator()));
#else
    return nullptr;
#endif
}

void MediaElementSession::ensureIsObservingMediaSession()
{
#if ENABLE(MEDIA_SESSION)
    RefPtr session = mediaSession();
    if (!session || m_observer)
        return;
    m_observer = MediaElementSessionObserver::create(*this, *session);
#endif
}

void MediaElementSession::metadataChanged(const RefPtr<MediaMetadata>&)
{
    clientCharacteristicsChanged(false);
}

void MediaElementSession::positionStateChanged(const std::optional<MediaPositionState>&)
{
    clientCharacteristicsChanged(false);
}

void MediaElementSession::playbackStateChanged(MediaSessionPlaybackState)
{
}

#if !RELEASE_LOG_DISABLED
String MediaElementSession::descriptionForTrack(const AudioTrack& track)
{
    if (track.configuration().isProtected())
        return makeString(track.configuration().codec(), " protected"_s);
    return track.configuration().codec();
}

String MediaElementSession::descriptionForTrack(const VideoTrack& track)
{
    StringBuilder builder;

    builder.append(track.configuration().width(), 'x', track.configuration().height());
    if (!track.configuration().codec().isEmpty())
        builder.append(' ', track.configuration().codec());
    if (track.configuration().isProtected())
        builder.append(" protected"_s);
    if (auto metadata = track.configuration().immersiveVideoMetadata()) {
        if (metadata->isSpatial())
            builder.append(" spatial"_s);
        builder.append(' ', convertEnumerationToString(metadata->kind));
    }

    return builder.toString();
}

String MediaElementSession::description() const
{
    RefPtr element = m_element.get();
    if (!element)
        return "null"_s;

    StringBuilder builder;
    builder.append(PlatformMediaSession::description());

    builder.append(", "_s, element->localizedSourceType());

    if (RefPtr videoTracks = element->videoTracks()) {
        if (RefPtr selectedVideoTrack = videoTracks->selectedItem())
            builder.append(", "_s, descriptionForTrack(*selectedVideoTrack));
    }

    if (RefPtr audioTracks = element->audioTracks()) {
        if (RefPtr enabledAudioTrack = audioTracks->firstEnabled())
            builder.append(", "_s, descriptionForTrack(*enabledAudioTrack));
    }

    if (RefPtr textTracks = element->textTracks()) {
        for (unsigned i = 0, length = textTracks->length(); i < length; ++i) {
            RefPtr textTrack = textTracks->item(i);
            if (textTrack->mode() != TextTrack::Mode::Showing)
                continue;
            builder.append(", "_s, textTrack->kind(), ' ', textTrack->language());
        }
    }

    return builder.toString();
}
#endif

}

#endif // ENABLE(VIDEO)
