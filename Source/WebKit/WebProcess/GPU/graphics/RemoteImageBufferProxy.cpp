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
#include "RemoteImageBufferProxy.h"

#if ENABLE(GPU_PROCESS)

#include "GPUConnectionToWebProcessMessages.h"
#include "IPCEvent.h"
#include "ImageBufferShareableBitmapBackend.h"
#include "Logging.h"
#include "RemoteImageBufferMessages.h"
#include "RemoteImageBufferProxyMessages.h"
#include "RemoteNativeImageProxy.h"
#include "RemoteRenderingBackendProxy.h"
#include "RemoteSharedResourceCacheMessages.h"
#include "WebPage.h"
#include "WebWorkerClient.h"
#include <WebCore/Document.h>
#include <WebCore/PixelBuffer.h>
#include <WebCore/WorkerGlobalScope.h>
#include <wtf/SystemTracing.h>
#include <wtf/TZoneMallocInlines.h>

#if HAVE(IOSURFACE)
#include "ImageBufferRemoteIOSurfaceBackend.h"
#endif

#if PLATFORM(COCOA)
#include "DisplayBufferDisplayDelegate.h"
#include <WebCore/GraphicsLayerCA.h>
#include <WebCore/IOSurface.h>
#endif

namespace WebKit {
using namespace WebCore;

// putPixelBuffer calls are marked as batched if they are smaller than this. Speeds up multiple small pixel buffer sends
// while minimizing the risk of large memory areas being kept unused in IPC buffers.
// See also CanvasRenderingContext2DBase putImageDataCacheAreaLimit.
constexpr uint64_t putPixelBufferBatchedAreaLimit = 60 * 60;

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteImageBufferProxy);
WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteSerializedImageBufferProxy);

class RemoteImageBufferProxyFlushFence : public ThreadSafeRefCounted<RemoteImageBufferProxyFlushFence> {
    WTF_MAKE_NONCOPYABLE(RemoteImageBufferProxyFlushFence);
    WTF_MAKE_TZONE_ALLOCATED(RemoteImageBufferProxyFlushFence);
public:
    static Ref<RemoteImageBufferProxyFlushFence> create(IPC::Event event)
    {
        return adoptRef(*new RemoteImageBufferProxyFlushFence { WTF::move(event) });
    }

    bool waitFor(Seconds timeout)
    {
        Locker locker { m_lock };
        if (m_signaled)
            return true;
        m_signaled = m_event.waitFor(timeout);
        return m_signaled;
    }

    std::optional<IPC::Event> tryTakeEvent()
    {
        if (!m_signaled)
            return std::nullopt;
        Locker locker { m_lock };
        return WTF::move(m_event);
    }

private:
    RemoteImageBufferProxyFlushFence(IPC::Event event)
        : m_event(WTF::move(event))
    {
    }
    Lock m_lock;
    std::atomic<bool> m_signaled { false };
    IPC::Event WTF_GUARDED_BY_LOCK(m_lock) m_event;
};

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteImageBufferProxyFlushFence);

namespace {

class RemoteImageBufferProxyFlusher final : public ThreadSafeImageBufferFlusher {
    WTF_MAKE_TZONE_ALLOCATED(RemoteImageBufferProxyFlusher);
public:
    RemoteImageBufferProxyFlusher(Ref<RemoteImageBufferProxyFlushFence> flushState)
        : m_flushState(WTF::move(flushState))
    {
    }

    void flush() final
    {
        m_flushState->waitFor(RemoteRenderingBackendProxy::defaultTimeout);
    }

private:
    const Ref<RemoteImageBufferProxyFlushFence> m_flushState;
};

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteImageBufferProxyFlusher);

}

Ref<RemoteImageBufferProxy> RemoteImageBufferProxy::createForSerializedBuffer(const ImageBuffer::Parameters& parameters, std::unique_ptr<ImageBufferBackend>&& backend, RemoteRenderingBackendProxy& renderingBackend)
{
    return adoptRef(*new RemoteImageBufferProxy(parameters, WTF::move(backend), renderingBackend));
}

RemoteImageBufferProxy::RemoteImageBufferProxy(Parameters parameters, std::unique_ptr<ImageBufferBackend>&& backend, RemoteRenderingBackendProxy& renderingBackend)
    : ImageBuffer(parameters, { }, WTF::move(backend))
    , m_context({ { }, ImageBuffer::logicalSize() }, ImageBuffer::baseTransform(), ImageBuffer::colorSpace(), ImageBuffer::renderingMode(), renderingBackend)
    , m_renderingBackend(renderingBackend)
{
    m_context.setClient(*this);
}

RemoteImageBufferProxy::~RemoteImageBufferProxy()
{
    RefPtr renderingBackend = m_renderingBackend.get();
    if (!renderingBackend)
        return;
    if (!renderingBackend->isGPUProcessConnectionClosed())
        flushDrawingContextAsync();
    renderingBackend->releaseImageBuffer(*this);
}

template<typename T>
ALWAYS_INLINE void RemoteImageBufferProxy::send(T&& message) const
{
    RefPtr connection = this->connection();
    if (!connection) [[unlikely]]
        return;

    auto result = connection->send(std::forward<T>(message), renderingResourceIdentifier());
    if (result != IPC::Error::NoError) [[unlikely]] {
        RELEASE_LOG(RemoteLayerBuffers, "RemoteImageBufferProxy::send - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING, IPC::description(T::name()).characters(), IPC::errorAsString(result).characters());
        didBecomeUnresponsive();
    }
}

template<typename T>
ALWAYS_INLINE auto RemoteImageBufferProxy::sendSync(T&& message) const
{
    RefPtr connection = this->connection();
    if (!connection) [[unlikely]]
        return IPC::StreamClientConnection::SendSyncResult<T> { IPC::Error::InvalidConnection };

    auto result = connection->sendSync(std::forward<T>(message), renderingResourceIdentifier());
    if (!result.succeeded()) [[unlikely]] {
        RELEASE_LOG(RemoteLayerBuffers, "RemoteGraphicsContextProxy::sendSync - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING, IPC::description(T::name()).characters(), IPC::errorAsString(result.error()).characters());
        didBecomeUnresponsive();
    }
    return result;
}

void RemoteImageBufferProxy::logSendFailure(IPC::MessageName name, IPC::Error error) const
{
    RELEASE_LOG(RemoteLayerBuffers, "RemoteImageBufferProxy::send - failed, name:%" PUBLIC_LOG_STRING ", error:%" PUBLIC_LOG_STRING, IPC::description(name).characters(), IPC::errorAsString(error).characters());
}

void RemoteImageBufferProxy::logSyncSendFailure(IPC::MessageName name) const
{
    // The generated sender of a synchronous message returns whether it succeeded, not the error. The text is the
    // sendSync() template's, class name included.
    RELEASE_LOG(RemoteLayerBuffers, "RemoteGraphicsContextProxy::sendSync - failed, name:%" PUBLIC_LOG_STRING, IPC::description(name).characters());
}

bool RemoteImageBufferProxy::awaitsBackendHandle() const
{
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return false;
    auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(backend->toBackendSharing());
    return sharing && !sharing->hasBackendHandle();
}

void RemoteImageBufferProxy::requestBackendHandle()
{
    auto sendResult = sendSync(Messages::RemoteImageBuffer::GetBackendHandle());
    if (!sendResult.succeeded())
        return;
    auto [handle] = sendResult.takeReply();
    if (!handle)
        return;
    // The GPU process falls back to shared memory when it cannot allocate an
    // accelerated backing store, and this is the first we hear of it.
    if (auto* bitmapHandle = std::get_if<ShareableBitmap::Handle>(&*handle)) {
        if (auto bitmapBackend = ImageBufferShareableBitmapBackend::create(parameters(), WTF::move(*bitmapHandle)))
            setBackend(WTF::move(bitmapBackend));
        return;
    }
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return;
    if (auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(backend->toBackendSharing()))
        sharing->setBackendHandle(WTF::move(*handle));
}

OptionalImageBufferBackendHandle RemoteImageBufferProxy::takeSharedBackendHandle()
{
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return std::nullopt;
    auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(backend->toBackendSharing());
    if (!sharing)
        return std::nullopt;
    return sharing->takeBackendHandle();
}

ImageBufferBackendSharing* RemoteImageBufferProxy::toBackendSharing()
{
    ensureBackendHandle();
    return ImageBuffer::toBackendSharing();
}

OptionalImageBufferBackendHandle RemoteImageBufferProxy::createSharedBackendHandle() const
{
    // Only backing store this process allocated travels to the GPU process.
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return std::nullopt;
    auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(backend->toBackendSharing());
    if (!sharing)
        return std::nullopt;
    return sharing->createBackendHandle();
}

#if PLATFORM(COCOA)
void RemoteImageBufferProxy::requestDisplayBuffer()
{
    RefPtr displayDelegate = m_displayDelegate;
    IPC::Semaphore finishedSignal;
    auto sendResult = sendSync(Messages::RemoteImageBuffer::PrepareForDisplay(finishedSignal));
    MachSendRight displayBuffer;
    if (sendResult.succeeded())
        std::tie(displayBuffer) = sendResult.takeReply();
    if (!displayBuffer) {
        displayDelegate->setDisplayBuffer({ }, nullptr);
        return;
    }
    Ref displayBufferFence = DisplayBufferFence::create(WTF::move(finishedSignal));
    m_displayBufferFence = displayBufferFence.copyRef();
    displayDelegate->setDisplayBuffer(WTF::move(displayBuffer), WTF::move(displayBufferFence));
}

void RemoteImageBufferProxy::makeDisplayDelegate()
{
    Ref displayDelegate = DisplayBufferDisplayDelegate::create(false, GraphicsLayerCA::defaultContentsOrientation);
    displayDelegate->setContentsFormat(convertToContentsFormat(pixelFormat()));
    m_displayDelegate = WTF::move(displayDelegate);
}

RefPtr<GraphicsLayerContentsDisplayDelegate> RemoteImageBufferProxy::currentDisplayDelegate() const
{
    return m_displayDelegate;
}

void RemoteImageBufferProxy::clearDisplayDelegate()
{
    m_displayDelegate = nullptr;
}

void RemoteImageBufferProxy::forceSignalDisplayBufferFence()
{
    if (RefPtr displayBufferFence = std::exchange(m_displayBufferFence, nullptr))
        displayBufferFence->forceSignal();
}
#endif

RefPtr<NativeImage> RemoteImageBufferProxy::copyMappedNativeImage() const
{
    return ImageBuffer::copyNativeImage();
}

RefPtr<NativeImage> RemoteImageBufferProxy::createNativeImageForCopy(RemoteRenderingBackendProxy& renderingBackend) const
{
    bool hasAlpha = !pixelFormatIsOpaque(pixelFormat());
    return renderingBackend.remoteResourceCacheProxy().createNativeImage(backendSize(), colorSpace().platformColorSpace(), hasAlpha);
}

RefPtr<NativeImage> RemoteImageBufferProxy::sinkIntoNativeImageOf(RemoteRenderingBackendProxy& renderingBackend)
{
    m_context.abandon();
    return renderingBackend.sinkIntoNativeImage(*this);
}

void RemoteImageBufferProxy::drawSelfCopyInto(ImageBuffer& copy)
{
    copy.context().drawImageBuffer(*this, FloatPoint { }, { CompositeOperator::Copy });
}

RefPtr<PixelBuffer> RemoteImageBufferProxy::getPixelBuffer(const PixelBufferFormat& destinationFormat, const IntRect& sourceRect, const ImageBufferAllocator& allocator) const
{
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return { };
    // getPixelBuffer observes the buffer's pixels (the non-mappable branch
    // bypasses flushDrawingContext()), so send any buffered line strokes first.
    sendPendingDrawsIfNecessary();
    if (backend->canMapBackingStore()) {
        flushDrawingContextImpl();
        return ImageBuffer::getPixelBuffer(destinationFormat, sourceRect, allocator);
    }
    auto pixelBuffer = allocator.createPixelBuffer(destinationFormat, sourceRect.size());
    if (!pixelBuffer) [[unlikely]]
        return nullptr;
    if (RefPtr renderingBackend = m_renderingBackend.get()) {
        if (renderingBackend->getPixelBufferForImageBuffer(m_renderingResourceIdentifier, destinationFormat, sourceRect, pixelBuffer->bytes()))
            return pixelBuffer;
    }
    pixelBuffer->zeroFill();
    return pixelBuffer;
}

void RemoteImageBufferProxy::clearPendingFlush()
{
    m_pendingFlush = nullptr;
}

void RemoteImageBufferProxy::clearSharedBackendHandle()
{
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return;
    if (auto* sharing = dynamicDowncast<ImageBufferBackendHandleSharing>(backend->toBackendSharing()))
        sharing->clearBackendHandle();
}

GraphicsContext& RemoteImageBufferProxy::context() const
{
    return m_context;
}

void RemoteImageBufferProxy::putPixelBuffer(const PixelBufferSourceView& pixelBuffer, const IntRect& srcRect, const IntPoint& destPoint, AlphaPremultiplication destFormat)
{
    auto* backend = ImageBuffer::backend();
    if (!backend)
        return;
    if (backend->canMapBackingStore()) {
        // Simulate a write so that pending reads migrate the data off of the mapped buffer.
        context().fillRect({ });
        flushDrawingContext();
        ImageBuffer::putPixelBuffer(pixelBuffer, srcRect, destPoint, destFormat);
        return;
    }

    RefPtr renderingBackend = m_renderingBackend.get();
    if (!renderingBackend) [[unlikely]]
        return;
    // The math inside PixelBuffer::create() doesn't agree with the math inside ImageBufferBackend::putPixelBuffer() about how m_resolutionScale interacts with the data in the ImageBuffer.
    // This means that putPixelBuffer() is only called when resolutionScale() == 1.
    ASSERT(resolutionScale() == 1);
    // This put is ordered after prior draws in the stream; send any buffered
    // line strokes first so they are not reordered behind it.
    sendPendingDrawsIfNecessary();
    backingStoreWillChange();
    send(Messages::RemoteImageBuffer::PutPixelBuffer(pixelBuffer, srcRect.location(), srcRect.size(), destPoint, destFormat));
    // Small putPixelBuffers are batched, large ones are not.
    if (pixelBuffer.size().unclampedArea() > putPixelBufferBatchedAreaLimit) {
        if (RefPtr connection = this->connection())
            connection->flushBatch();
    }
}

bool RemoteImageBufferProxy::sendFlushContextSync() const
{
    if (!m_context.consumeHasDrawn())
        return false;
    m_pendingFlush = nullptr;
    TraceScope tracingScope(FlushRemoteImageBufferStart, FlushRemoteImageBufferEnd);
    sendSync(Messages::RemoteImageBuffer::FlushContextSync());
    return true;
}

void RemoteImageBufferProxy::waitForPendingFlush() const
{
    if (RefPtr pendingFlush = std::exchange(m_pendingFlush, nullptr)) {
        bool success = pendingFlush->waitFor(RemoteRenderingBackendProxy::defaultTimeout);
        ASSERT_UNUSED(success, success); // Currently there is nothing to be done on a timeout.
    }
}

bool RemoteImageBufferProxy::sendFlushContext()
{
    if (!m_context.consumeHasDrawn())
        return m_pendingFlush;

    std::optional<IPC::Event> event;
    // FIXME: This only recycles the event if the previous flush has been
    // waited on successfully. It should be possible to have the same semaphore
    // being used in multiple still-pending flushes, though if one times out,
    // then the others will be waiting on the wrong signal.
    if (RefPtr pendingFlush = m_pendingFlush)
        event = pendingFlush->tryTakeEvent();
    if (!event) {
        auto pair = IPC::createEventSignalPair();
        if (!pair) {
            flushDrawingContext();
            return false;
        }

        event = WTF::move(pair->event);
        send(Messages::RemoteImageBuffer::SetFlushSignal(WTF::move(pair->signal)));
    }

    send(Messages::RemoteImageBuffer::FlushContext());
    m_pendingFlush = RemoteImageBufferProxyFlushFence::create(WTF::move(*event));
    return true;
}

std::unique_ptr<ThreadSafeImageBufferFlusher> RemoteImageBufferProxy::createFlusher()
{
    if (!m_renderingBackend) [[unlikely]]
        return nullptr;
    if (!flushDrawingContextAsync())
        return nullptr;
    return makeUnique<RemoteImageBufferProxyFlusher>(Ref<RemoteImageBufferProxyFlushFence> { *m_pendingFlush });
}

UniqueSerializedImageBuffer RemoteImageBufferProxy::moveToSerializedBufferOf(RemoteRenderingBackendProxy& renderingBackend)
{
    return renderingBackend.moveToSerializedBuffer(*this);
}

RemoteSerializedImageBufferProxy::RemoteSerializedImageBufferProxy(WebCore::ImageBuffer::Parameters parameters, WebCore::RenderingMode renderingMode, size_t memoryCost, std::optional<ImageBufferBackendHandle>&& backendHandle, RemoteRenderingBackendProxy& backend)
    : m_parameters(parameters)
    , m_renderingMode(renderingMode)
    , m_memoryCost(memoryCost)
    , m_backendHandle(WTF::move(backendHandle))
    , m_connection(nullptr/*backend.connection()*/)
    , m_renderingBackend(backend)
{
}

std::unique_ptr<WebCore::SerializedImageBuffer> RemoteSerializedImageBufferProxy::clone() const
{
    return std::unique_ptr<WebCore::SerializedImageBuffer>(new RemoteSerializedImageBufferProxy(m_parameters, m_renderingMode, m_memoryCost, copyBackendHandle(m_backendHandle), m_connection));
}

RefPtr<ImageBuffer> RemoteSerializedImageBufferProxy::sinkIntoImageBuffer(std::unique_ptr<RemoteSerializedImageBufferProxy> buffer, RemoteRenderingBackendProxy& renderingBackend)
{
    return sinkProxyIntoImageBuffer(*buffer, renderingBackend);
}

RemoteSerializedImageBufferProxy::~RemoteSerializedImageBufferProxy()
{
    if (RefPtr connection = m_connection)
        connection->send(Messages::RemoteSharedResourceCache::ReleaseSerializedImageBuffer(identifier()), 0);
}

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
