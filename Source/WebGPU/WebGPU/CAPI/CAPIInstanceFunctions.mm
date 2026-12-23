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
#import "CAPIFutures.h"
#import "WebGPUCppConversions.h"
#import <wtf/Borrow.h>

NODELETE void wgpuInstanceAddRef(WGPUInstance instance)
{
    WebGPU::CAPI::fromAPI(instance).ref();
}

// Releasing the last reference destroys the instance first: destroy() waits for the work in flight
// that holds the instance on other threads, so that the instance is released on this thread.
void wgpuInstanceRelease(WGPUInstance instance)
{
    @autoreleasepool {
        Ref protectedInstance = adoptRef(WebGPU::CAPI::fromAPI(instance));
        if (protectedInstance->hasOneRef())
            protectedInstance->destroy();
    }
}

namespace WebGPU::CAPI {

// Releases the reference that Swift holds of an object for the length of an entry, without the autorelease pool
// that the public wgpu*Release() push. The entry's caller holds a reference too, so this is the last deref only
// after a client error, and then the destructor's autoreleases go to an enclosing pool.
template <typename T>
static void releaseFromSwift(T& object)
{
    object.deref();
}

} // namespace WebGPU::CAPI

// Always inline, for the link-time inliner, as wgpuRenderPassEncoderAddRef() is.
#define WEBGPU_DEFINE_SWIFT_RELEASE(Name) \
    [[clang::always_inline]] void wgpu##Name##ReleaseFromSwift(WGPU##Name handle) \
    { \
        WebGPU::CAPI::releaseFromSwift(WebGPU::CAPI::fromAPI(handle)); \
    }
WEBGPU_FOR_EACH_SWIFT_RELEASED_HANDLE(WEBGPU_DEFINE_SWIFT_RELEASE)
#undef WEBGPU_DEFINE_SWIFT_RELEASE

// There is no Metal instance behind the C API: creating one returns null.
// FIXME: Create the Metal instance here, so that a C API client can create an instance of its own.
WGPUInstance wgpuCreateInstance(const WGPUInstanceDescriptor*)
{
    return nullptr;
}

namespace WebGPU::CAPI {

void processEvents(WebGPU::Instance& instance)
{
    EventManager::ensure(instance)->processEvents();
}

} // namespace WebGPU::CAPI

// The C API reports an adapter that is not available with WGPURequestAdapterStatus_Unavailable
// and no adapter. Null options are the default ones.
WGPUFuture wgpuInstanceRequestAdapter(WGPUInstance instance, const WGPURequestAdapterOptions* options, WGPURequestAdapterCallbackInfo callbackInfo)
{
    @autoreleasepool {
        Ref protectedInstance = WebGPU::CAPI::fromAPI(instance);
        WebGPU::CAPI::Future future { protectedInstance.ptr() };
        auto callback = [callbackInfo, future](WGPURequestAdapterStatus status, WGPUAdapter adapter, ASCIILiteral message) {
            callbackInfo.callback(status, adapter, WebGPU::CAPI::toAPI(message), callbackInfo.userdata1, callbackInfo.userdata2);
            future.complete();
        };
        WGPURequestAdapterOptions defaultOptions = WGPU_REQUEST_ADAPTER_OPTIONS_INIT;
        auto apiOptions = WebGPU::CAPI::fromAPI(options ? *options : defaultOptions);
        if (!apiOptions) {
            callback(WGPURequestAdapterStatus_Error, nullptr, "Unknown power preference"_s);
            return future.future();
        }
        protectedInstance->requestAdapter(*apiOptions, [callback = WTF::move(callback)](RefPtr<WebGPU::Adapter>&& adapter) {
            if (!adapter)
                return callback(WGPURequestAdapterStatus_Unavailable, nullptr, "No adapters present"_s);
            callback(WGPURequestAdapterStatus_Success, WebGPU::CAPI::releaseToAPI(WTF::move(adapter)), ""_s);
        });
        return future.future();
    }
}

// A timeout of UINT64_MAX never passes. WGPUWaitStatus_Error when the completion of a future cannot
// be waited for, for example because the connection to the GPU Process is gone.
WGPUWaitStatus wgpuInstanceWaitAny(WGPUInstance instance, size_t futureCount, WGPUFutureWaitInfo* futures, uint64_t timeoutNS)
{
    @autoreleasepool {
        auto waitInfos = unsafeMakeSpan(futures, futureCount);
        auto futureIDs = WTF::map(waitInfos, [](auto& waitInfo) {
            return waitInfo.future.id;
        });
        auto timeout = timeoutNS == UINT64_MAX ? Seconds::infinity() : Seconds::fromNanoseconds(timeoutNS);
        auto status = WebGPU::CAPI::EventManager::ensure(protect(WebGPU::CAPI::fromAPI(instance)))->waitAny(borrow(futureIDs)->span(), timeout, [&](size_t index) {
            waitInfos[index].completed = true;
        });
        switch (status) {
        case WebGPU::CAPI::EventManager::WaitStatus::Completed:
            return WGPUWaitStatus_Success;
        case WebGPU::CAPI::EventManager::WaitStatus::TimedOut:
            return WGPUWaitStatus_TimedOut;
        case WebGPU::CAPI::EventManager::WaitStatus::Failed:
            return WGPUWaitStatus_Error;
        }
        RELEASE_ASSERT_NOT_REACHED();
    }
}
