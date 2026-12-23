// Copyright (C) 2021-2023 Apple Inc. All rights reserved.
// Copyright (C) 2021-2025 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

@_spi(WebKitGPU) import WebGPUSwift
internal import WebGPU_Private
import WebKit_Internal

extension IPCTypes.CxxName {
    // The generator names the Swift forms of the C++ types it describes, not of their aliases, which the WebGPU
    // receivers' messages use.
    typealias WebKit_WebGPU_BufferDescriptor = IPCTypes.BufferDescriptor
    typealias WebKit_WebGPU_Color = IPCTypes.Color
    typealias WebKit_WebGPU_CommandBufferDescriptor = IPCTypes.CommandBufferDescriptor
    typealias WebKit_WebGPU_CommandEncoderDescriptor = IPCTypes.CommandEncoderDescriptor
    typealias WebKit_WebGPU_CompilationMessage = IPCTypes.CompilationMessage
    typealias WebKit_WebGPU_Extent3D = IPCTypes.Extent3D
    typealias WebKit_WebGPU_ImageDataLayout = IPCTypes.TexelCopyBufferLayout
    typealias WebKit_WebGPU_Origin2D = IPCTypes.Origin2D
    typealias WebKit_WebGPU_QuerySetDescriptor = IPCTypes.QuerySetDescriptor
    typealias WebKit_WebGPU_RenderBundleDescriptor = IPCTypes.RenderBundleDescriptor
    typealias WebKit_WebGPU_RequestAdapterOptions = IPCTypes.RequestAdapterOptions
    typealias WebKit_WebGPU_SamplerDescriptor = IPCTypes.SamplerDescriptor
    typealias WebKit_WebGPU_SupportedLimits = IPCTypes.Limits
    typealias WebKit_WebGPU_TextureViewDescriptor = IPCTypes.TextureViewDescriptor
}

extension IPCTypes {
    // The name a queue's messages give the type, as WebKit::WebGPU::ImageDataLayout.
    typealias ImageDataLayout = IPCTypes.TexelCopyBufferLayout
}

extension WebGPU.IndexFormat {
    init(_ format: IPCTypes.IndexFormat) {
        switch format {
        case .uint16:
            self = .Uint16
        case .uint32:
            self = .Uint32
        }
    }
}

// The C++ enum or option set with the same numbering as an IPC one: the [Swift] marking that gives the IPC type its Swift
// form numbers both in declaration order, as their coders do.
func sameNumbering<Target: RawRepresentable, Source: RawRepresentable>(_ value: Source) -> Target
where Target.RawValue: FixedWidthInteger, Source.RawValue: FixedWidthInteger {
    guard let target = Target(rawValue: Target.RawValue(value.rawValue)) else {
        preconditionFailure("an IPC value with no C++ counterpart")
    }
    return target
}

// The kinds of WebGPU object. Each kind has its own identifiers, so an identifier is only unique among the objects of its
// kind: a buffer and a texture can have the same one.
enum WebGPUObjectKind: CaseIterable {
    case adapter
    case bindGroup
    case bindGroupLayout
    case buffer
    case commandBuffer
    case commandEncoder
    case compositorIntegration
    case computePassEncoder
    case computePipeline
    case device
    case externalTexture
    case pipelineLayout
    case presentationContext
    case querySet
    case queue
    case renderBundle
    case renderBundleEncoder
    case renderPassEncoder
    case renderPipeline
    case sampler
    case shaderModule
    case texture
    case textureView
    case xrBinding
    case xrProjectionLayer
    case xrSubImage
    case xrView
}

// The registry of the WebGPU objects of a RemoteGPU, by kind and identifier: each object's reference, its receiver, and the
// registration that keeps its messages coming on the RemoteGPU owner's stream connection, which the receiver removes when
// the web process destructs the object. It has the RemoteGPU's instance, which makes the adapters and canvas contexts, and
// its rendering backend, whose image buffers the canvases draw to and read. Used only on the RemoteGPU's work queue. The
// RemoteGPU owns the registry (RemoteGPU.swift), and empties and releases it when it stops.
final class WebGPUImplTable {
    typealias Kind = WebGPUObjectKind

    // What names an entry: the kind of the object, and its identifier among those of its kind.
    private struct EntryKey: Hashable {
        let kind: Kind
        let identifier: UInt64
    }

    private final class Entry {
        let object: AnyObject
        let receiver: AnyObject
        let registration: IPC.SwiftStreamReceiverRegistration?
        let kind: Kind

        init(_ object: AnyObject, _ receiver: AnyObject, _ registration: IPC.SwiftStreamReceiverRegistration?, _ kind: Kind) {
            self.object = object
            self.receiver = receiver
            self.registration = registration
            self.kind = kind
        }
    }

    private struct Stores {
        var bindGroups = WebGPUObjectStore<BindGroupReference>()
        var bindGroupLayouts = WebGPUObjectStore<BindGroupLayoutReference>()
        var buffers = WebGPUObjectStore<BufferReference>()
        var commandBuffers = WebGPUObjectStore<CommandBufferReference>()
        var computePipelines = WebGPUObjectStore<ComputePipelineReference>()
        var devices = WebGPUObjectStore<DeviceReference>()
        var externalTextures = WebGPUObjectStore<ExternalTextureReference>()
        var pipelineLayouts = WebGPUObjectStore<PipelineLayoutReference>()
        var querySets = WebGPUObjectStore<QuerySetReference>()
        var renderBundles = WebGPUObjectStore<RenderBundleReference>()
        var renderPipelines = WebGPUObjectStore<RenderPipelineReference>()
        var samplers = WebGPUObjectStore<SamplerReference>()
        var shaderModules = WebGPUObjectStore<ShaderModuleReference>()
        var textures = WebGPUObjectStore<TextureReference>()
        var textureViews = WebGPUObjectStore<TextureViewReference>()
        var xrProjectionLayers = WebGPUObjectStore<XRProjectionLayerReference>()

        // The object removed, which the caller releases after the change.
        mutating func remove(_ identifier: UInt64, _ kind: Kind) -> AnyObject? {
            switch kind {
            case .bindGroup:
                return bindGroups.remove(identifier)
            case .bindGroupLayout:
                return bindGroupLayouts.remove(identifier)
            case .buffer:
                return buffers.remove(identifier)
            case .commandBuffer:
                return commandBuffers.remove(identifier)
            case .computePipeline:
                return computePipelines.remove(identifier)
            case .device:
                return devices.remove(identifier)
            case .externalTexture:
                return externalTextures.remove(identifier)
            case .pipelineLayout:
                return pipelineLayouts.remove(identifier)
            case .querySet:
                return querySets.remove(identifier)
            case .renderBundle:
                return renderBundles.remove(identifier)
            case .renderPipeline:
                return renderPipelines.remove(identifier)
            case .sampler:
                return samplers.remove(identifier)
            case .shaderModule:
                return shaderModules.remove(identifier)
            case .texture:
                return textures.remove(identifier)
            case .textureView:
                return textureViews.remove(identifier)
            case .xrProjectionLayer:
                return xrProjectionLayers.remove(identifier)
            case .adapter, .commandEncoder, .compositorIntegration, .computePassEncoder, .presentationContext, .queue,
                .renderBundleEncoder, .renderPassEncoder, .xrBinding, .xrSubImage, .xrView:
                return nil
            }
        }
    }

    let owner: IPC.SwiftReceiverOwner
    // The identifier of the RemoteGPU that owns the registry, which the messages to its web process proxy are sent to.
    let gpuIdentifier: UInt64
    let renderingBackend: WebKit.RemoteRenderingBackend
    let videoFrameSources: GPUVideoFrameSources
    private let instance: InstanceReference
    private var entries: [EntryKey: Entry] = [:]
    private var stores = Stores()
    // Every device made: work in flight can keep a device alive after its entry is removed.
    private var devices: [DeviceWeakReference] = []

    init(
        owner: IPC.SwiftReceiverOwner,
        gpuIdentifier: UInt64,
        renderingBackend: WebKit.RemoteRenderingBackend,
        videoFrameSources: GPUVideoFrameSources,
        instance: InstanceReference
    ) {
        self.owner = owner
        self.gpuIdentifier = gpuIdentifier
        self.renderingBackend = renderingBackend
        self.videoFrameSources = videoFrameSources
        self.instance = instance
    }

    func remove(_ kind: Kind, _ identifier: UInt64) {
        guard entries.removeValue(forKey: EntryKey(kind: kind, identifier: identifier)) != nil else {
            return
        }
        _ = stores.remove(identifier, kind)
    }

    func removeAll() {
        // What's removed is released after the registry is empty.
        var removedEntries: [EntryKey: Entry] = [:]
        var removedStores = Stores()
        swap(&entries, &removedEntries)
        swap(&stores, &removedStores)
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpu-requestadapter: makes the adapter and its receiver, and the reply that
    // describes it. nil if there's no adapter.
    func requestAdapter(
        _ powerPreference: WebGPU.PowerPreference?,
        _ forceFallbackAdapter: Bool,
        _ xrCompatible: Bool,
        _ identifier: UInt64
    ) -> IPCTypes.RemoteGPURequestAdapterResponse? {
        guard
            let adapter = instance.requestAdapter(
                powerPreference: powerPreference,
                forceFallbackAdapter: forceFallbackAdapter,
                xrCompatible: xrCompatible
            )
        else {
            return nil
        }
        RemoteAdapter.add(adapter, WebGPURegistryLink(self, .adapter, identifier))
        let subgroupSizes = adapter.subgroupSizes
        return IPCTypes.RemoteGPURequestAdapterResponse(
            name: adapter.name,
            features: adapter.features.map { sameNumbering($0) },
            limits: IPCTypes.Limits(adapter.limits),
            isFallbackAdapter: false,
            subgroupMinSize: subgroupSizes.min,
            subgroupMaxSize: subgroupSizes.max,
            hasUnifiedMemory: adapter.hasUnifiedMemory
        )
    }

    // Makes the receivers of a device that an adapter made, and of its queue.
    func addDevice(_ device: DeviceReference, _ identifier: UInt64, _ queueIdentifier: UInt64) {
        guard !hasEntry(.device, identifier) else {
            return
        }
        devices.append(device.weakReference)
        let receiver = RemoteDevice(device, link: WebGPURegistryLink(self, .device, identifier))
        add(
            identifier,
            device,
            receiver: receiver,
            registration: IPC.registerSwiftStreamReceiver(owner, receiver.getMessageReceiver(), .RemoteDevice, identifier)
        )
        RemoteQueue.add(device.queue, WebGPURegistryLink(self, .queue, queueIdentifier))
    }

    // Makes the receiver of a compositor integration, whose canvas context comes later (addPresentationContext()).
    func addCompositorIntegration(_ identifier: UInt64) {
        RemoteCompositorIntegration.add(WebGPURegistryLink(self, .compositorIntegration, identifier))
    }

    // Makes a canvas context, and its receiver, for the compositor integration that shows it. False if there's no
    // compositor integration with that identifier.
    func addPresentationContext(_ identifier: UInt64, _ compositorIntegrationIdentifier: UInt64) -> Bool {
        guard
            let compositorIntegration = entries[EntryKey(kind: .compositorIntegration, identifier: compositorIntegrationIdentifier)]?.receiver
                as? RemoteCompositorIntegration
        else {
            return false
        }
        let presentationContext = instance.createPresentationContext()
        RemotePresentationContext.add(presentationContext, WebGPURegistryLink(self, .presentationContext, identifier))
        compositorIntegration.setCanvas(WebGPUCompositorCanvas(presentationContext))
        return true
    }

    func hasEntry(_ kind: Kind, _ identifier: UInt64) -> Bool {
        entries[EntryKey(kind: kind, identifier: identifier)] != nil
    }

    func hasDevice(_ identifier: UInt64) -> Bool {
        stores.devices.object(identifier) != nil
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpudevice-destroy for every device still alive.
    func destroyDevices() {
        for device in devices {
            device.destroy()
        }
        devices = []
    }

    // Whether there's an object of any kind with that identifier, and whether every one that there is, is valid, as
    // WebGPU::ObjectHeap::objectExistsAndValid() says.
    func objectState(_ identifier: UInt64) -> (exists: Bool, valid: Bool) {
        var exists = false
        var everyObjectIsValid = true
        for kind in Kind.allCases {
            guard let object = entries[EntryKey(kind: kind, identifier: identifier)]?.object else {
                continue
            }
            exists = true
            // The WebXR objects and the compositor integrations are never invalid, as when C++ received their messages.
            if let reference = object as? any GPUObjectReference, !reference.isValid {
                everyObjectIsValid = false
            }
        }
        return (exists, exists && everyObjectIsValid)
    }

    // Adds an object that Swift owns, with its receiver and the registration that keeps the receiver's messages coming,
    // unless the identifier is in use by an object of its kind. A kind of object that messages name goes in its store too.
    // Callers check first (WebGPURegistryLink.objectsForNewEntry): dropping a registration can stop the messages of the
    // entry that stays.
    @discardableResult
    private func add(_ identifier: UInt64, _ entry: Entry) -> Bool {
        let key = EntryKey(kind: entry.kind, identifier: identifier)
        // The identifier comes from the web process, so an identifier in use is the web process's doing, not a GPU process
        // bug, and doesn't assert: the first object keeps the identifier and the new one is dropped, returning false, as
        // WebGPU::ObjectHeap::addObject() did. The objectsForNewEntry check normally stops it before this.
        guard entries[key] == nil else {
            return false
        }
        entries[key] = entry
        return true
    }

    func add(_ identifier: UInt64, _ compositorIntegration: RemoteCompositorIntegration, registration: IPC.SwiftStreamReceiverRegistration?)
    {
        add(identifier, Entry(compositorIntegration, compositorIntegration, registration, .compositorIntegration))
    }

    func add(_ identifier: UInt64, _ object: AdapterReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        add(identifier, Entry(object, receiver, registration, .adapter))
    }

    func add(_ identifier: UInt64, _ object: BindGroupReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .bindGroup)) {
            stores.bindGroups.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: BindGroupLayoutReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .bindGroupLayout)) {
            stores.bindGroupLayouts.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: BufferReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .buffer)) {
            stores.buffers.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: CommandBufferReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .commandBuffer)) {
            stores.commandBuffers.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: CommandEncoderReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        add(identifier, Entry(object, receiver, registration, .commandEncoder))
    }

    func add(
        _ identifier: UInt64,
        _ object: ComputePassEncoderReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        add(identifier, Entry(object, receiver, registration, .computePassEncoder))
    }

    func add(
        _ identifier: UInt64,
        _ object: ComputePipelineReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .computePipeline)) {
            stores.computePipelines.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: DeviceReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .device)) {
            stores.devices.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: ExternalTextureReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .externalTexture)) {
            stores.externalTextures.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: PipelineLayoutReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .pipelineLayout)) {
            stores.pipelineLayouts.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: PresentationContextReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        add(identifier, Entry(object, receiver, registration, .presentationContext))
    }

    func add(_ identifier: UInt64, _ object: QuerySetReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .querySet)) {
            stores.querySets.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: QueueReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        add(identifier, Entry(object, receiver, registration, .queue))
    }

    func add(_ identifier: UInt64, _ object: RenderBundleReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?)
    {
        if add(identifier, Entry(object, receiver, registration, .renderBundle)) {
            stores.renderBundles.insert(object, identifier)
        }
    }

    func add(
        _ identifier: UInt64,
        _ object: RenderBundleEncoderReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        add(identifier, Entry(object, receiver, registration, .renderBundleEncoder))
    }

    func add(
        _ identifier: UInt64,
        _ object: RenderPassEncoderReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        add(identifier, Entry(object, receiver, registration, .renderPassEncoder))
    }

    func add(
        _ identifier: UInt64,
        _ object: RenderPipelineReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .renderPipeline)) {
            stores.renderPipelines.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: SamplerReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .sampler)) {
            stores.samplers.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: ShaderModuleReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?)
    {
        if add(identifier, Entry(object, receiver, registration, .shaderModule)) {
            stores.shaderModules.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: TextureReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        if add(identifier, Entry(object, receiver, registration, .texture)) {
            stores.textures.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: TextureViewReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?)
    {
        if add(identifier, Entry(object, receiver, registration, .textureView)) {
            stores.textureViews.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: XRBindingReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        add(identifier, Entry(object, receiver, registration, .xrBinding))
    }

    func add(
        _ identifier: UInt64,
        _ object: XRProjectionLayerReference,
        receiver: AnyObject,
        registration: IPC.SwiftStreamReceiverRegistration?
    ) {
        if add(identifier, Entry(object, receiver, registration, .xrProjectionLayer)) {
            stores.xrProjectionLayers.insert(object, identifier)
        }
    }

    func add(_ identifier: UInt64, _ object: XRSubImageReference, receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        add(identifier, Entry(object, receiver, registration, .xrSubImage))
    }

    // A WebXR view has no object of its own, so its receiver is its entry's object too.
    func add(_ identifier: UInt64, view receiver: AnyObject, registration: IPC.SwiftStreamReceiverRegistration?) {
        add(identifier, Entry(receiver, receiver, registration, .xrView))
    }

    // The object with that identifier, if there is one: identifiers are of one kind of object.
    func object(_ identifier: IPCTypes.WebGPUBindGroupIdentifier) -> BindGroupReference? {
        stores.bindGroups.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUBindGroupLayoutIdentifier) -> BindGroupLayoutReference? {
        stores.bindGroupLayouts.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUBufferIdentifier) -> BufferReference? {
        stores.buffers.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUCommandBufferIdentifier) -> CommandBufferReference? {
        stores.commandBuffers.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUComputePipelineIdentifier) -> ComputePipelineReference? {
        stores.computePipelines.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUDeviceIdentifier) -> DeviceReference? {
        stores.devices.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUExternalTextureIdentifier) -> ExternalTextureReference? {
        stores.externalTextures.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUPipelineLayoutIdentifier) -> PipelineLayoutReference? {
        stores.pipelineLayouts.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUQuerySetIdentifier) -> QuerySetReference? {
        stores.querySets.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPURenderBundleIdentifier) -> RenderBundleReference? {
        stores.renderBundles.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPURenderPipelineIdentifier) -> RenderPipelineReference? {
        stores.renderPipelines.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUSamplerIdentifier) -> SamplerReference? {
        stores.samplers.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUShaderModuleIdentifier) -> ShaderModuleReference? {
        stores.shaderModules.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUTextureIdentifier) -> TextureReference? {
        stores.textures.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUTextureViewIdentifier) -> TextureViewReference? {
        stores.textureViews.object(identifier.rawValue)
    }

    func object(_ identifier: IPCTypes.WebGPUXRProjectionLayerIdentifier) -> XRProjectionLayerReference? {
        stores.xrProjectionLayers.object(identifier.rawValue)
    }
}

// The objects of one kind in a registry, by identifier: open addressing with linear probing, and a hash of one
// multiplication, as WTF's integer hash tables have, which costs much less than Dictionary's SipHash.
private struct WebGPUObjectStore<Object: AnyObject> {
    private struct Slot {
        var identifier: UInt64 = 0
        var object: Object?
    }

    // Empty, or a power of two at least twice count, so that every probe reaches a slot with no object.
    private var slots: [Slot] = []
    private var count = 0

    private static func home(_ identifier: UInt64, _ mask: Int) -> Int {
        Int(truncatingIfNeeded: (identifier &* 0x9E37_79B9_7F4A_7C15) >> 32) & mask
    }

    func object(_ identifier: UInt64) -> Object? {
        guard !slots.isEmpty else {
            return nil
        }
        let mask = slots.count - 1
        var index = Self.home(identifier, mask)
        while let object = slots[index].object {
            if slots[index].identifier == identifier {
                return object
            }
            index = (index + 1) & mask
        }
        return nil
    }

    mutating func insert(_ object: Object, _ identifier: UInt64) {
        if (count + 1) * 2 > slots.count {
            grow()
        }
        let mask = slots.count - 1
        var index = Self.home(identifier, mask)
        while slots[index].object != nil {
            if slots[index].identifier == identifier {
                return
            }
            index = (index + 1) & mask
        }
        slots[index] = Slot(identifier: identifier, object: object)
        count += 1
    }

    // The object removed, which the caller releases after the change.
    mutating func remove(_ identifier: UInt64) -> Object? {
        guard !slots.isEmpty else {
            return nil
        }
        let mask = slots.count - 1
        var hole = Self.home(identifier, mask)
        while true {
            guard slots[hole].object != nil else {
                return nil
            }
            if slots[hole].identifier == identifier {
                break
            }
            hole = (hole + 1) & mask
        }
        let removed = slots[hole].object
        // Moves back into the hole each later object of its run that a probe from its home would no longer reach.
        var index = hole
        while true {
            index = (index + 1) & mask
            guard slots[index].object != nil else {
                break
            }
            if (index - Self.home(slots[index].identifier, mask)) & mask >= (index - hole) & mask {
                slots.swapAt(hole, index)
                hole = index
            }
        }
        slots[hole] = Slot()
        count -= 1
        return removed
    }

    private mutating func grow() {
        let previous = slots
        slots = Array(repeating: Slot(), count: max(8, previous.count * 2))
        let mask = slots.count - 1
        for slot in previous where slot.object != nil {
            var index = Self.home(slot.identifier, mask)
            while slots[index].object != nil {
                index = (index + 1) & mask
            }
            slots[index] = slot
        }
    }
}

// The object a message names, which it must: a message naming one that doesn't exist is invalid.
func messageChecked<Object>(
    _ object: Object?,
    function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line
) throws(InvalidMessage) -> Object {
    try messageCheck(function: function, file: file, line: line) {
        object != nil
    }
    guard let object else {
        preconditionFailure("messageCheck() didn't throw")
    }
    return object
}

extension WebGPU.Extent3D {
    init(_ extent: IPCTypes.Extent3D) {
        self.init(
            width: extent.width,
            height: extent.height,
            depthOrArrayLayers: extent.depthOrArrayLayers
        )
    }
}

extension WebGPU.Origin3D {
    init(_ origin: IPCTypes.Origin3D) {
        self.init(
            x: origin.x,
            y: origin.y,
            z: origin.z
        )
    }
}

extension WebGPU.TexelCopyBufferLayout {
    init(_ layout: IPCTypes.TexelCopyBufferLayout) {
        self.init(offset: layout.offset, bytesPerRow: .init(), rowsPerImage: .init())
        if let bytesPerRow = layout.bytesPerRow {
            self.bytesPerRow = .init(bytesPerRow)
        }
        if let rowsPerImage = layout.rowsPerImage {
            self.rowsPerImage = .init(rowsPerImage)
        }
    }
}

extension TextureCopyLocation {
    // ConvertFromBackingContext's conversion of the location, apart from the texture.
    init(_ location: IPCTypes.ImageCopyTexture) {
        self.init()
        mipLevel = location.mipLevel
        origin = location.origin.map { WebGPU.Origin3D($0) } ?? WebGPU.Origin3D(x: 0, y: 0, z: 0)
        aspect = sameNumbering(location.aspect)
    }
}

// WebGPU::maxCrossProcessResourceCopySize (RemoteBufferProxy.h): the most data a write sends in a message of the stream.
private let maxCrossProcessResourceCopySize = 16 * 1024 * 1024

// Whether a write with copy is no larger than the web process sends in a message.
func isValidWebGPUWriteWithCopySize(_ size: Int) -> Bool {
    size <= maxCrossProcessResourceCopySize
}

// The bytes of the shared memory that a message's handle names, mapped read-only, for a write that may read them after
// it returns. nil if there's none, or no more than the message could have carried in the stream.
func mapWebGPUWriteSharedMemory(_ handle: consuming IPCTypes.SharedMemoryHandle?) -> IPCTypes.ReadOnlySharedMemory? {
    switch consume handle {
    case .none:
        return nil
    case .some(let handle):
        guard let memory = handle.mapReadOnly(), memory.size > UInt64(maxCrossProcessResourceCopySize) else {
            return nil
        }
        return memory
    }
}

private final class SharedMemoryByteSource: GPUByteSource {
    private let memory: IPCTypes.ReadOnlySharedMemory

    init(_ memory: IPCTypes.ReadOnlySharedMemory) {
        self.memory = memory
    }

    func withBytes<R>(_ body: (RawSpan) -> R) -> R {
        readSharedBytes(body)
    }

    private func readSharedBytes<R>(_ body: (RawSpan) -> R) -> R {
        // Safety: GPUByteOwner reads raw bytes once into Metal buffer/texture uploads without header-then-payload TOCTOU.
        unsafe memory.withBytes(body)
    }
}

// The owner a large write keeps the mapping with until it has read it.
func gpuByteOwner(_ memory: IPCTypes.ReadOnlySharedMemory) -> GPUByteOwner {
    makeByteOwner(SharedMemoryByteSource(memory))
}

private func makeByteOwner(_ source: SharedMemoryByteSource) -> GPUByteOwner {
    // Safety: the mapping is read-only in this process, and stays at the same address and size until
    // ReadOnlySharedMemory's deinit (SwiftCoding.swift), which may run on any thread.
    unsafe GPUByteOwner(source)
}

// A Swift receiver's link to the registry that owns it: its entry, which it removes when the web process destructs its
// object, and the objects its messages name, which most messages look up. Strong, because a weak reference costs as much
// to load as the lookup itself. The cycle through the registry's entries ends when the RemoteGPU empties the registry, as
// it does when it stops; work still in flight after that finds nothing, and the RemoteGPU, whose stream connection has
// gone by then, registers nothing.
struct WebGPURegistryLink {
    let objects: WebGPUImplTable?
    let kind: WebGPUObjectKind
    let identifier: UInt64

    init(_ objects: WebGPUImplTable, _ kind: WebGPUObjectKind, _ identifier: UInt64) {
        self.objects = objects
        self.kind = kind
        self.identifier = identifier
    }

    // The registry, if it has no entry of the link's kind with the link's identifier. An object made for an identifier in
    // use is dropped and the entry kept, as WebGPU::ObjectHeap::addObject() kept it.
    var objectsForNewEntry: WebGPUImplTable? {
        objects.flatMap { $0.hasEntry(kind, identifier) ? nil : $0 }
    }

    // A link for a child of the receiver's object, in the same registry, of the kind its identifier's type says.
    private func child(_ kind: WebGPUObjectKind, _ identifier: UInt64) -> WebGPURegistryLink? {
        objects.map { WebGPURegistryLink($0, kind, identifier) }
    }

    func child(_ identifier: IPCTypes.WebGPUBindGroupIdentifier) -> WebGPURegistryLink? {
        child(.bindGroup, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUBindGroupLayoutIdentifier) -> WebGPURegistryLink? {
        child(.bindGroupLayout, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUBufferIdentifier) -> WebGPURegistryLink? {
        child(.buffer, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUCommandBufferIdentifier) -> WebGPURegistryLink? {
        child(.commandBuffer, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUCommandEncoderIdentifier) -> WebGPURegistryLink? {
        child(.commandEncoder, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUComputePassEncoderIdentifier) -> WebGPURegistryLink? {
        child(.computePassEncoder, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUComputePipelineIdentifier) -> WebGPURegistryLink? {
        child(.computePipeline, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUExternalTextureIdentifier) -> WebGPURegistryLink? {
        child(.externalTexture, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUPipelineLayoutIdentifier) -> WebGPURegistryLink? {
        child(.pipelineLayout, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUQuerySetIdentifier) -> WebGPURegistryLink? {
        child(.querySet, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPURenderBundleIdentifier) -> WebGPURegistryLink? {
        child(.renderBundle, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPURenderBundleEncoderIdentifier) -> WebGPURegistryLink? {
        child(.renderBundleEncoder, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPURenderPassEncoderIdentifier) -> WebGPURegistryLink? {
        child(.renderPassEncoder, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPURenderPipelineIdentifier) -> WebGPURegistryLink? {
        child(.renderPipeline, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUSamplerIdentifier) -> WebGPURegistryLink? {
        child(.sampler, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUShaderModuleIdentifier) -> WebGPURegistryLink? {
        child(.shaderModule, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUTextureIdentifier) -> WebGPURegistryLink? {
        child(.texture, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUTextureViewIdentifier) -> WebGPURegistryLink? {
        child(.textureView, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUXRBindingIdentifier) -> WebGPURegistryLink? {
        child(.xrBinding, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUXRProjectionLayerIdentifier) -> WebGPURegistryLink? {
        child(.xrProjectionLayer, identifier.rawValue)
    }

    func child(_ identifier: IPCTypes.WebGPUXRSubImageIdentifier) -> WebGPURegistryLink? {
        child(.xrSubImage, identifier.rawValue)
    }

    func remove() {
        objects?.remove(kind, identifier)
    }

    func sharedPreferencesForWebProcess() -> WebKit.OptionalSharedPreferencesForWebProcess {
        objects?.owner.sharedPreferencesForWebProcess() ?? .init()
    }
}

#endif // ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_WEBGPU_SWIFT
