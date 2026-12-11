/*
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

#include "WebGPUBindGroupDescriptor.h"
#include "WebGPUBindGroupEntry.h"
#include "WebGPUBindGroupLayoutDescriptor.h"
#include "WebGPUBufferBinding.h"
#include "WebGPUCanvasConfiguration.h"
#include "WebGPUComputePassDescriptor.h"
#include "WebGPUComputePipelineDescriptor.h"
#include "WebGPUDeviceDescriptor.h"
#include "WebGPUExternalTextureDescriptor.h"
#include "WebGPUFragmentState.h"
#include "WebGPUIdentifier.h"
#include "WebGPUImageCopyBuffer.h"
#include "WebGPUImageCopyExternalImage.h"
#include "WebGPUImageCopyTexture.h"
#include "WebGPUImageCopyTextureTagged.h"
#include "WebGPUObjectDescriptorBase.h"
#include "WebGPUPipelineLayoutDescriptor.h"
#include "WebGPUPresentationContextDescriptor.h"
#include "WebGPUProgrammableStage.h"
#include "WebGPURenderBundleEncoderDescriptor.h"
#include "WebGPURenderPassColorAttachment.h"
#include "WebGPURenderPassDepthStencilAttachment.h"
#include "WebGPURenderPassDescriptor.h"
#include "WebGPURenderPassTimestampWrites.h"
#include "WebGPURenderPipelineDescriptor.h"
#include "WebGPUShaderModuleDescriptor.h"
#include "WebGPUTextureDescriptor.h"
#include "WebGPUVertexBufferLayout.h"
#include "WebGPUVertexState.h"
#include <WebCore/WebGPUCppAPI.h>
#include <WebCore/WebGPUExternalTextureDescriptor.h>
#include <WebCore/WebGPUImageCopyExternalImage.h>
#include <WebCore/WebGPUImageCopyTextureTagged.h>
#include <WebCore/WebGPUObjectDescriptorBase.h>
#include <WebCore/WebGPUPresentationContextDescriptor.h>
#include <optional>

// Swift imports a function that takes a SWIFT_VIEW type by value as unsafe unless the argument is noescape. Clang warns
// that noescape is ignored on an argument that is not a pointer, so only Swift's importer sees it.
#if defined(__swift__)
#define WEBGPU_NOESCAPE_VIEW [[clang::noescape]] // NOLINT: check-webkit-style does not understand annotations.
#else
#define WEBGPU_NOESCAPE_VIEW
#endif

namespace WebKit::WebGPU {

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation.
using OptionalBindGroupDescriptor = std::optional<BindGroupDescriptor>;
using OptionalBindGroupEntry = std::optional<BindGroupEntry>;
using OptionalBindGroupLayoutDescriptor = std::optional<BindGroupLayoutDescriptor>;
using OptionalBufferBinding = std::optional<BufferBinding>;
using OptionalCanvasConfiguration = std::optional<CanvasConfiguration>;
using OptionalComputePassDescriptor = std::optional<ComputePassDescriptor>;
using OptionalComputePipelineDescriptor = std::optional<ComputePipelineDescriptor>;
using OptionalDeviceDescriptor = std::optional<DeviceDescriptor>;
using OptionalExternalTextureDescriptor = std::optional<ExternalTextureDescriptor>;
using OptionalFragmentState = std::optional<FragmentState>;
using OptionalImageCopyBuffer = std::optional<ImageCopyBuffer>;
using OptionalImageCopyExternalImage = std::optional<ImageCopyExternalImage>;
#if PLATFORM(COCOA) && ENABLE(VIDEO)
using OptionalImageCopyExternalImageVideoSource = std::optional<ImageCopyExternalImageVideoSource>;
#endif
using OptionalImageCopyTexture = std::optional<ImageCopyTexture>;
using OptionalImageCopyTextureTagged = std::optional<ImageCopyTextureTagged>;
using OptionalObjectDescriptorBase = std::optional<ObjectDescriptorBase>;
using OptionalPipelineLayoutDescriptor = std::optional<PipelineLayoutDescriptor>;
using OptionalPresentationContextDescriptor = std::optional<PresentationContextDescriptor>;
using OptionalProgrammableStage = std::optional<ProgrammableStage>;
using OptionalRenderBundleEncoderDescriptor = std::optional<RenderBundleEncoderDescriptor>;
using OptionalRenderPassColorAttachment = std::optional<RenderPassColorAttachment>;
using OptionalRenderPassDepthStencilAttachment = std::optional<RenderPassDepthStencilAttachment>;
using OptionalRenderPassDescriptor = std::optional<RenderPassDescriptor>;
using OptionalRenderPassTimestampWrites = std::optional<RenderPassTimestampWrites>;
using OptionalShaderModuleDescriptor = std::optional<ShaderModuleDescriptor>;
using OptionalTextureDescriptor = std::optional<TextureDescriptor>;
using OptionalVertexBufferLayout = std::optional<VertexBufferLayout>;
// FIXME: Swift copies a C++ value into a std::optional, where C++ moves it.
inline OptionalBindGroupDescriptor makeOptional(BindGroupDescriptor value) { return WTF::move(value); }
inline OptionalBindGroupLayoutDescriptor makeOptional(BindGroupLayoutDescriptor value) { return WTF::move(value); }
inline OptionalComputePassDescriptor makeOptional(ComputePassDescriptor value) { return WTF::move(value); }
inline OptionalComputePipelineDescriptor makeOptional(ComputePipelineDescriptor value) { return WTF::move(value); }
inline OptionalFragmentState makeOptional(FragmentState value) { return WTF::move(value); }
inline OptionalProgrammableStage makeOptional(ProgrammableStage value) { return WTF::move(value); }
inline OptionalRenderBundleEncoderDescriptor makeOptional(RenderBundleEncoderDescriptor value) { return WTF::move(value); }
inline OptionalTextureDescriptor makeOptional(TextureDescriptor value) { return WTF::move(value); }
inline OptionalVertexBufferLayout makeOptional(VertexBufferLayout value) { return WTF::move(value); }
// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation.
using BindGroupLayoutIdentifierVector = Vector<WebGPUBindGroupLayoutIdentifier>;
using OptionalRenderPassAttachmentViewIdentifier = std::optional<WebGPURenderPassAttachmentViewIdentifier>;

// FIXME: Swift cannot initialize a C++ derived aggregate.
inline BindGroupDescriptor makeBindGroupDescriptor(WebGPUBindGroupLayoutIdentifier bindGroupLayout) { return { { }, bindGroupLayout, { } }; }
inline ComputePipelineDescriptor makeComputePipelineDescriptor(ProgrammableStage compute) { return { { }, WTF::move(compute) }; }
inline FragmentState makeFragmentState(ProgrammableStage stage) { return { WTF::move(stage), { } }; }
inline ImageCopyBuffer makeImageCopyBuffer(ImageDataLayout layout, WebGPUBufferIdentifier buffer) { return { layout, buffer }; }
inline ImageCopyTextureTagged makeImageCopyTextureTagged(ImageCopyTexture texture, WebCore::PredefinedColorSpace colorSpace, bool premultipliedAlpha) { return { texture, colorSpace, premultipliedAlpha }; }

// FIXME: (rdar://155050719) Swift cannot make a C++ variant.
inline BindGroupEntry makeBindGroupEntry(uint32_t binding, WebGPUSamplerIdentifier sampler) { return { binding, { sampler } }; }
inline BindGroupEntry makeBindGroupEntry(uint32_t binding, WebGPUTextureIdentifier texture) { return { binding, { texture } }; }
inline BindGroupEntry makeBindGroupEntry(uint32_t binding, WebGPUTextureViewIdentifier textureView) { return { binding, { textureView } }; }
inline BindGroupEntry makeBindGroupEntry(uint32_t binding, BufferBinding bufferBinding) { return { binding, { WTF::move(bufferBinding) } }; }
inline BindGroupEntry makeBindGroupEntry(uint32_t binding, WebGPUExternalTextureIdentifier externalTexture) { return { binding, { externalTexture } }; }
inline WebGPURenderPassAttachmentViewIdentifier makeRenderPassAttachmentViewIdentifier(WebGPUTextureViewIdentifier textureView) { return textureView; }
inline WebGPURenderPassAttachmentViewIdentifier makeRenderPassAttachmentViewIdentifier(WebGPUTextureIdentifier texture) { return texture; }

// FIXME: (rdar://155050719) Swift cannot read a C++ variant's alternatives.
inline std::optional<WebCore::MediaPlayerIdentifier> videoBackingMediaPlayerIdentifier(const WebCore::WebGPUExternalTextureDescriptor& descriptor)
{
    auto* identifier = std::get_if<std::optional<WebCore::MediaPlayerIdentifier>>(&descriptor.videoBacking);
    return identifier ? *identifier : std::nullopt;
}

#if PLATFORM(COCOA) && ENABLE(VIDEO)
inline std::optional<WebCore::MediaPlayerIdentifier> videoSourceMediaPlayerIdentifier(const WebCore::WebGPUExternalImageSource& source)
{
    auto* identifier = source.videoSource ? std::get_if<std::optional<WebCore::MediaPlayerIdentifier>>(&*source.videoSource) : nullptr;
    return identifier ? *identifier : std::nullopt;
}
#endif

// Serializes the Web Process descriptors, replacing each object with its identifier in the GPU Process.
// Returns std::nullopt if the descriptor cannot be serialized.
std::optional<BindGroupDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::BindGroupDescriptor);
std::optional<BindGroupLayoutDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::BindGroupLayoutDescriptor);
std::optional<BufferBinding> serialize(::WebGPU::BufferBinding);
std::optional<CanvasConfiguration> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::CanvasConfiguration);
std::optional<ComputePassDescriptor> serialize(::WebGPU::ComputePassDescriptor);
std::optional<ComputePipelineDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::ComputePipelineDescriptor);
std::optional<DeviceDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::DeviceDescriptor);
std::optional<ExternalTextureDescriptor> serialize(WebCore::WebGPUExternalTextureDescriptor);
std::optional<FragmentState> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::FragmentState);
std::optional<ImageCopyBuffer> serialize(::WebGPU::TexelCopyBufferInfo);
std::optional<ImageCopyExternalImage> serialize(WebCore::WebGPUExternalImageSource);
#if PLATFORM(COCOA) && ENABLE(VIDEO)
std::optional<ImageCopyExternalImageVideoSource> serializeVideoSource(WebCore::WebGPUExternalImageSource);
#endif
std::optional<ImageCopyTexture> serialize(::WebGPU::TexelCopyTextureInfo);
std::optional<ImageCopyTextureTagged> serialize(WebCore::WebGPUImageCopyTextureTagged);
NODELETE std::optional<ObjectDescriptorBase> serialize(WebCore::WebGPUObjectDescriptorBase);
std::optional<PipelineLayoutDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::PipelineLayoutDescriptor);
std::optional<PresentationContextDescriptor> serialize(WebCore::WebGPUPresentationContextDescriptor);
std::optional<ProgrammableStage> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::ProgrammableStage);
std::optional<RenderBundleEncoderDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::RenderBundleEncoderDescriptor);
std::optional<RenderPassColorAttachment> serialize(::WebGPU::RenderPassColorAttachment);
std::optional<RenderPassDepthStencilAttachment> serialize(::WebGPU::RenderPassDepthStencilAttachment);
std::optional<RenderPassDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::RenderPassDescriptor);
std::optional<RenderPassTimestampWrites> serialize(::WebGPU::PassTimestampWrites);
std::optional<RenderPipelineDescriptor> serialize(const ::WebGPU::RenderPipelineDescriptor&);
std::optional<ShaderModuleDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::ShaderModuleDescriptor);
std::optional<TextureDescriptor> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::TextureDescriptor);
std::optional<VertexBufferLayout> serialize(WEBGPU_NOESCAPE_VIEW ::WebGPU::VertexBufferLayout);
std::optional<VertexState> serialize(const ::WebGPU::VertexState&);

} // namespace WebKit::WebGPU

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
