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
public func wgpuCommandEncoderBeginRenderPass(_ commandEncoder: WGPUCommandEncoder, _ descriptor: WGPURenderPassDescriptor) -> WGPURenderPassEncoder? {
    autoreleasepool {
        let protectedCommandEncoder = WebGPU.CAPI.fromAPI(commandEncoder)
        // Safety: the descriptor is the caller's, valid for the call. C++: CAPICommandEncoder.mm:61
        let result = unsafe withAPI(descriptor) { unsafe protectedCommandEncoder.beginRenderPass($0).get().map { WebGPU.CAPI.toAPI($0) } }
        guard let created = result else {
            let error = "GPURenderPassDescriptor has an invalid enum value, a depth stencil attachment without a view or timestamp writes without a query set"
            return protectedCommandEncoder.beginInvalidRenderPass(consuming: WTF.String(error)).get().map { WebGPU.CAPI.toAPI($0) }
        }
        return created
    }
}

@c
@implementation
public func wgpuCommandEncoderCopyBufferToBuffer(
    _ commandEncoder: WGPUCommandEncoder,
    _ source: WGPUBuffer,
    _ sourceOffset: UInt64,
    _ destination: WGPUBuffer,
    _ destinationOffset: UInt64,
    _ size: UInt64
) {
    // The entry's retain of a handle cannot move into the pool. Moving the handle into a local that the pool's body
    // takes makes the body own it, so its release comes before the pool's pop instead of after it.
    var encoderSlot: WGPUCommandEncoder? = commandEncoder
    var sourceSlot: WGPUBuffer? = source
    var destinationSlot: WGPUBuffer? = destination
    autoreleasepool {
        guard let commandEncoder = encoderSlot.take(), let source = sourceSlot.take(), let destination = destinationSlot.take() else {
            preconditionFailure("wgpuCommandEncoderCopyBufferToBuffer: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(commandEncoder).copyBufferToBuffer(
            WebGPU.CAPI.fromAPI(source),
            sourceOffset,
            WebGPU.CAPI.fromAPI(destination),
            destinationOffset,
            size
        )
    }
}

/// The whole size, UINT64_MAX, is std::nullopt: the rest of the buffer after the offset.
@c
@implementation
public func wgpuCommandEncoderClearBuffer(_ commandEncoder: WGPUCommandEncoder, _ buffer: WGPUBuffer, _ offset: UInt64, _ size: UInt64) {
    var encoderSlot: WGPUCommandEncoder? = commandEncoder
    var bufferSlot: WGPUBuffer? = buffer
    autoreleasepool {
        guard let commandEncoder = encoderSlot.take(), let buffer = bufferSlot.take() else {
            preconditionFailure("wgpuCommandEncoderClearBuffer: a handle was taken twice")
        }
        let apiSize = size == UInt64.max ? WebGPU.CAPI.OptionalUInt64() : WebGPU.CAPI.OptionalUInt64(size)
        WebGPU.CAPI.fromAPI(commandEncoder).clearBuffer(WebGPU.CAPI.fromAPI(buffer), offset, apiSize)
    }
}

@c
@implementation
public func wgpuCommandEncoderInsertDebugMarker(_ commandEncoder: WGPUCommandEncoder, _ markerLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPICommandEncoder.mm:132
        WebGPU.CAPI.fromAPI(commandEncoder).insertDebugMarker(unsafe WebGPU.CAPI.stringFromAPI(markerLabel))
    }
}

@c
@implementation
public func wgpuCommandEncoderPopDebugGroup(_ commandEncoder: WGPUCommandEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(commandEncoder).popDebugGroup()
    }
}

@c
@implementation
public func wgpuCommandEncoderPushDebugGroup(_ commandEncoder: WGPUCommandEncoder, _ groupLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPICommandEncoder.mm:146
        WebGPU.CAPI.fromAPI(commandEncoder).pushDebugGroup(unsafe WebGPU.CAPI.stringFromAPI(groupLabel))
    }
}

@c
@implementation
public func wgpuCommandEncoderResolveQuerySet(
    _ commandEncoder: WGPUCommandEncoder,
    _ querySet: WGPUQuerySet,
    _ firstQuery: UInt32,
    _ queryCount: UInt32,
    _ destination: WGPUBuffer,
    _ destinationOffset: UInt64
) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(commandEncoder).resolveQuerySet(
            WebGPU.CAPI.fromAPI(querySet),
            firstQuery,
            queryCount,
            WebGPU.CAPI.fromAPI(destination),
            destinationOffset
        )
    }
}

@c
@implementation
public func wgpuCommandEncoderWriteTimestamp(_ commandEncoder: WGPUCommandEncoder, _ querySet: WGPUQuerySet, _ queryIndex: UInt32) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(commandEncoder).writeTimestamp(WebGPU.CAPI.fromAPI(querySet), queryIndex)
    }
}

@c
@implementation
public func wgpuCommandEncoderSetLabel(_ commandEncoder: WGPUCommandEncoder, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPICommandEncoder.mm:167
        WebGPU.CAPI.fromAPI(commandEncoder).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
