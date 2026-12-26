/*
 * Copyright (C) 2006 Nikolas Zimmermann <zimmermann@kde.org>
 * Copyright (C) 2007-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2010 Torch Mobile (Beijing) Co. Ltd. All rights reserved.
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

#include <WebCore/AffineTransform.h>
#include <WebCore/ImageBufferAllocator.h>
#include <WebCore/ImageBufferBackend.h>
#include <WebCore/ImageBufferFormat.h>
#include <WebCore/ImageBufferParameters.h>
#include <WebCore/ImageBufferTransferIdentifier.h>
#include <WebCore/PlatformScreen.h>
#include <WebCore/ProcessIdentity.h>
#include <WebCore/RenderingMode.h>
#include <WebCore/RenderingResourceIdentifier.h>
#include <wtf/Function.h>
#include <wtf/OptionSet.h>
#include <wtf/RefCountable.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/ThreadSafeWeakPtr.h>

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
#include <WebCore/DynamicContentScalingResourceCache.h>
#endif

#if HAVE(IOSURFACE)
#include <WebCore/IOSurface.h>
#include <WebCore/IOSurfacePool.h>
#endif

#if USE(SKIA)
class SkSurface;
#endif

namespace WTF {
class TextStream;
}

namespace WebCore {

using OptionalFloatSize = std::optional<FloatSize>;
using FloatSizePair = std::pair<FloatSize, FloatSize>;
using RefPtrGraphicsLayerContentsDisplayDelegate = RefPtr<GraphicsLayerContentsDisplayDelegate>;

class BifurcatedGraphicsContext;
class DynamicContentScalingDisplayList;
class Filter;
class GLFence;
class GraphicsClient;
class ScriptExecutionContext;
class SerializedImageBuffer;

// The parameter of a function that Swift implements and that consumes a SerializedImageBuffer.
using SerializedImageBufferUniquePtrArgument = WTF::MoveOnlyArgument<std::unique_ptr<SerializedImageBuffer>>;

struct ImageBufferCreationContext {
#if HAVE(IOSURFACE)
    RefPtr<IOSurfacePool> surfacePool;
    PlatformDisplayID displayID { 0 };
    bool useIOSurfaceWebKitBehavior { false };
#endif
#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    DynamicContentScalingResourceCache dynamicContentScalingResourceCache;
#endif
    ProcessIdentity resourceOwner;

    ImageBufferCreationContext() = default;
};

// Names a SerializedImageBuffer that is crossing a process boundary. The pixels stay where they
// already are, since no web process is necessarily able to map them.
struct ImageBufferTransferHandle {
    ImageBufferTransferIdentifier identifier;
    ImageBufferParameters parameters;
    RenderingMode renderingMode;
    size_t memoryCost;
};

// An ImageBufferTransferHandle that may be absent, with its own flag, for the Swift implementations that return one: a
// std::optional returned from a Swift implementation can arrive with the wrong engaged flag.
// The handle means something only when hasValue is set.
struct ImageBufferTransferHandleOrNone {
    // A UUID has no empty value to name (its default constructor is private) and nor does a ColorSpace, so the absent
    // one holds a new identifier and sRGB, which nothing reads.
    static ImageBufferTransferHandleOrNone none() { return { { ImageBufferTransferIdentifier::createVersion4(), { { }, 1, ColorSpace::SRGB(), { }, { } }, RenderingMode::Unaccelerated, 0 }, false }; }

    std::optional<ImageBufferTransferHandle> toOptional() const
    {
        if (!hasValue)
            return std::nullopt;
        return handle;
    }

    ImageBufferTransferHandle handle;
    bool hasValue;
};

class SWIFT_PRIVATE_FILEID("WebCore/ImageBuffer.swift") ImageBuffer : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<ImageBuffer> {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(ImageBuffer, WEBCORE_EXPORT);
public:
    using Parameters = ImageBufferParameters;

    SWIFT_SAFE static RefPtr<ImageBuffer> create(const FloatSize& size, RenderingMode mode, RenderingPurpose purpose, float resolutionScale, const ColorSpace& colorSpace, PixelFormat bufferFormat, GraphicsClient* client = nullptr)
    {
        return create(size, mode, purpose, resolutionScale, colorSpace, ImageBufferFormat { bufferFormat }, client);
    }

    WEBCORE_EXPORT static RefPtr<ImageBuffer> create(const FloatSize&, RenderingMode, RenderingPurpose, float resolutionScale, const ColorSpace&, ImageBufferFormat, GraphicsClient* = nullptr);

    // Claims a buffer another process handed to this one. Null only when this process has no
    // rendering backend to claim into; an unsatisfiable claim is caught on the far side instead.
    WEBCORE_EXPORT static RefPtr<ImageBuffer> createFromTransferHandle(ImageBufferTransferHandle, GraphicsClient*);

    template<typename BackendType, typename ImageBufferType = ImageBuffer, typename... Arguments>
    static RefPtr<ImageBufferType> create(const FloatSize& size, float resolutionScale, const ColorSpace& colorSpace, ImageBufferFormat bufferFormat, RenderingPurpose purpose, const ImageBufferCreationContext& creationContext, Arguments&&... arguments)
    {
        Parameters parameters { size, resolutionScale, colorSpace, bufferFormat, purpose };
        auto backend = BackendType::create(parameters, creationContext);
        if (!backend)
            return nullptr;
        return create<ImageBufferType>(parameters, creationContext, WTF::move(backend), std::forward<Arguments>(arguments)...);
    }

    // The backend is the source of the buffer's rendering mode, base transform and
    // memory cost, so it has to be constructed before the buffer.
    template<typename ImageBufferType = ImageBuffer, typename... Arguments>
    static RefPtr<ImageBufferType> create(Parameters parameters, const WebCore::ImageBufferCreationContext& creationContext, std::unique_ptr<ImageBufferBackend>&& backend, Arguments&&... arguments)
    {
        ASSERT(backend);
        return adoptRef(new ImageBufferType(parameters, creationContext, WTF::move(backend), std::forward<Arguments>(arguments)...));
    }

    WEBCORE_EXPORT virtual ~ImageBuffer();

    WEBCORE_EXPORT static IntSize calculateBackendSize(FloatSize logicalSize, float resolutionScale);

    // Supported get, putPixelBuffer formats.
    NODELETE WEBCORE_EXPORT static bool supportedPixelBufferFormats(PixelFormat);

    // These functions are used when clamping the ImageBuffer which is created for filter, masker or clipper.
    WEBCORE_EXPORT static bool sizeNeedsClamping(FloatSize);
    static OptionalFloatSize sizeNeedsClamping(FloatSize, FloatSize scale);
    NODELETE WEBCORE_EXPORT static FloatSize clampedSize(FloatSize);
    NODELETE static FloatSizePair clampedSize(FloatSize, FloatSize scale);
    NODELETE WEBCORE_EXPORT static FloatRect clampedRect(FloatRect);

    WEBCORE_EXPORT RefPtr<ImageBuffer> clone() const;

    WEBCORE_EXPORT virtual GraphicsContext& context() const;

    WEBCORE_EXPORT virtual void flushDrawingContext();
    WEBCORE_EXPORT virtual bool flushDrawingContextAsync();

    WEBCORE_EXPORT virtual void submitDrawingCommands();

    WEBCORE_EXPORT virtual void prepareForDisplay();

    WEBCORE_EXPORT IntSize backendSize() const;

    WEBCORE_EXPORT virtual std::optional<RenderingMode> getEffectiveRenderingModeForTesting() const;
    // Public for Swift's calls, which hold it through checked-pointer counters: the release of a replaced backend's
    // reference traps, so Swift ends it before ensureBackendHandle(). Not LIFETIME_BOUND, which Swift cannot express
    // on a class and would make every Swift call unsafe (rdar://193769594).
    ImageBufferBackend* backend() const { return m_backend.get(); }
    bool hasBackend() const { return !!backend(); }

    WEBCORE_EXPORT void transferToNewContext(ImageBufferCreationContext);

    RenderingResourceIdentifier renderingResourceIdentifier() const { return m_renderingResourceIdentifier; }

    FloatSize logicalSize() const { return m_parameters.logicalSize; }
    IntSize truncatedLogicalSize() const { return IntSize(m_parameters.logicalSize); } // You probably should be calling logicalSize() instead.
    float resolutionScale() const { return m_parameters.resolutionScale; }
    ColorSpace colorSpace() const { return m_parameters.colorSpace; }

    RenderingPurpose renderingPurpose() const { return m_parameters.purpose; }
    PixelFormat pixelFormat() const { return m_parameters.bufferFormat.pixelFormat; }
    const Parameters& parameters() const LIFETIME_BOUND { return m_parameters; }

    RenderingMode renderingMode() const { return m_backend->renderingMode(); }
    AffineTransform baseTransform() const { return m_backend->baseTransform(); }
    size_t memoryCost() const { return m_backend->memoryCost(); }

    // Returns NativeImage of the current drawing results. Results in an immutable copy of the current back buffer.
    WEBCORE_EXPORT virtual RefPtr<NativeImage> copyNativeImage() const;

    // Returns NativeImage referencing the back buffer. Changes to ImageBuffer might be reflected to the NativeImage.
    // Useful when caller can guarantee the use of the NativeImage ends "immediately", before the next draw to this ImageBuffer.
    WEBCORE_EXPORT virtual RefPtr<NativeImage> createNativeImageReference() const;
    WEBCORE_EXPORT virtual bool isRemoteImageBufferProxy() const;

#if HAVE(IOSURFACE)
    WEBCORE_EXPORT IOSurface* surface();
#endif

#if USE(CAIRO)
    WEBCORE_EXPORT RefPtr<cairo_surface_t> createCairoSurface();
#endif

#if USE(SKIA)
    SkSurface* surface() const;
#endif

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    WEBCORE_EXPORT virtual std::optional<DynamicContentScalingDisplayList> dynamicContentScalingDisplayList();
#endif

    WEBCORE_EXPORT virtual RefPtr<GraphicsLayerContentsDisplayDelegate> layerContentsDisplayDelegate();
    WEBCORE_EXPORT virtual void releaseLayerContentsDisplayDelegate();

    // Returns NativeImage of the current drawing results. Results in an immutable copy of the current back buffer.
    // Caller is responsible for ensuring that the passed reference is the only reference to the ImageBuffer.
    // Has better performance than:
    //     RefPtr<ImageBuffer> buffer = ..;
    //     ASSERT(buffer.hasOneRef());
    //     auto nativeImage = buffer.copyNativeImage();
    //     buffer = nullptr;
    SWIFT_UNSAFE WEBCORE_EXPORT static RefPtr<NativeImage> sinkIntoNativeImage(RefPtr<ImageBuffer>);
    SWIFT_UNSAFE WEBCORE_EXPORT static RefPtr<ImageBuffer> sinkIntoBufferForDifferentThread(RefPtr<ImageBuffer>);
    SWIFT_UNSAFE WEBCORE_EXPORT static std::unique_ptr<SerializedImageBuffer> sinkIntoSerializedImageBuffer(RefPtr<ImageBuffer>);

    WEBCORE_EXPORT virtual void convertToLuminanceMask();
    WEBCORE_EXPORT virtual void transformToColorSpace(ColorSpace newColorSpace);

    WEBCORE_EXPORT virtual RefPtr<PixelBuffer> getPixelBuffer(const PixelBufferFormat& outputFormat, const IntRect& srcRect, const ImageBufferAllocator& = ImageBufferAllocator::defaultAllocator()) const;
    WEBCORE_EXPORT virtual void putPixelBuffer(const PixelBufferSourceView&, const IntRect& srcRect, const IntPoint& destPoint = { }, AlphaPremultiplication destFormat = AlphaPremultiplication::Premultiplied);

    WEBCORE_EXPORT bool isInUse() const;
    SWIFT_UNSAFE WEBCORE_EXPORT virtual void releaseGraphicsContext();
    WEBCORE_EXPORT virtual bool hasGraphicsContext() const;
    WEBCORE_EXPORT bool setVolatile();
    WEBCORE_EXPORT SetNonVolatileResult setNonVolatile();
    bool takeForcedPurgeForTesting() { return std::exchange(m_hasForcedPurgeForTesting, false); } // For setNonVolatile().
    WEBCORE_EXPORT VolatilityState volatilityState() const;
    WEBCORE_EXPORT void setVolatilityState(VolatilityState);
    SWIFT_UNSAFE WEBCORE_EXPORT void setVolatileAndPurgeForTesting();
    WEBCORE_EXPORT virtual std::unique_ptr<ThreadSafeImageBufferFlusher> createFlusher();

    WEBCORE_EXPORT virtual String debugDescription() const;

    WEBCORE_EXPORT virtual ImageBufferBackendSharing* toBackendSharing();

protected:
    WEBCORE_EXPORT ImageBuffer(ImageBufferParameters, const WebCore::ImageBufferCreationContext&, std::unique_ptr<ImageBufferBackend>&&, RenderingResourceIdentifier = RenderingResourceIdentifier::generate());

    SWIFT_UNSAFE WEBCORE_EXPORT virtual RefPtr<NativeImage> sinkIntoNativeImage();
    SWIFT_UNSAFE WEBCORE_EXPORT virtual RefPtr<ImageBuffer> sinkIntoBufferForDifferentThread();
    SWIFT_UNSAFE WEBCORE_EXPORT virtual std::unique_ptr<SerializedImageBuffer> sinkIntoSerializedImageBuffer();

    SWIFT_UNSAFE WEBCORE_EXPORT void setBackend(std::unique_ptr<ImageBufferBackend>&&);

    // Unavailable in Swift, which would write them through the file id: the parameters size the backend's memory. Swift
    // records a new color space through setParametersColorSpace().
    SWIFT_UNAVAILABLE_IN_SWIFT Parameters m_parameters;
    SWIFT_UNSAFE std::unique_ptr<ImageBufferBackend> m_backend;
    SWIFT_UNAVAILABLE_IN_SWIFT RenderingResourceIdentifier m_renderingResourceIdentifier;
    bool m_hasForcedPurgeForTesting { false };

private:
    // For transformToColorSpace() in ImageBuffer.swift.
    void setParametersColorSpace(const ColorSpace& colorSpace) { m_parameters.colorSpace = colorSpace; }
};

class SWIFT_PRIVATE_FILEID("WebCore/SerializedImageBuffer.swift") SerializedImageBuffer : public CanMakeThreadSafeCheckedPtr<SerializedImageBuffer> {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(SerializedImageBuffer, WEBCORE_EXPORT);
    WTF_MAKE_NONCOPYABLE(SerializedImageBuffer);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(SerializedImageBuffer);
public:

    SerializedImageBuffer() = default;
    virtual ~SerializedImageBuffer() = default;

    virtual size_t memoryCost() const = 0;
    virtual std::unique_ptr<SerializedImageBuffer> clone() const { return nullptr; }

    WEBCORE_EXPORT static RefPtr<ImageBuffer> sinkIntoImageBuffer(SerializedImageBufferUniquePtrArgument, GraphicsClient* = nullptr);

    // Returns nullopt if this kind of buffer cannot cross a process boundary. The buffer is spent
    // either way.
    WEBCORE_EXPORT static std::optional<ImageBufferTransferHandle> sinkIntoTransferHandle(SerializedImageBufferUniquePtrArgument);
    // What sinkIntoTransferHandle() calls, implemented in Swift: a std::optional result of that size does not come back.
    WEBCORE_EXPORT static ImageBufferTransferHandleOrNone sinkIntoTransferHandleOrNone(SerializedImageBufferUniquePtrArgument);
    // What sinkIntoTransferHandleOrNone() passes the pointee to, so that Swift can implement it.
    WEBCORE_EXPORT static ImageBufferTransferHandleOrNone sinkSerializedIntoTransferHandle(SerializedImageBuffer&);

    virtual bool isRemoteSerializedImageBufferProxy() const { return false; }

protected:
    virtual RefPtr<ImageBuffer> sinkIntoImageBuffer() = 0;
    virtual ImageBufferTransferHandleOrNone sinkIntoTransferHandle() { return ImageBufferTransferHandleOrNone::none(); }
} SWIFT_SHARED_REFERENCE(.incrementCheckedPtrCount, .decrementCheckedPtrCount) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

using RefPtrImageBuffer = RefPtr<ImageBuffer>;

#if !USE(SKIA)
// The default serialization of an ImageBuffer just assumes that we can pass it as-is, as long as this is the only reference.
class SWIFT_PRIVATE_FILEID("WebCore/SerializedImageBuffer.swift") DefaultSerializedImageBuffer : public SerializedImageBuffer {
    WTF_MAKE_TZONE_ALLOCATED(DefaultSerializedImageBuffer);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(DefaultSerializedImageBuffer);
public:
    DefaultSerializedImageBuffer(ImageBuffer* image)
        : m_buffer(image)
    {
    }

    // Out of line, so that the vtable has a C++ translation unit: the two functions below are Swift's.
    ~DefaultSerializedImageBuffer() override;
    RefPtrImageBuffer sinkIntoImageBuffer() final;
    size_t memoryCost() const final;
    std::unique_ptr<SerializedImageBuffer> clone() const final;
    RefPtrImageBuffer buffer() const { return m_buffer; }

private:
    const RefPtr<ImageBuffer> m_buffer;
};
#endif

WEBCORE_EXPORT TextStream& operator<<(TextStream&, const ImageBuffer&);

} // namespace WebCore
