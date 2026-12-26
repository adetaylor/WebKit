// Copyright (C) 2026 Apple Inc. All rights reserved.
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

#if ENABLE_GPU_PROCESS

import WebCore_Private
import WebKit_Internal

/// The rects to paint for a dirty region: each of its rects, scaled to device pixels, snapped out to whole ones and
/// scaled back. When there are more than `maxRectsToPaint` rects, or they cover more than `wastedSpaceThreshold`
/// of the region's bounds, painting them one by one costs more than painting the bounds once, so the bounds are the one
/// rect.
// FIXME: Swift imports PlatformCALayer::webLayerMaxRectsToPaint, a static const unsigned, but not
// webLayerWastedSpaceThreshold, a static constexpr float. The value of both is per-platform (only Cocoa ports have
// PlatformCALayer; the others never fall back to the bounds), so C++ passes both and Swift does not read the constant.
@cxx
@implementation
func computePaintingRectsForDirtyRects(
    _ dirtyRects: WebKit.DirtyRectList,
    _ dirtyBounds: WebCore.IntRect,
    _ dirtyArea: UInt64,
    _ resolutionScale: Float,
    _ maxRectsToPaint: UInt32,
    _ wastedSpaceThreshold: Float
) -> WebKit.PaintRectList {
    // FIXME: a span of the parameter itself is refused as escaping its scope in an @implementation function (error:
    // lifetime-dependent variable 'rects' escapes its scope; `borrowing` cannot implement the C++ by-value parameter),
    // so it is read through a local.
    let dirtyRectList = dirtyRects
    let rects: Span<WebCore.IntRect> = dirtyRectList.span()
    let paintsBounds =
        rects.count > Int(maxRectsToPaint)
        || Float(dirtyArea) > wastedSpaceThreshold * Float(dirtyBounds.width()) * Float(dirtyBounds.height())

    // FIXME: find a consistent way to scale and snap dirty and CG clip rects.
    var paintingRects = WebKit.PaintRectList()
    if paintsBounds {
        paintingRects.append(consuming: paintingRect(dirtyBounds, resolutionScale))
        return paintingRects
    }
    for index in rects.indices {
        paintingRects.append(consuming: paintingRect(rects[index], resolutionScale))
    }
    return paintingRects
}

private func paintingRect(_ rect: WebCore.IntRect, _ resolutionScale: Float) -> WebCore.FloatRect {
    var scaledRect = WebCore.FloatRect(rect)
    scaledRect.scale(resolutionScale)
    scaledRect = WebCore.FloatRect(WebCore.enclosingIntRect(scaledRect))
    scaledRect.scale(1 / resolutionScale)
    return scaledRect
}

#endif // ENABLE_GPU_PROCESS
