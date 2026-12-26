// Copyright (C) 2013-2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_VIDEO

internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.HTMLMediaElement
internal import WebCore_Private.Core.MediaElementSession
#if ENABLE_MEDIA_SESSION
internal import WebCore_Private.Core.MediaSession
#endif
#if ENABLE_WIRELESS_PLAYBACK_TARGET
internal import WebCore_Private.Core.MediaPlaybackTarget
#endif
internal import WebCore_Private.Core.Page
internal import WebCore_Private.Core.PlatformMediaSession
internal import WebCore_Private.Core.Settings

// MARK: - Autoplay
extension WebCore {
    /// Whether the element may keep playing, or start playing, while it is not visible.
    @cxx
    @implementation
    public static func autoplayPermittedWhileInvisible(_ element: borrowing WebCore.HTMLMediaElement) -> Bool {
        #if ENABLE_MEDIA_STREAM
        let isTryingToPlayLiveAudioWhileCapturing =
            element.hasAudio() && element.hasMediaStreamSrcObject() && element.document().isCapturing()
        #else
        let isTryingToPlayLiveAudioWhileCapturing = false
        #endif

        // If the media element is already playing audibly, allow it to continue even when not visible as
        // pausing it would be observable by the user. Also allow elements that were previously playing
        // audibly and got interrupted by becoming invisible to resume (e.g. after unmuting), since the
        // interruption is what made them paused. However, elements that have not yet started playing
        // should not autoplay while invisible, if not playing live stream while capturing.
        if !isTryingToPlayLiveAudioWhileCapturing && element.paused() && !element.wasInterruptedForInvisibleAutoplay() {
            return false
        }
        if element.isVideo() && !element.hasAudio() {
            return false
        }
        if element.muted() {
            return false
        }
        if element.volume() == 0 {
            return false
        }
        return true
    }
}

extension WebCore.MediaElementSession {
    @cxx
    @implementation
    public override func clientWillBeginAutoplaying() {
        clientWillBeginAutoplayingInBase()
        m_elementIsHiddenBecauseItWasRemovedFromDOM = false
        updateClientDataBuffering()
    }

    // MARK: - Visibility

    /// Updates the session's state when the element enters or leaves the viewport.
    @cxx
    @implementation
    public func isVisibleInViewportChanged() {
        scheduleClientDataBufferingCheck()

        if let element = self.element() {
            if element.isFullscreen() || element.isVisibleInViewport() {
                m_elementIsHiddenUntilVisibleInViewport = false
            }
        } else {
            m_elementIsHiddenUntilVisibleInViewport = false
        }

        #if WTF_PLATFORM_COCOA && !HAVE_CGS_FIX_FOR_RADAR_97530095
        if let manager = client().sessionManager().get() {
            manager.scheduleSessionStatusUpdate()
        }
        #endif
    }

    /// Updates the session's state when the element enters or leaves an active document.
    @cxx
    @implementation
    public func inActiveDocumentChanged() {
        if let element = self.element() {
            m_elementIsHiddenBecauseItWasRemovedFromDOM = !element.inActiveDocument()
        } else {
            m_elementIsHiddenBecauseItWasRemovedFromDOM = true
        }
        scheduleClientDataBufferingCheck()
    }

    // MARK: - Buffering

    /// Applies the preferred buffering policy to the element.
    @cxx
    @implementation
    public func updateClientDataBuffering() {
        stopClientDataBufferingTimer()

        if let element = self.element() {
            element.setBufferingPolicy(preferredBufferingPolicy())
        }

        #if WTF_PLATFORM_IOS_FAMILY
        if let manager = client().sessionManager().get() {
            manager.configureWirelessTargetMonitoring()
        }
        #endif
    }

    /// The buffering policy the element's media player should use, given its playback and visibility.
    @cxx
    @implementation
    public func preferredBufferingPolicy() -> WebCore.MediaPlayerBufferingPolicy {
        guard let element = self.element() else {
            return .Default
        }

        let currentPolicy = element.bufferingPolicy()
        let isPlaying = state() == .Playing
        let newPolicy = newBufferingPolicy(for: element, currentPolicy: currentPolicy, isPlaying: isPlaying)

        if currentPolicy == .PurgeResources && !isPlaying && newPolicy != .Default {
            return .PurgeResources
        }

        return newPolicy
    }

    private func newBufferingPolicy(
        for element: borrowing WebCore.HTMLMediaElement,
        currentPolicy: WebCore.MediaPlayerBufferingPolicy,
        isPlaying: Bool
    ) -> WebCore.MediaPlayerBufferingPolicy {
        if isSuspended() {
            return .MakeResourcesPurgeable
        }

        if bufferingSuspended() {
            return .LimitReadAhead
        }

        if isPlaying {
            return .Default
        }

        if shouldOverrideBackgroundLoadingRestriction() {
            return .Default
        }

        #if ENABLE_WIRELESS_PLAYBACK_TARGET
        if m_shouldPlayToPlaybackTarget {
            return .Default
        }
        #endif

        if m_elementIsHiddenUntilVisibleInViewport || m_elementIsHiddenBecauseItWasRemovedFromDOM || element.elementIsHidden() {
            return .MakeResourcesPurgeable
        }

        return currentPolicy
    }

    /// Whether the page has suspended media buffering.
    @cxx
    @implementation
    public func bufferingSuspended() -> Bool {
        guard let element = self.element() else {
            return true
        }
        if let page = element.document().page() {
            return page.mediaBufferingIsSuspended()
        }
        return true
    }

    // MARK: - Main content

    /// Whether the element is large enough, for the purpose, to be the page's main content.
    @cxx
    @implementation
    public func isLargeEnoughForMainContent(_ purpose: WebCore.MediaSessionMainContentPurpose) -> Bool {
        guard let element = self.element() else {
            return false
        }

        return WebCore.isElementLargeEnoughForMainContent(element, purpose)
    }

    @cxx
    @implementation
    public override func isLongEnoughForMainContent() -> Bool {
        guard let element = self.element() else {
            return false
        }

        return isElementLongEnoughForMainContent(element)
    }

    /// Whether the element counts as the page's main content when reporting autoplay events.
    @cxx
    @implementation
    public func isMainContentForPurposesOfAutoplayEvents() -> Bool {
        guard let element = self.element() else {
            return false
        }

        return WebCore.isElementMainContentForPurposesOfAutoplay(element, false)
    }

    /// Whether the session needs to know when the element's visibility in the viewport changes, for the media controls.
    @cxx
    @implementation
    public func wantsToObserveViewportVisibilityForMediaControls() -> Bool {
        isLargeEnoughForMainContent(.MediaControls)
    }

    /// Whether the session needs to know when the element's visibility in the viewport changes, for autoplay.
    @cxx
    @implementation
    public func wantsToObserveViewportVisibilityForAutoplay() -> Bool {
        if let element = self.element() {
            return element.isVideo()
        }
        return false
    }

    /// Re-evaluates whether the element is the page's main content.
    @cxx
    @implementation
    public func mainContentCheckTimerFired() {
        if !hasBehaviorRestriction(WebCore.MediaElementSession.OverrideUserGestureRequirementForMainContent.rawValue) {
            return
        }

        _ = updateIsMainContent()
    }

    /// Recomputes whether the element is the page's main content, and returns whether it changed.
    @cxx
    @implementation
    public func updateIsMainContent() -> Bool {
        guard let element = self.element() else {
            return false
        }

        if element.isSuspended() {
            return false
        }

        let wasMainContent = m_isMainContent
        m_isMainContent = WebCore.isElementMainContentForPurposesOfAutoplay(element, true)

        if m_isMainContent != wasMainContent {
            element.updateShouldPlay()
        }

        return m_isMainContent
    }

    /// Whether the page shows playback controls when the element autoplays audio.
    @cxx
    @implementation
    public func allowsPlaybackControlsForAutoplayingAudio() -> Bool {
        guard let element = self.element() else {
            return false
        }

        if let page = element.document().page() {
            return page.allowsPlaybackControlsForAutoplayingAudio()
        }
        return false
    }

    // MARK: - Session state

    @cxx
    @implementation
    public override func setState(_ state: WebCore.PlatformMediaSessionState) {
        let previousState = self.state()

        if state == .Playing {
            m_startPlaybackWhenHiddenGranted = false
        }

        if previousState == .Playing && state != .Playing {
            m_mostRecentPlaybackEndedTime = .init(WTF.MonotonicTime.now())
            if let element = self.element(), !element.muted() && canProduceAudio() {
                element.document().updateMostRecentAudiblePlaybackEndedTime()
            }
        }
        setStateInBase(state)
    }

    @cxx
    @implementation
    public override func resetPlaybackSessionState() {
        m_mostRecentUserInteractionTime.reset()
        addBehaviorRestriction(
            WebCore.MediaElementSession.RequireUserGestureToControlControlsManager.rawValue
                | WebCore.MediaElementSession.RequirePlaybackToControlControlsManager.rawValue
        )
    }

    /// Whether the element may enter picture-in-picture.
    @cxx
    @implementation
    public func allowsPictureInPicture() -> Bool {
        if let element = self.element() {
            return element.document().settings().allowsPictureInPictureMediaPlayback()
        }
        return false
    }

    /// Whether the element's media data may load without a user gesture.
    @cxx
    @implementation
    public func allowsAutomaticMediaDataLoading() -> Bool {
        guard let element = self.element() else {
            return false
        }

        if pageExplicitlyAllowsElementToAutoplayInline(element) {
            return true
        }

        if element.document().settings().mediaDataLoadsAutomatically() {
            return true
        }

        return false
    }

    // MARK: - Hidden playback

    /// Records whether an autoplay load may begin playback while the page is hidden.
    @cxx
    @implementation
    public func loadWillStart(_ autoplay: Bool) {
        // An autoplay load started within the grace period may begin playback once enough data has loaded, however long that takes.
        if let element = self.element() {
            m_startPlaybackWhenHiddenGranted = autoplay && isWithinGracePeriodForResumingPlaybackInBackground(element.document())
        } else {
            m_startPlaybackWhenHiddenGranted = false
        }
    }

    // MARK: - Wireless playback

    #if ENABLE_WIRELESS_PLAYBACK_TARGET
    /// Whether the session has a wireless playback target.
    @cxx
    @implementation
    public func hasWirelessPlaybackTargets() -> Bool {
        infoLog("returning \(m_hasPlaybackTargets)")

        return m_hasPlaybackTargets
    }

    /// Tells the client that the playback target picker was dismissed.
    @cxx
    @implementation
    public override func playbackTargetPickerWasDismissed() {
        infoLog("")
        client().playbackTargetPickerWasDismissed()
    }

    /// Tells the client that the availability of wireless routes changed.
    @cxx
    @implementation
    public func targetAvailabilityChangedTimerFired() {
        client().wirelessRoutesAvailableDidChange()
    }

    @cxx
    @implementation
    public override func isPlayingToWirelessPlaybackTarget() -> Bool {
        #if !WTF_PLATFORM_IOS_FAMILY
        guard let playbackTarget = m_playbackTarget.get(), playbackTarget.hasActiveRoute() else {
            return false
        }
        #endif

        return client().isPlayingToWirelessPlaybackTarget()
    }

    @cxx
    @implementation
    public override func audioSessionCategoryChanged(
        _ category: WebCore.AudioSessionCategory,
        _ mode: WebCore.AudioSessionMode,
        _ policy: WebCore.RouteSharingPolicy
    ) {
        if let element = self.element() {
            element.audioSessionCategoryChanged(category, mode, policy)
        }
    }

    /// The type of the element's wireless playback target.
    @cxx
    @implementation
    public func playbackTargetType() -> WebCore.MediaPlaybackTargetType {
        if let playbackTarget = m_playbackTarget.get() {
            return playbackTarget.targetType()
        }
        return .None
    }

    // MARK: - Wireless playback logging rows

    /// Sets whether wireless video playback is disabled, and logs the change.
    @cxx
    @implementation
    public func setWirelessVideoPlaybackDisabled(_ disabled: Swift.Bool) {
        if disabled {
            addBehaviorRestriction(WebCore.MediaElementSession.WirelessVideoPlaybackDisabled.rawValue)
        } else {
            removeBehaviorRestriction(WebCore.MediaElementSession.WirelessVideoPlaybackDisabled.rawValue)
        }

        guard let element = self.element() else {
            return
        }

        guard let player = element.player() else {
            return
        }

        infoLog("\(disabled)")
        player.setWirelessVideoPlaybackDisabled(disabled)
    }

    @cxx
    @implementation
    public override func setShouldPlayToPlaybackTarget(_ shouldPlayValue: Swift.Bool) {
        var shouldPlay = shouldPlayValue
        if shouldPlay && playbackTargetType() == .WirelessPlayback {
            if let element = self.element(), element.isWirelessPlaybackTargetDisabled() {
                infoLog("not playing to target because wireless playback is disabled")
                shouldPlay = false
            }
        }

        infoLog("\(shouldPlay)")
        m_shouldPlayToPlaybackTarget = shouldPlay
        updateClientDataBuffering()
        client().setShouldPlayToPlaybackTarget(shouldPlay)
    }

    #endif

    // MARK: - Media usage

    /// Forgets that the session was added to the media usage manager.
    @cxx
    @implementation
    public func mediaUsageManagerSessionWillBeSuspended() {
        #if ENABLE_MEDIA_USAGE
        // The back/forward cache keeps this MediaElementSession (and thus this flag) alive across
        // suspend/resume, but the UI process unconditionally clears its usage-tracking map on every
        // navigation commit, including the eventual restore commit.
        // Reset the flag so the next updateMediaUsageIfChanged() after resuming re-adds the session
        // before updating it, instead of sending an update for an identifier the UI process no longer has.
        m_haveAddedMediaUsageManagerSession = false
        #endif
    }

    // MARK: - Playback

    @cxx
    @implementation
    public override func clientWillPausePlayback() -> Bool {
        if !clientWillPausePlaybackInBase() {
            return false
        }

        updateClientDataBuffering()

        #if ENABLE_MEDIA_SESSION
        if let session = mediaSession() {
            session.willPausePlayback()
        }
        #endif

        return true
    }

    // MARK: - Media session

    /// Re-evaluates the session's characteristics after the action handlers changed.
    @cxx
    @implementation
    public func actionHandlersChanged() {
        self.clientCharacteristicsChanged(false)
    }

    @cxx
    @implementation
    public override func clientCharacteristicsChanged(_ positionChanged: Bool) {
        #if ENABLE_MEDIA_SESSION
        let session = mediaSession()
        if positionChanged, let element = self.element(), let session {
            if let positionState = session.positionState().value {
                _ = session.setPositionState(
                    .init(
                        WebCore.MediaPositionState(
                            duration: positionState.duration,
                            playbackRate: positionState.playbackRate,
                            position: element.currentTime()
                        )
                    )
                )
            }
        }
        #endif
        if positionChanged {
            if let manager = client().sessionManager().get() {
                manager.updateNowPlayingInfo()
            }
        }
        clientCharacteristicsChangedInBase(positionChanged)
    }

    // MARK: - Logging

    /// Logs a line at the info level, as C++'s INFO_LOG(LOGIDENTIFIER, ...) does.
    private func infoLog(_ message: @autoclosure () -> WTF.LogMessage, function: Swift.String = #function) {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .info(message(), function: function)
        #endif
    }

    /// Logs a line at the always level, as C++'s ALWAYS_LOG(LOGIDENTIFIER, ...) does.
    private func alwaysLog(_ message: @autoclosure () -> WTF.LogMessage, function: Swift.String = #function) {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .always(message(), function: function)
        #endif
    }

    // MARK: - Behavior restrictions

    /// Removes the restriction bits, and logs the names of those that were set.
    @cxx
    @implementation
    public func removeBehaviorRestriction(_ restriction: Swift.UInt32) {
        guard let element = self.element() else {
            return
        }

        if restriction & WebCore.MediaElementSession.RequireUserGestureToControlControlsManager.rawValue != 0 {
            m_mostRecentUserInteractionTime = .init(WTF.MonotonicTime.now())
            if let page = element.document().page() {
                page.setAllowsPlaybackControlsForAutoplayingAudio(true)
            }
        }

        if m_restrictions & restriction == 0 {
            return
        }

        infoLog("removed \(restrictionNames(m_restrictions & restriction))")
        m_restrictions &= ~restriction
    }

    // MARK: - Permissions

    /// Whether the element may load media data, given its restrictions and user gesture.
    @cxx
    @implementation
    public func dataLoadingPermitted() -> Swift.Bool {
        guard let element = self.element() else {
            return false
        }

        if m_restrictions & WebCore.MediaElementSession.OverrideUserGestureRequirementForMainContent.rawValue != 0
            && updateIsMainContent()
        {
            return true
        }

        if m_restrictions & WebCore.MediaElementSession.RequireUserGestureForLoad.rawValue != 0
            && !element.document().processingUserGestureForMedia()
        {
            infoLog("returning FALSE")
            return false
        }

        return true
    }

    /// Whether the element may enter fullscreen, given its restrictions and user gesture.
    @cxx
    @implementation
    public func fullscreenPermitted() -> Swift.Bool {
        guard let element = self.element() else {
            return false
        }

        if m_restrictions & WebCore.MediaElementSession.RequireUserGestureForFullscreen.rawValue != 0
            && !element.document().processingUserGestureForMedia()
        {
            infoLog("returning FALSE")
            return false
        }

        return true
    }

    /// Whether the page allows the element to load media data.
    @cxx
    @implementation
    public func pageAllowsDataLoading() -> Swift.Bool {
        guard let element = self.element() else {
            return false
        }

        let page = element.document().page()
        if m_restrictions & WebCore.MediaElementSession.RequirePageConsentToLoadMedia.rawValue != 0, let page, !page.canStartMedia() {
            infoLog("returning FALSE")
            return false
        }

        return true
    }

    /// Whether the page allows playback to resume after it becomes visible again.
    @cxx
    @implementation
    public func pageAllowsPlaybackAfterResuming() -> Swift.Bool {
        guard let element = self.element() else {
            return false
        }

        let page = element.document().page()
        if m_restrictions & WebCore.MediaElementSession.RequirePageConsentToResumeMedia.rawValue != 0, let page, !page.canStartMedia() {
            infoLog("returning FALSE")
            return false
        }

        return true
    }

    // MARK: - Buffering suspension

    @cxx
    @implementation
    public override func suspendBuffering() {
        alwaysLog("")
        updateClientDataBuffering()
    }

    @cxx
    @implementation
    public override func resumeBuffering() {
        alwaysLog("")
        updateClientDataBuffering()
    }

    // MARK: - Visibility and buffering timer

    /// Interrupts or resumes playback when the element's page is hidden or shown.
    @cxx
    @implementation
    public func visibilityChanged() {
        scheduleClientDataBufferingCheck()

        guard let element = self.element() else {
            return
        }

        let elementIsHidden = element.elementIsHidden()

        if elementIsHidden {
            m_elementIsHiddenUntilVisibleInViewport = true
        } else if element.isVisibleInViewport() {
            m_elementIsHiddenUntilVisibleInViewport = false
        }

        let isPlayingAudio = element.isPlaying() && element.hasAudio() && !element.muted() && element.volume() != 0
        let session: WebCore.PlatformMediaSessionInterface = self
        if !isPlayingAudio {
            if elementIsHidden {
                alwaysLog("Suspending silent playback after page visibility: hidden")
                session.beginInterruption(.EnteringBackground)
            } else {
                alwaysLog("Resuming silent playback after page visibility: showing")
                session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
            }
            return
        }

        if hasBehaviorRestriction(WebCore.MediaElementSession.RequirePageVisibilityToPlayAudio.rawValue) {
            if elementIsHidden {
                alwaysLog("Suspending audible playback after page visibility: hidden")
                session.beginInterruption(.EnteringBackground)
            } else {
                alwaysLog("Resuming audible playback after page visibility: showing")
                session.endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
            }
        }
    }

    /// Called when the client data buffering timer fires.
    @cxx
    @implementation
    public func clientDataBufferingTimerFired() {
        guard let element = self.element() else {
            return
        }

        infoLog("visible = \(element.elementIsHidden())")

        updateClientDataBuffering()

        if state() != .Playing || !element.elementIsHidden() {
            return
        }

        guard let manager = client().sessionManager().get() else {
            return
        }

        let restrictions = manager.restrictions(mediaType())
        if restrictions.contains(.BackgroundTabPlaybackRestricted) {
            let session: WebCore.PlatformMediaSessionInterface = self
            session.pauseSession()
        }
    }

    // MARK: - Preload

    /// The preload the element's media may use, given the session's restrictions.
    @cxx
    @implementation
    public func effectivePreloadForElement() -> WebCore.MediaPlayerPreload {
        let preload: WebCore.MediaPlayerPreload = {
            guard let element = self.element() else {
                return .None
            }

            let preload = element.effectivePreloadValue()

            if pageExplicitlyAllowsElementToAutoplayInline(element) {
                return preload
            }

            if m_restrictions & WebCore.MediaElementSession.AutoPreloadingNotPermitted.rawValue != 0 {
                if preload.rawValue > WebCore.MediaPlayerPreload.MetaData.rawValue {
                    return .MetaData
                }
            }

            return preload
        }()

        alwaysLog("\(preload)")

        return preload
    }
}

/// The names of the restrictions, in the order and spelling the C++ prints them.
// FIXME: Remove the file-static C++ restrictionNames() of the same text in MediaElementSession.cpp when addBehaviorRestriction() is ported.
private func restrictionNames(_ restriction: Swift.UInt32) -> Swift.String {
    let table: [(Swift.UInt32, Swift.String)] = [
        (WebCore.MediaElementSession.NoRestrictions.rawValue, "NoRestrictions"),
        (WebCore.MediaElementSession.RequireUserGestureForLoad.rawValue, "RequireUserGestureForLoad"),
        (WebCore.MediaElementSession.RequireUserGestureForVideoRateChange.rawValue, "RequireUserGestureForVideoRateChange"),
        (WebCore.MediaElementSession.RequireUserGestureForAudioRateChange.rawValue, "RequireUserGestureForAudioRateChange"),
        (WebCore.MediaElementSession.RequireUserGestureForFullscreen.rawValue, "RequireUserGestureForFullscreen"),
        (WebCore.MediaElementSession.RequirePageConsentToLoadMedia.rawValue, "RequirePageConsentToLoadMedia"),
        (WebCore.MediaElementSession.RequirePageConsentToResumeMedia.rawValue, "RequirePageConsentToResumeMedia"),
        (WebCore.MediaElementSession.RequireUserGestureToShowPlaybackTargetPicker.rawValue, "RequireUserGestureToShowPlaybackTargetPicker"),
        (WebCore.MediaElementSession.WirelessVideoPlaybackDisabled.rawValue, "WirelessVideoPlaybackDisabled"),
        (WebCore.MediaElementSession.RequireUserGestureToAutoplayToExternalDevice.rawValue, "RequireUserGestureToAutoplayToExternalDevice"),
        (WebCore.MediaElementSession.AutoPreloadingNotPermitted.rawValue, "AutoPreloadingNotPermitted"),
        (WebCore.MediaElementSession.InvisibleAutoplayNotPermitted.rawValue, "InvisibleAutoplayNotPermitted"),
        (WebCore.MediaElementSession.OverrideUserGestureRequirementForMainContent.rawValue, "OverrideUserGestureRequirementForMainContent"),
        (WebCore.MediaElementSession.RequireUserGestureToControlControlsManager.rawValue, "RequireUserGestureToControlControlsManager"),
        (WebCore.MediaElementSession.RequirePlaybackToControlControlsManager.rawValue, "RequirePlaybackToControlControlsManager"),
        (WebCore.MediaElementSession.RequireUserGestureForVideoDueToLowPowerMode.rawValue, "RequireUserGestureForVideoDueToLowPowerMode"),
        (
            WebCore.MediaElementSession.RequireUserGestureForVideoDueToAggressiveThermalMitigation.rawValue,
            "RequireUserGestureForVideoDueToAggressiveThermalMitigation"
        ),
        (
            WebCore.MediaElementSession.RequireUserGestureToStartAudiblePlaybackWhenHidden.rawValue,
            "RequireUserGestureToStartAudiblePlaybackWhenHidden"
        ),
    ]

    var names: [Swift.String] = []
    for (flag, name) in table where restriction & flag != 0 {
        names.append(name)
    }
    return names.joined(separator: ", ")
}

// FIXME: Remove this copy of the file-static C++ predicate of the same name in MediaElementSession.cpp when the callers of that one are ported.
private func pageExplicitlyAllowsElementToAutoplayInline(_ element: borrowing WebCore.HTMLMediaElement) -> Bool {
    let document = element.document()
    guard let page = document.page() else {
        return false
    }
    return document.isMediaDocument() && document.ownerElement() == nil && page.allowsMediaDocumentInlinePlayback()
}

// Derived from the duration of the "You've got mail!" AOL sound:
private let youveGotMailDuration = WTF.MediaTime(95, 100)

private func isElementLongEnoughForMainContent(_ element: borrowing WebCore.HTMLMediaElement) -> Bool {
    if element.readyState().rawValue < WebCore.HTMLMediaElementEnums.HAVE_METADATA.rawValue {
        return false
    }

    return youveGotMailDuration.isLess(than: element.durationMediaTime())
}

#endif
