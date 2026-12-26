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

// The values GraphicsContextCG passes to CGRenderer.swift.

#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include <ImageIO/CGImageMetadata.h>
#include <WebCore/AlphaPremultiplication.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/FloatSegment.h>
#include <WebCore/GraphicsTypes.h>
#include <WebCore/Path.h>
#include <WebCore/PathSegment.h>
#include <WebCore/PlatformExportMacros.h>
#include <WebCore/RasterDrawingOptions.h>
#include <WebCore/RenderingMode.h>
#include <WebCore/ShadowBlurSwiftBridge.h>
#include <WebCore/TextFlags.h>
#include <WebCore/WindRule.h>
#include <algorithm>
#include <optional>
#include <span>
#include <stdint.h>
#include <wtf/Ref.h>
#include <wtf/RefCounted.h>
#include <wtf/RefPtr.h>
#include <wtf/RetainPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>

// CoreVideo's pixel buffer types, declared as CoreVideo does: including <CoreVideo/CVPixelBuffer.h> here pulls in
// ApplicationServices, whose Handle and Pattern are ambiguous in a unified source that has a using-directive by then.
typedef struct __CVBuffer* CVBufferRef;
typedef CVBufferRef CVImageBufferRef;
typedef CVImageBufferRef CVPixelBufferRef;

// A GraphicsDropShadow, with its color passed separately when it isn't sRGBA8.
struct CGRendererShadowValues {
    float width;
    float height;
    float radius;
    float opacity;
    uint32_t packedColor;
    bool isValid;
    bool isVisible;
    bool legacyRadius; // ShadowRadiusMode::Legacy.
};

#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
struct CGRendererColorMatrix {
    float values[20];
};
// GraphicsColorMatrix's ==.
inline bool CGRendererColorMatricesAreEqual(const CGRendererColorMatrix& a, const CGRendererColorMatrix& b)
{
    return std::ranges::equal(a.values, b.values);
}
#endif

// A Gradient's geometry (Gradient::LinearData, RadialData or ConicData) and spread method.
struct CGRendererGradientGeometry {
    uint8_t kind; // 0 linear, 1 radial, 2 conic.
    uint8_t spreadMethod; // GradientSpreadMethod.
    float x0;
    float y0;
    float x1;
    float y1;
    float startRadius;
    float endRadius;
    float aspectRatio;
    float angleRadians;
};

// A sub-image of an image, from WebCore's cache of them unless the image is transient (CGImageCreateWithImageInRect()).
CGImageRef _Nullable CGRendererCopySubimage(CGImageRef _Nonnull, CGRect) CF_RETURNS_RETAINED;

// drawPattern()'s pattern of an image: CGPatternCreateWithImageTransformStep() where CoreGraphics has it, otherwise
// CGPatternCreate() with callbacks that draw the image, aligned to device pixels.
CGPatternRef _Nullable CGRendererCreateImagePattern(CGImageRef _Nullable, CGRect tileBounds, CGAffineTransform, CGFloat xStep, CGFloat yStep) CF_RETURNS_RETAINED;

// ShareableGainMap::applyGainMapToBaseImage(): the HDR image of a base image and its pixel buffer, the gain map's pixel
// buffer, XMP metadata and color space. Null, with the reason logged, if the image or a pixel buffer is null or a step fails.
CGImageRef _Nullable ShareableGainMapApply(CGImageRef _Nullable baseImage, CVPixelBufferRef _Nullable baseImagePixelBuffer, CVPixelBufferRef _Nullable gainMapPixelBuffer, CFDataRef _Nonnull xmpMetadata, CGColorSpaceRef _Nullable gainMapColorSpace) CF_RETURNS_RETAINED;

// CGImageCreatePixelBufferAttributesForHDRTarget() for the HDR target, which writes its result through a pointer. Null if it fails.
CFDictionaryRef _Nullable ShareableGainMapCreateHDRTargetAttributes(CFDictionaryRef _Nonnull attributes, CFDictionaryRef _Nonnull options) CF_RETURNS_RETAINED;

// createScratchCVPixelBuffer(), for the Swift above.
CVPixelBufferRef _Nullable ShareableGainMapCreateScratchPixelBuffer(uint32_t width, uint32_t height, uint32_t pixelFormat, CFDictionaryRef _Nullable attributes, CGColorSpaceRef _Nullable, float headroom) CF_RETURNS_RETAINED;

#if ENABLE(DUMP_GAIN_MAP_IMAGES)
// CVPixelBufferDumpToFile() of the base image's, the gain map's and the target's pixel buffers.
void ShareableGainMapDumpPixelBuffers(CVPixelBufferRef _Nonnull baseImage, CVPixelBufferRef _Nonnull gainMap, CVPixelBufferRef _Nonnull targetImage);
// CGImageDumpToFile() of the base image and the one the gain map is applied to.
void ShareableBitmapDumpPlatformImages(RetainPtr<CGImageRef> baseImage, RetainPtr<CGImageRef> outputImage);
#endif

// What the renderer draws a run of glyphs in a font with (FontCascade::drawGlyphs()), which is the font's alone, so that
// whoever keeps the font can work it out once (CGRendererGlyphFontFactsOf()).
struct CGRendererGlyphFontFacts {
    CGAffineTransform textMatrix; // computeTextMatrix().
    CGAffineTransform verticalTranslationMatrix; // The text matrix without synthetic oblique, for vertical glyph translations.
    float fontSize;
    float syntheticBoldOffset;
    float ascentDelta; // From the alphabetic to the ideographic baseline, for vertical text.
    bool isVertical;
    bool isColorBitmapFont;
    bool allowsAntialiasing;
    bool hasComplexColorFormatTables; // Whether a glyph may have complex color, which the GPU process doesn't draw.
    bool draws; // False for a font of no size, and for a run that the GPU process doesn't draw.
    // For GraphicsContextCGCapture, which names a font by its facts: the platform size, and syntheticBold 1, syntheticOblique 2,
    // vertical 4, isTextOrientationFallback 8.
    float platformSize;
    uint8_t captureFlags;
};

// A run of glyphs lent to CGRenderer.swift for one call: their font, which whoever lends the run keeps, and their advances.
class SWIFT_VIEW SWIFT_SAFE CGRendererGlyphRun {
public:
    CGRendererGlyphRun(CTFontRef _Nonnull font, std::span<const CGGlyph> glyphs LIFETIME_BOUND, std::span<const CGSize> advances LIFETIME_BOUND) __attribute__((availability(swift, unavailable)))
        : m_font(font)
        , m_glyphs(glyphs.first(std::min(glyphs.size(), advances.size())))
        , m_advances(advances.first(m_glyphs.size()))
    {
    }

    std::span<const CGGlyph> glyphs() const LIFETIME_BOUND { return m_glyphs; }
    std::span<const CGSize> advances() const LIFETIME_BOUND { return m_advances; }
    CTFontRef _Nonnull font() const __attribute__((availability(swift, unavailable))) { return m_font; }

private:
    CTFontRef _Nonnull m_font;
    std::span<const CGGlyph> m_glyphs;
    std::span<const CGSize> m_advances;
};

// A run of glyphs that Swift keeps, in a font that it keeps.
inline CGRendererGlyphRun CGRendererMakeGlyphRun(CTFontRef _Nonnull font LIFETIME_BOUND, std::span<const CGGlyph> glyphs LIFETIME_BOUND, std::span<const CGSize> advances LIFETIME_BOUND)
{
    return { font, glyphs, advances };
}

#if ASSERT_ENABLED
// The run's font, retained, for GraphicsContextCGCapture, which reads its name and size.
WEBCORE_EXPORT CTFontRef _Nonnull CGRendererCopyGlyphRunFont(const CGRendererGlyphRun&) CF_RETURNS_RETAINED;
#endif

namespace WTF {
class MediaTime;
class URL;
}
using WTF::MediaTime;
using WTF::URL;

struct CGRendererColorData;

namespace WebCore {
class AffineTransform;
class CGRendererCore;
class Color;
class FloatPoint;
class FloatRect;
class FontBase;
class FloatRoundedRect;
class FreeformGradient;
class GraphicsContext;
struct FloatSegment;
class Gradient;
class GraphicsContextCG;
class GraphicsContextState;
enum class StyleKind : uint8_t;
class ImageBuffer;
class MeshGradient;
class NativeImage;
class Path;
class PathImpl;
class Pattern;
struct PatternParameters;
struct PlatformVideoColorSpace;
enum class VideoFrameRotation : uint16_t;
class SourceBrush;
struct GraphicsDropShadow;

// Color::data() of a color as plain values (CGRendererColorData), which Swift can't read: a Variant.
WEBCORE_EXPORT CGRendererColorData colorData(const Color&);
// The Color of a color's data, which comes from IPC, so it is checked: an empty Color for data it can't be. Swift can't build
// one from a Variant.
WEBCORE_EXPORT Color colorFromData(const CGRendererColorData&);
}

class CGRendererBrushSource;
class CGRendererDestinationColorSpace;
class CGRendererGradientColorSpace;

// The transform as a CGAffineTransform (AffineTransform's and TransformationMatrix's operator CGAffineTransform()).
CGAffineTransform CGRendererAffineTransformOf(WebCore::AffineTransform);

// A gradient's CGGradient in the color space (Gradient::platformGradient()), retained: null where it has none.
WEBCORE_EXPORT CGGradientRef _Nullable CGRendererCopyPlatformGradient(const WebCore::Gradient&, std::optional<WebCore::ColorSpace>) CF_RETURNS_RETAINED;

// What GraphicsContextCG's constructor and beginPage() read of the context: its interpolation quality, its rendering mode (a
// layer's context of unknown type is accelerated), and whether drawing into it may be deferred.
WebCore::InterpolationQuality coreInterpolationQuality(CGContextRef _Nullable platformContext);
WebCore::RenderingMode renderingModeForCGContext(CGContextRef _Nullable platformContext, bool isLayerContext);
bool isDeferredForCGContext(CGContextRef _Nullable platformContext);

// A brush's gradient or pattern, which CGRenderer.swift keeps for the C++ that draws the gradient or makes the pattern's
// CGPattern.
class SWIFT_SELF_CONTAINED CGRendererBrushSource {
public:
    WEBCORE_EXPORT CGRendererBrushSource();
    explicit CGRendererBrushSource(const WebCore::SourceBrush&);
    // A pattern brush, as GraphicsContextState::setFillPattern() sets it.
    WEBCORE_EXPORT explicit CGRendererBrushSource(Ref<const WebCore::Pattern>&&) __attribute__((availability(swift, unavailable)));
    WEBCORE_EXPORT CGRendererBrushSource(const CGRendererBrushSource&);
    WEBCORE_EXPORT CGRendererBrushSource& operator=(const CGRendererBrushSource&);
    WEBCORE_EXPORT ~CGRendererBrushSource();

    // The gradient, with its space transform, and the pattern: null for a brush of another kind. Returned unretained, as the
    // brush's own RefPtr keeps the object: it stays alive until the brush is destroyed or assigned to.
    const WebCore::Gradient* _Nullable gradient() const SWIFT_RETURNS_UNRETAINED { return m_gradient.get(); }
    CGAffineTransform gradientSpaceTransform() const { return m_gradientSpaceTransform; }
    const WebCore::Pattern* _Nullable pattern() const SWIFT_RETURNS_UNRETAINED { return m_pattern.get(); }

private:
    RefPtr<const WebCore::Gradient> m_gradient;
    CGAffineTransform m_gradientSpaceTransform;
    RefPtr<const WebCore::Pattern> m_pattern;
};

// The Refs that SourceBrush::setGradient() and setPattern() take, which Swift builds from a gradient or a pattern.
using CGRendererRefGradient = Ref<const WebCore::Gradient>;
using CGRendererRefPattern = Ref<const WebCore::Pattern>;

// The same brushes, for Swift: a gradient brush, and a pattern brush of a native image or an image buffer.
WEBCORE_EXPORT CGRendererBrushSource CGRendererGradientBrushSource(const WebCore::Gradient&, WebCore::AffineTransform spaceTransform);
WEBCORE_EXPORT CGRendererBrushSource CGRendererNativeImagePatternBrushSource(WebCore::NativeImage&, const WebCore::PatternParameters&);
WEBCORE_EXPORT CGRendererBrushSource CGRendererImageBufferPatternBrushSource(WebCore::ImageBuffer&, const WebCore::PatternParameters&);

// A pattern's tile as a CGImage (Pattern::tileNativeImage()), retained for Swift: null without one.
WEBCORE_EXPORT CGImageRef _Nullable CGRendererCopyPatternTileImage(const WebCore::Pattern&) CF_RETURNS_RETAINED;
// Pattern::createPlatformPattern(): the CGPattern of the pattern's tile in the user space transform, null without a tile.
WEBCORE_EXPORT CGPatternRef _Nullable CGRendererCreatePlatformPattern(const WebCore::Pattern&, WebCore::AffineTransform) CF_RETURNS_RETAINED;

// The CFURL of a link, as GraphicsContextCG::setURLForRect() makes it.
WEBCORE_EXPORT CFURLRef _Nullable CGRendererCopyURL(const URL&) CF_RETURNS_RETAINED;
// For Swift, which can't call them: FloatRoundedRect::rect(), and the raw value of the text drawing mode.
WEBCORE_EXPORT WebCore::FloatRect CGRendererRectOfRoundedRect(const WebCore::FloatRoundedRect&);
WEBCORE_EXPORT uint8_t CGRendererTextDrawingModeValue(WebCore::TextDrawingModeFlags);

// The facts of a font (CGRendererGlyphFontFacts), and its CTFont, which the font keeps: null for a font without one.
WEBCORE_EXPORT CTFontRef _Nullable CGRendererGlyphFontFactsOf(const WebCore::FontBase&, CGRendererGlyphFontFacts&) __attribute__((availability(swift, unavailable)));

// The color space a context paints gradients in (Gradient::paintColorSpace()), which the renderer works out from its
// context's (CGRendererContextColorSpace()) for its gradients.
class SWIFT_SELF_CONTAINED CGRendererGradientColorSpace {
public:
    CGRendererGradientColorSpace() = default;
    explicit CGRendererGradientColorSpace(WebCore::ColorSpace contextColorSpace);

private:
    friend CGGradientRef _Nullable CGRendererCopyBrushGradient(const CGRendererBrushSource&, const CGRendererGradientColorSpace&);
    std::optional<WebCore::ColorSpace> m_colorSpace;
};

// A gradient brush's CGGradient in the color space; null for a brush without a gradient.
WEBCORE_EXPORT CGGradientRef _Nullable CGRendererCopyBrushGradient(const CGRendererBrushSource&, const CGRendererGradientColorSpace&) CF_RETURNS_RETAINED;

// GraphicsContextCG::boundsIncludingDropShadow() of a drop shadow of the offset and radius.
WEBCORE_EXPORT CGRect CGRendererBoundsIncludingDropShadow(CGContextRef _Nonnull, float offsetWidth, float offsetHeight, float radius, bool shadowsIgnoreTransforms, CGRect bounds);
// Whether the transparency layer that bounds a gradient's paint with a drop shadow is cleared when it begins.
inline bool CGRendererClearsGradientShadowLayer()
{
#if HAVE(FIX_FOR_RADAR_190563103)
    return false;
#else
    return true;
#endif
}

// A Color as plain values: Color::data(), its IPC form.
struct CGRendererColorData {
    float c1;
    float c2;
    float c3;
    float alpha;
    uint32_t packedColor;
    uint8_t colorSpace; // ColorSpaceName, for the components.
    uint8_t form; // 0 invalid, 1 packedColor, 2 the components.
    bool isSemantic;
    bool usesFunctionSerialization;
};

// The alternatives of PathSegment::Data, in its order (PathCG.cpp checks).
// Closed, so that Swift switches over it with no default.
#define CG_RENDERER_CLOSED_ENUM __attribute__((enum_extensibility(closed)))
enum class CG_RENDERER_CLOSED_ENUM CGRendererPathSegmentKind : uint8_t {
    MoveTo, LineTo, QuadCurveTo, BezierCurveTo, ArcTo, Arc, ClosedArc, Ellipse, EllipseInRect, Rect, RoundedRect,
    ContinuousRoundedRect, DataLine, DataQuadCurve, DataBezierCurve, DataArc, CloseSubpath
};
#undef CG_RENDERER_CLOSED_ENUM

// A path's single segment as plain values, since Swift can't switch on PathSegment's variant: the floats of the segment's
// members in the order they are declared (a FloatRoundedRect is its rect, then its radii from the top left, each width then
// height). flag is an arc's or an ellipse's counterclockwise direction, or a rounded rect's PreferBezier strategy.
struct CGRendererPathSegment {
    float values[12];
    CGRendererPathSegmentKind kind;
    bool flag;
};

// The plain values of a message's PathSegment, for a Swift receiver, and the PathSegment of them.
WEBCORE_EXPORT CGRendererPathSegment CGRendererPathSegmentValues(WebCore::PathSegment);
WEBCORE_EXPORT WebCore::PathSegment CGRendererPathSegmentFromValues(CGRendererPathSegment);
// The Path of a segment, which a Swift receiver's gradient fills and strokes of a path of one segment use as
// GraphicsContextCG's fillPath() and strokePath() use a Path of it.
WebCore::Path CGRendererPathOfSegment(CGRendererPathSegment);

#if ASSERT_ENABLED
// For GraphicsContextCGCapture (debug builds). A Path as it records it: Path::singleDataLine() as
// one DataLine segment, or Path::applyElements()'s elements as MoveTo, LineTo, QuadCurveTo, BezierCurveTo and CloseSubpath
// segments, their points in values. Made where the Path is, before platformPath() converts it.
class SWIFT_SELF_CONTAINED CGRendererCapturePath {
public:
    explicit CGRendererCapturePath(const WebCore::Path&) __attribute__((availability(swift, unavailable)));
    std::span<const CGRendererPathSegment> elements() const LIFETIME_BOUND { return m_elements.span(); }
private:
    Vector<CGRendererPathSegment> m_elements;
};

// A gradient's color interpolation method: its color space index, hue interpolation method (0 without) and alpha
// premultiplication, in bytes 0, 1 and 2.
WEBCORE_EXPORT uint32_t CGRendererGradientInterpolationMethod(const WebCore::Gradient&);

// drawLinesForText()'s segments, copied for GraphicsContextCGCapture (debug builds), which records them as the call had them.
class SWIFT_SELF_CONTAINED CGRendererSegments {
public:
    explicit CGRendererSegments(std::span<const WebCore::FloatSegment> segments) __attribute__((availability(swift, unavailable)))
        : m_segments(segments)
    {
    }

    std::span<const WebCore::FloatSegment> segments() const LIFETIME_BOUND { return m_segments.span(); }

private:
    Vector<WebCore::FloatSegment> m_segments;
};
#endif // ASSERT_ENABLED

// The calls the recording can't describe, whose names GraphicsContextCGCapture writes.
enum class CGRendererCaptureUnsupported : uint8_t {
    SaveTransform, RestoreTransform, ApplyStrokePattern, ApplyFillPattern, ClipToImageBuffer, DrawFocusRing, DrawSystemImage,
    SetURLForRect, BeginPage, EndPage, SetDestinationForRect, AddDestinationAtPoint
};

// A new context path of a Path's own segments, as GraphicsContextCG's gradient fills and strokes clip to them: a CGPath of
// the Path would convert it in place. PathCG's addToCGContextPath(), which adds them, is C++ that this wraps.
WEBCORE_EXPORT void CGRendererSetContextPath(CGContextRef _Nonnull, const WebCore::Path&);
// The clip out to a Path of the PathImpl, without the Path, whose reference to it a decoded path would otherwise take.
WEBCORE_EXPORT void CGRendererClipOutToPathImpl(CGContextRef _Nonnull, const WebCore::PathImpl&) __attribute__((availability(swift, unavailable)));
// The same for a CGPath, which it adds as addToCGContextPath() adds a rounded rect's, after the clip's bounds.
WEBCORE_EXPORT void CGRendererClipOutToPlatformPath(CGContextRef _Nonnull, CGPathRef _Nonnull);


// A rounded rect's rect and radii as plain values, for CGRenderer.swift, which ShadowBlur::drawRectShadow() and
// drawInsetShadow() take as they are.
struct CGRendererRoundedRect {
    WebCore::ShadowBlurRect rect;
    WebCore::ShadowBlurCornerRadii radii;
};
WEBCORE_EXPORT CGRendererRoundedRect CGRendererRoundedRectOf(WebCore::FloatRoundedRect);

// The CGPath that Path makes (PathCG) for a path of just the segment. Swift's CGMutablePath methods add with an identity
// transform rather than none, which changes what CG stores for -0, infinities and NaN.
WEBCORE_EXPORT CGMutablePathRef _Nonnull CGRendererCreatePath(CGRendererPathSegment) CF_RETURNS_RETAINED;
// What a Swift receiver asks of a message's path besides its CGPath: how many segments it has; its segment, if it has one,
// which it draws without a CGPath; the arc of a pie wedge (Path::pieWedgeArc()) as an Arc segment, or a CloseSubpath segment
// for any other path; and Path::fastBoundingRect() of a path of more than one segment, where it was asked for.
struct CGRendererPathFacts {
    size_t segmentCount;
    CGRendererPathSegment segment;
    CGRendererPathSegment pieWedgeArc;
    CGRect fastBoundingRect;
    bool hasFastBoundingRect;
};
// The segments of a path as C++ decodes them.
using CGRendererPathSegments = Vector<WebCore::PathSegment, 16>;
// The segments added to the path, which is null for a path of no segment or one, as CGRendererCopyPlatformPath() adds a
// PathStream's, and the path's facts, whose bounds, if computesFastBoundingRect, are pathStreamComputeFastBoundingRect()'s,
// in the same pass over the segments.
WEBCORE_EXPORT CGRendererPathFacts CGRendererAddSegmentsToPath(CGMutablePathRef _Nullable, CGRendererPathSegments, bool computesFastBoundingRect);
// The facts of a path of the segments for a clip to it, and, for a path of more than one segment, the segments added to the
// context's path as GraphicsContextCG::clipPath() adds a PathStream's.
WEBCORE_EXPORT CGRendererPathFacts CGRendererAddSegmentsToContextPath(CGContextRef _Nonnull, CGRendererPathSegments);
// The Path of such a CGPath, as a Path of a PathCG, which C++ encodes as the segments of the CGPath's elements.
WEBCORE_EXPORT WebCore::Path CGRendererPathOfPlatformPath(CGPathRef _Nonnull) __attribute__((availability(swift, unavailable)));
// The CGPath that a Path of the PathImpl draws (Path::platformPath()), without the copy of the PathImpl that a Path sharing it
// would make first.
// Unsafe in Swift, which shares the CGPath with the PathImpl: only CGRendererPlatformPath may hold it.
SWIFT_UNSAFE WEBCORE_EXPORT CGPathRef _Nonnull CGRendererCopyPlatformPath(const WebCore::PathImpl&) CF_RETURNS_RETAINED;

// What the renderer's drawNativeImage() takes of an image draw's options: the dynamic range limit, which tone maps an image
// that draws HDR content to standard range, is in limitsDynamicRange.
struct CGRendererImageOptions {
    WebCore::CompositeOperator compositeOperator;
    WebCore::BlendMode blendMode;
    WebCore::InterpolationQuality interpolationQuality;
    uint8_t orientation;
    float headroom;
    float dynamicRangeLimit;
    bool limitsDynamicRange;
    bool drawsHDRContent;
};
// The options as drawNativeImage() takes them. Made in Swift.
WEBCORE_EXPORT CGRendererImageOptions CGRendererImageOptionsFor(WebCore::RasterDrawingOptions);

// The image of an image draw: for a Swift receiver's, whether the identifier names an image (found), and whether it is a
// copy of the image buffer the receiver draws into (isSelfCopy), which the receiver flushes after the draw; the image's size
// and headroom; for an image buffer, its resolution scale, which scales the source rect; and the color matrix that inverts
// an image drawn for an accessibility color mode.
struct CGRendererImageFacts {
    float width;
    float height;
    float headroom;
    float resolutionScale;
    bool found;
    bool isSelfCopy;
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
    bool invertsContent;
    CGRendererColorMatrix invertColorMatrix;
#endif
};
// GraphicsContextCG::drawNativeImage()'s inversion of an image for an accessibility color mode: the facts with the color
// matrix, for options that invert the image (InvertContent::Yes or Forced) where the platform has the mode. Made in Swift.
WEBCORE_EXPORT CGRendererImageFacts CGRendererInvertedImageFacts(const WebCore::NativeImage&, WebCore::FloatRect sourceRect, WebCore::RasterDrawingOptions, CGRendererImageFacts);
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
// The accessibility color mode's matrix that inverts the image, for options that invert it: none without the mode.
using CGRendererOptionalColorMatrix = std::optional<CGRendererColorMatrix>;
CGRendererOptionalColorMatrix CGRendererAXInvertColorMatrix(const WebCore::NativeImage&, const WebCore::FloatRect& sourceRect, WebCore::RasterDrawingOptions);
#endif
// The image of an image buffer that a Swift receiver draws into a context, as GraphicsContext::drawImageBuffer() draws it
// (nativeImageForDrawing()), with its size and headroom, and the color matrix that inverts it where the options do, in the
// facts: null where the buffer has no image. The context is the target image buffer's, or, without one, the context of the
// replay that draws it (GraphicsContextCG::lendSwiftRendererForReplay()).
WEBCORE_EXPORT CGImageRef _Nullable CGRendererCopyImageBufferImageForDrawing(WebCore::ImageBuffer* _Nullable target, WebCore::ImageBuffer&, const WebCore::FloatRect& scaledSourceRect, WebCore::RasterDrawingOptions, CGRendererImageFacts&) CF_RETURNS_RETAINED;
// The image of a DrawFreeformGradient, which FreeformGradientRenderer renders for the context's device transform and color
// space at the destination's size in pixels, which the facts give, and the options GraphicsContext draws it with: null where
// nothing is drawn.
WEBCORE_EXPORT CGImageRef _Nullable CGRendererCopyFreeformGradientImage(const WebCore::FreeformGradient&, CGAffineTransform deviceTransform, const CGRendererDestinationColorSpace&, CGSize destinationSize, CGRendererImageFacts&, CGRendererImageOptions&) CF_RETURNS_RETAINED;
// The image of a DrawMeshGradient, which MeshGradientRenderer renders for the context's device transform and color space at
// the destination's size in pixels, which the facts give, and the options GraphicsContext draws it with: null where nothing is
// drawn.
WEBCORE_EXPORT CGImageRef _Nullable CGRendererCopyMeshGradientImage(const WebCore::MeshGradient&, CGAffineTransform deviceTransform, const CGRendererDestinationColorSpace&, CGSize destinationSize, CGRendererImageFacts&, CGRendererImageOptions&) CF_RETURNS_RETAINED;
#if ENABLE(VIDEO) && USE(AVFOUNDATION)
// The image of a video frame of the pixel buffer, as VideoFrame::copyNativeImage() makes it: null for a frame it can't make
// one of. The frame's RetainPtr<CVPixelBufferRef> and its Ref are built here, in C++.
WEBCORE_EXPORT RefPtr<WebCore::NativeImage> CGRendererVideoFrameNativeImage(CVPixelBufferRef _Nonnull, const MediaTime& presentationTime, bool isMirrored, WebCore::VideoFrameRotation, const WebCore::PlatformVideoColorSpace&, bool ignoresAlpha);
#endif

// A Color as the renderer takes it, as GraphicsContextCG converts its state's (didUpdateStateForSwiftRenderer()): an sRGBA8
// color packed, any other as plain values with its CGColor, which CGRendererCopyColor() returns.
struct CGRendererColorValue {
    CGRendererColorData data;
    uint32_t packedColor;
    bool isPacked;
    bool isVisible;
};
// The value of a color without its CGColor, as RemoteCGRenderer's messages carry one: the renderer makes the CGColor itself
// (CGRendererCopyCGColorForData()), and CGRendererColorFromValue() gives back the same Color.
WEBCORE_EXPORT CGRendererColorValue CGRendererColorValueOf(WebCore::Color);

// The color space a context draws colors in (GraphicsContextCG::colorSpace()), which the renderer works out from its
// context (CGRendererContextColorSpace()) for the CGColors of colors that aren't sRGBA8; empty until it does.
class SWIFT_SELF_CONTAINED CGRendererDestinationColorSpace {
public:
    CGRendererDestinationColorSpace() = default;
    explicit CGRendererDestinationColorSpace(WebCore::ColorSpace colorSpace)
        : m_colorSpace(WTF::move(colorSpace))
    {
    }

    bool isEmpty() const { return !m_colorSpace; }
    const std::optional<WebCore::ColorSpace>& colorSpace() const __attribute__((availability(swift, unavailable))) { return m_colorSpace; }

private:
    std::optional<WebCore::ColorSpace> m_colorSpace;
};

// GraphicsContextCG::colorSpace() of a context: the color space it draws in, or sRGB where it has none. CG's SPI gives an
// IOSurface context's.
WebCore::ColorSpace CGRendererContextColorSpace(CGContextRef _Nullable platformContext);

// cachedCGColorInDestinationStandardRange() of a color's data, in sRGB without a color space, and cachedCGColor() of it.
#if ENABLE(APPLE_PAY)
// PKDrawApplePayButtonWithCornerRadius() of a valid ApplePayButtonType and ApplePayButtonStyle.
// FIXME: Move this call to Swift when PassKitSoftLink.h declares PassKit's functions in a module.
void CGRendererDrawPassKitApplePayButton(CGContextRef _Nonnull flippedContext, CGRect, CGFloat largestCornerRadius, uint8_t buttonType, uint8_t buttonStyle, CFStringRef _Nullable locale);
#endif

WEBCORE_EXPORT CGColorRef _Nullable CGRendererCopyCGColorForData(const CGRendererColorData&, const CGRendererDestinationColorSpace&) CF_RETURNS_RETAINED;
// cachedCGColorInDestinationStandardRange() of a color, in sRGB without a color space.
CGColorRef _Nullable CGRendererCopyCGColorForColor(const WebCore::Color&, const CGRendererDestinationColorSpace&) CF_RETURNS_RETAINED;
WEBCORE_EXPORT CGColorRef _Nullable CGRendererCopyCachedCGColorForData(const CGRendererColorData&) CF_RETURNS_RETAINED;
// A drop shadow's values, as RemoteCGRenderer's messages carry them with its color's data (colorData()), and the same
// shadow back.
WEBCORE_EXPORT CGRendererShadowValues CGRendererShadowValuesOf(WebCore::GraphicsDropShadow);
WEBCORE_EXPORT WebCore::GraphicsDropShadow CGRendererDropShadowFromValues(const CGRendererShadowValues&, const CGRendererColorData&) __attribute__((availability(swift, unavailable)));
// GraphicsContextState's drop shadow and style, set here in C++ (a std::optional and a Variant), as
// CGRendererCore.takeStaleStateForCxx() sets them. The style kind is GraphicsContextState::styleKind()'s.
void CGRendererSetStateDropShadow(WebCore::GraphicsContextState&, bool hasDropShadow, const WebCore::GraphicsDropShadow&);
void CGRendererSetStateStyle(WebCore::GraphicsContextState&, WebCore::StyleKind, const WebCore::GraphicsDropShadow&, const WebCore::FloatSize& blurRadius);
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
void CGRendererSetStateColorMatrixStyle(WebCore::GraphicsContextState&, const CGRendererColorMatrix&);
#endif

// The Color of a value of the renderer's, as GraphicsContextCG takes the renderer's state (takeStaleStateForCxx()),
// and as the renderer gives ShadowBlur a drop shadow's color.
WEBCORE_EXPORT WebCore::Color CGRendererColorFromValue(CGRendererColorValue);

// Testing only: a message of RemoteCGRenderer's and its arguments (GraphicsContextCG::applyReceiverMessageForTesting()).
struct CGRendererReceiverTestMessage {
    uint8_t message; // GraphicsContextCG::ReceiverMessageForTesting.
    float values[6]; // A rect is x, y, width, height; a transform a, b, c, d, tx, ty; a line x1, y1, x2, y2.
    uint32_t integers[2]; // A packed colour, an enum's raw value, a Boolean.
    CGRendererPathSegment segment; // A single-segment path's; an image draw's destination and source or tile rects, then a
                                   // pattern's transform a and d.
    CGRendererImageFacts imageFacts; // An image draw's.
    CGRendererImageOptions imageOptions;
};

// The options GradientRendererCG makes a CGGradient with, for how its colors interpolate, in GradientCG.swift.
CFDictionaryRef _Nullable CGRendererCopyGradientOptions(WebCore::AlphaPremultiplication) CF_RETURNS_RETAINED;

// The sampled stops of a gradient, as GradientRendererCG::createGradientBySampling() read them: four components, in extended
// sRGB, at each location.
class CGRendererSampledGradientStops {
public:
    CGRendererSampledGradientStops(Vector<float>&& locations, Vector<float>&& colorComponents)
        : m_locations(WTF::move(locations))
        , m_colorComponents(WTF::move(colorComponents))
    {
    }

    std::span<const float> locations() const LIFETIME_BOUND { return m_locations.span(); }
    std::span<const float> colorComponents() const LIFETIME_BOUND { return m_colorComponents.span(); }

private:
    Vector<float> m_locations;
    Vector<float> m_colorComponents;
};

// The colors and the locations of a gradient that Swift gathers: Swift cannot pass an array as a std::span without `unsafe`.
class CGRendererGradientComponents {
public:
    void appendComponent(double component) { m_components.append(component); }
    void appendLocation(double location) { m_locations.append(location); }

    std::span<const double> components() const LIFETIME_BOUND { return m_components.span(); }
    std::span<const double> locations() const LIFETIME_BOUND { return m_locations.span(); }

private:
    Vector<double> m_components;
    Vector<double> m_locations;
};

// A CGGradient of the colors, four components each, at the locations in the color space: null where CG makes none.
CGGradientRef _Nullable CGRendererCopyGradientOfComponents(CGColorSpaceRef _Nullable, const CGRendererGradientComponents&, WebCore::AlphaPremultiplication) CF_RETURNS_RETAINED;

// WebCore's process-wide CGColor for an sRGBA8 color (cachedCGColor()).
CGColorRef _Nonnull CGRendererCopyCachedColor(uint32_t packedColor) CF_RETURNS_RETAINED;

// The image of an ImageBuffer ShadowBlur drew a shadow into, as GraphicsContext::drawImageBuffer() and
// ShadowBlur clips to it, and the image's headroom.
CGImageRef _Nullable CGRendererCopyImageBufferImage(WebCore::ImageBuffer&, float& headroom) CF_RETURNS_RETAINED;

// Rects lent to CGRenderer.swift for one call.
class SWIFT_VIEW SWIFT_NONSENDABLE SWIFT_SAFE CGRendererRects {
public:
    CGRendererRects() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT
    explicit CGRendererRects(std::span<const CGRect> rects LIFETIME_BOUND)
        : m_rects(rects)
    {
    }

    size_t size() const { return m_rects.size(); }
    CGRect at(size_t index) const
    {
        RELEASE_ASSERT(index < m_rects.size());
        return m_rects[index];
    }

private:
    std::span<const CGRect> m_rects;
};


// PathCG's leaves, which add a segment to a CGPath and to a CGContext's path. CGRendererPath.swift implements them.
CF_ASSUME_NONNULL_BEGIN

namespace WebCore {

void addToCGPath(CGMutablePathRef, PathCloseSubpath);
void addToCGContextPath(CGContextRef, PathCloseSubpath);
void addToCGPath(CGMutablePathRef, PathMoveTo);
void addToCGContextPath(CGContextRef, PathMoveTo);
void addToCGPath(CGMutablePathRef, PathLineTo);
void addToCGContextPath(CGContextRef, PathLineTo);
void addToCGPath(CGMutablePathRef, PathQuadCurveTo);
void addToCGContextPath(CGContextRef, PathQuadCurveTo);
void addToCGPath(CGMutablePathRef, PathBezierCurveTo);
void addToCGContextPath(CGContextRef, PathBezierCurveTo);
void addToCGPath(CGMutablePathRef, PathArcTo);
void addToCGContextPath(CGContextRef, PathArcTo);
void addToCGPath(CGMutablePathRef, PathArc);
void addToCGContextPath(CGContextRef, PathArc);
void addToCGPath(CGMutablePathRef, PathClosedArc);
void addToCGContextPath(CGContextRef, PathClosedArc);
void addToCGPath(CGMutablePathRef, PathEllipse);
void addToCGContextPath(CGContextRef, PathEllipse);
void addToCGPath(CGMutablePathRef, PathEllipseInRect);
void addToCGContextPath(CGContextRef, PathEllipseInRect);
void addToCGPath(CGMutablePathRef, PathRect);
void addToCGContextPath(CGContextRef, PathRect);
void addToCGPath(CGMutablePathRef, PathRoundedRect);
void addToCGContextPath(CGContextRef, PathRoundedRect);
void addToCGPath(CGMutablePathRef, PathContinuousRoundedRect);
void addToCGContextPath(CGContextRef, PathContinuousRoundedRect);
void addToCGPath(CGMutablePathRef, PathDataLine);
void addToCGContextPath(CGContextRef, PathDataLine);
void addToCGPath(CGMutablePathRef, PathDataQuadCurve);
void addToCGContextPath(CGContextRef, PathDataQuadCurve);
void addToCGPath(CGMutablePathRef, PathDataBezierCurve);
void addToCGContextPath(CGContextRef, PathDataBezierCurve);
void addToCGPath(CGMutablePathRef, PathDataArc);
void addToCGContextPath(CGContextRef, PathDataArc);
void addToCGPath(CGMutablePathRef, PathSegment);
void addToCGContextPath(CGContextRef, PathSegment);

// FIXME: (rdar://155050719) Swift cannot read the alternative a WTF::Variant holds.
template<typename Alternative> inline Alternative alternativeOfPathSegment(const PathSegment& segment)
{
    return std::get<Alternative>(segment.data());
}

inline size_t alternativeIndexOfPathSegment(const PathSegment& segment)
{
    return segment.data().index();
}

// The zero rect for a null CGRect, otherwise the rect: PathCG's bounding rects.
FloatRect zeroRectIfNull(CGRect);

} // namespace WebCore

CF_ASSUME_NONNULL_END
