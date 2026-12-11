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

#pragma once

#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "RemoteAdapterProxy.h"
#include "RemoteQueueMessages.h"
#include "RemoteVideoFrameObjectHeapProxy.h"
#include "SharedVideoFrame.h"
#include "RemoteCommandBufferProxy.h"
#include "WebGPUExternalTextureDescriptor.h"
#include "WebGPUIdentifier.h"
#include <WebCore/WebGPUCppAPI.h>
#include <WebCore/WebGPUImageCopyExternalImage.h>
#include <WebCore/WebGPUImageCopyTextureTagged.h>
#include <wtf/TZoneMalloc.h>

namespace WebKit::WebGPU {

class SWIFT_PRIVATE_FILEID("WebKit/RemoteQueueProxy.swift") RemoteQueueProxy final : public ::WebGPU::Queue {
    WTF_MAKE_TZONE_ALLOCATED(RemoteQueueProxy);
public:
    static Ref<RemoteQueueProxy> create(RemoteAdapterProxy& parent, WebGPUQueueIdentifier identifier)
    {
        return adoptRef(*new RemoteQueueProxy(parent, identifier));
    }

    virtual ~RemoteQueueProxy();

    // Called by RemoteGPUProxy, which implements the queue commands that take WebCore sources.
    void copyExternalImageToTexture(WebCore::WebGPUExternalImageSource, WebCore::WebGPUImageCopyTextureTagged destination, ::WebGPU::Extent3D copySize);
    RefPtr<WebCore::NativeImage> getNativeImage(WebCore::VideoFrame&);

    RemoteAdapterProxy& parent() const LIFETIME_BOUND { return m_parent; }
    RemoteGPUProxy& root() LIFETIME_BOUND { return m_parent->root(); }
    WebGPUQueueIdentifier backing() const { return m_backing; }
    IPC::StreamClientConnection& streamClientConnection() { return root().streamClientConnection(); }
    static RemoteQueueProxy& from(::WebGPU::Queue&);

    RefPtr<::WebGPU::Device> device() const final { return m_device.get(); }
    // Set by the device that owns the queue, once.
    void setDevice(::WebGPU::Device& device) { m_device = device; }

    void submit(Vector<Ref<::WebGPU::CommandBuffer>>) final;
    void onSubmittedWorkDone(CompletionHandler<void(bool)>&&) final;
    void writeBuffer(::WebGPU::Buffer&, uint64_t bufferOffset, std::span<const uint8_t> data) final;
    void writeTexture(const ::WebGPU::TexelCopyTextureInfo& destination, std::span<const uint8_t> data, const ::WebGPU::TexelCopyBufferLayout&, const ::WebGPU::Extent3D& writeSize) final;
#if PLATFORM(COCOA)
    void copyExternalImageToTexture(::WebGPU::ImageCopyExternalImage source, ::WebGPU::ImageCopyTextureTagged destination, ::WebGPU::Extent3D copySize) final;
#endif
    void setLabel(String) final;
    bool isValid() const final;

private:
    RemoteQueueProxy(RemoteAdapterProxy&, WebGPUQueueIdentifier);

    RemoteQueueProxy(const RemoteQueueProxy&) = delete;
    RemoteQueueProxy(RemoteQueueProxy&&) = delete;
    RemoteQueueProxy& operator=(const RemoteQueueProxy&) = delete;
    RemoteQueueProxy& operator=(RemoteQueueProxy&&) = delete;

    template<typename T>
    [[nodiscard]] IPC::Error send(T&& message)
    {
        return protect(root().streamClientConnection())->send(std::forward<T>(message), backing());
    }
    template<typename T, typename C>
    [[nodiscard]] std::optional<IPC::StreamClientConnection::AsyncReplyID> sendWithAsyncReply(T&& message, C&& completionHandler)
    {
        return protect(root().streamClientConnection())->sendWithAsyncReply(std::forward<T>(message), std::forward<C>(completionHandler), backing());
    }
    template<typename T>
    [[nodiscard]] IPC::Connection::SendSyncResult<T> sendSync(T&& message)
    {
        return protect(root().streamClientConnection())->sendSync(std::forward<T>(message), backing());
    }

    // FIXME: (rdar://191238075) An @cxx @implementation member retains self across its C++ calls.
    ALWAYS_INLINE void sendSubmit(const Vector<Ref<::WebGPU::CommandBuffer>>&);

#if PLATFORM(COCOA) && ENABLE(VIDEO)
    void copyExternalImageFromVideoFrameToTexture(
        WebCore::WebGPUExternalImageSource,
        WebCore::WebGPUImageCopyTextureTagged destination,
        ::WebGPU::Extent3D copySize);
    std::optional<SharedVideoFrame> writeSharedVideoFrame(const WebCore::WebGPUExternalImageSource&);
#endif

    WebGPUQueueIdentifier m_backing;
    const Ref<RemoteAdapterProxy> m_parent;
    ThreadSafeWeakPtr<::WebGPU::Device> m_device;
#if ENABLE(VIDEO)
    const RefPtr<RemoteVideoFrameObjectHeapProxy> m_videoFrameObjectHeapProxy;
#endif
#if PLATFORM(COCOA) && ENABLE(VIDEO)
    WebKit::SharedVideoFrameWriter m_sharedVideoFrameWriter;
#endif
};

ALWAYS_INLINE void RemoteQueueProxy::sendSubmit(const Vector<Ref<::WebGPU::CommandBuffer>>& commandBuffers)
{
    Messages::RemoteQueue::sendSubmit(protect(streamClientConnection()), m_backing, WTF::compactMap(commandBuffers, [&](auto& commandBuffer) -> std::optional<WebGPUCommandBufferIdentifier> {
        return downcast<RemoteCommandBufferProxy>(commandBuffer).backing();
    }));
}

} // namespace WebKit::WebGPU

SPECIALIZE_TYPE_TRAITS_BEGIN(WebKit::WebGPU::RemoteQueueProxy)
    // In the Web Process, every WebGPU::Queue is a RemoteQueueProxy.
    static bool isType(const ::WebGPU::Queue&) { return true; }
SPECIALIZE_TYPE_TRAITS_END()

inline WebKit::WebGPU::RemoteQueueProxy& WebKit::WebGPU::RemoteQueueProxy::from(::WebGPU::Queue& queue) { return downcast<WebKit::WebGPU::RemoteQueueProxy>(queue); }

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
