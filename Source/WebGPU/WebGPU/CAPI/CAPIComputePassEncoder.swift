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
public func wgpuComputePassEncoderDispatchWorkgroups(
    _ computePassEncoder: WGPUComputePassEncoder,
    _ workgroupCountX: UInt32,
    _ workgroupCountY: UInt32,
    _ workgroupCountZ: UInt32
) {
    // The entry's retain of a handle cannot move into the pool. Moving the handle into a local that the pool's body
    // takes makes the body own it, so its release comes before the pool's pop instead of after it.
    var encoderSlot: WGPUComputePassEncoder? = computePassEncoder
    autoreleasepool {
        guard let computePassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuComputePassEncoderDispatchWorkgroups: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(computePassEncoder).dispatch(workgroupCountX, workgroupCountY, workgroupCountZ)
    }
}

@c
@implementation
public func wgpuComputePassEncoderDispatchWorkgroupsIndirect(
    _ computePassEncoder: WGPUComputePassEncoder,
    _ indirectBuffer: WGPUBuffer,
    _ indirectOffset: UInt64
) {
    var encoderSlot: WGPUComputePassEncoder? = computePassEncoder
    var bufferSlot: WGPUBuffer? = indirectBuffer
    autoreleasepool {
        guard let computePassEncoder = encoderSlot.take(), let indirectBuffer = bufferSlot.take() else {
            preconditionFailure("wgpuComputePassEncoderDispatchWorkgroupsIndirect: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(computePassEncoder).dispatchIndirect(WebGPU.CAPI.fromAPI(indirectBuffer), indirectOffset)
    }
}

@c
@implementation
public func wgpuComputePassEncoderEnd(_ computePassEncoder: WGPUComputePassEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(computePassEncoder).end()
    }
}

@c
@implementation
public func wgpuComputePassEncoderInsertDebugMarker(_ computePassEncoder: WGPUComputePassEncoder, _ markerLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIComputePassEncoder.mm:67
        WebGPU.CAPI.fromAPI(computePassEncoder).insertDebugMarker(unsafe WebGPU.CAPI.stringFromAPI(markerLabel))
    }
}

@c
@implementation
public func wgpuComputePassEncoderPopDebugGroup(_ computePassEncoder: WGPUComputePassEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(computePassEncoder).popDebugGroup()
    }
}

@c
@implementation
public func wgpuComputePassEncoderPushDebugGroup(_ computePassEncoder: WGPUComputePassEncoder, _ groupLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIComputePassEncoder.mm:81
        WebGPU.CAPI.fromAPI(computePassEncoder).pushDebugGroup(unsafe WebGPU.CAPI.stringFromAPI(groupLabel))
    }
}

@c
@implementation
public func wgpuComputePassEncoderSetPipeline(_ computePassEncoder: WGPUComputePassEncoder, _ pipeline: WGPUComputePipeline) {
    var encoderSlot: WGPUComputePassEncoder? = computePassEncoder
    var pipelineSlot: WGPUComputePipeline? = pipeline
    autoreleasepool {
        guard let computePassEncoder = encoderSlot.take(), let pipeline = pipelineSlot.take() else {
            preconditionFailure("wgpuComputePassEncoderSetPipeline: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(computePassEncoder).setPipeline(WebGPU.CAPI.fromAPI(pipeline))
    }
}

@c
@implementation
public func wgpuComputePassEncoderSetLabel(_ computePassEncoder: WGPUComputePassEncoder, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIComputePassEncoder.mm:104
        WebGPU.CAPI.fromAPI(computePassEncoder).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
