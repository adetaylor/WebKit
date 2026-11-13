/*
 * Copyright (C) 2021-2025 Apple Inc. All rights reserved.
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
#include "RemoteGPU.h"

#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "GPUConnectionToWebProcess.h"
#include "GPUVideoFrameSource.h"
#include "Logging.h"
#include "ModelObjectHeap.h"
#include "RemoteGPUMessages.h"
#include "RemoteGPUProxyMessages.h"
#include "RemoteImageBufferSet.h"
#include "RemoteRenderingBackend.h"
#include "StreamServerConnection.h"
#include <WebCore/ColorSpace.h>
#include <WebCore/GraphicsContext.h>
#include <WebCore/IOSurface.h>
#include <WebCore/ImageBuffer.h>
#include <WebCore/NativeImage.h>
#include <WebCore/ProcessIdentity.h>
#include <WebCore/RenderingResourceIdentifier.h>
#include <WebCore/WebGPUCppAPI.h>
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/Scope.h>
#include <wtf/threads/BinarySemaphore.h>

namespace WebKit {

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteGPU);

RemoteGPU::RemoteGPU(RemoteGPUIdentifier identifier, GPUConnectionToWebProcess& gpuConnectionToWebProcess, RemoteRenderingBackend& renderingBackend, Ref<IPC::StreamServerConnection>&& streamConnection)
    : m_gpuConnectionToWebProcess(gpuConnectionToWebProcess)
    , m_sharedPreferencesForWebProcess(gpuConnectionToWebProcess.sharedPreferencesForWebProcessValue())
    , m_workQueue(IPC::StreamConnectionWorkQueue::create("WebGPU work queue"_s))
    , m_streamConnection(WTF::move(streamConnection))
    , m_modelObjectHeap(ModelObjectHeap::create())
    , m_identifier(identifier)
    , m_renderingBackend(renderingBackend)
{
    weakPtrFactory().prepareForUseOnlyOnNonMainThread();
}

RemoteGPU::~RemoteGPU()
{
    if (m_swiftState)
        destroySwiftState(m_swiftState);
}

void RemoteGPU::initialize()
{
    assertIsMainRunLoop();
    // BEWARE: This is a retain cycle.
    // this owns the registry, but the registry has a strong reference to this. The retain cycle is broken in
    // workQueueUninitialize(). The work the instance schedules must run even if this is disowned (because the work
    // handles resource cleanup, etc.), which the scheduler sees to without a reference to this.
    RefPtr gpuProcessConnection = m_gpuConnectionToWebProcess.get();
#if HAVE(TASK_IDENTITY_TOKEN)
    swiftInitialize(gpuProcessConnection ? MachSendRight { gpuProcessConnection->webProcessIdentity().taskId() } : MachSendRight { });
#else
    UNUSED_VARIABLE(gpuProcessConnection);
    swiftInitialize(MachSendRight { });
#endif
    m_workQueue->dispatch([protectedThis = protect(*this)]() mutable {
        protectedThis->workQueueInitialize();
    });
}

void RemoteGPU::stopListeningForIPC()
{
    assertIsMainRunLoop();
    swiftBeginStopping();
    m_workQueue->dispatch([protectedThis = protect(*this)]() {
        protectedThis->workQueueUninitialize();
    });
    m_workQueue->stopAndWaitForCompletion([this] {
        assertIsCurrent(workQueue());
        swiftRunScheduledWork(false);
        // The work can create objects, such as asynchronously created pipelines. Releasing the registry also releases
        // its reference to this, if workQueueUninitialize() didn't run.
        swiftUninitialize();
        m_modelObjectHeap->clear();
        // Only now, after the objects are gone from this thread, may the scheduler drop work elsewhere.
        swiftRunScheduledWork(true);
    });
}

void RemoteGPU::workQueueInitialize()
{
    assertIsCurrent(workQueue());
    Ref workQueue = m_workQueue;
    RefPtr streamConnection = m_streamConnection;
    streamConnection->open(*this, workQueue);
    streamConnection->startReceivingMessages(*this, Messages::RemoteGPU::messageReceiverName(), m_identifier.toUInt64());
    send(Messages::RemoteGPUProxy::WasCreated(true));
}

void RemoteGPU::workQueueUninitialize()
{
    assertIsCurrent(workQueue());
    RefPtr streamConnection = m_streamConnection;
    streamConnection->stopReceivingMessages(Messages::RemoteGPU::messageReceiverName(), m_identifier.toUInt64());
    streamConnection->invalidate();
    m_streamConnection = nullptr;
    swiftRunScheduledWork(false);
    // Once the work queue stops, nothing can run the work that would call the callbacks pending on the
    // devices' queues, so the registry destroys the devices, which calls them now.
    swiftUninitialize();
    m_modelObjectHeap->clear();
}

void RemoteGPU::didReceiveInvalidMessage(IPC::StreamServerConnection&, IPC::MessageName messageName, const Vector<uint32_t>&)
{
    RefPtr gpuConnectionToWebProcess = m_gpuConnectionToWebProcess.get();
    uint64_t webProcessID = gpuConnectionToWebProcess ? gpuConnectionToWebProcess->webProcessIdentifier().toUInt64() : 0;
    RELEASE_LOG_FAULT_WITH_PAYLOAD(IPC, "Received an invalid message %s from WebContent process %" PRIu64 ", requesting for it to be terminated.", description(messageName), webProcessID);
    UNUSED_VARIABLE(webProcessID);
    callOnMainRunLoop([weakGPUConnectionToWebProcess = m_gpuConnectionToWebProcess, messageName] {
        if (RefPtr gpuConnectionToWebProcess = weakGPUConnectionToWebProcess.get())
            gpuConnectionToWebProcess->terminateWebProcess(messageName);
    });
}


RefPtr<GPUConnectionToWebProcess> RemoteGPU::gpuConnectionToWebProcess() const
{
    return m_gpuConnectionToWebProcess.get();
}

static void drawNativeImageToCanvas(WebCore::NativeImage& image, const WebCore::IntSize& canvasSize, WebCore::GraphicsContext& context)
{
    WebCore::GraphicsContextStateSaver stateSaver(context);
    context.setImageInterpolationQuality(WebCore::InterpolationQuality::DoNotInterpolate);
    context.drawNativeImage(image, WebCore::FloatRect { { }, canvasSize }, WebCore::FloatRect { { }, image.size() }, { WebCore::CompositeOperator::Copy });
}

void RemoteGPU::paintNativeImageToImageBuffer(WebCore::NativeImage& nativeImage, WebCore::RenderingResourceIdentifier imageBufferIdentifier)
{
    assertIsCurrent(workQueue());
    BinarySemaphore semaphore;

    Ref renderingBackend = m_renderingBackend;
    Ref protectedNativeImage = nativeImage;
    renderingBackend->dispatch([&]() mutable {
        if (auto imageBuffer = renderingBackend->imageBuffer(imageBufferIdentifier)) {
            drawNativeImageToCanvas(protectedNativeImage, imageBuffer->backendSize(), imageBuffer->context());
            imageBuffer->flushDrawingContext();
        }
        semaphore.signal();
    });
    semaphore.wait();
}

void RemoteGPU::paintToImageBuffer(CGImageRef image, IOSurfaceRef surface, bool forceOpaque, uint64_t imageBufferIdentifier)
{
    WebCore::RenderingResourceIdentifier identifier { imageBufferIdentifier };
    if (image) {
        if (RefPtr nativeImage = WebCore::NativeImage::create(RetainPtr { image })) {
            CGImageSetCachingFlags(nativeImage->platformImage().get(), kCGImageCachingTransient);
            paintNativeImageToImageBuffer(*nativeImage, identifier);
        }
        return;
    }

    auto ioSurface = WebCore::IOSurface::createFromSurface(surface, std::nullopt);
    if (!ioSurface)
        return;
    // A surface made with an opaque format (BGRX, RGBX) reads back as its alpha format's, so the alpha channel to ignore
    // is chosen here, as the opaque format's bitmap configuration and IOSurface::withNativeImage() would.
    std::optional<CGImageAlphaInfo> alphaInfo;
    if (forceOpaque) {
        switch (ioSurface->pixelFormat().value_or(WebCore::IOSurface::Format::BGRA)) {
        case WebCore::IOSurface::Format::BGRA:
        case WebCore::IOSurface::Format::RGBA:
            alphaInfo = kCGImageAlphaNoneSkipFirst;
            break;
#if ENABLE(PIXEL_FORMAT_RGBA16F)
        case WebCore::IOSurface::Format::RGBA16F:
            alphaInfo = kCGImageAlphaNoneSkipLast;
            break;
#endif
        default:
            break;
        }
    }
    RetainPtr context = ioSurface->createPlatformContext(0, alphaInfo);
    if (!context)
        return;
    RefPtr nativeImage = WebCore::NativeImage::create(ioSurface->createImage(context.get()));
    if (!nativeImage)
        return;
    CGImageSetCachingFlags(nativeImage->platformImage().get(), kCGImageCachingTransient);
    paintNativeImageToImageBuffer(*nativeImage, identifier);
}

IOSurfaceRef copyImageBufferSurface(RemoteGPU& gpu, uint64_t imageBufferIdentifier, RemoteGPUImageBufferSurface& description)
{
    // Only RemoteGPU can reach the RemoteRenderingBackend which owns the ImageBuffer.
    RefPtr imageBuffer = gpu.imageBuffer(WebCore::RenderingResourceIdentifier { imageBufferIdentifier });
    if (!imageBuffer)
        return nullptr;

    // Only accelerated ImageBuffers have an IOSurface to wrap in an MTLTexture. GPUQueue rejects
    // unaccelerated sources before we get here, but the backing may have been dropped since.
    auto* surface = imageBuffer->surface();
    if (!surface)
        return nullptr;

    auto size = imageBuffer->truncatedLogicalSize();
    if (!size.width() || !size.height())
        return nullptr;

    description = {
        .pixelFormat = imageBuffer->pixelFormat(),
        .width = static_cast<uint32_t>(size.width()),
        .height = static_cast<uint32_t>(size.height()),
        .isDisplayP3 = imageBuffer->colorSpace() == WebCore::ColorSpace::DisplayP3(),
    };
    return RetainPtr { surface->surface() }.leakRef();
}

#if ENABLE(VIDEO)
GPUVideoFrameSource* createVideoFrameSource(RemoteGPU& gpu)
{
    RefPtr connection = gpu.gpuConnectionToWebProcess();
    if (!connection)
        return nullptr;
    return &GPUVideoFrameSource::create(*connection).leakRef();
}
#endif

RefPtr<WebCore::ImageBuffer> RemoteGPU::imageBuffer(WebCore::RenderingResourceIdentifier imageBufferIdentifier)
{
    assertIsCurrent(workQueue());
    BinarySemaphore semaphore;

    RefPtr<WebCore::ImageBuffer> result;
    Ref renderingBackend = m_renderingBackend;
    renderingBackend->dispatch([&] mutable {
        if (RefPtr imageBuffer = renderingBackend->imageBuffer(imageBufferIdentifier)) {
            imageBuffer->flushDrawingContext();
            result = WTF::move(imageBuffer);
        }
        semaphore.signal();
    });
    semaphore.wait();

    return result;
}

#if ENABLE(GPU_PROCESS_MODEL) && ENABLE(SPATIAL_PORTAL) && HAVE(IOSURFACE)
Vector<RemoteImageBufferSet::ExternalReadResult> RemoteGPU::fetchPortalContentSurfaces(const Vector<PortalContentRequest>& requests)
{
    assertIsCurrent(workQueue());
    BinarySemaphore semaphore;

    Vector<RemoteImageBufferSet::ExternalReadResult> surfaces;
    Ref renderingBackend = m_renderingBackend;
    renderingBackend->dispatch([&, signalOnExit = makeScopeExit([&] { semaphore.signal(); })] mutable {
        surfaces = requests.map([&](auto& request) -> RemoteImageBufferSet::ExternalReadResult {
            RefPtr bufferSet = renderingBackend->imageBufferSet(request.bufferSet);
            if (!bufferSet)
                return { };

            return bufferSet->frontBufferSurfaceForExternalRead(request.mappedBuffers);
        });
        signalOnExit.release();
        semaphore.signal();
    });
    semaphore.wait();

    return surfaces;
}
#endif

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
