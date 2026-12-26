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
#include "ShareableGainMap.h"

#if PLATFORM(COCOA)

#include "CGRendererSwiftBridge.h"
#include "Logging.h"
#include <pal/spi/cg/ImageIOSPI.h>

#include "CoreVideoSoftLink.h"

namespace WebCore {

std::optional<ShareableGainMap> ShareableGainMap::create(const std::optional<GainMap>& gainMap)
{
    if (!gainMap || !gainMap->gainMapPixelBuffer)
        return std::nullopt;

    RetainPtr metadata = adoptCF(CGImageMetadataCreateXMPData(gainMap->metadata, nullptr));
    if (!metadata)
        return std::nullopt;

    RefPtr gainMapShareablePixelBuffer = ShareableCVPixelBuffer::create(gainMap->gainMapPixelBuffer);
    if (!gainMapShareablePixelBuffer)
        return std::nullopt;

    return ShareableGainMap { WTF::move(metadata), gainMapShareablePixelBuffer.releaseNonNull(), gainMap->colorSpace };
}

std::optional<ShareableGainMap> ShareableGainMap::create(RetainPtr<CFDataRef>&& metadata, Ref<ShareableCVPixelBuffer>&& gainMapShareablePixelBuffer, const std::optional<ColorSpace> colorSpace)
{
    if (!metadata)
        return std::nullopt;

    return ShareableGainMap { WTF::move(metadata), WTF::move(gainMapShareablePixelBuffer), colorSpace };
}

ShareableGainMap::ShareableGainMap(RetainPtr<CFDataRef>&& metadata, Ref<ShareableCVPixelBuffer>&& gainMapShareablePixelBuffer, const std::optional<ColorSpace> colorSpace)
    : m_metadata(WTF::move(metadata))
    , m_gainMapShareablePixelBuffer(WTF::move(gainMapShareablePixelBuffer))
    , m_colorSpace(colorSpace)
{
}

PlatformImagePtr ShareableGainMap::applyGainMapToBaseImage(PlatformImagePtr basePlatformImage) const
{
    // The creations are the Swift's inputs; it returns null, logging, if the image or the base's buffer is null.
    // The gain map's buffer is made only once the base's exists, as it was.
    RetainPtr baseImagePixelBuffer = basePlatformImage ? createMetalCompatibleCVPixelBufferFromImage(basePlatformImage) : nullptr;
    RetainPtr gainMapPixelBuffer = baseImagePixelBuffer ? protect(m_gainMapShareablePixelBuffer)->createMetalCompatibleCVPixelBuffer() : nullptr;
    return adoptCF(ShareableGainMapApply(basePlatformImage.get(), baseImagePixelBuffer.get(), gainMapPixelBuffer.get(), m_metadata.get(), m_colorSpace ? m_colorSpace->platformColorSpace() : nullptr));
}

} // namespace WebCore

// FIXME: Remove when Swift can call CGImageCreatePixelBufferAttributesForHDRTarget, whose CFDictionary out parameter it cannot take.
// For ShareableGainMap.swift.
CFDictionaryRef ShareableGainMapCreateHDRTargetAttributes(CFDictionaryRef attributes, CFDictionaryRef options)
{
    CFDictionaryRef result = nullptr;
    CGImageCreatePixelBufferAttributesForHDRTarget(kCGImageHDRTargetHDR, attributes, options, &result);
    return result;
}

// FIXME: Remove with the C++ createScratchCVPixelBuffer, which returns a RetainPtr that Swift cannot take.
CVPixelBufferRef ShareableGainMapCreateScratchPixelBuffer(uint32_t width, uint32_t height, uint32_t pixelFormat, CFDictionaryRef attributes, CGColorSpaceRef colorSpace, float headroom)
{
    return WebCore::createScratchCVPixelBuffer(width, height, pixelFormat, attributes, colorSpace, headroom).leakRef();
}

#if ENABLE(DUMP_GAIN_MAP_IMAGES)
// FIXME: Remove when the Swift side calls CVPixelBufferDumpToFile, which takes a WTF::String that is made here from a literal.
void ShareableGainMapDumpPixelBuffers(CVPixelBufferRef baseImage, CVPixelBufferRef gainMap, CVPixelBufferRef targetImage)
{
    WebCore::CVPixelBufferDumpToFile(baseImage, "*/base-image.cvpb"_s);
    WebCore::CVPixelBufferDumpToFile(gainMap, "*/gainmap-image.cvpb"_s);
    WebCore::CVPixelBufferDumpToFile(targetImage, "*/output-image.cvpb"_s);
}
#endif

#endif
