// Copyright (C) 2015-2020 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

import WebCore_Private.Core.MediaPlayerPrivateMediaStreamAVFObjC

#if ENABLE_MEDIA_STREAM && USE_AVFOUNDATION

internal import QuartzCore
internal import Synchronization
internal import WebCore_Private.Core.AffineTransform
internal import WebCore_Private.Core.AudioMediaStreamTrackRenderer
internal import WebCore_Private.Core.AudioTrackPrivateMediaStream
internal import WebCore_Private.Core.GraphicsContextSwiftBridge
internal import WebCore_Private.Core.MediaPlayer
internal import WebCore_Private.Core.NativeImage
internal import WebCore_Private.Core.VideoTrackPrivateMediaStream

extension WebCore.MediaPlayerPrivateMediaStreamAVFObjC {
    fileprivate func log(_ level: WTFLogLevel, _ method: Swift.String) {
        guard willLogFromSwift(level) else {
            return
        }
        logFromSwift(level, method.utf8.span)
    }

    fileprivate func log(_ level: WTFLogLevel, _ method: Swift.String, _ message: @autoclosure () -> Swift.String) {
        guard willLogFromSwift(level) else {
            return
        }
        let messageBytes = ContiguousArray(message().utf8)
        logFromSwift(level, method.utf8.span, messageBytes.span)
    }

    @cxx
    @implementation
    static func isAvailable() -> Bool {
        AVFoundationFrameworkIsAvailable && CoreMediaFrameworkIsAvailable && AVFoundationClass.AVSampleBufferDisplayLayer != nil
    }

    @cxx
    @implementation
    static func supportsType(_ parameters: WebCore.MediaEngineSupportParameters) -> WebCore.MediaPlayer.SupportsType {
        #if ENABLE_WIRELESS_PLAYBACK_TARGET
        // This engine does not support wireless playback.
        if parameters.playbackTargetType != .None {
            return .IsNotSupported
        }
        #endif

        return (parameters.platformType == .MediaStream && !parameters.requiresRemotePlayback) ? .IsSupported : .IsNotSupported
    }

    @cxx
    @implementation
    func didPassCORSAccessCheck() -> Bool {
        true
    }

    @cxx
    @implementation
    func cancelLoad() {
        log(.Info, "cancelLoad")
        if playing() {
            self.pause()
        }
    }

    @cxx
    @implementation
    func prepareToPlay() {
        log(.Info, "prepareToPlay")
    }

    @cxx
    @implementation
    func setVolume(_ volume: Float) {
        if m_volume == volume {
            return
        }

        log(.Always, "setVolume", makeSwiftString(WTF.String.number(volume)))
        m_volume = volume
        for entry in m_audioTrackMap {
            entry.value.get().setVolume(m_volume)
        }
    }

    @cxx
    @implementation
    func setMuted(_ muted: Bool) {
        if muted == m_muted {
            return
        }

        log(.Always, "setMuted", "\(muted)")
        m_muted = muted
        for entry in m_audioTrackMap {
            entry.value.get().setMuted(m_muted)
        }
    }

    @cxx
    @implementation
    func hasVideo() -> Bool {
        !m_videoTrackMap.isEmpty()
    }

    @cxx
    @implementation
    func hasAudio() -> Bool {
        !m_audioTrackMap.isEmpty()
    }

    @cxx
    @implementation
    func setPageIsVisible(_ isVisible: Bool) {
        if m_isPageVisible == isVisible {
            return
        }

        log(.Always, "setPageIsVisible", "\(isVisible)")
        m_isPageVisible = isVisible
        flushRenderers()
        reenqueueCurrentVideoFrameIfNeeded()
    }

    @cxx
    @implementation
    func setVisibleForCanvas(_: Bool) {
    }

    @cxx
    @implementation
    func setViewportVisibility(_ visibility: WebCore.MediaPlayerViewportVisibility) {
        m_isVisibleInViewPort = visibility != .NotVisible && visibility != .IntersectingViewport
    }

    @cxx
    @implementation
    func duration() -> WTF.MediaTime {
        WTF.MediaTime.positiveInfinite
    }

    @cxx
    @implementation
    func networkState() -> WebCore.MediaPlayerNetworkState {
        m_networkState
    }

    @cxx
    @implementation
    func readyState() -> WebCore.MediaPlayerReadyState {
        m_readyState
    }

    @cxx
    @implementation
    func currentReadyState() -> WebCore.MediaPlayerReadyState {
        guard let mediaStreamPrivate = m_mediaStreamPrivate.get(), mediaStreamPrivate.active(), mediaStreamPrivate.hasTracks() else {
            return .HaveNothing
        }

        let waitingForImage = activeVideoTrack() != nil && m_imagePainter.videoFrame.get() == nil
        if waitingForImage && (!m_haveSeenMetadata || m_waitingForFirstImage) {
            return .HaveNothing
        }

        var allTracksAreLive = !waitingForImage
        if allTracksAreLive {
            let tracks = mediaStreamPrivate.tracks()
            for index in 0..<tracks.size() {
                let track = tracks[index].get()
                if !track.enabled() || track.readyState() != .Live {
                    allTracksAreLive = false
                }
            }
        }

        if m_waitingForFirstImage || (!allTracksAreLive && !m_haveSeenMetadata) {
            return .HaveMetadata
        }

        return .HaveEnoughData
    }

    @cxx
    @implementation
    func updateReadyState() {
        let newReadyState = currentReadyState()

        if newReadyState != m_readyState {
            log(.Always, "updateReadyState", "updated to \u{1F}\(Int32(newReadyState.rawValue))")
            setReadyState(newReadyState)
        }
    }

    @cxx
    @implementation
    func characteristicsChanged() {
        updateCharacteristics()
    }

    fileprivate func updateCharacteristics() {
        var sizeChanged = SizeChanged.No

        guard let mediaStreamPrivate = m_mediaStreamPrivate.get() else {
            preconditionFailure("characteristicsChanged needs a media stream")
        }
        let intrinsicSize = mediaStreamPrivate.intrinsicSize()
        if intrinsicSize.isEmpty() || m_intrinsicSize.isEmpty() {
            if intrinsicSize.height() != m_intrinsicSize.height() || intrinsicSize.width() != m_intrinsicSize.width() {
                m_intrinsicSize = intrinsicSize
                sizeChanged = .Yes
                // FIXME: Use == when a Debug build can link == on a nested C++ enum, which needs the enclosing class's
                // type descriptor, and WebCore does not define one.
                if m_playbackState.rawValue == PlaybackState.None.rawValue {
                    m_playbackState = .Paused
                }
            }
        }

        updateTracks()
        _ = updateDisplayMode()

        scheduleTaskForCharacteristicsChanged(sizeChanged)
    }

    @cxx
    @implementation
    func didAddTrack(_: WebCore.MediaStreamTrackPrivate) {
        updateTracks()
    }

    @cxx
    @implementation
    func didRemoveTrack(_: WebCore.MediaStreamTrackPrivate) {
        updateTracks()
    }

    @cxx
    @implementation
    func setReadyState(_ readyState: WebCore.MediaPlayerReadyState) {
        if m_readyState == readyState {
            return
        }

        if readyState != .HaveNothing {
            m_haveSeenMetadata = true
        }
        m_readyState = readyState
        updateCharacteristics()

        if let player = m_player.get().get() {
            player.readyStateChanged()
        }
    }

    @cxx
    @implementation
    func setNetworkState(_ networkState: WebCore.MediaPlayerNetworkState) {
        if m_networkState == networkState {
            return
        }

        m_networkState = networkState
        if let player = m_player.get().get() {
            player.networkStateChanged()
        }
    }

    @cxx
    @implementation
    func setBufferingPolicy(_ policy: WebCore.MediaPlayerBufferingPolicy) {
        if policy != .Default {
            m_sampleBufferDisplayLayer.get()?.flushAndRemoveImage()
        }
    }

    @cxx
    @implementation
    func audioOutputDeviceChanged() {
        guard let player = m_player.get().get() else {
            return
        }
        var deviceId = player.audioOutputDeviceId()
        if deviceId.isEmpty() {
            deviceId = WebCore.AudioMediaStreamTrackRenderer.defaultDeviceID()
        }
        for entry in m_audioTrackMap {
            entry.value.get().setAudioOutputDevice(deviceId)
        }
    }

    @cxx
    @implementation
    func sampleBufferDisplayLayerStatusDidFail() {
        destroyLayers()
        updateLayersAsNeeded()
    }

    @cxx
    @implementation
    func updateVideoFrameCounters(_ totalFrameCount: UInt64, _ droppedFrameCount: UInt64) {
        m_totalFrameCount = totalFrameCount
        m_droppedFrameCount = droppedFrameCount
    }

    @cxx
    @implementation
    func videoPlaybackQualityMetrics() -> WebCore.OptionalVideoPlaybackQualityMetrics {
        // The fields are read before the C++ calls: a field read after one keeps self alive across it.
        let totalFrameCount = m_totalFrameCount
        let droppedFrameCount = m_droppedFrameCount
        var metrics = WebCore.VideoPlaybackQualityMetrics()
        metrics.totalVideoFrames = UInt32(truncatingIfNeeded: totalFrameCount)
        metrics.droppedVideoFrames = UInt32(truncatingIfNeeded: droppedFrameCount)
        return WebCore.OptionalVideoPlaybackQualityMetrics(metrics)
    }

    @cxx
    @implementation
    func flushRenderers() {
        if let sampleBufferDisplayLayer = m_sampleBufferDisplayLayer.get() {
            sampleBufferDisplayLayer.flush()
        }
    }

    @cxx
    @implementation
    func updateLayersAsNeeded() {
        if let player = m_player.get().get(), player.renderingCanBeAccelerated() {
            ensureLayers()
        } else {
            destroyLayers()
        }
    }

    @cxx
    @implementation
    func engineDescription() -> WTF.String {
        WTF.String("AVFoundation MediaStream Engine")
    }

    @cxx
    @implementation
    func setPlatformDynamicRangeLimit(_ platformDynamicRangeLimit: WebCore.PlatformDynamicRangeLimit) {
        if let rootLayer = m_sampleBufferDisplayLayer.get()?.rootLayer() {
            WebCore.setLayerDynamicRangeLimit(rootLayer, platformDynamicRangeLimit)
        }
    }

    @cxx
    @implementation
    func videoFrameMetadata() -> WebCore.OptionalVideoFrameMetadata {
        // The fields are read before the C++ calls: a field read after one keeps self alive across it.
        let sampleCount = m_sampleCount
        if sampleCount == m_lastVideoFrameMetadataSampleCount {
            return WebCore.OptionalVideoFrameMetadata()
        }
        m_lastVideoFrameMetadataSampleCount = sampleCount
        let intrinsicSize = m_intrinsicSize
        let presentationTime = m_presentationTime
        let processingDuration = m_sampleMetadata.processingDuration
        let captureTime = m_sampleMetadata.captureTime
        let receiveTime = m_sampleMetadata.receiveTime
        let rtpTimestamp = m_sampleMetadata.rtpTimestamp

        var metadata = WebCore.VideoFrameMetadata()
        metadata.width = UInt32(truncatingIfNeeded: intrinsicSize.width())
        metadata.height = UInt32(truncatingIfNeeded: intrinsicSize.height())
        metadata.presentedFrames = UInt32(truncatingIfNeeded: sampleCount)
        metadata.presentationTime = presentationTime.seconds()
        metadata.expectedDisplayTime = presentationTime.seconds()
        metadata.processingDuration = processingDuration
        if let captureTime = Optional(fromCxx: captureTime) {
            metadata.captureTime = .init(captureTime.seconds())
        }
        if let receiveTime = Optional(fromCxx: receiveTime) {
            metadata.receiveTime = .init(receiveTime.seconds())
        }
        metadata.rtpTimestamp = rtpTimestamp

        return WebCore.OptionalVideoFrameMetadata(metadata)
    }

    @cxx
    @implementation
    func hostingContext() -> WebCore.HostingContext {
        if let sampleBufferDisplayLayer = m_sampleBufferDisplayLayer.get() {
            return sampleBufferDisplayLayer.hostingContext()
        }
        return WebCore.HostingContext()
    }

    @cxx
    @implementation
    func setShouldMaintainAspectRatio(_ shouldMaintainAspectRatio: Bool) {
        m_shouldMaintainAspectRatio = shouldMaintainAspectRatio
        if let sampleBufferDisplayLayer = m_sampleBufferDisplayLayer.get() {
            sampleBufferDisplayLayer.setShouldMaintainAspectRatio(shouldMaintainAspectRatio)
        }
    }

    /// The paint, once paintCurrentFrameInContext has checked that there is a frame to paint and that painting is enabled.
    @cxx
    @implementation
    func paintCurrentFrameInContextFromSwift(_ context: WebCore.GraphicsContextView, _ destRect: WebCore.FloatRect, _ paintItBlack: Bool) {
        if !paintItBlack && m_imagePainter.videoFrame.get() != nil {
            updateCurrentFrameImage()
        }

        context.save()
        defer {
            context.restore()
        }
        if paintItBlack {
            let size = WebCore.IntSize(Int32(arm64Truncating: destRect.width()), Int32(arm64Truncating: destRect.height()))
            context.fillRect(WebCore.FloatRect(WebCore.IntRect(WebCore.IntPoint(), size)), WebCore.GraphicsContextSwiftBridge.blackColor())
            return
        }

        guard let image = m_imagePainter.cgImage.get(), let videoFrame = m_imagePainter.videoFrame.get() else {
            return
        }

        let imageRect = WebCore.FloatRect(WebCore.FloatPoint.zero(), WebCore.FloatSize(image.size()))
        let videoTransform = videoTransformationMatrix(videoFrame)
        let transformedDestRect = (videoTransform.inverse().value ?? WebCore.AffineTransform()).mapRect(destRect)
        context.concatCTM(videoTransform)
        context.drawNativeImage(image, transformedDestRect, imageRect, WebCore.GraphicsContextSwiftBridge.rasterOptions(.SourceOver))
    }
}

private func videoTransformationMatrix(_ videoFrame: WebCore.VideoFrame) -> WebCore.AffineTransform {
    let size = videoFrame.presentationSize()
    // A side under one, negative or NaN is zero once truncated to a whole number of pixels.
    if !(size.width() >= 1) || !(size.height() >= 1) {
        return WebCore.AffineTransform()
    }

    let transform = videoFrame.affineTransform(.Clockwise)
    return WebCore.AffineTransform(transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty)
}

/// Holds the callback.
///
/// The notifying thread's hop retains this, and on the main thread reads the callback, which invalidate() may have cleared.
private final class BoundsChangeCallback: Sendable {
    let callback = Mutex<(@Sendable () -> Void)?>(nil)

    func callIfSet() {
        // The callback is called outside the lock, so it cannot re-enter it.
        let callback = callback.withLock { $0 }
        callback?()
    }
}

// The KVO handler runs on the thread that changed the bounds and does only the hop to the main thread.
@objc(WebRootSampleBufferBoundsChangeListener)
final class WebRootSampleBufferBoundsChangeListener: NSObject {
    private let boundsChangeCallback = BoundsChangeCallback()
    private var rootLayer: CALayer?
    private var boundsObservation: NSKeyValueObservation?

    @objc(initWithCallback:)
    init(callback: @escaping @Sendable () -> Void) {
        boundsChangeCallback.callback.withLock { $0 = callback }
    }

    deinit {
        invalidate()
    }

    @objc
    func invalidate() {
        stop()
        boundsChangeCallback.callback.withLock { $0 = nil }
    }

    @objc(begin:)
    func begin(_ layer: CALayer) {
        // The layer stays retained until stop().
        rootLayer = layer
        let boundsChangeCallback = boundsChangeCallback
        boundsObservation = layer.observe(\.bounds, options: [.new]) { _, _ in
            ensureOnWebCoreMainThread {
                boundsChangeCallback.callIfSet()
            }
        }
    }

    private func stop() {
        boundsObservation?.invalidate()
        boundsObservation = nil
        rootLayer = nil
    }
}

#endif
