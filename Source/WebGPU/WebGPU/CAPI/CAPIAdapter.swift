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

/// The caller owns the reference to the instance. Null when the instance is gone. The wgpuInstance
/// functions use the instance as a Metal instance, which it is: only Metal objects reach the C API.
@c
@implementation
public func wgpuAdapterGetInstance(_ adapter: WGPUAdapter) -> WGPUInstance? {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(adapter).instance().get().map { WebGPU.CAPI.toAPI($0) }
    }
}

// An unknown feature is false before the adapter is read, so the adapter is nullable here (WebGPU_Private.apinotes):
// the entry's thunk would retain a nonnull adapter before the body runs.
// FIXME: (rdar://191135319) Make the adapter nonnull when the thunk of an entry does not retain a handle before the body runs.
@c
@implementation
public func wgpuAdapterHasFeature(_ adapter: WGPUAdapter?, _ feature: WGPUFeatureName) -> WGPUBool {
    autoreleasepool {
        guard let apiFeature = fromAPI(feature) else { return 0 }
        guard let adapter else { preconditionFailure("wgpuAdapterHasFeature: null adapter") }
        return WebGPU.CAPI.fromAPI(adapter).features().contains(apiFeature) ? 1 : 0
    }
}
