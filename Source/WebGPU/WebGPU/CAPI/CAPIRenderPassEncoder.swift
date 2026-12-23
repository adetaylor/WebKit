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
public func wgpuRenderPassEncoderBeginOcclusionQuery(_ renderPassEncoder: WGPURenderPassEncoder, _ queryIndex: UInt32) {
    // The entry's retain of a handle cannot move into the pool. Moving the handle into a local that the pool's body
    // takes makes the body own it, so its release comes before the pool's pop instead of after it.
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderBeginOcclusionQuery: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).beginOcclusionQuery(queryIndex)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderDraw(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ vertexCount: UInt32,
    _ instanceCount: UInt32,
    _ firstVertex: UInt32,
    _ firstInstance: UInt32
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderDraw: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).draw(vertexCount, instanceCount, firstVertex, firstInstance)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderDrawIndexed(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ indexCount: UInt32,
    _ instanceCount: UInt32,
    _ firstIndex: UInt32,
    _ baseVertex: Int32,
    _ firstInstance: UInt32
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderDrawIndexed: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).drawIndexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderDrawIndexedIndirect(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ indirectBuffer: WGPUBuffer,
    _ indirectOffset: UInt64
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    var bufferSlot: WGPUBuffer? = indirectBuffer
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take(), let indirectBuffer = bufferSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderDrawIndexedIndirect: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).drawIndexedIndirect(WebGPU.CAPI.fromAPI(indirectBuffer), indirectOffset)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderDrawIndirect(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ indirectBuffer: WGPUBuffer,
    _ indirectOffset: UInt64
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    var bufferSlot: WGPUBuffer? = indirectBuffer
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take(), let indirectBuffer = bufferSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderDrawIndirect: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).drawIndirect(WebGPU.CAPI.fromAPI(indirectBuffer), indirectOffset)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderEndOcclusionQuery(_ renderPassEncoder: WGPURenderPassEncoder) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderEndOcclusionQuery: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).endOcclusionQuery()
    }
}

@c
@implementation
public func wgpuRenderPassEncoderEnd(_ renderPassEncoder: WGPURenderPassEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(renderPassEncoder).end()
    }
}

@c
@implementation
public func wgpuRenderPassEncoderInsertDebugMarker(_ renderPassEncoder: WGPURenderPassEncoder, _ markerLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderPassEncoder.mm:106
        WebGPU.CAPI.fromAPI(renderPassEncoder).insertDebugMarker(unsafe WebGPU.CAPI.stringFromAPI(markerLabel))
    }
}

@c
@implementation
public func wgpuRenderPassEncoderPopDebugGroup(_ renderPassEncoder: WGPURenderPassEncoder) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(renderPassEncoder).popDebugGroup()
    }
}

@c
@implementation
public func wgpuRenderPassEncoderPushDebugGroup(_ renderPassEncoder: WGPURenderPassEncoder, _ groupLabel: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderPassEncoder.mm:120
        WebGPU.CAPI.fromAPI(renderPassEncoder).pushDebugGroup(unsafe WebGPU.CAPI.stringFromAPI(groupLabel))
    }
}

/// The color is never null, so WebGPU.h declares it a reference (WGPU_CONST_REF) and Swift takes it by value.
@c
@implementation
public func wgpuRenderPassEncoderSetBlendConstant(_ renderPassEncoder: WGPURenderPassEncoder, _ color: WGPUColor) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetBlendConstant: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).setBlendConstant(fromAPI(color))
    }
}

// The whole size, UINT64_MAX, is std::nullopt: the rest of the buffer after the offset. An invalid format makes the
// pass invalid before the buffer is read, so the buffer is nullable here (WebGPU_Private.apinotes). The entry's thunk
// retains the buffer either way.
// FIXME: (rdar://191135319) Make the buffer nonnull when the thunk of an entry does not retain a handle before the body runs.
@c
@implementation
public func wgpuRenderPassEncoderSetIndexBuffer(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ buffer: WGPUBuffer?,
    _ format: WGPUIndexFormat,
    _ offset: UInt64,
    _ size: UInt64
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    var bufferSlot: WGPUBuffer? = buffer
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetIndexBuffer: the handle was taken twice")
        }
        let protectedRenderPassEncoder = WebGPU.CAPI.fromAPI(renderPassEncoder)
        guard let apiFormat = fromAPI(format) else {
            protectedRenderPassEncoder.makeInvalid(consuming: WTF.String("setIndexBuffer: invalid index format"))
            return
        }
        guard let buffer = bufferSlot.take() else { preconditionFailure("wgpuRenderPassEncoderSetIndexBuffer: null buffer") }
        let apiSize = size == UInt64.max ? WebGPU.CAPI.OptionalUInt64() : WebGPU.CAPI.OptionalUInt64(size)
        protectedRenderPassEncoder.setIndexBuffer(WebGPU.CAPI.fromAPI(buffer), apiFormat, offset, apiSize)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderSetPipeline(_ renderPassEncoder: WGPURenderPassEncoder, _ pipeline: WGPURenderPipeline) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    var pipelineSlot: WGPURenderPipeline? = pipeline
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take(), let pipeline = pipelineSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetPipeline: a handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).setPipeline(WebGPU.CAPI.fromAPI(pipeline))
    }
}

@c
@implementation
public func wgpuRenderPassEncoderSetScissorRect(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ x: UInt32,
    _ y: UInt32,
    _ width: UInt32,
    _ height: UInt32
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetScissorRect: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).setScissorRect(x, y, width, height)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderSetStencilReference(_ renderPassEncoder: WGPURenderPassEncoder, _ reference: UInt32) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetStencilReference: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).setStencilReference(reference)
    }
}

/// A null buffer unsets the slot. The whole size, UINT64_MAX, is std::nullopt: the rest of the buffer after the offset.
@c
@implementation
public func wgpuRenderPassEncoderSetVertexBuffer(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ slot: UInt32,
    _ buffer: WGPUBuffer?,
    _ offset: UInt64,
    _ size: UInt64
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    var bufferSlot: WGPUBuffer? = buffer
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetVertexBuffer: the handle was taken twice")
        }
        let buffer = bufferSlot.take()
        let apiSize = size == UInt64.max ? WebGPU.CAPI.OptionalUInt64() : WebGPU.CAPI.OptionalUInt64(size)
        WebGPU.CAPI.fromAPI(renderPassEncoder).setVertexBuffer(slot, buffer.map { WebGPU.CAPI.fromAPI($0) }, offset, apiSize)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderSetViewport(
    _ renderPassEncoder: WGPURenderPassEncoder,
    _ x: Float,
    _ y: Float,
    _ width: Float,
    _ height: Float,
    _ minDepth: Float,
    _ maxDepth: Float
) {
    var encoderSlot: WGPURenderPassEncoder? = renderPassEncoder
    autoreleasepool {
        guard let renderPassEncoder = encoderSlot.take() else {
            preconditionFailure("wgpuRenderPassEncoderSetViewport: the handle was taken twice")
        }
        WebGPU.CAPI.fromAPI(renderPassEncoder).setViewport(x, y, width, height, minDepth, maxDepth)
    }
}

@c
@implementation
public func wgpuRenderPassEncoderSetLabel(_ renderPassEncoder: WGPURenderPassEncoder, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIRenderPassEncoder.mm:192
        WebGPU.CAPI.fromAPI(renderPassEncoder).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
