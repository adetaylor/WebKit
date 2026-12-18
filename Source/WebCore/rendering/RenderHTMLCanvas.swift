// Copyright (C) 2004-2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private

extension WebCore.RenderHTMLCanvas {
    @cxx
    @implementation
    public override func requiresLayer() -> Bool {
        if renderReplacedRequiresLayer() {
            return true
        }

        // asRenderHTMLCanvas() reports an HDR rendering context only where PIXEL_FORMAT_RGBA16F is enabled.
        var canvasSize = WebCore.IntSize()
        var hasHDRContext = false
        _ = WebCore.asRenderHTMLCanvas(self, &canvasSize, &hasHDRContext)
        if hasHDRContext {
            return true
        }

        return WebCore.canvasCompositingStrategy(self) != WebCore.CanvasPaintedToEnclosingLayer
    }

    @cxx
    @implementation
    public override func canHaveChildren() -> Bool {
        hasDrawableContent() || firstChild() != nil
    }

    /// Returns whether the canvas element has content its drawable descendants can paint into.
    @cxx
    @implementation
    public func hasDrawableContent() -> Bool {
        canvasElement().hasDrawableContent()
    }

    /// Sets the intrinsic size from the canvas element's size and the used zoom.
    @cxx
    @implementation
    public func canvasSizeChanged() {
        // FIXME: Read the canvas element's size here once HTMLCanvasElement imports into Swift; asRenderHTMLCanvas() reads it for now.
        var canvasSize = WebCore.IntSize()
        var ignoredHDR = false
        _ = WebCore.asRenderHTMLCanvas(self, &canvasSize, &ignoredHDR)
        let zoom = self[.Style].usedZoom()
        let zoomedSize = WebCore.LayoutSize(
            WebCore.FloatSize(Float(canvasSize.width()) * zoom, Float(canvasSize.height()) * zoom)
        )

        if zoomedSize == intrinsicSize() {
            return
        }

        renderReplacedSetIntrinsicSize(zoomedSize)

        if (self as WebCore.RenderObject).parent() == nil {
            return
        }
        _ = setNeedsLayoutIfNeededAfterIntrinsicSizeChange()
    }

    @cxx
    @implementation
    public override func zoomedNaturalDimensions() -> WebCore.NaturalDimensions {
        let size = intrinsicSize()
        return WebCore.NaturalDimensions.fixed(WebCore.FloatSize(size.width().toFloat(), size.height().toFloat()))
    }
}
