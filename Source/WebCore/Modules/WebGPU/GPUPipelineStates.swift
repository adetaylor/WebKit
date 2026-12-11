// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import CxxStdlib
internal import WebCore_Private.Core.GPUBindGroupLayoutEntry
internal import WebCore_Private.Core.GPUBlendComponent
internal import WebCore_Private.Core.GPUBlendState
internal import WebCore_Private.Core.GPUBufferBindingLayout
internal import WebCore_Private.Core.GPUColorTargetState
internal import WebCore_Private.Core.GPUDepthStencilState
internal import WebCore_Private.Core.GPUExternalTextureBindingLayout
internal import WebCore_Private.Core.GPUFragmentState
internal import WebCore_Private.Core.GPUMultisampleState
internal import WebCore_Private.Core.GPUPrimitiveState
internal import WebCore_Private.Core.GPUSamplerBindingLayout
internal import WebCore_Private.Core.GPUStencilFaceState
internal import WebCore_Private.Core.GPUStorageTextureBindingLayout
internal import WebCore_Private.Core.GPUTextureBindingLayout
internal import WebCore_Private.Core.GPUVertexAttribute
internal import WebCore_Private.Core.WebGPUColorTargetState
internal import WebCore_Private.Core.WebGPUDepthStencilState
internal import wtf

extension WebCore {
    static func convertToBacking(_ component: WebCore.GPUBlendComponent) -> WebGPU.BlendComponent {
        WebGPU.BlendComponent(
            operation: WebCore.convertToBacking(component.operation),
            srcFactor: WebCore.convertToBacking(component.srcFactor),
            dstFactor: WebCore.convertToBacking(component.dstFactor)
        )
    }

    static func convertToBacking(_ state: WebCore.GPUBlendState) -> WebGPU.BlendState {
        WebGPU.BlendState(
            color: WebCore.convertToBacking(state.color),
            alpha: WebCore.convertToBacking(state.alpha)
        )
    }

    static func convertToBacking(_ layout: WebCore.GPUBufferBindingLayout) -> WebGPU.BufferBindingLayout {
        WebGPU.BufferBindingLayout(
            type: WebCore.convertToBacking(layout.type),
            hasDynamicOffset: layout.hasDynamicOffset,
            minBindingSize: layout.minBindingSize
        )
    }

    static func convertToBacking(_ layout: WebCore.GPUSamplerBindingLayout) -> WebGPU.SamplerBindingLayout {
        WebGPU.SamplerBindingLayout(type: WebCore.convertToBacking(layout.type))
    }

    static func convertToBacking(_ layout: WebCore.GPUTextureBindingLayout) -> WebGPU.TextureBindingLayout {
        WebGPU.TextureBindingLayout(
            sampleType: WebCore.convertToBacking(layout.sampleType),
            viewDimension: WebCore.convertToBacking(layout.viewDimension),
            multisampled: layout.multisampled
        )
    }

    static func convertToBacking(_ layout: WebCore.GPUStorageTextureBindingLayout) -> WebGPU.StorageTextureBindingLayout {
        WebGPU.StorageTextureBindingLayout(
            access: WebCore.convertToBacking(layout.access),
            format: WebCore.convertToBacking(layout.format),
            viewDimension: WebCore.convertToBacking(layout.viewDimension)
        )
    }

    static func convertToBacking(_ layout: WebCore.GPUExternalTextureBindingLayout) -> WebGPU.ExternalTextureBindingLayout {
        WebGPU.ExternalTextureBindingLayout()
    }

    @cxx
    @implementation
    static func convertToBacking(_ entry: WebCore.GPUBindGroupLayoutEntry) -> WebGPU.BindGroupLayoutEntry {
        var result = WebGPU.BindGroupLayoutEntry()
        result.binding = entry.binding
        result.visibility = WebCore.convertShaderStageFlagsToBacking(entry.visibility)
        if let buffer = Optional(fromCxx: entry.buffer) {
            result.buffer = .init(WebCore.convertToBacking(buffer))
        }
        if let sampler = Optional(fromCxx: entry.sampler) {
            result.sampler = .init(WebCore.convertToBacking(sampler))
        }
        if let texture = Optional(fromCxx: entry.texture) {
            result.texture = .init(WebCore.convertToBacking(texture))
        }
        if let storageTexture = Optional(fromCxx: entry.storageTexture) {
            result.storageTexture = .init(WebCore.convertToBacking(storageTexture))
        }
        if let externalTexture = Optional(fromCxx: entry.externalTexture) {
            result.externalTexture = .init(WebCore.convertToBacking(externalTexture))
        }
        return result
    }

    @cxx
    @implementation
    static func convertToBacking(_ state: WebCore.GPUMultisampleState) -> WebGPU.MultisampleState {
        WebGPU.MultisampleState(
            count: state.count,
            mask: state.mask,
            alphaToCoverageEnabled: state.alphaToCoverageEnabled
        )
    }

    @cxx
    @implementation
    static func convertToBacking(_ state: WebCore.GPUPrimitiveState) -> WebGPU.PrimitiveState {
        var result = WebGPU.PrimitiveState()
        result.topology = WebCore.convertToBacking(state.topology)
        if let stripIndexFormat = Optional(fromCxx: state.stripIndexFormat) {
            result.stripIndexFormat = .init(WebCore.convertToBacking(stripIndexFormat))
        }
        result.frontFace = WebCore.convertToBacking(state.frontFace)
        result.cullMode = WebCore.convertToBacking(state.cullMode)
        result.unclippedDepth = state.unclippedDepth
        return result
    }

    static func convertToBacking(_ state: WebCore.GPUStencilFaceState) -> WebGPU.StencilFaceState {
        WebGPU.StencilFaceState(
            compare: WebCore.convertToBacking(state.compare),
            failOp: WebCore.convertToBacking(state.failOp),
            depthFailOp: WebCore.convertToBacking(state.depthFailOp),
            passOp: WebCore.convertToBacking(state.passOp)
        )
    }

    @cxx
    @implementation
    static func convertToBacking(_ state: WebCore.GPUDepthStencilState) -> WebCore.WebGPUDepthStencilState {
        var result = WebCore.WebGPUDepthStencilState()
        result.format = WebCore.convertToBacking(state.format)
        result.depthWriteEnabled = state.depthWriteEnabled
        if let depthCompare = Optional(fromCxx: state.depthCompare) {
            result.depthCompare = .init(WebCore.convertToBacking(depthCompare))
        }
        result.stencilFront = WebCore.convertToBacking(Optional(fromCxx: state.stencilFront) ?? WebCore.GPUStencilFaceState())
        result.stencilBack = WebCore.convertToBacking(Optional(fromCxx: state.stencilBack) ?? WebCore.GPUStencilFaceState())
        result.stencilReadMask = .init(state.stencilReadMask)
        result.stencilWriteMask = .init(state.stencilWriteMask)
        result.depthBias = state.depthBias
        result.depthBiasSlopeScale = state.depthBiasSlopeScale
        result.depthBiasClamp = state.depthBiasClamp
        return result
    }

    @cxx
    @implementation
    static func convertToBacking(_ attribute: WebCore.GPUVertexAttribute) -> WebGPU.VertexAttribute {
        WebGPU.VertexAttribute(
            format: WebCore.convertToBacking(attribute.format),
            offset: attribute.offset,
            shaderLocation: attribute.shaderLocation
        )
    }

    @cxx
    @implementation
    static func convertToBacking(_ targets: WebCore.VectorOptionalGPUColorTargetState) -> WebCore.VectorOptionalWebGPUColorTargetState {
        var result = WebCore.VectorOptionalWebGPUColorTargetState(targets.size())
        for index in 0..<targets.size() {
            if let target = Optional(fromCxx: targets[index]) {
                result[index] = .init(convertToBacking(target))
            }
        }
        return result
    }

    @cxx
    @implementation
    static func usesBlendConstant(_ component: WebGPU.BlendComponent) -> Bool {
        component.srcFactor == .Constant
            || component.srcFactor == .OneMinusConstant
            || component.dstFactor == .Constant
            || component.dstFactor == .OneMinusConstant
    }

    @cxx
    @implementation
    static func usesBlendConstant(_ blendState: WebGPU.BlendState) -> Bool {
        usesBlendConstant(blendState.color) || usesBlendConstant(blendState.alpha)
    }

    private static func convertToBacking(_ state: WebCore.GPUColorTargetState) -> WebCore.WebGPUColorTargetState {
        var result = WebCore.WebGPUColorTargetState()
        result.format = WebCore.convertToBacking(state.format)
        if let blend = Optional(fromCxx: state.blend) {
            result.blend = .init(WebCore.convertToBacking(blend))
        }
        result.writeMask = state.writeMask
        return result
    }
}
