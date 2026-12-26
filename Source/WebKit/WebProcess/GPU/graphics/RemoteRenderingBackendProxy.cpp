/*
 * Copyright (C) 2020-2024 Apple Inc. All rights reserved.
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
#include "RemoteRenderingBackendProxy.h"

#if ENABLE(GPU_PROCESS)

#include "BufferIdentifierSet.h"
#include "GPUConnectionToWebProcess.h"
#include "ImageBufferShareableBitmapBackend.h"
#include "Logging.h"
#include "PrepareBackingStoreBuffersData.h"
#include "RemoteBarcodeDetectorProxy.h"
#include "RemoteDisplayListRecorderProxy.h"
#include "RemoteFaceDetectorProxy.h"
#include "RemoteImageBufferMessages.h"
#include "RemoteImageBufferProxy.h"
#include "RemoteImageBufferProxyMessages.h"
#include "RemoteImageBufferSetProxy.h"
#include "RemoteNativeImageProxy.h"
#include "RemoteRenderingBackendMessages.h"
#include "RemoteRenderingBackendProxyMessages.h"
#include "RemoteSharedResourceCacheProxy.h"
#include "RemoteSnapshotRecorderProxy.h"
#include "RemoteTextDetectorProxy.h"
#include "WebPage.h"
#include "WebProcess.h"
#include <JavaScriptCore/TypedArrayInlines.h>
#include <WebCore/FontCustomPlatformData.h>
#include <WebCore/PixelFormat.h>
#include <wtf/Borrow.h>
#include <wtf/StdLibExtras.h>
#include <wtf/text/TextStream.h>

#if HAVE(IOSURFACE)
#include "ImageBufferRemoteIOSurfaceBackend.h"
#endif

namespace WebKit {

using namespace WebCore;

Ref<RemoteRenderingBackendProxy> RemoteRenderingBackendProxy::create(WebPage& webPage)
{
    Ref instance = adoptRef(*new RemoteRenderingBackendProxy(RunLoop::mainSingleton()));
    RELEASE_LOG_FORWARDABLE(RemoteLayerBuffers, RemoteRenderingBackendProxyCreatedRenderingBackend, instance->renderingBackendIdentifier().toUInt64(),  webPage.webPageProxyIdentifier().toUInt64(), webPage.identifier().toUInt64());
    return instance;
}

Ref<RemoteRenderingBackendProxy> RemoteRenderingBackendProxy::create(SerialFunctionDispatcher& dispatcher)
{
    Ref instance = adoptRef(*new RemoteRenderingBackendProxy(dispatcher));
    RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] Created rendering backend for a worker", instance->renderingBackendIdentifier().toUInt64());
    return instance;
}

RemoteRenderingBackendProxy::RemoteRenderingBackendProxy(SerialFunctionDispatcher& dispatcher)
    : m_dispatcher(dispatcher)
    , m_queue(WorkQueue::create("RemoteRenderingBackendProxy"_s, WorkQueue::QOS::UserInteractive))
{
}

RemoteRenderingBackendProxy::~RemoteRenderingBackendProxy()
{
    for (auto& markAsVolatileHandlers : m_markAsVolatileRequests.values())
        markAsVolatileHandlers(false);

    if (!m_connection)
        return;

    ensureOnMainRunLoop([identifier = m_identifier, weakGPUProcessConnection = WTF::move(m_gpuProcessConnection)]() {
        RefPtr gpuProcessConnection = weakGPUProcessConnection.get();
        if (!gpuProcessConnection)
            return;
        gpuProcessConnection->releaseRenderingBackend(identifier);
    });

    disconnectGPUProcess();
}

void RemoteRenderingBackendProxy::invalidateConnection()
{
    if (RefPtr connection = m_connection)
        connection->invalidate();
}

void RemoteRenderingBackendProxy::gpuProcessConnectionDidClose()
{
    Ref protectedThis { *this };
    disconnectFromClosedGPUProcessConnection();
}

void RemoteRenderingBackendProxy::ensureGPUProcessConnection()
{
    if (m_connection && m_gpuProcessIPCConnection && m_gpuProcessIPCConnection->isValid())
        return;
    if (m_connection) {
        gpuProcessConnectionDidClose();
        if (m_connection)
            return;
    }
    constexpr unsigned connectionBufferSizeLog2 = 21u;
    auto connectionPair = IPC::StreamClientConnection::create(connectionBufferSizeLog2, WebProcess::singleton().gpuProcessTimeoutDuration());
    if (!connectionPair)
        CRASH();
    Ref streamConnection = WTF::move(connectionPair->streamConnection);
    auto serverHandle = WTF::move(connectionPair->connectionHandle);
    m_connection = streamConnection.ptr();
    // RemoteRenderingBackendProxy behaves as the dispatcher for the connection to obtain isolated state for its
    // connection. This prevents waits on RemoteRenderingBackendProxy to process messages from other connections.
    streamConnection->open(*this, *this);
    m_isResponsive = true;
    callOnMainRunLoopAndWait([&, serverHandle = WTF::move(serverHandle)]() mutable {
        Ref gpuProcessConnection = WebProcess::singleton().ensureGPUProcessConnection();
        gpuProcessConnection->createRenderingBackend(m_identifier, WTF::move(serverHandle));
        m_gpuProcessConnection = gpuProcessConnection.get();
        m_gpuProcessIPCConnection = &gpuProcessConnection->connection();
        m_sharedResourceCache = gpuProcessConnection->sharedResourceCache();
    });
}

template<typename T, typename U, typename V>
auto RemoteRenderingBackendProxy::send(T&& message, ObjectIdentifierGeneric<U, V> destination)
{
    RefPtr connection = this->connection();
    if (!connection) [[unlikely]]
        return IPC::Error::InvalidConnection;
    auto result = connection->send(std::forward<T>(message), destination);
    if (result != IPC::Error::NoError) [[unlikely]] {
        RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::send - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING, m_identifier.toUInt64(), IPC::description(T::name()).characters(), IPC::errorAsString(result).characters());
        didBecomeUnresponsive();
    }
    return result;
}

template<typename T, typename U, typename V>
auto RemoteRenderingBackendProxy::sendSync(T&& message, ObjectIdentifierGeneric<U, V> destination)
{
    RefPtr connection = this->connection();
    if (!connection)
        return IPC::StreamClientConnection::SendSyncResult<T> { IPC::Error::InvalidConnection };
    auto result = connection->sendSync(std::forward<T>(message), destination);
    if (!result.succeeded()) [[unlikely]] {
        RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::sendSync - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING,  m_identifier.toUInt64(), IPC::description(T::name()).characters(), IPC::errorAsString(result.error()).characters());
        didBecomeUnresponsive();
    }
    return result;
}

template<typename T, typename C, typename U, typename V>
auto RemoteRenderingBackendProxy::sendWithAsyncReply(T&& message, C&& callback, ObjectIdentifierGeneric<U, V> destination)
{
    RefPtr connection = this->connection();
    if (!connection) [[unlikely]]
        return IPC::Error::InvalidConnection;
    auto replyID = connection->sendWithAsyncReply(std::forward<T>(message), std::forward<C>(callback), destination);
    if (!replyID) [[unlikely]] {
        RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::sendWithAsyncReply - failed, name:%" PUBLIC_LOG_STRING, m_identifier.toUInt64(), IPC::description(T::name()).characters());
        didBecomeUnresponsive();
        return IPC::Error::Unspecified;
    }
    return IPC::Error::NoError;
}

void RemoteRenderingBackendProxy::dispatch(Function<void()>&& function)
{
    if (RefPtr dispatcher = m_dispatcher.get())
        dispatcher->dispatch(WTF::move(function));
}

void RemoteRenderingBackendProxy::notifyWebProcessOfGPUProcessConnectionClose()
{
    if (RefPtr gpuProcessIPCConnection = m_gpuProcessIPCConnection) {
        ensureOnMainRunLoop([gpuProcessIPCConnection = WTF::move(gpuProcessIPCConnection)] {
            WebProcess::singleton().gpuProcessConnectionDidClose(*gpuProcessIPCConnection);
        });
    }
}

bool RemoteRenderingBackendProxy::isOnGPUProcessConnection(const IPC::Connection& connection) const
{
    return m_gpuProcessIPCConnection.get() == &connection;
}

void RemoteRenderingBackendProxy::disconnectImageBuffers()
{
    for (auto& weakImageBuffer : m_imageBuffers.values()) {
        if (RefPtr imageBuffer = weakImageBuffer)
            imageBuffer->disconnect();
    }
}

void RemoteRenderingBackendProxy::disconnectImageBufferSets()
{
    for (auto& weakImageBufferSet : m_imageBufferSets.values()) {
        if (RefPtr imageBufferSet = weakImageBufferSet)
            imageBufferSet->disconnect();
    }
}

bool RemoteRenderingBackendProxy::sendCreateMappableImageBuffer(RemoteImageBufferProxy& imageBuffer, UseLosslessCompression useLosslessCompression)
{
    // Client-allocated backing store survived the GPU process, so hand the same
    // surface back rather than allocating a replacement.
    auto backingStore = imageBuffer.createBackingStoreHandleForGPUProcess();
    if (!backingStore)
        return false;
    send(Messages::RemoteRenderingBackend::CreateMappableImageBuffer(imageBuffer.logicalSize(), imageBuffer.renderingMode(), imageBuffer.renderingPurpose(), imageBuffer.resolutionScale(), imageBuffer.colorSpace(), { imageBuffer.pixelFormat(), useLosslessCompression }, WTF::move(*backingStore), imageBuffer.renderingResourceIdentifier(), imageBuffer.contextIdentifier()));
    return true;
}

void RemoteRenderingBackendProxy::sendCreateImageBuffers()
{
    // Note: sends below will re-enter at ensureGPUProcessConnection.
    for (auto& weakImageBuffer : m_imageBuffers.values()) {
        if (RefPtr imageBuffer = weakImageBuffer)
            sendCreateImageBuffer(*imageBuffer, WebCore::UseLosslessCompression::No);
    }
}

void RemoteRenderingBackendProxy::sendCreateImageBufferSets()
{
    for (auto& [identifier, weakImageBufferSet] : m_imageBufferSets) {
        if (RefPtr imageBufferSet = weakImageBufferSet)
            sendCreateImageBufferSet(*imageBufferSet);
    }
}

void RemoteRenderingBackendProxy::logSendFailure(IPC::MessageName name, IPC::Error error) const
{
    RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::send - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING, m_identifier.toUInt64(), IPC::description(name).characters(), IPC::errorAsString(error).characters());
}

void RemoteRenderingBackendProxy::logSyncSendFailure(IPC::MessageName name) const
{
    // The generated sender of a synchronous message returns whether it succeeded, not the error.
    RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::sendSync - failed, name:%" PUBLIC_LOG_STRING, m_identifier.toUInt64(), IPC::description(name).characters());
}

void RemoteRenderingBackendProxy::didBecomeUnresponsive()
{
    if (!m_isResponsive)
        return;
    RELEASE_LOG(RemoteLayerBuffers, "[renderingBackend=%" PRIu64 "] RemoteRenderingBackendProxy::didBecomeUnresponsive", m_identifier.toUInt64());
    m_isResponsive = false;
    ensureOnMainRunLoop([weakGPUProcessConnection = WTF::move(m_gpuProcessConnection)]() {
        RefPtr gpuProcessConnection = weakGPUProcessConnection.get();
        if (!gpuProcessConnection)
            return;
        gpuProcessConnection->didBecomeUnresponsive();
    });
}

RefPtrRemoteImageBufferProxy RemoteRenderingBackendProxy::makeImageBuffer(FloatSize size, RenderingMode renderingMode, RenderingPurpose purpose, float resolutionScale, ColorSpace colorSpace, ImageBufferFormat bufferFormat)
{
    // Whoever needs to touch the pixels allocates them. Backends this process maps or
    // shares onward are allocated here and their handle travels with CreateImageBuffer;
    // the rest are allocated by the GPU process and are opaque to us.
    ImageBuffer::Parameters parameters { size, resolutionScale, colorSpace, bufferFormat, purpose };
    ImageBufferCreationContext creationContext;

    RefPtr<RemoteImageBufferProxy> imageBuffer;
    switch (renderingMode) {
    case RenderingMode::Accelerated:
#if HAVE(IOSURFACE)
        imageBuffer = RemoteImageBufferProxy::create<ImageBufferRemoteIOSurfaceBackend>(parameters, *this);
#endif
        [[fallthrough]];

    case RenderingMode::Unaccelerated:
        if (!imageBuffer)
            imageBuffer = RemoteImageBufferProxy::create<ImageBufferShareableBitmapBackend>(parameters, *this, creationContext);
        break;

    case RenderingMode::PDFDocument:
    case RenderingMode::DisplayList:
        // FIXME: PDFDocument and DisplayList are only meaningful for a GraphicsContext. Add a type-specific rendering mode, such as ImageBufferRenderingMode, so that they cannot be passed here.
        RELEASE_ASSERT_NOT_REACHED();
    }

    return imageBuffer;
}

void RemoteRenderingBackendProxy::addImageBuffer(RemoteImageBufferProxy& imageBuffer)
{
    auto addResult = m_imageBuffers.add(imageBuffer.renderingResourceIdentifier(), imageBuffer);
    ASSERT_UNUSED(addResult, addResult.isNewEntry);
}

Ref<RemoteImageBufferSetProxy> RemoteRenderingBackendProxy::createImageBufferSet(ImageBufferSetClient& client)
{
    Ref result = RemoteImageBufferSetProxy::create(*this, client);
    sendCreateImageBufferSet(result);
    auto addResult = m_imageBufferSets.add(result->identifier(), result);
    ASSERT_UNUSED(addResult, addResult.isNewEntry);
    return result;
}

void RemoteRenderingBackendProxy::releaseImageBufferSet(RemoteImageBufferSetProxy& bufferSet)
{
    auto identifier = bufferSet.identifier();
    bool success = m_imageBufferSets.remove(identifier);
    ASSERT_UNUSED(success, success);
    sendReleaseImageBufferSet(identifier);
}

UniqueRemoteSerializedImageBufferProxy RemoteRenderingBackendProxy::createSerializedBuffer(RemoteImageBufferProxy& imageBuffer)
{
    // Backing store this process allocated travels with the serialized buffer. For
    // anything else the pixels stay in the GPU process and the handle, if it is ever
    // needed, is asked for after the buffer is re-materialised.
    std::unique_ptr<RemoteSerializedImageBufferProxy> result { new RemoteSerializedImageBufferProxy(imageBuffer.parameters(), imageBuffer.renderingMode(), imageBuffer.memoryCost(), imageBuffer.takeBackendHandleForSerialization(), *this) };
    sendMoveToSerializedBuffer(imageBuffer.renderingResourceIdentifier(), result->serializedIdentifier());
    return result;
}

RefPtrRemoteNativeImageProxy RemoteRenderingBackendProxy::createNativeImageForSink(RemoteImageBufferProxy& imageBuffer)
{
    bool hasAlpha = !pixelFormatIsOpaque(imageBuffer.pixelFormat());
    return m_remoteResourceCacheProxy->createNativeImage(imageBuffer.backendSize(), imageBuffer.colorSpace().platformColorSpace(), hasAlpha);
}

bool RemoteRenderingBackendProxy::hasBackendHandle(const OptionalImageBufferBackendHandle& handle) { return handle.has_value(); }
UniqueImageBufferBackend RemoteRenderingBackendProxy::createShareableBitmapBackend(const ImageBuffer::Parameters& parameters, OptionalImageBufferBackendHandle handle)
{
    if (!handle || !std::holds_alternative<ShareableBitmap::Handle>(*handle))
        return nullptr;
    return ImageBufferShareableBitmapBackend::create(parameters, std::get<ShareableBitmap::Handle>(WTF::move(*handle)));
}
#if HAVE(IOSURFACE)
UniqueImageBufferBackend RemoteRenderingBackendProxy::createRemoteIOSurfaceBackend(const ImageBuffer::Parameters& parameters) { return ImageBufferRemoteIOSurfaceBackend::create(parameters); }
#endif

RefPtrRemoteImageBufferProxy RemoteRenderingBackendProxy::createImageBufferForSerialized(RemoteSerializedImageBufferProxy& serialized)
{
    auto backend = createBackendForSerializedBuffer(serialized.parameters(), serialized.renderingMode(), serialized.takeBackendHandle());
    if (!backend)
        return nullptr;
    Ref result = RemoteImageBufferProxy::createForSerializedBuffer(serialized.parameters(), WTF::move(backend), *this);
    addImageBuffer(result);
    return result;
}

RefPtr<RemoteImageBufferProxy> RemoteRenderingBackendProxy::createImageBufferForTransfer(const WebCore::ImageBufferTransferHandle& handle)
{
    // The pixels are in the GPU process and stay there, so this process never has a backing store
    // of its own to re-adopt here.
    auto backend = createBackendForSerializedBuffer(handle.parameters, handle.renderingMode, std::nullopt);
    if (!backend)
        return nullptr;
    Ref result = RemoteImageBufferProxy::createForSerializedBuffer(handle.parameters, WTF::move(backend), *this);
    addImageBuffer(result);
    return result;
}

UniqueRef<RemoteSnapshotRecorderProxy> RemoteRenderingBackendProxy::createSnapshotRecorder(const FloatRect& initialClip, const FloatSize& scale, RemoteSnapshotIdentifier snapshotIdentifier, RenderingMode renderingMode)
{
    auto recorder = makeUniqueRef<RemoteSnapshotRecorderProxy>(initialClip, scale, renderingMode, *this);
    send(Messages::RemoteRenderingBackend::CreateSnapshotRecorder(recorder->identifier(), snapshotIdentifier));
    return recorder;
}

void RemoteRenderingBackendProxy::sinkSnapshotRecorderIntoSnapshotFrame(UniqueRef<RemoteSnapshotRecorderProxy>&& recorder, FrameIdentifier frameIdentifier, CompletionHandler<void(bool)>&& completionHandler)
{
    sendWithAsyncReply(Messages::RemoteRenderingBackend::SinkSnapshotRecorderIntoSnapshotFrame(recorder->identifier(), frameIdentifier), WTF::move(completionHandler));
}

bool RemoteRenderingBackendProxy::getPixelBufferForImageBuffer(RenderingResourceIdentifier imageBuffer, const PixelBufferFormat& destinationFormat, const IntRect& srcRect, std::span<uint8_t> result)
{
    if (auto handle = updateSharedMemoryForGetPixelBuffer(result.size())) {
        auto sendResult = sendSync(Messages::RemoteImageBuffer::GetPixelBufferWithNewMemory(WTF::move(*handle), destinationFormat, srcRect.location(), srcRect.size()), imageBuffer);
        if (!sendResult.succeeded())
            return false;
    } else {
        if (!m_getPixelBufferSharedMemory)
            return false;
        auto sendResult = sendSync(Messages::RemoteImageBuffer::GetPixelBuffer(destinationFormat, srcRect.location(), srcRect.size()), imageBuffer);
        if (!sendResult.succeeded())
            return false;
    }
    memcpySpan(result, m_getPixelBufferSharedMemory->span().first(result.size()));
    return true;
}

RefPtrShareableBitmap RemoteRenderingBackendProxy::adoptNativeImageBitmapHandle(std::optional<ShareableBitmap::Handle>& handle)
{
    handle->takeOwnershipOfMemory(MemoryLedger::Graphics);
    return ShareableBitmap::create(WTF::move(*handle));
}

void RemoteRenderingBackendProxy::cacheFont(const WebCore::Font::Attributes& fontAttributes, const WebCore::FontPlatformDataAttributes& platformData, std::optional<WebCore::RenderingResourceIdentifier> ident)
{
    send(Messages::RemoteRenderingBackend::CacheFont(fontAttributes, platformData, ident));
}

void RemoteRenderingBackendProxy::cacheFontCustomPlatformData(Ref<const FontCustomPlatformData>&& customPlatformData)
{
    sendCacheFontCustomPlatformData(customPlatformData->serializedData());
}

void RemoteRenderingBackendProxy::cacheDisplayList(RemoteDisplayListIdentifier identifier, const DisplayList::DisplayList& displayList)
{
    RemoteDisplayListRecorderProxy recorder(*this);
    auto recorderIdentifier = recorder.identifier();
    sendCreateDisplayListRecorder(recorderIdentifier);
    recorder.appendDisplayList(displayList);
    sendSinkDisplayListRecorderIntoDisplayList(recorderIdentifier, identifier);
}

#if PLATFORM(COCOA)
void RemoteRenderingBackendProxy::sendPrepareImageBufferSetsForDisplay(bool needsSync)
{
    auto inputData = WTF::map(m_bufferSetsToPrepare, [&](auto& perLayerData) {
        return ImageBufferSetPrepareBufferForDisplayInputData {
            perLayerData.bufferSet->identifier(),
            perLayerData.dirtyRegion,
            perLayerData.supportsPartialRepaint,
            perLayerData.hasEmptyDirtyRegion,
            perLayerData.requiresClearedPixels,
        };
    });

    LOG_WITH_STREAM(RemoteLayerBuffers, stream << "RemoteRenderingBackendProxy::endPreparingImageBufferSetsForDisplay - input buffers  " << inputData);

    if (needsSync) {
        auto sendResult = sendSync(Messages::RemoteRenderingBackend::PrepareImageBufferSetsForDisplaySync(inputData));
        if (!sendResult.succeeded()) {
            for (auto& bufferSetToPrepare : borrow(m_bufferSetsToPrepare))
                Ref { bufferSetToPrepare.bufferSet }->setNeedsDisplay();
        } else {
            auto [result] = sendResult.takeReply();
            RELEASE_ASSERT(result.size() == m_bufferSetsToPrepare.size());
            for (unsigned i = 0; i < result.size(); ++i) {
                if (result[i] == SwapBuffersDisplayRequirement::NeedsFullDisplay)
                    Ref { m_bufferSetsToPrepare[i].bufferSet }->setNeedsDisplay();
            }
        }
    } else {
        send(Messages::RemoteRenderingBackend::PrepareImageBufferSetsForDisplay(inputData));
    }
}
#endif

void RemoteRenderingBackendProxy::markSurfacesVolatile(Vector<std::pair<Ref<RemoteImageBufferSetProxy>, OptionSet<BufferInSetType>>>&& bufferSets, CompletionHandler<void(bool)>&& completionHandler, bool forcePurge)
{
    Vector<std::pair<ImageBufferSetIdentifier, OptionSet<BufferInSetType>>> identifiers;
    for (auto& pair : borrow(bufferSets)) {
        identifiers.append(std::make_pair(pair.first->identifier(), pair.second));
        pair.first->addRequestedVolatility(pair.second);
    }
    auto requestIdentifier = MarkSurfacesAsVolatileRequestIdentifier::generate();
    auto result = send(Messages::RemoteRenderingBackend::MarkSurfacesVolatile(requestIdentifier, identifiers, forcePurge));
    if (result == IPC::Error::NoError)
        m_markAsVolatileRequests.add(requestIdentifier, WTF::move(completionHandler));
    else
        completionHandler(false);
}

void RemoteRenderingBackendProxy::didMarkLayersAsVolatile(MarkSurfacesAsVolatileRequestIdentifier requestIdentifier, Vector<std::pair<ImageBufferSetIdentifier, OptionSet<BufferInSetType>>> markedBufferSets, bool didMarkAllLayersAsVolatile)
{
    auto completionHandler = m_markAsVolatileRequests.take(requestIdentifier);
    if (!completionHandler)
        return;

    for (auto& bufferSetIdentifierAndType : borrow(markedBufferSets)) {
        RefPtr bufferSet = m_imageBufferSets.get(bufferSetIdentifierAndType.first).get();
        if (!bufferSet)
            continue;

        bufferSet->setConfirmedVolatility(bufferSetIdentifierAndType.second);
    }

    completionHandler(didMarkAllLayersAsVolatile);
}

void RemoteRenderingBackendProxy::flushConnectionBatch()
{
    if (RefPtr connection = this->connection())
        connection->flushBatch();
}

bool RemoteRenderingBackendProxy::dispatchMessage(IPC::Connection& connection, IPC::Decoder& decoder)
{
    if (decoder.messageReceiverName() == Messages::RemoteImageBufferProxy::messageReceiverName()) {
        RefPtr imageBuffer = m_imageBuffers.get(RenderingResourceIdentifier { decoder.destinationID() }).get();
        if (imageBuffer)
            imageBuffer->didReceiveMessage(connection, decoder);
        // Messages to already removed instances are ok.
        return true;
    }
    return false;
}

bool RemoteRenderingBackendProxy::dispatchSyncMessage(IPC::Connection&, IPC::Decoder&, UniqueRef<IPC::Encoder>&)
{
    return false;
}

#if USE(GRAPHICS_LAYER_WC)

// Because RemoteRenderingBackend and RemoteImageBuffer share a single stream connection at the moment,
// it is sufficient to flush the single command queue.
// This should take Vector<Ref<ImageBuffer>> as an argument if a RemoteImageBuffer uses own stream connection.
Function<bool()> RemoteRenderingBackendProxy::flushImageBuffers()
{
    IPC::Semaphore flushSemaphore;
    auto result = send(Messages::RemoteRenderingBackend::Flush(flushSemaphore));
    if (result != IPC::Error::NoError) {
        return []() {
            return false;
        };
    }
    return [flushSemaphore = WTF::move(flushSemaphore), timeoutDuration = m_connection->defaultTimeoutDuration()]() mutable {
        return flushSemaphore.waitFor(timeoutDuration);
    };
}

#endif // USE(GRAPHICS_LAYER_WC)

void RemoteRenderingBackendProxy::getImageBufferResourceLimitsForTesting(CompletionHandler<void(ImageBufferResourceLimits)>&& callback)
{
    sendWithAsyncReply(Messages::RemoteRenderingBackend::GetImageBufferResourceLimitsForTesting(), WTF::move(callback));
}

Ref<ShapeDetection::RemoteBarcodeDetectorProxy> RemoteRenderingBackendProxy::createBarcodeDetector(const WebCore::ShapeDetection::BarcodeDetectorOptions& options)
{
    Ref instance = ShapeDetection::RemoteBarcodeDetectorProxy::create(*this);
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::CreateBarcodeDetector(instance->identifier(), options));
#else
    UNUSED_PARAM(options);
#endif
    return instance;
}

void RemoteRenderingBackendProxy::releaseBarcodeDetector(ShapeDetection::RemoteBarcodeDetectorProxy& instance)
{
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::ReleaseBarcodeDetector(instance.identifier()));
#else
    UNUSED_PARAM(instance);
#endif
}

void RemoteRenderingBackendProxy::supportedBarcodeDetectorBarcodeFormats(CompletionHandler<void(Vector<WebCore::ShapeDetection::BarcodeFormat>&&)> completionHandler)
{
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    sendWithAsyncReply(Messages::RemoteRenderingBackend::SupportedBarcodeDetectorBarcodeFormats(), WTF::move(completionHandler));
#else
    completionHandler({ });
#endif
}

Ref<ShapeDetection::RemoteFaceDetectorProxy> RemoteRenderingBackendProxy::createFaceDetector(const WebCore::ShapeDetection::FaceDetectorOptions& options)
{
    Ref instance = ShapeDetection::RemoteFaceDetectorProxy::create(*this);
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::CreateFaceDetector(instance->identifier(), options));
#else
    UNUSED_PARAM(options);
#endif
    return instance;
}

void RemoteRenderingBackendProxy::releaseFaceDetector(ShapeDetection::RemoteFaceDetectorProxy& instance)
{
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::ReleaseFaceDetector(instance.identifier()));
#else
    UNUSED_PARAM(instance);
#endif
}

Ref<ShapeDetection::RemoteTextDetectorProxy> RemoteRenderingBackendProxy::createTextDetector()
{
    Ref instance = ShapeDetection::RemoteTextDetectorProxy::create(*this);
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::CreateTextDetector(instance->identifier()));
#endif
    return instance;
}

void RemoteRenderingBackendProxy::releaseTextDetector(ShapeDetection::RemoteTextDetectorProxy& instance)
{
#if HAVE(SHAPE_DETECTION_API_IMPLEMENTATION)
    send(Messages::RemoteRenderingBackend::ReleaseTextDetector(instance.identifier()));
#else
    UNUSED_PARAM(instance);
#endif
}

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
