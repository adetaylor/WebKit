/*
 * Copyright (c) 2021-2023 Apple Inc. All rights reserved.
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

#if !__has_feature(objc_arc)
#error This header requires ARC. Include it only from files compiled with -fobjc-arc.
#endif

#import <WebGPU/WebGPU.h>
#import <WebGPU/WebGPUCpp.h>
#import <wtf/CompletionHandler.h>
#import <wtf/SwiftBridging.h>

// The conversions between the handles of the C API and the objects behind them. The Metal
// implementation itself never includes the headers of the C API.

namespace WebGPU::CAPI {

// The handles of the C API are the objects of the C++ API, so these conversions do not depend on
// the implementation that created the objects. A WGPUInstance is the instance of the C++ API too.

inline WebGPU::Adapter& fromAPI(WGPUAdapter _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Adapter*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUAdapter toAPI(WebGPU::Adapter& object)
{
    return reinterpret_cast<WGPUAdapter>(&object);
}

inline WebGPU::BindGroup& fromAPI(WGPUBindGroup _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::BindGroup*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUBindGroup toAPI(WebGPU::BindGroup& object)
{
    return reinterpret_cast<WGPUBindGroup>(&object);
}

inline WebGPU::BindGroupLayout& fromAPI(WGPUBindGroupLayout _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::BindGroupLayout*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUBindGroupLayout toAPI(WebGPU::BindGroupLayout& object)
{
    return reinterpret_cast<WGPUBindGroupLayout>(&object);
}

inline WebGPU::Buffer& fromAPI(WGPUBuffer _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Buffer*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUBuffer toAPI(WebGPU::Buffer& object)
{
    return reinterpret_cast<WGPUBuffer>(&object);
}

inline WebGPU::CommandBuffer& fromAPI(WGPUCommandBuffer _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::CommandBuffer*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUCommandBuffer toAPI(WebGPU::CommandBuffer& object)
{
    return reinterpret_cast<WGPUCommandBuffer>(&object);
}

inline WebGPU::CommandEncoder& fromAPI(WGPUCommandEncoder _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::CommandEncoder*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUCommandEncoder toAPI(WebGPU::CommandEncoder& object)
{
    return reinterpret_cast<WGPUCommandEncoder>(&object);
}

inline WebGPU::ComputePassEncoder& fromAPI(WGPUComputePassEncoder _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::ComputePassEncoder*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUComputePassEncoder toAPI(WebGPU::ComputePassEncoder& object)
{
    return reinterpret_cast<WGPUComputePassEncoder>(&object);
}

inline WebGPU::ComputePipeline& fromAPI(WGPUComputePipeline _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::ComputePipeline*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUComputePipeline toAPI(WebGPU::ComputePipeline& object)
{
    return reinterpret_cast<WGPUComputePipeline>(&object);
}

inline WebGPU::Device& fromAPI(WGPUDevice _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Device*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUDevice toAPI(WebGPU::Device& object)
{
    return reinterpret_cast<WGPUDevice>(&object);
}

inline WebGPU::ExternalTexture& fromAPI(WGPUExternalTexture _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::ExternalTexture*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUExternalTexture toAPI(WebGPU::ExternalTexture& object)
{
    return reinterpret_cast<WGPUExternalTexture>(&object);
}

inline WebGPU::Instance& fromAPI(WGPUInstance _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Instance*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUInstance toAPI(WebGPU::Instance& object)
{
    return reinterpret_cast<WGPUInstance>(&object);
}

inline WebGPU::PipelineLayout& fromAPI(WGPUPipelineLayout _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::PipelineLayout*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUPipelineLayout toAPI(WebGPU::PipelineLayout& object)
{
    return reinterpret_cast<WGPUPipelineLayout>(&object);
}

inline WebGPU::PresentationContext& fromAPI(WGPUSurface _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::PresentationContext*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUSurface toAPI(WebGPU::PresentationContext& object)
{
    return reinterpret_cast<WGPUSurface>(&object);
}

inline WebGPU::QuerySet& fromAPI(WGPUQuerySet _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::QuerySet*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUQuerySet toAPI(WebGPU::QuerySet& object)
{
    return reinterpret_cast<WGPUQuerySet>(&object);
}

inline WebGPU::Queue& fromAPI(WGPUQueue _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Queue*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUQueue toAPI(WebGPU::Queue& object)
{
    return reinterpret_cast<WGPUQueue>(&object);
}

inline WebGPU::RenderBundle& fromAPI(WGPURenderBundle _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::RenderBundle*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPURenderBundle toAPI(WebGPU::RenderBundle& object)
{
    return reinterpret_cast<WGPURenderBundle>(&object);
}

inline WebGPU::RenderBundleEncoder& fromAPI(WGPURenderBundleEncoder _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::RenderBundleEncoder*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPURenderBundleEncoder toAPI(WebGPU::RenderBundleEncoder& object)
{
    return reinterpret_cast<WGPURenderBundleEncoder>(&object);
}

inline WebGPU::RenderPassEncoder& fromAPI(WGPURenderPassEncoder _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::RenderPassEncoder*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPURenderPassEncoder toAPI(WebGPU::RenderPassEncoder& object)
{
    return reinterpret_cast<WGPURenderPassEncoder>(&object);
}

inline WebGPU::RenderPipeline& fromAPI(WGPURenderPipeline _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::RenderPipeline*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPURenderPipeline toAPI(WebGPU::RenderPipeline& object)
{
    return reinterpret_cast<WGPURenderPipeline>(&object);
}

inline WebGPU::Sampler& fromAPI(WGPUSampler _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Sampler*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUSampler toAPI(WebGPU::Sampler& object)
{
    return reinterpret_cast<WGPUSampler>(&object);
}

inline WebGPU::ShaderModule& fromAPI(WGPUShaderModule _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::ShaderModule*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUShaderModule toAPI(WebGPU::ShaderModule& object)
{
    return reinterpret_cast<WGPUShaderModule>(&object);
}

inline WebGPU::Texture& fromAPI(WGPUTexture _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::Texture*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUTexture toAPI(WebGPU::Texture& object)
{
    return reinterpret_cast<WGPUTexture>(&object);
}

inline WebGPU::TextureView& fromAPI(WGPUTextureView _Nonnull handle)
{
    return *reinterpret_cast<WebGPU::TextureView*>(handle);
}

inline SWIFT_RETURNS_UNRETAINED WGPUTextureView toAPI(WebGPU::TextureView& object)
{
    return reinterpret_cast<WGPUTextureView>(&object);
}

// The handle of a new reference, for the C API. The handle of an object is its WebGPU::X.
template <typename T>
inline auto releaseToAPI(Ref<T>&& pointer)
{
    return toAPI(pointer.leakRef());
}

template <typename T>
inline auto releaseToAPI(RefPtr<T>&& pointer) -> decltype(toAPI(*pointer))
{
    // FIXME: We shouldn't need this, because invalid objects should be created instead of returning nullptr.
    if (pointer)
        return toAPI(*pointer.leakRef());
    return nullptr;
}

// Runs the work that the futures of the instance's C API wait for. The event manager is C++ that a
// Swift entry does not reach: it is not a shared reference.
// FIXME: Remove this when the event manager is Swift.
WEBGPU_EXPORT void processEvents(WebGPU::Instance&);

} // namespace WebGPU::CAPI

// The SwiftReleaseOp of each handle type in WebGPU_Private.apinotes. The Instance keeps wgpuInstanceRelease(),
// which destroys the instance first.
#define WEBGPU_FOR_EACH_SWIFT_RELEASED_HANDLE(macro) \
    macro(Adapter) \
    macro(BindGroup) \
    macro(BindGroupLayout) \
    macro(Buffer) \
    macro(CommandBuffer) \
    macro(CommandEncoder) \
    macro(ComputePassEncoder) \
    macro(ComputePipeline) \
    macro(Device) \
    macro(ExternalTexture) \
    macro(PipelineLayout) \
    macro(QuerySet) \
    macro(Queue) \
    macro(RenderBundle) \
    macro(RenderBundleEncoder) \
    macro(RenderPassEncoder) \
    macro(RenderPipeline) \
    macro(Sampler) \
    macro(ShaderModule) \
    macro(Surface) \
    macro(Texture) \
    macro(TextureView)

#define WEBGPU_DECLARE_SWIFT_RELEASE(Name) \
    extern "C" void wgpu##Name##ReleaseFromSwift(WGPU##Name _Nonnull);
WEBGPU_FOR_EACH_SWIFT_RELEASED_HANDLE(WEBGPU_DECLARE_SWIFT_RELEASE)
#undef WEBGPU_DECLARE_SWIFT_RELEASE
