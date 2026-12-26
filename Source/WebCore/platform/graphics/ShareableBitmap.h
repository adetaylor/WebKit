/*
 * Copyright (C) 2010-2026 Apple Inc. All rights reserved.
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

#include <WebCore/ColorSpace.h>
#include <WebCore/CopyImageOptions.h>
#include <WebCore/ImageTypes.h>
#include <WebCore/IntRect.h>
#include <WebCore/NativeImage.h>
#include <WebCore/PixelFormat.h>
#include <WebCore/PlatformImage.h>
#include <WebCore/SharedMemory.h>
#include <wtf/ArgumentCoder.h>
#include <wtf/DebugHeap.h>
#include <wtf/ExportMacros.h>
#include <wtf/RefCountable.h>
#include <wtf/RefPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>

#if USE(SKIA)
#include <skia/core/SkImageInfo.h>
WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_BEGIN
#include <skia/core/SkSurface.h>
WTF_IGNORE_WARNINGS_IN_THIRD_PARTY_CODE_END
#endif

#if USE(CG)
#include <WebCore/ShareableGainMap.h>
#endif

namespace WebCore {

class GraphicsContext;
class NativeImage;
struct ShareableBitmapGeometry;

inline constexpr auto unspecifiedPixelFormat = std::optional<PixelFormat> { };
inline constexpr auto defaultCopyOnWrite = SharedMemory::CopyOnWrite::No;

class ShareableBitmapConfiguration {
public:
    ShareableBitmapConfiguration() = default;
    explicit ShareableBitmapConfiguration(const ShareableBitmapConfiguration&) = default;
    ShareableBitmapConfiguration(ShareableBitmapConfiguration&&) = default;

    WEBCORE_EXPORT ShareableBitmapConfiguration(const IntSize&, const ColorSpace& = ColorSpace::SRGB(), std::optional<PixelFormat> = unspecifiedPixelFormat, Headroom = Headroom::None, bool isOpaque = false);
#if USE(CG)
    ShareableBitmapConfiguration(const NativeImage&);
#endif

    ShareableBitmapConfiguration& operator=(ShareableBitmapConfiguration&&) = default;

    IntSize size() const { return m_size; }
    const ColorSpace& colorSpace() const LIFETIME_BOUND { return m_colorSpace; }
    PlatformColorSpaceValue platformColorSpace() const { return colorSpace().platformColorSpace(); }
    PixelFormat pixelFormat() const { return m_pixelFormat; }
    Headroom baseImageHeadroom() const { return m_baseImageHeadroom; }
    bool isOpaque() const { return m_isOpaque; }

    unsigned bitsPerComponent() const { ASSERT(!m_bitsPerComponent.hasOverflowed()); return m_bitsPerComponent; }
    unsigned bytesPerPixel() const { ASSERT(!m_bytesPerPixel.hasOverflowed()); return m_bytesPerPixel; }
    unsigned bytesPerRow() const { ASSERT(!m_bytesPerRow.hasOverflowed()); return m_bytesPerRow; }
#if USE(CG)
    CGBitmapInfo bitmapInfo() const { return m_bitmapInfo; }
    std::optional<ShareableGainMap> shareableGainMap() const { return m_shareableGainMap; }
#endif
#if USE(SKIA)
    const SkImageInfo& imageInfo() const LIFETIME_BOUND { return m_imageInfo; }
#endif

    WEBCORE_EXPORT CheckedUint32 LEGACY_NODELETE sizeInBytes() const;
    ShareableBitmapGeometry LEGACY_NODELETE layoutGeometry() const;

    WEBCORE_EXPORT static CheckedUint32 calculateBytesPerRow(const IntSize&, PixelFormat, const ColorSpace&);
    WEBCORE_EXPORT static CheckedUint32 calculateSizeInBytes(const IntSize&, PixelFormat, const ColorSpace&);

private:
    friend struct IPC::ArgumentCoder<ShareableBitmapConfiguration>;
    WEBCORE_EXPORT ShareableBitmapConfiguration(const IntSize&, const ColorSpace&, PixelFormat, Headroom, bool isOpaque, unsigned bitsPerComponent, unsigned bytesPerPixel, unsigned bytesPerRow
#if USE(CG)
        , CGBitmapInfo
        , std::optional<ShareableGainMap>&&
#endif
    );

    static ColorSpace validateColorSpace(const ColorSpace&);

    IntSize m_size;
    ColorSpace m_colorSpace { ColorSpace::SRGB() };
    PixelFormat m_pixelFormat { PixelFormat::RGBA8 };
    Headroom m_baseImageHeadroom { Headroom::None };
    bool m_isOpaque { false };

    CheckedUint32 m_bitsPerComponent;
    CheckedUint32 m_bytesPerPixel;
    CheckedUint32 m_bytesPerRow;
#if USE(CG)
    CGBitmapInfo m_bitmapInfo { 0 };
    std::optional<ShareableGainMap> m_shareableGainMap;
#endif
#if USE(SKIA)
    SkImageInfo m_imageInfo;
#endif
};

class SWIFT_PRIVATE_FILEID("WebCore/ShareableBitmapCG.swift") ShareableBitmapHandle  {
public:
    ShareableBitmapHandle(ShareableBitmapHandle&&) = default;
    explicit ShareableBitmapHandle(const ShareableBitmapHandle&) = default;
    WEBCORE_EXPORT ShareableBitmapHandle(SharedMemory::Handle&&, const ShareableBitmapConfiguration&);

    ShareableBitmapHandle& operator=(ShareableBitmapHandle&&) = default;

    SharedMemory::Handle& handle() LIFETIME_BOUND { return m_handle; }
    // For Swift, which can't move out of the reference handle() returns.
    SharedMemory::Handle takeHandle() { return WTF::move(m_handle); }

    // Take ownership of the memory for process memory accounting purposes.
    WEBCORE_EXPORT void takeOwnershipOfMemory(MemoryLedger) const;
    // Transfer ownership of the memory for process memory accounting purposes.
    WEBCORE_EXPORT void setOwnershipOfMemory(const ProcessIdentity&, MemoryLedger) const;

private:
    friend struct IPC::ArgumentCoder<ShareableBitmapHandle>;
    friend class ShareableBitmap;

    SharedMemory::Handle m_handle;
    ShareableBitmapConfiguration m_configuration;
};

class ShareableBitmap;
using ShareableBitmapHandleArgument = WTF::MoveOnlyArgument<ShareableBitmapHandle>;
using OptionalShareableBitmapHandleArgument = WTF::MoveOnlyArgument<std::optional<ShareableBitmapHandle>>;
using RefPtrShareableBitmap = RefPtr<ShareableBitmap>;
using RefPtrSharedMemory = RefPtr<SharedMemory>;
using RefSharedMemory = Ref<SharedMemory>;

// With Core Graphics, the drawing into the pixels and the images of them are ShareableBitmapCore's (ShareableBitmapCG.swift).
class SWIFT_PRIVATE_FILEID("WebCore/ShareableBitmapCG.swift") ShareableBitmap : public ThreadSafeRefCounted<ShareableBitmap> {
public:
    using Handle = ShareableBitmapHandle;
#if USE(CG)
    WEBCORE_EXPORT ~ShareableBitmap();
#endif

    // Create a shareable bitmap whose backing memory can be shared with another process.
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> create(const ShareableBitmapConfiguration&);

    // Create a shareable bitmap from an already existing shared memory block.
    NODELETE WEBCORE_EXPORT static RefPtr<ShareableBitmap> create(const ShareableBitmapConfiguration&, Ref<SharedMemory>&&);

    // Create a shareable bitmap from a NativeImage.
#if USE(CG)
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> createFromImagePixels(const NativeImage&);
    // Call-only helper of createFromImagePixels (ShareableBitmapCG.swift): a bitmap of the image's geometry over a copy of
    // the pixels, none if there is no shared memory. The constructor is private, and allocating and constructing is C++'s.
    static RefPtr<ShareableBitmap> createFromCopiedImagePixels(const NativeImage&, CFDataRef);
#endif
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> createFromImageDraw(const NativeImage&, const ColorSpace&);
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> createFromImageDraw(const NativeImage&, const ColorSpace&, const IntSize&);
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> createFromImageDraw(const NativeImage&, const ColorSpace&, const IntSize& destinationSize, const IntSize& sourceSize);

    // Create a shareable bitmap from a handle.
    WEBCORE_EXPORT static RefPtr<ShareableBitmap> create(ShareableBitmapHandleArgument, SharedMemory::Protection = SharedMemory::Protection::ReadWrite, SharedMemory::CopyOnWrite = defaultCopyOnWrite);

    // Create a shareable bitmap from a ReadOnly handle.
    WEBCORE_EXPORT static std::optional<Ref<ShareableBitmap>> createReadOnly(OptionalShareableBitmapHandleArgument);

    WEBCORE_EXPORT std::optional<Handle> createHandle(SharedMemory::Protection = SharedMemory::Protection::ReadWrite) const;

    // Create a ReadOnly handle.
    WEBCORE_EXPORT std::optional<Handle> createReadOnlyHandle() const;

    WEBCORE_EXPORT void setOwnershipOfMemory(const ProcessIdentity&);

    IntSize size() const { return m_configuration.size(); }
    IntRect bounds() const { return IntRect(IntPoint(), size()); }

    NODELETE WEBCORE_EXPORT std::span<const uint8_t> span() const LIFETIME_BOUND;
    NODELETE WEBCORE_EXPORT std::span<uint8_t> mutableSpan() LIFETIME_BOUND;
    size_t bytesPerRow() const { return m_configuration.bytesPerRow(); }
    size_t sizeInBytes() const { return m_configuration.sizeInBytes(); }
    const ColorSpace& colorSpace() const LIFETIME_BOUND { return m_configuration.colorSpace(); }
    PixelFormat pixelFormat() const { return m_configuration.pixelFormat(); }
    // A copy, so that Swift reads the configuration without a reference into the bitmap.
    ShareableBitmapConfiguration configurationValue() const { return ShareableBitmapConfiguration(m_configuration); }
    ColorSpace colorSpaceValue() const { return m_configuration.colorSpace(); }

    // Create a graphics context that can be used to paint into the backing store.
    WEBCORE_EXPORT std::unique_ptr<GraphicsContext> createGraphicsContext();

    // Paint the backing store into the given context.
    WEBCORE_EXPORT void paint(GraphicsContext&, const IntPoint& destination, const IntRect& source);
    WEBCORE_EXPORT void paint(GraphicsContext&, float scaleFactor, const IntPoint& destination, const IntRect& source);

    // This creates a native image that directly references the shared bitmap data.
    // This is only safe to use when we know that the contents of the shareable bitmap won't change.
    WEBCORE_EXPORT RefPtrNativeImage createNativeImage();

    WEBCORE_EXPORT PlatformImagePtr createBasePlatformImage(BackingStoreCopy = CopyBackingStore, ShouldInterpolate = ShouldInterpolate::No);

    WEBCORE_EXPORT PlatformImagePtr createPlatformImage(BackingStoreCopy = CopyBackingStore, ShouldInterpolate = ShouldInterpolate::No);

#if USE(CAIRO)
    // This creates a surface that directly references the shared bitmap data.
    // This is only safe to use when we know that the contents of the shareable bitmap won't change.
    WEBCORE_EXPORT RefPtr<cairo_surface_t> createPersistentCairoSurface();
    WEBCORE_EXPORT RefPtr<cairo_surface_t> createCairoSurface();
#endif

#if USE(SKIA)
    WEBCORE_EXPORT sk_sp<SkSurface> createSurface();
#endif

private:
    ShareableBitmap(const ShareableBitmapConfiguration&, Ref<SharedMemory>&&);


#if USE(CAIRO)
    static void releaseSurfaceData(void* typelessBitmap);
#endif

    // Unavailable in Swift, which would write them through the file id: size(), bytesPerRow(), sizeInBytes() and the Swift
    // state rely on the configuration fitting the memory, which only create() checks.
    ShareableBitmapConfiguration m_configuration SWIFT_UNAVAILABLE_IN_SWIFT;
    const Ref<SharedMemory> m_sharedMemory SWIFT_UNAVAILABLE_IN_SWIFT;
#if USE(CG)
    friend class ImageBufferSurface;

    std::optional<SharedMemoryHandle> m_ownershipHandle;

    // Implemented in ShareableBitmapCG.swift. m_swiftState is a +1 reference to the ShareableBitmapCore, and the context and
    // the image are +1 references, which the caller adopts.
    static uintptr_t createSwiftState(SharedMemory&, int width, int height, CGColorSpaceRef, uint32_t bitsPerComponent, uint32_t bytesPerPixel, uint32_t bytesPerRow, uint32_t bitmapInfo, float headroom, uint32_t sizeInBytes);
    // Unsafe in Swift: each takes a state that createSwiftState() made and that destroySwiftState() has not released.
    SWIFT_UNSAFE static void destroySwiftState(uintptr_t);
    SWIFT_UNSAFE static CGContextRef swiftCreateCGContext(uintptr_t);
    SWIFT_UNSAFE static CGImageRef swiftCreateBasePlatformImage(uintptr_t, bool copyBackingStore, bool shouldInterpolate);
    // Implemented in ShareableBitmapCG.swift; the paint overloads forward to it with the context's CGContext.
    void swiftPaint(CGContextRef, float scaleFactor, IntPoint destination, IntRect source);

    // Unsafe in Swift, which reads it to borrow the core and would write it through the file id.
    SWIFT_UNSAFE const uintptr_t m_swiftState;
#endif
};

#if USE(CG)
// Call-only helpers of ShareableBitmap's Swift members (ShareableBitmapCG.swift): each is C++ that the Swift members call.
// The data of the image's data provider, which Core Graphics can raise an Objective-C exception copying (logged, then none).
CF_RETURNS_RETAINED CFDataRef shareableBitmapCopyProviderDataCatchingException(const NativeImage&, CGDataProviderRef);
// Log that the image and its data provider disagree about how many bytes are in the pixels buffer.
void shareableBitmapLogImagePixelsMismatch(const NativeImage&, size_t providerByteCount);
// The geometry of a bitmap of the image's own pixels.
ShareableBitmapGeometry shareableBitmapImageGeometry(const NativeImage&);
// The bitmap's image, with its gain map: PlatformImagePtr, a RetainPtr, which Swift cannot read.
CF_RETURNS_RETAINED CGImageRef shareableBitmapCopyPlatformImage(ShareableBitmap&);
#endif

} // namespace WebCore
