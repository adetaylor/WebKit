/*
 * Copyright (C) 2026 Samuel Weinig <sam@webkit.org>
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "FreeformGradientRenderer.h"

#include "FreeformGradient.h"
#include "GraphicsContext.h"
#include "ImageBuffer.h"
#include "NativeImage.h"
#include "PixelBuffer.h"
#include "PixelBufferConversion.h"
#include "PixelBufferSwiftBridge.h"
#include <wtf/Borrow.h>

namespace WebCore {

IntSize FreeformGradientRenderer::pixelSize(const AffineTransform& deviceTransform, const FloatSize& destination, float& scale)
{
    scale = std::max(std::abs(deviceTransform.xScale()), std::abs(deviceTransform.yScale()));
    return expandedIntSize(destination.scaled(scale));
}

RefPtr<NativeImage> FreeformGradientRenderer::renderedImage(const FreeformGradient& gradient, const IntSize& pixelSize, float scale, const ColorSpace& contextColorSpace, NOESCAPE const Function<RefPtr<ImageBuffer>(const IntSize&, const ColorSpace&, PixelFormat)>& createImageBuffer)
{
    auto colorSpace = freeformGradientImageColorSpace(contextColorSpace);

    if (RefPtr image = gradient.renderedImage(pixelSize, scale, colorSpace))
        return image;

    auto format = freeformGradientRenderingFormat(colorSpace);
    auto bufferSize = PixelBuffer::computeBufferSize(format.pixelFormat, pixelSize);
    if (bufferSize.hasOverflowed())
        return nullptr;

    Vector<uint8_t> pixels;
    if (!pixels.tryGrow(bufferSize.value()))
        return nullptr;

    if (!render(gradient, { format, PixelBuffer::bytesPerPixel(format.pixelFormat) * pixelSize.width(), pixels.mutableSpan() }, pixelSize, scale))
        return nullptr;

    Borrow borrowedPixels = pixels;
    auto source = PixelBufferSourceView::create(format, pixelSize, borrowedPixels->span());
    if (!source)
        return nullptr;

    RefPtr imageBuffer = createImageBuffer(pixelSize, colorSpace, freeformGradientImageBufferPixelFormat(colorSpace));
    if (!imageBuffer)
        return nullptr;

    imageBuffer->putPixelBuffer(*source, { { }, pixelSize });

    RefPtr image = ImageBuffer::sinkIntoNativeImage(WTF::move(imageBuffer));
    if (!image)
        return nullptr;

    gradient.setRenderedImage(pixelSize, scale, *image);
    return image;
}

bool FreeformGradientRenderer::draw(GraphicsContext& context, const FreeformGradient& gradient, const FloatRect& destination)
{
    if (context.paintingDisabled())
        return true;

    float scale;
    auto size = pixelSize(context.getCTM(GraphicsContext::DefinitelyIncludeDeviceScale), destination.size(), scale);
    if (size.isEmpty())
        return true;

    RefPtr image = renderedImage(gradient, size, scale, context.colorSpace(), [&](const IntSize& imageSize, const ColorSpace& colorSpace, PixelFormat pixelFormat) {
        return context.createImageBuffer(imageSize, 1, colorSpace, RenderingMode::Unaccelerated, std::nullopt, { pixelFormat });
    });
    if (!image)
        return false;

    context.drawNativeImage(*image, destination, FloatRect { { }, size });
    return true;
}

} // namespace WebCore
