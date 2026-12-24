/*
 * Copyright (C) 2010 Apple Inc. All rights reserved.
 * Copyright (C) 2010 Google Inc. All rights reserved.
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

#if ENABLE(WEBGL)

#include "GraphicsContextGLImageExtractor.h"
#include "Logging.h"
#include "NativeImage.h"

#include <Accelerate/Accelerate.h>

#include <wtf/RetainPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/cf/VectorCF.h>

namespace WebCore {

GraphicsContextGLImageExtractor::~GraphicsContextGLImageExtractor() = default;

bool GraphicsContextGLImageExtractor::extractImage(OptionalAlphaPremultiplication sourceAlphaPremultiplication, bool premultiplyAlpha)
{
    auto image = extractCGImage(m_image->platformImage().get(), sourceAlphaPremultiplication, premultiplyAlpha);
    if (!image.succeeded || !image.pixelData)
        return false;
    m_imageWidth = image.width;
    m_imageHeight = image.height;
    m_imageSourceFormat = image.sourceFormat;
    m_alphaOp = image.alphaOp;
    m_imageSourceUnpackAlignment = image.sourceUnpackAlignment;
    m_pixelData = WTF::move(image.pixelData);
    m_imagePixelData = span(m_pixelData.get());
    return !image.needsOpaqueAlpha || !m_destinationUsesAlpha || makeAlphaChannelOpaque(image.bytesPerRow);
}

bool GraphicsContextGLImageExtractor::makeAlphaChannelOpaque(size_t bytesPerRow)
{
    ASSERT(m_destinationUsesAlpha);

    constexpr uint8_t firstByteMask = 0x8;
    constexpr uint8_t lastByteMask = 0x1;

    // vImage does not check the size of the buffers, so it must be checked here.
    size_t usefulBytesPerRow = 4 * static_cast<size_t>(m_imageWidth);
    if (m_imagePixelData.size() < (bytesPerRow * (m_imageHeight - 1) + usefulBytesPerRow)) {
        ASSERT_NOT_REACHED();
        RELEASE_LOG_ERROR(WebGL, "Image Pixel Data is too small");
        return false;
    }

    uint8_t alphaMask = lastByteMask;
    switch (m_imageSourceFormat) {
    case DataFormat::BGRA8:
    case DataFormat::RGBA8:
        alphaMask = lastByteMask;
        break;
    case DataFormat::ARGB8:
    case DataFormat::ABGR8:
        alphaMask = firstByteMask;
        break;
    default:
        ASSERT_NOT_REACHED();
        RELEASE_LOG_ERROR(WebGL, "Source image bad format");
        return false;
    }

    // The pixel data belongs to the image or to the conversion of a 16-bit image, so this copies it and sets the alpha channel to opaque.
    auto opaquePixels = MallocSpan<uint8_t>::malloc(m_imagePixelData.size());
    vImage_Buffer source { const_cast<uint8_t*>(m_imagePixelData.data()), m_imageHeight, m_imageWidth, bytesPerRow };
    vImage_Buffer destination { opaquePixels.mutableSpan().data(), m_imageHeight, m_imageWidth, bytesPerRow };
    if (vImageOverwriteChannelsWithScalar_ARGB8888(255, &source, &destination, alphaMask, kvImageDoNotTile) != kvImageNoError)
        return false;

    m_formalizedRGBA8Data = WTF::move(opaquePixels);
    m_imagePixelData = m_formalizedRGBA8Data.span();
    return true;
}

} // namespace WebCore

#endif // ENABLE(WEBGL)
