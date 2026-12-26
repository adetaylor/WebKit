// Copyright (C) 2016-2017 Apple Inc. All rights reserved.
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

#if WTF_PLATFORM_IOS_FAMILY || (WTF_PLATFORM_MAC && ENABLE_VIDEO_PRESENTATION_MODE)

internal import Foundation
internal import WebCore_Private
internal import WebCore_Private.Core.HTMLMediaElement
internal import WebCore_Private.Core.HTMLVideoElement
import WebCore_Private.Core.PlaybackSessionModelMediaElement

extension WebCore.PlaybackSessionModelMediaElement {
    private var element: WebCore.HTMLMediaElement? { m_mediaElement.get() }

    // MARK: Updating the clients

    /// Tells the clients whether wireless video playback is disabled, after the media engine changed.
    @cxx
    @implementation
    public func mediaEngineChanged() {
        notifyWirelessVideoPlaybackDisabledChanged(self.wirelessVideoPlaybackDisabled())
    }

    /// Updates the video metadata after the video track's configuration changed.
    @cxx
    @implementation
    public func videoTrackConfigurationChanged() {
        maybeUpdateVideoMetadata()
    }

    /// Refreshes the media selection options after the caption tracks changed.
    @cxx
    @implementation
    public func captionTracksChanged() {
        updateMediaSelectionOptions()
    }

    /// Refreshes the media selection options after captions were enabled or disabled.
    @cxx
    @implementation
    public func captionsEnabledChanged() {
        updateMediaSelectionOptions()
    }

    /// Tells the clients that the element's seekable ranges changed.
    @cxx
    @implementation
    public func seekableRangesChanged() {
        updateSeekableRanges()
    }

    private func updateSeekableRanges() {
        if !hasClients() {
            return
        }

        let timeRanges = self.seekableRanges()
        let seekableTimeRangesLastModifiedTime = self.seekableTimeRangesLastModifiedTime()
        let liveUpdateInterval = self.liveUpdateInterval()

        // The media source reports a buffered change on every append; only tell the clients when the
        // seekable range they would show actually moved.
        if isLastSeekableRanges(timeRanges),
            m_lastSeekableTimeRangesLastModifiedTime == seekableTimeRangesLastModifiedTime,
            m_lastLiveUpdateInterval == liveUpdateInterval
        {
            return
        }

        m_lastSeekableRanges = .init(timeRanges)
        m_lastSeekableTimeRangesLastModifiedTime = seekableTimeRangesLastModifiedTime
        m_lastLiveUpdateInterval = liveUpdateInterval

        notifySeekableRangesChanged(timeRanges, seekableTimeRangesLastModifiedTime, liveUpdateInterval)
    }

    // MARK: Controlling the media element

    /// Plays the element, then reports its rate, since an element that is already playing sends no event.
    @cxx
    @implementation
    public func play() {
        element?.play()

        // If the media element is already playing, it will not result in a "play"
        // event, so explicitly send a rateChanged() notification, to update the
        // cached playback state:
        updateRate()
    }

    /// Pauses the element, then reports its rate, since an element that is already paused sends no event.
    @cxx
    @implementation
    public func pause() {
        element?.pause()

        // If the media element is already paused, it will not result in a "pause"
        // event, so explicitly send a rateChanged() notification, to update the
        // cached playback state:
        updateRate()
    }

    /// Toggles the element between playing and paused.
    @cxx
    @implementation
    public func togglePlayState() {
        element?.togglePlayState()
    }

    /// Begins scrubbing the element.
    @cxx
    @implementation
    public func beginScrubbing() {
        element?.beginScrubbing()
    }

    /// Ends scrubbing the element.
    @cxx
    @implementation
    public func endScrubbing() {
        element?.endScrubbing()
    }

    /// Seeks the element to a time, within the tolerances.
    @cxx
    @implementation
    public func seekToTime(_ time: Double, _ toleranceBefore: Double, _ toleranceAfter: Double) {
        element?.setCurrentTimeWithTolerance(time, toleranceBefore, toleranceAfter)
    }

    /// Seeks the element quickly to a time.
    @cxx
    @implementation
    public func fastSeek(_ time: Double) {
        element?.fastSeek(time)
    }

    /// Ends scanning the element forward or backward.
    @cxx
    @implementation
    public func endScanning() {
        element?.endScanning()
    }

    /// Sets the element's default playback rate.
    @cxx
    @implementation
    public func setDefaultPlaybackRate(_ defaultPlaybackRate: Double) {
        element?.setDefaultPlaybackRate(defaultPlaybackRate)
    }

    /// Sets the element's playback rate.
    @cxx
    @implementation
    public func setPlaybackRate(_ playbackRate: Double) {
        element?.setPlaybackRate(playbackRate)
    }

    /// Toggles the video element between inline and picture-in-picture.
    @cxx
    @implementation
    public func togglePictureInPicture() {
        #if ENABLE_VIDEO_PRESENTATION_MODE
        guard let element = videoElement() else {
            assertionFailure()
            return
        }

        if element.fullscreenMode() == UInt32(WebCore.MediaPlayerEnums.VideoFullscreenModePictureInPicture) {
            element.setPresentationMode(.Inline)
        } else {
            element.setPresentationMode(.PictureInPicture)
        }
        #endif
    }

    /// Sets the player identifier of the video element.
    @cxx
    @implementation
    public func setPlayerIdentifierForVideoElement() {
        guard let element = videoElement() else {
            assertionFailure()
            return
        }

        element.setPlayerIdentifierForVideoElement()
    }

    /// Toggles whether the element is muted.
    @cxx
    @implementation
    public func toggleMuted() {
        if let element {
            element.setMuted(!element.muted())
        }
    }

    /// Sets whether the element is muted.
    @cxx
    @implementation
    public func setMuted(_ muted: Bool) {
        element?.setMuted(muted)
    }

    /// Sets the element's volume.
    @cxx
    @implementation
    public func setVolume(_ volume: Double) {
        element?.setVolume(volume)
    }

    /// Sets whether the element is playing on a second screen.
    @cxx
    @implementation
    public func setPlayingOnSecondScreen(_ value: Bool) {
        element?.setPlayingOnSecondScreen(value)
    }

    /// Enables only the audio track at the selected index in the audio menu's track list.
    @cxx
    @implementation
    public func selectAudioMediaOption(_ selectedAudioIndex: UInt64) {
        guard element != nil else {
            return
        }

        var index: UInt64 = 0
        for track in m_audioTracksForMenu {
            track.get().setEnabled(index == selectedAudioIndex)
            index += 1
        }
    }

    // MARK: Reading the media element

    /// The element's duration, or zero without an element.
    @cxx
    @implementation
    public func duration() -> Double {
        element?.duration() ?? 0
    }

    /// The element's current time, or zero without an element.
    @cxx
    @implementation
    public func currentTime() -> Double {
        element?.currentTime() ?? 0
    }

    /// The furthest time the element has buffered, or zero without an element.
    @cxx
    @implementation
    public func bufferedTime() -> Double {
        element?.maxBufferedTime() ?? 0
    }

    /// Whether the element is playing.
    @cxx
    @implementation
    public func isPlaying() -> Bool {
        if let element {
            return !element.paused()
        }
        return false
    }

    /// Whether the element has no data beyond its current position.
    @cxx
    @implementation
    public func isStalled() -> Bool {
        if let element {
            return element.readyState().rawValue <= WebCore.HTMLMediaElementEnums.HAVE_CURRENT_DATA.rawValue
        }
        return false
    }

    /// The element's default playback rate, or zero without an element.
    @cxx
    @implementation
    public func defaultPlaybackRate() -> Double {
        element?.defaultPlaybackRate() ?? 0
    }

    /// The element's playback rate, or zero without an element.
    @cxx
    @implementation
    public func playbackRate() -> Double {
        element?.playbackRate() ?? 0
    }

    /// The index of the enabled audio track in the audio menu's track list.
    @cxx
    @implementation
    public func audioMediaSelectedIndex() -> UInt64 {
        var index: UInt64 = 0
        for track in m_audioTracksForMenu {
            if track.get().enabled() {
                return index
            }
            index += 1
        }
        return UInt64.max
    }

    /// The element's seekable ranges, or none when it cannot seek.
    @cxx
    @implementation
    public func seekableRanges() -> WebCore.PlatformTimeRanges {
        if let element, element.supportsSeeking() {
            return element.platformSeekable()
        }
        return WebCore.PlatformTimeRanges()
    }

    /// When the element's seekable ranges last changed, or zero without an element.
    @cxx
    @implementation
    public func seekableTimeRangesLastModifiedTime() -> Double {
        element?.seekableTimeRangesLastModifiedTime() ?? 0
    }

    /// The element's live update interval, or zero without an element.
    @cxx
    @implementation
    public func liveUpdateInterval() -> Double {
        element?.liveUpdateInterval() ?? 0
    }

    /// Whether the element can play in reverse faster than normal speed.
    @cxx
    @implementation
    public func canPlayFastReverse() -> Bool {
        if let element {
            return element.minFastReverseRate() < 0.0
        }
        return false
    }

    /// Whether the element plays to a wireless target.
    @cxx
    @implementation
    public func externalPlaybackEnabled() -> Bool {
        element?.webkitCurrentPlaybackTargetIsWireless() ?? false
    }

    /// Whether the element's media session disables wireless video playback.
    @cxx
    @implementation
    public func wirelessVideoPlaybackDisabled() -> Bool {
        element?.mediaSession().wirelessVideoPlaybackDisabled() ?? false
    }

    /// Whether the element is muted.
    @cxx
    @implementation
    public func isMuted() -> Bool {
        element?.muted() ?? false
    }

    /// The element's volume, or zero without an element.
    @cxx
    @implementation
    public func volume() -> Double {
        element?.volume() ?? 0
    }

    /// Whether the element can enter picture-in-picture.
    @cxx
    @implementation
    public func isPictureInPictureSupported() -> Bool {
        element?.isVideo() ?? false
    }

    /// Whether the element is in picture-in-picture.
    @cxx
    @implementation
    public func isPictureInPictureActive() -> Bool {
        guard let element else {
            return false
        }

        let mode = UInt32(WebCore.MediaPlayerEnums.VideoFullscreenModePictureInPicture)
        return element.fullscreenMode() & mode == mode
    }

    /// Whether the element is in in-window fullscreen.
    @cxx
    @implementation
    public func isInWindowFullscreenActive() -> Bool {
        guard let element else {
            return false
        }

        let mode = UInt32(WebCore.MediaPlayerEnums.VideoFullscreenModeInWindow)
        return element.fullscreenMode() & mode == mode
    }

    /// When the element started playing, or zero without an element.
    @cxx
    @implementation
    public func playbackStartedTime() -> Double {
        element?.playbackStartedTime() ?? 0
    }
}

#endif
