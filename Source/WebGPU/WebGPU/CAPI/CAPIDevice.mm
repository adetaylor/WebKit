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

#import "config.h"

#import "CAPIConversions.h"
#import "CAPIDescriptorBuilders.h"
#import "CAPIFutures.h"
#import "WebGPUCppConversions.h"

static constexpr auto invalidComputePipelineDescriptorMessage = "GPUComputePipelineDescriptor has no shader module"_s;
static constexpr auto invalidRenderPipelineDescriptorMessage = "GPURenderPipelineDescriptor has no shader module or an invalid enum value or color write mask bit"_s;

NODELETE void wgpuDeviceAddRef(WGPUDevice device)
{
    WebGPU::CAPI::fromAPI(device).ref();
}

void wgpuDeviceRelease(WGPUDevice device)
{
    @autoreleasepool {
        WebGPU::CAPI::fromAPI(device).deref();
    }
}

WGPUCommandEncoder wgpuDeviceCreateCommandEncoder(WGPUDevice device, const WGPUCommandEncoderDescriptor* descriptor)
{
    @autoreleasepool {
        return WebGPU::CAPI::releaseToAPI(protect(WebGPU::CAPI::fromAPI(device))->createCommandEncoder({ .label = descriptor ? WebGPU::CAPI::fromAPI(descriptor->label) : String() }));
    }
}

// The C API reports a failed asynchronous pipeline creation with a status and no pipeline.
template<typename T>
static auto createPipelineAsyncCompletion(Function<void(WGPUCreatePipelineAsyncStatus, T*, String&&)>&& callback)
{
    return [callback = WTF::move(callback)](auto&& pipeline) mutable {
        if (!pipeline)
            return callback(WGPUCreatePipelineAsyncStatus_ValidationError, nullptr, WTF::move(pipeline.error().message));
        callback(WGPUCreatePipelineAsyncStatus_Success, WebGPU::CAPI::releaseToAPI(WTF::move(*pipeline)), { });
    };
}

// Reports a descriptor that did not convert, for the asynchronous pipeline creations.
static void reportInvalidPipelineDescriptor(WebGPU::Device& device, ASCIILiteral message, auto&& callback)
{
    if (RefPtr instance = device.instance()) {
        WebGPU::CAPI::EventManager::ensure(*instance)->scheduleWork([callback = WTF::move(callback), message] mutable {
            callback(WGPUCreatePipelineAsyncStatus_ValidationError, nullptr, message);
        });
        return;
    }
    callback(WGPUCreatePipelineAsyncStatus_ValidationError, nullptr, message);
}

// The callback of the C API, which completes the future.
template<typename Pipeline, typename CallbackInfo>
static Function<void(WGPUCreatePipelineAsyncStatus, Pipeline, String&&)> pipelineCallback(CallbackInfo callbackInfo, WebGPU::CAPI::Future future)
{
    return [callbackInfo, future](WGPUCreatePipelineAsyncStatus status, Pipeline pipeline, String&& message) {
        auto utf8 = makeUTF8CString(message);
        callbackInfo.callback(status, pipeline, WebGPU::CAPI::toAPI(utf8), callbackInfo.userdata1, callbackInfo.userdata2);
        future.complete();
    };
}

// The asynchronous pipeline creations keep the future and the callback here: in Swift, the completion handler's
// std::expected result is read through `.pointee` of an UnsafePointer, and a closure for a Function goes through
// withMemoryRebind. The Swift entries convert the descriptor and call these.
// FIXME: Move these to Swift when a std::expected can be read from Swift without an unsafe pointer.
namespace WebGPU::CAPI {

WGPUFuture createComputePipelineAsync(WebGPU::Device& device, const WebGPU::ComputePipelineDescriptor& descriptor, WGPUCreateComputePipelineAsyncCallbackInfo callbackInfo)
{
    Future future { device.instance() };
    device.createComputePipelineAsync(descriptor, createPipelineAsyncCompletion(pipelineCallback<WGPUComputePipeline>(callbackInfo, future)));
    return future.future();
}

WGPUFuture reportInvalidComputePipelineAsync(WebGPU::Device& device, WGPUCreateComputePipelineAsyncCallbackInfo callbackInfo)
{
    Future future { device.instance() };
    reportInvalidPipelineDescriptor(device, invalidComputePipelineDescriptorMessage, pipelineCallback<WGPUComputePipeline>(callbackInfo, future));
    return future.future();
}

WGPUFuture createRenderPipelineAsync(WebGPU::Device& device, const WebGPU::RenderPipelineDescriptor& descriptor, WGPUCreateRenderPipelineAsyncCallbackInfo callbackInfo)
{
    Future future { device.instance() };
    device.createRenderPipelineAsync(descriptor, createPipelineAsyncCompletion(pipelineCallback<WGPURenderPipeline>(callbackInfo, future)));
    return future.future();
}

WGPUFuture reportInvalidRenderPipelineAsync(WebGPU::Device& device, WGPUCreateRenderPipelineAsyncCallbackInfo callbackInfo)
{
    Future future { device.instance() };
    reportInvalidPipelineDescriptor(device, invalidRenderPipelineDescriptorMessage, pipelineCallback<WGPURenderPipeline>(callbackInfo, future));
    return future.future();
}

} // namespace WebGPU::CAPI

WGPUSampler wgpuDeviceCreateSampler(WGPUDevice device, const WGPUSamplerDescriptor* descriptor)
{
    @autoreleasepool {
        Ref protectedDevice = WebGPU::CAPI::fromAPI(device);
        // A null descriptor is the default one.
        WGPUSamplerDescriptor defaultDescriptor = WGPU_SAMPLER_DESCRIPTOR_INIT;
        auto apiDescriptor = WebGPU::CAPI::fromAPI(descriptor ? *descriptor : defaultDescriptor);
        if (!apiDescriptor) {
            protectedDevice->generateAValidationError("GPUSamplerDescriptor has an invalid enum value"_s);
            return WebGPU::CAPI::releaseToAPI(protectedDevice->createInvalidSampler());
        }
        return WebGPU::CAPI::releaseToAPI(protectedDevice->createSampler(*apiDescriptor));
    }
}

// The chained structs of limits are not filled in.
WGPUStatus wgpuDeviceGetLimits(WGPUDevice device, WGPULimits* limits)
{
    @autoreleasepool {
        auto* nextInChain = limits->nextInChain;
        *limits = WebGPU::CAPI::toAPI(protect(WebGPU::CAPI::fromAPI(device))->limits());
        limits->nextInChain = nextInChain;
        return WGPUStatus_Success;
    }
}

// The future completes when the device is lost, and stays completed while the device lives. Every
// call with the device returns the same future. The future takes the device-lost callback of the
// device of the C++ API (WebGPU::Device::resolveDeviceLostPromise()): a client that gets the future
// must not set that callback on the device, as setting another callback completes the future as if
// the device were lost.
WGPUFuture wgpuDeviceGetLostFuture(WGPUDevice device)
{
    @autoreleasepool {
        Ref protectedDevice = WebGPU::CAPI::fromAPI(device);
        RefPtr instance = protectedDevice->instance();
        if (!instance)
            return WGPU_FUTURE_INIT;
        return { WebGPU::CAPI::EventManager::ensure(*instance)->deviceLostFuture(protectedDevice) };
    }
}

// The features for which wgpuDeviceHasFeature() is true, freed with
// wgpuSupportedFeaturesFreeMembers().
void wgpuDeviceGetFeatures(WGPUDevice device, WGPUSupportedFeatures* features)
{
    @autoreleasepool {
        *features = WebGPU::CAPI::toAPIAllocated(protect(WebGPU::CAPI::fromAPI(device))->features());
    }
}

// A scope that could not be popped is WGPUPopErrorScopeStatus_Error.
WGPUFuture wgpuDevicePopErrorScope(WGPUDevice device, WGPUPopErrorScopeCallbackInfo callbackInfo)
{
    @autoreleasepool {
        Ref protectedDevice = WebGPU::CAPI::fromAPI(device);
        WebGPU::CAPI::Future future { protectedDevice->instance() };
        protectedDevice->popErrorScope([callbackInfo, future](bool succeeded, std::optional<WebGPU::Error>&& error) {
            if (error) {
                auto message = makeUTF8CString(error->message);
                callbackInfo.callback(WGPUPopErrorScopeStatus_Success, WebGPU::CAPI::toAPI(error), WebGPU::CAPI::toAPI(message), callbackInfo.userdata1, callbackInfo.userdata2);
            } else if (succeeded)
                callbackInfo.callback(WGPUPopErrorScopeStatus_Success, WGPUErrorType_NoError, WebGPU::CAPI::toAPI(""_s), callbackInfo.userdata1, callbackInfo.userdata2);
            else
                callbackInfo.callback(WGPUPopErrorScopeStatus_Error, WGPUErrorType_NoError, WebGPU::CAPI::toAPI("popErrorScope() failed validation."_s), callbackInfo.userdata1, callbackInfo.userdata2);
            future.complete();
        });
        return future.future();
    }
}
