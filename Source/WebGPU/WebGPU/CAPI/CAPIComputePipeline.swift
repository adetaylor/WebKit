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

/// The caller owns the reference to the layout, as for every object the C API returns.
@c
@implementation
public func wgpuComputePipelineGetBindGroupLayout(_ computePipeline: WGPUComputePipeline, _ groupIndex: UInt32) -> WGPUBindGroupLayout {
    autoreleasepool {
        WebGPU.CAPI.toAPI(WebGPU.CAPI.fromAPI(computePipeline).getBindGroupLayout(groupIndex).get())
    }
}

@c
@implementation
public func wgpuComputePipelineSetLabel(_ computePipeline: WGPUComputePipeline, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIComputePipeline.mm:53
        WebGPU.CAPI.fromAPI(computePipeline).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
