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

#if ENABLE(GPU_PROCESS)

#include "GPUProcessConnection.h"
#include "IPCSemaphore.h"
#include "ImageBufferBackendHandle.h"
#include "MarkSurfacesAsVolatileRequestIdentifier.h"
#include "MessageReceiver.h"
#include "MessageSender.h"
#include "RemoteFreeformGradientIdentifier.h"
#include "RemoteGradientIdentifier.h"
#include "RemoteGraphicsContextMessages.h"
#include "RemoteImageBufferProxy.h"
#include "RemoteMeshGradientIdentifier.h"
#include "RemotePathImplIdentifier.h"
#include "RemoteRenderingBackendIdentifier.h"
#include "RemoteRenderingBackendMessages.h"
#include "RemoteResourceCacheProxy.h"
#include "RemoteSerializedImageBufferIdentifier.h"
#include "RenderingUpdateID.h"
#include "StreamClientConnection.h"
#include "ThreadSafeObjectHeap.h"
#include "WorkQueueMessageReceiver.h"
#include <WebCore/FontCustomPlatformData.h>
#include <WebCore/ImageBufferResourceLimits.h>
#include <WebCore/RenderingResourceIdentifier.h>
#include <WebCore/SharedMemory.h>
#include <WebCore/Timer.h>
#include <span>
#include <wtf/Deque.h>
#include <wtf/HashMap.h>
#include <wtf/UniqueRef.h>
#include <wtf/WeakPtr.h>
#include <wtf/WorkQueue.h>

namespace WebCore {

class ColorSpace;
class Filter;
class FloatSize;
class PixelBuffer;

enum class AlphaPremultiplication : uint8_t;
enum class RenderingMode : uint8_t;

namespace ShapeDetection {
enum class BarcodeFormat : uint8_t;
}
}

namespace WebKit {

class ImageBufferSetClient;
class WebPage;
class RemoteSnapshotRecorderProxy;
class RemoteImageBufferProxy;
class RemoteNativeImageProxy;
class RemoteSerializedImageBufferProxy;
class RemoteSharedResourceCacheProxy;
class RemoteLayerBackingStore;
class RemoteImageBufferProxyFlushState;
class RemoteImageBufferSetProxy;

enum class UsesRenderingUpdateBackpressure : bool { No, Yes };

namespace ShapeDetection {
class RemoteBarcodeDetectorProxy;
class RemoteTextDetectorProxy;
class RemoteFaceDetectorProxy;
}

using RefPtrRemoteImageBufferProxy = RefPtr<RemoteImageBufferProxy>;
using RefPtrRemoteNativeImageProxy = RefPtr<RemoteNativeImageProxy>;
using RefPtrShareableBitmap = RefPtr<WebCore::ShareableBitmap>;
using UniqueRemoteSerializedImageBufferProxy = std::unique_ptr<RemoteSerializedImageBufferProxy>;
using UniqueImageBufferBackend = std::unique_ptr<WebCore::ImageBufferBackend>;

// Aliases for the templates Swift cannot spell on RemoteRenderingBackendProxy's members.
using RefPtrIPCConnection = RefPtr<IPC::Connection>;
using RefPtrRemoteImageBufferSetProxy = RefPtr<RemoteImageBufferSetProxy>;
using MarkSurfacesCompletionHandler = CompletionHandler<void(bool)>;
using OptionalSharedMemoryHandle = std::optional<WebCore::SharedMemory::Handle>;
using MarkedBufferSetsVector = Vector<std::pair<ImageBufferSetIdentifier, OptionSet<BufferInSetType>>>;

// The transfer identifier that moveSerializedBufferToTransferHeap() returns, with its own flag, for Swift: a 32-byte
// std::optional returned from a Swift implementation does not come back. Like IdentifierOrNone, the
// identifier means something only when hasValue is set.
struct ImageBufferTransferIdentifierOrNone {
    // A UUID has no empty value to name (its default constructor is private), so the absent one holds a new identifier
    // that nothing reads.
    static ImageBufferTransferIdentifierOrNone none() { return { WebCore::ImageBufferTransferIdentifier::createVersion4(), false }; }

    WebCore::ImageBufferTransferIdentifier identifier;
    bool hasValue;
};

class SWIFT_PRIVATE_FILEID("WebKit/RemoteRenderingBackendProxy.swift") RemoteRenderingBackendProxy
    : public IPC::Connection::Client, public RefCounted<RemoteRenderingBackendProxy>, SerialFunctionDispatcher {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(RemoteRenderingBackendProxy);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(RemoteRenderingBackendProxy);
public:
    static Ref<RemoteRenderingBackendProxy> create(WebPage&);
    static Ref<RemoteRenderingBackendProxy> create(SerialFunctionDispatcher&);

    SWIFT_UNSAFE void ref() const final { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { RefCounted::deref(); }

    ~RemoteRenderingBackendProxy();


    RemoteResourceCacheProxy& remoteResourceCacheProxy() const LIFETIME_BOUND { return m_remoteResourceCacheProxy; }
    RemoteResourceCacheProxy& resourceCacheForSwift() const { return m_remoteResourceCacheProxy; }
    bool destroyGetPixelBufferTimerIsActive() const { return m_destroyGetPixelBufferSharedMemoryTimer.isActive(); }
    void stopDestroyGetPixelBufferTimer() { m_destroyGetPixelBufferSharedMemoryTimer.stop(); }
    static void takeGraphicsOwnership(OptionalSharedMemoryHandle& handle) { handle->takeOwnershipOfMemory(WebCore::MemoryLedger::Graphics); }
    void startDestroyGetPixelBufferTimer() { m_destroyGetPixelBufferSharedMemoryTimer.startOneShot(5_s); }
    static void appendMarkedBufferSet(MarkedBufferSetsVector& vector, ImageBufferSetIdentifier identifier, OptionSet<BufferInSetType> types) { vector.append(std::make_pair(identifier, types)); }

    void transferImageBuffer(std::unique_ptr<RemoteSerializedImageBufferProxy>, WebCore::ImageBuffer&);
    // Implemented in Swift, with createSerializedBuffer() below.
    UniqueRemoteSerializedImageBufferProxy moveToSerializedBuffer(RemoteImageBufferProxy&);
    // The GPU process turns the buffer into the returned NativeImage without copying the pixels. Implemented in Swift, with
    // createNativeImageForSink() and the SinkImageBufferIntoNativeImage sender.
    RefPtrRemoteNativeImageProxy sinkIntoNativeImage(RemoteImageBufferProxy&);
    // Implemented in Swift: createImageBufferForSerialized() then the MoveToImageBuffer sender.
    RefPtrRemoteImageBufferProxy moveToImageBuffer(RemoteSerializedImageBufferProxy&);
    // Implemented in Swift: sends MoveSerializedBufferToTransferHeap and waits for the reply; empty if the send fails.
    ImageBufferTransferIdentifierOrNone moveSerializedBufferToTransferHeap(RemoteSerializedImageBufferProxy&);
    // Implemented in Swift, with createImageBufferForTransfer() below, by value.
    RefPtrRemoteImageBufferProxy takeTransferredBuffer(WebCore::ImageBufferTransferHandle);

    RefPtr<RemoteImageBufferProxy> cachedImageBuffer(const WebCore::ImageBuffer&) const;

    // Implemented in Swift, with makeImageBuffer(), sendCreateImageBuffer() and addImageBuffer().
    RefPtrRemoteImageBufferProxy createImageBuffer(WebCore::FloatSize, WebCore::RenderingMode, WebCore::RenderingPurpose, float resolutionScale, WebCore::ColorSpace, WebCore::ImageBufferFormat);
    // Implemented in Swift, as are the sends below that are not marked as C++.
    void releaseImageBuffer(RemoteImageBufferProxy&);
    bool getPixelBufferForImageBuffer(WebCore::RenderingResourceIdentifier, const WebCore::PixelBufferFormat& destinationFormat, const WebCore::IntRect& srcRect, std::span<uint8_t> result);
    // Returns backing store bitmap for the RemoteNativeImageProxy. Implemented in Swift, with adoptNativeImageBitmapHandle().
    RefPtrShareableBitmap nativeImageBitmap(const RemoteNativeImageProxy&);
    void cacheNativeImage(WebCore::ShareableBitmapHandleArgument, WebCore::RenderingResourceIdentifier);
    // Adopts a shared NativeImage (whose contents the GPU process publishes in the shared resource
    // cache) into this backend's cache, so that drawing it needs no further set up.
    void cacheNativeImageFromSharedNativeImage(RemoteNativeImageProxy&);
    void releaseNativeImage(WebCore::RenderingResourceIdentifier);
    void cachePathImpl(WebCore::PathImpl&, RemotePathImplIdentifier);
    void releasePathImpl(RemotePathImplIdentifier);
    // C++: FontPlatformDataAttributes is an unsafe type to Swift (it holds platform pointers), so a Swift send of it needs
    // an unsafe call. Sends through the send() template.
    void cacheFont(const WebCore::Font::Attributes&, const WebCore::FontPlatformDataAttributes&, std::optional<WebCore::RenderingResourceIdentifier>);
    void releaseFont(WebCore::RenderingResourceIdentifier);
    // Serializes the data in C++, then sendCacheFontCustomPlatformData() sends it.
    void cacheFontCustomPlatformData(Ref<const WebCore::FontCustomPlatformData>&&);
    void releaseFontCustomPlatformData(WebCore::RenderingResourceIdentifier);
    void cacheGradient(const WebCore::Gradient&, RemoteGradientIdentifier);
    void releaseGradient(RemoteGradientIdentifier);
    void cacheFreeformGradient(WebCore::FreeformGradient&, RemoteFreeformGradientIdentifier);
    void releaseFreeformGradient(RemoteFreeformGradientIdentifier);
    void cacheMeshGradient(WebCore::MeshGradient&, RemoteMeshGradientIdentifier);
    void releaseMeshGradient(RemoteMeshGradientIdentifier);
    void cacheFilter(WebCore::Filter&);
    void releaseFilter(WebCore::RenderingResourceIdentifier);
    // C++: records the display list with a stack RemoteDisplayListRecorderProxy, which Swift cannot construct. The two
    // sends around the recording are Swift: sendCreateDisplayListRecorder() and sendSinkDisplayListRecorderIntoDisplayList().
    void cacheDisplayList(RemoteDisplayListIdentifier, const WebCore::DisplayList::DisplayList&);
    void releaseDisplayList(RemoteDisplayListIdentifier);
    void releaseMemory();
    // C++: builds a vector of pairs of identifiers and option sets, and keeps the completion handler only if the send
    // succeeded. Sends through the send() template.
    void markSurfacesVolatile(Vector<std::pair<Ref<RemoteImageBufferSetProxy>, OptionSet<BufferInSetType>>>&&, CompletionHandler<void(bool madeAllVolatile)>&&, bool forcePurge);
    // C++: makes the set and puts it in the table; sendCreateImageBufferSet() sends the message.
    Ref<RemoteImageBufferSetProxy> createImageBufferSet(ImageBufferSetClient&);
    // C++: takes the set out of the table; sendReleaseImageBufferSet() sends the message.
    void releaseImageBufferSet(RemoteImageBufferSetProxy&);
    // C++: an asynchronous reply has no generated sender.
    void getImageBufferResourceLimitsForTesting(CompletionHandler<void(WebCore::ImageBufferResourceLimits)>&&);

    // Implemented in Swift: sends CreateSnapshot and waits for the reply.
    void createSnapshot(RemoteSnapshotIdentifier, WebCore::FrameIdentifier rootFrameIdentifier, WebCore::FloatSize);
    UniqueRef<RemoteSnapshotRecorderProxy> createSnapshotRecorder(const WebCore::FloatRect& initialClip, const WebCore::FloatSize& scale, RemoteSnapshotIdentifier, WebCore::RenderingMode);
    // C++: an asynchronous reply has no generated sender.
    void sinkSnapshotRecorderIntoSnapshotFrame(UniqueRef<RemoteSnapshotRecorderProxy>&&, WebCore::FrameIdentifier, CompletionHandler<void(bool)>&&);

    // C++: the detectors' messages exist only with HAVE(SHAPE_DETECTION_API_IMPLEMENTATION), and each member needs a
    // proxy's identifier(), a member of Identified<>. The reply of supportedBarcodeDetectorBarcodeFormats() is
    // asynchronous and has no generated sender.
    Ref<ShapeDetection::RemoteBarcodeDetectorProxy> createBarcodeDetector(const WebCore::ShapeDetection::BarcodeDetectorOptions&);
    void releaseBarcodeDetector(ShapeDetection::RemoteBarcodeDetectorProxy&);
    void supportedBarcodeDetectorBarcodeFormats(CompletionHandler<void(Vector<WebCore::ShapeDetection::BarcodeFormat>&&)>);
    Ref<ShapeDetection::RemoteFaceDetectorProxy> createFaceDetector(const WebCore::ShapeDetection::FaceDetectorOptions&);
    void releaseFaceDetector(ShapeDetection::RemoteFaceDetectorProxy&);
    Ref<ShapeDetection::RemoteTextDetectorProxy> createTextDetector();
    void releaseTextDetector(ShapeDetection::RemoteTextDetectorProxy&);

#if USE(GRAPHICS_LAYER_WC)
    Function<bool()> flushImageBuffers();
#endif

    struct BufferSet {
        RefPtr<WebCore::ImageBuffer> front;
        RefPtr<WebCore::ImageBuffer> back;
        RefPtr<WebCore::ImageBuffer> secondaryBack;
    };

#if PLATFORM(COCOA)
    struct LayerPrepareBuffersData {
        Ref<RemoteImageBufferSetProxy> bufferSet;
        WebCore::Region dirtyRegion;
        bool supportsPartialRepaint { true };
        bool hasEmptyDirtyRegion { false };
        bool requiresClearedPixels { true };
    };

    NODELETE void startPreparingImageBufferSetsForDisplay();
    // Implemented in Swift, with sendPrepareImageBufferSetsForDisplay() below.
    void endPreparingImageBufferSetsForDisplay();

    // Implemented in Swift.
    void prepareImageBufferSetForDisplay(LayerPrepareBuffersData);
#endif

    void finalizeRenderingUpdate(UsesRenderingUpdateBackpressure);
    void didPaintLayers();

    RenderingUpdateID renderingUpdateID() const { return m_renderingUpdateID; }
    unsigned delayedRenderingUpdateCount() const { return m_renderingUpdateID - m_didRenderingUpdateID; }

    NODELETE RemoteRenderingBackendIdentifier renderingBackendIdentifier() const;

    RemoteRenderingBackendIdentifier ensureBackendCreated();

    bool isGPUProcessConnectionClosed() const { return !m_connection; }

    RefPtr<IPC::StreamClientConnection> connection();
    // The connection of the GPU process connection that connection() was created on.
    RefPtr<IPC::Connection> gpuProcessIPCConnection();
    // Implemented in Swift: does nothing unless the connection is the one this backend is on.
    void gpuProcessConnectionDidClose(IPC::Connection&);

    bool isCurrent() const final;
    Ref<WorkQueue> workQueue() { return m_queue; }

    void didBecomeUnresponsive();

    static constexpr Seconds defaultTimeout = 15_s;

    NODELETE unsigned nativeImageCountForTesting() const;
private:
    explicit RemoteRenderingBackendProxy(SerialFunctionDispatcher&);

    // The two halves of moveToImageBuffer(), private so that only the Swift calls them.
    RefPtrRemoteImageBufferProxy createImageBufferForSerialized(RemoteSerializedImageBufferProxy&);
    // The backend that stands in for a serialized buffer's, or null if there is none. The Swift picks the kind; the
    // helpers make it, in C++ (converting a derived unique_ptr to its base), and test the optional handle.
    static UniqueImageBufferBackend createBackendForSerializedBuffer(WebCore::ImageBufferParameters, WebCore::RenderingMode, OptionalImageBufferBackendHandle);
    static bool hasBackendHandle(const OptionalImageBufferBackendHandle&);
    static UniqueImageBufferBackend createShareableBitmapBackend(const WebCore::ImageBufferParameters&, OptionalImageBufferBackendHandle);
#if HAVE(IOSURFACE)
    static UniqueImageBufferBackend createRemoteIOSurfaceBackend(const WebCore::ImageBufferParameters&);
#endif
    // The sends in this class are Swift, through the senders the generator makes for RemoteRenderingBackend (the
    // CxxStreamSenders attribute): each Swift member returns as the C++ send() did if there is no connection, and
    // otherwise names a failed send in the log and calls didBecomeUnresponsive(). The two C++ halves below write the
    // log lines with IPC::description() and errorAsString(), which return an ASCIILiteral. The first is for
    // a send, with the error it returned; the second is for a synchronous send, which has no error.
    void logSendFailure(IPC::MessageName, IPC::Error) const;
    void logSyncSendFailure(IPC::MessageName) const;
    // The take of a transferred buffer: the first half makes the image buffer for the handle and puts it in the table;
    // takeTransferredBuffer(), which is Swift, sends the message.
    RefPtrRemoteImageBufferProxy createImageBufferForTransfer(const WebCore::ImageBufferTransferHandle&);
    // The send of finalizeRenderingUpdate()'s second half: flushes the connection's batch if there is a connection.
    void flushConnectionBatch();
    // The call of sinkIntoNativeImage(), which is Swift: makes the NativeImage that stands for the buffer's pixels in the
    // GPU process, in the resource cache. It is C++ because the colour space it passes is a platform one.
    RefPtrRemoteNativeImageProxy createNativeImageForSink(RemoteImageBufferProxy&);
    // The calls of gpuProcessConnectionDidClose(), which is Swift. Each does only what its name says.
    // The first has the main run loop tell the web process that its GPU process connection closed, if there is one; the
    // others go through the image buffers and the image buffer sets, in the order of their tables, which they iterate in
    // place, not as a copy.
    void notifyWebProcessOfGPUProcessConnectionClose();
    bool isOnGPUProcessConnection(const IPC::Connection&) const;
    void disconnectImageBuffers();
    void disconnectImageBufferSets();
    void sendCreateImageBuffers();
    void sendCreateImageBufferSets();
    // Sends CreateImageBuffer, or, if this process allocated the backing store, CreateMappableImageBuffer. Swift:
    // the mappable half is sendCreateMappableImageBuffer(), C++, because its handle is a move-only optional of a
    // variant, which Swift cannot unwrap (rdar://155050719); it returns whether it sent the message.
    void sendCreateImageBuffer(RemoteImageBufferProxy&, WebCore::UseLosslessCompression);
    bool sendCreateMappableImageBuffer(RemoteImageBufferProxy&, WebCore::UseLosslessCompression);
    // The sends of createImageBufferSet(), releaseImageBufferSet(), createSerializedBuffer(), cacheFontCustomPlatformData()
    // and cacheDisplayList(), whose other halves are C++ and call these.
    void sendCreateImageBufferSet(RemoteImageBufferSetProxy&);
    void sendReleaseImageBufferSet(ImageBufferSetIdentifier);
    void sendMoveToSerializedBuffer(WebCore::RenderingResourceIdentifier, RemoteSerializedImageBufferIdentifier);
    void sendCacheFontCustomPlatformData(WebCore::FontCustomPlatformSerializedData);
    void sendCreateDisplayListRecorder(RemoteDisplayListRecorderIdentifier);
    void sendSinkDisplayListRecorderIntoDisplayList(RemoteDisplayListRecorderIdentifier, RemoteDisplayListIdentifier);
    // The calls of createImageBuffer(), moveToSerializedBuffer() and nativeImageBitmap(), which are Swift. The first
    // makes the image buffer with the backend the rendering mode calls for (Swift cannot call the template that makes it),
    // or null; the second puts an image buffer in the table of this backend's buffers; the third makes the serialized
    // buffer for an image buffer, which sendMoveToSerializedBuffer() sends; the last makes the bitmap of the handle
    // that nativeImageBitmap() gets in the reply.
    RefPtrRemoteImageBufferProxy makeImageBuffer(WebCore::FloatSize, WebCore::RenderingMode, WebCore::RenderingPurpose, float resolutionScale, WebCore::ColorSpace, WebCore::ImageBufferFormat);
    void addImageBuffer(RemoteImageBufferProxy&);
#if PLATFORM(COCOA)
    // The send of endPreparingImageBufferSetsForDisplay(), which is Swift: sends the buffer sets to prepare, waiting for
    // the reply if needsSync, and marks the sets for display that the GPU process says need it; leaves the list as it is.
    void sendPrepareImageBufferSetsForDisplay(bool needsSync);
#endif
    UniqueRemoteSerializedImageBufferProxy createSerializedBuffer(RemoteImageBufferProxy&);
    RefPtrShareableBitmap adoptNativeImageBitmapHandle(std::optional<WebCore::ShareableBitmap::Handle>&);
    template<typename T, typename U, typename V> auto send(T&& message, ObjectIdentifierGeneric<U, V>);
    template<typename T> auto send(T&& message) { return send(std::forward<T>(message), renderingBackendIdentifier()); }
    template<typename T, typename U, typename V> auto sendSync(T&& message, ObjectIdentifierGeneric<U, V>);
    template<typename T> auto sendSync(T&& message) { return sendSync(std::forward<T>(message), renderingBackendIdentifier()); }
    template<typename T, typename C, typename U, typename V> auto sendWithAsyncReply(T&& message, C&& callback, ObjectIdentifierGeneric<U, V>);
    template<typename T, typename C> auto sendWithAsyncReply(T&& message, C&& callback) { return sendWithAsyncReply(std::forward<T>(message), std::forward<C>(callback), renderingBackendIdentifier()); }

    // IPC::MessageReceiver
    void didReceiveMessage(IPC::Connection&, IPC::Decoder&) override;
    void didReceiveSyncMessage(IPC::Connection&, IPC::Decoder&, UniqueRef<IPC::Encoder>&) override;

    // Connection::Client
    void didClose(IPC::Connection&) final;
    void didReceiveInvalidMessage(IPC::Connection&, IPC::MessageName, const Vector<uint32_t>& indicesOfObjectsFailingDecoding) final { }
    // Holds a reference to this backend across the Swift body below, which can drop the last one.
    void gpuProcessConnectionDidClose();
    // Implemented in Swift, with the helpers above.
    void disconnectFromClosedGPUProcessConnection();
    void disconnectGPUProcess();
    // StreamClientConnection::invalidate() must run on the dispatcher the connection was opened with, which is this
    // backend's: C++ makes the call.
    void invalidateConnection();
    void ensureGPUProcessConnection();

    bool dispatchMessage(IPC::Connection&, IPC::Decoder&);
    NODELETE bool dispatchSyncMessage(IPC::Connection&, IPC::Decoder&, UniqueRef<IPC::Encoder>&);

    // Returns std::nullopt if no update is needed or allocation failed.
    // Returns handle if that should be sent to the receiver process.
    OptionalSharedMemoryHandle updateSharedMemoryForGetPixelBuffer(size_t dataSize);
    void destroyGetPixelBufferSharedMemory();

    // Messages to be received.
    void didCreateImageBufferBackend(ImageBufferBackendHandle&&, WebCore::RenderingResourceIdentifier);
    void didFinalizeRenderingUpdate(RenderingUpdateID didRenderingUpdateID);
    void didMarkLayersAsVolatile(MarkSurfacesAsVolatileRequestIdentifier, Vector<std::pair<ImageBufferSetIdentifier, OptionSet<BufferInSetType>>>, bool didMarkAllLayerAsVolatile);

    // SerialFunctionDispatcher
    void dispatch(Function<void()>&&) final;

    ThreadSafeWeakPtr<SerialFunctionDispatcher> m_dispatcher;
    WeakPtr<GPUProcessConnection> m_gpuProcessConnection; // Only for main thread operation.
    RefPtr<IPC::StreamClientConnection> m_connection;
    RefPtr<IPC::Connection> m_gpuProcessIPCConnection;
    RefPtr<RemoteSharedResourceCacheProxy> m_sharedResourceCache;
    RemoteRenderingBackendIdentifier m_identifier { RemoteRenderingBackendIdentifier::generate() };
    const UniqueRef<RemoteResourceCacheProxy> m_remoteResourceCacheProxy { RemoteResourceCacheProxy::create(*this) };
    RefPtr<WebCore::SharedMemory> m_getPixelBufferSharedMemory;
    WebCore::Timer m_destroyGetPixelBufferSharedMemoryTimer { *this, &RemoteRenderingBackendProxy::destroyGetPixelBufferSharedMemory };
    HashMap<MarkSurfacesAsVolatileRequestIdentifier, CompletionHandler<void(bool)>> m_markAsVolatileRequests;
    HashMap<WebCore::RenderingResourceIdentifier, ThreadSafeWeakPtr<RemoteImageBufferProxy>> m_imageBuffers;
    HashMap<ImageBufferSetIdentifier, ThreadSafeWeakPtr<RemoteImageBufferSetProxy>> m_imageBufferSets;
    const Ref<WorkQueue> m_queue;

#if PLATFORM(COCOA)
    Vector<LayerPrepareBuffersData> m_bufferSetsToPrepare;
#endif

    RenderingUpdateID m_renderingUpdateID;
    RenderingUpdateID m_didRenderingUpdateID;
    bool m_isResponsive { true };
} SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
