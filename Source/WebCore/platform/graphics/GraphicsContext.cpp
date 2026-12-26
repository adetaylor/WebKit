/*
 * Copyright (C) 2003-2026 Apple Inc. All rights reserved.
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

#include "config.h"
#include "GraphicsContext.h"

#include "DisplayList.h"
#include "Filter.h"
#include "FloatRoundedRect.h"
#include "FreeformGradientRendererCPU.h"
#include "Gradient.h"
#include "GraphicsContextSwiftBridge.h"
#include "ImageBuffer.h"
#include "ImageOrientation.h"
#include "IntRect.h"
#include "LayoutRoundedRect.h"
#include "MeshGradientRendererCPU.h"
#include "SourceImage.h"
#include "SystemImage.h"
#include "TextRun.h"
#include "VideoFrame.h"
#include "WebCore-Swift.h"
#include <unicode/ubidi.h>
#include <wtf/MathExtras.h>
#include <wtf/Scope.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/TextStream.h>

#if USE(CG)
#include "CGRendererSwiftBridge.h"
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(GraphicsContext);

GraphicsContext::GraphicsContext(IsDeferred isDeferred, const GraphicsContextState::ChangeFlags& changeFlags, InterpolationQuality imageInterpolationQuality)
    : m_state(changeFlags, imageInterpolationQuality)
    , m_isDeferred(isDeferred)
{
}

GraphicsContext::GraphicsContext(IsDeferred isDeferred, const GraphicsContextState& state)
    : m_state(state)
    , m_isDeferred(isDeferred)
{
}

GraphicsContext::~GraphicsContext()
{
    ASSERT(m_stack.isEmpty());
    ASSERT(!m_transparencyLayerCount);
}

void GraphicsContext::save(GraphicsContextState::Purpose purpose)
{
    ASSERT(purpose == GraphicsContextState::Purpose::SaveRestore || purpose == GraphicsContextState::Purpose::TransparencyLayer || purpose == GraphicsContextState::Purpose::Transform);
    m_stack.append(m_state);
    // For the contexts that do not keep the CTM in m_state.
    if (purpose == GraphicsContextState::Purpose::Transform)
        m_stack.last().setCTM(getCTM());
    m_state.repurpose(purpose);
}

bool GraphicsContext::restore(GraphicsContextState::Purpose purpose)
{
    if (!canRestore(purpose)) {
        LOG_ERROR("ERROR bool GraphicsContext::restore() no matching save()");
        return false;
    }

    if (purpose == GraphicsContextState::Purpose::Transform)
        m_state.restoreTransform(m_stack.takeLast());
    else
        m_state = m_stack.takeLast();

    // Make sure we deallocate the state stack buffer when it goes empty.
    // Canvas elements will immediately save() again, but that goes into inline capacity.
    if (m_stack.isEmpty())
        m_stack.clear();
    return true;
}

void GraphicsContext::saveTransform()
{
    GraphicsContext::save(GraphicsContextState::Purpose::Transform);
}

bool GraphicsContext::restoreTransform()
{
    if (!canRestore(GraphicsContextState::Purpose::Transform)) {
        LOG_ERROR("ERROR bool GraphicsContext::restoreTransform() no matching saveTransform()");
        return false;
    }
    GraphicsContext::restore(GraphicsContextState::Purpose::Transform);
    // Apply the restored CTM to the contexts that do not keep the CTM in m_state.
    setCTM(m_state.ctm());
    return true;
}

void GraphicsContext::unwindStateStack(unsigned count)
{
    ASSERT(count <= stackSize());
    while (count-- > 0) {
        switch (m_state.purpose()) {
        case GraphicsContextState::Purpose::SaveRestore:
            restore();
            break;
        case GraphicsContextState::Purpose::TransparencyLayer:
            endTransparencyLayer();
            break;
        case GraphicsContextState::Purpose::Transform:
            restoreTransform();
            break;
        default:
            ASSERT_NOT_REACHED();
        }
    }
}

void GraphicsContext::unwindStateStack()
{
    unwindStateStack(stackSize());
}

FloatSize GraphicsContext::platformShadowOffset(const FloatSize& shadowOffset) const
{
    return shadowOffsetForPlatform(shadowsIgnoreTransforms(), shadowOffset);
}

void GraphicsContext::mergeLastChanges(const GraphicsContextState& state)
{
    ensureStateIsCurrent();
    m_state.mergeLastChanges(state);
    didUpdateState(m_state);
}

void GraphicsContext::mergeAllChanges(const GraphicsContextState& state)
{
    ensureStateIsCurrent();
    m_state.mergeAllChanges(state);
    didUpdateState(m_state);
}

void GraphicsContext::drawRaisedEllipse(const FloatRect& rect, const Color& ellipseColor, const Color& shadowColor)
{
    drawRaisedEllipseWithColors(GraphicsContextView { *this }, rect, ellipseColor, shadowColor);
}

void GraphicsContext::beginTransparencyLayer(float)
{
    ++m_transparencyLayerCount;
}

void GraphicsContext::beginTransparencyLayer(CompositeOperator, BlendMode)
{
    ++m_transparencyLayerCount;
}

void GraphicsContext::endTransparencyLayer()
{
    ASSERT(m_transparencyLayerCount > 0);
    --m_transparencyLayerCount;
}

FloatSize GraphicsContext::drawText(const FontCascade& font, const TextRun& run, const FloatPoint& point, unsigned from, std::optional<unsigned> to)
{
    // Display list recording for text content is done at glyphs level. See GraphicsContext::drawGlyphs.
    return font.drawText(*this, run, point, from, to);
}

void GraphicsContext::drawGlyphs(const Font& font, std::span<const GlyphBufferGlyph> glyphs, std::span<const GlyphBufferAdvance> advances, const FloatPoint& point, FontSmoothingMode fontSmoothingMode)
{
    drawGlyphsImmediate(font, glyphs, advances, point, fontSmoothingMode);
}

void GraphicsContext::drawGlyphsImmediate(const FontBase& font, std::span<const GlyphBufferGlyph> glyphs, std::span<const GlyphBufferAdvance> advances, const FloatPoint& point, FontSmoothingMode fontSmoothingMode)
{
    // Called by implementations that transform drawGlyphs into drawGlyphsImmediate, drawImageBuffer, etc calls.
    FontCascade::drawGlyphs(*this, font, glyphs, advances, point, fontSmoothingMode);
}

void GraphicsContext::drawEmphasisMarks(const FontCascade& font, const TextRun& run, const AtomString& mark, const FloatPoint& point, unsigned from, std::optional<unsigned> to)
{
    font.drawEmphasisMarks(*this, run, mark, point, from, to);
}

// Splits the run at its bidi level boundaries and returns the pieces in visual (left to right) order, each in its resolved direction.
Vector<TextRun> GraphicsContext::visuallyOrderedSubruns(const TextRun& run)
{
    if (!run.length())
        return { };

    // An override forces every character into the run's direction, and Latin-1 text has no right-to-left
    // characters (nor the bidi control characters), so neither case has anything to reorder.
    if (run.directionalOverride() || (run.is8Bit() && run.ltr()))
        return { run };

    UBiDi* ubidi = ubidi_open();
    auto closeUBiDiOnExit = makeScopeExit([&] {
        ubidi_close(ubidi);
    });

    auto characters = run.text().upconvertedCharacters();
    UErrorCode error = U_ZERO_ERROR;
    ubidi_setPara(ubidi, characters, run.length(), run.ltr() ? UBIDI_LTR : UBIDI_RTL, nullptr, &error);
    if (U_FAILURE(error)) {
        ASSERT_NOT_REACHED();
        return { };
    }

    auto runCount = ubidi_countRuns(ubidi, &error);
    if (U_FAILURE(error)) {
        ASSERT_NOT_REACHED();
        return { };
    }

    Vector<TextRun> subruns(ReserveCapacityTag { }, runCount);
    for (int32_t visualIndex = 0; visualIndex < runCount; ++visualIndex) {
        int32_t start = 0;
        int32_t length = 0;
        auto direction = ubidi_getVisualRun(ubidi, visualIndex, &start, &length);

        auto subrun = run.subRun(start, length);
        subrun.setDirection(direction == UBIDI_RTL ? TextDirection::RTL : TextDirection::LTR);
        subruns.append(WTF::move(subrun));
    }
    return subruns;
}

void GraphicsContext::drawBidiText(const FontCascade& font, const TextRun& run, const FloatPoint& point, FontCascade::CustomFontNotReadyAction customFontNotReadyAction)
{
    auto currentPoint = point;
    for (auto& subrun : visuallyOrderedSubruns(run)) {
        auto advance = font.drawText(*this, subrun, currentPoint, 0, std::nullopt, customFontNotReadyAction);
        currentPoint.move(advance);
    }
}

IntSize GraphicsContext::compatibleImageBufferSize(const FloatSize& size) const
{
    // Enlarge the buffer size if the context's transform is scaling it so we need a higher
    // resolution than one pixel per unit.
    return expandedIntSize(size * scaleFactor());
}

RenderingMode GraphicsContext::renderingModeForCompatibleBuffer() const
{
    return compatibleBufferRenderingMode(renderingMode());
}

RefPtr<ImageBuffer> GraphicsContext::createImageBuffer(const FloatSize& size, float resolutionScale, const ColorSpace& colorSpace, std::optional<RenderingMode> renderingMode, std::optional<RenderingMethod>, ImageBufferFormat pixelFormat) const
{
    return ImageBuffer::create(size, renderingMode.value_or(this->renderingModeForCompatibleBuffer()), RenderingPurpose::Unspecified, resolutionScale, colorSpace, pixelFormat);
}

RefPtr<ImageBuffer> GraphicsContext::createImageBuffer(const FloatSize& size, const ColorSpace& colorSpace, PixelFormat pixelFormat) const
{
    return createImageBuffer(size, 1, colorSpace, std::nullopt, std::nullopt, { pixelFormat });
}

static RefPtr<ImageBuffer> createImageBufferForLayout(const GraphicsContext& context, const ScaledImageBufferLayout& layout, const ColorSpace& colorSpace, std::optional<RenderingMode> renderingMode, std::optional<RenderingMethod> renderingMethod)
{
    if (layout.isEmpty)
        return nullptr;

    auto imageBuffer = context.createImageBuffer(layout.bufferSize, 1, colorSpace, renderingMode, renderingMethod);
    if (!imageBuffer)
        return nullptr;

    applyScaledImageBufferLayout(*imageBuffer, layout);
    return imageBuffer;
}

RefPtr<ImageBuffer> GraphicsContext::createScaledImageBuffer(const FloatSize& size, const FloatSize& scale, const ColorSpace& colorSpace, std::optional<RenderingMode> renderingMode, std::optional<RenderingMethod> renderingMethod) const
{
    return createImageBufferForLayout(*this, scaledImageBufferLayout(size, scale), colorSpace, renderingMode, renderingMethod);
}

RefPtr<ImageBuffer> GraphicsContext::createScaledImageBuffer(const FloatRect& rect, const FloatSize& scale, const ColorSpace& colorSpace, std::optional<RenderingMode> renderingMode, std::optional<RenderingMethod> renderingMethod) const
{
    return createImageBufferForLayout(*this, scaledImageBufferLayout(rect, scale), colorSpace, renderingMode, renderingMethod);
}

RefPtr<ImageBuffer> GraphicsContext::createAlignedImageBuffer(const FloatSize& size, const ColorSpace& colorSpace, std::optional<RenderingMethod> renderingMethod) const
{
    return createScaledImageBuffer(size, scaleFactor(), colorSpace, renderingModeForCompatibleBuffer(), renderingMethod);
}

RefPtr<ImageBuffer> GraphicsContext::createAlignedImageBuffer(const FloatRect& rect, const ColorSpace& colorSpace, std::optional<RenderingMethod> renderingMethod) const
{
    return createScaledImageBuffer(rect, scaleFactor(), colorSpace, renderingModeForCompatibleBuffer(), renderingMethod);
}

void GraphicsContext::drawNativeImage(const NativeImage& image, FloatPoint destination, RasterDrawingOptions options)
{
    drawNativeImageAtPoint(GraphicsContextView { *this }, image, destination, options);
}

void GraphicsContext::drawNativeImage(const NativeImage& image, const FloatRect& destination, RasterDrawingOptions options)
{
    drawNativeImageInRect(GraphicsContextView { *this }, image, destination, options);
}

void GraphicsContext::drawSystemImage(SystemImage& systemImage, const FloatRect& destinationRect)
{
    systemImage.draw(*this, destinationRect);
}

RefPtr<NativeImage> GraphicsContext::nativeImageForDrawing(ImageBuffer& imageBuffer)
{
    return nativeImageOfImageBuffer(imageBuffer, m_isDeferred == IsDeferred::Yes || &imageBuffer.context() == this);
}

void GraphicsContext::drawImageBuffer(ImageBuffer& image, const FloatPoint& destination, RasterDrawingOptions imageDrawingOptions)
{
    drawImageBufferAtPoint(GraphicsContextView { *this }, image, destination, imageDrawingOptions);
}

void GraphicsContext::drawImageBuffer(ImageBuffer& image, const FloatRect& destination, RasterDrawingOptions imageDrawingOptions)
{
    drawImageBufferInRect(GraphicsContextView { *this }, image, destination, imageDrawingOptions);
}

void GraphicsContext::drawImageBuffer(ImageBuffer& image, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions options)
{
    drawImageBufferWithSource(GraphicsContextView { *this }, image, destination, source, options, m_isDeferred == IsDeferred::Yes || &image.context() == this);
}

// These stay C++: they sink the image buffer into a native image, which Swift cannot do safely, since it could keep using
// the buffer (ImageBuffer::sinkIntoNativeImage() is SWIFT_UNSAFE).
void GraphicsContext::drawConsumingImageBuffer(RefPtr<ImageBuffer> image, const FloatPoint& destination, RasterDrawingOptions imageDrawingOptions)
{
    if (!image)
        return;
    auto imageLogicalSize = image->logicalSize();
    drawConsumingImageBuffer(WTF::move(image), FloatRect(destination, imageLogicalSize), FloatRect({ }, imageLogicalSize), imageDrawingOptions);
}

void GraphicsContext::drawConsumingImageBuffer(RefPtr<ImageBuffer> image, const FloatRect& destination, RasterDrawingOptions imageDrawingOptions)
{
    if (!image)
        return;
    auto imageLogicalSize = image->logicalSize();
    drawConsumingImageBuffer(WTF::move(image), destination, FloatRect({ }, imageLogicalSize), imageDrawingOptions);
}

void GraphicsContext::drawConsumingImageBuffer(RefPtr<ImageBuffer> image, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions options)
{
    if (!image)
        return;
    ASSERT(this != &image->context());
    FloatRect scaledSource = source;
    scaledSource.scale(image->resolutionScale());
    if (auto nativeImage = ImageBuffer::sinkIntoNativeImage(WTF::move(image)))
        drawNativeImage(*nativeImage, destination, scaledSource, options);
}

void GraphicsContext::drawFilteredImageBuffer(ImageBuffer* sourceImage, const FloatRect& sourceImageRect, Filter& filter, FilterResults& results)
{
    auto result = filter.apply(sourceImage, sourceImageRect, results, FilterResultBuffer::Rendered);
    if (!result)
        return;

    scale({ 1 / filter.filterScale().width(), 1 / filter.filterScale().height() });
    drawImageBuffer(result->imageBuffer, result->absoluteImageRect);
    scale(filter.filterScale());
}

void GraphicsContext::drawPattern(const SourceImage& image, const FloatRect& destRect, const FloatRect& tileRect, const AffineTransform& patternTransform, const FloatPoint& phase, const FloatSize& spacing, RasterDrawingOptions options)
{
    drawPatternOfSourceImage(GraphicsContextView { *this }, image, destRect, tileRect, patternTransform, phase, spacing, options);
}

void GraphicsContext::drawPattern(ImageBuffer& image, const FloatRect& destRect, const FloatRect& source, const AffineTransform& patternTransform, const FloatPoint& phase, const FloatSize& spacing, RasterDrawingOptions options)
{
    drawPatternOfImageBuffer(GraphicsContextView { *this }, image, destRect, source, patternTransform, phase, spacing, options, m_isDeferred == IsDeferred::Yes || &image.context() == this);
}

void GraphicsContext::drawControlPart(ControlPart& part, const FloatRoundedRect& borderRect, float deviceScaleFactor, const ControlStyle& style)
{
    part.draw(*this, borderRect, deviceScaleFactor, style);
}

void GraphicsContext::drawFreeformGradient(FreeformGradient& gradient, const FloatRect& destination)
{
    FreeformGradientRendererCPU { }.draw(*this, gradient, destination);
}

void GraphicsContext::drawMeshGradient(MeshGradient& gradient, const FloatRect& destination)
{
    MeshGradientRendererCPU { }.draw(*this, gradient, destination);
}

#if ENABLE(VIDEO)
void GraphicsContext::drawVideoFrame(const VideoFrame& frame, const FloatRect& destination, ShouldDiscardAlpha shouldDiscardAlpha, RasterDrawingOptions options)
{
    drawVideoFrameOfView(GraphicsContextView { *this }, frame, destination, shouldDiscardAlpha == ShouldDiscardAlpha::Yes, options);
}
#endif

void GraphicsContext::clipRoundedRect(const FloatRoundedRect& rect)
{
    clipRoundedRectOfView(GraphicsContextView { *this }, rect);
}

void GraphicsContext::clipTransformedPath(const AffineTransform& pathTransform, const Path& path, WindRule windRule)
{
    clipTransformedPathOfView(GraphicsContextView { *this }, pathTransform, path, windRule);
}

void GraphicsContext::clipOutRoundedRect(const FloatRoundedRect& rect)
{
    clipOutRoundedRectOfView(GraphicsContextView { *this }, rect);
}

IntRect GraphicsContext::clipBounds() const
{
    ASSERT_NOT_REACHED();
    return IntRect();
}

void GraphicsContext::fillRect(const FloatRect& rect, const Gradient& gradient)
{
    gradient.fill(*this, rect);
}

void GraphicsContext::fillRect(const FloatRect& rect, const Color& color, CompositeOperator op, BlendMode blendMode)
{
    fillRectWithCompositeOperation(GraphicsContextView { *this }, rect, color, op, blendMode);
}

void GraphicsContext::fillRoundedRect(const FloatRoundedRect& rect, const Color& color, BlendMode blendMode)
{
    fillRoundedRectWithBlendMode(GraphicsContextView { *this }, rect, color, blendMode);
}

void GraphicsContext::fillRectWithRoundedHole(const FloatRect& rect, const FloatRoundedRect& roundedHoleRect, const Color& color)
{
    fillRectWithRoundedHoleOfView(GraphicsContextView { *this }, rect, roundedHoleRect, color);
}

FloatSize GraphicsContext::scaleFactor() const
{
    AffineTransform transform = getCTM(GraphicsContext::DefinitelyIncludeDeviceScale);
    return FloatSize(transform.xScale(), transform.yScale());
}

FloatSize GraphicsContext::scaleFactorForDrawing(const FloatRect& destRect, const FloatRect& srcRect) const
{
    if (srcRect.isEmpty())
        return scaleFactor();
    return scaleFactorForDrawingWithCTM(getCTM(GraphicsContext::DefinitelyIncludeDeviceScale), destRect, srcRect);
}

void GraphicsContext::drawPath(const Path& path)
{
    fillPath(path);
    strokePath(path);
}

void GraphicsContext::strokeArc(const PathArc& arc)
{
    strokePath(Path({ PathSegment { arc } }));
}

void GraphicsContext::strokeLine(const PathDataLine& line)
{
    auto path = Path({ PathSegment { PathDataLine { { line.start() }, { line.end() } } } });
    strokePath(path);
}

void GraphicsContext::fillEllipseAsPath(const FloatRect& ellipse)
{
    fillEllipseWithPath(GraphicsContextView { *this }, ellipse);
}

void GraphicsContext::strokeEllipseAsPath(const FloatRect& ellipse)
{
    strokeEllipseWithPath(GraphicsContextView { *this }, ellipse);
}

void GraphicsContext::drawLineForText(const FloatRect& rect, bool isPrinting, bool doubleUnderlines, StrokeStyle style)
{
    FloatSegment line[1] { { 0, rect.width() } };
    drawLinesForText(rect.location(), rect.height(), line, isPrinting, doubleUnderlines, style);
}

void GraphicsContext::drawDisplayList(const DisplayList::DisplayList& displayList)
{
    drawDisplayList(displayList, ControlFactory::singleton());
}

void GraphicsContext::drawDisplayList(const DisplayList::DisplayList& displayList, ControlFactory& controlFactory)
{
    AffineTransform baseTransform = getCTM();

    // FIXME: ControlFactory should be property of the context and not passed this way here.
    // Currently this mutates each ControlPart which is unsuitable for display lists.
    for (auto& item : displayList.items())
        applyItem(*this, baseTransform, controlFactory, item);
}

FloatRect GraphicsContext::computeUnderlineBoundsForText(const FloatRect& rect, bool printing)
{
    Color dummyColor;
    return computeLineBoundsAndAntialiasingModeForText(rect, printing, dummyColor);
}

float GraphicsContext::dashedLineCornerWidthForStrokeWidth(float strokeWidth) const
{
    float thickness = strokeThickness();
    return strokeStyle() == StrokeStyle::DottedStroke ? thickness : std::min(2.0f * thickness, std::max(thickness, strokeWidth / 3.0f));
}

float GraphicsContext::dashedLinePatternWidthForStrokeWidth(float strokeWidth) const
{
    float thickness = strokeThickness();
    return strokeStyle() == StrokeStyle::DottedStroke ? thickness : std::min(3.0f * thickness, std::max(thickness, strokeWidth / 3.0f));
}

float GraphicsContext::dashedLinePatternOffsetForPatternAndStrokeWidth(float patternWidth, float strokeWidth) const
{
    return dashedLinePatternOffset(patternWidth, strokeWidth);
}

Vector<FloatPoint> GraphicsContext::centerLineAndCutOffCorners(bool isVerticalLine, float cornerWidth, FloatPoint point1, FloatPoint point2) const
{
    return centerLineAndCutOffCornersOfLine(isVerticalLine, cornerWidth, point1, point2);
}

FloatRect GraphicsContext::computeLineBoundsAndAntialiasingModeForText(const FloatRect& rect, bool printing, Color& color)
{
    auto result = WebCore::computeLineBoundsAndAntialiasingModeForText(printing ? AffineTransform { } : getCTM(GraphicsContext::DefinitelyIncludeDeviceScale), rect, printing, color);
    color = result.color;
    return result.bounds;
}

RectsAndStrokeColor GraphicsContext::computeRectsAndStrokeColorForLinesForText(const FloatPoint& point, float thickness, std::span<const FloatSegment> lineSegments, bool isPrinting, bool doubleLines, StrokeStyle strokeStyle)
{
    // The color and the transform are read only where the lines need them: reading either changes the context's state.
    Color color = lineSegments.empty() ? Color { } : strokeColor();
    AffineTransform ctm = lineSegments.empty() || isPrinting ? AffineTransform { } : getCTM(GraphicsContext::DefinitelyIncludeDeviceScale);
    return WebCore::computeRectsAndStrokeColorForLinesForText(ctm, color, point, thickness, lineSegments, isPrinting, doubleLines, strokeStyle);
}

} // namespace WebCore

