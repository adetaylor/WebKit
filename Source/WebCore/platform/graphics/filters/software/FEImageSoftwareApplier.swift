// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.FEImageParameters
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.IntPoint
import WebCore_Private.Core.IntRect
import WebCore_Private.Core.NativeImage

// FEImageSoftwareApplier::apply(): all of the source image drawn into its place in the result. NativeImage sources are
// drawn by C++ (FEImageBridge.cpp).
func feImageApplySoftware(
    _ context: borrowing WebCore.FilterApplyContext,
    _ parameters: borrowing WebCore.FEImageParameters,
    _ source: FilterImageSource,
    _ result: inout FilterImageImpl
) -> Bool {
    guard let resultImage = result.imageBuffer().get() else {
        return false
    }

    let sourceImageRect = parameters.sourceImageRect
    if sourceImageRect.isEmpty() {
        return true
    }

    switch source {
    case .nativeImage(let nativeImage):
        var imageRect = context.scaledByFilterScale(sourceImageRect)
        imageRect.moveBy(negatedLocation(result.absoluteImageRect))
        WebCore.feImageDrawNativeImage(nativeImage, resultImage, WebCore.roundedIntRect(imageRect))
        return true
    case .imageBuffer(let imageBuffer):
        var destinationRect = sourceImageRect
        destinationRect.moveBy(result.primitiveSubregion.location())
        destinationRect.scale(context.filterScale)
        destinationRect.moveBy(negatedLocation(result.absoluteImageRect))
        let bufferBounds = WebCore.FloatRect(WebCore.FloatPoint(), imageBuffer.logicalSize())
        let drawing = WebCore.ImageBufferDrawing(resultImage)
        let context = drawing.context()
        context.drawImageBuffer(
            imageBuffer,
            destinationRect,
            bufferBounds,
            WebCore.GraphicsContextSwiftBridge.rasterOptions(.SourceOver, .Normal)
        )
        return true
    case .none:
        assertionFailure()
        return false
    }
}

// -rect.location() as a FloatPoint, the negation wrapping on overflow.
private func negatedLocation(_ rect: WebCore.IntRect) -> WebCore.FloatPoint {
    let location = rect.location()
    return WebCore.FloatPoint(WebCore.IntPoint(0 &- location.x(), 0 &- location.y()))
}

#endif // ENABLE_WEBCORE_SWIFT
