// Copyright (C) 2007-2025 Apple Inc. All rights reserved.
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

#if ENABLE_VIDEO

internal import WebCore_Private
internal import WebCore_Private.Core.MediaPlayer

private func toFloatSize(_ size: WebCore.LayoutSize) -> WebCore.FloatSize {
    WebCore.FloatSize(size.width().toFloat(), size.height().toFloat())
}

private func hasMetadata(_ videoElement: WebCore.HTMLVideoElement) -> Bool {
    videoElement.readyState().rawValue >= WebCore.HTMLMediaElementEnums.HAVE_METADATA.rawValue
}

private func isPictureInPicture(_ videoElement: WebCore.HTMLVideoElement) -> Bool {
    videoElement.fullscreenMode() == UInt32(WebCore.MediaPlayerEnums.VideoFullscreenModePictureInPicture)
}

extension WebCore.RenderVideo {
    @cxx
    @implementation
    public override func willBeDestroyed() {
        self.visibleInViewportStateChanged()

        if let player = videoElement().player() {
            player.renderVideoWillBeDestroyed()
        }

        renderMediaWillBeDestroyed()
    }

    @cxx
    @implementation
    public override func visibleInViewportStateChanged() {
        videoElement().isVisibleInViewportChanged()
    }

    /// C++ `RenderVideo::defaultSize` implementation.
    @cxx
    @implementation
    public static func defaultSize() -> WebCore.IntSize {
        // These values are specified in the spec.
        let cDefaultWidth: Int32 = 300
        let cDefaultHeight: Int32 = 150

        return WebCore.IntSize(cDefaultWidth, cDefaultHeight)
    }

    @cxx
    @implementation
    public override func intrinsicSizeChanged() {
        if videoElement().shouldDisplayPosterImage() {
            renderMediaIntrinsicSizeChanged()
            if !imageResourceHasStyleImage() {
                m_cachedImageSize = intrinsicSize()
                if updateIntrinsicSize() || selfNeedsLayout() {
                    invalidateLineLayout()
                }
            }
            return
        }
        if updateIntrinsicSize() {
            invalidateLineLayout()
        }
    }

    /// C++ `RenderVideo::updateIntrinsicSize` implementation.
    @cxx
    @implementation
    public func updateIntrinsicSize() -> Bool {
        let size = calculateIntrinsicSize()
        // Never set the element size to zero when in a media document.
        if size.isEmpty() && document().isMediaDocument() {
            return false
        }

        // Treat the media player's natural size as visually non-empty.
        if hasMetadata(videoElement()) {
            renderBoxIncrementVisuallyNonEmptyPixelCountIfNeeded(WebCore.roundedIntSize(size))
        }

        if size == intrinsicSize() {
            return false
        }

        renderReplacedSetIntrinsicSize(size)
        invalidateContentLogicalWidths()
        setNeedsLayout()
        return true
    }

    /// C++ `RenderVideo::calculateIntrinsicSizeInternal` implementation.
    @cxx
    @implementation
    public func calculateIntrinsicSizeInternal() -> WebCore.LayoutSize {
        // This implements the intrinsic width/height calculation from:
        // https://html.spec.whatwg.org/#the-video-element:dimension-attributes:~:text=The%20intrinsic%20width%20of%20a%20video%20element's%20playback%20area
        // If the video playback area is currently represented by the poster image,
        // the intrinsic width and height are that of the poster image.
        let videoElement = videoElement()
        let player = videoElement.player()

        // Assume the intrinsic width is that of the video.
        if let player, hasMetadata(videoElement) {
            let size = WebCore.LayoutSize(player.naturalSize())
            if !size.isEmpty() {
                return size
            }
        }

        // <video> in standalone media documents should not use the default 300x150
        // size since they also have audio-only files. By setting the intrinsic
        // size to 300x1 the video will resize itself in these cases, and audio will
        // have the correct height (it needs to be > 0 for controls to render properly).
        if videoElement.document().isMediaDocument() {
            return WebCore.LayoutSize(WebCore.LayoutUnit(Self.defaultSize().width()), WebCore.LayoutUnit(Int32(1)))
        }

        return WebCore.LayoutSize(Self.defaultSize())
    }

    /// C++ `RenderVideo::calculateIntrinsicSize` implementation.
    @cxx
    @implementation
    public func calculateIntrinsicSize() -> WebCore.LayoutSize {
        if shouldApplySizeContainment() {
            return intrinsicSize()
        }

        // Return cached poster size directly if we're using it, since it's already scaled.
        // Determine what we should display: poster or video.
        // If the show-poster-flag is set (or there is no video frame to display) AND
        // there is a poster image, display the poster.
        let videoElement = videoElement()
        let player = videoElement.player()
        let shouldUsePoster =
            (videoElement.shouldDisplayPosterImage() || !(player?.hasAvailableVideoFrame() ?? false)) && hasPosterFrameSize()

        if shouldUsePoster {
            var cachedSize = m_cachedImageSize
            if shouldApplyInlineSizeContainment() {
                if isHorizontalWritingMode() {
                    cachedSize.setWidth(intrinsicSize().width())
                } else {
                    cachedSize.setHeight(intrinsicSize().height())
                }
            }
            return cachedSize
        }

        var calculatedIntrinsicSize = calculateIntrinsicSizeInternal()
        calculatedIntrinsicSize.scale(self[.Style].usedZoom())

        if shouldApplyInlineSizeContainment() {
            if isHorizontalWritingMode() {
                calculatedIntrinsicSize.setWidth(intrinsicSize().width())
            } else {
                calculatedIntrinsicSize.setHeight(intrinsicSize().height())
            }
        }
        return calculatedIntrinsicSize
    }

    /// C++ `RenderVideo::imageChanged` implementation, after the base call.
    @cxx
    @implementation
    public func imageChangedBody() {
        // Cache the image intrinsic size so we can continue to use it to draw the image correctly
        // even if we know the video intrinsic size but aren't able to draw video frames yet
        // (we don't want to scale the poster to the video size without keeping aspect ratio).
        if videoElement().shouldDisplayPosterImage() {
            m_cachedImageSize = intrinsicSize()
        }

        // The intrinsic size is now that of the image, but in case we already had the
        // intrinsic size of the video we call this here to restore the video size.
        if updateIntrinsicSize() || selfNeedsLayout() {
            invalidateLineLayout()
        }
    }

    /// C++ `RenderVideo::posterAwareIntrinsicSize` implementation.
    @cxx
    @implementation
    public func posterAwareIntrinsicSize() -> WebCore.LayoutSize {
        if videoElement().shouldDisplayPosterImage() {
            return m_cachedImageSize
        }
        return intrinsicSize()
    }

    @cxx
    @implementation
    public override func zoomedNaturalDimensions() -> WebCore.NaturalDimensions {
        if videoElement().shouldDisplayPosterImage() {
            return renderImageZoomedNaturalDimensions()
        }
        return WebCore.NaturalDimensions.fixed(toFloatSize(intrinsicSize()))
    }

    /// C++ `RenderVideo::videoBox` implementation.
    @cxx
    @implementation
    public func videoBox() -> WebCore.IntRect {
        let videoElement = videoElement()
        if let mediaPlayer = videoElement.player(), mediaPlayer.shouldIgnoreIntrinsicSize() {
            return WebCore.snappedIntRect(contentBoxRect())
        }

        let intrinsicSize = posterAwareIntrinsicSize()

        // Only bypass the view-box crop once the fullscreen/PiP transition has genuinely settled
        // (isChangingVideoFullscreenMode() false): fullscreenMode() flips synchronously on request,
        // well before the async transition animation finishes, so bypassing immediately would show
        // full/natural content while the animation still anchors on the cropped inline geometry.
        if isBypassingObjectViewBoxForPictureInPicture() {
            return WebCore.snappedIntRect(WebCore.LayoutRect(WebCore.LayoutPoint(), intrinsicSize))
        }
        if hasObjectViewBoxSet() && videoElement.isFullscreen() && !videoElement.isChangingVideoFullscreenMode() {
            return WebCore.snappedIntRect(contentBoxRect())
        }

        return WebCore.snappedIntRect(replacedContentRect())
    }

    /// C++ `RenderVideo::isBypassingObjectViewBoxForPictureInPicture` implementation.
    @cxx
    @implementation
    public func isBypassingObjectViewBoxForPictureInPicture() -> Bool {
        if !hasObjectViewBoxSet() {
            return false
        }
        let videoElement = videoElement()
        return videoElement.isFullscreen() && !videoElement.isChangingVideoFullscreenMode() && isPictureInPicture(videoElement)
    }

    private func objectFitContentsRectForFullscreenCompositing(_ dest: WebCore.LayoutRect) -> WebCore.LayoutRect? {
        let videoElement = videoElement()
        // Deliberately not gated on !isChangingVideoFullscreenMode(): dest (from videoBox()) is
        // screen-shaped throughout the transition too, since the :fullscreen UA stylesheet resizes
        // the box synchronously on request, well before the transition animation finishes. Applying
        // this same fit math throughout (rather than only once settled) keeps the crop's framing
        // consistent across the transition, avoiding a jump to a differently-shaped crop the moment
        // the transition ends.
        if !videoElement.isFullscreen() {
            return nil
        }
        if isPictureInPicture(videoElement) {
            return nil
        }

        // Fill doesn't need a bespoke uniform scale here: the plain per-axis stretch mapping
        // (the fallback below) already matches its semantics exactly.
        let objectFit = self[.Style].objectFit()
        if objectFit != .Cover && objectFit != .Contain {
            return nil
        }

        let naturalSize = toFloatSize(posterAwareIntrinsicSize())
        guard let subrect = resolvedObjectViewBox(naturalSize).value else {
            return nil
        }

        // Match native fullscreen video presentation (and other browsers' behavior): scale the crop
        // subregion uniformly, either growing it to cover the destination with no letterboxing
        // (object-fit: cover, cropping further into the subregion as needed) or shrinking it to fit
        // within the destination with no cropping (object-fit: contain, letterboxing instead) — the
        // same semantics object-fit itself uses, just anchored on the view-box subrect rather than
        // the whole natural frame. The result is the oversized (cover) or undersized (contain)
        // full-frame rect to use as the contents rect; the destination rect itself (unchanged)
        // remains the clip.
        let destRect = layoutRectToFloatRect(dest)
        let scale =
            objectFit == .Cover
            ? max(destRect.width() / subrect.width(), destRect.height() / subrect.height())
            : min(destRect.width() / subrect.width(), destRect.height() / subrect.height())
        // The scaled subrect exactly matches destRect on the constraining axis (the one that
        // determined `scale`), and either overflows (cover) or underflows (contain) it on the other
        // axis. Position that difference according to object-position — matching
        // RenderReplaced::replacedContentRect()'s handling of the same overflow/underflow — rather
        // than always centering, which would ignore an author-specified object-position.
        let scaledSubrectWidth = subrect.width() * scale
        let scaledSubrectHeight = subrect.height() * scale
        let offset = evaluatedObjectPosition(
            WebCore.LayoutUnit(Double(destRect.width() - scaledSubrectWidth)),
            WebCore.LayoutUnit(Double(destRect.height() - scaledSubrectHeight))
        )
        let scaledSubrectOrigin = WebCore.FloatPoint(
            destRect.x() + offset.width().toFloat(),
            destRect.y() + offset.height().toFloat()
        )
        let fullRect = WebCore.FloatRect(
            scaledSubrectOrigin.x() - subrect.x() * scale,
            scaledSubrectOrigin.y() - subrect.y() * scale,
            naturalSize.width() * scale,
            naturalSize.height() * scale
        )
        return WebCore.LayoutRect(fullRect)
    }

    /// C++ `RenderVideo::croppedVideoBoxForCompositing` implementation.
    @cxx
    @implementation
    public func croppedVideoBoxForCompositing() -> WebCore.LayoutRect {
        let dest = WebCore.LayoutRect(videoBox())
        if !hasObjectViewBoxSet() {
            return dest
        }
        if isBypassingObjectViewBoxForPictureInPicture() {
            return dest
        }
        if let objectFitRect = objectFitContentsRectForFullscreenCompositing(dest) {
            return objectFitRect
        }
        return computePaintRectForObjectViewBox(dest, posterAwareIntrinsicSize())
    }

    /// C++ `RenderVideo::inlineVideoBox` implementation.
    @cxx
    @implementation
    public func inlineVideoBox() -> WebCore.LayoutRect {
        // Like videoBox(), but never applies the fullscreen/PiP object-view-box bypass.
        // Used for the fullscreen/PiP transition-anchor rect (VideoPresentationManager's
        // inlineVideoFrame()), which is queried while fullscreenMode() already/still
        // reports the target mode, and must reflect where the video sits when displayed
        // inline (i.e. cropped), not the fullscreen/PiP steady-state display box.
        let videoElement = videoElement()
        if let mediaPlayer = videoElement.player(), mediaPlayer.shouldIgnoreIntrinsicSize() {
            return contentBoxRect()
        }

        // For object-fit: cover, replacedContentRect() intentionally returns a rect larger
        // than contentBoxRect() (grown/centered to crop-to-fill) — correct for painting/
        // compositing, where the overflow is clipped separately, but wrong as a transition
        // anchor, since VideoPresentationInterfaceMac uses this rect directly as the on-screen
        // frame with no clip layer of its own. Intersecting with contentBoxRect() clamps cover's
        // overshoot to the true visible box; it's a no-op for fill/contain/none, whose rects
        // are already contained within (or equal to) contentBoxRect().
        var result = replacedContentRect()
        result.intersect(contentBoxRect())

        // Snap to the same integer CSS-pixel grid as videoBox() (which bounds the steady-state
        // compositing clip, see RenderLayerBacking::updateContentsRects()'s use of videoBox() to
        // intersect the clipping rect). Without this, the unsnapped result here can differ from the
        // snapped clip boundary by a fraction of a pixel, producing a brief seam along one edge right
        // as the PiP/fullscreen transition hands off to steady-state compositing.
        return WebCore.LayoutRect(WebCore.snappedIntRect(result))
    }

    /// C++ `RenderVideo::videoBoxInMainFrameView` implementation.
    @cxx
    @implementation
    public func videoBoxInMainFrameView() -> WebCore.IntRect {
        guard let view = document().view() else {
            return WebCore.IntRect()
        }

        var videoBox = videoBox()
        videoBox.moveBy(absoluteBoundingBoxRectLocation())
        return view.contentsToMainFrameView(videoBox)
    }

    /// C++ `RenderVideo::shouldDisplayVideo` implementation.
    @cxx
    @implementation
    public func shouldDisplayVideo() -> Bool {
        !videoElement().shouldDisplayPosterImage()
    }

    /// C++ `RenderVideo::failedToLoadPosterImage` implementation.
    @cxx
    @implementation
    public func failedToLoadPosterImage() -> Bool {
        imageResourceErrorOccurred()
    }

    /// C++ `RenderVideo::layoutBody` implementation; `RenderVideo::layout` holds the stack check point.
    @cxx
    @implementation
    public func layoutBody() {
        _ = updateIntrinsicSize()
        renderMediaLayout()
        _ = updatePlayer()
    }

    /// C++ `RenderVideo::styleDidChange` implementation, after the base call and with an old style.
    @cxx
    @implementation
    public func styleDidChangeBody(_ objectFitChanged: Bool, _ objectViewBoxChanged: Bool) {
        if objectFitChanged {
            setNeedsLayout()
        }

        // RenderReplaced::styleDidChange() already schedules a layout for an object-view-box change
        // when a dimension is auto, since the view box can affect the natural size in that case. With
        // explicit sizing that layout is skipped, but the compositing layer's cached crop rect and
        // video gravity still need to be refreshed, which a plain repaint won't do on its own.
        if objectViewBoxChanged && !needsLayout() {
            contentChanged(.Video)
        }
    }

    @cxx
    @implementation
    public override func createShareableBitmap(
        _: WebCore.CreateShareableBitmapFromImageOptions
    ) -> WebCore.RenderImage.ShareableBitmapRefPtr {
        videoElement().bitmapImageForCurrentTimeSync()
    }

    @cxx
    @implementation
    public override func createShareableBitmapAsync(
        _: WebCore.CreateShareableBitmapFromImageOptions
    ) -> WebCore.RenderImage.ShareableBitmapPromiseRef {
        videoElement().bitmapImageForCurrentTime()
    }

    @cxx
    @implementation
    public override func updateFromElement() {
        renderMediaUpdateFromElement()
        if updatePlayer() {
            invalidateLineLayout()
        }
    }

    /// C++ `RenderVideo::updatePlayer` implementation.
    @cxx
    @implementation
    public func updatePlayer() -> Bool {
        if renderTreeBeingDestroyed() {
            return false
        }

        let intrinsicSizeChanged = updateIntrinsicSize()
        assert(!intrinsicSizeChanged || !view().frameView().isInRenderTreeLayoutForSwift())

        let videoElement = videoElement()
        guard let mediaPlayer = videoElement.player() else {
            return intrinsicSizeChanged
        }

        withExtendedLifetime(mediaPlayer) {
            if videoElement.inActiveDocument() {
                contentChanged(.Video)
            }

            // Keep in sync with RenderLayerBacking::updateVideoGravity()'s object-view-box handling:
            // the cropped-frame geometry computed for object-view-box already bakes in object-fit, so
            // the player shouldn't also letterbox to preserve aspect ratio. Without this, the player's
            // m_shouldMaintainAspectRatio (used as the default video gravity once a fullscreen/PiP
            // transition ends and videoFullscreenLayer() becomes null, see
            // MediaPlayerPrivateAVFoundationObjC::updateVideoLayerGravity()) would race against, and
            // briefly override, the correct Resize gravity for any non-Fill object-fit value.
            let shouldMaintainAspectRatio = !hasObjectViewBoxSet() && self[.Style].objectFit() != .Fill
            videoElement.updateMediaPlayer(videoBox().size(), shouldMaintainAspectRatio)
        }
        return intrinsicSizeChanged
    }

    @cxx
    @implementation
    public override func computeReplacedLogicalWidth(
        _ isComputingIntrinsicSize: WebCore.IsComputingIntrinsicSize
    ) -> WebCore.LayoutUnit {
        renderReplacedComputeReplacedLogicalWidthRespectingMinMaxWidth(
            renderReplacedComputeReplacedLogicalWidth(isComputingIntrinsicSize),
            isComputingIntrinsicSize
        )
    }

    @cxx
    @implementation
    public override func minimumReplacedHeight() -> WebCore.LayoutUnit {
        renderReplacedMinimumReplacedHeight()
    }

    /// C++ `RenderVideo::supportsAcceleratedRendering` implementation.
    @cxx
    @implementation
    public func supportsAcceleratedRendering() -> Bool {
        videoElement().supportsAcceleratedRendering()
    }

    /// C++ `RenderVideo::acceleratedRenderingStateChanged` implementation.
    @cxx
    @implementation
    public func acceleratedRenderingStateChanged() {
        videoElement().acceleratedRenderingStateChanged()
    }

    /// C++ `RenderVideo::requiresImmediateCompositing` implementation.
    @cxx
    @implementation
    public func requiresImmediateCompositing() -> Bool {
        guard let player = videoElement().player() else {
            return false
        }
        return player.requiresImmediateCompositing()
    }

    /// C++ `RenderVideo::foregroundIsKnownToBeOpaqueInRect` implementation.
    @cxx
    @implementation
    public func foregroundIsKnownToBeOpaqueInRectBody(_ localRect: WebCore.LayoutRect, _ maxDepthToTest: UInt32) -> Bool {
        let videoElement = videoElement()
        if videoElement.shouldDisplayPosterImage() {
            return renderImageForegroundIsKnownToBeOpaqueInRect(localRect, maxDepthToTest)
        }

        if !videoBox().contains(WebCore.enclosingIntRect(localRect)) {
            return false
        }

        // object-view-box's inset() can be negative, making the view box a superset of the natural
        // size, in which case the painted frame is smaller than videoBox() and leaves gaps.
        if !objectViewBoxIsContainedWithinNaturalSize() {
            return false
        }

        if let player = videoElement.player() {
            return !player.videoFrameHasAlpha() && player.hasAvailableVideoFrame()
        }

        return false
    }

    /// C++ `RenderVideo::hasVideoMetadata` implementation.
    @cxx
    @implementation
    public func hasVideoMetadata() -> Bool {
        if let player = videoElement().player() {
            return player.readyState().rawValue >= WebCore.MediaPlayerReadyState.HaveMetadata.rawValue
        }
        return false
    }

    /// C++ `RenderVideo::hasPosterFrameSize` implementation.
    @cxx
    @implementation
    public func hasPosterFrameSize() -> Bool {
        var isEmpty = m_cachedImageSize.isEmpty()
        // For contain: inline-size, if the block-size is not empty, it shouldn't be treated as empty here,
        // so that contain: inline-size could affect the intrinsic size, which should be 0 x block-size.
        if shouldApplyInlineSizeContainment() {
            isEmpty =
                isHorizontalWritingMode()
                ? m_cachedImageSize.height().rawValue() == 0 : m_cachedImageSize.width().rawValue() == 0
        }
        return videoElement().shouldDisplayPosterImage() && !isEmpty && !imageResourceErrorOccurred()
    }

    /// C++ `RenderVideo::hasDefaultObjectSize` implementation.
    @cxx
    @implementation
    public func hasDefaultObjectSize() -> Bool {
        !hasVideoMetadata() && !hasPosterFrameSize() && !shouldApplySizeContainment()
    }
}

#endif // ENABLE_VIDEO
