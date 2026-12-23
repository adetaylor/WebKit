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
import Metal
import Synchronization
import WebGPU_Private.WebGPUCpp

// The device's helper pipelines: the GPU-side clamps of index buffers and indirect draw arguments, the ICB encode and
// clamp shaders of render bundles, and the indirect dispatch clamp's buffer and pipeline. DeviceImpl caches the
// pipeline states per device, and helper shader functions are partitioned per MTLDevice registryID so distinct GPUs
// never cross-bind MTLFunctions or share another device's maxVerticesPerDrawCall limit.

// The arguments the indirect draw clamps write for Metal's indirect draws, and the flag they set when the draw would read
// out of bounds or the device is lost.
struct WebKitMTLDrawIndexedPrimitivesIndirectArguments {
    var args: MTLDrawIndexedPrimitivesIndirectArguments
    var lostOrOOBRead: UInt32
}

struct WebKitMTLDrawPrimitivesIndirectArguments {
    var args: MTLDrawPrimitivesIndirectArguments
    var lostOrOOBRead: UInt32
}

// The layout the indirect-command-buffer clamp shader declares for its index data, as IndexDataUshort and IndexDataUint,
// whose static_asserts pin them to this layout.
struct IndexData {
    var renderCommand: UInt64
    var minVertexCount: UInt32
    var minInstanceCount: UInt32
    var bufferGpuAddress: UInt64
    var indexBufferElementCountMinusOne: UInt32
    var indexCount: UInt32
    var instanceCount: UInt32
    var firstIndex: UInt32
    var baseVertex: Int32
    var firstInstance: UInt32
    var primitiveType: UInt32
    // The shader's structs end with the padding that rounds them to the alignment of their 64-bit fields, and the bytes
    // bound for them include it.
    var tailPadding: UInt32 = 0
}

// MSL static_asserts that pin the shader struct `name` to the size and the field offsets of `T`, whose bytes are bound
// for it. Each field is the shader's name for it and the key path of the field of `T` it reads.
func metalLayoutAsserts<T>(_ name: String, _: T.Type, _ fields: [(name: String, keyPath: PartialKeyPath<T>)]) -> String {
    var asserts = ["static_assert(sizeof(\(name)) == \(MemoryLayout<T>.size), \"sizeof(\(name)) in shader mismatches the API size\");"]
    for field in fields {
        guard let offset = MemoryLayout<T>.offset(of: field.keyPath) else {
            preconditionFailure("\(name).\(field.name) is not a stored field")
        }
        asserts.append(
            "static_assert(__builtin_offsetof(\(name), \(field.name)) == \(offset), \"\(name).\(field.name) in shader mismatches the API offset\");"
        )
    }
    return asserts.joined(separator: "\n")
}

private let drawIndexedIndirectStructType =
    "struct WebKitMTLDrawIndexedPrimitivesIndirectArguments { MTLDrawIndexedPrimitivesIndirectArguments args; unsigned lostOrOOBRead; };\n"
    + metalLayoutAsserts(
        "WebKitMTLDrawIndexedPrimitivesIndirectArguments",
        WebKitMTLDrawIndexedPrimitivesIndirectArguments.self,
        [("args", \.args), ("lostOrOOBRead", \.lostOrOOBRead)]
    )
private let drawIndirectStructType =
    "struct WebKitMTLDrawPrimitivesIndirectArguments { MTLDrawPrimitivesIndirectArguments args; unsigned lostOrOOBRead; };\n"
    + metalLayoutAsserts(
        "WebKitMTLDrawPrimitivesIndirectArguments",
        WebKitMTLDrawPrimitivesIndirectArguments.self,
        [("args", \.args), ("lostOrOOBRead", \.lostOrOOBRead)]
    )

// The buffer index of the ICB container argument buffer. The indirect-encode shader hardcodes [[buffer(1)]] to match.
private let bufferIndexForICBContainerValue = 1

private let indexBufferClampShaderSource = """

    #define vertexCount 0
    #define primitiveRestart 1
    #define indexCountMinusOne 2
        using namespace metal;
        \(drawIndexedIndirectStructType)
        [[vertex]] void vsUshortIndexClamp(device const ushort* indexBuffer [[buffer(0)]], device WebKitMTLDrawIndexedPrimitivesIndirectArguments& wkindexedOutput [[buffer(1)]], const constant uint* data [[buffer(2)]], uint indexId [[vertex_id]])
        {
            device MTLDrawIndexedPrimitivesIndirectArguments& indexedOutput = wkindexedOutput.args;
            ushort indexBufferValue = indexBuffer[min(indexId, data[indexCountMinusOne])];
            // MSL promotes ushort + ushort to int. Truncate so that the strip restart index 0xFFFF
            // wraps to 0 and is not treated as out of bounds.
            uint vertexIndex = uint(ushort(data[primitiveRestart] + indexBufferValue));
            if (addsat(vertexIndex, indexedOutput.baseVertex) >= data[vertexCount] + data[primitiveRestart]) {
                indexedOutput.indexCount = 0u;
                indexedOutput.instanceCount = 0u;
                indexedOutput.indexStart = 0u;
                indexedOutput.baseVertex = 0u;
                indexedOutput.baseInstance = 0u;
                wkindexedOutput.lostOrOOBRead = 1;
            }
        }
        [[vertex]] void vsUintIndexClamp(device const uint* indexBuffer [[buffer(0)]], device WebKitMTLDrawIndexedPrimitivesIndirectArguments& wkindexedOutput [[buffer(1)]], const constant uint* data [[buffer(2)]], uint indexId [[vertex_id]])
        {
            device MTLDrawIndexedPrimitivesIndirectArguments& indexedOutput = wkindexedOutput.args;
            uint indexBufferValue = indexBuffer[min(indexId, data[indexCountMinusOne])];
            uint vertexIndex = data[primitiveRestart] + indexBufferValue;
            if (addsat(vertexIndex, indexedOutput.baseVertex) >= data[vertexCount] + data[primitiveRestart]) {
                indexedOutput.indexCount = 0u;
                indexedOutput.instanceCount = 0u;
                indexedOutput.indexStart = 0u;
                indexedOutput.baseVertex = 0u;
                indexedOutput.baseInstance = 0u;
                wkindexedOutput.lostOrOOBRead = 1;
            }
        }
    """

private func indexedIndirectBufferClampShaderSource(_ maxVertices: UInt32) -> String {
    """

        using namespace metal;
        \(drawIndirectStructType)
        \(drawIndexedIndirectStructType)
        [[vertex]] void vsIndexedIndirect(device const MTLDrawIndexedPrimitivesIndirectArguments& input [[buffer(0)]], device WebKitMTLDrawIndexedPrimitivesIndirectArguments& wkindexedOutput [[buffer(1)]], device WebKitMTLDrawPrimitivesIndirectArguments& wkoutput [[buffer(2)]], const constant uint* indexBufferCount [[buffer(3)]])
        {
            device MTLDrawPrimitivesIndirectArguments& output = wkoutput.args;
            device MTLDrawIndexedPrimitivesIndirectArguments& indexedOutput = wkindexedOutput.args;
            bool lostCondition = input.indexCount > \(maxVertices) || input.instanceCount > \(maxVertices) || madsat(input.indexCount, input.instanceCount, 0u) > \(maxVertices);
            bool condition = lostCondition
                || addsat(input.indexCount, input.indexStart) > indexBufferCount[0]
                || input.indexStart >= indexBufferCount[0]
                || addsat(input.instanceCount, input.baseInstance) > indexBufferCount[1]
                || input.baseInstance >= indexBufferCount[1];
            bool drawsNothing = condition || !input.indexCount;

            indexedOutput.indexCount = metal::select(input.indexCount, 0u, condition);
            indexedOutput.instanceCount = metal::select(input.instanceCount, 0u, drawsNothing);
            indexedOutput.indexStart = metal::select(input.indexStart, 0u, condition);
            indexedOutput.baseVertex = input.baseVertex;
            indexedOutput.baseInstance = input.baseInstance;

            output.vertexCount = metal::select(input.indexCount, 0u, condition);
            output.instanceCount = 1;
            output.vertexStart = input.indexStart;
            output.baseInstance = 0;
            if (lostCondition)
                wkoutput.lostOrOOBRead = 1;
        }
    """
}

private func indirectBufferClampShaderSource(_ maxVertices: UInt32) -> String {
    """

        using namespace metal;
        \(drawIndirectStructType)
        [[vertex]] void vsIndirect(device const MTLDrawPrimitivesIndirectArguments& input [[buffer(0)]], device WebKitMTLDrawPrimitivesIndirectArguments& wkoutput [[buffer(1)]], const constant uint* minCounts [[buffer(2)]])
        {
            device MTLDrawPrimitivesIndirectArguments& output = wkoutput.args;
            bool lostCondition = input.vertexCount > \(maxVertices) || input.instanceCount > \(maxVertices) || madsat(input.vertexCount, input.instanceCount, 0u) > \(maxVertices);
            bool vertexCondition = addsat(input.vertexCount, input.vertexStart) > minCounts[0] || input.vertexStart >= minCounts[0];
            bool instanceCondition = addsat(input.baseInstance, input.instanceCount) > minCounts[1] || input.baseInstance >= minCounts[1];
            auto minVertexCountMinusVertexStart = minCounts[0] > input.vertexStart ? (minCounts[0] - input.vertexStart) : 0u;
            uint vertexCount = metal::select(input.vertexCount, minVertexCountMinusVertexStart, vertexCondition);
            auto minInstanceCountMinusInstanceStart = minCounts[1] > input.baseInstance ? (minCounts[1] - input.baseInstance) : 0u;
            uint instanceCount = metal::select(input.instanceCount, minInstanceCountMinusInstanceStart, instanceCondition);
            bool drawsNothing = lostCondition || !vertexCount || !instanceCount;
            output.vertexCount = metal::select(vertexCount, 0u, drawsNothing);
            output.instanceCount = metal::select(instanceCount, 0u, drawsNothing);
            output.vertexStart = input.vertexStart;
            output.baseInstance = input.baseInstance;
            if (lostCondition)
                wkoutput.lostOrOOBRead = 1;
        }
    """
}

private let icbIndirectEncodeShaderSource = """

        using namespace metal;
        struct ICBContainer {
            device uint* outOfBoundsRead [[ id(0) ]];
            command_buffer commandBuffer [[ id(1) ]];
        };

        static_assert(sizeof(primitive_type) == sizeof(uint32_t), "API assumes primitive type is sizeof uint32_t");

        // slotData[0] = ICB slot index, slotData[1] = primitive_type.
        [[vertex]] void vsICBIndirectDraw(device const MTLDrawPrimitivesIndirectArguments& args [[buffer(0)]],
            device ICBContainer *icb_container [[buffer(1)]],
            const constant uint* slotData [[buffer(2)]])
        {
            render_command cmd(icb_container->commandBuffer, slotData[0]);
            cmd.draw_primitives(static_cast<primitive_type>(slotData[1]),
                args.vertexStart,
                args.vertexCount,
                args.instanceCount,
                args.baseInstance);
        }

        // slotData[2] = index buffer element offset.
        [[vertex]] void vsICBIndirectIndexedUint(device const MTLDrawIndexedPrimitivesIndirectArguments& args [[buffer(0)]],
            device ICBContainer *icb_container [[buffer(1)]],
            device uint* indexBuffer [[buffer(2)]],
            const constant uint* slotData [[buffer(3)]])
        {
            render_command cmd(icb_container->commandBuffer, slotData[0]);
            device uint* indexBufferBase = indexBuffer + slotData[2] + args.indexStart;
            cmd.draw_indexed_primitives(static_cast<primitive_type>(slotData[1]),
                args.indexCount,
                indexBufferBase,
                args.instanceCount,
                args.baseVertex,
                args.baseInstance);
        }

        [[vertex]] void vsICBIndirectIndexedUshort(device const MTLDrawIndexedPrimitivesIndirectArguments& args [[buffer(0)]],
            device ICBContainer *icb_container [[buffer(1)]],
            device ushort* indexBuffer [[buffer(2)]],
            const constant uint* slotData [[buffer(3)]])
        {
            render_command cmd(icb_container->commandBuffer, slotData[0]);
            device ushort* indexBufferBase = indexBuffer + slotData[2] + args.indexStart;
            cmd.draw_indexed_primitives(static_cast<primitive_type>(slotData[1]),
                args.indexCount,
                indexBufferBase,
                args.instanceCount,
                args.baseVertex,
                args.baseInstance);
        }
    """

// The MSL static_asserts that pin the clamp shader's index data struct to IndexData.
private func indexDataLayoutAsserts(_ structName: String) -> String {
    metalLayoutAsserts(
        structName,
        IndexData.self,
        [
            ("renderCommand", \.renderCommand), ("minVertexCount", \.minVertexCount), ("minInstanceCount", \.minInstanceCount),
            ("indexBuffer", \.bufferGpuAddress), ("indexBufferElementCountMinusOne", \.indexBufferElementCountMinusOne),
            ("indexCount", \.indexCount), ("instanceCount", \.instanceCount), ("firstIndex", \.firstIndex),
            ("baseVertex", \.baseVertex), ("baseInstance", \.firstInstance), ("primitiveType", \.primitiveType),
        ]
    )
}

private func icbCommandClampShaderSource() -> String {
    """

        using namespace metal;
        struct ICBContainer {
            device uint* outOfBoundsRead [[ id(0) ]];
            command_buffer commandBuffer [[ id(1) ]];
        };
        struct IndexDataUshort {
            uint64_t renderCommand { 0 };
            uint32_t minVertexCount { UINT_MAX };
            uint32_t minInstanceCount { UINT_MAX };
            device ushort* indexBuffer;
            uint32_t indexBufferElementCountMinusOne;
            uint32_t indexCount { 0 };
            uint32_t instanceCount { 0 };
            uint32_t firstIndex { 0 };
            uint32_t baseVertex { 0 };
            uint32_t baseInstance { 0 };
            primitive_type primitiveType { primitive_type::triangle };
        };
        struct IndexDataUint {
            uint64_t renderCommand { 0 };
            uint32_t minVertexCount { UINT_MAX };
            uint32_t minInstanceCount { UINT_MAX };
            device uint* indexBuffer;
            uint32_t indexBufferElementCountMinusOne;
            uint32_t indexCount { 0 };
            uint32_t instanceCount { 0 };
            uint32_t firstIndex { 0 };
            uint32_t baseVertex { 0 };
            uint32_t baseInstance { 0 };
            primitive_type primitiveType { primitive_type::triangle };
        };

        static_assert(sizeof(primitive_type) == sizeof(uint32_t), "API assumes primitive type is sizeof uint32_t");
        \(indexDataLayoutAsserts("IndexDataUshort"))
        \(indexDataLayoutAsserts("IndexDataUint"))

        [[vertex]] void vsICB(device const IndexDataUint* indexData [[buffer(0)]],
            device ICBContainer *icb_container [[buffer(\(bufferIndexForICBContainerValue))]],
            uint indexId [[vertex_id]])
        {
            device const IndexDataUint& data = *indexData;
            uint32_t k = (data.primitiveType == primitive_type::triangle_strip || data.primitiveType == primitive_type::line_strip) ? 1 : 0;
            uint32_t indexBufferValue = data.indexBuffer[min(data.indexBufferElementCountMinusOne, indexId + data.firstIndex)];
            uint32_t vertexIndex = indexBufferValue + k;
            if (addsat(vertexIndex, data.baseVertex) >= data.minVertexCount + k) {
                *icb_container->outOfBoundsRead = 1;
                render_command cmd(icb_container->commandBuffer, data.renderCommand);
                cmd.draw_indexed_primitives(data.primitiveType,
                    0u,
                    data.indexBuffer,
                    data.instanceCount,
                    data.baseVertex,
                    data.baseInstance);
            }
        }

        [[vertex]] void vsUshortICB(device const IndexDataUshort* indexData [[buffer(0)]],
            device ICBContainer *icb_container [[buffer(\(bufferIndexForICBContainerValue))]],
            uint indexId [[vertex_id]])
        {
            device const IndexDataUshort& data = *indexData;
            uint32_t k = (data.primitiveType == primitive_type::triangle_strip || data.primitiveType == primitive_type::line_strip) ? 1 : 0;
            ushort indexBufferValue = data.indexBuffer[min(data.indexBufferElementCountMinusOne, indexId + data.firstIndex)];
            // Truncate to 16 bits so that the strip restart index 0xFFFF wraps to 0.
            uint32_t vertexIndex = uint(ushort(indexBufferValue + k));
            if (addsat(vertexIndex, data.baseVertex) >= data.minVertexCount + k) {
                *icb_container->outOfBoundsRead = 1;
                render_command cmd(icb_container->commandBuffer, data.renderCommand);
                cmd.draw_indexed_primitives(data.primitiveType,
                    0u,
                    data.indexBuffer,
                    data.instanceCount,
                    data.baseVertex,
                    data.baseInstance);
            }

        }
    """
}

// A set of per-MTLDevice helper shader functions, keyed by MTLDevice.registryID.
// Failed compiles (OOM or lost device) are never cached, so transient failures cannot poison the cache.
private final class HelperFunctions: Sendable {
    private let functionsByDevice = Mutex<[UInt64: [any MTLFunction]]>([:])

    func get(for metalDevice: any MTLDevice, _ compile: () -> [any MTLFunction]?) -> [any MTLFunction]? {
        let key = metalDevice.registryID
        if let cached = functionsByDevice.withLock({ $0[key] }) {
            return cached
        }
        guard let compiled = compile() else {
            return nil
        }
        return functionsByDevice.withLock { map in
            if let existing = map[key] {
                return existing
            }
            map[key] = compiled
            return compiled
        }
    }
}

private let indexBufferClampFunctions = HelperFunctions()
private let indexedIndirectBufferClampFunctions = HelperFunctions()
private let indirectBufferClampFunctions = HelperFunctions()
private let icbIndirectEncodeFunctions = HelperFunctions()
private let icbCommandClampFunctions = HelperFunctions()

// A library compiled with fast math. A failed compile is logged and returns nil.
private func compileDeviceHelperLibrary(_ metalDevice: any MTLDevice, _ source: String) -> (any MTLLibrary)? {
    let options = MTLCompileOptions()
    options.mathMode = .fast
    do {
        return try metalDevice.makeLibrary(source: source, options: options)
    } catch {
        logAlways("\(error)")
        return nil
    }
}

// The named functions of a library compiled with fast math; a failed compile returns nil.
private func compileHelperFunctions(_ metalDevice: any MTLDevice, _ source: String, _ names: [String]) -> [any MTLFunction]? {
    guard let library = compileDeviceHelperLibrary(metalDevice, source) else {
        return nil
    }
    var result: [any MTLFunction] = []
    result.reserveCapacity(names.count)
    for name in names {
        guard let function = library.makeFunction(name: name) else {
            return nil
        }
        result.append(function)
    }
    return result
}

// The vertex function of CommandEncoder's clear passes (DeviceImpl.nopVertexFunction()).
func compileNopVertexFunction(_ metalDevice: (any MTLDevice)?) -> (any MTLFunction)? {
    guard let metalDevice else {
        return nil
    }
    return compileHelperFunctions(metalDevice, "[[vertex]] float4 vsNop() { return (float4)0; }", ["vsNop"])?[0]
}

// The indirect dispatch clamp: a workgroup count above maxComputeWorkgroupsPerDimension becomes 0.
private func dispatchClampShaderSource(_ maxComputeWorkgroupsPerDimension: UInt32) -> String {
    "[[kernel]] void csDispatchClamp(device const uint* indirectBuffer, device uint* dispatchCallBuffer, uint index [[thread_position_in_grid]]) { dispatchCallBuffer[index] = metal::select(indirectBuffer[index], 0u, indirectBuffer[index] > \(maxComputeWorkgroupsPerDimension)); }"
}

// The function of the pipeline creation code, labelled. A failure is logged and is nil, as is a nil library.
func createFunction(_ library: (any MTLLibrary)?, _ mangledName: Swift.String?, _ label: Swift.String?) -> (any MTLFunction)? {
    guard let library else {
        return nil
    }
    let descriptor = MTLFunctionDescriptor()
    descriptor.name = mangledName
    do {
        let function = try library.makeFunction(descriptor: descriptor)
        function.label = label
        return function
    } catch {
        logAlways("Function creation error: \(error)")
        return nil
    }
}

// Keys of DeviceImpl's render pipeline cache. helperPipelineSlot() relies on the order: index type, then sample count.
private enum HelperPipelineSlot: UInt8 {
    case indexBufferClampUint
    case indexBufferClampUshort
    case indexBufferClampUintMS
    case indexBufferClampUshortMS
    case indexedIndirectBufferClamp
    case indexedIndirectBufferClampMS
    case indirectBufferClamp
    case indirectBufferClampMS
    case icbCommandClampUint
    case icbCommandClampUshort
    case icbCommandClampUintMS
    case icbCommandClampUshortMS
    case icbIndirectEncodeUint
    case icbIndirectEncodeUshort
    case icbIndirectEncodeUintMS
    case icbIndirectEncodeUshortMS
    case icbIndirectEncodeDraw
    case icbIndirectEncodeDrawMS
}

private func helperPipelineSlot(_ first: HelperPipelineSlot, isUint16: Bool, _ rasterSampleCount: UInt) -> UInt8 {
    first.rawValue + (isUint16 ? 1 : 0) + (rasterSampleCount > 1 ? 2 : 0)
}

private func helperPipelineSlot(_ first: HelperPipelineSlot, _ rasterSampleCount: UInt) -> UInt8 {
    first.rawValue + (rasterSampleCount > 1 ? 1 : 0)
}

extension DeviceImpl {
    // MARK: Index buffer and indirect argument clamps, and the ICB helpers (RenderPassEncoder, RenderBundleEncoder)

    func indexBufferClampPipeline(_ indexType: MTLIndexType, _ rasterSampleCount: UInt) -> (any MTLRenderPipelineState)? {
        guard let metalDevice = device() else {
            return nil
        }
        let isUint16 = indexType == .uint16
        let slot = helperPipelineSlot(.indexBufferClampUint, isUint16: isUint16, rasterSampleCount)
        if let result = cachedRenderPipelineState(slot) {
            return result
        }
        guard
            let functions = indexBufferClampFunctions.get(
                for: metalDevice,
                {
                    compileHelperFunctions(metalDevice, indexBufferClampShaderSource, ["vsUintIndexClamp", "vsUshortIndexClamp"])
                }
            )
        else {
            return nil
        }
        return makeHelperRenderPipelineState(metalDevice, slot, isUint16 ? functions[1] : functions[0], rasterSampleCount)
    }

    func indexedIndirectBufferClampPipeline(_ rasterSampleCount: UInt) -> (any MTLRenderPipelineState)? {
        guard let metalDevice = device() else {
            return nil
        }
        let slot = helperPipelineSlot(.indexedIndirectBufferClamp, rasterSampleCount)
        if let result = cachedRenderPipelineState(slot) {
            return result
        }
        let maxVertices = maxVerticesPerDrawCall()
        guard
            let functions = indexedIndirectBufferClampFunctions.get(
                for: metalDevice,
                {
                    compileHelperFunctions(metalDevice, indexedIndirectBufferClampShaderSource(maxVertices), ["vsIndexedIndirect"])
                }
            )
        else {
            return nil
        }
        return makeHelperRenderPipelineState(metalDevice, slot, functions[0], rasterSampleCount)
    }

    func indirectBufferClampPipeline(_ rasterSampleCount: UInt) -> (any MTLRenderPipelineState)? {
        guard let metalDevice = device() else {
            return nil
        }
        let slot = helperPipelineSlot(.indirectBufferClamp, rasterSampleCount)
        if let result = cachedRenderPipelineState(slot) {
            return result
        }
        let maxVertices = maxVerticesPerDrawCall()
        guard
            let functions = indirectBufferClampFunctions.get(
                for: metalDevice,
                {
                    compileHelperFunctions(metalDevice, indirectBufferClampShaderSource(maxVertices), ["vsIndirect"])
                }
            )
        else {
            return nil
        }
        return makeHelperRenderPipelineState(metalDevice, slot, functions[0], rasterSampleCount)
    }

    func icbIndirectEncodePipeline(_ isIndexed: Bool, _ indexType: MTLIndexType, _ rasterSampleCount: UInt) -> (any MTLRenderPipelineState)?
    {
        guard let metalDevice = device() else {
            return nil
        }
        let isUint16 = indexType == .uint16
        let slot =
            isIndexed
            ? helperPipelineSlot(.icbIndirectEncodeUint, isUint16: isUint16, rasterSampleCount)
            : helperPipelineSlot(.icbIndirectEncodeDraw, rasterSampleCount)
        if let result = cachedRenderPipelineState(slot) {
            return result
        }
        guard let function = icbIndirectEncodeFunction(metalDevice, isIndexed, indexType) else {
            return nil
        }
        return makeHelperRenderPipelineState(metalDevice, slot, function, rasterSampleCount)
    }

    func icbCommandClampPipeline(_ indexType: MTLIndexType, _ rasterSampleCount: UInt) -> (any MTLRenderPipelineState)? {
        guard let metalDevice = device() else {
            return nil
        }
        let slot = helperPipelineSlot(.icbCommandClampUint, isUint16: indexType == .uint16, rasterSampleCount)
        if let result = cachedRenderPipelineState(slot) {
            return result
        }
        guard let function = icbCommandClampVertexFunction(metalDevice, indexType) else {
            return nil
        }
        return makeHelperRenderPipelineState(metalDevice, slot, function, rasterSampleCount)
    }

    func icbCommandClampFunction(_ indexType: MTLIndexType) -> (any MTLFunction)? {
        guard let metalDevice = device() else {
            return nil
        }
        return icbCommandClampVertexFunction(metalDevice, indexType)
    }

    func bufferIndexForICBContainer() -> Int32 {
        Int32(bufferIndexForICBContainerValue)
    }

    // Encodes an indirect draw into an ICB slot on the GPU, reading the draw counts from the args buffer (clamped shadow
    // args, or the app's raw buffer when no clamping is required) at executeBundles() time.
    private func icbIndirectEncodeFunction(_ metalDevice: any MTLDevice, _ isIndexed: Bool, _ indexType: MTLIndexType) -> (any MTLFunction)?
    {
        precondition(bufferIndexForICBContainerValue == 1)
        guard
            let functions = icbIndirectEncodeFunctions.get(
                for: metalDevice,
                {
                    compileHelperFunctions(
                        metalDevice,
                        icbIndirectEncodeShaderSource,
                        ["vsICBIndirectDraw", "vsICBIndirectIndexedUint", "vsICBIndirectIndexedUshort"]
                    )
                }
            )
        else {
            return nil
        }
        if !isIndexed {
            return functions[0]
        }
        return indexType == .uint16 ? functions[2] : functions[1]
    }

    private func icbCommandClampVertexFunction(_ metalDevice: any MTLDevice, _ indexType: MTLIndexType) -> (any MTLFunction)? {
        guard
            let functions = icbCommandClampFunctions.get(
                for: metalDevice,
                {
                    compileHelperFunctions(
                        metalDevice,
                        icbCommandClampShaderSource(),
                        ["vsICB", "vsUshortICB"]
                    )
                }
            )
        else {
            return nil
        }
        return indexType == .uint16 ? functions[1] : functions[0]
    }

    // The vertex-only pipeline of every helper, cached in `slot` whatever the outcome. A failure is logged and is nil.
    private func makeHelperRenderPipelineState(
        _ metalDevice: any MTLDevice,
        _ slot: UInt8,
        _ vertexFunction: any MTLFunction,
        _ rasterSampleCount: UInt
    ) -> (any MTLRenderPipelineState)? {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.isRasterizationEnabled = false
        descriptor.rasterSampleCount = Int(bitPattern: rasterSampleCount)
        descriptor.fragmentFunction = nil
        descriptor.inputPrimitiveTopology = .point
        var result: (any MTLRenderPipelineState)?
        do {
            result = try metalDevice.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            logAlways("\(error)")
        }
        setCachedRenderPipelineState(slot, result)
        return result
    }

    // MARK: Indirect dispatch clamp (ComputePassEncoderImpl.encodeIndirectDispatchClamp)

    func ensureDispatchCallBuffer() -> (any MTLBuffer)? {
        guard let metalDevice = device() else {
            return nil
        }
        if let buffer = cachedDispatchCallBuffer() {
            return buffer
        }
        let buffer = metalDevice.makeBuffer(
            length: MemoryLayout<MTLDispatchThreadgroupsIndirectArguments>.stride,
            options: .storageModePrivate
        )
        setOwnerWithIdentity(buffer)
        setCachedDispatchCallBuffer(buffer)
        return buffer
    }

    // Compiled for this device, with its own maxComputeWorkgroupsPerDimension, the first time it is needed. A failure is
    // logged, cached as nil and retried next time.
    func ensureDispatchCallPipelineState() -> (any MTLComputePipelineState)? {
        guard let metalDevice = device() else {
            return nil
        }
        if let pipelineState = cachedDispatchCallPipelineState() {
            return pipelineState
        }
        guard
            let function = compileHelperFunctions(
                metalDevice,
                dispatchClampShaderSource(capabilities.limits.maxComputeWorkgroupsPerDimension),
                ["csDispatchClamp"]
            )?[0]
        else {
            return nil
        }
        var pipelineState: (any MTLComputePipelineState)?
        do {
            pipelineState = try metalDevice.makeComputePipelineState(function: function)
        } catch {
            logAlways("Metal code failure: \(error)")
        }
        setCachedDispatchCallPipelineState(pipelineState)
        return pipelineState
    }
}

// MARK: Default queue (Device::create)

// nil when Metal cannot make one, which makes the device invalid. The label goes on the queue, not on the MTLDevice,
// which every context in the process shares (see Device::setLabel).
func makeDefaultCommandQueue(_ metalDevice: (any MTLDevice)?, _ deviceLabel: Swift.String?) -> (any MTLCommandQueue)? {
    guard let commandQueue = metalDevice?.makeCommandQueue(maxCommandBufferCount: 4096) else {
        return nil
    }
    if let label = nonEmptyLabel(deviceLabel) {
        commandQueue.label = "Default queue for device \(label)"
    } else {
        commandQueue.label = "Default queue"
    }
    return commandQueue
}

#if WTF_PLATFORM_WATCHOS
// watchOS has no Metal Swift overlay, so these are the overlay methods WebGPU uses, written over the
// Objective-C methods the overlay refines.
extension MTLBlitCommandEncoder {
    func fill(buffer: any MTLBuffer, range: Range<Int>, value: UInt8) {
        __fill(buffer, range: NSRange(range), value: value)
    }

    func copyIndirectCommandBuffer(
        _ buffer: any MTLIndirectCommandBuffer,
        sourceRange: Range<Int>,
        destination: any MTLIndirectCommandBuffer,
        destinationIndex: Int
    ) {
        __copy(buffer, sourceRange: NSRange(sourceRange), destination: destination, destinationIndex: destinationIndex)
    }

    func resolveCounters(
        _ sampleBuffer: any MTLCounterSampleBuffer,
        range: Range<Int>,
        destinationBuffer: any MTLBuffer,
        destinationOffset: Int
    ) {
        __resolveCounters(sampleBuffer, in: NSRange(range), destinationBuffer: destinationBuffer, destinationOffset: destinationOffset)
    }
}

extension MTLComputeCommandEncoder {
    func useResources(_ resources: [any MTLResource], usage: MTLResourceUsage) {
        // Safety: the array passes a pointer to its elements for the call, and count is its length.
        unsafe __use(resources, count: resources.count, usage: usage)
    }
}

extension MTLRenderCommandEncoder {
    func useResources(_ resources: [any MTLResource], usage: MTLResourceUsage, stages: MTLRenderStages) {
        // Safety: see above.
        unsafe __use(resources, count: resources.count, usage: usage, stages: stages)
    }

    func executeCommandsInBuffer(_ buffer: any MTLIndirectCommandBuffer, range: Range<Int>) {
        __executeCommands(in: buffer, with: NSRange(range))
    }
}

extension MTLTexture {
    func makeTextureView(
        pixelFormat: MTLPixelFormat,
        textureType: MTLTextureType,
        levels: Range<Int>,
        slices: Range<Int>
    ) -> (any MTLTexture)? {
        __newTextureView(with: pixelFormat, textureType: textureType, levels: NSRange(levels), slices: NSRange(slices))
    }

    func makeTextureView(
        pixelFormat: MTLPixelFormat,
        textureType: MTLTextureType,
        levels: Range<Int>,
        slices: Range<Int>,
        swizzle: MTLTextureSwizzleChannels
    ) -> (any MTLTexture)? {
        __newTextureView(with: pixelFormat, textureType: textureType, levels: NSRange(levels), slices: NSRange(slices), swizzle: swizzle)
    }
}
#endif
