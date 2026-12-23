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
import ObjectiveC
import WebGPU_Private.WebGPUCAPIBoundary
import WebGPU_Private.WebGPUCpp
import wtf

@c
@implementation
public func wgpuDeviceCreateBuffer(_ device: WGPUDevice, _ descriptor: WGPUBufferDescriptor) -> WGPUBuffer? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:79
        guard let apiDescriptor = unsafe fromAPI(descriptor) else {
            protectedDevice.generateAValidationError(consuming: WTF.String("GPUBufferDescriptor.usage has unknown bits"))
            return protectedDevice.createInvalidBuffer().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return protectedDevice.createBuffer(apiDescriptor).get().map { WebGPU.CAPI.toAPI($0) }
    }
}

@c
@implementation
public func wgpuDeviceCreateBindGroup(_ device: WGPUDevice, _ descriptor: WGPUBindGroupDescriptor) -> WGPUBindGroup? {
    autoreleasepool {
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:52
        let result = unsafe withAPI(descriptor) { WebGPU.CAPI.createBindGroup(device, $0).get().map { WebGPU.CAPI.toAPI($0) } }
        guard let created = result else {
            let protectedDevice = WebGPU.CAPI.fromAPI(device)
            protectedDevice.generateAValidationError(
                consuming: WTF.String("GPUBindGroupDescriptor has no layout or an entry without exactly one resource")
            )
            return protectedDevice.createInvalidBindGroup().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreateBindGroupLayout(_ device: WGPUDevice, _ descriptor: WGPUBindGroupLayoutDescriptor) -> WGPUBindGroupLayout? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:66
        guard let created = unsafe withAPI(descriptor, { protectedDevice.createBindGroupLayout($0).get().map { WebGPU.CAPI.toAPI($0) } })
        else {
            protectedDevice.generateAValidationError(
                consuming: WTF.String("GPUBindGroupLayoutDescriptor has an invalid enum value or visibility bit")
            )
            return protectedDevice.createInvalidBindGroupLayout().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreateComputePipeline(_ device: WGPUDevice, _ descriptor: WGPUComputePipelineDescriptor) -> WGPUComputePipeline? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:100
        guard let created = unsafe withAPI(descriptor, { protectedDevice.createComputePipeline($0).get().map { WebGPU.CAPI.toAPI($0) } })
        else {
            protectedDevice.generateAValidationError(consuming: WTF.String("GPUComputePipelineDescriptor has no shader module"))
            return protectedDevice.createInvalidComputePipeline().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreatePipelineLayout(_ device: WGPUDevice, _ descriptor: WGPUPipelineLayoutDescriptor) -> WGPUPipelineLayout? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:160
        guard let created = unsafe withAPI(descriptor, { protectedDevice.createPipelineLayout($0).get().map { WebGPU.CAPI.toAPI($0) } })
        else {
            protectedDevice.generateAValidationError(consuming: WTF.String("GPUPipelineLayoutDescriptor has a null bind group layout"))
            return protectedDevice.createInvalidPipelineLayout().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreateQuerySet(_ device: WGPUDevice, _ descriptor: WGPUQuerySetDescriptor) -> WGPUQuerySet? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:173
        guard let apiDescriptor = unsafe fromAPI(descriptor) else {
            // An unknown query type makes an invalid query set without a validation error.
            return protectedDevice.createInvalidQuerySet().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return protectedDevice.createQuerySet(apiDescriptor).get().map { WebGPU.CAPI.toAPI($0) }
    }
}

@c
@implementation
public func wgpuDeviceCreateRenderBundleEncoder(
    _ device: WGPUDevice,
    _ descriptor: WGPURenderBundleEncoderDescriptor
) -> WGPURenderBundleEncoder? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:186
        let result = unsafe withAPI(descriptor) { protectedDevice.createRenderBundleEncoder($0).get().map { WebGPU.CAPI.toAPI($0) } }
        guard let created = result else {
            let error = "GPURenderBundleEncoderDescriptor has an invalid texture format"
            protectedDevice.generateAValidationError(consuming: WTF.String(error))
            return protectedDevice.createInvalidRenderBundleEncoder(consuming: WTF.String(error)).get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreateRenderPipeline(_ device: WGPUDevice, _ descriptor: WGPURenderPipelineDescriptor) -> WGPURenderPipeline? {
    autoreleasepool {
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:201
        let result = unsafe withAPI(descriptor) {
            // Safety: the device is the entry's handle, which its caller holds for the call. C++: CAPIDevice.mm:201
            unsafe WebGPU.CAPI.createRenderPipeline(device, $0).get().map { WebGPU.CAPI.toAPI($0) }
        }
        guard let created = result else {
            let protectedDevice = WebGPU.CAPI.fromAPI(device)
            protectedDevice.generateAValidationError(
                consuming: WTF.String("GPURenderPipelineDescriptor has no shader module or an invalid enum value or color write mask bit")
            )
            return protectedDevice.createInvalidRenderPipeline().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuDeviceCreateShaderModule(_ device: WGPUDevice, _ descriptor: WGPUShaderModuleDescriptor) -> WGPUShaderModule? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:253
        guard let apiDescriptor = unsafe fromAPI(descriptor) else {
            protectedDevice.generateAValidationError(
                consuming: WTF.String("GPUShaderModuleDescriptor has no WGSL code or a null pipeline layout hint")
            )
            return protectedDevice.createInvalidShaderModule().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return protectedDevice.createShaderModule(apiDescriptor).get().map { WebGPU.CAPI.toAPI($0) }
    }
}

@c
@implementation
public func wgpuDeviceCreateTexture(_ device: WGPUDevice, _ descriptor: WGPUTextureDescriptor) -> WGPUTexture? {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPIDevice.mm:267
        guard let created = unsafe withAPI(descriptor, { protectedDevice.createTexture($0).get().map { WebGPU.CAPI.toAPI($0) } }) else {
            protectedDevice.generateAValidationError(consuming: WTF.String("GPUTextureDescriptor has an invalid enum value or usage bit"))
            return protectedDevice.createInvalidTexture().get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

/// The future and the callback stay in C++, which converts nothing.
@c
@implementation
public func wgpuDeviceCreateComputePipelineAsync(
    _ device: WGPUDevice,
    _ descriptor: WGPUComputePipelineDescriptor,
    _ callbackInfo: WGPUCreateComputePipelineAsyncCallbackInfo
) -> WGPUFuture {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the callback and its user data are the caller's, as the C API requires. C++: CAPIDevice.mm:146
        guard let future = unsafe withAPI(descriptor, { unsafe WebGPU.CAPI.createComputePipelineAsync(protectedDevice, $0, callbackInfo) })
        else {
            // Safety: see above. C++: CAPIDevice.mm:138
            return unsafe WebGPU.CAPI.reportInvalidComputePipelineAsync(protectedDevice, callbackInfo)
        }
        return future
    }
}

/// The future and the callback stay in C++, which converts nothing.
@c
@implementation
public func wgpuDeviceCreateRenderPipelineAsync(
    _ device: WGPUDevice,
    _ descriptor: WGPURenderPipelineDescriptor,
    _ callbackInfo: WGPUCreateRenderPipelineAsyncCallbackInfo
) -> WGPUFuture {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        // Safety: the callback and its user data are the caller's, as the C API requires. C++: CAPIDevice.mm:224
        guard let future = unsafe withAPI(descriptor, { unsafe WebGPU.CAPI.createRenderPipelineAsync(protectedDevice, $0, callbackInfo) })
        else {
            // Safety: see above. C++: CAPIDevice.mm:216
            return unsafe WebGPU.CAPI.reportInvalidRenderPipelineAsync(protectedDevice, callbackInfo)
        }
        return future
    }
}

@c
@implementation
public func wgpuDeviceDestroy(_ device: WGPUDevice) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(device).destroy()
    }
}

/// The caller owns the reference to the adapter, as for every object the C API returns.
@c
@implementation
public func wgpuDeviceGetAdapter(_ device: WGPUDevice) -> WGPUAdapter {
    autoreleasepool {
        WebGPU.CAPI.toAPI(WebGPU.CAPI.fromAPI(device).adapter())
    }
}

/// The caller owns the reference to the queue, as for every object the C API returns.
@c
@implementation
public func wgpuDeviceGetQueue(_ device: WGPUDevice) -> WGPUQueue {
    autoreleasepool {
        WebGPU.CAPI.toAPI(WebGPU.CAPI.fromAPI(device).queue().get())
    }
}

// An unknown feature is false before the device is read, so the device is nullable here (WebGPU_Private.apinotes):
// the entry's thunk would retain a nonnull device before the body runs.
// FIXME: (rdar://191135319) Make the device nonnull when the thunk of an entry does not retain a handle before the body runs.
@c
@implementation
public func wgpuDeviceHasFeature(_ device: WGPUDevice?, _ feature: WGPUFeatureName) -> WGPUBool {
    autoreleasepool {
        guard let apiFeature = fromAPI(feature) else { return 0 }
        guard let device else { preconditionFailure("wgpuDeviceHasFeature: null device") }
        return WebGPU.CAPI.fromAPI(device).features().contains(apiFeature) ? 1 : 0
    }
}

@c
@implementation
public func wgpuDevicePushErrorScope(_ device: WGPUDevice, _ filter: WGPUErrorFilter) {
    autoreleasepool {
        let protectedDevice = WebGPU.CAPI.fromAPI(device)
        guard let apiFilter = fromAPI(filter) else {
            protectedDevice.generateAValidationError(consuming: WTF.String("pushErrorScope: invalid error filter"))
            return
        }
        protectedDevice.pushErrorScope(apiFilter)
    }
}

@c
@implementation
public func wgpuDeviceSetLabel(_ device: WGPUDevice, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIDevice.mm:379
        WebGPU.CAPI.fromAPI(device).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
