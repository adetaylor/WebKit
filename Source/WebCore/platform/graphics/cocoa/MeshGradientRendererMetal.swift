// Copyright (C) 2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT

// The safe Span overloads Swift synthesizes for the views' span accessors call Cxx's Span(_unsafeCxxSpan:).
// Xcode builds don't find it unless this file imports Cxx.
private import Cxx
internal import Foundation
internal import Metal
import WebCore_Private.Core.MetalColorConversion
import WebCore_Private.Core.PixelBufferSwiftBridge
import WebCore_Private.Core.PixelFormat

// In a build with assertions, logs as LOG_ERROR() does: "ERROR: " and the message, a newline, then the call site.
// LOG_ERROR is a variadic C function, which Swift cannot call; MachMessage.swift's logRequestNotificationError does the same.
private func logError(
    _ message: Swift.String,
    file: StaticString = #fileID,
    line: Int = #line,
    function: StaticString = #function
) {
    #if ASSERT_ENABLED
    try? FileHandle.standardError.write(contentsOf: Data("ERROR: \(message)\n\(file)(\(line)) : \(function)\n".utf8))
    #endif
}

private let sampleCount = 4

// The largest width or height of a 2D texture on every GPU family that WebKit supports. Metal aborts, rather than
// failing, when asked for a bigger one.
//
// Metal Feature Set Tables
// https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf
private let maximumTextureDimension: Int32 = 16384

// Triangles only carry the position and (u, v). Each fragment evaluates the bicubic color surface in the interpolation
// color space, so its color doesn't depend on the size of the triangles. It then converts that color to the destination.
private let meshGradientShaderSource = #"""

    struct Vertex {
        packed_float2 position;
        packed_float2 parameters;
        uint patchIndex;
    };

    struct RasterizerData {
        float4 position [[position]];
        // At the center of the pixel, even when the triangle only partly covers it. Two triangles sharing an edge then
        // agree on the pixels along it.
        float2 parameters [[center_no_perspective]];
        uint patchIndex [[flat]];
    };

    struct MeshUniforms {
        uint clampsToAlpha;
        uint hasPointsMissingAlpha;
    };

    // Equivalent to MeshGradient::WeightedColor in MeshGradient.h.
    struct WeightedColor {
        float4 weightedValues;
        float4 weights;
    };

    struct WeightedMean {
        float4 weightedValues;
        float4 weights;
    };

    // The weights of a cubic Bezier curve's four control points. The 3s are the binomial coefficients of (s + t)^3.
    static float4 cubicBernsteinPolynomialsAt(float t)
    {
        // Equivalent to cubicBernsteinPolynomialsAt() in MeshGradient.cpp.

        float s = 1 - t;
        return float4(s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t);
    }

    // `basisU` and `basisV` are the cubic Bernstein polynomials at u and at v.
    static WeightedColor evaluate(constant WeightedColor* controlValues, float4 basisU, float4 basisV)
    {
        // Equivalent to MeshGradient::BicubicBezierPatch::evaluate() in MeshGradient.cpp.

        WeightedColor result = { float4(0), float4(0) };
        for (uint row = 0; row < 4; ++row) {
            for (uint column = 0; column < 4; ++column) {
                constant WeightedColor& controlValue = controlValues[row * 4 + column];
                float weight = basisV[row] * basisU[column];
                result.weightedValues += controlValue.weightedValues * weight;
                result.weights += controlValue.weights * weight;
            }
        }
        return result;
    }

    static WeightedMean weightedMean(constant WeightedColor* controlValues, constant WeightedColor* controlValuesMissingAlpha, bool hasPointsMissingAlpha, float u, float v)
    {
        // Equivalent to MeshGradient::weightedMean() in MeshGradient.cpp.

        float4 basisU = cubicBernsteinPolynomialsAt(u);
        float4 basisV = cubicBernsteinPolynomialsAt(v);
        WeightedColor color = evaluate(controlValues, basisU, basisV);

        if (hasPointsMissingAlpha) {
            float alpha = color.weights.a > 0 ? saturate(color.weightedValues.a / color.weights.a) : 1;
            WeightedColor missingAlpha = evaluate(controlValuesMissingAlpha, basisU, basisV);
            color.weightedValues += missingAlpha.weightedValues * alpha;
            color.weights += missingAlpha.weights * alpha;
        }

        return { color.weightedValues, color.weights };
    }

    static float4 interpolatedColor(constant WeightedColor* controlValues, constant WeightedColor* controlValuesMissingAlpha, bool hasPointsMissingAlpha, float u, float v)
    {
        // Equivalent to MeshGradient::interpolatedColor() in MeshGradient.cpp.

        WeightedMean mean = weightedMean(controlValues, controlValuesMissingAlpha, hasPointsMissingAlpha, u, v);

        float4 color = float4(0);
        bool hasComponentWithoutWeight = false;
        for (int component = 0; component < 4; ++component) {
            if (mean.weights[component] > 0)
                color[component] = mean.weightedValues[component] / mean.weights[component];
            else
                hasComponentWithoutWeight = true;
        }
        if (!hasComponentWithoutWeight)
            return color;

        const float nudge = 1.0 / 1024;
        WeightedMean nudgedMean = weightedMean(controlValues, controlValuesMissingAlpha, hasPointsMissingAlpha, u + (0.5 - u) * nudge, v + (0.5 - v) * nudge);

        for (int component = 0; component < 4; ++component) {
            if (mean.weights[component] <= 0 && nudgedMean.weights[component] > 0)
                color[component] = nudgedMean.weightedValues[component] / nudgedMean.weights[component];
        }
        return color;
    }

    static float4 toPremultipliedColor(float4 components, constant ColorConversionUniforms& colorConversion)
    {
        // Equivalent to toPremultipliedColor() in MeshGradient.cpp.

        components.a = saturate(components.a);

        // Hues were moved by whole turns before interpolating, so normalize them back. normalizedColorComponents() does
        // this as well as clamping, and convertColorComponents() is equivalent to convertAndResolveColorComponents().
        float3 color = convertColorComponents(normalizedColorComponents(components.rgb, colorConversion), colorConversion);
        return float4(color * components.a, components.a);
    }

    static float4 premultipliedColor(constant WeightedColor* controlValues, constant WeightedColor* controlValuesMissingAlpha, bool hasPointsMissingAlpha, uint patchIndex, float u, float v, constant ColorConversionUniforms& colorConversion)
    {
        // Equivalent to MeshGradient::premultipliedColor() in MeshGradient.cpp.

        return toPremultipliedColor(interpolatedColor(controlValues + patchIndex * 16, controlValuesMissingAlpha + patchIndex * 16, hasPointsMissingAlpha, u, v), colorConversion);
    }

    static float4 clampedToAlpha(float4 color)
    {
        // Equivalent to clampedToAlpha() in ColorTypes.h.

        return float4(clamp(color.rgb, float3(0), float3(color.a)), color.a);
    }

    // MARK: - Entry Points

    // Called for each vertex. Transforms the vertex's position from pixels to normalized device coordinates, and passes its
    // (u, v) and patch index on to the rasterizer. The CPU renderer has no equivalent, since it works in pixels throughout.
    vertex RasterizerData meshGradientVertex(uint vertexID [[vertex_id]], constant Vertex* vertices [[buffer(0)]], constant float2& viewportSize [[buffer(1)]])
    {
        float2 pixel = vertices[vertexID].position;

        RasterizerData out;
        out.position = float4(pixel.x / viewportSize.x * 2 - 1, 1 - pixel.y / viewportSize.y * 2, 0, 1);
        out.parameters = vertices[vertexID].parameters;
        out.patchIndex = vertices[vertexID].patchIndex;
        return out;
    }

    // Called for each pixel a triangle covers (even partly). Evaluates the color at the pixel's center from the (u, v) the
    // rasterizer interpolated there, and returns it premultiplied in the destination color space.
    fragment float4 meshGradientFragment(RasterizerData in [[stage_in]], constant WeightedColor* controlValues [[buffer(0)]], constant ColorConversionUniforms& colorConversion [[buffer(1)]], constant MeshUniforms& uniforms [[buffer(2)]], constant WeightedColor* controlValuesMissingAlpha [[buffer(3)]])
    {
        // Equivalent to the body of the loop in drawTriangle() in MeshGradientRendererCPU.cpp, and writePixel().

        // Unlike the CPU renderer, which only evaluates pixel centers inside the triangle, a pixel the triangle only partly
        // covers still has its center evaluated, which can be outside the patch.
        float2 parameters = saturate(in.parameters);

        float4 color = premultipliedColor(controlValues, controlValuesMissingAlpha, uniforms.hasPointsMissingAlpha, in.patchIndex, parameters.x, parameters.y, colorConversion);

        if (uniforms.clampsToAlpha)
            color = clampedToAlpha(color);

        return color;
    }

    """#

// The size of `Vertex` in the shader: x, y, u and v as floats, then patchIndex, five four-byte words. C++ passes the
// triangles' vertices in this layout (a static_assert there checks it).
private let vertexStride = 20

// The size of `WeightedColor` in the shader: its two simd_float4 members, eight floats. C++ passes the control values in
// this layout.
private let weightedColorStride = 32

// The most bytes the readback copies at once.
private let chunkBytes = MemoryLayout<SIMD64<UInt8>>.size

private func texturePixelFormat(_ format: WebCore.PixelFormat) -> MTLPixelFormat? {
    if format == .RGBA8 {
        return .rgba8Unorm
    }
    #if ENABLE_PIXEL_FORMAT_RGBA16F
    if format == .RGBA16F {
        return .rgba16Float
    }
    #endif
    return nil
}

private func bytesPerPixel(_ format: WebCore.PixelFormat) -> Int {
    #if ENABLE_PIXEL_FORMAT_RGBA16F
    if format == .RGBA16F {
        return 8
    }
    #endif
    return 4
}

private func makePipelineState(
    _ device: any MTLDevice,
    _ library: any MTLLibrary,
    _ pixelFormat: MTLPixelFormat
) -> (any MTLRenderPipelineState)? {
    let vertexFunction = library.makeFunction(name: "meshGradientVertex")
    let fragmentFunction = library.makeFunction(name: "meshGradientFragment")

    let pipelineDescriptor = MTLRenderPipelineDescriptor()
    pipelineDescriptor.vertexFunction = vertexFunction
    pipelineDescriptor.fragmentFunction = fragmentFunction
    pipelineDescriptor.rasterSampleCount = sampleCount
    pipelineDescriptor.colorAttachments[0].pixelFormat = pixelFormat

    do {
        return try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
    } catch {
        logError("Failed to create mesh gradient pipeline: \(error.localizedDescription)")
        return nil
    }
}

private func makeTexture(_ device: any MTLDevice, _ pixelFormat: MTLPixelFormat, width: Int, height: Int, samples: Int) -> (any MTLTexture)?
{
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
    descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
    descriptor.sampleCount = samples
    descriptor.usage = .renderTarget
    descriptor.storageMode = .private
    return device.makeTexture(descriptor: descriptor)
}

// Copies the bytes into a new buffer the CPU and the GPU share. The length is the bytes' own, so it can't disagree with
// the bytes copied. Every buffer the shaders read except the color conversion goes through here. The bytes are copied
// into an array first, a chunk at a time, since Metal takes its bytes from an array's storage here.
private func makeSharedBuffer(_ device: any MTLDevice, copying bytes: RawSpan) -> (any MTLBuffer)? {
    var copy = [UInt8](repeating: 0, count: bytes.byteCount)
    do {
        var copyElements = copy.mutableSpan
        var target = copyElements.mutableBytes
        var offset = 0
        while offset + chunkBytes <= bytes.byteCount {
            target.storeBytes(
                of: bytes.load(fromByteOffset: offset, as: SIMD64<UInt8>.self),
                toByteOffset: offset,
                as: SIMD64<UInt8>.self
            )
            offset += chunkBytes
        }
        while offset < bytes.byteCount {
            target.storeBytes(of: bytes.load(fromByteOffset: offset, as: UInt8.self), toByteOffset: offset, as: UInt8.self)
            offset += 1
        }
    }
    // Safe: Metal copies copy.count bytes, exactly the array's storage, which the array holds for the call.
    return unsafe device.makeBuffer(bytes: copy, length: copy.count, options: .storageModeShared)
}

// The buffer for `constant float2& viewportSize`, at buffer(1) of the vertex function. C++ passed these bytes with
// setVertexBytes; a two-float buffer is the same to the shader.
private func makeViewportSizeBuffer(_ device: any MTLDevice, _ size: SIMD2<Float>) -> (any MTLBuffer)? {
    let floats: [Float] = [size.x, size.y]
    return makeSharedBuffer(device, copying: floats.span.bytes)
}

// The buffer for `MeshUniforms` in the shader, at buffer(2) of the fragment function: its two uint words, in order. C++
// passed these bytes with setFragmentBytes; a two-word buffer is the same to the shader.
private func makeMeshUniformsBuffer(
    _ device: any MTLDevice,
    clampsToAlpha: Bool,
    hasPointsMissingAlpha: Bool
) -> (any MTLBuffer)? {
    let words: [UInt32] = [clampsToAlpha ? 1 : 0, hasPointsMissingAlpha ? 1 : 0]
    return makeSharedBuffer(device, copying: words.span.bytes)
}

// Binds the uniforms for `constant ColorConversionUniforms& colorConversion`, at buffer(1) of the fragment function.
// Only this type and this index, so the length can only be this type's size.
private func setColorConversion(_ encoder: any MTLRenderCommandEncoder, _ conversion: borrowing WebCore.MetalColorConversionUniforms) {
    var uniforms = copy conversion
    // Safe: Metal copies MemoryLayout<WebCore.MetalColorConversionUniforms>.size bytes, the whole of uniforms, before this returns.
    unsafe encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WebCore.MetalColorConversionUniforms>.size, index: 1)
}

// Copies `rows` rows of `rowBytes` bytes out of the buffer, which holds them `rowBytes` apart, into the destination,
// which holds them `destinationBytesPerRow` apart. A row is copied a chunk at a time. The callers copy only after the GPU
// has finished writing the buffer, and the buffer holds at least a chunk.
private func copyRows(
    from buffer: any MTLBuffer,
    rows: Int,
    rowBytes: Int,
    to destination: inout MutableSpan<UInt8>,
    destinationBytesPerRow: Int
) {
    precondition(rows >= 0 && rowBytes >= 0 && destinationBytesPerRow >= rowBytes)
    // The contents below are only the CPU's to read for a shared buffer, and each row has to fit the destination.
    precondition(buffer.storageMode == .shared)
    precondition(destination.count >= rowBytes)
    let length = buffer.length
    precondition(
        rows == 0 || rowBytes == 0
            || (length >= chunkBytes && rows <= length / rowBytes
                && rows - 1 <= (destination.count - rowBytes) / destinationBytesPerRow)
    )
    var destinationRawBytes = destination.mutableBytes
    // Safe: the contents are the buffer's `length` bytes, which the buffer holds for this call, and don't leave this member.
    let contents = unsafe buffer.contents()
    for row in 0..<rows {
        let source = row * rowBytes
        let target = row * destinationBytesPerRow
        var offset = 0
        while offset < rowBytes {
            // A whole chunk of the row, or at the row's end the chunk that ends there: the row's last bytes are its tail.
            // A buffer shorter than a chunk before that row's end has its first chunk instead, which holds the row.
            let remaining = rowBytes - offset
            let chunkStart = remaining >= chunkBytes ? source + offset : max(0, source + rowBytes - chunkBytes)
            // Safe: the preconditions keep the chunk inside the buffer's `length` bytes, since the buffer holds a chunk
            // and the rows end within it, and every byte is a valid UInt8. The callers read only after the GPU has
            // finished writing the buffer.
            let chunk = unsafe contents.loadUnaligned(fromByteOffset: chunkStart, as: SIMD64<UInt8>.self)
            if remaining >= chunkBytes {
                destinationRawBytes.storeBytes(of: chunk, toByteOffset: target + offset, as: SIMD64<UInt8>.self)
                offset += chunkBytes
            } else {
                for index in offset..<rowBytes {
                    destinationRawBytes.storeBytes(
                        of: chunk[source + index - chunkStart],
                        toByteOffset: target + index,
                        as: UInt8.self
                    )
                }
                offset = rowBytes
            }
        }
    }
}

// std::clamp(value, 0, alpha)
private func clampedToAlpha(_ value: Float, _ alpha: Float) -> Float {
    value < 0 ? 0 : (alpha < value ? alpha : value)
}

// The device, its queue and the two pipelines, made once on first use. They are nil if Metal is not available, as can
// happen in sandboxed processes, or if the shaders fail to compile.
private struct MeshGradientMetalState: Sendable {
    let device: any MTLDevice
    let commandQueue: any MTLCommandQueue
    let eightBitPipelineState: any MTLRenderPipelineState
    let floatPipelineState: any MTLRenderPipelineState

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsTextureSampleCount(sampleCount) else {
            return nil
        }
        let library: any MTLLibrary
        do {
            library = try device.makeLibrary(source: metalColorConversionShaderSource + meshGradientShaderSource, options: nil)
        } catch {
            logError("Failed to compile mesh gradient shaders: \(error.localizedDescription)")
            return nil
        }
        // Both pipelines are made before either is checked, so each one that fails logs.
        let eightBitPipelineState = makePipelineState(device, library, .rgba8Unorm)
        let floatPipelineState = makePipelineState(device, library, .rgba16Float)
        guard let eightBitPipelineState, let floatPipelineState, let commandQueue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue
        self.eightBitPipelineState = eightBitPipelineState
        self.floatPipelineState = floatPipelineState
    }
}

private let meshGradientMetalState = MeshGradientMetalState()

@_expose(Cxx)
func meshGradientMetalIsAvailable() -> Bool {
    meshGradientMetalState != nil
}

// What meshGradientMetalRender returns when the destination alone settles it, or nil when it has to draw: false for a
// pixel format it can't draw or a destination it can't fit, true when there is nothing to draw.
private func resultWithoutDrawing(
    _ pixelFormat: WebCore.PixelFormat,
    _ destinationBytesPerRow: UInt32,
    _ destinationByteCount: Int,
    _ width: Int32,
    _ height: Int32
) -> Bool? {
    if texturePixelFormat(pixelFormat) == nil {
        return false
    }

    if width <= 0 || height <= 0 {
        return true
    }

    // Unlike the CPU renderer, this can't draw past the maximum texture size, so a caller falls back to the CPU renderer.
    if width > maximumTextureDimension || height > maximumTextureDimension {
        return false
    }

    let bytesPerRow = Int(width) * bytesPerPixel(pixelFormat)
    if Int(destinationBytesPerRow) < bytesPerRow || destinationByteCount / Int(destinationBytesPerRow) < Int(height) {
        return false
    }
    return nil
}

// resultWithoutDrawing for the caller, which asks before it builds the triangles: 0 for false, 1 for true, 2 to draw.
@_expose(Cxx)
func meshGradientMetalPreflight(
    _ pixelFormat: WebCore.PixelFormat,
    _ destinationBytesPerRow: UInt32,
    _ destinationByteCount: Int,
    _ width: Int32,
    _ height: Int32
) -> Int32 {
    switch resultWithoutDrawing(pixelFormat, destinationBytesPerRow, destinationByteCount, width, height) {
    case false?: 0
    case true?: 1
    case nil: 2
    }
}

@_expose(Cxx)
func meshGradientMetalRender(
    _ colorConversion: borrowing WebCore.MetalColorConversionUniforms,
    _ pixelFormat: WebCore.PixelFormat,
    _ destinationBytesPerRow: UInt32,
    _ destinationRows: inout WebCore.MutablePixelBytes,
    _ width: Int32,
    _ height: Int32,
    _ backgroundRed: Float,
    _ backgroundGreen: Float,
    _ backgroundBlue: Float,
    _ backgroundAlpha: Float,
    _ vertices: borrowing WebCore.PixelBytes,
    _ controlValues: borrowing WebCore.PixelBytes,
    _ controlValuesMissingAlpha: borrowing WebCore.PixelBytes
) -> Bool {
    guard let state = meshGradientMetalState else {
        return false
    }
    let device = state.device
    let commandQueue = state.commandQueue
    let eightBitPipelineState = state.eightBitPipelineState
    let floatPipelineState = state.floatPipelineState

    // A `borrowing` parameter is not implicitly copyable, and the autoreleasepool closure below, which does not escape,
    // captures the uniforms by copy, so the copy is explicit.
    let colorConversion = copy colorConversion

    var destinationBytes: MutableSpan<UInt8> = destinationRows.mutableSpan()
    // The caller asked this before building the triangles, but the writes below rest on the answer, not on its word.
    if let result = resultWithoutDrawing(pixelFormat, destinationBytesPerRow, destinationBytes.count, width, height) {
        return result
    }
    guard let metalPixelFormat = texturePixelFormat(pixelFormat) else {
        return false
    }
    let bytesPerRow = Int(width) * bytesPerPixel(pixelFormat)

    let clampsToAlpha = pixelFormat == .RGBA8
    let vertexBytes: Span<UInt8> = vertices.span()
    let controlValueBytes: Span<UInt8> = controlValues.span()
    let controlValueMissingAlphaBytes: Span<UInt8> = controlValuesMissingAlpha.span()
    let hasPointsMissingAlpha = controlValueMissingAlphaBytes.count > 0

    return autoreleasepool { () -> Bool in
        guard let multisampledTexture = makeTexture(device, metalPixelFormat, width: Int(width), height: Int(height), samples: sampleCount),
            let texture = makeTexture(device, metalPixelFormat, width: Int(width), height: Int(height), samples: 1)
        else {
            return false
        }

        // Fill with the background color by clearing to it.
        var red = backgroundRed
        var green = backgroundGreen
        var blue = backgroundBlue
        if clampsToAlpha {
            red = clampedToAlpha(red, backgroundAlpha)
            green = clampedToAlpha(green, backgroundAlpha)
            blue = clampedToAlpha(blue, backgroundAlpha)
        }

        let renderPassDescriptor = MTLRenderPassDescriptor()
        renderPassDescriptor.colorAttachments[0].texture = multisampledTexture
        renderPassDescriptor.colorAttachments[0].resolveTexture = texture
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(red),
            green: Double(green),
            blue: Double(blue),
            alpha: Double(backgroundAlpha)
        )
        renderPassDescriptor.colorAttachments[0].storeAction = .multisampleResolve

        // Like the C++, which messaged these, a nil command buffer or encoder is not checked where it is made: encoding to
        // a missing encoder is skipped, and the missing command buffer's status, not completed, ends the render with false.
        let commandBuffer = commandQueue.makeCommandBuffer()
        let renderEncoder = commandBuffer?.makeRenderCommandEncoder(descriptor: renderPassDescriptor)

        // Draw the triangles. Triangles replace what is under them, and where a patch folds over itself the last one drawn
        // shows. Unlike the CPU renderer, they are multisampled, so the edges of the mesh are antialiased.
        if !vertexBytes.isEmpty {
            precondition(weightedColorStride == 2 * MemoryLayout<SIMD4<Float>>.stride)
            precondition(vertexBytes.count % vertexStride == 0 && controlValueBytes.count % weightedColorStride == 0)
            let vertexBuffer = makeSharedBuffer(device, copying: vertexBytes.bytes)

            let controlValueBuffer = makeSharedBuffer(device, copying: controlValueBytes.bytes)

            // The shader only reads the buffer for the points missing their alpha when there are some. Otherwise any buffer
            // will do there.
            let controlValueBufferMissingAlpha =
                hasPointsMissingAlpha
                ? makeSharedBuffer(device, copying: controlValueMissingAlphaBytes.bytes) : controlValueBuffer

            let viewportSizeBuffer = makeViewportSizeBuffer(device, SIMD2<Float>(Float(width), Float(height)))
            let meshUniformsBuffer = makeMeshUniformsBuffer(
                device,
                clampsToAlpha: clampsToAlpha,
                hasPointsMissingAlpha: hasPointsMissingAlpha
            )

            guard let vertexBuffer, let controlValueBuffer, let controlValueBufferMissingAlpha, let viewportSizeBuffer,
                let meshUniformsBuffer
            else {
                renderEncoder?.endEncoding()
                return false
            }

            if let renderEncoder {
                renderEncoder.setRenderPipelineState(metalPixelFormat == .rgba8Unorm ? eightBitPipelineState : floatPipelineState)
                renderEncoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
                renderEncoder.setVertexBuffer(viewportSizeBuffer, offset: 0, index: 1)
                renderEncoder.setFragmentBuffer(controlValueBuffer, offset: 0, index: 0)
                setColorConversion(renderEncoder, colorConversion)
                renderEncoder.setFragmentBuffer(meshUniformsBuffer, offset: 0, index: 2)
                renderEncoder.setFragmentBuffer(controlValueBufferMissingAlpha, offset: 0, index: 3)
                renderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexBytes.count / vertexStride)
            }
        }
        renderEncoder?.endEncoding()

        // Unlike the CPU renderer, which draws into the destination, this draws into a texture. Copy the texture into a
        // buffer the CPU can read, wait for the GPU, then copy the pixels to the destination.
        let byteLength = bytesPerRow * Int(height)
        guard let readbackBuffer = device.makeBuffer(length: max(byteLength, chunkBytes), options: .storageModeShared) else {
            return false
        }

        if let blitEncoder = commandBuffer?.makeBlitCommandEncoder() {
            blitEncoder.copy(
                from: texture,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOriginMake(0, 0, 0),
                sourceSize: MTLSizeMake(Int(width), Int(height), 1),
                to: readbackBuffer,
                destinationOffset: 0,
                destinationBytesPerRow: bytesPerRow,
                destinationBytesPerImage: byteLength
            )
            blitEncoder.endEncoding()
        }

        commandBuffer?.commit()
        commandBuffer?.waitUntilCompleted()
        if (commandBuffer?.status ?? .notEnqueued) != .completed {
            return false
        }

        copyRows(
            from: readbackBuffer,
            rows: Int(height),
            rowBytes: bytesPerRow,
            to: &destinationBytes,
            destinationBytesPerRow: Int(destinationBytesPerRow)
        )
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
