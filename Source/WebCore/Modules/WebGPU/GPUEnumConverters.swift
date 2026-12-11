// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.GPUAddressMode
internal import WebCore_Private.Core.GPUBlendFactor
internal import WebCore_Private.Core.GPUBlendOperation
internal import WebCore_Private.Core.GPUBufferBindingType
internal import WebCore_Private.Core.GPUBufferUsage
internal import WebCore_Private.Core.GPUCanvasAlphaMode
internal import WebCore_Private.Core.GPUCanvasToneMappingMode
internal import WebCore_Private.Core.GPUColorWrite
internal import WebCore_Private.Core.GPUCompareFunction
internal import WebCore_Private.Core.GPUCullMode
internal import WebCore_Private.Core.GPUErrorFilter
internal import WebCore_Private.Core.GPUFilterMode
internal import WebCore_Private.Core.GPUFrontFace
internal import WebCore_Private.Core.GPULoadOp
internal import WebCore_Private.Core.GPUMapMode
internal import WebCore_Private.Core.GPUMipmapFilterMode
internal import WebCore_Private.Core.GPUPowerPreference
internal import WebCore_Private.Core.GPUPrimitiveTopology
internal import WebCore_Private.Core.GPUQueryType
internal import WebCore_Private.Core.GPUSamplerBindingType
internal import WebCore_Private.Core.GPUShaderStage
internal import WebCore_Private.Core.GPUStencilOperation
internal import WebCore_Private.Core.GPUStorageTextureAccess
internal import WebCore_Private.Core.GPUStoreOp
internal import WebCore_Private.Core.GPUTextureAspect
internal import WebCore_Private.Core.GPUTextureDimension
internal import WebCore_Private.Core.GPUTextureFormat
internal import WebCore_Private.Core.GPUTextureSampleType
internal import WebCore_Private.Core.GPUTextureUsage
internal import WebCore_Private.Core.GPUTextureViewDescriptor
internal import WebCore_Private.Core.GPUTextureViewDimension
internal import WebCore_Private.Core.GPUVertexStepMode
internal import WebCore_Private.Core.WebGPUCppAPI
internal import WebCore_Private.Core.WebGPUPredefinedColorSpace
internal import wtf

extension WebCore {
    static func convertToBacking(_ addressMode: WebCore.GPUAddressMode) -> WebGPU.AddressMode {
        switch addressMode {
        case .ClampToEdge:
            return .ClampToEdge
        case .Repeat:
            return .Repeat
        case .MirrorRepeat:
            return .MirrorRepeat
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ blendFactor: WebCore.GPUBlendFactor) -> WebGPU.BlendFactor {
        switch blendFactor {
        case .Zero:
            return .Zero
        case .One:
            return .One
        case .Src:
            return .Src
        case .OneMinusSrc:
            return .OneMinusSrc
        case .SrcAlpha:
            return .SrcAlpha
        case .OneMinusSrcAlpha:
            return .OneMinusSrcAlpha
        case .Dst:
            return .Dst
        case .OneMinusDst:
            return .OneMinusDst
        case .DstAlpha:
            return .DstAlpha
        case .OneMinusDstAlpha:
            return .OneMinusDstAlpha
        case .SrcAlphaSaturated:
            return .SrcAlphaSaturated
        case .Constant:
            return .Constant
        case .OneMinusConstant:
            return .OneMinusConstant
        case .Src1:
            return .Src1
        case .OneMinusSrc1:
            return .OneMinusSrc1
        case .Src1Alpha:
            return .Src1Alpha
        case .OneMinusSrc1Alpha:
            return .OneMinusSrc1Alpha
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ blendOperation: WebCore.GPUBlendOperation) -> WebGPU.BlendOperation {
        switch blendOperation {
        case .Add:
            return .Add
        case .Subtract:
            return .Subtract
        case .ReverseSubtract:
            return .ReverseSubtract
        case .Min:
            return .Min
        case .Max:
            return .Max
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ bufferBindingType: WebCore.GPUBufferBindingType) -> WebGPU.BufferBindingType {
        switch bufferBindingType {
        case .Uniform:
            return .Uniform
        case .Storage:
            return .Storage
        case .ReadOnlyStorage:
            return .ReadOnlyStorage
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ canvasCompositingAlphaMode: WebCore.GPUCanvasAlphaMode) -> WebGPU.CanvasAlphaMode {
        switch canvasCompositingAlphaMode {
        case .Opaque:
            return .Opaque
        case .Premultiplied:
            return .Premultiplied
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ canvasToneMappingMode: WebCore.GPUCanvasToneMappingMode) -> WebGPU.CanvasToneMappingMode {
        switch canvasToneMappingMode {
        case .Standard:
            return .Standard
        case .Extended:
            return .Extended
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ compareFunction: WebCore.GPUCompareFunction) -> WebGPU.CompareFunction {
        switch compareFunction {
        case .Never:
            return .Never
        case .Less:
            return .Less
        case .Equal:
            return .Equal
        case .LessEqual:
            return .LessEqual
        case .Greater:
            return .Greater
        case .NotEqual:
            return .NotEqual
        case .GreaterEqual:
            return .GreaterEqual
        case .Always:
            return .Always
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ cullMode: WebCore.GPUCullMode) -> WebGPU.CullMode {
        switch cullMode {
        case .None:
            return .None
        case .Front:
            return .Front
        case .Back:
            return .Back
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ errorFilter: WebCore.GPUErrorFilter) -> WebGPU.ErrorFilter {
        switch errorFilter {
        case .OutOfMemory:
            return .OutOfMemory
        case .Validation:
            return .Validation
        case .Internal:
            return .Internal
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ filterMode: WebCore.GPUFilterMode) -> WebGPU.FilterMode {
        switch filterMode {
        case .Nearest:
            return .Nearest
        case .Linear:
            return .Linear
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ frontFace: WebCore.GPUFrontFace) -> WebGPU.FrontFace {
        switch frontFace {
        case .Ccw:
            return .CCW
        case .Cw:
            return .CW
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ filterMode: WebCore.GPUMipmapFilterMode) -> WebGPU.MipmapFilterMode {
        switch filterMode {
        case .Nearest:
            return .Nearest
        case .Linear:
            return .Linear
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ powerPreference: WebCore.GPUPowerPreference) -> WebGPU.PowerPreference {
        switch powerPreference {
        case .LowPower:
            return .LowPower
        case .HighPerformance:
            return .HighPerformance
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ primitiveTopology: WebCore.GPUPrimitiveTopology) -> WebGPU.PrimitiveTopology {
        switch primitiveTopology {
        case .PointList:
            return .PointList
        case .LineList:
            return .LineList
        case .LineStrip:
            return .LineStrip
        case .TriangleList:
            return .TriangleList
        case .TriangleStrip:
            return .TriangleStrip
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ queryType: WebCore.GPUQueryType) -> WebGPU.QueryType {
        switch queryType {
        case .Occlusion:
            return .Occlusion
        case .Timestamp:
            return .Timestamp
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ samplerBindingType: WebCore.GPUSamplerBindingType) -> WebGPU.SamplerBindingType {
        switch samplerBindingType {
        case .Filtering:
            return .Filtering
        case .NonFiltering:
            return .NonFiltering
        case .Comparison:
            return .Comparison
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ stencilOperation: WebCore.GPUStencilOperation) -> WebGPU.StencilOperation {
        switch stencilOperation {
        case .Keep:
            return .Keep
        case .Zero:
            return .Zero
        case .Replace:
            return .Replace
        case .Invert:
            return .Invert
        case .IncrementClamp:
            return .IncrementClamp
        case .DecrementClamp:
            return .DecrementClamp
        case .IncrementWrap:
            return .IncrementWrap
        case .DecrementWrap:
            return .DecrementWrap
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ storageTextureAccess: WebCore.GPUStorageTextureAccess) -> WebGPU.StorageTextureAccess {
        switch storageTextureAccess {
        case .WriteOnly:
            return .WriteOnly
        case .ReadOnly:
            return .ReadOnly
        case .ReadWrite:
            return .ReadWrite
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ textureDimension: WebCore.GPUTextureDimension) -> WebGPU.TextureDimension {
        switch textureDimension {
        case ._1d:
            return ._1d
        case ._2d:
            return ._2d
        case ._3d:
            return ._3d
        @unknown default:
            fatalError()
        }
    }

    static func convertToBacking(_ textureSampleType: WebCore.GPUTextureSampleType) -> WebGPU.TextureSampleType {
        switch textureSampleType {
        case .Float:
            return .Float
        case .UnfilterableFloat:
            return .UnfilterableFloat
        case .Depth:
            return .Depth
        case .Sint:
            return .Sint
        case .Uint:
            return .Uint
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ textureViewDimension: WebCore.GPUTextureViewDimension) -> WebGPU.TextureViewDimension {
        switch textureViewDimension {
        case ._1d:
            return ._1d
        case ._2d:
            return ._2d
        case ._2dArray:
            return ._2dArray
        case .Cube:
            return .Cube
        case .CubeArray:
            return .CubeArray
        case ._3d:
            return ._3d
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ vertexStepMode: WebCore.GPUVertexStepMode) -> WebGPU.VertexStepMode {
        switch vertexStepMode {
        case .Vertex:
            return .Vertex
        case .Instance:
            return .Instance
        @unknown default:
            fatalError()
        }
    }

    // The flag converters keep the bits both sides define: the static_asserts in the GPU flag headers (GPUBufferUsage.h and its siblings) check that the values match.
    @cxx
    @implementation
    static func convertBufferUsageFlagsToBacking(_ flags: UInt32) -> WebCore.GPUBufferUsageOptionSet {
        typealias Usage = WebGPU.BufferUsage
        let known = UInt32(
            Usage.MapRead.rawValue | Usage.MapWrite.rawValue | Usage.CopySource.rawValue | Usage.CopyDestination.rawValue
                | Usage.Index.rawValue | Usage.Vertex.rawValue | Usage.Uniform.rawValue | Usage.Storage.rawValue | Usage.Indirect.rawValue
                | Usage.QueryResolve.rawValue
        )
        var raw = UInt16(flags & known)
        if flags & ~known != 0 {
            raw |= Usage.Invalid.rawValue
        }
        return .fromRaw(raw)
    }

    @cxx
    @implementation
    static func convertMapModeFlagsToBacking(_ flags: UInt32) -> WebCore.GPUMapModeOptionSet {
        let known = UInt32(WebGPU.MapMode.Read.rawValue | WebGPU.MapMode.Write.rawValue)
        return .fromRaw(UInt8(flags & known))
    }

    @cxx
    @implementation
    static func convertShaderStageFlagsToBacking(_ flags: UInt32) -> WebCore.GPUShaderStageOptionSet {
        typealias Stage = WebGPU.ShaderStage
        let known = UInt32(Stage.Vertex.rawValue | Stage.Fragment.rawValue | Stage.Compute.rawValue)
        return .fromRaw(UInt8(flags & known))
    }

    @cxx
    @implementation
    static func convertTextureUsageFlagsToBacking(_ flags: UInt32) -> WebCore.GPUTextureUsageOptionSet {
        typealias Usage = WebGPU.TextureUsage
        let known = UInt32(
            Usage.CopySource.rawValue | Usage.CopyDestination.rawValue | Usage.TextureBinding.rawValue | Usage.StorageBinding.rawValue
                | Usage.RenderAttachment.rawValue | Usage.Transient.rawValue
        )
        var raw = UInt8(flags & known)
        if flags & ~known != 0 {
            raw |= Usage.Invalid.rawValue
        }
        return .fromRaw(raw)
    }

    @cxx
    @implementation
    static func convertToBacking(_ loadOp: WebCore.GPULoadOp) -> WebGPU.LoadOp {
        switch loadOp {
        case .Load:
            return .Load
        case .Clear:
            return .Clear
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ storeOp: WebCore.GPUStoreOp) -> WebGPU.StoreOp {
        switch storeOp {
        case .Store:
            return .Store
        case .Discard:
            return .Discard
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertToBacking(_ textureAspect: WebCore.GPUTextureAspect) -> WebGPU.TextureAspect {
        switch textureAspect {
        case .All:
            return .All
        case .StencilOnly:
            return .StencilOnly
        case .DepthOnly:
            return .DepthOnly
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    static func convertSwizzleComponentToBacking(_ component: UInt16) -> WebCore.OptionalWebGPUComponentSwizzle {
        switch component {
        case UInt16(UInt8(ascii: "r")):
            return .init(WebGPU.ComponentSwizzle.R)
        case UInt16(UInt8(ascii: "g")):
            return .init(WebGPU.ComponentSwizzle.G)
        case UInt16(UInt8(ascii: "b")):
            return .init(WebGPU.ComponentSwizzle.B)
        case UInt16(UInt8(ascii: "a")):
            return .init(WebGPU.ComponentSwizzle.A)
        case UInt16(UInt8(ascii: "0")):
            return .init(WebGPU.ComponentSwizzle.Zero)
        case UInt16(UInt8(ascii: "1")):
            return .init(WebGPU.ComponentSwizzle.One)
        default:
            return WebCore.OptionalWebGPUComponentSwizzle()
        }
    }

    @cxx
    @implementation
    static func convertToWebGPU(_ colorSpace: WebCore.PredefinedColorSpace) -> WebGPU.PredefinedColorSpace {
        switch colorSpace {
        case .SRGB:
            return .SRGB
        case .SRGBLinear:
            return .SRGBLinear
        #if ENABLE_PREDEFINED_COLOR_SPACE_DISPLAY_P3
        case .DisplayP3:
            return .DisplayP3
        case .DisplayP3Linear:
            return .DisplayP3Linear
        #endif
        @unknown default:
            return .SRGB
        }
    }
}
