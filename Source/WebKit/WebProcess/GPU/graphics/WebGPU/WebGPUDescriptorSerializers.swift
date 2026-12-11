// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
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

#if ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_WEBGPU_SWIFT

internal import CxxStdlib
internal import WebKit_Internal
internal import WebCore_Private
internal import WebGPU_Private
internal import wtf

// FIXME: A span of a function's own borrowed parameter cannot outlive its statement.
extension WebKit.WebGPU {
    @cxx
    @implementation
    public static func serialize(_ bindGroupDescriptor: WebGPU.BindGroupDescriptor) -> WebKit.WebGPU.OptionalBindGroupDescriptor {
        serialized(bindGroupDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(
        _ bindGroupLayoutDescriptor: WebGPU.BindGroupLayoutDescriptor
    ) -> WebKit.WebGPU.OptionalBindGroupLayoutDescriptor {
        serialized(bindGroupLayoutDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(_ bufferBinding: WebGPU.BufferBinding) -> WebKit.WebGPU.OptionalBufferBinding {
        .init(
            WebKit.WebGPU.BufferBinding(
                buffer: WebKit.WebGPU.identifier(bufferBinding.buffer.get()),
                offset: bufferBinding.offset,
                size: bufferBinding.size
            )
        )
    }

    @cxx
    @implementation
    public static func serialize(_ canvasConfiguration: WebGPU.CanvasConfiguration) -> WebKit.WebGPU.OptionalCanvasConfiguration {
        serialized(canvasConfiguration)
    }

    @cxx
    @implementation
    public static func serialize(_ computePassDescriptor: WebGPU.ComputePassDescriptor) -> WebKit.WebGPU.OptionalComputePassDescriptor {
        var result = WebKit.WebGPU.ComputePassDescriptor()
        result.label = computePassDescriptor.label
        if let timestampWrites = Optional(fromCxx: computePassDescriptor.timestampWrites) {
            result.timestampWrites = WebKit.WebGPU.serialize(timestampWrites)
        }
        return WebKit.WebGPU.makeOptional(consume result)
    }

    @cxx
    @implementation
    public static func serialize(
        _ computePipelineDescriptor: WebGPU.ComputePipelineDescriptor
    ) -> WebKit.WebGPU.OptionalComputePipelineDescriptor {
        serialized(computePipelineDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(_ deviceDescriptor: WebGPU.DeviceDescriptor) -> WebKit.WebGPU.OptionalDeviceDescriptor {
        serialized(deviceDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(
        _ externalTextureDescriptor: WebCore.WebGPUExternalTextureDescriptor
    ) -> WebKit.WebGPU.OptionalExternalTextureDescriptor {
        var result = WebKit.WebGPU.ExternalTextureDescriptor()
        result.label = externalTextureDescriptor.label
        result.mediaIdentifier = WebKit.WebGPU.videoBackingMediaPlayerIdentifier(externalTextureDescriptor)
        result.colorSpace = externalTextureDescriptor.colorSpace
        result.visibleSize = externalTextureDescriptor.visibleSize
        return .init(result)
    }

    @cxx
    @implementation
    public static func serialize(_ fragmentState: WebGPU.FragmentState) -> WebKit.WebGPU.OptionalFragmentState {
        serialized(fragmentState)
    }

    @cxx
    @implementation
    public static func serialize(_ imageCopyBuffer: WebGPU.TexelCopyBufferInfo) -> WebKit.WebGPU.OptionalImageCopyBuffer {
        .init(WebKit.WebGPU.makeImageCopyBuffer(imageCopyBuffer.layout, WebKit.WebGPU.identifier(imageCopyBuffer.buffer.get())))
    }

    @cxx
    @implementation
    public static func serialize(
        _ imageCopyExternalImage: WebCore.WebGPUExternalImageSource
    ) -> WebKit.WebGPU.OptionalImageCopyExternalImage {
        var result = WebKit.WebGPU.ImageCopyExternalImage(
            origin: imageCopyExternalImage.origin,
            flipY: imageCopyExternalImage.flipY,
            imageBufferIdentifier: .init(),
            premultipliedAlpha: imageCopyExternalImage.premultipliedAlpha
        )
        if let imageBuffer = imageCopyExternalImage.imageBuffer.get() {
            result.imageBufferIdentifier = .init(imageBuffer.renderingResourceIdentifier())
        }
        return .init(result)
    }

    #if WTF_PLATFORM_COCOA && ENABLE_VIDEO
    @cxx
    @implementation
    public static func serializeVideoSource(
        _ imageCopyExternalImage: WebCore.WebGPUExternalImageSource
    ) -> WebKit.WebGPU.OptionalImageCopyExternalImageVideoSource {
        assert(imageCopyExternalImage.videoSource.hasValue)
        guard imageCopyExternalImage.videoSource.hasValue else {
            return .init()
        }
        // A frame which has no media player behind it has to travel through the shared video frame
        // memory instead, which only RemoteQueueProxy can write to, so it fills sharedFrame in.
        return .init(
            WebKit.WebGPU.ImageCopyExternalImageVideoSource(
                origin: imageCopyExternalImage.origin,
                flipY: imageCopyExternalImage.flipY,
                mediaIdentifier: WebKit.WebGPU.videoSourceMediaPlayerIdentifier(imageCopyExternalImage),
                sourceSize: imageCopyExternalImage.videoSourceSize,
                sharedFrame: .init()
            )
        )
    }
    #endif

    @cxx
    @implementation
    public static func serialize(_ imageCopyTexture: WebGPU.TexelCopyTextureInfo) -> WebKit.WebGPU.OptionalImageCopyTexture {
        .init(
            WebKit.WebGPU.ImageCopyTexture(
                texture: WebKit.WebGPU.identifier(imageCopyTexture.texture.get()),
                mipLevel: imageCopyTexture.mipLevel,
                origin: .init(imageCopyTexture.origin),
                aspect: imageCopyTexture.aspect
            )
        )
    }

    @cxx
    @implementation
    public static func serialize(
        _ imageCopyTextureTagged: WebCore.WebGPUImageCopyTextureTagged
    ) -> WebKit.WebGPU.OptionalImageCopyTextureTagged {
        // FIXME: (rdar://175273123) Swift cannot pass a C++ derived value where its base is taken.
        let texture = WebKit.WebGPU.ImageCopyTexture(
            texture: WebKit.WebGPU.identifier(imageCopyTextureTagged.texture.get()),
            mipLevel: imageCopyTextureTagged.mipLevel,
            origin: .init(imageCopyTextureTagged.origin),
            aspect: imageCopyTextureTagged.aspect
        )
        return .init(
            WebKit.WebGPU.makeImageCopyTextureTagged(texture, imageCopyTextureTagged.colorSpace, imageCopyTextureTagged.premultipliedAlpha)
        )
    }

    @cxx
    @implementation
    public static func serialize(_ objectDescriptorBase: WebCore.WebGPUObjectDescriptorBase) -> WebKit.WebGPU.OptionalObjectDescriptorBase {
        .init(WebKit.WebGPU.ObjectDescriptorBase(label: objectDescriptorBase.label))
    }

    @cxx
    @implementation
    public static func serialize(
        _ pipelineLayoutDescriptor: WebGPU.PipelineLayoutDescriptor
    ) -> WebKit.WebGPU.OptionalPipelineLayoutDescriptor {
        serialized(pipelineLayoutDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(
        _ presentationContextDescriptor: WebCore.WebGPUPresentationContextDescriptor
    ) -> WebKit.WebGPU.OptionalPresentationContextDescriptor {
        .init(
            WebKit.WebGPU.PresentationContextDescriptor(
                compositorIntegration: WebKit.WebGPU.identifier(presentationContextDescriptor.compositorIntegration.get())
            )
        )
    }

    @cxx
    @implementation
    public static func serialize(_ programmableStage: WebGPU.ProgrammableStage) -> WebKit.WebGPU.OptionalProgrammableStage {
        let stage = serialized(programmableStage)
        return WebKit.WebGPU.makeOptional(consume stage)
    }

    @cxx
    @implementation
    public static func serialize(
        _ renderBundleEncoderDescriptor: WebGPU.RenderBundleEncoderDescriptor
    ) -> WebKit.WebGPU.OptionalRenderBundleEncoderDescriptor {
        serialized(renderBundleEncoderDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(
        _ renderPassColorAttachment: WebGPU.RenderPassColorAttachment
    ) -> WebKit.WebGPU.OptionalRenderPassColorAttachment {
        var result = WebKit.WebGPU.RenderPassColorAttachment(
            view: attachmentViewIdentifier(renderPassColorAttachment.view),
            depthSlice: renderPassColorAttachment.depthSlice,
            resolveTarget: .init(),
            clearValue: .init(renderPassColorAttachment.clearValue),
            loadOp: renderPassColorAttachment.loadOp,
            storeOp: renderPassColorAttachment.storeOp
        )
        if let resolveTarget = Optional(fromCxx: renderPassColorAttachment.resolveTarget) {
            result.resolveTarget = WebKit.WebGPU.OptionalRenderPassAttachmentViewIdentifier(attachmentViewIdentifier(resolveTarget))
        }
        return .init(result)
    }

    @cxx
    @implementation
    public static func serialize(
        _ renderPassDepthStencilAttachment: WebGPU.RenderPassDepthStencilAttachment
    ) -> WebKit.WebGPU.OptionalRenderPassDepthStencilAttachment {
        .init(
            WebKit.WebGPU.RenderPassDepthStencilAttachment(
                view: attachmentViewIdentifier(renderPassDepthStencilAttachment.view),
                depthClearValue: renderPassDepthStencilAttachment.depthClearValue,
                depthLoadOp: renderPassDepthStencilAttachment.depthLoadOp,
                depthStoreOp: renderPassDepthStencilAttachment.depthStoreOp,
                depthReadOnly: renderPassDepthStencilAttachment.depthReadOnly,
                stencilClearValue: renderPassDepthStencilAttachment.stencilClearValue,
                stencilLoadOp: renderPassDepthStencilAttachment.stencilLoadOp,
                stencilStoreOp: renderPassDepthStencilAttachment.stencilStoreOp,
                stencilReadOnly: renderPassDepthStencilAttachment.stencilReadOnly
            )
        )
    }

    @cxx
    @implementation
    public static func serialize(_ renderPassDescriptor: WebGPU.RenderPassDescriptor) -> WebKit.WebGPU.OptionalRenderPassDescriptor {
        serialized(renderPassDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(
        _ renderPassTimestampWrite: WebGPU.PassTimestampWrites
    ) -> WebKit.WebGPU.OptionalRenderPassTimestampWrites {
        .init(
            WebKit.WebGPU.RenderPassTimestampWrites(
                querySet: WebKit.WebGPU.identifier(renderPassTimestampWrite.querySet.get()),
                beginningOfPassWriteIndex: renderPassTimestampWrite.beginningOfPassWriteIndex,
                endOfPassWriteIndex: renderPassTimestampWrite.endOfPassWriteIndex
            )
        )
    }

    @cxx
    @implementation
    public static func serialize(_ shaderModuleDescriptor: WebGPU.ShaderModuleDescriptor) -> WebKit.WebGPU.OptionalShaderModuleDescriptor {
        serialized(shaderModuleDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(_ textureDescriptor: WebGPU.TextureDescriptor) -> WebKit.WebGPU.OptionalTextureDescriptor {
        serialized(textureDescriptor)
    }

    @cxx
    @implementation
    public static func serialize(_ vertexBufferLayout: WebGPU.VertexBufferLayout) -> WebKit.WebGPU.OptionalVertexBufferLayout {
        serialized(vertexBufferLayout)
    }
}

private func attachmentViewIdentifier(_ view: borrowing WebGPU.RenderPassAttachmentView) -> WebKit.WebGPURenderPassAttachmentViewIdentifier {
    if let textureView = WebGPU.attachmentTextureView(view) {
        return WebKit.WebGPU.makeRenderPassAttachmentViewIdentifier(WebKit.WebGPU.identifier(textureView))
    }
    // swift-format-ignore: NeverForceUnwrap
    return WebKit.WebGPU.makeRenderPassAttachmentViewIdentifier(WebKit.WebGPU.identifier(WebGPU.attachmentTexture(view)!))
}

private func copy<Element>(_ span: Span<Element>, reserving reserve: (Int) -> Void, into append: (Element) -> Void) {
    reserve(span.count)
    for i in span.indices {
        append(span[i])
    }
}

private func serialized(_ descriptor: borrowing WebGPU.BindGroupDescriptor, entryAt index: Int) -> WebKit.WebGPU.BindGroupEntry {
    let binding = descriptor.entryBinding(index)
    if let sampler = descriptor.entrySampler(index) {
        return WebKit.WebGPU.makeBindGroupEntry(binding, WebKit.WebGPU.identifier(sampler))
    }
    if let texture = descriptor.entryTexture(index) {
        return WebKit.WebGPU.makeBindGroupEntry(binding, WebKit.WebGPU.identifier(texture))
    }
    if let textureView = descriptor.entryTextureView(index) {
        return WebKit.WebGPU.makeBindGroupEntry(binding, WebKit.WebGPU.identifier(textureView))
    }
    if let buffer = descriptor.entryBuffer(index) {
        return WebKit.WebGPU.makeBindGroupEntry(
            binding,
            WebKit.WebGPU.BufferBinding(
                buffer: WebKit.WebGPU.identifier(buffer),
                offset: descriptor.entryOffset(index),
                size: descriptor.entrySize(index)
            )
        )
    }
    // swift-format-ignore: NeverForceUnwrap
    return WebKit.WebGPU.makeBindGroupEntry(binding, WebKit.WebGPU.identifier(descriptor.entryExternalTexture(index)!))
}

// The descriptor borrows the entries from entries.
private func serialized(_ bindGroupDescriptor: borrowing WebGPU.BindGroupDescriptor) -> WebKit.WebGPU.OptionalBindGroupDescriptor {
    var result = WebKit.WebGPU.makeBindGroupDescriptor(WebKit.WebGPU.identifier(bindGroupDescriptor.layout.get()))
    result.label = bindGroupDescriptor.label
    let entries: Span<WebGPU.BindGroupEntry> = bindGroupDescriptor.entriesSpan()
    let count = entries.count
    result.entries.reserveInitialCapacity(count)
    for i in 0..<count {
        result.entries.append(consuming: serialized(bindGroupDescriptor, entryAt: i))
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

// The descriptor borrows the entries from entries.
private func serialized(
    _ bindGroupLayoutDescriptor: borrowing WebGPU.BindGroupLayoutDescriptor
) -> WebKit.WebGPU.OptionalBindGroupLayoutDescriptor {
    var result = WebKit.WebGPU.BindGroupLayoutDescriptor()
    result.label = bindGroupLayoutDescriptor.label
    do {
        let entries: Span<WebGPU.BindGroupLayoutEntry> = bindGroupLayoutDescriptor.entriesSpan()
        copy(entries, reserving: { result.entries.reserveInitialCapacity($0) }, into: { result.entries.append(consuming: $0) })
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

private func predefinedColorSpace(_ colorSpace: WebGPU.PredefinedColorSpace) -> WebCore.PredefinedColorSpace {
    switch colorSpace {
    case .SRGB:
        return .SRGB
    case .SRGBLinear:
        return .SRGBLinear
    case .DisplayP3:
        #if ENABLE_PREDEFINED_COLOR_SPACE_DISPLAY_P3
        return .DisplayP3
        #else
        return .SRGB
        #endif
    case .DisplayP3Linear:
        #if ENABLE_PREDEFINED_COLOR_SPACE_DISPLAY_P3
        return .DisplayP3Linear
        #else
        return .SRGBLinear
        #endif
    @unknown default:
        return .SRGB
    }
}

private func serialized(_ canvasConfiguration: borrowing WebGPU.CanvasConfiguration) -> WebKit.WebGPU.OptionalCanvasConfiguration {
    var result = WebKit.WebGPU.CanvasConfiguration(
        device: WebKit.WebGPU.identifier(canvasConfiguration.device.get()),
        format: canvasConfiguration.format,
        usage: canvasConfiguration.usage,
        viewFormats: .init(),
        colorSpace: predefinedColorSpace(canvasConfiguration.colorSpace),
        toneMappingMode: canvasConfiguration.toneMappingMode,
        compositingAlphaMode: canvasConfiguration.compositingAlphaMode,
        reportValidationErrors: canvasConfiguration.reportValidationErrors,
        width: canvasConfiguration.width,
        height: canvasConfiguration.height
    )
    do {
        let viewFormats: Span<WebGPU.TextureFormat> = canvasConfiguration.viewFormatsSpan()
        copy(viewFormats, reserving: { result.viewFormats.reserveInitialCapacity($0) }, into: { result.viewFormats.append(consuming: $0) })
    }
    return .init(result)
}

private func serialized(
    _ computePipelineDescriptor: borrowing WebGPU.ComputePipelineDescriptor
) -> WebKit.WebGPU.OptionalComputePipelineDescriptor {
    let stage = serialized(computePipelineDescriptor.compute)
    var result = WebKit.WebGPU.makeComputePipelineDescriptor(consume stage)
    result.label = computePipelineDescriptor.label
    if let layout = computePipelineDescriptor.layout.get() {
        result.layout = .init(WebKit.WebGPU.identifier(layout))
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

private func serialized(_ deviceDescriptor: borrowing WebGPU.DeviceDescriptor) -> WebKit.WebGPU.OptionalDeviceDescriptor {
    var result = WebKit.WebGPU.DeviceDescriptor()
    result.label = deviceDescriptor.label
    do {
        let requiredFeatures: Span<WebGPU.FeatureName> = deviceDescriptor.requiredFeaturesSpan()
        copy(
            requiredFeatures,
            reserving: { result.requiredFeatures.reserveInitialCapacity($0) },
            into: { result.requiredFeatures.append(consuming: $0) }
        )
    }
    result.requiredLimits = deviceDescriptor.requiredLimits
    return .init(result)
}

private func serialized(_ fragmentState: borrowing WebGPU.FragmentState) -> WebKit.WebGPU.OptionalFragmentState {
    let stage = serialized(fragmentState.stage)
    var result = WebKit.WebGPU.makeFragmentState(consume stage)
    do {
        let targets: Span<WebGPU.OptionalColorTargetState> = fragmentState.targetsSpan()
        copy(targets, reserving: { result.targets.reserveInitialCapacity($0) }, into: { result.targets.append(consuming: $0) })
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

// The descriptor borrows the bind group layouts from bindGroupLayouts.
private func serialized(
    _ pipelineLayoutDescriptor: borrowing WebGPU.PipelineLayoutDescriptor
) -> WebKit.WebGPU.OptionalPipelineLayoutDescriptor {
    var result = WebKit.WebGPU.PipelineLayoutDescriptor()
    result.label = pipelineLayoutDescriptor.label
    var bindGroupLayouts = WebKit.WebGPU.BindGroupLayoutIdentifierVector()
    bindGroupLayouts.reserveInitialCapacity(pipelineLayoutDescriptor.bindGroupLayoutCount())
    for i in 0..<pipelineLayoutDescriptor.bindGroupLayoutCount() {
        bindGroupLayouts.append(consuming: WebKit.WebGPU.identifier(pipelineLayoutDescriptor.bindGroupLayout(i)))
    }
    result.bindGroupLayouts = consume bindGroupLayouts
    result.isAutogenerated = pipelineLayoutDescriptor.isAutogenerated
    return .init(result)
}

private func serialized(_ programmableStage: borrowing WebGPU.ProgrammableStage) -> WebKit.WebGPU.ProgrammableStage {
    var result = WebKit.WebGPU.ProgrammableStage(
        module: WebKit.WebGPU.identifier(programmableStage.module.get()),
        entryPoint: programmableStage.entryPoint,
        constants: .init()
    )
    do {
        let constants: Span<WebGPU.ConstantEntry> = programmableStage.constantsSpan()
        result.constants.reserveInitialCapacity(constants.count)
        for i in constants.indices {
            result.constants.append(consuming: WebKit.WebGPU.PipelineConstant(key: constants[i].key, value: constants[i].value))
        }
    }
    return result
}

private func serialized(
    _ renderBundleEncoderDescriptor: borrowing WebGPU.RenderBundleEncoderDescriptor
) -> WebKit.WebGPU.OptionalRenderBundleEncoderDescriptor {
    var result = WebKit.WebGPU.RenderBundleEncoderDescriptor()
    result.label = renderBundleEncoderDescriptor.label
    do {
        let colorFormats: Span<WebGPU.OptionalTextureFormat> = renderBundleEncoderDescriptor.colorFormatsSpan()
        copy(
            colorFormats,
            reserving: { result.colorFormats.reserveInitialCapacity($0) },
            into: { result.colorFormats.append(consuming: $0) }
        )
    }
    result.depthStencilFormat = renderBundleEncoderDescriptor.depthStencilFormat
    result.sampleCount = renderBundleEncoderDescriptor.sampleCount
    result.depthReadOnly = renderBundleEncoderDescriptor.depthReadOnly
    result.stencilReadOnly = renderBundleEncoderDescriptor.stencilReadOnly
    return WebKit.WebGPU.makeOptional(consume result)
}

// The descriptor borrows the color attachments from colorAttachments.
private func serialized(_ renderPassDescriptor: borrowing WebGPU.RenderPassDescriptor) -> WebKit.WebGPU.OptionalRenderPassDescriptor {
    var result = WebKit.WebGPU.RenderPassDescriptor()
    result.label = renderPassDescriptor.label
    // FIXME: A span of a function's own borrowed parameter cannot outlive its statement.
    var failed = false
    do {
        let colorAttachments: Span<WebGPU.OptionalRenderPassColorAttachment> = renderPassDescriptor.colorAttachmentsSpan()
        result.colorAttachments.reserveInitialCapacity(colorAttachments.count)
        for i in colorAttachments.indices {
            if let colorAttachment = colorAttachments[i].value {
                let backingColorAttachment = WebKit.WebGPU.serialize(colorAttachment)
                if !backingColorAttachment.hasValue {
                    failed = true
                    break
                }
                result.colorAttachments.append(consuming: backingColorAttachment)
            } else {
                result.colorAttachments.append(consuming: .init())
            }
        }
    }
    if failed {
        return .init()
    }
    if let depthStencilAttachment = Optional(fromCxx: renderPassDescriptor.depthStencilAttachment) {
        result.depthStencilAttachment = WebKit.WebGPU.serialize(depthStencilAttachment)
        guard result.depthStencilAttachment.hasValue else {
            return .init()
        }
    }
    if let occlusionQuerySet = renderPassDescriptor.occlusionQuerySet.get() {
        result.occlusionQuerySet = .init(WebKit.WebGPU.identifier(occlusionQuerySet))
    }
    if let timestampWrites = Optional(fromCxx: renderPassDescriptor.timestampWrites) {
        result.timestampWrites = WebKit.WebGPU.serialize(timestampWrites)
    }
    result.maxDrawCount = renderPassDescriptor.maxDrawCount
    return .init(result)
}

private func serialized(_ shaderModuleDescriptor: borrowing WebGPU.ShaderModuleDescriptor) -> WebKit.WebGPU.OptionalShaderModuleDescriptor {
    var result = WebKit.WebGPU.ShaderModuleDescriptor()
    result.label = shaderModuleDescriptor.label
    result.code = shaderModuleDescriptor.code
    do {
        let hints: Span<WebGPU.ShaderModuleCompilationHint> = shaderModuleDescriptor.hintsSpan()
        result.hints.reserveInitialCapacity(hints.count)
        for i in hints.indices {
            let hint = WebKit.WebGPU.ShaderModuleCompilationHint(pipelineLayout: WebKit.WebGPU.identifier(hints[i].layout.get()))
            result.hints.append(consuming: WebKit.WebGPU.ShaderModuleCompilationHintEntry(entryPoint: hints[i].entryPoint, hint: hint))
        }
    }
    return .init(result)
}

// The descriptor borrows the view formats from textureDescriptor.
private func serialized(_ textureDescriptor: borrowing WebGPU.TextureDescriptor) -> WebKit.WebGPU.OptionalTextureDescriptor {
    var result = WebKit.WebGPU.TextureDescriptor()
    result.label = textureDescriptor.label
    result.size = textureDescriptor.size
    result.mipLevelCount = textureDescriptor.mipLevelCount
    result.sampleCount = textureDescriptor.sampleCount
    result.dimension = textureDescriptor.dimension
    result.format = textureDescriptor.format
    result.usage = textureDescriptor.usage
    do {
        let viewFormats: Span<WebGPU.TextureFormat> = textureDescriptor.viewFormatsSpan()
        copy(viewFormats, reserving: { result.viewFormats.reserveInitialCapacity($0) }, into: { result.viewFormats.append(consuming: $0) })
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

private func serialized(_ vertexBufferLayout: borrowing WebGPU.VertexBufferLayout) -> WebKit.WebGPU.OptionalVertexBufferLayout {
    var result = WebKit.WebGPU.VertexBufferLayout()
    result.arrayStride = vertexBufferLayout.arrayStride
    result.stepMode = vertexBufferLayout.stepMode
    do {
        let attributes: Span<WebGPU.VertexAttribute> = vertexBufferLayout.attributesSpan()
        copy(attributes, reserving: { result.attributes.reserveInitialCapacity($0) }, into: { result.attributes.append(consuming: $0) })
    }
    return WebKit.WebGPU.makeOptional(consume result)
}

#endif // ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_WEBGPU_SWIFT
