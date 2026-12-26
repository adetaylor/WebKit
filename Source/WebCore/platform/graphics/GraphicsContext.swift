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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.Color
import WebCore_Private.Core.CompositeOperation
import WebCore_Private.Core.CornerRadii
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.FloatRoundedRect
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.NativeImage
import WebCore_Private.Core.Path
import WebCore_Private.Core.RenderingMode
import WebCore_Private.Core.SourceImage
import WebCore_Private.Core.VideoFrame
import WebCore_Private.Core.WindRule

extension WebCore {
    /// GraphicsContext::renderingModeForCompatibleBuffer(), of the context's mode: the modes that draw no pixels have a
    /// buffer that does, since compatible buffers are drawn into and then read back, masked or filtered.
    @cxx
    @implementation
    public static func compatibleBufferRenderingMode(_ renderingMode: WebCore.RenderingMode) -> WebCore.RenderingMode {
        if renderingMode == .PDFDocument || renderingMode == .DisplayList {
            return .Unaccelerated
        }
        return renderingMode
    }

    /// GraphicsContext::scaleFactorForDrawing(), once the source rect is known to be non-empty: the factor that the context's
    /// transform, with its device scale, and the source rect give the destination rect.
    @cxx
    @implementation
    public static func scaleFactorForDrawingWithCTM(
        _ ctm: WebCore.AffineTransform,
        _ destRect: WebCore.FloatRect,
        _ srcRect: WebCore.FloatRect
    ) -> WebCore.FloatSize {
        let transformedDestRect = ctm.mapRect(destRect)
        return WebCore.FloatSize(
            transformedDestRect.width() / srcRect.width(),
            transformedDestRect.height() / srcRect.height()
        )
    }

    /// GraphicsContext::dashedLinePatternOffsetForPatternAndStrokeWidth().
    ///
    /// The pattern starts with full fill and ends with the empty fill: start with the empty phase after the corner, and where the patterns do not fill the line evenly, move the
    /// start so that the pattern is balanced between the corners.
    @cxx
    @implementation
    public static func dashedLinePatternOffset(_ patternWidth: Swift.Float, _ strokeWidth: Swift.Float) -> Swift.Float {
        var patternOffset = patternWidth
        let numberOfSegments = (strokeWidth / patternWidth).rounded(.down)
        let oddNumberOfSegments = numberOfSegments.truncatingRemainder(dividingBy: 2) != 0
        let remainder = strokeWidth - (numberOfSegments * patternWidth)
        if oddNumberOfSegments && remainder != 0 {
            patternOffset -= remainder / 2
        } else if !oddNumberOfSegments {
            if remainder != 0 {
                patternOffset += patternOffset - (patternWidth + remainder) / 2
            } else {
                patternOffset += patternWidth / 2
            }
        }
        return patternOffset
    }

    /// GraphicsContext::nativeImageForDrawing(): a copy of the image buffer's image where the context draws into it or
    /// defers its drawing, else a reference to it.
    @cxx
    @implementation
    public static func nativeImageOfImageBuffer(_ imageBuffer: WebCore.ImageBuffer, _ copy: Bool) -> WebCore.RefPtrNativeImage {
        if copy {
            return imageBuffer.copyNativeImage()
        }
        return imageBuffer.createNativeImageReference()
    }

    /// GraphicsContext::fillEllipseAsPath(): fills the path of the ellipse.
    @cxx
    @implementation
    public static func fillEllipseWithPath(_ context: WebCore.GraphicsContextView, _ ellipse: WebCore.FloatRect) {
        var path = WebCore.Path()
        path.addEllipseInRect(ellipse)
        context.fillPath(path)
    }

    /// GraphicsContext::strokeEllipseAsPath(): strokes the path of the ellipse.
    @cxx
    @implementation
    public static func strokeEllipseWithPath(_ context: WebCore.GraphicsContextView, _ ellipse: WebCore.FloatRect) {
        var path = WebCore.Path()
        path.addEllipseInRect(ellipse)
        context.strokePath(path)
    }

    /// GraphicsContext::platformShadowOffset(): the offset, flipped vertically where the context's shadows ignore the transform.
    @cxx
    @implementation
    public static func shadowOffsetForPlatform(_ shadowsIgnoreTransforms: Bool, _ offset: WebCore.FloatSize) -> WebCore.FloatSize {
        #if USE_CG
        if shadowsIgnoreTransforms {
            return WebCore.FloatSize(offset.width(), -offset.height())
        }
        #endif
        return offset
    }

    /// GraphicsContext::drawRaisedEllipse(): the ellipse in the shadow color, one unit below, then in its own color.
    @cxx
    @implementation
    public static func drawRaisedEllipseWithColors(
        _ context: WebCore.GraphicsContextView,
        _ rect: WebCore.FloatRect,
        _ ellipseColor: WebCore.Color,
        _ shadowColor: WebCore.Color
    ) {
        context.save()

        context.setStrokeColor(shadowColor)
        context.setFillColor(shadowColor)

        context.drawEllipse(
            WebCore.FloatRect(
                WebCore.FloatPoint(rect.x(), rect.y() + 1),
                WebCore.FloatSize(rect.width(), rect.height())
            )
        )

        context.setStrokeColor(ellipseColor)
        context.setFillColor(ellipseColor)

        context.drawEllipse(rect)

        context.restore()
    }

    /// GraphicsContext::drawNativeImage(const NativeImage&, FloatPoint, RasterDrawingOptions): the whole image at the point.
    @cxx
    @implementation
    public static func drawNativeImageAtPoint(
        _ context: WebCore.GraphicsContextView,
        _ image: borrowing WebCore.NativeImage,
        _ destination: WebCore.FloatPoint,
        _ options: WebCore.RasterDrawingOptions
    ) {
        let size = WebCore.FloatSize(image.size())
        context.drawNativeImage(
            image,
            WebCore.FloatRect(destination, size),
            WebCore.FloatRect(WebCore.FloatPoint(), size),
            options
        )
    }

    /// GraphicsContext::drawNativeImage(const NativeImage&, const FloatRect&, RasterDrawingOptions): the whole image in the rect.
    @cxx
    @implementation
    public static func drawNativeImageInRect(
        _ context: WebCore.GraphicsContextView,
        _ image: borrowing WebCore.NativeImage,
        _ destination: WebCore.FloatRect,
        _ options: WebCore.RasterDrawingOptions
    ) {
        let size = WebCore.FloatSize(image.size())
        context.drawNativeImage(image, destination, WebCore.FloatRect(WebCore.FloatPoint(), size), options)
    }

    /// GraphicsContext::drawImageBuffer(ImageBuffer&, const FloatPoint&, RasterDrawingOptions): the whole buffer at the point.
    @cxx
    @implementation
    public static func drawImageBufferAtPoint(
        _ context: WebCore.GraphicsContextView,
        _ image: WebCore.ImageBuffer,
        _ destination: WebCore.FloatPoint,
        _ options: WebCore.RasterDrawingOptions
    ) {
        let size = image.logicalSize()
        context.drawImageBuffer(
            image,
            WebCore.FloatRect(destination, size),
            WebCore.FloatRect(WebCore.FloatPoint(), size),
            options
        )
    }

    /// GraphicsContext::drawImageBuffer(ImageBuffer&, const FloatRect&, RasterDrawingOptions): the whole buffer in the rect.
    @cxx
    @implementation
    public static func drawImageBufferInRect(
        _ context: WebCore.GraphicsContextView,
        _ image: WebCore.ImageBuffer,
        _ destination: WebCore.FloatRect,
        _ options: WebCore.RasterDrawingOptions
    ) {
        context.drawImageBuffer(image, destination, WebCore.FloatRect(WebCore.FloatPoint(), image.logicalSize()), options)
    }

    /// GraphicsContext::drawImageBuffer(ImageBuffer&, const FloatRect&, const FloatRect&, RasterDrawingOptions): the part of the
    /// buffer's image, with the source in the buffer's pixels. `copyNativeImage` is whether GraphicsContext::nativeImageForDrawing()
    /// copies.
    @cxx
    @implementation
    public static func drawImageBufferWithSource(
        _ context: WebCore.GraphicsContextView,
        _ image: WebCore.ImageBuffer,
        _ destination: WebCore.FloatRect,
        _ source: WebCore.FloatRect,
        _ options: WebCore.RasterDrawingOptions,
        _ copyNativeImage: Bool
    ) {
        var scaledSource = source
        scaledSource.scale(image.resolutionScale())
        if let nativeImage = nativeImageOfImageBuffer(image, copyNativeImage).get() {
            context.drawNativeImage(nativeImage, destination, scaledSource, options)
        }
    }

    /// GraphicsContext::clipRoundedRect(): clips to the path of the rounded rect.
    @cxx
    @implementation
    public static func clipRoundedRectOfView(_ context: WebCore.GraphicsContextView, _ rect: WebCore.FloatRoundedRect) {
        var path = WebCore.Path()
        path.addRoundedRect(rect, .PreferNative)
        context.clipPath(path, .EvenOdd)
    }

    /// GraphicsContext::clipOutRoundedRect(): clips out the rect where its corners are square, else its path.
    @cxx
    @implementation
    public static func clipOutRoundedRectOfView(_ context: WebCore.GraphicsContextView, _ rect: WebCore.FloatRoundedRect) {
        if !rect.hasNonZeroRadii() {
            context.clipOut(rect.rectValue())
            return
        }

        var path = WebCore.Path()
        path.addRoundedRect(rect, .PreferNative)
        context.clipOut(path)
    }

    /// GraphicsContext::fillRect(const FloatRect&, const Color&, CompositeOperator, BlendMode): fills with the composite
    /// operation, then restores the context's composite mode.
    @cxx
    @implementation
    public static func fillRectWithCompositeOperation(
        _ context: WebCore.GraphicsContextView,
        _ rect: WebCore.FloatRect,
        _ color: WebCore.Color,
        _ compositeOperator: WebCore.CompositeOperator,
        _ blendMode: WebCore.BlendMode
    ) {
        let previousCompositeMode = context.compositeMode()
        context.setCompositeOperation(compositeOperator, blendMode)
        context.fillRect(rect, color)
        context.setCompositeMode(previousCompositeMode)
    }

    /// GraphicsContext::fillRoundedRect(): fills the rounded rect with the blend mode and the context's composite operator.
    @cxx
    @implementation
    public static func fillRoundedRectWithBlendMode(
        _ context: WebCore.GraphicsContextView,
        _ rect: WebCore.FloatRoundedRect,
        _ color: WebCore.Color,
        _ blendMode: WebCore.BlendMode
    ) {
        let previousCompositeMode = context.compositeMode()
        if rect.hasNonZeroRadii() {
            context.setCompositeOperation(previousCompositeMode.operation, blendMode)
            context.fillRoundedRectImpl(rect, color)
            context.setCompositeMode(previousCompositeMode)
        } else {
            context.fillRect(rect.rectValue(), color, previousCompositeMode.operation, blendMode)
        }
    }

    /// GraphicsContext::fillRectWithRoundedHole(): fills the rect less the hole, by the even-odd rule, then restores the
    /// context's fill rule and color.
    @cxx
    @implementation
    public static func fillRectWithRoundedHoleOfView(
        _ context: WebCore.GraphicsContextView,
        _ rect: WebCore.FloatRect,
        _ holeRect: WebCore.FloatRoundedRect,
        _ color: WebCore.Color
    ) {
        var path = WebCore.Path()
        path.addRect(rect)

        if holeRect.hasNonZeroRadii() {
            path.addRoundedRect(holeRect, .PreferNative)
        } else {
            path.addRect(holeRect.rectValue())
        }

        let oldFillRule = context.fillRule()
        let oldFillColor = context.fillColor()

        context.setFillRule(.EvenOdd)
        context.setFillColor(color)

        context.fillPath(path)

        context.setFillRule(oldFillRule)
        context.setFillColor(oldFillColor)
    }

    /// GraphicsContext::drawPattern(const SourceImage&, ...): the pattern of the image or the image buffer that the source image has.
    @cxx
    @implementation
    public static func drawPatternOfSourceImage(
        _ context: WebCore.GraphicsContextView,
        _ image: WebCore.SourceImage,
        _ destRect: WebCore.FloatRect,
        _ tileRect: WebCore.FloatRect,
        _ patternTransform: WebCore.AffineTransform,
        _ phase: WebCore.FloatPoint,
        _ spacing: WebCore.FloatSize,
        _ options: WebCore.RasterDrawingOptions
    ) {
        if let nativeImage = image.nativeImageIfExists() {
            context.drawPattern(nativeImage, destRect, tileRect, patternTransform, phase, spacing, options)
        } else if let imageBuffer = image.imageBufferIfExists() {
            context.drawPattern(imageBuffer, destRect, tileRect, patternTransform, phase, spacing, options)
        }
    }

    /// GraphicsContext::drawPattern(ImageBuffer&, ...): the pattern of the buffer's image, with the source scaled to the buffer's
    /// resolution. `copyNativeImage` is whether GraphicsContext::nativeImageForDrawing() copies.
    @cxx
    @implementation
    public static func drawPatternOfImageBuffer(
        _ context: WebCore.GraphicsContextView,
        _ image: WebCore.ImageBuffer,
        _ destRect: WebCore.FloatRect,
        _ source: WebCore.FloatRect,
        _ patternTransform: WebCore.AffineTransform,
        _ phase: WebCore.FloatPoint,
        _ spacing: WebCore.FloatSize,
        _ options: WebCore.RasterDrawingOptions,
        _ copyNativeImage: Bool
    ) {
        var scaledSource = source
        scaledSource.scale(image.resolutionScale())
        if let nativeImage = nativeImageOfImageBuffer(image, copyNativeImage).get() {
            context.drawPattern(nativeImage, destRect, scaledSource, patternTransform, phase, spacing, options)
        }
    }

    /// GraphicsContext::drawVideoFrame(): the frame's image, drawn with Copy where its alpha is not used, which is the same as
    /// SourceOver there and cheaper.
    @cxx
    @implementation
    public static func drawVideoFrameOfView(
        _ context: WebCore.GraphicsContextView,
        _ frame: borrowing WebCore.VideoFrame,
        _ destination: WebCore.FloatRect,
        _ discardAlpha: Bool,
        _ options: WebCore.RasterDrawingOptions
    ) {
        guard let image = frame.copyNativeImage().get() else {
            return
        }
        var size = image.size()
        if options.orientation().usesWidthAsHeight() {
            size = size.transposedSize()
        }
        var compositeOperator = options.compositeOperator()
        if compositeOperator == .SourceOver && (discardAlpha || !image.hasAlpha()) {
            compositeOperator = .Copy
        }
        context.drawNativeImage(
            image,
            destination,
            WebCore.FloatRect(WebCore.FloatPoint(), WebCore.FloatSize(size)),
            WebCore.GraphicsContextSwiftBridge.rasterOptions(options, compositeOperator)
        )
    }

    /// GraphicsContext::clipTransformedPath(): clips to the path with the transform applied.
    @cxx
    @implementation
    public static func clipTransformedPathOfView(
        _ context: WebCore.GraphicsContextView,
        _ pathTransform: WebCore.AffineTransform,
        _ path: WebCore.Path,
        _ windRule: WebCore.WindRule
    ) {
        var transformedPath = path
        transformedPath.transform(pathTransform)
        context.clipPath(transformedPath, windRule)
    }

    /// GraphicsContext::centerLineAndCutOffCorners(): the line's end points moved to its center and in by the corner width.
    @cxx
    @implementation
    public static func centerLineAndCutOffCornersOfLine(
        _ isVerticalLine: Bool,
        _ cornerWidth: Swift.Float,
        _ point1: WebCore.FloatPoint,
        _ point2: WebCore.FloatPoint
    ) -> WebCore.FloatPointVector {
        var start = point1
        var end = point2
        if isVerticalLine {
            let centerOffset = (end.x() - start.x()) / 2
            start.move(centerOffset, cornerWidth)
            end.move(-centerOffset, -cornerWidth)
        } else {
            let centerOffset = (end.y() - start.y()) / 2
            start.move(cornerWidth, centerOffset)
            end.move(-cornerWidth, -centerOffset)
        }

        var result = WebCore.FloatPointVector()
        result.append(consuming: start)
        result.append(consuming: end)
        return result
    }
}

#endif // ENABLE_WEBCORE_SWIFT
