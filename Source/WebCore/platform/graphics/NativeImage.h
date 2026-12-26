/*
 * Copyright (C) 2004-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2007-2008 Torch Mobile, Inc.
 * Copyright (C) 2012 Company 100 Inc.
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

#pragma once

#include <WebCore/DecodingOptions.h>
#include <WebCore/FloatRect.h>
#include <WebCore/GainMap.h>
#include <WebCore/ImageTypes.h>
#include <WebCore/PixelFormat.h>
#include <WebCore/PlatformImage.h>
#include <WebCore/RenderingResource.h>
#include <wtf/CheckedRef.h>
#include <wtf/Lock.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/Vector.h>

#if PLATFORM(COCOA)
#include <CoreVideo/CVPixelBuffer.h>
#endif

#if ENABLE(AX_CUSTOM_COLOR_MODE) && USE(CG)
#include <WebCore/IntRectHash.h>
#include <wtf/HashMap.h>
#endif

#if USE(SKIA)
class GrDirectContext;
#endif

#if HAVE(IOSURFACE)
typedef struct __CVBuffer* CVBufferRef;
typedef CVBufferRef CVImageBufferRef;
typedef CVImageBufferRef CVPixelBufferRef;
#endif

namespace WebCore {

class Color;
class ColorSpace;
class FloatRect;
class FragmentedSharedBuffer;
class GraphicsContext;
class IntSize;
class NativeImageBackend;
class NativeImage;
using RefPtrNativeImage = RefPtr<NativeImage>;
class PixelBuffer;
using RefPixelBuffer = Ref<PixelBuffer>;
class ShareableBitmap;
struct ImageOrientation;

using OptionalRefNativeImage = std::optional<Ref<NativeImage>>;
using OptionalColor = std::optional<Color>;
using OptionalGainMap = std::optional<GainMap>;

class SWIFT_PRIVATE_FILEID("WebCore/NativeImage.swift") NativeImage : public ThreadSafeRefCounted<NativeImage>, public CanMakeThreadSafeCheckedPtr<NativeImage> {
    WTF_MAKE_TZONE_ALLOCATED(NativeImage);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(NativeImage);
public:
#if USE(SKIA)
    static WEBCORE_EXPORT RefPtr<NativeImage> create(PlatformImagePtr, std::optional<GainMap>, GrDirectContext* = nullptr);
    static WEBCORE_EXPORT RefPtr<NativeImage> create(PlatformImagePtr, GrDirectContext* = nullptr);
    // Creates a NativeImage that is intended to be drawn once or only few times. Signals the platform to avoid generating any caches for the image.
    static WEBCORE_EXPORT RefPtr<NativeImage> createTransient(PlatformImagePtr, GrDirectContext* = nullptr);
#else
    static WEBCORE_EXPORT RefPtr<NativeImage> create(PlatformImagePtr, std::optional<GainMap>);
    static WEBCORE_EXPORT RefPtr<NativeImage> create(PlatformImagePtr);
    // Creates a NativeImage that is intended to be drawn once or only few times. Signals the platform to avoid generating any caches for the image.
    static WEBCORE_EXPORT RefPtr<NativeImage> createTransient(PlatformImagePtr);
#endif

#if USE(CG)
    WEBCORE_EXPORT static RefPtr<NativeImage> create(RetainPtr<CVPixelBufferRef>, CGImageAlphaInfo, RetainPtr<CGColorSpaceRef>);
    friend WEBCORE_EXPORT CF_RETURNS_RETAINED CGImageRef nativeImageCopyStoredPlatformImage(const NativeImage&);
#endif
    WEBCORE_EXPORT static RefPtr<NativeImage> create(Ref<PixelBuffer>);
    WEBCORE_EXPORT static std::optional<Ref<NativeImage>> create(RefPtr<ShareableBitmap>); // Uses `std::optional<Ref<...>>` to conform to the interface needed by IPC infrastructure.
    WEBCORE_EXPORT static RefPtr<NativeImage> create(FragmentedSharedBuffer&, AlphaOption = AlphaOption::Premultiplied, GammaAndColorProfileOption = GammaAndColorProfileOption::Applied);
    WEBCORE_EXPORT static RefPtr<NativeImage> createFromPlatformResource(StringView name);

    WEBCORE_EXPORT virtual ~NativeImage();

    WEBCORE_EXPORT virtual PlatformImagePtr platformImage() const;
    NODELETE WEBCORE_EXPORT const std::optional<GainMap>& gainMap() const;
    WEBCORE_EXPORT virtual IntSize size() const;
    WEBCORE_EXPORT virtual bool hasAlpha() const;
    WEBCORE_EXPORT size_t sizeInBytes() const;
    std::optional<Color> singlePixelSolidColor() const;
    WEBCORE_EXPORT virtual ColorSpace colorSpace() const;

    WEBCORE_EXPORT RefPtr<ShareableBitmap> toShareableBitmap() const;
    // The pixels are held elsewhere and cannot be read in this process: platformImage() is null, and
    // only a compositor can display the image.
    virtual bool isDisplayOnly() const { return false; }

    // Tightly packed unpremultiplied pixels at the depth they were decoded at.
    struct UnpremultipliedPixels {
        Vector<uint8_t> pixels;
        PixelFormat format { PixelFormat::RGBA8 };
    };
    // Empty pixels when the decoded form cannot be read this way; the caller composites instead.
    WEBCORE_EXPORT UnpremultipliedPixels unpremultipliedPixels() const;
    WEBCORE_EXPORT bool hasHDRContent() const;
    bool hasHDRGainMap() const { return m_gainMap.has_value(); }
    size_t gainMapDataSize() const { return m_gainMap ? CVPixelBufferGetDataSize(m_gainMap->gainMapPixelBuffer.get()) : 0; }
    Headroom baseImageHeadroom() const { return m_baseImageHeadroom; }
    Headroom headroom() const { return m_headroom; }

    RefPtr<NativeImage> rotatedImage(ImageOrientation);

#if ENABLE(AX_CUSTOM_COLOR_MODE) && USE(CG)
    ImagePaintTimeTransformation paintTimeTransformation(std::optional<FloatRect> sourceRect = std::nullopt) const;
#endif

    void clearSubimages();

    WEBCORE_EXPORT void replacePlatformImage(PlatformImagePtr) const;

#if USE(SKIA) || USE(COORDINATED_GRAPHICS)
    uint64_t uniqueID() const;
#endif

#if USE(SKIA)
    GrDirectContext* grContext() const { return m_grContext; }
#endif

    void addObserver(WeakRef<RenderingResourceObserver>&& observer) const
    {
        m_observers.add(WTF::move(observer));
    }

    RenderingResourceIdentifier renderingResourceIdentifier() const
    {
        return m_renderingResourceIdentifier;
    }

protected:
    WEBCORE_EXPORT NativeImage();
#if USE(SKIA)
    WEBCORE_EXPORT NativeImage(PlatformImagePtr&&, std::optional<GainMap>&&, GrDirectContext*);
#else
    WEBCORE_EXPORT NativeImage(PlatformImagePtr&&, std::optional<GainMap>&&);
#endif

    // Takes m_lock itself (to read the image), so the caller must not hold it.
    SWIFT_UNSAFE void computeHeadroom() const WTF_EXCLUDES_LOCK(m_lock);

    mutable Lock m_lock;
    SWIFT_UNSAFE mutable PlatformImagePtr m_platformImage WTF_GUARDED_BY_LOCK(m_lock);
    SWIFT_UNSAFE mutable std::optional<GainMap> m_gainMap;
    SWIFT_UNSAFE mutable Headroom m_baseImageHeadroom { Headroom::None };
    SWIFT_UNSAFE mutable Headroom m_headroom { Headroom::None };
    mutable WeakHashSet<RenderingResourceObserver> m_observers;
#if ENABLE(AX_CUSTOM_COLOR_MODE) && USE(CG)
    SWIFT_UNSAFE mutable std::optional<ImagePaintTimeTransformation> m_paintTimeTransformation WTF_GUARDED_BY_LOCK(m_lock);
    SWIFT_UNSAFE mutable HashMap<IntRect, ImagePaintTimeTransformation> m_subimagePaintTimeTransformations WTF_GUARDED_BY_LOCK(m_lock);
#endif
    RenderingResourceIdentifier m_renderingResourceIdentifier { RenderingResourceIdentifier::generate() };
#if USE(SKIA)
    GrDirectContext* m_grContext { nullptr };
#endif
};

#if USE(CG)
// The image the NativeImage holds, read under its lock and retained: not the virtual platformImage(), which a
// subclass overrides. NativeImage.swift reads the image through this, as Swift cannot take it from a RetainPtr.
// FIXME: Remove with NativeImage's RetainPtr<CGImage> members, once Swift can take a RetainPtr.
WEBCORE_EXPORT CF_RETURNS_RETAINED CGImageRef nativeImageCopyStoredPlatformImage(const NativeImage&);
// What the virtual platformImage() answers, retained, for Swift, which cannot take the image out of a RetainPtr.
// FIXME: Remove with the same.
CF_RETURNS_RETAINED CGImageRef nativeImageCopyPlatformImage(const NativeImage&);
// The image of the pixel buffer's bytes in this bitmap info, for NativeImage::create(Ref<PixelBuffer>): its data provider
// owns the buffer. None if the provider cannot be made. Swift cannot make the CGImage without `unsafe`.
RefPtrNativeImage nativeImageOfPixelBufferBytes(RefPixelBuffer, CGBitmapInfo);
#endif

// An engaged optional of a Ref to the image: the C++ helper takes the NativeImage by reference and wraps it.
inline OptionalRefNativeImage makeOptionalRef(NativeImage& image)
{
    return Ref { image };
}

} // namespace WebCore
