/*
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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
#include "GPUQueue.h"

#include "BitmapImage.h"
#include "CachedImage.h"
#include "CanvasRenderingContext.h"
#include "ElementAncestorIteratorInlines.h"
#include "EventLoop.h"
#include "GPUBuffer.h"
#include "GPUDevice.h"
#include "GPUDrawElementImageDestination.h"
#include "GPUDrawElementImageSource.h"
#include "GPUExternalTextureDescriptor.h"
#include "GPUImageCopyExternalImage.h"
#include "GPUTexture.h"
#include "GPUTextureDescriptor.h"
#include "GraphicsContext.h"
#include "HTMLImageElement.h"
#include "HTMLVideoElement.h"
#include "ImageBitmapOptions.h"
#include "ImageBuffer.h"
#include "ImageData.h"
#include "JSDOMConvertNull.h"
#include "JSDOMPromiseDeferred.h"
#include "OffscreenCanvas.h"
#include "PixelBuffer.h"
#include "PredefinedColorSpace.h"
#include "SVGImage.h"
#include "ScriptExecutionContext.h"
#include "SecurityOrigin.h"
#include "VideoFrame.h"
#include "WebCodecsVideoFrame.h"
#include <JavaScriptCore/HeapCellInlines.h>
#include <array>
#include <wtf/Borrow.h>
#include <wtf/CheckedArithmetic.h>

#if PLATFORM(COCOA)
#include "ColorSpaceCG.h"
#include <Accelerate/Accelerate.h>
#include <wtf/cf/VectorCF.h>

#include "CoreVideoSoftLink.h"
#endif

namespace WebCore {

GPUQueue::GPUQueue(Ref<WebGPU::Queue>&& backing, Ref<WebGPUIntegration>&& gpu, GPUDevice& device)
    : m_backing(WTF::move(backing))
    , m_gpu(WTF::move(gpu))
    , m_device(device)
{
}

bool GPUQueue::hasActiveInspectorCanvasCallTracer() const
{
    RefPtr device = m_device;
    return device && device->hasActiveInspectorCanvasCallTracer();
}

GPUDevice* GPUQueue::device() const
{
    return m_device;
}

void GPUQueue::setLabel(String&& label)
{
    m_label = label;
    m_backing->setLabel(WTF::move(label));
}

void GPUQueue::submit(Vector<Ref<GPUCommandBuffer>>&& commandBuffers)
{
    auto result = WTF::map(commandBuffers, [](auto& commandBuffer) -> Ref<WebGPU::CommandBuffer> {
        return commandBuffer->backing();
    });
    m_backing->submit(WTF::move(result));

    if (RefPtr device = m_device) {
        for (Ref commandBuffer : commandBuffers) {
            commandBuffer->setOverrideLabel(commandBuffer->label());
            commandBuffer->setBacking(device->invalidCommandEncoder(), device->invalidCommandBuffer());
        }
    }
}

void GPUQueue::onSubmittedWorkDone(ScriptExecutionContext& scriptExecutionContext, OnSubmittedWorkDonePromise&& promise)
{
    // The promise resolves also when the work cannot complete because the device is lost.
    m_backing->onSubmittedWorkDone([weakContext = WeakPtr { scriptExecutionContext }, promise = WTF::move(promise)](bool) mutable {
        RefPtr context = weakContext;
        if (!context)
            return;
        protect(context->eventLoop())->queueTask(TaskSource::WebGPU, [promise = WTF::move(promise)] mutable {
            promise.resolve();
        });
    });
}

static GPUSize64 computeElementSize(const BufferSource& data)
{
    return data.switchOn(
        [&](const Ref<JSC::ArrayBufferView>& bufferView) {
            return static_cast<GPUSize64>(JSC::elementSize(bufferView->getType()));
        },
        [&](const Ref<JSC::ArrayBuffer>&) {
            return static_cast<GPUSize64>(1);
        }
    );
}

ExceptionOr<void> GPUQueue::writeBuffer(
    GPUBuffer& buffer,
    GPUSize64 bufferOffset,
    BufferSource&& data,
    GPUSize64 optionalDataOffset,
    std::optional<GPUSize64> optionalSize)
{
    auto range = writeBufferRange(computeElementSize(data), data.byteLength(), optionalDataOffset, optionalSize);
    if (!range.valid)
        return Exception { ExceptionCode::OperationError };
    m_backing->writeBuffer(buffer.backing(), bufferOffset, data.span().subspan(range.offset, range.size));
    return { };
}

static uint32_t getExtentDimension(const GPUExtent3D& size, size_t dimension)
{
    return WTF::switchOn(size, [&](const Vector<GPUIntegerCoordinate>& v) -> uint32_t {
        return dimension < v.size() ? v[dimension] : 0u;
    }, [&](const GPUExtent3DDict& size) -> uint32_t {
        switch (dimension) {
        default:
        case 0:
            return size.width;
        case 1:
            return size.height;
        case 2:
            return size.depthOrArrayLayers;
        }
    });
}

void GPUQueue::writeTexture(
    const GPUImageCopyTexture& destination,
    BufferSource&& data,
    const GPUImageDataLayout& layout,
    const GPUExtent3D& size)
{
    auto span = data.span();
    auto range = writeTextureRange(destination.texture->format(), destination.aspect, getExtentDimension(size, 0), getExtentDimension(size, 1), getExtentDimension(size, 2), layout.bytesPerRow, layout.rowsPerImage, layout.offset, span.size());
    auto backingLayout = layout.convertToBacking();
    if (range.valid)
        backingLayout.offset = 0;
    m_backing->writeTexture(destination.convertToBacking(), span.subspan(range.offset, range.size), backingLayout, convertToBacking(size));
}

using ImageDataCallback = Function<void(std::span<const uint8_t>, size_t, size_t)>;
static void getImageBytesFromImageBuffer(const RefPtr<ImageBuffer>& imageBuffer, bool& needsPremultipliedAlpha, NOESCAPE const ImageDataCallback& callback)
{
    UNUSED_PARAM(needsPremultipliedAlpha);
    if (!imageBuffer)
        return callback({ }, 0, 0);

    auto size = imageBuffer->truncatedLogicalSize();
    if (!size.width() || !size.height())
        return callback({ }, 0, 0);

    auto pixelBuffer = imageBuffer->getPixelBuffer({ AlphaPremultiplication::Unpremultiplied, PixelFormat::RGBA8, ColorSpace::SRGB() }, { { }, size });
    if (!pixelBuffer)
        return callback({ }, 0, 0);

    callback(pixelBuffer->bytes(), size.width(), size.height());
}

#if PLATFORM(COCOA) && ENABLE(VIDEO) && ENABLE(WEB_CODECS)
NODELETE static void clampDimension(WebGPU::Extent3D& extent3D, size_t dimension, uint32_t minValue)
{
    switch (dimension) {
    case 0:
        extent3D.width = std::min<uint32_t>(minValue, extent3D.width);
        break;
    case 1:
        extent3D.height = std::min<uint32_t>(minValue, extent3D.height);
        break;
    case 2:
        extent3D.depthOrArrayLayers = std::min<uint32_t>(minValue, extent3D.depthOrArrayLayers);
        break;
    default:
        ASSERT_NOT_REACHED();
        break;
    }
}

static void getImageBytesFromVideoFrame(WebGPUIntegration& gpu, WebGPU::Queue& backing, const RefPtr<VideoFrame>& videoFrame, WebGPU::Extent3D& backingCopySize, NOESCAPE const ImageDataCallback& callback)
{
    if (!videoFrame)
        return callback({ }, 0, 0);

    RefPtr<NativeImage> nativeImage = gpu.nativeImage(backing, *videoFrame);
    if (!nativeImage)
        return callback({ }, 0, 0);

    RetainPtr platformImage = nativeImage->platformImage();
    if (!platformImage)
        return callback({ }, 0, 0);
    RetainPtr pixelDataCfData = adoptCF(CGDataProviderCopyData(protect(CGImageGetDataProvider(platformImage.get()))));
    if (!pixelDataCfData)
        return callback({ }, 0, 0);

    auto width = CGImageGetWidth(platformImage.get());
    auto height = CGImageGetHeight(platformImage.get());
    if (!width || !height)
        return callback({ }, 0, 0);

    clampDimension(backingCopySize, 0, width);
    clampDimension(backingCopySize, 1, height);

    auto byteSpan = span(pixelDataCfData.get());
    auto bytesPerRow = CGImageGetBytesPerRow(platformImage.get());
    // vImagePermuteChannels_ARGB8888() below touches the first width * 4 bytes of every row. The
    // frame reaches us as 32 bits per pixel BGRA today, because the conformer in the GPU process
    // makes it so, but that is several layers away from here: require it rather than assume it.
    CheckedSize minimumBytesPerRow = CheckedSize(width) * 4U;
    if (CGImageGetBitsPerPixel(platformImage.get()) != 32 || minimumBytesPerRow.hasOverflowed() || bytesPerRow < minimumBytesPerRow.value())
        return callback({ }, 0, 0);

    CheckedSize sizeInBytes = CheckedSize(height) * bytesPerRow;
    // The metadata is not guaranteed to describe how much data the provider actually gave us.
    if (sizeInBytes.hasOverflowed() || !sizeInBytes.value() || sizeInBytes.value() > byteSpan.size())
        return callback({ }, 0, 0);

    vImage_Buffer bgra {
        .data = const_cast<unsigned char*>(byteSpan.data()),
        .height = height,
        .width = width,
        // The stride the rows actually have, which the check above proved the provider's data holds;
        // a CoreVideo frame with an odd width has end of row padding that byteSpan.size() / height
        // would only recover when the provider handed back exactly height rows.
        .rowBytes = bytesPerRow
    };
    constexpr std::array<uint8_t, 4> permuteMap { 2, 1, 0, 3 };
    vImagePermuteChannels_ARGB8888(&bgra, &bgra, permuteMap.data(), kvImageNoFlags);

    return callback(byteSpan.first(sizeInBytes.value()), width, height);
}
#endif

static void imageBytesForSource(WebGPUIntegration& gpu, WebGPU::Queue& backing, const GPUImageCopyExternalImage& sourceDescriptor, const GPUImageCopyTextureTagged& destination, bool& needsYFlip, bool& needsPremultipliedAlpha, WebGPU::Extent3D& backingCopySize, NOESCAPE const ImageDataCallback& callback)
{
    UNUSED_PARAM(needsYFlip);
    UNUSED_PARAM(needsPremultipliedAlpha);
    UNUSED_PARAM(gpu);
    UNUSED_PARAM(backing);
    UNUSED_PARAM(backingCopySize);
    UNUSED_PARAM(destination);

    const auto& source = sourceDescriptor.source;
    using ResultType = void;
    return WTF::switchOn(source,
        [&](const Ref<ImageBitmap>& imageBitmap) -> ResultType {
            return getImageBytesFromImageBuffer(imageBitmap->buffer(), needsPremultipliedAlpha, callback);
        },
#if ENABLE(VIDEO) && ENABLE(WEB_CODECS)
        [&](const Ref<ImageData>& imageData) -> ResultType {
            callback(imageData->byteArrayPixelBuffer()->bytes(), imageData->width(), imageData->height());
        },
        [&]([[maybe_unused]] const Ref<HTMLImageElement>& imageElement) -> ResultType {
#if PLATFORM(COCOA)
            RefPtr cachedImage = imageElement->cachedImage();
            if (!cachedImage)
                return callback({ }, 0, 0);
            RefPtr image = dynamicDowncast<BitmapImage>(cachedImage->image());
            RefPtr<NativeImage> nativeImage;
            bool isSVG = false;
            if (image)
                nativeImage = image->nativeImage();
            else if (RefPtr svgImage = dynamicDowncast<SVGImage>(cachedImage->image())) {
                // An <img> can also hold a PDFDocumentImage, which is neither a BitmapImage nor an
                // SVGImage; there is nothing to read pixels from in that case.
                nativeImage = svgImage->nativeImage(ImageDrawDescriptor { ConcreteObjectSize::fixed(FloatSize(destination.texture->width(), destination.texture->height())) });
                isSVG = true;
            }

            if (!nativeImage)
                return callback({ }, 0, 0);
            RetainPtr platformImage = nativeImage->platformImage();
            if (!platformImage)
                return callback({ }, 0, 0);

            if (CGColorSpaceGetModel(protect(CGImageGetColorSpace(platformImage.get()))) == kCGColorSpaceModelIndexed) {
                auto indexedWidth = CGImageGetWidth(platformImage.get());
                auto indexedHeight = CGImageGetHeight(platformImage.get());
                RetainPtr bitmapContext = adoptCF(CGBitmapContextCreate(nullptr, indexedWidth, indexedHeight, 8, indexedWidth * 4, sRGBColorSpaceSingleton(), static_cast<uint32_t>(kCGImageAlphaPremultipliedLast) | static_cast<uint32_t>(kCGBitmapByteOrder32Big)));
                if (!bitmapContext)
                    return callback({ }, 0, 0);

                CGContextSetBlendMode(bitmapContext.get(), kCGBlendModeCopy);
                CGContextSetInterpolationQuality(bitmapContext.get(), kCGInterpolationNone);
                CGContextDrawImage(bitmapContext.get(), CGRectMake(0, 0, indexedWidth, indexedHeight), platformImage.get());

                platformImage = adoptCF(CGBitmapContextCreateImage(bitmapContext.get()));
                if (!platformImage)
                    return callback({ }, 0, 0);
            }

            RetainPtr pixelDataCfData = adoptCF(CGDataProviderCopyData(RetainPtr { CGImageGetDataProvider(platformImage.get()) }.get()));
            if (!pixelDataCfData)
                return callback({ }, 0, 0);

            auto rawWidth = CGImageGetWidth(platformImage.get());
            auto rawHeight = CGImageGetHeight(platformImage.get());

            // We need to account for EXIF orientation which may swap width/height.
            RefPtr sourceImage = cachedImage->image();
            auto orientation = sourceImage ? sourceImage->orientation().orientation() : ImageOrientation::Orientation::None;
            bool orientationSwapsDimensions = orientation == ImageOrientation::Orientation::OriginLeftTop
                || orientation == ImageOrientation::Orientation::OriginRightTop
                || orientation == ImageOrientation::Orientation::OriginRightBottom
                || orientation == ImageOrientation::Orientation::OriginLeftBottom;

            auto orientedWidth = orientationSwapsDimensions ? rawHeight : rawWidth;
            auto orientedHeight = orientationSwapsDimensions ? rawWidth : rawHeight;

            if (!orientedWidth || !orientedHeight || !rawWidth || !rawHeight)
                return callback({ }, 0, 0);

            auto bitsPerComponent = CGImageGetBitsPerComponent(platformImage.get());
            auto byteSpan = span(pixelDataCfData.get());
            GPUQueueImageBytes byteSpanBacking;
            if (bitsPerComponent != 8) {
                if (byteSpanBacking = clipTo8bitsPerChannel(PixelBytes { byteSpan }, bitsPerComponent); !byteSpanBacking.supported)
                    return callback({ }, 0, 0);
                byteSpan = byteSpanBacking.bytes.span();
            }

            // CGImageGetBytesPerRow() describes the image as CoreGraphics decoded it; narrowing to
            // 8 bits per component above shortened every row by the same factor.
            auto bytesPerRow = CGImageGetBytesPerRow(platformImage.get()) / (bitsPerComponent / 8);
            auto bytesPerPixel = CGImageGetBitsPerPixel(platformImage.get()) / bitsPerComponent;
            if (!bytesPerPixel)
                return callback({ }, 0, 0);
            // Don't trust the metadata to agree with how much data the provider actually gave us.
            CheckedSize checkedSizeInBytes = CheckedSize(rawHeight) * bytesPerRow;
            if (checkedSizeInBytes.hasOverflowed())
                return callback({ }, 0, 0);
            auto sizeInBytes = std::min(checkedSizeInBytes.value(), byteSpan.size());

            CheckedSize checkedRequiredSize = CheckedSize(orientedWidth) * orientedHeight * 4U;
            if (checkedRequiredSize.hasOverflowed())
                return callback({ }, 0, 0);
            auto requiredSize = checkedRequiredSize.value();
            auto alphaInfo = CGImageGetAlphaInfo(platformImage.get());
            bool channelLayoutIsRGB = false;
            bool isBGRA = toPixelFormat(destination.texture->format()) == PixelFormat::BGRA8;
            bool hasAlpha = false;
            static constexpr std::array channelsSVG1 { 0, 1, 2, 3 };
            static constexpr std::array channelsSVG2 { 2, 1, 0, 3 };
            static constexpr std::array channelsRGBX { 0, 1, 2, 3 };
            static constexpr std::array channelsBGRX { 2, 1, 0, 3 };
            static constexpr std::array channelsXRGB { 3, 0, 1, 2 };
            static constexpr std::array channelsXBGR { 3, 2, 1, 0 };
            auto& channels = [&] -> const std::array<int, 4>& {
                if (isSVG)
                    return isBGRA ? channelsSVG1 : channelsSVG2;

                switch (alphaInfo) {
                case kCGImageAlphaPremultipliedLast:  /* For example, premultiplied RGBA */
                case kCGImageAlphaLast:               /* For example, non-premultiplied RGBA */
                    hasAlpha = true;
                    [[fallthrough]];
                case kCGImageAlphaNone:               /* For example, RGB. */
                case kCGImageAlphaNoneSkipLast: {     /* For example, RGBX. */
                    channelLayoutIsRGB = true;
                    return isBGRA ? channelsBGRX : channelsRGBX;
                }
                case kCGImageAlphaPremultipliedFirst: /* For example, premultiplied ARGB */
                case kCGImageAlphaFirst:              /* For example, non-premultiplied ARGB */
                case kCGImageAlphaOnly:               /* No color data, alpha data only */
                    hasAlpha = true;
                    [[fallthrough]];
                case kCGImageAlphaNoneSkipFirst: {      /* For example, XRGB. */
                    return isBGRA ? channelsXBGR : channelsXRGB;
                }
                }
                // CGImageGetAlphaInfo() is not guaranteed to return one of the enumerators above.
                return isBGRA ? channelsBGRX : channelsRGBX;
            }();

            // The fast path hands the provider's bytes over as tightly packed RGBA, so the rows have
            // to already be exactly that: 4 bytes per pixel with no end of row padding.
            if (bytesPerPixel == 4 && bytesPerRow == rawWidth * bytesPerPixel && sizeInBytes == requiredSize && channelLayoutIsRGB && orientation == ImageOrientation::Orientation::OriginTopLeft)
                return callback(byteSpan.first(sizeInBytes), rawWidth, rawHeight);

            Vector<uint8_t> tempBuffer(FillWith { }, requiredSize, 255);
            bool flipY = sourceDescriptor.flipY;
            needsYFlip = false;
            int direction = flipY ? -1 : 1;
            auto maxChannelIndex = bytesPerPixel - 1;
            auto alphaIndex = 0;
            if (hasAlpha && maxChannelIndex > 0) {
                --maxChannelIndex;
                alphaIndex = 1;
            }

            // Every byteSpan read below is sourceY * bytesPerRow + sourceX * bytesPerPixel + offset,
            // where sourceY < rawHeight, sourceX < rawWidth and offset <= bytesPerPixel - 1. Prove
            // the largest of those stays within the data the provider handed us, rather than
            // inferring it from the CGImage metadata.
            CheckedSize maximumByteOffset = CheckedSize(rawHeight - 1) * bytesPerRow + CheckedSize(rawWidth) * bytesPerPixel;
            if (maximumByteOffset.hasOverflowed() || maximumByteOffset.value() > byteSpan.size())
                return callback({ }, 0, 0);

            auto mapDestinationToSource = [&orientation, &rawWidth, &rawHeight](size_t x, size_t y) -> std::pair<size_t, size_t> {
                switch (orientation) {
                case ImageOrientation::Orientation::OriginTopRight:
                    return { rawWidth - 1 - x, y };
                case ImageOrientation::Orientation::OriginBottomRight:
                    return { rawWidth - 1 - x, rawHeight - 1 - y };
                case ImageOrientation::Orientation::OriginBottomLeft:
                    return { x, rawHeight - 1 - y };
                case ImageOrientation::Orientation::OriginLeftTop:
                    return { y, x };
                case ImageOrientation::Orientation::OriginRightTop:
                    return { y, rawHeight - 1 - x };
                case ImageOrientation::Orientation::OriginRightBottom:
                    return { rawWidth - 1 - y, rawHeight - 1 - x };
                case ImageOrientation::Orientation::OriginLeftBottom:
                    return { rawWidth - 1 - y, x };
                default:
                    return { x, y };
                }
            };

            for (size_t y = 0, y0 = flipY ? (orientedHeight - 1) : 0; y < orientedHeight; ++y, y0 += direction) {
                for (size_t x = 0; x < orientedWidth; ++x) {
                    auto [sourceX, sourceY] = mapDestinationToSource(x, y);

                    for (size_t c = 0; c < 4; ++c) {
                        if (channels[c] == 3 && bytesPerPixel < 4)
                            tempBuffer[y0 * (orientedWidth * 4) + x * 4 + channels[c]] = hasAlpha ? byteSpan[sourceY * bytesPerRow + sourceX * bytesPerPixel + alphaIndex] : 255;
                        else
                            tempBuffer[y0 * (orientedWidth * 4) + x * 4 + channels[c]] = byteSpan[sourceY * bytesPerRow + sourceX * bytesPerPixel + std::min<size_t>(maxChannelIndex, c)];
                    }
                }
            }
            callback(borrow(tempBuffer)->span(), orientedWidth, orientedHeight);
#else
            return callback({ }, 0, 0);
#endif
        },
        [&]([[maybe_unused]] const Ref<HTMLVideoElement>& videoElement) -> ResultType {
#if PLATFORM(COCOA)
            if (RefPtr player = videoElement->player(); player && player->isVideoPlayer())
                return getImageBytesFromVideoFrame(gpu, backing, player->videoFrameForCurrentTime(), backingCopySize, callback);
#endif
            return callback({ }, 0, 0);
        },
        [&]([[maybe_unused]] const Ref<WebCodecsVideoFrame>& webCodecsFrame) -> ResultType {
#if PLATFORM(COCOA)
            return getImageBytesFromVideoFrame(gpu, backing, webCodecsFrame->internalFrame(), backingCopySize, callback);
#else
            return callback({ }, 0, 0);
#endif
        },
#endif
        [&](const Ref<HTMLCanvasElement>& canvasElement) -> ResultType {
            return getImageBytesFromImageBuffer(canvasElement->makeRenderingResultsAvailable(ShouldApplyPostProcessingToDirtyRect::No), needsPremultipliedAlpha, callback);
        }
#if ENABLE(OFFSCREEN_CANVAS)
        , [&](const Ref<OffscreenCanvas>& offscreenCanvasElement) -> ResultType {
            return getImageBytesFromImageBuffer(offscreenCanvasElement->makeRenderingResultsAvailable(ShouldApplyPostProcessingToDirtyRect::No), needsPremultipliedAlpha, callback);
        }
#endif
    );
}

#if HAVE(IOSURFACE)
// Whether the backing queue can wrap an accelerated ImageBuffer of this pixel format in a texture.
// Kept in sync with GPUImpl::copyExternalImageToTexture, which does the wrapping: a format it
// cannot express has to be rejected here, while there is still a CPU path to fall back to.
NODELETE static bool isSupportedGPUSourcePixelFormat(PixelFormat pixelFormat)
{
    switch (pixelFormat) {
    case PixelFormat::RGBX8:
    case PixelFormat::RGBA8:
    case PixelFormat::BGRX8:
    case PixelFormat::BGRA8:
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    case PixelFormat::RGBA16F:
#endif
#if ENABLE(PIXEL_FORMAT_RGBA16)
    case PixelFormat::RGBA16:
#endif
        return true;
#if ENABLE(PIXEL_FORMAT_RGB10)
    case PixelFormat::RGB10:
#endif
#if ENABLE(PIXEL_FORMAT_RGB10A8)
    case PixelFormat::RGB10A8:
#endif
#if ENABLE(PIXEL_FORMAT_RGB10) || ENABLE(PIXEL_FORMAT_RGB10A8)
        // Packed 10-bit surfaces have no single-plane MTLPixelFormat equivalent.
        return false;
#endif
    }

    ASSERT_NOT_REACHED();
    return false;
}

static bool isSupportedGPUSourceColorSpace(const ColorSpace& colorSpace)
{
    if (colorSpace == ColorSpace::SRGB())
        return true;
#if ENABLE(DESTINATION_COLOR_SPACE_DISPLAY_P3)
    if (colorSpace == ColorSpace::DisplayP3())
        return true;
#endif
    return false;
}
#endif // HAVE(IOSURFACE)

// Returns the source's ImageBuffer when its pixels are already GPU-resident, so that
// GPUQueue::copyExternalImageToTexture can hand the buffer to the GPU process and let Metal do the
// copy. Sources which have no ImageBuffer, or whose ImageBuffer is unaccelerated and so has no
// IOSurface to wrap in an MTLTexture, return null and take the CPU readback path below.
struct GPUResidentSource {
    RefPtr<ImageBuffer> imageBuffer;
    // An ImageBitmap created with premultiplyAlpha: "none", and an ImageData, hold unpremultiplied
    // pixels. Everything else here was composited by a 2D context, which premultiplies.
    bool premultipliedAlpha { true };
    // Set instead of imageBuffer when the source is a video: a decoded frame is not an ImageBuffer,
    // it is a CVPixelBuffer the GPU process already holds.
    std::optional<WebGPUVideoSourceIdentifier> videoSource { };
    IntSize videoSourceSize { };

    NODELETE bool isGPUResident() const { return imageBuffer || videoSource; }
};

#if HAVE(IOSURFACE) && ENABLE(VIDEO) && ENABLE(WEB_CODECS)
// A video's current frame is decoded in the GPU process, so the copy only has to name it: either by
// the media player which owns it, or - for a WebCodecs frame, which has no player - by the frame
// itself, which reaches the GPU process through shared memory rather than being read back here. This
// is the same identification importExternalTexture() performs, and the backing queue resolves it the
// same way, by wrapping the frame's planes in textures.
static GPUResidentSource gpuResidentSourceForVideo(const GPUVideoSource& source)
{
    auto videoSource = GPUExternalTextureDescriptor::mediaIdentifierForSource(source);

    // A media element which is not backed by a video player, or has not decoded a frame yet, and a
    // closed WebCodecs frame, all name nothing; there is nothing for either path to copy.
    if (auto* mediaIdentifier = std::get_if<std::optional<MediaPlayerIdentifier>>(&videoSource); mediaIdentifier && !*mediaIdentifier)
        return { };
    if (auto* videoFrame = std::get_if<RefPtr<VideoFrame>>(&videoSource); videoFrame && !*videoFrame)
        return { };

    // A decoded frame is opaque, so premultiplied and unpremultiplied alpha describe the same
    // pixels and the backing queue does not have to undo anything. The presented size is empty
    // until a video element has metadata, and the backing queue then falls back to the frame's
    // clean aperture.
    return { nullptr, true, WTF::move(videoSource), GPUExternalTextureDescriptor::visibleSizeForSource(source) };
}

// An ImageData is a plain byte array, so it has to be moved into an accelerated buffer before Metal
// can read it. Its channels go in unpremultiplied, exactly as the caller supplied them: 8-bit
// channels do not survive being premultiplied here and unpremultiplied again in the shader.
static GPUResidentSource gpuResidentSourceForImageData(ScriptExecutionContext& context, const ImageData& imageData)
{
    IntSize size { imageData.width(), imageData.height() };
    RefPtr imageBuffer = ImageBitmap::createImageBuffer(context, size, toColorSpace(imageData.colorSpace()));
    if (!imageBuffer)
        return { };

    imageBuffer->putPixelBuffer(imageData.byteArrayPixelBuffer().get(), { { }, size }, { }, AlphaPremultiplication::Unpremultiplied);
    return { WTF::move(imageBuffer), false };
}

// A decoded image's pixels live in CoreGraphics' own decode buffer rather than an IOSurface, so they
// have to be drawn into an accelerated buffer first. Doing it this way lets CoreGraphics resolve the
// EXIF orientation, indexed palettes and the image's color space, which is what the CPU path below
// hand-rolls. Only bitmap images come this way: a vector image has no pixels of its own, and the CPU
// path rasterizes it at the destination texture's size.
static GPUResidentSource gpuResidentSourceForImageElement(ScriptExecutionContext& context, HTMLImageElement& imageElement)
{
    RefPtr cachedImage = imageElement.cachedImage();
    if (!cachedImage)
        return { };

    RefPtr image = dynamicDowncast<BitmapImage>(cachedImage->image());
    if (!image)
        return { };

    // The source rectangle is in the image's own coordinate space, the destination in the space the
    // orientation maps it onto, which is the one the copy's origin and size are expressed in.
    auto sourceRect = FloatRect { { }, image->size(ImageOrientation::Orientation::None) };
    auto destinationRect = FloatRect { { }, image->size() };
    if (sourceRect.isEmpty() || destinationRect.isEmpty())
        return { };

    auto drawsHDRContent = image->hasHDRContent() ? DrawsHDRContent::Yes : DrawsHDRContent::No;

    if (RefPtr unpremultipliedBuffer = ImageBitmap::unpremultipliedImageBuffer(context, *image, enclosingIntRect(sourceRect), destinationRect.size(), { }, drawsHDRContent)) {
        if (isSupportedGPUSourceColorSpace(unpremultipliedBuffer->colorSpace()) && isSupportedGPUSourcePixelFormat(unpremultipliedBuffer->pixelFormat()))
            return { WTF::move(unpremultipliedBuffer), false };
    }

    // The image is converted into sRGB rather than kept in its own color space, because that is the
    // space copyExternalImageToTexture's destination is described relative to, and because the
    // backing queue can only convert between sRGB and Display P3 itself.
    RefPtr imageBuffer = ImageBitmap::createImageBuffer(context, destinationRect.size(), ColorSpace::SRGB());
    if (!imageBuffer)
        return { };

    // CoreGraphics decodes to premultiplied alpha, so compositing over the buffer's transparent
    // black leaves the decoded channels untouched; the copy is lossless for as long as the
    // destination wants premultiplied alpha too.
    image->draw(imageBuffer->context(), ImageDrawDescriptor { ConcreteObjectSize::fixed(image->size()), CompositeOperator::Copy }, destinationRect, sourceRect);
    return { WTF::move(imageBuffer) };
}
#endif // HAVE(IOSURFACE) && ENABLE(VIDEO) && ENABLE(WEB_CODECS)

static GPUResidentSource imageBufferForSource([[maybe_unused]] ScriptExecutionContext& context, const GPUImageCopyExternalImage::SourceType& source)
{
#if !HAVE(IOSURFACE)
    UNUSED_PARAM(source);
    return { };
#else
    using ResultType = GPUResidentSource;
    auto result = WTF::switchOn(source,
        [&](const Ref<ImageBitmap>& imageBitmap) -> ResultType {
            // bufferAlphaFormat(), because premultiplyAlpha() is what was asked for, not what is stored.
            return { imageBitmap->buffer(), imageBitmap->bufferAlphaFormat() == AlphaPremultiplication::Premultiplied };
        },
#if ENABLE(VIDEO) && ENABLE(WEB_CODECS)
        [&](const Ref<ImageData>& imageData) -> ResultType {
            return gpuResidentSourceForImageData(context, imageData);
        },
        [&](const Ref<HTMLImageElement>& imageElement) -> ResultType {
            return gpuResidentSourceForImageElement(context, imageElement);
        },
        [&](const Ref<HTMLVideoElement>& videoElement) -> ResultType {
            return gpuResidentSourceForVideo(videoElement);
        },
        [&](const Ref<WebCodecsVideoFrame>& videoFrame) -> ResultType {
            return gpuResidentSourceForVideo(videoFrame);
        },
#endif
        [&](const Ref<HTMLCanvasElement>& canvasElement) -> ResultType {
            return { canvasElement->makeRenderingResultsAvailable(ShouldApplyPostProcessingToDirtyRect::No) };
        }
#if ENABLE(OFFSCREEN_CANVAS)
        , [&](const Ref<OffscreenCanvas>& offscreenCanvasElement) -> ResultType {
            return { offscreenCanvasElement->makeRenderingResultsAvailable(ShouldApplyPostProcessingToDirtyRect::No) };
        }
#endif
    );

    // A video source is a CVPixelBuffer rather than an ImageBuffer, so none of the checks below apply
    // to it: it is not resampled, it has no unpremultiplied channels to preserve, and the backing
    // queue converts out of its own color space using the matrices the frame itself carries.
    if (result.videoSource)
        return result;

    RefPtr imageBuffer = result.imageBuffer;
    if (!imageBuffer || imageBuffer->renderingMode() != RenderingMode::Accelerated)
        return { };

    auto size = imageBuffer->truncatedLogicalSize();
    if (!size.width() || !size.height())
        return { };

    // The backing queue copies one surface texel per destination texel, so the surface has to be in the
    // same coordinate space as the copy. A scaled backing store is not, and resampling it is what the
    // CPU path below already does.
    if (imageBuffer->resolutionScale() != 1)
        return { };

    if (!isSupportedGPUSourcePixelFormat(imageBuffer->pixelFormat()))
        return { };

    // The backing queue converts between sRGB and Display P3 only; anything else would need a color
    // matrix it does not have.
    if (!isSupportedGPUSourceColorSpace(imageBuffer->colorSpace()))
        return { };

    return result;
#endif // HAVE(IOSURFACE)
}

static bool isOriginClean(const auto& source, [[maybe_unused]] ScriptExecutionContext& context)
{
    using ResultType = bool;
    return WTF::switchOn(source,
        [&](const Ref<ImageBitmap>& imageBitmap) -> ResultType {
            return imageBitmap->originClean();
        },
#if ENABLE(VIDEO) && ENABLE(WEB_CODECS)
        [&](const Ref<ImageData>&) -> ResultType {
            return true;
        },
        [&](const Ref<HTMLImageElement>& imageElement) -> ResultType {
            return imageElement->originClean(*protect(context.securityOrigin()));
        },
        [&]([[maybe_unused]] const Ref<HTMLVideoElement>& videoElement) -> ResultType {
#if PLATFORM(COCOA)
            return !videoElement->taintsOrigin(*protect(context.securityOrigin()));
#else
            return true;
#endif
        },
        [&](const Ref<WebCodecsVideoFrame>&) -> ResultType {
            return true;
        },
#endif
        [&](const Ref<HTMLCanvasElement>& canvasElement) -> ResultType {
            return canvasElement->originClean();
        }
#if ENABLE(OFFSCREEN_CANVAS)
        , [&](const Ref<OffscreenCanvas>& offscreenCanvasElement) -> ResultType {
            return offscreenCanvasElement->originClean();
        }
#endif
    );
}

static GPUIntegerCoordinate dimension(const GPUExtent3D& extent3D, size_t dimension)
{
    return WTF::switchOn(extent3D, [&](const Vector<GPUIntegerCoordinate>& vector) -> GPUIntegerCoordinate {
        return dimension < vector.size() ? vector[dimension] : 0;
    }, [&](const GPUExtent3DDict& extent3D) -> GPUIntegerCoordinate {
        switch (dimension) {
        case 0:
            return extent3D.width;
        case 1:
            return extent3D.height;
        case 2:
            return extent3D.depthOrArrayLayers;
        default:
            ASSERT_NOT_REACHED();
            return 0;
        }
    });
}

static GPUIntegerCoordinate dimension(const GPUOrigin2D& origin, size_t dimension)
{
    return WTF::switchOn(origin, [&](const Vector<GPUIntegerCoordinate>& vector) -> GPUIntegerCoordinate {
        return dimension < vector.size() ? vector[dimension] : 0;
    }, [&](const GPUOrigin2DDict& origin2D) -> GPUIntegerCoordinate {
        switch (dimension) {
        case 0:
            return origin2D.x;
        case 1:
            return origin2D.y;
        default:
            ASSERT_NOT_REACHED();
            return 0;
        }
    });
}

static bool isStateValid(const auto& source, const std::optional<GPUOrigin2D>& origin, const GPUExtent3D& copySize, ExceptionCode& errorCode)
{
    using ResultType = bool;
    auto checkedHorizontalDimension = checkedSum<uint32_t>((origin ? dimension(*origin, 0) : 0), dimension(copySize, 0));
    auto checkedVerticalDimension = checkedSum<uint32_t>((origin ? dimension(*origin, 1) : 0), dimension(copySize, 1));
    auto depthDimension = dimension(copySize, 2);
    if (depthDimension > 1 || checkedHorizontalDimension.hasOverflowed() || checkedVerticalDimension.hasOverflowed()) {
        errorCode = ExceptionCode::OperationError;
        return false;
    }

    uint32_t horizontalDimension = checkedHorizontalDimension.value();
    uint32_t verticalDimension = checkedVerticalDimension.value();

    return WTF::switchOn(source,
        [&](const Ref<ImageBitmap>& imageBitmap) -> ResultType {
            if (!imageBitmap->buffer()) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            if (horizontalDimension > imageBitmap->width() || verticalDimension > imageBitmap->height()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            return true;
        },
#if ENABLE(VIDEO) && ENABLE(WEB_CODECS)
        [&](const Ref<ImageData>& imageData) -> ResultType {
            auto width = imageData->width();
            auto height = imageData->height();
            if (width < 0 || height < 0 || horizontalDimension > static_cast<uint32_t>(width) || verticalDimension > static_cast<uint32_t>(height)) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            auto size = width * height;
            if (!size) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            return true;
        },
        [&](const Ref<HTMLImageElement>& imageElement) -> ResultType {
            if (!imageElement->cachedImage()) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            if (horizontalDimension > imageElement->width() || verticalDimension > imageElement->height()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            return true;
        },
        [&](const Ref<HTMLVideoElement>&) -> ResultType {
            return true;
        },
        [&](const Ref<WebCodecsVideoFrame>&) -> ResultType {
            return true;
        },
#endif
        [&](const Ref<HTMLCanvasElement>& canvas) -> ResultType {
            if (!canvas->renderingContext()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            if (canvas->renderingContext()->isPlaceholder()) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            if (horizontalDimension > canvas->width() || verticalDimension > canvas->height()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            return true;
        }
#if ENABLE(OFFSCREEN_CANVAS)
        , [&](const Ref<OffscreenCanvas>& offscreenCanvas) -> ResultType {
            if (offscreenCanvas->isDetached()) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            if (!offscreenCanvas->renderingContext()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            if (offscreenCanvas->renderingContext()->isPlaceholder()) {
                errorCode = ExceptionCode::InvalidStateError;
                return false;
            }
            if (horizontalDimension > offscreenCanvas->width() || verticalDimension > offscreenCanvas->height()) {
                errorCode = ExceptionCode::OperationError;
                return false;
            }
            return true;
        }
#endif
    );
}

static void populdateXYFromOrigin(const GPUOrigin2D& origin2D, uint32_t& x, uint32_t& y)
{
    WTF::switchOn(origin2D, [&](const Vector<GPUIntegerCoordinate>& vector) {
        x = vector.size() ? vector[0] : 0;
        y = vector.size() > 1 ? vector[1] : 0;
    }, [&](const GPUOrigin2DDict& origin2D) {
        x = origin2D.x;
        y = origin2D.y;
    });
}

ExceptionOr<void> GPUQueue::copyExternalImageToTexture(ScriptExecutionContext& context, const GPUImageCopyExternalImage& source, const GPUImageCopyTextureTagged& destination, const GPUExtent3D& copySize)
{
    ExceptionCode outErrorCode;
    if (!isStateValid(source.source, source.origin, copySize, outErrorCode))
        return Exception { outErrorCode, "GPUQueue.copyExternalImageToTexture: External image state is not valid"_s };

    if (!isOriginClean(source.source, context))
        return Exception { ExceptionCode::SecurityError, "GPUQueue.copyExternalImageToTexture: Cross origin external images are not allowed in WebGPU"_s };

    auto backingCopySize = convertToBacking(copySize);

    // When the source is already GPU-resident, hand it to the backing queue: the copy is performed by
    // wrapping the source's IOSurface, or the planes of a decoded video frame, in MTLTextures and
    // rendering into the destination texture, so no pixels are read back and no format conversion
    // happens on the CPU.
    if (auto gpuResidentSource = imageBufferForSource(context, source.source); gpuResidentSource.isGPUResident()) {
        // Drawing into a canvas source is still outstanding here: a 2D context hands back the buffer
        // it is drawing into untouched, and WebGLRenderingContextBase::surfaceBufferToImageBuffer
        // paints the drawing buffer into it *after* flushing it. The backing queue wraps the buffer's
        // IOSurface rather than reading its pixels, so unlike the readback below nothing else forces
        // those commands out. RemoteQueueProxy flushes again for the same reason, because there the
        // source travels by identifier on a stream unordered against the rendering backend's; this
        // call is what covers the in-process backing, which has no proxy to do it.
        if (RefPtr sourceImageBuffer = gpuResidentSource.imageBuffer)
            sourceImageBuffer->flushDrawingContext();
        m_gpu->copyExternalImageToTexture(m_backing, source.convertToBacking(WTF::move(gpuResidentSource.imageBuffer), gpuResidentSource.premultipliedAlpha, WTF::move(gpuResidentSource.videoSource), gpuResidentSource.videoSourceSize), destination.convertToBacking(), backingCopySize);
        return { };
    }

    bool callbackScopeIsSafe { true };
    bool needsYFlip = source.flipY;
    bool needsPremultipliedAlpha = destination.premultipliedAlpha;
    imageBytesForSource(m_gpu.get(), m_backing.get(), source, destination, needsYFlip, needsPremultipliedAlpha, backingCopySize, [&](std::span<const uint8_t> imageBytes, size_t columns, size_t rows) {
        RELEASE_ASSERT(callbackScopeIsSafe);
        auto destinationTexture = destination.texture;
        auto sizeInBytes = imageBytes.size();
        if (!imageBytes.data() || !sizeInBytes || (imageBytes.size() % 4))
            return;

        uint32_t sourceX = 0, sourceY = 0;
        if (source.origin)
            populdateXYFromOrigin(*source.origin, sourceX, sourceY);
#if PLATFORM(COCOA)
        auto [newImageBytes, supportedFormat] = copyToDestinationFormat(PixelBytes { imageBytes }, destination.texture->format(), rows, needsYFlip, needsPremultipliedAlpha, sourceX, sourceY);
#else
        auto [newImageBytes, supportedFormat] = GPUQueueImageBytes { };
#endif
        auto widthInBytes = (!newImageBytes.isEmpty() ? newImageBytes.size() : sizeInBytes) / rows;
        auto channels = widthInBytes / columns;
        GPUImageDataLayout dataLayout { 0, widthInBytes, rows };

        if (source.origin && supportedFormat) {
            if (sourceX || sourceY) {
                RELEASE_ASSERT(!newImageBytes.isEmpty());
                auto copySizeWidth = dimension(copySize, 0);
                auto copySizeHeight = dimension(copySize, 1);
                for (size_t y = 0; y < copySizeHeight; ++y) {
                    auto targetY = !needsYFlip ? (sourceY + y) : (sourceY + (copySizeHeight - 1 - y));
                    for (size_t x = sourceX, x0 = 0; x0 < copySizeWidth; ++x, ++x0) {
                        for (size_t c = 0; c < channels; ++c)
                            newImageBytes[y * widthInBytes + x0 * channels + c] = newImageBytes[targetY * widthInBytes + x * channels + c];
                    }
                }
                needsYFlip = false;
            }
        }

        auto copyDestination = destination.convertToBacking();

        // FIXME: https://bugs.webkit.org/show_bug.cgi?id=263692 - this code should be removed once
        // every source takes the GPU process path above. The sources which still land here are the
        // ones it turns away: an unaccelerated or scaled ImageBuffer, a 10-bit packed surface, a
        // color space beyond sRGB and Display P3, a vector image, and every source at all on a port
        // without IOSurface. Until then a request the CPU converter cannot satisfy is made to fail
        // Metal validation, so that the destination texture is left untouched rather than written
        // with the wrong bytes.
        if (!supportedFormat || !(destinationTexture->usage() & GPUTextureUsage::RENDER_ATTACHMENT))
            copyDestination.mipLevel = INT_MAX;

        m_backing->writeTexture(copyDestination, !newImageBytes.isEmpty() ? newImageBytes.span() : imageBytes, dataLayout.convertToBacking(), backingCopySize);
    });
    callbackScopeIsSafe = false;

    return { };
}

ExceptionOr<void> GPUQueue::drawSnapshotToTexture(const CanvasElementSnapshot& snapshot, const GPUDrawElementImageSource& source, const GPUDrawElementImageDestination& destination)
{
    auto snapshotRect = FloatRect { { }, snapshot.size };
    auto srcRect = snapshotRect;

    bool hasSourceMembers[] = { !!source.sourceX, !!source.sourceY, !!source.sourceWidth, !!source.sourceHeight };
    bool hasAnySourceMember = hasSourceMembers[0] || hasSourceMembers[1] || hasSourceMembers[2] || hasSourceMembers[3];
    bool hasAllSourceMembers = hasSourceMembers[0] && hasSourceMembers[1] && hasSourceMembers[2] && hasSourceMembers[3];

    // Sepcs: If only some of the config members are supplied, generates an INVALID_VALUE error.
    if (hasAnySourceMember && !hasAllSourceMembers)
        return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: sx, sy, swidth and sheight must be all specified or all omitted"_s };

    // Specs: If any supplied numeric member of config is negative, generates an INVALID_VALUE error.
    if (source.sourceX.value_or(0) < 0 || source.sourceY.value_or(0) < 0 || source.sourceWidth.value_or(0) < 0 || source.sourceHeight.value_or(0) < 0)
        return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: config members must not be negative"_s };

    // Sepcs: If config.sx, config.sy, config.swidth, and config.sheight are all supplied, they
    // define the source rectangle of the element image snapshot to render, in CSS pixels.
    if (hasAllSourceMembers) {
        srcRect = {
            *source.sourceX,
            *source.sourceY,
            *source.sourceWidth,
            *source.sourceHeight
        };
    }

    if (!std::isfinite(srcRect.x()) || !std::isfinite(srcRect.y()) || !std::isfinite(srcRect.width()) || !std::isfinite(srcRect.height()))
        return { };

    auto normalizedSrcRect = normalizeRect(intersection(srcRect, snapshotRect));
    if (normalizedSrcRect.isEmpty())
        return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: source rectangle is empty"_s };

    auto dstSize = normalizedSrcRect.size();

    if (destination.size)
        dstSize = FloatSize(dimension(*destination.size, 0), dimension(*destination.size, 1));

    if (dstSize.isEmpty())
        return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: width or height <= 0"_s };

    RefPtr buffer = ImageBuffer::create(dstSize, RenderingMode::Unaccelerated, RenderingPurpose::Unspecified, 1, ColorSpace::SRGB(), PixelFormat::BGRA8);
    if (!buffer)
        return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: failed to create an ImageBuffer"_s };

    {
        auto& context = buffer->context();
        auto scale = dstSize / normalizedSrcRect.size();
        context.translate(-toFloatSize(normalizedSrcRect.location()) * scale);
        context.scale(scale);
        context.drawDisplayList(snapshot.displayList);
    }

    // FIXME: destination.colorSpace is not honored yet; the pixels are always sRGB.
    bool needsPremultipliedAlpha = destination.premultipliedAlpha;
    bool callbackScopeIsSafe { true };
    getImageBytesFromImageBuffer(buffer, needsPremultipliedAlpha, [&](std::span<const uint8_t> imageBytes, size_t columns, size_t rows) {
        RELEASE_ASSERT(callbackScopeIsSafe);
        if (!imageBytes.data() || imageBytes.empty() || (imageBytes.size() % 4))
            return;

        Ref destinationTexture = destination.texture;
#if PLATFORM(COCOA)
        auto [newImageBytes, supportedFormat] = copyToDestinationFormat(PixelBytes { imageBytes }, destinationTexture->format(), rows, false, needsPremultipliedAlpha, 0, 0);
#else
        auto [newImageBytes, supportedFormat] = GPUQueueImageBytes { };
#endif
        auto sizeInBytes = !newImageBytes.isEmpty() ? newImageBytes.size() : imageBytes.size();
        auto widthInBytes = sizeInBytes / rows;
        GPUImageDataLayout dataLayout { 0, widthInBytes, rows };

        auto copyDestination = destination.convertToBacking();

        if (!supportedFormat || !(destinationTexture->usage() & GPUTextureUsage::RENDER_ATTACHMENT))
            copyDestination.mipLevel = INT_MAX;

        WebGPU::Extent3D backingCopySize { static_cast<uint32_t>(columns), static_cast<uint32_t>(rows), 1 };
        m_backing->writeTexture(copyDestination, !newImageBytes.isEmpty() ? newImageBytes.span() : imageBytes, dataLayout.convertToBacking(), backingCopySize);
    });

    callbackScopeIsSafe = false;
    return { };
}

ExceptionOr<void> GPUQueue::drawElementImageToTexture(const GPUDrawElementImageSource& source, const GPUDrawElementImageDestination& destination)
{
    return WTF::switchOn(source.source,
        [&](const Ref<Element>& element) -> ExceptionOr<void> {
            if (RefPtr canvasElement = ancestorsOfType<HTMLCanvasElement>(element.get()).first()) {
                if (auto snapshot = canvasElement->canvasDrawableSnapshot(element))
                    return drawSnapshotToTexture(*snapshot, source, destination);
            }
            return Exception { ExceptionCode::InvalidStateError, "GPUQueue.drawElementImageToTexture: Failed to get a snapshot for a drawableElement"_s };
        },
        [&](const Ref<CanvasElementImage>& elementImage) -> ExceptionOr<void> {
            return drawSnapshotToTexture(elementImage->snapshot(), source, destination);
        }
    );
}

} // namespace WebCore
