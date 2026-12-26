/*
 * Copyright (C) 2020-2025 Apple Inc. All rights reserved.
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
#include "ImageUtilities.h"

#include "ColorSpaceCG.h"
#include "FloatRect.h"
#include "GraphicsContext.h"
#include "ImageBuffer.h"
#include "ImageDecoder.h"
#include "ImageDecoderCG.h"
#include "Logging.h"
#include "MIMETypeRegistry.h"
#include "NativeImage.h"
#include "PixelBuffer.h"
#include "UTIRegistry.h"
#include "UTIUtilities.h"
#include "WebCore-Swift.h"
#include <CoreFoundation/CoreFoundation.h>
#include <ImageIO/ImageIO.h>
#include <WebCore/ShareableBitmap.h>
#include <wtf/CheckedArithmetic.h>
#include <wtf/CompletionHandler.h>
#include <wtf/CrossThreadCopier.h>
#include <wtf/FileHandle.h>
#include <wtf/FileSystem.h>
#include <wtf/RetainPtr.h>
#include <wtf/ScopedLambda.h>
#include <wtf/RunLoop.h>
#include <wtf/cf/VectorCF.h>
#include <wtf/text/Base64.h>
#include <wtf/text/CString.h>
#include <wtf/text/MakeString.h>

namespace WebCore {

WorkQueue& sharedImageTranscodingQueueSingleton()
{
    static NeverDestroyed<Ref<WorkQueue>> queue(WorkQueue::create("com.apple.WebKit.ImageTranscoding"_s));
    return queue.get();
}

std::pair<String, FileSystem::FileHandle> openTemporaryFileWithDotSuffix(const String& prefix, const String& extension)
{
    return FileSystem::openTemporaryFile(prefix, makeString('.', extension));
}

String mimeTypeForImagePath(const String& path)
{
    return MIMETypeRegistry::mimeTypeForPath(path);
}

void transcodeImagesInBackgroundQueue(Vector<String>&& paths, String&& destinationUTI, String&& destinationExtension, CompletionHandler<void(Vector<String>&&)>&& completion)
{
    ASSERT(isMainThread());
    sharedImageTranscodingQueueSingleton().dispatch([paths = crossThreadCopy(WTF::move(paths)), destinationUTI = WTF::move(destinationUTI).isolatedCopy(), destinationExtension = WTF::move(destinationExtension).isolatedCopy(), completion = WTF::move(completion)]() mutable {
        assertIsCurrent(sharedImageTranscodingQueueSingleton());

        auto replacementPaths = transcodeImages(paths, destinationUTI, destinationExtension);
        ASSERT(paths.size() == replacementPaths.size());

        RunLoop::mainSingleton().dispatch([replacementPaths = crossThreadCopy(WTF::move(replacementPaths)), completion = WTF::move(completion)]() mutable {
            completion(WTF::move(replacementPaths));
        });
    });
}

std::expected<std::pair<String, Vector<IntSize>>, ImageDecodingError> utiAndAvailableSizesFromImageData(std::span<const uint8_t> data)
{
    Ref buffer = SharedBuffer::create(data);
    Ref imageDecoder = ImageDecoderCG::create(buffer.get(), AlphaOption::Premultiplied, GammaAndColorProfileOption::Applied);
    imageDecoder->setData(buffer.get(), true);
    if (imageDecoder->encodedDataStatus() == EncodedDataStatus::Error)
        return makeUnexpected(ImageDecodingError::BadData);

    auto uti = imageDecoder->uti();
    if (!isSupportedImageType(uti))
        return makeUnexpected(ImageDecodingError::UnsupportedType);

    size_t frameCount = imageDecoder->frameCount();
    // Do not support animated image.
    if (imageDecoder->repetitionCount() != RepetitionCountNone && frameCount > 1)
        return makeUnexpected(ImageDecodingError::UnsupportedType);

    Vector<IntSize> sizes(ReserveCapacityTag { }, frameCount);
    for (size_t index = 0; index < frameCount; ++index)
        sizes.append(imageDecoder->frameSizeAtIndex(index));

    return std::make_pair(WTF::move(uti), WTF::move(sizes));
}

std::expected<Vector<std::pair<String, float>>, ImageDecodingError> imageMetadataFromImageData(std::span<const uint8_t> data)
{
    Ref buffer = SharedBuffer::create(data);
    RefPtr imageDecoder = ImageDecoder::create(buffer.get(), { }, AlphaOption::Premultiplied, GammaAndColorProfileOption::Applied);
    if (!imageDecoder)
        return makeUnexpected(ImageDecodingError::UnsupportedType);

    imageDecoder->setData(buffer.get(), true);
    if (imageDecoder->encodedDataStatus() == EncodedDataStatus::Error)
        return makeUnexpected(ImageDecodingError::BadData);

    auto uti = imageDecoder->uti();
    if (!isSupportedImageType(uti))
        return makeUnexpected(ImageDecodingError::UnsupportedType);

    auto primaryFrameIndex = imageDecoder->primaryFrameIndex();

    Vector<std::pair<String, float>> metadata;

    auto size = imageDecoder->frameDensityCorrectedSizeAtIndex(primaryFrameIndex).value_or(imageDecoder->frameSizeAtIndex(primaryFrameIndex));
    if (imageDecoder->frameOrientationAtIndex(primaryFrameIndex).usesWidthAsHeight())
        size = size.transposedSize();
    metadata.append({ kCGImagePropertyPixelWidth, size.width() });
    metadata.append({ kCGImagePropertyPixelHeight, size.height() });

    auto density = imageDecoder->frameDensityAtIndex(primaryFrameIndex);
    metadata.append({ kCGImagePropertyDPIWidth, density.width() });
    metadata.append({ kCGImagePropertyDPIHeight, density.height() });

    auto frameCount = imageDecoder->frameCount();
    metadata.append({ kCGImagePropertyImageCount, frameCount });

    return WTF::move(metadata);
}

using PutBytesCallback = size_t(std::span<const uint8_t>);

static bool encode(CGImageRef image, const String& mimeType, std::optional<double> quality, NOESCAPE const ScopedLambda<PutBytesCallback>& function)
{
    if (!image)
        return false;

    auto destinationUTI = utiFromImageBufferMIMEType(mimeType);
    if (!destinationUTI)
        return false;

    CGDataConsumerCallbacks callbacks {
        [](void* context, const void* buffer, size_t count) -> size_t {
            auto& functor = *static_cast<const ScopedLambda<PutBytesCallback>*>(context);
            return functor(unsafeMakeSpan(static_cast<const uint8_t*>(buffer), count));
        },
        nullptr
    };

    auto consumer = adoptCF(CGDataConsumerCreate(const_cast<ScopedLambda<PutBytesCallback>*>(&function), &callbacks));
    auto destination = adoptCF(CGImageDestinationCreateWithDataConsumer(consumer.get(), destinationUTI.get(), 1, nullptr));

    RetainPtr imageProperties = adoptCF(imagePropertiesForDestinationUTIAndQuality(destinationUTI.get(), quality));
    RetainPtr imageToEncode = image;
    if (CFEqual(destinationUTI.get(), CFSTR("public.png")))
        imageToEncode = adoptCF(createStandardRangeImageForPNGEncoding(image));
    CGImageDestinationAddImage(destination.get(), imageToEncode.get(), imageProperties.get());

    return CGImageDestinationFinalize(destination.get());
}

static bool encode(const PixelBuffer& source, const String& mimeType, std::optional<double> quality, NOESCAPE const ScopedLambda<PutBytesCallback>& function)
{
    ASSERT(MIMETypeRegistry::isSupportedImageMIMETypeForEncoding(mimeType));

    auto destinationUTI = utiFromImageBufferMIMEType(mimeType);

    CGImageAlphaInfo dataAlphaInfo = kCGImageAlphaLast;

    auto data = source.bytes();
    auto dataSize = data.size();

    Vector<uint8_t> premultipliedData;

    if (CFEqual(destinationUTI.get(), adoptCF(jpegUTI()).get())) {
        // FIXME: Use PixelBufferConversion for this once it supports RGBX.

        // JPEGs don't have an alpha channel, so we have to manually composite on top of black.
        if (!premultipliedData.tryReserveCapacity(dataSize))
            return false;

        premultipliedData.grow(dataSize);
        for (size_t i = 0; i < dataSize; i += 4) {
            unsigned alpha = data[i + 3];
            if (alpha != 255) {
                premultipliedData[i + 0] = data[i + 0] * alpha / 255;
                premultipliedData[i + 1] = data[i + 1] * alpha / 255;
                premultipliedData[i + 2] = data[i + 2] * alpha / 255;
            } else {
                premultipliedData[i + 0] = data[i + 0];
                premultipliedData[i + 1] = data[i + 1];
                premultipliedData[i + 2] = data[i + 2];
            }
        }

        dataAlphaInfo = kCGImageAlphaNoneSkipLast; // Ignore the alpha channel.
        data = premultipliedData.mutableSpan();
    }

    verifyImageBufferIsBigEnough(data);

    auto dataProvider = adoptCF(CGDataProviderCreateWithData(nullptr, data.data(), dataSize, nullptr));
    if (!dataProvider)
        return false;

    auto imageSize = source.size();
    auto image = adoptCF(CGImageCreate(imageSize.width(), imageSize.height(), 8, 32, 4 * imageSize.width(), protect(source.format().colorSpace.platformColorSpace()).get(), static_cast<uint32_t>(kCGBitmapByteOrderDefault) | static_cast<uint32_t>(dataAlphaInfo), dataProvider.get(), 0, false, kCGRenderingIntentDefault));

    return encode(image.get(), mimeType, quality, function);
}

template<typename Source> static Vector<uint8_t> encodeToVector(Source&& source, const String& mimeType, std::optional<double> quality)
{
    Vector<uint8_t> result;

    bool success = encode(std::forward<Source>(source), mimeType, quality, [&] (std::span<const uint8_t> data) {
        result.append(data);
        return data.size();
    });
    if (!success)
        return { };

    return result;
}

Vector<uint8_t> encodeData(CGImageRef image, String mimeType, std::optional<double> quality)
{
    // FIXME(https://bugs.webkit.org/show_bug.cgi?id=308704): The encoding should take in background color and not use drawing,
    // so we would not need to create the temp NativeImage.
    return encodeData(NativeImage::create(image), mimeType, quality);
}

Vector<uint8_t> encodeData(const PixelBuffer& pixelBuffer, String mimeType, std::optional<double> quality)
{
    return encodeToVector(pixelBuffer, mimeType, quality);
}

String encodeDataURL(CGImageRef image, String mimeType, std::optional<double> quality)
{
    // FIXME(https://bugs.webkit.org/show_bug.cgi?id=308704): The encoding should take in background color and not use drawing,
    // so we would not need to create the temp NativeImage.
    return encodeDataURL(NativeImage::create(image), mimeType, quality);
}

String encodeDataURL(const PixelBuffer& pixelBuffer, String mimeType, std::optional<double> quality)
{
    auto encodedData = encodeToVector(pixelBuffer, mimeType, quality);
    if (encodedData.isEmpty())
        return "data:,"_s;
    return makeString("data:"_s, mimeType, ";base64,"_s, base64Encoded(encodedData));
}

Vector<uint8_t> platformEncodeData(const NativeImage& image, String mimeType, std::optional<double> quality)
{
    return encodeToVector(image.platformImage().get(), mimeType, quality);
}

} // namespace WebCore
