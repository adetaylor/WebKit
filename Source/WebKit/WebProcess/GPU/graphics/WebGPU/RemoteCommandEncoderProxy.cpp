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
#include "RemoteCommandEncoderProxy.h"

#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "RemoteCommandBufferProxy.h"
#include "RemoteCommandEncoderMessages.h"
#include "RemoteComputePassEncoderProxy.h"
#include "RemoteRenderPassEncoderProxy.h"
#include <wtf/TZoneMallocInlines.h>

namespace WebKit::WebGPU {

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteCommandEncoderProxy);

RemoteCommandEncoderProxy::RemoteCommandEncoderProxy(RemoteGPUProxy& root, WebGPUCommandEncoderIdentifier identifier)
    : m_backing(identifier)
    , m_root(root)
{
}

ALWAYS_INLINE_CALLEE RefPtr<::WebGPU::CommandBuffer> RemoteCommandEncoderProxy::makeCommandBuffer(WebGPUCommandBufferIdentifier identifier, const ::WebGPU::CommandBufferDescriptor& descriptor)
{
    Ref result = RemoteCommandBufferProxy::create(m_root, identifier);
    result->sendSetLabel(descriptor.label);
    return result;
}

RemoteCommandEncoderProxy::~RemoteCommandEncoderProxy()
{
    auto sendResult = send(Messages::RemoteCommandEncoder::Destruct());
    UNUSED_VARIABLE(sendResult);
}

RefPtr<::WebGPU::RenderPassEncoder> RemoteCommandEncoderProxy::beginInvalidRenderPass(String&& error)
{
    auto identifier = WebGPURenderPassEncoderIdentifier::generate();
    auto sendResult = send(Messages::RemoteCommandEncoder::BeginInvalidRenderPass(WTF::move(error), identifier));
    if (sendResult != IPC::Error::NoError)
        return nullptr;

    return RemoteRenderPassEncoderProxy::create(*this, identifier);
}

RefPtr<::WebGPU::ComputePassEncoder> RemoteCommandEncoderProxy::beginInvalidComputePass(String&& error)
{
    auto identifier = WebGPUComputePassEncoderIdentifier::generate();
    auto sendResult = send(Messages::RemoteCommandEncoder::BeginInvalidComputePass(WTF::move(error), identifier));
    if (sendResult != IPC::Error::NoError)
        return nullptr;

    return RemoteComputePassEncoderProxy::create(*this, identifier);
}

void RemoteCommandEncoderProxy::makeInvalid(String&& error)
{
    auto sendResult = send(Messages::RemoteCommandEncoder::MakeInvalid(WTF::move(error)));
    UNUSED_VARIABLE(sendResult);
}

} // namespace WebKit::WebGPU

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
