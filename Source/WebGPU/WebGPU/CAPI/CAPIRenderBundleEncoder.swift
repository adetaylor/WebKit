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
public func wgpuRenderBundleEncoderDraw(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ vertexCount: UInt32,
    _ instanceCount: UInt32,
    _ firstVertex: UInt32,
    _ firstInstance: UInt32
) {
    // The entry's retain of a handle cannot move into the pool. Moving the handle into a local that the pool's body
    // takes makes the body own it, so its release comes before the pool's pop instead of after it.
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDraw: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderBundleEncoder).draw(vertexCount, instanceCount, firstVertex, firstInstance)
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderDrawIndexed(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ indexCount: UInt32,
    _ instanceCount: UInt32,
    _ firstIndex: UInt32,
    _ baseVertex: Int32,
    _ firstInstance: UInt32
) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDrawIndexed: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderBundleEncoder).drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance)
    }
}

/// A null indirect buffer stops the process. It is nullable in WebGPU_Private.apinotes so that the entry checks it.
@c
@implementation
public func wgpuRenderBundleEncoderDrawIndexedIndirect(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ indirectBuffer: WGPUBuffer?,
    _ indirectOffset: UInt64
) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    var bufferSlot: WGPUBuffer? = indirectBuffer
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDrawIndexedIndirect: the handle was taken twice")
        }
        guard let indirectBuffer = bufferSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDrawIndexedIndirect: null indirect buffer")
        }
        WebGPU.CAPI.fromAPI(renderBundleEncoder).drawIndexedIndirect(WebGPU.CAPI.fromAPI(indirectBuffer), indirectOffset)
    }
}

/// A null indirect buffer stops the process. It is nullable in WebGPU_Private.apinotes so that the entry checks it.
@c
@implementation
public func wgpuRenderBundleEncoderDrawIndirect(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ indirectBuffer: WGPUBuffer?,
    _ indirectOffset: UInt64
) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    var bufferSlot: WGPUBuffer? = indirectBuffer
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDrawIndirect: the handle was taken twice")
        }
        guard let indirectBuffer = bufferSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderDrawIndirect: null indirect buffer")
        }
        WebGPU.CAPI.fromAPI(renderBundleEncoder).drawIndirect(WebGPU.CAPI.fromAPI(indirectBuffer), indirectOffset)
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderInsertDebugMarker(_ renderBundleEncoder: WGPURenderBundleEncoder, _ markerLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderBundleEncoder.mm:83
        WebGPU.CAPI.fromAPI(renderBundleEncoder).insertDebugMarker(unsafe WebGPU.CAPI.stringFromAPI(markerLabel))
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderPopDebugGroup(_ renderBundleEncoder: WGPURenderBundleEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(renderBundleEncoder).popDebugGroup()
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderPushDebugGroup(_ renderBundleEncoder: WGPURenderBundleEncoder, _ groupLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderBundleEncoder.mm:97
        WebGPU.CAPI.fromAPI(renderBundleEncoder).pushDebugGroup(unsafe WebGPU.CAPI.stringFromAPI(groupLabel))
    }
}

// The whole size, UINT64_MAX, is std::nullopt: the rest of the buffer after the offset. An invalid format makes the
// encoder invalid before the buffer is read, so the buffer is nullable here (WebGPU_Private.apinotes): the entry's
// thunk would retain a nonnull buffer before the body runs.
// FIXME: (rdar://191135319) Make the buffer nonnull when the thunk of an entry does not retain a handle before the body runs.
@c
@implementation
public func wgpuRenderBundleEncoderSetIndexBuffer(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ buffer: WGPUBuffer?,
    _ format: WGPUIndexFormat,
    _ offset: UInt64,
    _ size: UInt64
) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    var bufferSlot: WGPUBuffer? = buffer
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderSetIndexBuffer: the handle was taken twice")
        }
        let protectedRenderBundleEncoder = WebGPU.CAPI.fromAPI(renderBundleEncoder)
        guard let apiFormat = fromAPI(format) else {
            protectedRenderBundleEncoder.makeInvalid(consuming: WTF.String("setIndexBuffer: invalid index format"))
            return
        }
        guard let buffer = bufferSlot.take() else { preconditionFailure("wgpuRenderBundleEncoderSetIndexBuffer: null buffer") }
        let apiSize = size == UInt64.max ? WebGPU.CAPI.OptionalUInt64() : WebGPU.CAPI.OptionalUInt64(size)
        protectedRenderBundleEncoder.setIndexBuffer(WebGPU.CAPI.fromAPI(buffer), apiFormat, offset, apiSize)
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderSetPipeline(_ renderBundleEncoder: WGPURenderBundleEncoder, _ pipeline: WGPURenderPipeline) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    var pipelineSlot: WGPURenderPipeline? = pipeline
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take(), let pipeline = pipelineSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderSetPipeline: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderBundleEncoder).setPipeline(WebGPU.CAPI.fromAPI(pipeline))
    }
}

/// A null buffer unsets the slot. The whole size, UINT64_MAX, is std::nullopt: the rest of the buffer after the offset.
@c
@implementation
public func wgpuRenderBundleEncoderSetVertexBuffer(
    _ renderBundleEncoder: WGPURenderBundleEncoder,
    _ slot: UInt32,
    _ buffer: WGPUBuffer?,
    _ offset: UInt64,
    _ size: UInt64
) {
    var encoderSlot: WGPURenderBundleEncoder? = renderBundleEncoder
    var bufferSlot: WGPUBuffer? = buffer
    autoreleasepool {
        guard let renderBundleEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderBundleEncoderSetVertexBuffer: the handle was taken twice")
        }
        let buffer = bufferSlot.take()
        let apiSize = size == UInt64.max ? WebGPU.CAPI.OptionalUInt64() : WebGPU.CAPI.OptionalUInt64(size)
        WebGPU.CAPI.fromAPI(renderBundleEncoder).setVertexBuffer(slot, buffer.map { WebGPU.CAPI.fromAPI($0) }, offset, apiSize)
    }
}

@c
@implementation
public func wgpuRenderBundleEncoderSetLabel(_ renderBundleEncoder: WGPURenderBundleEncoder, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderBundleEncoder.mm:136
        WebGPU.CAPI.fromAPI(renderBundleEncoder).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
