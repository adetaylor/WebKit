// swift-format-ignore-file: AvoidRetroactiveConformances
//
// Copyright (c) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
import WebGPU_Private.WebGPUCAPIBoundary
import WebGPU_Private.WebGPUCpp

// The handles are not Sendable: the reference count is atomic, but the object behind a handle is not safe to call
// from two threads at once.
// FIXME: Remove these lines when the C handle types are marked not Sendable where WebGPU.h declares them.
@available(*, unavailable)
extension WGPUAdapterImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUBindGroupImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUBindGroupLayoutImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUBufferImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUCommandBufferImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUCommandEncoderImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUComputePassEncoderImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUComputePipelineImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUDeviceImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUExternalTextureImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUInstanceImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUPipelineLayoutImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUSurfaceImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUQuerySetImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUQueueImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPURenderBundleImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPURenderBundleEncoderImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPURenderPassEncoderImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPURenderPipelineImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUSamplerImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUShaderModuleImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUTextureImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUTextureViewImpl: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUTexelCopyBufferInfo: @retroactive Sendable {}
@available(*, unavailable)
extension WGPUTexelCopyTextureInfo: @retroactive Sendable {}

// Nor are the objects of the WebGPU C++ API that fromAPI returns for a handle, or that a member returns.
// FIXME: Replace these lines with SWIFT_NONSENDABLE (WTF/wtf/SwiftBridging.h) on the classes in WebGPUCpp.h, as WTF
// does for its own classes.
@available(*, unavailable)
extension WebGPU.Adapter: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.BindGroup: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.BindGroupLayout: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Buffer: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.CommandBuffer: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.CommandEncoder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.ComputePassEncoder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.ComputePipeline: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Device: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.ExternalTexture: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Instance: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.PipelineLayout: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.PresentationContext: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.QuerySet: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Queue: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.RenderBundle: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.RenderBundleEncoder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.RenderPassEncoder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.RenderPipeline: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Sampler: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.ShaderModule: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.Texture: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.TextureView: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.XRBinding: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.XRProjectionLayer: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.XRSubImage: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.XRView: @retroactive Sendable {}

// Nor are the descriptor builders: a copy of a builder shares the reference counts of its members, which are not atomic.
// FIXME: Replace these lines with SWIFT_NONSENDABLE on the builder classes in CAPIDescriptorBuilders.h.
@available(*, unavailable)
extension WebGPU.CAPI.PipelineLayoutBuilder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.CAPI.BindGroupBuilder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.CAPI.ComputePipelineBuilder: @retroactive Sendable {}
@available(*, unavailable)
extension WebGPU.CAPI.RenderPipelineBuilder: @retroactive Sendable {}

// The handles of the WebGPU C API for objects of the WebGPU C++ API, declared in WebGPUCAPIHandles.h. The result is
// returned at +1: the retain is the wgpuXAddRef of the API notes, and the caller releases it with wgpuXRelease.
extension WebGPU {
    @cxx
    @implementation
    public static func retainCAPIHandle(_ instance: WebGPU.Instance) -> WGPUInstance {
        WebGPU.CAPI.toAPI(instance)
    }

    @cxx
    @implementation
    public static func retainCAPIHandle(_ device: WebGPU.Device) -> WGPUDevice {
        WebGPU.CAPI.toAPI(device)
    }

    @cxx
    @implementation
    public static func retainCAPIHandle(_ texture: WebGPU.Texture) -> WGPUTexture {
        WebGPU.CAPI.toAPI(texture)
    }
}
