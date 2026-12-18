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

#import "config.h"
#import "PlanarImageConverterCV.h"

#import "FourCC.h"
#import "Logging.h"
#import <array>
#import <pal/spi/cf/CoreVideoSPI.h>
#import <wtf/StdLibExtras.h>
#import <wtf/Vector.h>
#import <wtf/cocoa/SpanCocoa.h>
#import <wtf/cocoa/TypeCastsCocoa.h>

#import "CoreVideoSoftLink.h"

namespace WebCore {

PixelBufferLock::PixelBufferLock(CVPixelBufferRef pixelBuffer, CVPixelBufferLockFlags flags)
    : m_pixelBuffer(pixelBuffer)
    , m_flags(flags)
    , m_isLocked(pixelBuffer && CVPixelBufferLockBaseAddress(pixelBuffer, flags) == kCVReturnSuccess)
{
}

PixelBufferLock::~PixelBufferLock()
{
    if (m_isLocked)
        CVPixelBufferUnlockBaseAddress(m_pixelBuffer.get(), m_flags);
}

namespace PlanarImageConverter {

static std::optional<DestinationPlane> pixelBufferPlane(CVPixelBufferRef pixelBuffer, size_t index, SampleFormat format, uint8_t channels)
{
    return makePlane(CVPixelBufferGetSpanOfPlane(pixelBuffer, index), 0, CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, index), CVPixelBufferGetWidthOfPlane(pixelBuffer, index), CVPixelBufferGetHeightOfPlane(pixelBuffer, index), format, channels);
}

// The pixel buffer is locked.
static std::optional<YUVPixelBufferPlanes<uint8_t>> planesOfLockedPixelBuffer(CVPixelBufferRef pixelBuffer)
{
    auto description = pixelFormatDescription(CVPixelBufferGetPixelFormatType(pixelBuffer));
    if (!description || CVPixelBufferGetPlaneCount(pixelBuffer) != (description->alpha ? 3u : 2u))
        return { };

    auto y = pixelBufferPlane(pixelBuffer, 0, description->color, 1);
    auto uv = pixelBufferPlane(pixelBuffer, 1, description->color, 2);
    if (!y || !uv || uv->width != chromaWidth(description->subsampling, y->width) || uv->height != chromaHeight(description->subsampling, y->height))
        return { };

    std::optional<DestinationPlane> alpha;
    if (description->alpha) {
        alpha = pixelBufferPlane(pixelBuffer, 2, *description->alpha, 1);
        if (!alpha || alpha->width != y->width || alpha->height != y->height)
            return { };
    }
    return YUVPixelBufferPlanes<uint8_t> { *description, *y, *uv, alpha };
}

WritableYUVPixelBufferPlanes::WritableYUVPixelBufferPlanes(CVPixelBufferRef pixelBuffer)
    : m_lock(pixelBuffer, 0)
{
    if (m_lock)
        m_planes = planesOfLockedPixelBuffer(pixelBuffer);
}

ReadOnlyYUVPixelBufferPlanes::ReadOnlyYUVPixelBufferPlanes(CVPixelBufferRef pixelBuffer)
    : m_lock(pixelBuffer, kCVPixelBufferLock_ReadOnly)
{
    if (!m_lock)
        return;
    auto planes = planesOfLockedPixelBuffer(pixelBuffer);
    if (!planes)
        return;
    std::optional<SourcePlane> alpha;
    if (planes->alpha)
        alpha = asSource(*planes->alpha);
    m_planes = YUVPixelBufferPlanes<const uint8_t> { planes->description, asSource(planes->y), asSource(planes->uv), alpha };
}

static RangeConversion rangeConversion(bool isSourceFullRange, bool isDestinationFullRange)
{
    if (isSourceFullRange == isDestinationFullRange)
        return RangeConversion::None;
    return isSourceFullRange ? RangeConversion::FullToVideo : RangeConversion::VideoToFull;
}

bool copyFrame(const SourceFrame& frame, CVPixelBufferRef destination)
{
    WritableYUVPixelBufferPlanes lockedPlanes { destination };
    if (!lockedPlanes)
        return false;
    Borrow planes = lockedPlanes;
    if (planes->description().subsampling != frame.subsampling || frame.alpha.has_value() != planes->alpha().has_value())
        return false;

    auto conversion = rangeConversion(frame.isFullRange, planes->description().isFullRange);
    if (!copyPlane(frame.y, planes->y(), conversion, Component::Luma) || !interleave(frame.u, frame.v, planes->uv(), conversion))
        return false;
    return !frame.alpha || copyPlane(*frame.alpha, *planes->alpha());
}

static bool isAtLeastAsSubsampled(ChromaSubsampling a, ChromaSubsampling b)
{
    return horizontalChromaFactor(a) >= horizontalChromaFactor(b) && verticalChromaFactor(a) >= verticalChromaFactor(b);
}

static bool copyChroma(const SourcePlane& uv, ChromaSubsampling sourceSubsampling, const DestinationFrame& frame, RangeConversion conversion)
{
    if (sourceSubsampling == frame.subsampling)
        return deinterleave(uv, frame.u, frame.v, conversion);

    size_t stride = uv.width * frame.u.format.sampleSize();
    Vector<uint8_t> uStorage(stride * uv.height);
    Vector<uint8_t> vStorage(stride * uv.height);
    Borrow borrowedUStorage = uStorage;
    Borrow borrowedVStorage = vStorage;
    auto u = makePlane(borrowedUStorage->mutableSpan(), 0, stride, uv.width, uv.height, frame.u.format);
    auto v = makePlane(borrowedVStorage->mutableSpan(), 0, stride, uv.width, uv.height, frame.u.format);
    return u && v && deinterleave(uv, *u, *v, conversion) && downsample(asSource(*u), frame.u) && downsample(asSource(*v), frame.v);
}

bool copyFrame(CVPixelBufferRef source, size_t left, size_t top, const DestinationFrame& frame, const std::optional<SourcePlane>& alpha)
{
    ReadOnlyYUVPixelBufferPlanes lockedPlanes { source };
    if (!lockedPlanes)
        return false;
    Borrow planes = lockedPlanes;

    auto sourceSubsampling = planes->description().subsampling;
    if (!isAtLeastAsSubsampled(frame.subsampling, sourceSubsampling) || left % horizontalChromaFactor(sourceSubsampling) || top % verticalChromaFactor(sourceSubsampling))
        return false;

    auto conversion = rangeConversion(planes->description().isFullRange, frame.isFullRange);
    auto y = subplane(planes->y(), left, top, frame.y.width, frame.y.height);
    auto uv = subplane(planes->uv(), left / horizontalChromaFactor(sourceSubsampling), top / verticalChromaFactor(sourceSubsampling), chromaWidth(sourceSubsampling, frame.y.width), chromaHeight(sourceSubsampling, frame.y.height));
    if (!y || !uv || !copyPlane(*y, frame.y, conversion, Component::Luma) || !copyChroma(*uv, sourceSubsampling, frame, conversion))
        return false;

    if (!frame.alpha)
        return true;
    auto alphaSource = alpha ? alpha : planes->alpha();
    if (!alphaSource || alphaSource->width != planes->y().width || alphaSource->height != planes->y().height)
        return false;
    auto alphaRect = subplane(*alphaSource, left, top, frame.alpha->width, frame.alpha->height);
    return alphaRect && copyPlane(*alphaRect, *frame.alpha);
}

bool copyFrame(const SourceBiPlanarFrame& frame, CVPixelBufferRef destination)
{
    WritableYUVPixelBufferPlanes lockedPlanes { destination };
    if (!lockedPlanes)
        return false;
    Borrow planes = lockedPlanes;
    if (planes->description().subsampling != frame.subsampling || planes->alpha())
        return false;

    auto conversion = rangeConversion(frame.isFullRange, planes->description().isFullRange);
    return copyPlane(frame.y, planes->y(), conversion, Component::Luma) && copyPlane(frame.uv, planes->uv(), conversion, Component::Chroma);
}

bool copyFrame(CVPixelBufferRef source, size_t left, size_t top, const DestinationBiPlanarFrame& frame)
{
    ReadOnlyYUVPixelBufferPlanes lockedPlanes { source };
    if (!lockedPlanes)
        return false;
    Borrow planes = lockedPlanes;

    auto subsampling = planes->description().subsampling;
    if (subsampling != frame.subsampling || left % horizontalChromaFactor(subsampling) || top % verticalChromaFactor(subsampling))
        return false;

    auto conversion = rangeConversion(planes->description().isFullRange, frame.isFullRange);
    auto y = subplane(planes->y(), left, top, frame.y.width, frame.y.height);
    auto uv = subplane(planes->uv(), left / horizontalChromaFactor(subsampling), top / verticalChromaFactor(subsampling), frame.uv.width, frame.uv.height);
    return y && uv && copyPlane(*y, frame.y, conversion, Component::Luma) && copyPlane(*uv, frame.uv, conversion, Component::Chroma);
}

bool copyColorPlanes(CVPixelBufferRef source, CVPixelBufferRef destination)
{
    ReadOnlyYUVPixelBufferPlanes lockedSourcePlanes { source };
    WritableYUVPixelBufferPlanes lockedDestinationPlanes { destination };
    if (!lockedSourcePlanes || !lockedDestinationPlanes)
        return false;
    Borrow sourcePlanes = lockedSourcePlanes;
    Borrow destinationPlanes = lockedDestinationPlanes;
    if (sourcePlanes->description().subsampling != destinationPlanes->description().subsampling)
        return false;

    auto conversion = rangeConversion(sourcePlanes->description().isFullRange, destinationPlanes->description().isFullRange);
    return copyPlane(sourcePlanes->y(), destinationPlanes->y(), conversion, Component::Luma)
        && copyPlane(sourcePlanes->uv(), destinationPlanes->uv(), conversion, Component::Chroma);
}

bool copyAlphaPlane(CVPixelBufferRef source, CVPixelBufferRef destination)
{
    ReadOnlyYUVPixelBufferPlanes lockedSourcePlanes { source };
    WritableYUVPixelBufferPlanes lockedDestinationPlanes { destination };
    if (!lockedSourcePlanes || !lockedDestinationPlanes)
        return false;
    Borrow sourcePlanes = lockedSourcePlanes;
    Borrow destinationPlanes = lockedDestinationPlanes;
    ASSERT(sourcePlanes->alpha() && destinationPlanes->alpha());
    ASSERT(CVPixelBufferGetWidth(source) == CVPixelBufferGetWidth(destination) && CVPixelBufferGetHeight(source) == CVPixelBufferGetHeight(destination));
    if (!sourcePlanes->alpha() || !destinationPlanes->alpha() || !copyPlane(*sourcePlanes->alpha(), *destinationPlanes->alpha()))
        return false;
    CVBufferSetAttachment(destination, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha, kCVAttachmentMode_ShouldPropagate);
    CVBufferRemoveAttachment(destination, kCVImageBufferAlphaChannelIsOpaque);
    return true;
}

bool copyLumaToAlpha(CVPixelBufferRef alphaSource, const DestinationPlane& destination)
{
    ReadOnlyYUVPixelBufferPlanes lockedPlanes { alphaSource };
    return lockedPlanes && copyPlane(borrow(lockedPlanes)->y(), destination);
}

bool copyLumaToAlphaPlane(CVPixelBufferRef alphaSource, CVPixelBufferRef destination)
{
    WritableYUVPixelBufferPlanes lockedPlanes { destination };
    if (!lockedPlanes)
        return false;
    Borrow planes = lockedPlanes;
    return planes->alpha() && copyLumaToAlpha(alphaSource, *planes->alpha());
}

// The pixel buffer is locked.
static std::optional<DestinationPlane> packedPixelBufferPlane(CVPixelBufferRef pixelBuffer)
{
    switch (CVPixelBufferGetPixelFormatType(pixelBuffer)) {
    case kCVPixelFormatType_32ARGB:
    case kCVPixelFormatType_32BGRA:
    case kCVPixelFormatType_32ABGR:
    case kCVPixelFormatType_32RGBA:
        return makePlane(CVPixelBufferGetSpan(pixelBuffer), 0, CVPixelBufferGetBytesPerRow(pixelBuffer), CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), eightBit, 4);
    default:
        return { };
    }
}

static std::optional<uint8_t> alphaChannel(OSType pixelFormat)
{
    switch (pixelFormat) {
    case kCVPixelFormatType_32BGRA:
        return 3;
    case kCVPixelFormatType_32ARGB:
        return 0;
    default:
        return { };
    }
}

bool copyAlphaPlaneToAlphaChannel(CVPixelBufferRef source, CVPixelBufferRef destination)
{
    auto channel = alphaChannel(CVPixelBufferGetPixelFormatType(destination));
    // Null case exercised by API test PlanarImageConverterCV.CopyAlphaPlaneToAlphaChannel.
    if (!channel)
        return false;

    ReadOnlyYUVPixelBufferPlanes lockedPlanes { source };
    PixelBufferLock destinationLock { destination, 0 };
    if (!lockedPlanes || !destinationLock)
        return false;
    Borrow planes = lockedPlanes;
    auto& alpha = planes->alpha();
    auto pixels = packedPixelBufferPlane(destination);
    // Null alpha case exercised by API test PlanarImageConverterCV.CopyAlphaPlaneToAlphaChannel.
    if (!alpha || !pixels)
        return false;
    if (alpha->format == eightBit)
        return copyPlaneToChannel(*alpha, *pixels, *channel);

    Vector<uint8_t> storage(alpha->width * alpha->height);
    Borrow borrowedStorage = storage;
    auto eightBitAlpha = makePlane(borrowedStorage->mutableSpan(), 0, alpha->width, alpha->width, alpha->height, eightBit);
    ASSERT(eightBitAlpha);
    return eightBitAlpha && copyPlane(*alpha, *eightBitAlpha) && copyPlaneToChannel(asSource(*eightBitAlpha), *pixels, *channel);
}

bool copyToPixelBuffer(const SourcePlane& source, CVPixelBufferRef destination, std::array<uint8_t, 4> channelMap)
{
    PixelBufferLock lock { destination, 0 };
    if (!lock)
        return false;
    auto pixels = packedPixelBufferPlane(destination);
    return pixels && permuteChannels(source, *pixels, channelMap);
}

bool copyFromPixelBuffer(CVPixelBufferRef source, size_t left, size_t top, const DestinationPlane& destination, std::array<uint8_t, 4> channelMap, std::optional<uint8_t> opaqueChannel)
{
    PixelBufferLock lock { source, kCVPixelBufferLock_ReadOnly };
    if (!lock)
        return false;
    auto pixels = packedPixelBufferPlane(source);
    if (!pixels)
        return false;
    auto rect = subplane(asSource(*pixels), left, top, destination.width, destination.height);
    return rect && permuteChannels(*rect, destination, channelMap, opaqueChannel);
}

} // namespace PlanarImageConverter

} // namespace WebCore
