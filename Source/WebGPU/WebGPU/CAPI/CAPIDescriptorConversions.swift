// Copyright (c) 2021-2023 Apple Inc. All rights reserved.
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
import wtf

// The conversions of the C API's descriptors. Each reads the C descriptor, converts its enums and flags, and
// gives the C++ API its descriptor, or nil where the C++ conversion refused it. A descriptor that holds a span
// points into an array that the conversion owns, in Swift or in a C++ builder (CAPIDescriptorBuilders.h), so the
// conversion hands the descriptor to a closure for which the array lives.

// The raw bits of the OptionSet. A bit that is not a usage gives nil.
func bufferUsageFromAPI(_ value: WGPUBufferUsage) -> UInt16? {
    let usages: [(api: WGPUBufferUsage, usage: WebGPU.BufferUsage)] = [
        (WGPUBufferUsage_MapRead, .MapRead),
        (WGPUBufferUsage_MapWrite, .MapWrite),
        (WGPUBufferUsage_CopySrc, .CopySource),
        (WGPUBufferUsage_CopyDst, .CopyDestination),
        (WGPUBufferUsage_Index, .Index),
        (WGPUBufferUsage_Vertex, .Vertex),
        (WGPUBufferUsage_Uniform, .Uniform),
        (WGPUBufferUsage_Storage, .Storage),
        (WGPUBufferUsage_Indirect, .Indirect),
        (WGPUBufferUsage_QueryResolve, .QueryResolve),
    ]
    var rest = value
    var bits: UInt16 = 0
    for (api, usage) in usages where rest & api != 0 {
        bits |= usage.rawValue
        rest &= ~api
    }
    return rest == 0 ? bits : nil
}

func fromAPI(_ descriptor: WGPUBufferDescriptor) -> WebGPU.BufferDescriptor? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:1832
    guard let usage = unsafe bufferUsageFromAPI(descriptor.usage) else { return nil }
    var result = WebGPU.BufferDescriptor()
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:1837
    result.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    result.usage = .fromRaw(usage)
    // Safety: see above. C++: WebGPUCppConversions.h:1839
    result.size = unsafe descriptor.size
    // Safety: see above. C++: WebGPUCppConversions.h:1840
    result.mappedAtCreation = unsafe descriptor.mappedAtCreation != 0
    return result
}

func fromAPI(_ extent: WGPUExtent3D) -> WebGPU.Extent3D {
    var result = WebGPU.Extent3D()
    result.width = extent.width
    result.height = extent.height
    result.depthOrArrayLayers = extent.depthOrArrayLayers
    return result
}

func fromAPI(_ descriptor: WGPUQuerySetDescriptor) -> WebGPU.QuerySetDescriptor? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:1855
    guard let type = unsafe fromAPI(descriptor.type) else { return nil }
    var result = WebGPU.QuerySetDescriptor()
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:1860
    result.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    result.type = type
    // Safety: see above. C++: WebGPUCppConversions.h:1862
    result.count = unsafe descriptor.count
    return result
}

// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPUTextureDescriptor, _ body: (WebGPU.TextureDescriptor) -> R) -> R? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:1906
    let usage = unsafe textureUsageFromAPI(descriptor.usage)
    // Safety: see above. C++: WebGPUCppConversions.h:1907
    let dimension = unsafe fromAPI(descriptor.dimension)
    // Safety: see above. C++: WebGPUCppConversions.h:1908
    let format = unsafe fromAPI(descriptor.format)
    guard let usage, let dimension, let format else { return nil }
    var viewFormats: [WebGPU.TextureFormat] = []
    // Safety: see above. C++: WebGPUCppConversions.h:1913
    for index in 0..<Int(unsafe descriptor.viewFormatCount) {
        // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:1914
        guard let viewFormat = unsafe fromAPI(descriptor.viewFormats[index]) else { return nil }
        viewFormats.append(viewFormat)
    }
    var result = WebGPU.TextureDescriptor()
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:1921
    result.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    result.usage = .fromRaw(usage)
    result.dimension = dimension
    // Safety: see above. C++: WebGPUCppConversions.h:1924
    result.size = unsafe fromAPI(descriptor.size)
    result.format = format
    // Safety: see above. C++: WebGPUCppConversions.h:1926
    result.mipLevelCount = unsafe descriptor.mipLevelCount
    // Safety: see above. C++: WebGPUCppConversions.h:1927
    result.sampleCount = unsafe descriptor.sampleCount
    // Safety: the span points into the array, which `withExtendedLifetime` keeps alive for the closure; the descriptor is
    // for the closure only.
    // C++: WebGPUCppConversions.h:1920
    unsafe result.viewFormats = .init(viewFormats.span)
    return withExtendedLifetime(viewFormats) { body(result) }
}

// A binding layout is present when its type is not _BindingNotUsed, and _Undefined is its default.
private func bindGroupLayoutEntry(_ entry: WGPUBindGroupLayoutEntry) -> WebGPU.BindGroupLayoutEntry? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2010
    guard let visibility = unsafe shaderStageFromAPI(entry.visibility), unsafe entry.bindingArraySize <= 1 else { return nil }
    var result = WebGPU.BindGroupLayoutEntry()
    // Safety: see above. C++: WebGPUCppConversions.h:2015
    result.binding = unsafe entry.binding
    result.visibility = .fromRaw(visibility)

    // Safety: see above. C++: WebGPUCppConversions.h:2029
    if unsafe entry.buffer.type != WGPUBufferBindingType_BindingNotUsed {
        // Safety: see above. C++: WebGPUCppConversions.h:2030
        let type = unsafe entry.buffer.type == WGPUBufferBindingType_Undefined ? .Uniform : fromAPI(entry.buffer.type)
        guard let type else { return nil }
        var layout = WebGPU.BufferBindingLayout()
        layout.type = type
        // Safety: see above. C++: WebGPUCppConversions.h:2034
        unsafe layout.hasDynamicOffset = entry.buffer.hasDynamicOffset != 0
        // Safety: see above. C++: WebGPUCppConversions.h:2034
        unsafe layout.minBindingSize = entry.buffer.minBindingSize
        result.buffer = .init(layout)
    }

    // Safety: see above. C++: WebGPUCppConversions.h:2040
    if unsafe entry.sampler.type != WGPUSamplerBindingType_BindingNotUsed {
        // Safety: see above. C++: WebGPUCppConversions.h:2041
        let type = unsafe entry.sampler.type == WGPUSamplerBindingType_Undefined ? .Filtering : fromAPI(entry.sampler.type)
        guard let type else { return nil }
        var layout = WebGPU.SamplerBindingLayout()
        layout.type = type
        result.sampler = .init(layout)
    }

    // Safety: see above. C++: WebGPUCppConversions.h:2047
    if unsafe entry.texture.sampleType != WGPUTextureSampleType_BindingNotUsed {
        // Safety: see above. C++: WebGPUCppConversions.h:2048
        let sampleType = unsafe entry.texture.sampleType == WGPUTextureSampleType_Undefined ? .Float : fromAPI(entry.texture.sampleType)
        // Safety: see above. C++: WebGPUCppConversions.h:2049
        let viewDimension = unsafe entry.texture.viewDimension == WGPUTextureViewDimension_Undefined ? ._2d : fromAPI(entry.texture.viewDimension)
        guard let sampleType, let viewDimension else { return nil }
        var layout = WebGPU.TextureBindingLayout()
        layout.sampleType = sampleType
        layout.viewDimension = viewDimension
        // Safety: see above. C++: WebGPUCppConversions.h:2052
        unsafe layout.multisampled = entry.texture.multisampled != 0
        result.texture = .init(layout)
    }

    // Safety: see above. C++: WebGPUCppConversions.h:2059
    if unsafe entry.storageTexture.access != WGPUStorageTextureAccess_BindingNotUsed {
        // Safety: see above. C++: WebGPUCppConversions.h:2060
        let access = unsafe entry.storageTexture.access == WGPUStorageTextureAccess_Undefined ? .WriteOnly : fromAPI(entry.storageTexture.access)
        // Safety: see above. C++: WebGPUCppConversions.h:2061
        let format = unsafe fromAPI(entry.storageTexture.format)
        // Safety: see above. C++: WebGPUCppConversions.h:2062
        let viewDimension = unsafe entry.storageTexture.viewDimension == WGPUTextureViewDimension_Undefined ? ._2d : fromAPI(entry.storageTexture.viewDimension)
        guard let access, let format, let viewDimension else { return nil }
        var layout = WebGPU.StorageTextureBindingLayout()
        layout.access = access
        layout.format = format
        layout.viewDimension = viewDimension
        result.storageTexture = .init(layout)
    }

    // Safety: nextInChain is null or a chain of valid structs, as the C API requires. C++: WebGPUCppConversions.h:2072
    if unsafe WebGPU.CAPI.chainedExternalTextureBindingLayout(entry.nextInChain).has_value() {
        result.externalTexture = .init(WebGPU.ExternalTextureBindingLayout())
    }
    return result
}

// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPUBindGroupLayoutDescriptor, _ body: (WebGPU.BindGroupLayoutDescriptor) -> R) -> R? {
    var entries: [WebGPU.BindGroupLayoutEntry] = []
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2085
    for index in 0..<Int(unsafe descriptor.entryCount) {
        // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:2086
        guard let entry = unsafe bindGroupLayoutEntry(descriptor.entries[index]) else { return nil }
        entries.append(entry)
    }
    var result = WebGPU.BindGroupLayoutDescriptor()
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2093
    result.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    // Safety: the span points into the array, which `withExtendedLifetime` keeps alive for the closure; the descriptor is
    // for the closure only.
    // C++: WebGPUCppConversions.h:2093
    unsafe result.entries = .init(entries.span)
    return withExtendedLifetime(entries) { body(result) }
}

// A null bindGroupLayouts is a layout that the pipeline generates from its shaders.
func withAPI<R>(_ descriptor: WGPUPipelineLayoutDescriptor, _ body: (WebGPU.PipelineLayoutDescriptor) -> R) -> R? {
    var builder = WebGPU.CAPI.PipelineLayoutBuilder()
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2107
    if let bindGroupLayouts = unsafe descriptor.bindGroupLayouts {
        // Safety: see above. C++: WebGPUCppConversions.h:2108
        for index in 0..<Int(unsafe descriptor.bindGroupLayoutCount) {
            // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:2109
            guard let bindGroupLayout = unsafe bindGroupLayouts[index] else { return nil }
            builder.addBindGroupLayout(bindGroupLayout)
        }
    }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2115
    return unsafe body(builder.descriptor(WebGPU.CAPI.stringFromAPI(descriptor.label), descriptor.bindGroupLayouts == nil))
}

// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPUBindGroupDescriptor, _ body: (WebGPU.BindGroupDescriptor) -> R) -> R? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2161
    guard let layout = unsafe descriptor.layout else { return nil }
    var builder = WebGPU.CAPI.BindGroupBuilder()
    // Exactly one resource of each entry has to be set.
    // Safety: the array holds count elements, as the C API requires; the builder checks null. C++: WebGPUCppConversions.h:2165
    guard unsafe builder.addEntries(descriptor.entries, Int(descriptor.entryCount)) else { return nil }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2172
    return unsafe body(builder.descriptor(WebGPU.CAPI.stringFromAPI(descriptor.label), layout))
}

// WGSL is the only shader source.
func fromAPI(_ descriptor: WGPUShaderModuleDescriptor) -> WebGPU.ShaderModuleDescriptor? {
    // Safety: nextInChain is null or a chain of valid structs, as the C API requires. C++: WebGPUCppConversions.h:2182
    guard let wgsl = unsafe Optional(fromCxx: WebGPU.CAPI.chainedShaderSourceWGSL(descriptor.nextInChain)) else { return nil }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2186
    let code = unsafe WebGPU.CAPI.stringFromAPI(wgsl.code)
    guard !code.isNull() else { return nil }
    var result = WebGPU.ShaderModuleDescriptor()
    // Safety: see above. C++: WebGPUCppConversions.h:2192
    result.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    result.code = code
    return result
}

// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPUComputePipelineDescriptor, _ body: (WebGPU.ComputePipelineDescriptor) -> R) -> R? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2233
    guard let module = unsafe descriptor.compute.module else { return nil }
    var builder = WebGPU.CAPI.ComputePipelineBuilder()
    // Safety: the array holds count elements, as the C API requires; the builder checks null. C++: WebGPUCppConversions.h:2236
    guard unsafe builder.addConstants(descriptor.compute.constants, Int(descriptor.compute.constantCount)) else { return nil }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2252
    return unsafe body(builder.descriptor(WebGPU.CAPI.stringFromAPI(descriptor.label), descriptor.layout, module, WebGPU.CAPI.entryPointString(descriptor.compute.entryPoint)))
}

// _Undefined is the default, which is One for the source and Zero for the destination.
private func fromAPI(_ component: WGPUBlendComponent) -> WebGPU.BlendComponent? {
    let operation = fromAPI(component.operation)
    let srcFactor = component.srcFactor == WGPUBlendFactor_Undefined ? .One : fromAPI(component.srcFactor)
    let dstFactor = component.dstFactor == WGPUBlendFactor_Undefined ? .Zero : fromAPI(component.dstFactor)
    guard let operation, let srcFactor, let dstFactor else { return nil }
    var result = WebGPU.BlendComponent()
    result.operation = operation
    result.srcFactor = srcFactor
    result.dstFactor = dstFactor
    return result
}

// WGPUCompareFunction_Undefined in a stencil face state is Always, the default.
private func fromAPI(_ state: WGPUStencilFaceState) -> WebGPU.StencilFaceState? {
    let compare = state.compare == WGPUCompareFunction_Undefined ? .Always : fromAPI(state.compare)
    let failOp = fromAPI(state.failOp)
    let depthFailOp = fromAPI(state.depthFailOp)
    let passOp = fromAPI(state.passOp)
    guard let compare, let failOp, let depthFailOp, let passOp else { return nil }
    var result = WebGPU.StencilFaceState()
    result.compare = compare
    result.failOp = failOp
    result.depthFailOp = depthFailOp
    result.passOp = passOp
    return result
}

private func fromAPI(_ state: WGPUDepthStencilState) -> WebGPU.DepthStencilState? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2288
    let format = unsafe fromAPI(state.format)
    // Safety: see above. C++: WebGPUCppConversions.h:2289
    let stencilFront = unsafe fromAPI(state.stencilFront)
    // Safety: see above. C++: WebGPUCppConversions.h:2290
    let stencilBack = unsafe fromAPI(state.stencilBack)
    guard let format, let stencilFront, let stencilBack else { return nil }
    var depthWriteEnabled = WebGPU.CAPI.OptionalBool()
    // Safety: see above. C++: WebGPUCppConversions.h:2295
    switch unsafe state.depthWriteEnabled {
    case WGPUOptionalBool_False: depthWriteEnabled = WebGPU.CAPI.OptionalBool(false)
    case WGPUOptionalBool_True: depthWriteEnabled = WebGPU.CAPI.OptionalBool(true)
    case WGPUOptionalBool_Undefined: break
    default: return nil
    }
    var depthCompare = WebGPU.CAPI.OptionalCompareFunction()
    // Safety: see above. C++: WebGPUCppConversions.h:2309
    if unsafe state.depthCompare != WGPUCompareFunction_Undefined {
        // Safety: see above. C++: WebGPUCppConversions.h:2310
        guard let compare = unsafe fromAPI(state.depthCompare) else { return nil }
        depthCompare = WebGPU.CAPI.OptionalCompareFunction(compare)
    }
    // The scalars of the state are read in C++.
    // Safety: see above. C++: WebGPUCppConversions.h:2315
    return unsafe WebGPU.CAPI.depthStencilState(state, format, depthWriteEnabled, depthCompare, stencilFront, stencilBack)
}

// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPURenderPipelineDescriptor, _ body: (WebGPU.RenderPipelineDescriptor) -> R) -> R? {
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2339
    guard let vertexModule = unsafe descriptor.vertex.module else { return nil }
    var builder = WebGPU.CAPI.RenderPipelineBuilder()
    // Safety: the array holds count elements, as the C API requires; the builder checks null. C++: WebGPUCppConversions.h:2339
    guard unsafe builder.addVertexConstants(descriptor.vertex.constants, Int(descriptor.vertex.constantCount)) else { return nil }

    // The slots, empty ones too, and their attributes, in one call: the builder reserves its vectors once, and the
    // C++ side does the step mode.
    // Safety: see above. C++: WebGPUCppConversions.h:2344
    guard unsafe builder.addVertexBuffers(descriptor.vertex.buffers, Int(descriptor.vertex.bufferCount)) else { return nil }

    var primitive = WebGPU.PrimitiveState()
    // Safety: see above. C++: WebGPUCppConversions.h:2374
    let topology = unsafe fromAPI(descriptor.primitive.topology)
    // Safety: see above. C++: WebGPUCppConversions.h:2375
    let frontFace = unsafe fromAPI(descriptor.primitive.frontFace)
    // Safety: see above. C++: WebGPUCppConversions.h:2376
    let cullMode = unsafe fromAPI(descriptor.primitive.cullMode)
    guard let topology, let frontFace, let cullMode else { return nil }
    primitive.topology = topology
    primitive.frontFace = frontFace
    primitive.cullMode = cullMode
    // Safety: see above. C++: WebGPUCppConversions.h:2380
    if unsafe descriptor.primitive.stripIndexFormat != WGPUIndexFormat_Undefined {
        // Safety: see above. C++: WebGPUCppConversions.h:2381
        guard let stripIndexFormat = unsafe fromAPI(descriptor.primitive.stripIndexFormat) else { return nil }
        primitive.stripIndexFormat = WebGPU.CAPI.OptionalIndexFormat(stripIndexFormat)
    }
    // Safety: see above. C++: WebGPUCppConversions.h:2438
    primitive.unclippedDepth = unsafe descriptor.primitive.unclippedDepth != 0

    // Safety: see above. C++: WebGPUCppConversions.h:2387
    if let depthStencil = unsafe descriptor.depthStencil {
        // Safety: the pointer is non-null, checked above, and points to one element. C++: WebGPUCppConversions.h:2388
        guard let state = unsafe fromAPI(depthStencil[0]) else { return nil }
        builder.setDepthStencil(state)
    }

    var fragmentModule: WGPUShaderModule?
    var fragmentEntryPoint = WTF.String()
    // Safety: see above. C++: WebGPUCppConversions.h:2394
    if let fragment = unsafe descriptor.fragment {
        // Safety: see above. C++: WebGPUCppConversions.h:2395
        guard let module = unsafe fragment[0].module else { return nil }
        fragmentModule = module
        // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2395
        fragmentEntryPoint = unsafe WebGPU.CAPI.entryPointString(fragment[0].entryPoint)
        // Safety: see above. C++: WebGPUCppConversions.h:2395
        guard unsafe builder.addFragmentConstants(fragment[0].constants, Int(fragment[0].constantCount)) else { return nil }
        // A color target with WGPUTextureFormat_Undefined as its format is an empty slot.
        // Safety: see above. C++: WebGPUCppConversions.h:2401
        for index in 0..<Int(unsafe fragment[0].targetCount) {
            // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:2401
            let target = unsafe fragment[0].targets[index]
            // Safety: see above. C++: WebGPUCppConversions.h:2402
            if unsafe target.format == WGPUTextureFormat_Undefined {
                builder.addEmptyFragmentTarget()
                continue
            }
            // Safety: see above. C++: WebGPUCppConversions.h:2406
            let format = unsafe fromAPI(target.format)
            // Safety: see above. C++: WebGPUCppConversions.h:2407
            let writeMask = unsafe colorWriteFromAPI(target.writeMask)
            guard let format, let writeMask else { return nil }
            var blend = WebGPU.CAPI.OptionalBlendState()
            // Safety: see above. C++: WebGPUCppConversions.h:2411
            if let targetBlend = unsafe target.blend {
                // Safety: see above. C++: WebGPUCppConversions.h:2412
                let color = unsafe fromAPI(targetBlend[0].color)
                // Safety: see above. C++: WebGPUCppConversions.h:2413
                let alpha = unsafe fromAPI(targetBlend[0].alpha)
                guard let color, let alpha else { return nil }
                var state = WebGPU.BlendState()
                state.color = color
                state.alpha = alpha
                blend = WebGPU.CAPI.OptionalBlendState(state)
            }
            builder.addFragmentTarget(format, writeMask, blend)
        }
    }

    // A copy of the state: its address is passed, not the descriptor's copy.
    // Safety: see above. C++: WebGPUCppConversions.h:2441
    let multisampleState = unsafe descriptor.multisample
    // The scalars of the state are read in C++.
    // Safety: see above. C++: WebGPUCppConversions.h:2442
    let multisample = unsafe WebGPU.CAPI.multisampleState(multisampleState)
    // Safety: see above. C++: WebGPUCppConversions.h:2426
    return unsafe body(builder.descriptor(WebGPU.CAPI.stringFromAPI(descriptor.label), descriptor.layout, primitive, multisample, vertexModule, WebGPU.CAPI.entryPointString(descriptor.vertex.entryPoint), fragmentModule, fragmentEntryPoint))
}

func fromAPI(_ color: WGPUColor) -> WebGPU.Color {
    var result = WebGPU.Color()
    result.r = color.r
    result.g = color.g
    result.b = color.b
    result.a = color.a
    return result
}

// _Undefined is nil, which is the std::nullopt of the optional.
private func loadOp(_ value: WGPULoadOp) -> WebGPU.CAPI.OptionalLoadOp? {
    if value == WGPULoadOp_Undefined { return WebGPU.CAPI.OptionalLoadOp() }
    guard let result = fromAPI(value) else { return nil }
    return WebGPU.CAPI.OptionalLoadOp(result)
}

private func storeOp(_ value: WGPUStoreOp) -> WebGPU.CAPI.OptionalStoreOp? {
    if value == WGPUStoreOp_Undefined { return WebGPU.CAPI.OptionalStoreOp() }
    guard let result = fromAPI(value) else { return nil }
    return WebGPU.CAPI.OptionalStoreOp(result)
}

// The arrays that the render pass and render bundle encoder descriptors point to are Swift's, for the closure only; the
// views of the attachments are made in C++ (attachmentView), which Swift cannot make: a std::variant.
func withAPI<R>(_ descriptor: WGPURenderPassDescriptor, _ body: (WebGPU.RenderPassDescriptor) -> R) -> R? {
    var colorAttachments: [WebGPU.OptionalRenderPassColorAttachment] = []
    // A color attachment without a view is an empty slot.
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2518
    for index in 0..<Int(unsafe descriptor.colorAttachmentCount) {
        // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:2518
        let attachment = unsafe descriptor.colorAttachments[index]
        // Safety: see above. C++: WebGPUCppConversions.h:2519
        guard let view = unsafe attachment.view else {
            colorAttachments.append(WebGPU.OptionalRenderPassColorAttachment())
            continue
        }
        // Safety: see above. C++: WebGPUCppConversions.h:2524
        let loadOp = unsafe fromAPI(attachment.loadOp)
        // Safety: see above. C++: WebGPUCppConversions.h:2525
        let storeOp = unsafe fromAPI(attachment.storeOp)
        guard let loadOp, let storeOp else { return nil }
        // Safety: see above. C++: WebGPUCppConversions.h:2528
        let depthSlice = unsafe attachment.depthSlice
        var resolveTarget = WebGPU.CAPI.OptionalRenderPassAttachmentView()
        // Safety: see above. C++: WebGPUCppConversions.h:2531
        if let resolveView = unsafe attachment.resolveTarget {
            resolveTarget = WebGPU.CAPI.OptionalRenderPassAttachmentView(WebGPU.CAPI.attachmentView(resolveView))
        }
        colorAttachments.append(
            WebGPU.OptionalRenderPassColorAttachment(
                // Safety: see above. C++: WebGPUCppConversions.h:2528
                unsafe WebGPU.RenderPassColorAttachment(
                    view: WebGPU.CAPI.attachmentView(view),
                    depthSlice: depthSlice == WGPU_DEPTH_SLICE_UNDEFINED
                        ? WebGPU.CAPI.OptionalUInt32() : WebGPU.CAPI.OptionalUInt32(depthSlice),
                    resolveTarget: resolveTarget,
                    clearValue: fromAPI(attachment.clearValue),
                    loadOp: loadOp,
                    storeOp: storeOp
                )
            )
        )
    }

    var apiDescriptor = WebGPU.RenderPassDescriptor()
    // Safety: see above. C++: WebGPUCppConversions.h:2539
    if let attachment = unsafe descriptor.depthStencilAttachment {
        // Safety: the pointer is non-null, checked above, and points to one element. C++: WebGPUCppConversions.h:2540
        let view = unsafe attachment[0].view
        // Safety: see above. C++: WebGPUCppConversions.h:2541
        let depthLoadOp = unsafe loadOp(attachment[0].depthLoadOp)
        // Safety: see above. C++: WebGPUCppConversions.h:2542
        let depthStoreOp = unsafe storeOp(attachment[0].depthStoreOp)
        // Safety: see above. C++: WebGPUCppConversions.h:2543
        let stencilLoadOp = unsafe loadOp(attachment[0].stencilLoadOp)
        // Safety: see above. C++: WebGPUCppConversions.h:2544
        let stencilStoreOp = unsafe storeOp(attachment[0].stencilStoreOp)
        guard let view, let depthLoadOp, let depthStoreOp, let stencilLoadOp, let stencilStoreOp else { return nil }
        // Safety: see above. C++: WebGPUCppConversions.h:2547
        apiDescriptor.depthStencilAttachment = unsafe WebGPU.CAPI.OptionalRenderPassDepthStencilAttachment(
            WebGPU.RenderPassDepthStencilAttachment(
                view: WebGPU.CAPI.attachmentView(view),
                depthClearValue: attachment[0].depthClearValue,
                depthLoadOp: depthLoadOp,
                depthStoreOp: depthStoreOp,
                depthReadOnly: attachment[0].depthReadOnly != 0,
                stencilClearValue: attachment[0].stencilClearValue,
                stencilLoadOp: stencilLoadOp,
                stencilStoreOp: stencilStoreOp,
                stencilReadOnly: attachment[0].stencilReadOnly != 0
            )
        )
    }

    // Safety: see above. C++: WebGPUCppConversions.h:2561
    if let timestampWrites = unsafe descriptor.timestampWrites {
        // Safety: see above. C++: WebGPUCppConversions.h:2562
        guard let querySet = unsafe timestampWrites[0].querySet else { return nil }
        // Safety: see above. C++: WebGPUCppConversions.h:2562
        apiDescriptor.timestampWrites = unsafe WebGPU.CAPI.timestampWrites(
            querySet,
            timestampWrites[0].beginningOfPassWriteIndex,
            timestampWrites[0].endOfPassWriteIndex
        )
    }
    // Safety: see above. C++: WebGPUCppConversions.h:2572
    if let occlusionQuerySet = unsafe descriptor.occlusionQuerySet {
        apiDescriptor.occlusionQuerySet = .init(WebGPU.CAPI.fromAPI(occlusionQuerySet))
    }
    // Safety: nextInChain is null or a chain of valid structs, as the C API requires. C++: WebGPUCppConversions.h:2567
    if let maxDrawCount = unsafe Optional(fromCxx: WebGPU.CAPI.chainedRenderPassMaxDrawCount(descriptor.nextInChain)) {
        // Safety: see above. C++: WebGPUCppConversions.h:2574
        apiDescriptor.maxDrawCount = unsafe WebGPU.CAPI.OptionalUInt64(maxDrawCount.maxDrawCount)
    }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2569
    apiDescriptor.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    // Safety: the span points into the array, which `withExtendedLifetime` keeps alive for the closure; the descriptor is
    // for the closure only.
    // C++: WebGPUCppConversions.h:2570
    unsafe apiDescriptor.colorAttachments = .init(colorAttachments.span)
    return withExtendedLifetime(colorAttachments) { body(apiDescriptor) }
}

// WGPUTextureFormat_Undefined is std::nullopt: an empty color format slot, or no depth stencil format.
// The descriptor is for the closure only.
func withAPI<R>(_ descriptor: WGPURenderBundleEncoderDescriptor, _ body: (WebGPU.RenderBundleEncoderDescriptor) -> R) -> R? {
    var colorFormats: [WebGPU.OptionalTextureFormat] = []
    // Safety: the descriptor is the caller's, valid for the call. C++: WebGPUCppConversions.h:2595
    for index in 0..<Int(unsafe descriptor.colorFormatCount) {
        // Safety: the index is below the count of the array the caller gave. C++: WebGPUCppConversions.h:2595
        let format = unsafe descriptor.colorFormats[index]
        if format == WGPUTextureFormat_Undefined {
            colorFormats.append(WebGPU.OptionalTextureFormat())
        } else {
            guard let colorFormat = fromAPI(format) else { return nil }
            colorFormats.append(WebGPU.OptionalTextureFormat(colorFormat))
        }
    }
    var apiDescriptor = WebGPU.RenderBundleEncoderDescriptor()
    // Safety: see above. C++: WebGPUCppConversions.h:2601
    if unsafe descriptor.depthStencilFormat != WGPUTextureFormat_Undefined {
        // Safety: see above. C++: WebGPUCppConversions.h:2601
        guard let format = unsafe fromAPI(descriptor.depthStencilFormat) else { return nil }
        apiDescriptor.depthStencilFormat = WebGPU.OptionalTextureFormat(format)
    }
    // Safety: the string view is the caller's, valid for the call. C++: WebGPUCppConversions.h:2605
    apiDescriptor.label = unsafe WebGPU.CAPI.stringFromAPI(descriptor.label)
    // Safety: see above. C++: WebGPUCppConversions.h:2609
    apiDescriptor.sampleCount = unsafe descriptor.sampleCount
    // Safety: see above. C++: WebGPUCppConversions.h:2610
    apiDescriptor.depthReadOnly = unsafe descriptor.depthReadOnly != 0
    // Safety: see above. C++: WebGPUCppConversions.h:2611
    apiDescriptor.stencilReadOnly = unsafe descriptor.stencilReadOnly != 0
    // Safety: the span points into the array, which `withExtendedLifetime` keeps alive for the closure; the descriptor is
    // for the closure only.
    // C++: WebGPUCppConversions.h:2607
    unsafe apiDescriptor.colorFormats = .init(colorFormats.span)
    return withExtendedLifetime(colorFormats) { body(apiDescriptor) }
}
