// Copyright (c) 2021-2026 Apple Inc. All rights reserved.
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

import Foundation
import IOSurface
import Metal
#if hasAttribute(diagnose)
@diagnose(UnusedImportAccess, as: ignored, reason: "Needed for exposed SPI")
#endif
public import WebGPU_Private.WebGPUCpp

// https://gpuweb.github.io/gpuweb/#gpudevice
//
// Used only on its Instance's API thread, so deliberately not Sendable: the device observer and the Metal completed
// handlers hop back through the Instance's scheduler, and hand their references to the device over to the work items,
// so that the last of them is released on the API thread.
@_spi(WebKitGPU)
public final class DeviceImpl: GPUObjectReference, LinkedImpl {
    private struct ErrorScope {
        let filter: WebGPU.ErrorFilter
        // The first error the scope caught; later ones are dropped.
        var error: (type: WebGPU.ErrorType, message: Swift.String)?
    }

    private var linkSlot = ImplLinkSlot<DeviceImpl>()
    // nil == invalid, lost or destroyed device.
    private var metalDevice: (any MTLDevice)?
    private var lost = false
    private var destroyed = false

    private var errorScopes: [ErrorScope] = []
    private var errorReportingPaused = false

    // Called with each error that no error scope catches, until the device is lost or the callback is replaced. A call
    // holds the callback it runs, which it can replace or drop.
    private var uncapturedErrorCallback: ((CaughtError) -> Void)?
    private var deviceLostCallback: ((WebGPU.DeviceLostReason) -> Void)?

    let capabilities: DeviceCapabilities
    /// The limits the encoders read, and the Metal buffer slots that follow from them.
    let encoderLimits: EncoderLimits

    private let backingAppleGPUFamily: UInt32
    private let backingMaxVerticesPerDrawCall: UInt32
    private let shaderValidationEnabled: Bool

    private let backingPlaceholderBuffer: (any MTLBuffer)?
    private let backingPlaceholderTexture: (any MTLTexture)?
    private let backingPlaceholderDepthStencilTexture: (any MTLTexture)?

    // Keyed by HelperPipelineSlot (DeviceHelpers.swift).
    private var renderPipelineStates: [UInt8: any MTLRenderPipelineState] = [:]
    private var dispatchCallBuffer: (any MTLBuffer)?
    private var dispatchCallPipelineState: (any MTLComputePipelineState)?
    /// nopVertexFunction()'s function, once compiled (nil within when the compile failed).
    private var nopVertexFunctionCache: (any MTLFunction)?? = nil
    private var resolveTimestampsEvent: (any MTLSharedEvent)?

    private static let maxPipelines: UInt64 = 1 << (64 - 5)
    private var nextCommandEncoderId: UInt64 = 0
    private var lastPipelineLayoutId: UInt64 = 0
    private var lastPipelineId: UInt64 = 0
    private var lastBindGroupLayoutId: UInt32 = 0
    private var lastBindGroupId: UInt32 = 0
    // Pairs of bind group layout ids (low and high 32 bits) known to be compatible. Lookups only: its order never shows.
    private var bindGroupCompatibilityCache = WTFHashSet<UInt64>()
    // The scheduler of the Instance of the device's adapter, if it had one when the device was made: the asynchronous
    // pipeline compiles hop back through it.
    private let instanceSchedulerHandle: InstanceSchedulerHandle?
    // The Instance of the device's adapter, if it had one when the device was made.
    private let instanceLink: ImplLink<InstanceImpl>?
    var instanceImpl: InstanceImpl? {
        instanceLink?.impl
    }
    let externalTextureImporter: ExternalTextureImporter
    /// The valid textures createTexture made, which destroy() destroys.
    var textures = ImplLinkList<TextureImpl>()

    let defaultQueueImpl: QueueImpl
    // The adapter also provides the Instance. A valid device has one XR sub-image. The device observer is the token of
    // the macOS device-removal observer, which deinit unregisters.
    private let adapterImpl: AdapterImpl
    // Whether the Instance had a web process to attribute resources to when the device was made. The Instance's web
    // process never changes and a gone Instance never comes back, so without one nothing is ever attributed.
    private let attributesResources: Bool
    private(set) var xrSubImageImpl: XRSubImageImpl?
    // The debug encoder timestamps: each command buffer's counter sample buffers until its last encoder ends, then the
    // buffers they were resolved into until it completes. The command buffers are weak keys.
    private let sampleCounterBuffers = NSMapTable<AnyObject, NSMutableArray>.weakToStrongObjects()
    private let resolvedSampleCounterBuffers = NSMapTable<AnyObject, NSMutableArray>.weakToStrongObjects()
    private var backingDeviceObserver: (any NSObjectProtocol)?

    fileprivate init(
        metalDevice: (any MTLDevice)?,
        capabilities: GPUCapabilities,
        adapterImpl: AdapterImpl,
        defaultQueue: (any MTLCommandQueue)?
    ) {
        self.metalDevice = metalDevice
        self.adapterImpl = adapterImpl
        let instanceImpl = adapterImpl.instanceImpl
        instanceLink = instanceImpl?.link
        instanceSchedulerHandle = instanceImpl?.schedulerHandle
        attributesResources = DeviceImpl.instanceHasWebProcess(adapterImpl)
        defaultQueueImpl = defaultQueue.map { makeQueueImpl($0) } ?? makeInvalidQueueImpl()
        externalTextureImporter = ExternalTextureImporter(metalDevice: metalDevice)
        let deviceCapabilities = DeviceCapabilities(capabilities)
        self.capabilities = deviceCapabilities
        guard let metalDevice else {
            backingAppleGPUFamily = 0
            backingMaxVerticesPerDrawCall = 0
            shaderValidationEnabled = true
            encoderLimits = .invalidDevice
            backingPlaceholderBuffer = nil
            backingPlaceholderTexture = nil
            backingPlaceholderDepthStencilTexture = nil
            defaultQueueImpl.deviceImpl = self
            defaultQueueImpl.setSchedulerHandle(instanceSchedulerHandle)
            return
        }
        backingAppleGPUFamily = computeAppleGPUFamily(metalDevice)
        backingMaxVerticesPerDrawCall = computeMaxCountForDevice(metalDevice)
        shaderValidationEnabled = WebGPUSwift.isShaderValidationEnabled(metalDevice)
        encoderLimits = deviceCapabilities.validDeviceEncoderLimits
        let placeholderBuffer = makeBuffer(metalDevice, 1, .shared, .defaultCache, .default)
        DeviceImpl.setOwnerWithIdentity(placeholderBuffer, adapterImpl)
        backingPlaceholderBuffer = placeholderBuffer
        (backingPlaceholderTexture, backingPlaceholderDepthStencilTexture) = makePlaceholderTextures(metalDevice)
        defaultQueueImpl.deviceImpl = self
        defaultQueueImpl.setSchedulerHandle(instanceSchedulerHandle)
        xrSubImageImpl = makeXRSubImageImpl()
    }

    var link: ImplLink<DeviceImpl> {
        linkSlot.link(for: self)
    }

    deinit {
        linkSlot.end()
        #if WTF_PLATFORM_MAC
        if let backingDeviceObserver {
            removeDeviceObserver(backingDeviceObserver)
        }
        #endif
        completeCallbacksForDestruction()
    }

    // MARK: Validity and loss

    func device() -> (any MTLDevice)? {
        metalDevice
    }

    public func isValid() -> Bool {
        metalDevice != nil
    }

    func isLost() -> Bool {
        lost
    }

    func isDestroyed() -> Bool {
        destroyed
    }

    func makeInvalid() {
        metalDevice = nil
        defaultQueueImpl.makeInvalid()
    }

    // The callback runs between the adapter's invalidation and the queue's, and sees the device lost.
    func loseTheDevice(_ reason: WebGPU.DeviceLostReason) {
        metalDevice = nil
        adapterImpl.makeInvalid()
        lost = true
        if let callback = deviceLostCallback.take() {
            callback(reason)
        }
        defaultQueueImpl.makeInvalid()
        // No errors are surfaced from a lost device.
        uncapturedErrorCallback = nil
    }

    public func destroy() {
        destroyed = true
        destroyAllTextures()
        loseTheDevice(.Destroyed)
    }

    // MARK: Callbacks

    // resolveDeviceLostPromise's callback; nil registers nothing.
    func setDeviceLostCallback(_ callback: ((WebGPU.DeviceLostReason) -> Void)?) {
        if let previous = deviceLostCallback.take() {
            previous(.Destroyed)
        }
        deviceLostCallback = callback
        if lost {
            loseTheDevice(.Destroyed)
        } else if !adapterImpl.isValid() {
            loseTheDevice(.Unknown)
        }
    }

    // nil stops the reporting. A lost device reports no errors, so it doesn't keep the callback.
    func setUncapturedErrorCallback(_ callback: ((CaughtError) -> Void)?) {
        guard let callback, !lost else {
            uncapturedErrorCallback = nil
            return
        }
        uncapturedErrorCallback = callback
    }

    private func completeCallbacksForDestruction() {
        if let callback = deviceLostCallback.take() {
            callback(.Destroyed)
        }
        uncapturedErrorCallback = nil
    }

    // MARK: Error scopes

    public func pushErrorScope(_ filter: WebGPU.ErrorFilter) {
        errorScopes.append(ErrorScope(filter: filter, error: nil))
    }

    // https://gpuweb.github.io/gpuweb/#abstract-opdef-generate-an-error
    // Reported to the current error scope (https://gpuweb.github.io/gpuweb/#abstract-opdef-current-error-scope), or
    // as uncaptured when reporting is not paused and no scope with a matching filter is open.
    func generateAnError(_ filter: WebGPU.ErrorFilter, _ type: WebGPU.ErrorType, _ message: Swift.String) {
        if errorReportingPaused {
            return
        }
        if let index = errorScopes.lastIndex(where: { $0.filter == filter }) {
            if errorScopes[index].error == nil {
                errorScopes[index].error = (type: type, message: message)
            }
            return
        }
        dispatchUncapturedError((type: type, message: message))
    }

    // https://www.w3.org/TR/webgpu/#abstract-opdef-dispatch-error
    private func dispatchUncapturedError(_ error: CaughtError) {
        if lost {
            return
        }
        if let callback = uncapturedErrorCallback {
            callback(error)
        }
    }

    // https://gpuweb.github.io/gpuweb/#abstract-opdef-generate-a-validation-error
    func generateAValidationError(_ message: Swift.String) {
        generateAnError(.Validation, .Validation, message)
    }

    func generateAValidationError(_ message: NSString) {
        generateAValidationError(message as Swift.String)
    }

    // https://gpuweb.github.io/gpuweb/#abstract-opdef-generate-an-out-of-memory-error
    func generateAnOutOfMemoryError(_ message: Swift.String) {
        generateAnError(.OutOfMemory, .OutOfMemory, message)
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpudevice-poperrorscope
    // `callback` gets whether the scope was popped (or the device is lost) and the error the scope caught. A lost device
    // completes as a scope without errors; an empty stack fails. Without an Instance to call back on, the scope's error
    // is dropped and the callback runs now.
    func popErrorScopeCaughtError(_ callback: @escaping (Bool, CaughtError?) -> Void) {
        if lost {
            callback(true, nil)
            return
        }
        guard let scope = errorScopes.popLast() else {
            callback(false, nil)
            return
        }
        guard instanceImpl != nil else {
            callback(true, nil)
            return
        }
        let caught = scope.error
        scheduleWork {
            if let caught {
                callback(false, caught)
            } else {
                callback(true, nil)
            }
        }
    }

    // Runs `work` in a later work item on the API thread, or now, without the Instance to schedule it.
    func scheduleWork(_ work: @escaping () -> Void) {
        guard instanceImpl != nil, let instanceSchedulerHandle else {
            return work()
        }
        // Off the API thread, as in a deinit after the embedder stopped, the work can't run: it is only released.
        guard instanceSchedulerHandle.isAPIThread() else {
            return releaseOnAPIThread(work, instanceSchedulerHandle.scheduler)
        }
        APIThreadWork<Void>(on: instanceSchedulerHandle) { _ in work() }.schedule(())
    }

    // Returns the previous value.
    func pauseErrorReporting(_ pause: Bool) -> Bool {
        let previous = errorReportingPaused
        errorReportingPaused = pause
        return previous
    }

    func isErrorReportingPaused() -> Bool {
        errorReportingPaused
    }

    // MARK: Capabilities

    // WebGPU::Device::limits(), by value.
    func deviceLimits() -> WebGPU.Limits {
        capabilities.limits
    }

    func hasFeature(_ feature: WebGPU.FeatureName) -> Bool {
        capabilities.hasFeature(feature)
    }

    var featureList: [WebGPU.FeatureName] {
        capabilities.features
    }

    func timestampCounterSet() -> (any MTLCounterSet)? {
        capabilities.base.timestampCounterSet
    }

    func memoryBarrierLimit() -> UInt32 {
        capabilities.base.memoryBarrierLimit
    }

    func supportsNonPrivateDepthStencilTextures() -> Bool {
        capabilities.base.supportsNonPrivateDepthStencilTextures
    }

    func supportsMemorylessTextures() -> Bool {
        capabilities.base.supportsMemorylessTextures
    }

    // The slots the shader compiler puts the dynamic offsets in: the ones the encoders send them to. Only for a valid
    // device (Device::createShaderModule checks first).
    func maxBuffersPlusVertexBuffersForVertexStage() -> UInt32 {
        encoderLimits.slots.vertexDynamicOffsets.rawValue
    }

    func maxBuffersForFragmentStage() -> UInt32 {
        encoderLimits.slots.fragmentDynamicOffsets.rawValue
    }

    func maxBuffersForComputeStage() -> UInt32 {
        encoderLimits.slots.computeDynamicOffsets.rawValue
    }

    // MARK: Device-derived scalars

    func appleGPUFamily() -> UInt32 {
        backingAppleGPUFamily
    }

    func maxVerticesPerDrawCall() -> UInt32 {
        backingMaxVerticesPerDrawCall
    }

    func isShaderValidationEnabled() -> Bool {
        shaderValidationEnabled
    }

    // MARK: Resources, attributed to the web process that owns the device's Instance

    // Looks the web process up on every call: nothing is attributed once the Instance is gone.
    func setOwnerWithIdentity(_ resource: (any MTLResource)?) {
        if attributesResources {
            DeviceImpl.setOwnerWithIdentity(resource, adapterImpl)
        }
    }

    private static func instanceHasWebProcess(_ adapter: AdapterImpl) -> Bool {
        let webProcessID = adapter.webProcessIdentity()
        return withExtendedLifetime(webProcessID) {
            webProcessID.sendRight() != MACH_PORT_NULL
        }
    }

    private static func setOwnerWithIdentity(_ resource: (any MTLResource)?, _ adapter: AdapterImpl) {
        let webProcessID = adapter.webProcessIdentity()
        withExtendedLifetime(webProcessID) {
            let port = webProcessID.sendRight()
            guard port != MACH_PORT_NULL, let resource, resource.responds(to: setOwnerWithIdentitySelector) else {
                return
            }
            _ = resource.__setOwnerWithIdentity(port)
        }
    }

    func safeCreateBuffer(
        _ length: UInt,
        _ storageMode: MTLStorageMode,
        _ skipAttribution: Bool = false,
        _ cpuCacheMode: MTLCPUCacheMode = .defaultCache,
        _ hazardTrackingMode: MTLHazardTrackingMode = .default
    ) -> (any MTLBuffer)? {
        let buffer = metalDevice.flatMap { makeBuffer($0, length, storageMode, cpuCacheMode, hazardTrackingMode) }
        if !skipAttribution {
            setOwnerWithIdentity(buffer)
        }
        return buffer
    }

    func safeCreateBuffer(_ length: UInt, _ skipAttribution: Bool = false) -> (any MTLBuffer)? {
        safeCreateBuffer(length, .shared, skipAttribution)
    }

    func newTextureWithDescriptor(_ descriptor: MTLTextureDescriptor, _ ioSurface: IOSurfaceRef?, _ plane: UInt) -> (any MTLTexture)? {
        let texture =
            if let ioSurface {
                metalDevice?.makeTexture(descriptor: descriptor, iosurface: ioSurface, plane: Int(clamping: plane))
            } else {
                metalDevice?.makeTexture(descriptor: descriptor)
            }
        setOwnerWithIdentity(texture)
        return texture
    }

    // MARK: Placeholder resources

    func placeholderBuffer() -> (any MTLBuffer)? {
        backingPlaceholderBuffer
    }

    func placeholderTexture(_ depthOrStencil: Bool) -> (any MTLTexture)? {
        depthOrStencil ? backingPlaceholderDepthStencilTexture : backingPlaceholderTexture
    }

    // MARK: Lazily created helpers, built in DeviceHelpers.swift

    func cachedRenderPipelineState(_ slot: UInt8) -> (any MTLRenderPipelineState)? {
        renderPipelineStates[slot]
    }

    func setCachedRenderPipelineState(_ slot: UInt8, _ state: (any MTLRenderPipelineState)?) {
        renderPipelineStates[slot] = state
    }

    func cachedDispatchCallBuffer() -> (any MTLBuffer)? {
        dispatchCallBuffer
    }

    func setCachedDispatchCallBuffer(_ buffer: (any MTLBuffer)?) {
        dispatchCallBuffer = buffer
    }

    func cachedDispatchCallPipelineState() -> (any MTLComputePipelineState)? {
        dispatchCallPipelineState
    }

    func setCachedDispatchCallPipelineState(_ state: (any MTLComputePipelineState)?) {
        dispatchCallPipelineState = state
    }

    // The vertex function of CommandEncoder's clear passes, compiled once per device.
    func nopVertexFunction() -> (any MTLFunction)? {
        if let nopVertexFunctionCache {
            return nopVertexFunctionCache
        }
        let function = compileNopVertexFunction(device())
        nopVertexFunctionCache = .some(function)
        return function
    }

    // MARK: Debug encoder timestamps (DebugToggles.enableEncoderTimestamps())

    // A counter sample buffer of `timestampCount` samples for a pass of `commandBuffer`, tracked for it.
    func timestampsBuffer(_ commandBuffer: (any MTLCommandBuffer)?, _ timestampCount: Int) -> (any MTLCounterSampleBuffer)? {
        #if WTF_PLATFORM_WATCHOS
        return nil
        #else
        guard let metalDevice else {
            return nil
        }
        let descriptor = MTLCounterSampleBufferDescriptor()
        descriptor.sampleCount = timestampCount
        descriptor.storageMode = .shared
        descriptor.counterSet = timestampCounterSet()
        let buffer: any MTLCounterSampleBuffer
        do {
            buffer = try metalDevice.makeCounterSampleBuffer(descriptor: descriptor)
        } catch {
            logAlways("newCounterSamplerBufferWithDescriptor failed \(error.localizedDescription)")
            return nil
        }
        trackTimestampsBuffer(commandBuffer, buffer)
        return buffer
        #endif
    }

    // Records a counter sample buffer of `commandBuffer`, to resolve when its last encoder ends.
    func trackTimestampsBuffer(_ commandBuffer: (any MTLCommandBuffer)?, _ counterSampleBuffer: any MTLCounterSampleBuffer) {
        guard let commandBuffer else {
            return
        }
        if let sampleBuffers = sampleCounterBuffers.object(forKey: commandBuffer) {
            sampleBuffers.add(counterSampleBuffer)
        } else {
            sampleCounterBuffers.setObject(NSMutableArray(object: counterSampleBuffer), forKey: commandBuffer)
        }
    }

    // Resolves the counter sample buffers tracked for `commandBuffer` into buffers that are logged when it completes.
    func resolveTimestampsForBuffer(_ commandBuffer: (any MTLCommandBuffer)?) {
        guard enableEncoderTimestamps(), let commandBuffer, let sampleBuffers = sampleCounterBuffers.object(forKey: commandBuffer) else {
            return
        }
        sampleCounterBuffers.removeObject(forKey: commandBuffer)
        for case let sampleBuffer as any MTLCounterSampleBuffer in sampleBuffers {
            let blitCommandEncoder = commandBuffer.makeBlitCommandEncoder()
            let timestampCount = sampleBuffer.sampleCount
            guard let counterDataBuffer = safeCreateBuffer(UInt(MemoryLayout<MTLCounterResultTimestamp>.size) * UInt(timestampCount)) else {
                blitCommandEncoder?.endEncoding()
                continue
            }
            blitCommandEncoder?.resolveCounters(sampleBuffer, range: 0..<timestampCount, destinationBuffer: counterDataBuffer, destinationOffset: 0)
            blitCommandEncoder?.endEncoding()
            let resolvedBuffers: NSMutableArray
            if let existing = resolvedSampleCounterBuffers.object(forKey: commandBuffer) {
                existing.add(counterDataBuffer)
                resolvedBuffers = existing
            } else {
                resolvedBuffers = NSMutableArray(object: counterDataBuffer)
                resolvedSampleCounterBuffers.setObject(resolvedBuffers, forKey: commandBuffer)
            }
            let logAndForget = instanceSchedulerHandle.map { scheduler in
                APIThreadWork<Void>(on: scheduler) { [link, weak commandBuffer] _ in
                    logEncoderTimestamps(resolvedBuffers)
                    if let commandBuffer {
                        link.impl?.resolvedSampleCounterBuffers.removeObject(forKey: commandBuffer)
                    }
                }
            }
            commandBuffer.addCompletedHandler { _ in
                logAndForget?.schedule(())
            }
        }
    }

    // Not created on a lost device; once created it outlives the loss.
    func resolveTimestampsSharedEvent() -> (any MTLSharedEvent)? {
        if resolveTimestampsEvent == nil {
            resolveTimestampsEvent = metalDevice?.makeSharedEvent()
        }
        return resolveTimestampsEvent
    }

    // MARK: Object identifiers

    func takeCommandEncoderId() -> UInt64 {
        defer { nextCommandEncoderId &+= 1 }
        return nextCommandEncoderId
    }

    func pipelineLayoutIdsExhausted() -> Bool {
        lastPipelineLayoutId == UInt64.max
    }

    func takePipelineLayoutId() -> UInt64 {
        lastPipelineLayoutId += 1
        return lastPipelineLayoutId
    }

    func pipelineIdsExhausted() -> Bool {
        lastPipelineId == Self.maxPipelines
    }

    func takePipelineId() -> UInt64 {
        lastPipelineId += 1
        return lastPipelineId
    }

    func bindGroupLayoutIdsExhausted() -> Bool {
        lastBindGroupLayoutId == UInt32.max
    }

    func takeBindGroupLayoutId() -> UInt32 {
        lastBindGroupLayoutId += 1
        return lastBindGroupLayoutId
    }

    func bindGroupIdsExhausted() -> Bool {
        lastBindGroupId == UInt32.max
    }

    func takeBindGroupId() -> UInt32 {
        lastBindGroupId += 1
        return lastBindGroupId
    }

    // MARK: Bind group layout compatibility cache

    private static func layoutPairKey(_ layoutA: UInt32, _ layoutB: UInt32) -> UInt64 {
        UInt64(layoutA) | (UInt64(layoutB) << 32)
    }

    func isCachedCompatible(_ layoutA: UInt32, _ layoutB: UInt32) -> Bool {
        layoutA != 0 && layoutB != 0 && bindGroupCompatibilityCache.contains(Self.layoutPairKey(layoutA, layoutB))
    }

    func setCachedCompatible(_ layoutA: UInt32, _ layoutB: UInt32) {
        bindGroupCompatibilityCache.add(Self.layoutPairKey(layoutA, layoutB))
    }

    func removeCachedBindGroupLayout(_ layout: UInt32) {
        if layout == 0 {
            return
        }
        var keysToRemove: [UInt64] = []
        bindGroupCompatibilityCache.forEachKeyInWTFOrder { key in
            if UInt32(truncatingIfNeeded: key) == layout || UInt32(truncatingIfNeeded: key >> 32) == layout {
                keysToRemove.append(key)
            }
        }
        for key in keysToRemove {
            bindGroupCompatibilityCache.remove(key)
        }
    }

    // MARK: Encoder support

    private func destroyAllTextures() {
        let liveTextures = textures.values
        textures.removeAll()
        for texture in liveTextures where !texture.isDestroyed() {
            texture.destroyAndReleaseHolders()
        }
    }

    // MARK: The Instance's scheduler

    // Keeps the device alive in its Instance until the command buffer is gone.
    func retainUntilCompleted(_ commandBuffer: (any MTLCommandBuffer)?) {
        instanceImpl?.retainDevice(self, commandBuffer)
    }

    // What the Metal handlers schedule their API-thread work through.
    func schedulerHandle() -> InstanceSchedulerHandle? {
        instanceSchedulerHandle
    }

    /// Alive whenever the Instance is.
    func instanceScheduler() -> InstanceScheduler? {
        instanceSchedulerHandle?.liveScheduler()
    }

    // MARK: Default queue, adapter, XR sub-image, device observer (the helper pipelines are in DeviceHelpers.swift)

    // The web process identity of the device's Instance, or an empty right when it has none or is gone.
    func webProcessIdentity() -> WTF.MachSendRight {
        adapterImpl.webProcessIdentity()
    }

    // The macOS device-removal observer: any notification about the device loses it.
    fileprivate func observeDeviceRemoval() {
        #if WTF_PLATFORM_MAC
        guard let metalDevice else {
            return
        }
        let lose = instanceSchedulerHandle.map { scheduler in
            APIThreadWork<Void>(on: scheduler) { [link] _ in
                guard let self = link.impl, self.metalDevice != nil else {
                    return
                }
                self.loseTheDevice(.Unknown)
            }
        }
        backingDeviceObserver = addDeviceObserver(metalDevice) {
            lose?.schedule(())
        }
        #endif
    }
}

// The debug encoder timestamps of a completed command buffer: `resolvedBuffers` hold MTLCounterResultTimestamps, in pairs
// that bracket an encoder.
private func logEncoderTimestamps(_ resolvedBuffers: NSMutableArray) {
    // What printf's %f prints.
    let printfFixedFormat = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")).precision(.fractionLength(6))
        .grouping(.never)
    let stride = MemoryLayout<MTLCounterResultTimestamp>.size
    for case let buffer as any MTLBuffer in resolvedBuffers {
        buffer.withCPUVisibleContents { contents in
            let timestampCount = contents.byteCount / stride
            logAlways("Timestamps for buffer \(buffer.label ?? "(null)")")
            var index = 0
            while index + 1 < timestampCount {
                let start = contents.bytes.load(fromByteOffset: index * stride, as: UInt64.self)
                let end = contents.bytes.load(fromByteOffset: (index + 1) * stride, as: UInt64.self)
                let encoderTime = Double(Float(end &- start) / 100_000)
                logAlways("\tencoder time \(encoderTime.formatted(printfFixedFormat))")
                index += 2
            }
        }
    }
}

#if WTF_PLATFORM_MAC
// The macOS device observer: deviceWasNotified runs on an observer thread for each notification about the device. Returns
// the observer's token, which removeDeviceObserver() takes.
#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Device removal notifications have no replacement")
#endif
private func addDeviceObserver(_ device: any MTLDevice, _ deviceWasNotified: @escaping @Sendable () -> Void) -> (any NSObjectProtocol)? {
    let (devices, observer) = MTLCopyAllDevicesWithObserver { notifiedDevice, _ in
        if notifiedDevice.isEqual(device) {
            deviceWasNotified()
        }
    }
    assert(devices.contains { $0.isEqual(device) })
    return observer
}

#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Device removal notifications have no replacement")
#endif
private func removeDeviceObserver(_ deviceObserver: any NSObjectProtocol) {
    MTLRemoveDeviceObserver(deviceObserver)
}
#endif

// An error that an error scope caught, or an uncaptured one.
typealias CaughtError = (type: WebGPU.ErrorType, message: Swift.String)

// https://gpuweb.github.io/gpuweb/#gpuerror
@_spi(WebKitGPU)
public struct GPUError {
    public let type: WebGPU.ErrorType
    public let message: Swift.String
}

// A device that isn't kept alive.
@_spi(WebKitGPU)
public final class DeviceWeakReference {
    private let link: ImplLink<DeviceImpl>

    init(_ impl: DeviceImpl) {
        link = impl.link
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpudevice-destroy, if the device is still alive.
    public func destroy() {
        link.impl?.destroy()
    }

    // A device that's gone is lost.
    public var isLost: Bool {
        link.impl?.isLost() ?? true
    }
}

@_spi(WebKitGPU)
public typealias DeviceReference = DeviceImpl

// The operations of a device for Swift callers that create nothing.
@_spi(WebKitGPU)
extension DeviceImpl {

    // https://immersive-web.github.io/WebXR-WebGPU-Binding/#gpuxrbinding
    public func createXRBinding() -> XRBindingReference {
        XRBindingReference(self)
    }

    // The device, without keeping it alive: work in flight can keep it alive after Swift lets go of it.
    public var weakReference: DeviceWeakReference {
        DeviceWeakReference(self)
    }

    public var features: [WebGPU.FeatureName] {
        featureList
    }

    public var limits: WebGPU.Limits {
        deviceLimits()
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpudevice-poperrorscope: whether the scope was popped, and its error.
    public func popErrorScope(_ completion: @escaping (Bool, GPUError?) -> Void) {
        popErrorScopeCaughtError { success, error in
            completion(success, error.map { GPUError(type: $0.type, message: $0.message) })
        }
    }

    // Calls the callback, in the call that generates it, with each error that no error scope catches, until the device is
    // lost or the callback is replaced. Errors generated before are not reported. nil stops the reporting.
    public func setUncapturedErrorCallback(_ callback: ((GPUError) -> Void)?) {
        guard let callback else {
            setUncapturedErrorCallback(nil as ((CaughtError) -> Void)?)
            return
        }
        setUncapturedErrorCallback { (error: CaughtError) in
            callback(GPUError(type: error.type, message: error.message))
        }
    }

    // `completion` gets the reason, and whether the device is lost: it isn't when another callback replaces this one. The
    // device holds the callback, so the callback holds the device weakly, and a device that's gone is lost.
    public func resolveDeviceLostPromise(_ completion: @escaping (WebGPU.DeviceLostReason, Bool) -> Void) {
        let device = weakReference
        setDeviceLostCallback { reason in
            completion(reason, device.isLost)
        }
    }

    // Completes the callback that resolveDeviceLostPromise() holds, and stops the uncaptured error reporting.
    public func completeHeldCallbacks() {
        setDeviceLostCallback(nil)
        setUncapturedErrorCallback(nil as ((CaughtError) -> Void)?)
    }

    // https://gpuweb.github.io/gpuweb/#abstract-opdef-generate-a-validation-error
    public func generateAValidationError(message: Swift.String) {
        generateAValidationError(message)
    }

    // The objects that creating an invalid one makes, which generates no error.
    public func createInvalidBindGroup() -> BindGroupReference {
        makeInvalidBindGroupImpl(self)
    }

    public func createInvalidBindGroupLayout() -> BindGroupLayoutReference {
        makeInvalidBindGroupLayoutImpl(self)
    }

    public func createInvalidBuffer() -> BufferReference {
        makeInvalidBufferImpl(self)
    }

    public func createInvalidCommandBuffer() -> CommandBufferReference {
        makeInvalidCommandBufferImpl(self)
    }

    public func createInvalidCommandEncoder() -> CommandEncoderReference {
        makeInvalidCommandEncoderImpl(self)
    }

    public func createInvalidComputePipeline() -> ComputePipelineReference {
        makeInvalidComputePipeline(self)
    }

    public func createInvalidPipelineLayout() -> PipelineLayoutReference {
        makeInvalidPipelineLayoutImpl(self)
    }

    public func createInvalidQuerySet() -> QuerySetReference {
        makeInvalidQuerySetImpl(self)
    }

    // `error` is what finishing the encoder generates.
    public func createInvalidRenderBundleEncoder(error: Swift.String) -> RenderBundleEncoderReference {
        makeInvalidRenderBundleEncoderImpl(self, error as NSString)
    }

    public func createInvalidRenderPipeline() -> RenderPipelineReference {
        makeInvalidRenderPipeline(self)
    }

    public func createInvalidSampler() -> SamplerReference {
        makeInvalidSamplerImpl(self)
    }

    public func createInvalidShaderModule() -> ShaderModuleReference {
        makeInvalidShaderModuleImpl(self)
    }

    public func createInvalidTexture() -> TextureReference {
        makeInvalidTextureImpl(self)
    }

    public func pauseAllErrorReporting(_ pause: Bool) {
        _ = pauseErrorReporting(pause)
    }

    // Device::setLabel: MTLDevices are process-global, so two contexts' labels would fight each other.
    public func setLabel(_ label: Swift.String?) {
    }

    // https://gpuweb.github.io/gpuweb/#dom-gpudevice-queue
    public var queue: QueueReference {
        defaultQueueImpl
    }
}

private let setOwnerWithIdentitySelector = NSSelectorFromString("setOwnerWithIdentity:")

private func makeBuffer(
    _ metalDevice: any MTLDevice,
    _ length: UInt,
    _ storageMode: MTLStorageMode,
    _ cpuCacheMode: MTLCPUCacheMode,
    _ hazardTrackingMode: MTLHazardTrackingMode
) -> (any MTLBuffer)? {
    let options = MTLResourceOptions(
        rawValue: (cpuCacheMode.rawValue << UInt(MTLResourceCPUCacheModeShift))
            | (storageMode.rawValue << UInt(MTLResourceStorageModeShift))
            | (hazardTrackingMode.rawValue << UInt(MTLResourceHazardTrackingModeShift))
    )
    return metalDevice.makeBuffer(length: Int(clamping: max(1, length)), options: options)
}

private func hasUnifiedMemory(_ metalDevice: any MTLDevice) -> Bool {
    #if arch(x86_64)
    false
    #else
    metalDevice.hasUnifiedMemory
    #endif
}

#if WTF_PLATFORM_MAC
#if hasAttribute(diagnose)
@diagnose(DeprecatedDeclaration, as: ignored, reason: "Managed storage is still required on discrete-memory Macs")
#endif
private let managedStorageMode: MTLStorageMode = .managed
#endif

private func makePlaceholderTextures(_ metalDevice: any MTLDevice) -> ((any MTLTexture)?, (any MTLTexture)?) {
    let descriptor = MTLTextureDescriptor()
    descriptor.width = 1
    descriptor.height = 1
    descriptor.mipmapLevelCount = 1
    descriptor.pixelFormat = .bgra8Unorm
    descriptor.textureType = .type2D
    #if WTF_PLATFORM_MAC
    descriptor.storageMode = hasUnifiedMemory(metalDevice) ? .shared : managedStorageMode
    #else
    descriptor.storageMode = .shared
    #endif
    descriptor.usage = [.shaderRead, .renderTarget]
    let texture = metalDevice.makeTexture(descriptor: descriptor)
    descriptor.pixelFormat = .depth32Float_stencil8
    descriptor.storageMode = .private
    return (texture, metalDevice.makeTexture(descriptor: descriptor))
}

private func computeMaxCountForDevice(_ metalDevice: any MTLDevice) -> UInt32 {
    #if HAVE_METAL_FAMILY_9
    if metalDevice.supportsFamily(.apple9) {
        return 3 << 30
    }
    #endif
    if metalDevice.supportsFamily(mac2Family) {
        return 3 << 30
    }
    return 2 << 30
}

private func computeAppleGPUFamily(_ metalDevice: any MTLDevice) -> UInt32 {
    #if HAVE_METAL_FAMILY_9
    if metalDevice.supportsFamily(.apple9) {
        return 9
    }
    #endif
    #if HAVE_METAL_FAMILY_8
    if metalDevice.supportsFamily(.apple8) {
        return 8
    }
    #endif
    if metalDevice.supportsFamily(.apple7) {
        return 7
    }
    if metalDevice.supportsFamily(.apple6) {
        return 6
    }
    if metalDevice.supportsFamily(.apple5) {
        return 5
    }
    if metalDevice.supportsFamily(.apple4) {
        return 4
    }
    return 0xFF
}

// https://gpuweb.github.io/gpuweb/#dom-gpuadapter-requestdevice, once the adapter has accepted the request: an invalid
// device when Metal gives it no queue.
func makeDevice(
    _ metalDevice: (any MTLDevice)?,
    _ label: Swift.String?,
    _ capabilities: GPUCapabilities,
    _ adapterImpl: AdapterImpl
) -> DeviceImpl {
    guard let commandQueue = makeDefaultCommandQueue(metalDevice, label) else {
        return makeInvalidDevice(adapterImpl)
    }
    let device = DeviceImpl(
        metalDevice: metalDevice,
        capabilities: capabilities,
        adapterImpl: adapterImpl,
        defaultQueue: commandQueue
    )
    device.observeDeviceRemoval()
    registerForFrameCapture(metalDevice)
    return device
}

private func makeInvalidDevice(_ adapterImpl: AdapterImpl) -> DeviceImpl {
    let device = DeviceImpl(
        metalDevice: nil,
        capabilities: .none,
        adapterImpl: adapterImpl,
        defaultQueue: nil
    )
    if !adapterImpl.isValid() {
        device.makeInvalid()
    }
    return device
}
