/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#pragma once

#include <WebCore/AffineTransform.h>
#include <WebCore/Color.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/FloatRect.h>
#include <WebCore/FloatRoundedRect.h>
#include <WebCore/FloatSegment.h>
#include <WebCore/GraphicsTypes.h>
#include <WebCore/ImageBuffer.h>
#include <WebCore/Path.h>
#include <WebCore/RasterDrawingOptions.h>
#include <WebCore/RenderingMode.h>
#include <WebCore/SourceImage.h>
#include <WebCore/WindRule.h>
#include <span>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>

#if USE(CG)
#include <CoreGraphics/CGGeometry.h>
#endif

namespace WebCore {

class GraphicsContext;
class NativeImage;
class VideoFrame;

// Vector<FloatPoint>, which Swift cannot spell: a one-parameter Vector has no import (WTF::Vector's other parameters have defaults).
using FloatPointVector = Vector<FloatPoint>;

// A GraphicsContext lent to WebCore's Swift for one call. Swift can't keep it: the view is non-escapable. Its members are
// the GraphicsContext calls WebCore's Swift makes, with GraphicsContext's default arguments.
class WEBCORE_EXPORT SWIFT_VIEW SWIFT_SAFE SWIFT_NONSENDABLE GraphicsContextView {
public:
    explicit GraphicsContextView(GraphicsContext& context LIFETIME_BOUND)
        : m_context(context)
    {
    }

    void save() const;
    void restore() const;
    void translate(const FloatSize&) const;
    void concatCTM(const AffineTransform&) const;
    void scale(const FloatSize&) const;
    void clip(const FloatRect&) const;
    void resetClip() const;
    void setAlpha(float) const;
    void setFillColor(const Color&) const;
    void setStrokeColor(const Color&) const;
    void setStrokeThickness(float) const;
    void setFillRule(WindRule) const;
    // A pattern of the image, repeated in both directions.
    void setFillPattern(ImageBuffer&, const AffineTransform& patternSpaceTransform) const;
    void setCompositeOperation(CompositeOperator, BlendMode) const;
    void clearDropShadow() const;
    void fillRect(const FloatRect&) const;
    void fillRect(const FloatRect&, const Color&) const;
    // The virtual fillRect(), as a recorder overrides it.
    void fillRect(const FloatRect&, const Color&, CompositeOperator, BlendMode) const;
    void fillPath(const Path&) const;
    void clearRect(const FloatRect&) const;
    void unwindStateStack() const;
    void setImageInterpolationQuality(InterpolationQuality) const;
    // The draws of GraphicsContext's own overloads, with all of the options.
    void drawImageBuffer(ImageBuffer&, FloatPoint destination, RasterDrawingOptions) const;
    void drawImageBuffer(ImageBuffer&, const FloatRect& destination, RasterDrawingOptions) const;
    void drawImageBuffer(ImageBuffer&, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions) const;
    void drawNativeImage(NativeImage&, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions) const;
    void drawPattern(NativeImage&, const FloatRect& destination, const FloatRect& tile, const AffineTransform& patternTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions) const;
    void drawPattern(ImageBuffer&, const FloatRect& destination, const FloatRect& tile, const AffineTransform& patternTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions) const;
    void clipPath(const Path&, WindRule) const;
    void clipOut(const FloatRect&) const;
    void clipOut(const Path&) const;
    void clipToNativeImage(NativeImage&, const FloatRect&) const;
    void strokePath(const Path&) const;
    void drawEllipse(const FloatRect&) const;
    void fillRoundedRectImpl(const FloatRoundedRect&, const Color&) const;
    // Copies, so that Swift holds no reference into the context.
    CompositeMode compositeMode() const;
    void setCompositeMode(CompositeMode) const;
    WindRule fillRule() const;
    Color fillColor() const;
    bool shadowsIgnoreTransforms() const;
    // GraphicsContext::createImageBuffer(), leaving the rendering mode to the context.
    RefPtr<ImageBuffer> createImageBuffer(const FloatSize&, float resolutionScale, const ColorSpace&, PixelFormat) const;

private:
    // The setters change the state, which a renderer call of the context may be borrowing: not while one runs.
    GraphicsContext& forStateChange() const;

    GraphicsContext& m_context;
};

// An ImageBuffer that WebCore's Swift draws into. It keeps the image buffer alive, and lends its context while Swift holds
// it.
class WEBCORE_EXPORT SWIFT_SELF_CONTAINED ImageBufferDrawing {
public:
    explicit ImageBufferDrawing(ImageBuffer& imageBuffer)
        : m_imageBuffer(imageBuffer)
    {
    }

    GraphicsContextView context() const LIFETIME_BOUND;

private:
    Ref<ImageBuffer> m_imageBuffer;
};

// What the Swift function of the lines for text of a context (computeRectsAndStrokeColorForLinesForText) takes for the line's
// segments, named for Swift (CGConversions.swift), which cannot spell a std::span.
using LineSegmentSpan = std::span<const FloatSegment>;

// Implemented in Swift, for the GraphicsContext members of the same names. Values, since a function Swift implements takes
// no references to write through: a line's rect, with the color adjusted for it.
struct LineBoundsAndColor {
    FloatRect bounds;
    Color color;
};

LineBoundsAndColor computeLineBoundsAndAntialiasingModeForText(AffineTransform, FloatRect, bool printing, Color);

// What GraphicsContext::createScaledImageBuffer() makes its buffer by: the size to make it at, and the scales and translation of
// its context. Empty when the enlarged size is.
struct ScaledImageBufferLayout {
    bool isEmpty { true };
    FloatSize bufferSize;
    FloatSize clampingScale { 1, 1 };
    bool translates { false };
    FloatSize translation;
    FloatSize contentScale { 1, 1 };
};

ScaledImageBufferLayout scaledImageBufferLayout(FloatSize, FloatSize scale);
ScaledImageBufferLayout scaledImageBufferLayout(FloatRect, FloatSize scale);
void applyScaledImageBufferLayout(ImageBuffer&, ScaledImageBufferLayout);

// Implemented in Swift, for the GraphicsContext members each name says. Their values are the member's, since the context itself
// cannot be named in Swift: the mode of GraphicsContext::renderingModeForCompatibleBuffer(), the context's device-scaled CTM for
// scaleFactorForDrawing(), whether nativeImageForDrawing() copies, and a view of the context to fillEllipseAsPath().
RenderingMode compatibleBufferRenderingMode(RenderingMode);
FloatSize scaleFactorForDrawingWithCTM(AffineTransform, FloatRect destRect, FloatRect srcRect);
float dashedLinePatternOffset(float patternWidth, float strokeWidth);
RefPtr<NativeImage> nativeImageOfImageBuffer(ImageBuffer&, bool copy);
void fillEllipseWithPath(GraphicsContextView, FloatRect);
void strokeEllipseWithPath(GraphicsContextView, FloatRect);
FloatSize shadowOffsetForPlatform(bool shadowsIgnoreTransforms, FloatSize);
void drawRaisedEllipseWithColors(GraphicsContextView, FloatRect, Color ellipseColor, Color shadowColor);
void drawNativeImageAtPoint(GraphicsContextView, const NativeImage&, FloatPoint, RasterDrawingOptions);
void drawNativeImageInRect(GraphicsContextView, const NativeImage&, FloatRect, RasterDrawingOptions);
void drawImageBufferAtPoint(GraphicsContextView, ImageBuffer&, FloatPoint, RasterDrawingOptions);
void drawImageBufferInRect(GraphicsContextView, ImageBuffer&, FloatRect, RasterDrawingOptions);
void drawImageBufferWithSource(GraphicsContextView, ImageBuffer&, FloatRect destination, FloatRect source, RasterDrawingOptions, bool copyNativeImage);
void clipRoundedRectOfView(GraphicsContextView, FloatRoundedRect);
void clipOutRoundedRectOfView(GraphicsContextView, FloatRoundedRect);
void fillRectWithCompositeOperation(GraphicsContextView, FloatRect, Color, CompositeOperator, BlendMode);
void fillRoundedRectWithBlendMode(GraphicsContextView, FloatRoundedRect, Color, BlendMode);
void fillRectWithRoundedHoleOfView(GraphicsContextView, FloatRect, FloatRoundedRect holeRect, Color);
FloatPointVector centerLineAndCutOffCornersOfLine(bool isVerticalLine, float cornerWidth, FloatPoint, FloatPoint);
void drawPatternOfSourceImage(GraphicsContextView, SourceImage, FloatRect destRect, FloatRect tileRect, AffineTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions);
void drawPatternOfImageBuffer(GraphicsContextView, ImageBuffer&, FloatRect destRect, FloatRect source, AffineTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions, bool copyNativeImage);
void drawVideoFrameOfView(GraphicsContextView, const VideoFrame&, FloatRect destination, bool discardAlpha, RasterDrawingOptions);
void clipTransformedPathOfView(GraphicsContextView, AffineTransform, Path, WindRule);

// Values that WebCore's Swift draws with and can't spell itself: ColorSpace::SRGB() returns a reference, and Color's
// named colors are constexpr static members.
namespace GraphicsContextSwiftBridge {

inline ColorSpace sRGBColorSpace()
{
    return ColorSpace::SRGB();
}

inline ColorSpace displayP3ColorSpace()
{
    return ColorSpace::DisplayP3();
}

inline bool isExtendedDisplayP3ColorSpace(const ColorSpace& colorSpace)
{
    return colorSpace == ColorSpace::ExtendedDisplayP3() || colorSpace == ColorSpace::ExtendedLinearDisplayP3();
}

inline Color blackColor()
{
    return Color::black;
}

// FIXME: (rdar://N) Swift cannot name a C++ class template specialization.
inline Color displayP3Color(float red, float green, float blue, float alpha)
{
    return Color { DisplayP3<float> { red, green, blue, alpha } };
}

inline Color transparentBlackColor()
{
    return Color::transparentBlack;
}

// Color's constructors from components are templates, which Swift cannot call: an 8-bit sRGB color whose red, green and blue
// are clamped to the range.
inline Color srgbaColorClampingExceptAlpha(int red, int green, int blue, uint8_t alpha)
{
    return makeFromComponentsClampingExceptAlpha<SRGBA<uint8_t>>(red, green, blue, alpha);
}

// RasterDrawingOptions' constructors from options are templates, so each overload is spelled here in C++.
inline RasterDrawingOptions rasterOptions(CompositeOperator compositeOperator)
{
    return { compositeOperator };
}

inline RasterDrawingOptions rasterOptions(CompositeOperator compositeOperator, BlendMode blendMode)
{
    return { compositeOperator, blendMode };
}

inline RasterDrawingOptions rasterOptions(RasterDrawingOptions options, CompositeOperator compositeOperator)
{
    return { options, compositeOperator };
}

} // namespace GraphicsContextSwiftBridge

} // namespace WebCore
