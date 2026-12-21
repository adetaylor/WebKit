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
#include "RemoteQueueProxy.h"

#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "RemoteBufferProxy.h"
#include "RemoteQueueMessages.h"
#include "WebGPUDescriptorSerializers.h"
#include "WebGPUProxyIdentifiers.h"
#include "WebGPUImageCopyExternalImage.h"
#include "WebProcess.h"
#include <WebCore/NativeImage.h>
#include <WebCore/WebCodecsVideoFrame.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebKit::WebGPU {

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteQueueProxy);

RemoteQueueProxy::RemoteQueueProxy(RemoteAdapterProxy& parent, WebGPUQueueIdentifier identifier)
    : m_backing(identifier)
    , m_parent(parent)
{
#if ENABLE(VIDEO) && PLATFORM(COCOA) && ENABLE(WEB_CODECS)
    RefPtr<RemoteVideoFrameObjectHeapProxy> videoFrameObjectHeapProxy;
    callOnMainRunLoopAndWait([&videoFrameObjectHeapProxy] {
        videoFrameObjectHeapProxy = protect(WebProcess::singleton().ensureGPUProcessConnection())->videoFrameObjectHeapProxy();
    });

    lazyInitialize(m_videoFrameObjectHeapProxy, videoFrameObjectHeapProxy.releaseNonNull());
#endif
}

RemoteQueueProxy::~RemoteQueueProxy()
{
    auto sendResult = send(Messages::RemoteQueue::Destruct());
    UNUSED_VARIABLE(sendResult);
}

void RemoteQueueProxy::onSubmittedWorkDone(CompletionHandler<void(bool)>&& callback)
{
    // A reply that does not arrive, because the GPU Process is gone, completes with false.
    auto sendResult = sendWithAsyncReply(Messages::RemoteQueue::OnSubmittedWorkDone(), [callback = WTF::move(callback)](bool success) mutable {
        callback(success);
    });
    UNUSED_PARAM(sendResult);
}

void RemoteQueueProxy::writeBuffer(::WebGPU::Buffer& buffer, uint64_t bufferOffset, std::span<const uint8_t> data)
{
    auto convertedBuffer = identifier(buffer);

    if (data.size() > maxCrossProcessResourceCopySize) {
        auto handle = WebCore::SharedMemoryHandle::createCopy(data, WebCore::SharedMemoryProtection::ReadOnly);
        auto sendResult = sendWithAsyncReply(Messages::RemoteQueue::WriteBuffer(convertedBuffer, bufferOffset, WTF::move(handle)), [](auto) mutable {
        });
        UNUSED_VARIABLE(sendResult);
    } else {
        auto sendResult = send(Messages::RemoteQueue::WriteBufferWithCopy(convertedBuffer, bufferOffset, data));
        UNUSED_VARIABLE(sendResult);
    }
}

void RemoteQueueProxy::writeTexture(const ::WebGPU::TexelCopyTextureInfo& destination, std::span<const uint8_t> data, const ::WebGPU::TexelCopyBufferLayout& dataLayout, const ::WebGPU::Extent3D& writeSize)
{
    auto convertedDestination = serialize(destination);
    ASSERT(convertedDestination);
    if (!convertedDestination)
        return;

    if (data.size() > maxCrossProcessResourceCopySize) {
        auto handle = WebCore::SharedMemoryHandle::createCopy(data, WebCore::SharedMemoryProtection::ReadOnly);
        auto sendResult = sendWithAsyncReply(Messages::RemoteQueue::WriteTexture(*convertedDestination, WTF::move(handle), dataLayout, writeSize), [](auto) mutable {
        });
        UNUSED_VARIABLE(sendResult);
    } else {
        auto sendResult = send(Messages::RemoteQueue::WriteTextureWithCopy(*convertedDestination, data, dataLayout, writeSize));
        UNUSED_VARIABLE(sendResult);
    }
}

#if PLATFORM(COCOA) && ENABLE(VIDEO)
std::optional<SharedVideoFrame> RemoteQueueProxy::writeSharedVideoFrame(const WebCore::WebGPUExternalImageSource& source)
{
    auto* videoFrame = std::get_if<RefPtr<WebCore::VideoFrame>>(&*source.videoSource);
    if (!videoFrame || !videoFrame->get())
        return std::nullopt;

    return m_sharedVideoFrameWriter.write(*videoFrame->get(), protect(root().gpuProcessIPCConnection()), [this, protectedThis = protect(*this)](auto& semaphore) {
        auto sendResult = send(Messages::RemoteQueue::SetSharedVideoFrameSemaphore { semaphore });
        UNUSED_VARIABLE(sendResult);
    }, [this, protectedThis = protect(*this)](WebCore::SharedMemory::Handle&& handle) {
        auto sendResult = send(Messages::RemoteQueue::SetSharedVideoFrameMemory { WTF::move(handle) });
        UNUSED_VARIABLE(sendResult);
    });
}
#endif


RefPtr<WebCore::NativeImage> RemoteQueueProxy::getNativeImage(WebCore::VideoFrame& videoFrame)
{
#if ENABLE(VIDEO) && PLATFORM(COCOA) && ENABLE(WEB_CODECS)
    RefPtr heapProxy = m_videoFrameObjectHeapProxy;
    if (!heapProxy)
        return nullptr;
    RefPtr<WebCore::NativeImage> nativeImage;
    callOnMainRunLoopAndWait([&] {
        // FIXME: WebGPU uploads the native image as is, so the rotation has to be applied in GPU process. Apply the rotation when drawing instead.
        nativeImage = heapProxy->getNativeImage(videoFrame, ShouldApplyRotation::Yes);
    });
    return nativeImage;
#else
    UNUSED_PARAM(videoFrame);
    return nullptr;
#endif
}

} // namespace WebKit::WebGPU

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
