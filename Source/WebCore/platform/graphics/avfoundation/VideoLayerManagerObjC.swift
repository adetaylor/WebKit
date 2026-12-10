// Copyright (C) 2016-2018 Apple Inc. All rights reserved.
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

internal import AVFoundation
internal import QuartzCore
public import WebCore_Private.Core.VideoLayerManagerObjC
import WebCore_Private.Core.WebCoreCALayerExtras
import WebCore_Private.Core.WebVideoContainerLayer

#if ENABLE_VIDEO_PRESENTATION_MODE
extension WebCore.FloatRect {
    fileprivate var cgRect: CGRect {
        CGRect(x: Double(x()), y: Double(y()), width: Double(width()), height: Double(height()))
    }
}
#endif

extension WebCore.VideoLayerManagerObjC {
    /// Sizes the inline layer to the content size.
    @cxx
    @implementation
    public func setPresentationSize(_ contentSize: WebCore.FloatSize) {
        m_videoInlineLayer.get()?.frame = CGRect(
            x: 0,
            y: 0,
            width: Double(contentSize.width()),
            height: Double(contentSize.height())
        )
    }

    /// Removes the video layer, and drops the layers.
    @cxx
    @implementation
    public func didDestroyVideoLayer() {
        logDidDestroyVideoLayer()

        #if ENABLE_VIDEO_PRESENTATION_MODE
        self.setTextTrackRepresentationLayer(nil)
        #endif
        m_videoLayer.get()?.removeFromSuperlayer()

        m_videoInlineLayer = .init(nil)
        m_videoLayer = .init(nil)
    }

    fileprivate func setVideoLayerBody(_ videoLayer: CALayer?, _ contentSize: WebCore.FloatSize) {
        m_videoLayer = .init(videoLayer)
        videoLayer?.web_disableAllActions()

        let container = WebVideoContainerLayer()
        m_videoInlineLayer = .init(container)
        container.name = "WebVideoContainerLayer"
        container.frame = CGRect(x: 0, y: 0, width: Double(contentSize.width()), height: Double(contentSize.height()))
        container.contentsGravity = .resizeAspect
        if AVFoundationFrameworkIsAvailable, let playerLayer = AVFoundationClass.cast(videoLayer, to: AVFoundationClass.AVPlayerLayer) {
            container.playerLayer = playerLayer
        }

        guard let videoLayer else {
            return
        }
        #if ENABLE_VIDEO_PRESENTATION_MODE
        if let fullscreen = m_videoFullscreenLayer.get() {
            videoLayer.frame = m_videoFullscreenFrame.cgRect
            fullscreen.insertSublayer(videoLayer, at: 0)
            return
        }
        #endif
        videoLayer.frame = container.bounds
        container.insertSublayer(videoLayer, at: 0)
    }

    #if ENABLE_VIDEO_PRESENTATION_MODE
    /// The frame of the video layer in fullscreen.
    @cxx
    @implementation
    public func videoFullscreenFrame() -> WebCore.FloatRect {
        m_videoFullscreenFrame
    }

    /// Sets the frame of the video layer in fullscreen, and moves the layer if it is in fullscreen.
    @cxx
    @implementation
    public func setVideoFullscreenFrame(_ videoFullscreenFrame: WebCore.FloatRect) {
        logSetVideoFullscreenFrame(videoFullscreenFrame)

        m_videoFullscreenFrame = videoFullscreenFrame
        guard m_videoFullscreenLayer.get() != nil else {
            return
        }

        m_videoLayer.get()?.frame = videoFullscreenFrame.cgRect
        syncTextTrackBoundsBody()
    }

    fileprivate func setTextTrackRepresentationLayerBody(_ representationLayer: CALayer?) {
        if representationLayer === m_textTrackRepresentationLayer.get() {
            syncTextTrackBoundsBody()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        m_textTrackRepresentationLayer.get()?.removeFromSuperlayer()
        m_textTrackRepresentationLayer = .init(representationLayer)

        if let fullscreen = m_videoFullscreenLayer.get(), let layer = m_textTrackRepresentationLayer.get() {
            syncTextTrackBoundsBody()
            fullscreen.addSublayer(layer)
        }

        CATransaction.commit()
    }
    #endif

    /// Sets the text track representation layer's frame to the fullscreen frame when they differ.
    @cxx
    @implementation
    public func syncTextTrackBounds() {
        syncTextTrackBoundsBody()
    }

    fileprivate func syncTextTrackBoundsBody() {
        #if ENABLE_VIDEO_PRESENTATION_MODE
        guard
            m_videoFullscreenLayer.get() != nil,
            let layer = m_textTrackRepresentationLayer.get()
        else {
            return
        }

        let bounds = layer.bounds
        let frame = m_videoFullscreenFrame
        if Float(bounds.origin.x) == frame.x()
            && Float(bounds.origin.y) == frame.y()
            && Float(bounds.size.width) == frame.width()
            && Float(bounds.size.height) == frame.height()
        {
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        layer.frame = frame.cgRect

        CATransaction.commit()
        #endif
    }
}

// FIXME: Make this a member when a @cxx @implementation member can take an Objective-C object parameter (no radar: not yet filed).
@_expose(Cxx)
func videoLayerManagerSetVideoLayer(_ manager: WebCore.VideoLayerManagerObjC, _ layer: borrowing CALayer?, _ size: WebCore.FloatSize) {
    manager.setVideoLayerBody(copy layer, size)
}

#if ENABLE_VIDEO_PRESENTATION_MODE
// FIXME: Make this a member when a @cxx @implementation member can take an Objective-C object parameter (no radar: not yet filed).
@_expose(Cxx)
func videoLayerManagerSetTextTrackRepresentationLayer(_ manager: WebCore.VideoLayerManagerObjC, _ layer: borrowing CALayer?) {
    manager.setTextTrackRepresentationLayerBody(copy layer)
}
#endif
