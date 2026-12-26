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

#include "config.h"
#include "GraphicsContextSwiftBridge.h"

#include "GraphicsContext.h"
#include "ImageBuffer.h"
#include "NativeImage.h"
#include "Path.h"
#include "Pattern.h"

namespace WebCore {

GraphicsContext& GraphicsContextView::forStateChange() const
{
    m_context.releaseAssertNotInSwiftRendererCall();
    return m_context;
}

void GraphicsContextView::save() const
{
    m_context.save();
}

void GraphicsContextView::restore() const
{
    m_context.restore();
}

void GraphicsContextView::translate(const FloatSize& size) const
{
    m_context.translate(size);
}

void GraphicsContextView::concatCTM(const AffineTransform& transform) const
{
    m_context.concatCTM(transform);
}

void GraphicsContextView::scale(const FloatSize& size) const
{
    m_context.scale(size);
}

void GraphicsContextView::clip(const FloatRect& rect) const
{
    m_context.clip(rect);
}

void GraphicsContextView::resetClip() const
{
    m_context.resetClip();
}

void GraphicsContextView::setAlpha(float alpha) const
{
    forStateChange().setAlpha(alpha);
}

void GraphicsContextView::setFillColor(const Color& color) const
{
    forStateChange().setFillColor(color);
}

void GraphicsContextView::setStrokeColor(const Color& color) const
{
    forStateChange().setStrokeColor(color);
}

void GraphicsContextView::setStrokeThickness(float thickness) const
{
    forStateChange().setStrokeThickness(thickness);
}

void GraphicsContextView::setFillRule(WindRule fillRule) const
{
    forStateChange().setFillRule(fillRule);
}

void GraphicsContextView::setFillPattern(ImageBuffer& imageBuffer, const AffineTransform& patternSpaceTransform) const
{
    forStateChange().setFillPattern(Pattern::create({ Ref { imageBuffer } }, { true, true, patternSpaceTransform }));
}

void GraphicsContextView::setCompositeOperation(CompositeOperator compositeOperator, BlendMode blendMode) const
{
    forStateChange().setCompositeOperation(compositeOperator, blendMode);
}

void GraphicsContextView::clearDropShadow() const
{
    forStateChange().clearDropShadow();
}

void GraphicsContextView::fillRect(const FloatRect& rect) const
{
    m_context.fillRect(rect);
}

void GraphicsContextView::fillRect(const FloatRect& rect, const Color& color) const
{
    m_context.fillRect(rect, color);
}

void GraphicsContextView::fillRect(const FloatRect& rect, const Color& color, CompositeOperator op, BlendMode blendMode) const
{
    m_context.fillRect(rect, color, op, blendMode);
}

void GraphicsContextView::fillPath(const Path& path) const
{
    m_context.fillPath(path);
}

void GraphicsContextView::clearRect(const FloatRect& rect) const
{
    m_context.clearRect(rect);
}

void GraphicsContextView::unwindStateStack() const
{
    m_context.unwindStateStack();
}

void GraphicsContextView::setImageInterpolationQuality(InterpolationQuality quality) const
{
    forStateChange().setImageInterpolationQuality(quality);
}

void GraphicsContextView::drawImageBuffer(ImageBuffer& imageBuffer, FloatPoint destination, RasterDrawingOptions options) const
{
    m_context.drawImageBuffer(imageBuffer, destination, options);
}

void GraphicsContextView::drawImageBuffer(ImageBuffer& imageBuffer, const FloatRect& destination, RasterDrawingOptions options) const
{
    m_context.drawImageBuffer(imageBuffer, destination, options);
}

void GraphicsContextView::drawImageBuffer(ImageBuffer& imageBuffer, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions options) const
{
    m_context.drawImageBuffer(imageBuffer, destination, source, options);
}

void GraphicsContextView::drawNativeImage(NativeImage& image, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions options) const
{
    m_context.drawNativeImage(image, destination, source, options);
}

void GraphicsContextView::drawPattern(NativeImage& image, const FloatRect& destination, const FloatRect& tile, const AffineTransform& patternTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions options) const
{
    m_context.drawPattern(image, destination, tile, patternTransform, phase, spacing, options);
}

void GraphicsContextView::drawPattern(ImageBuffer& image, const FloatRect& destination, const FloatRect& tile, const AffineTransform& patternTransform, FloatPoint phase, FloatSize spacing, RasterDrawingOptions options) const
{
    m_context.drawPattern(image, destination, tile, patternTransform, phase, spacing, options);
}

void GraphicsContextView::clipPath(const Path& path, WindRule windRule) const
{
    m_context.clipPath(path, windRule);
}

void GraphicsContextView::clipOut(const FloatRect& rect) const
{
    m_context.clipOut(rect);
}

void GraphicsContextView::clipOut(const Path& path) const
{
    m_context.clipOut(path);
}

void GraphicsContextView::clipToNativeImage(NativeImage& image, const FloatRect& rect) const
{
    m_context.clipToNativeImage(image, rect);
}

void GraphicsContextView::strokePath(const Path& path) const
{
    m_context.strokePath(path);
}

void GraphicsContextView::drawEllipse(const FloatRect& rect) const
{
    m_context.drawEllipse(rect);
}

void GraphicsContextView::fillRoundedRectImpl(const FloatRoundedRect& rect, const Color& color) const
{
    m_context.fillRoundedRectImpl(rect, color);
}

CompositeMode GraphicsContextView::compositeMode() const
{
    return m_context.compositeMode();
}

void GraphicsContextView::setCompositeMode(CompositeMode compositeMode) const
{
    forStateChange().setCompositeMode(compositeMode);
}

WindRule GraphicsContextView::fillRule() const
{
    return m_context.fillRule();
}

Color GraphicsContextView::fillColor() const
{
    return m_context.fillColor();
}

bool GraphicsContextView::shadowsIgnoreTransforms() const
{
    return m_context.shadowsIgnoreTransforms();
}

RefPtr<ImageBuffer> GraphicsContextView::createImageBuffer(const FloatSize& size, float resolutionScale, const ColorSpace& colorSpace, PixelFormat pixelFormat) const
{
    return m_context.createImageBuffer(size, resolutionScale, colorSpace, std::nullopt, std::nullopt, { pixelFormat });
}

GraphicsContextView LentGraphicsContext::view() const
{
    return GraphicsContextView { **this };
}

GraphicsContextView ImageBufferDrawing::context() const
{
    return GraphicsContextView { m_imageBuffer->context() };
}

} // namespace WebCore
