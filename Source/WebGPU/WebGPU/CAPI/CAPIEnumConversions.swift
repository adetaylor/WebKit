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
import WebGPU_Private.WebGPUCAPIBoundary
import WebGPU_Private.WebGPUCpp

// The enum and flag conversions between the C API (WebGPU.h) and the C++ API. fromAPI gives nil for a C API value
// that has no C++ API equivalent, such as the _Undefined values with no default and unknown values. A flag set
// crosses as the raw bits of the C++ API's OptionSet (`.fromRaw(bits)` builds it, `.toRaw()` reads it).

func fromAPI(_ value: WGPUAddressMode) -> WebGPU.AddressMode? {
    switch value {
    // _Undefined is the default.
    case WGPUAddressMode_Undefined:
        return .ClampToEdge
    case WGPUAddressMode_ClampToEdge:
        return .ClampToEdge
    case WGPUAddressMode_Repeat:
        return .Repeat
    case WGPUAddressMode_MirrorRepeat:
        return .MirrorRepeat
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUBlendFactor) -> WebGPU.BlendFactor? {
    switch value {
    case WGPUBlendFactor_Zero:
        return .Zero
    case WGPUBlendFactor_One:
        return .One
    case WGPUBlendFactor_Src:
        return .Src
    case WGPUBlendFactor_OneMinusSrc:
        return .OneMinusSrc
    case WGPUBlendFactor_SrcAlpha:
        return .SrcAlpha
    case WGPUBlendFactor_OneMinusSrcAlpha:
        return .OneMinusSrcAlpha
    case WGPUBlendFactor_Dst:
        return .Dst
    case WGPUBlendFactor_OneMinusDst:
        return .OneMinusDst
    case WGPUBlendFactor_DstAlpha:
        return .DstAlpha
    case WGPUBlendFactor_OneMinusDstAlpha:
        return .OneMinusDstAlpha
    case WGPUBlendFactor_SrcAlphaSaturated:
        return .SrcAlphaSaturated
    case WGPUBlendFactor_Constant:
        return .Constant
    case WGPUBlendFactor_OneMinusConstant:
        return .OneMinusConstant
    case WGPUBlendFactor_Src1:
        return .Src1
    case WGPUBlendFactor_OneMinusSrc1:
        return .OneMinusSrc1
    case WGPUBlendFactor_Src1Alpha:
        return .Src1Alpha
    case WGPUBlendFactor_OneMinusSrc1Alpha:
        return .OneMinusSrc1Alpha
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUBlendOperation) -> WebGPU.BlendOperation? {
    switch value {
    // _Undefined is the default.
    case WGPUBlendOperation_Undefined:
        return .Add
    case WGPUBlendOperation_Add:
        return .Add
    case WGPUBlendOperation_Subtract:
        return .Subtract
    case WGPUBlendOperation_ReverseSubtract:
        return .ReverseSubtract
    case WGPUBlendOperation_Min:
        return .Min
    case WGPUBlendOperation_Max:
        return .Max
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUBufferBindingType) -> WebGPU.BufferBindingType? {
    switch value {
    case WGPUBufferBindingType_Uniform:
        return .Uniform
    case WGPUBufferBindingType_Storage:
        return .Storage
    case WGPUBufferBindingType_ReadOnlyStorage:
        return .ReadOnlyStorage
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUCompareFunction) -> WebGPU.CompareFunction? {
    switch value {
    case WGPUCompareFunction_Never:
        return .Never
    case WGPUCompareFunction_Less:
        return .Less
    case WGPUCompareFunction_Equal:
        return .Equal
    case WGPUCompareFunction_LessEqual:
        return .LessEqual
    case WGPUCompareFunction_Greater:
        return .Greater
    case WGPUCompareFunction_NotEqual:
        return .NotEqual
    case WGPUCompareFunction_GreaterEqual:
        return .GreaterEqual
    case WGPUCompareFunction_Always:
        return .Always
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUCullMode) -> WebGPU.CullMode? {
    switch value {
    // _Undefined is the default.
    case WGPUCullMode_Undefined:
        return .None
    case WGPUCullMode_None:
        return .None
    case WGPUCullMode_Front:
        return .Front
    case WGPUCullMode_Back:
        return .Back
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUErrorFilter) -> WebGPU.ErrorFilter? {
    switch value {
    case WGPUErrorFilter_OutOfMemory:
        return .OutOfMemory
    case WGPUErrorFilter_Validation:
        return .Validation
    case WGPUErrorFilter_Internal:
        return .Internal
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUFeatureName) -> WebGPU.FeatureName? {
    switch value {
    case WGPUFeatureName_DepthClipControl:
        return .DepthClipControl
    case WGPUFeatureName_Depth32FloatStencil8:
        return .Depth32floatStencil8
    case WGPUFeatureName_TextureCompressionBC:
        return .TextureCompressionBc
    case WGPUFeatureName_TextureCompressionBCSliced3D:
        return .TextureCompressionBcSliced3d
    case WGPUFeatureName_TextureCompressionETC2:
        return .TextureCompressionEtc2
    case WGPUFeatureName_TextureCompressionASTC:
        return .TextureCompressionAstc
    case WGPUFeatureName_TextureCompressionASTCSliced3D:
        return .TextureCompressionAstcSliced3d
    case WGPUFeatureName_TimestampQuery:
        return .TimestampQuery
    case WGPUFeatureName_IndirectFirstInstance:
        return .IndirectFirstInstance
    case WGPUFeatureName_BGRA8UnormStorage:
        return .Bgra8unormStorage
    case WGPUFeatureName_ShaderF16:
        return .ShaderF16
    case WGPUFeatureName_RG11B10UfloatRenderable:
        return .Rg11b10ufloatRenderable
    case WGPUFeatureName_Float32Filterable:
        return .Float32Filterable
    case WGPUFeatureName_Float32Blendable:
        return .Float32Blendable
    case WGPUFeatureName_ClipDistances:
        return .ClipDistances
    case WGPUFeatureName_DualSourceBlending:
        return .DualSourceBlending
    case WGPUFeatureName_CoreFeaturesAndLimits:
        return .CoreFeaturesAndLimits
    case WGPUFeatureName_TextureFormatsTier1:
        return .TextureFormatsTier1
    case WGPUFeatureName_TextureFormatsTier2:
        return .TextureFormatsTier2
    case WGPUFeatureName_PrimitiveIndex:
        return .PrimitiveIndex
    case WGPUFeatureName_Subgroups:
        return .Subgroups
    case WGPUFeatureName_TextureComponentSwizzle:
        return .TextureComponentSwizzle
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUFilterMode) -> WebGPU.FilterMode? {
    switch value {
    // _Undefined is the default.
    case WGPUFilterMode_Undefined:
        return .Nearest
    case WGPUFilterMode_Nearest:
        return .Nearest
    case WGPUFilterMode_Linear:
        return .Linear
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUFrontFace) -> WebGPU.FrontFace? {
    switch value {
    // _Undefined is the default.
    case WGPUFrontFace_Undefined:
        return .CCW
    case WGPUFrontFace_CCW:
        return .CCW
    case WGPUFrontFace_CW:
        return .CW
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUIndexFormat) -> WebGPU.IndexFormat? {
    switch value {
    case WGPUIndexFormat_Uint16:
        return .Uint16
    case WGPUIndexFormat_Uint32:
        return .Uint32
    default:
        return nil
    }
}

func fromAPI(_ value: WGPULoadOp) -> WebGPU.LoadOp? {
    switch value {
    case WGPULoadOp_Load:
        return .Load
    case WGPULoadOp_Clear:
        return .Clear
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUMipmapFilterMode) -> WebGPU.MipmapFilterMode? {
    switch value {
    // _Undefined is the default.
    case WGPUMipmapFilterMode_Undefined:
        return .Nearest
    case WGPUMipmapFilterMode_Nearest:
        return .Nearest
    case WGPUMipmapFilterMode_Linear:
        return .Linear
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUPrimitiveTopology) -> WebGPU.PrimitiveTopology? {
    switch value {
    // _Undefined is the default.
    case WGPUPrimitiveTopology_Undefined:
        return .TriangleList
    case WGPUPrimitiveTopology_PointList:
        return .PointList
    case WGPUPrimitiveTopology_LineList:
        return .LineList
    case WGPUPrimitiveTopology_LineStrip:
        return .LineStrip
    case WGPUPrimitiveTopology_TriangleList:
        return .TriangleList
    case WGPUPrimitiveTopology_TriangleStrip:
        return .TriangleStrip
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUQueryType) -> WebGPU.QueryType? {
    switch value {
    case WGPUQueryType_Occlusion:
        return .Occlusion
    case WGPUQueryType_Timestamp:
        return .Timestamp
    default:
        return nil
    }
}

func toAPI(_ value: WebGPU.QueryType) -> WGPUQueryType {
    switch value {
    case .Occlusion:
        return WGPUQueryType_Occlusion
    case .Timestamp:
        return WGPUQueryType_Timestamp
    @unknown default: preconditionFailure("unknown WebGPU::QueryType")
    }
}

func fromAPI(_ value: WGPUSamplerBindingType) -> WebGPU.SamplerBindingType? {
    switch value {
    case WGPUSamplerBindingType_Filtering:
        return .Filtering
    case WGPUSamplerBindingType_NonFiltering:
        return .NonFiltering
    case WGPUSamplerBindingType_Comparison:
        return .Comparison
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUStencilOperation) -> WebGPU.StencilOperation? {
    switch value {
    // _Undefined is the default.
    case WGPUStencilOperation_Undefined:
        return .Keep
    case WGPUStencilOperation_Keep:
        return .Keep
    case WGPUStencilOperation_Zero:
        return .Zero
    case WGPUStencilOperation_Replace:
        return .Replace
    case WGPUStencilOperation_Invert:
        return .Invert
    case WGPUStencilOperation_IncrementClamp:
        return .IncrementClamp
    case WGPUStencilOperation_DecrementClamp:
        return .DecrementClamp
    case WGPUStencilOperation_IncrementWrap:
        return .IncrementWrap
    case WGPUStencilOperation_DecrementWrap:
        return .DecrementWrap
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUStorageTextureAccess) -> WebGPU.StorageTextureAccess? {
    switch value {
    case WGPUStorageTextureAccess_WriteOnly:
        return .WriteOnly
    case WGPUStorageTextureAccess_ReadOnly:
        return .ReadOnly
    case WGPUStorageTextureAccess_ReadWrite:
        return .ReadWrite
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUStoreOp) -> WebGPU.StoreOp? {
    switch value {
    case WGPUStoreOp_Store:
        return .Store
    case WGPUStoreOp_Discard:
        return .Discard
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUTextureAspect) -> WebGPU.TextureAspect? {
    switch value {
    // _Undefined is the default.
    case WGPUTextureAspect_Undefined:
        return .All
    case WGPUTextureAspect_All:
        return .All
    case WGPUTextureAspect_StencilOnly:
        return .StencilOnly
    case WGPUTextureAspect_DepthOnly:
        return .DepthOnly
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUTextureDimension) -> WebGPU.TextureDimension? {
    switch value {
    // _Undefined is the default.
    case WGPUTextureDimension_Undefined:
        return ._2d
    case WGPUTextureDimension_1D:
        return ._1d
    case WGPUTextureDimension_2D:
        return ._2d
    case WGPUTextureDimension_3D:
        return ._3d
    default:
        return nil
    }
}

func toAPI(_ value: WebGPU.TextureDimension) -> WGPUTextureDimension {
    switch value {
    case ._1d:
        return WGPUTextureDimension_1D
    case ._2d:
        return WGPUTextureDimension_2D
    case ._3d:
        return WGPUTextureDimension_3D
    @unknown default: preconditionFailure("unknown WebGPU::TextureDimension")
    }
}

func fromAPI(_ value: WGPUTextureFormat) -> WebGPU.TextureFormat? {
    switch value {
    case WGPUTextureFormat_R8Unorm:
        return .R8unorm
    case WGPUTextureFormat_R8Snorm:
        return .R8snorm
    case WGPUTextureFormat_R8Uint:
        return .R8uint
    case WGPUTextureFormat_R8Sint:
        return .R8sint
    case WGPUTextureFormat_R16Uint:
        return .R16uint
    case WGPUTextureFormat_R16Unorm:
        return .R16unorm
    case WGPUTextureFormat_R16Snorm:
        return .R16snorm
    case WGPUTextureFormat_RG16Unorm:
        return .Rg16unorm
    case WGPUTextureFormat_RG16Snorm:
        return .Rg16snorm
    case WGPUTextureFormat_RGBA16Unorm:
        return .Rgba16unorm
    case WGPUTextureFormat_RGBA16Snorm:
        return .Rgba16snorm
    case WGPUTextureFormat_R16Sint:
        return .R16sint
    case WGPUTextureFormat_R16Float:
        return .R16float
    case WGPUTextureFormat_RG8Unorm:
        return .Rg8unorm
    case WGPUTextureFormat_RG8Snorm:
        return .Rg8snorm
    case WGPUTextureFormat_RG8Uint:
        return .Rg8uint
    case WGPUTextureFormat_RG8Sint:
        return .Rg8sint
    case WGPUTextureFormat_R32Uint:
        return .R32uint
    case WGPUTextureFormat_R32Sint:
        return .R32sint
    case WGPUTextureFormat_R32Float:
        return .R32float
    case WGPUTextureFormat_RG16Uint:
        return .Rg16uint
    case WGPUTextureFormat_RG16Sint:
        return .Rg16sint
    case WGPUTextureFormat_RG16Float:
        return .Rg16float
    case WGPUTextureFormat_RGBA8Unorm:
        return .Rgba8unorm
    case WGPUTextureFormat_RGBA8UnormSrgb:
        return .Rgba8unormSRGB
    case WGPUTextureFormat_RGBA8Snorm:
        return .Rgba8snorm
    case WGPUTextureFormat_RGBA8Uint:
        return .Rgba8uint
    case WGPUTextureFormat_RGBA8Sint:
        return .Rgba8sint
    case WGPUTextureFormat_BGRA8Unorm:
        return .Bgra8unorm
    case WGPUTextureFormat_BGRA8UnormSrgb:
        return .Bgra8unormSRGB
    case WGPUTextureFormat_RGB9E5Ufloat:
        return .Rgb9e5ufloat
    case WGPUTextureFormat_RGB10A2Uint:
        return .Rgb10a2uint
    case WGPUTextureFormat_RGB10A2Unorm:
        return .Rgb10a2unorm
    case WGPUTextureFormat_RG11B10Ufloat:
        return .Rg11b10ufloat
    case WGPUTextureFormat_RG32Uint:
        return .Rg32uint
    case WGPUTextureFormat_RG32Sint:
        return .Rg32sint
    case WGPUTextureFormat_RG32Float:
        return .Rg32float
    case WGPUTextureFormat_RGBA16Uint:
        return .Rgba16uint
    case WGPUTextureFormat_RGBA16Sint:
        return .Rgba16sint
    case WGPUTextureFormat_RGBA16Float:
        return .Rgba16float
    case WGPUTextureFormat_RGBA32Uint:
        return .Rgba32uint
    case WGPUTextureFormat_RGBA32Sint:
        return .Rgba32sint
    case WGPUTextureFormat_RGBA32Float:
        return .Rgba32float
    case WGPUTextureFormat_Stencil8:
        return .Stencil8
    case WGPUTextureFormat_Depth16Unorm:
        return .Depth16unorm
    case WGPUTextureFormat_Depth24Plus:
        return .Depth24plus
    case WGPUTextureFormat_Depth24PlusStencil8:
        return .Depth24plusStencil8
    case WGPUTextureFormat_Depth32Float:
        return .Depth32float
    case WGPUTextureFormat_BC1RGBAUnorm:
        return .Bc1RgbaUnorm
    case WGPUTextureFormat_BC1RGBAUnormSrgb:
        return .Bc1RgbaUnormSRGB
    case WGPUTextureFormat_BC2RGBAUnorm:
        return .Bc2RgbaUnorm
    case WGPUTextureFormat_BC2RGBAUnormSrgb:
        return .Bc2RgbaUnormSRGB
    case WGPUTextureFormat_BC3RGBAUnorm:
        return .Bc3RgbaUnorm
    case WGPUTextureFormat_BC3RGBAUnormSrgb:
        return .Bc3RgbaUnormSRGB
    case WGPUTextureFormat_BC4RUnorm:
        return .Bc4RUnorm
    case WGPUTextureFormat_BC4RSnorm:
        return .Bc4RSnorm
    case WGPUTextureFormat_BC5RGUnorm:
        return .Bc5RgUnorm
    case WGPUTextureFormat_BC5RGSnorm:
        return .Bc5RgSnorm
    case WGPUTextureFormat_BC6HRGBUfloat:
        return .Bc6hRgbUfloat
    case WGPUTextureFormat_BC6HRGBFloat:
        return .Bc6hRgbFloat
    case WGPUTextureFormat_BC7RGBAUnorm:
        return .Bc7RgbaUnorm
    case WGPUTextureFormat_BC7RGBAUnormSrgb:
        return .Bc7RgbaUnormSRGB
    case WGPUTextureFormat_ETC2RGB8Unorm:
        return .Etc2Rgb8unorm
    case WGPUTextureFormat_ETC2RGB8UnormSrgb:
        return .Etc2Rgb8unormSRGB
    case WGPUTextureFormat_ETC2RGB8A1Unorm:
        return .Etc2Rgb8a1unorm
    case WGPUTextureFormat_ETC2RGB8A1UnormSrgb:
        return .Etc2Rgb8a1unormSRGB
    case WGPUTextureFormat_ETC2RGBA8Unorm:
        return .Etc2Rgba8unorm
    case WGPUTextureFormat_ETC2RGBA8UnormSrgb:
        return .Etc2Rgba8unormSRGB
    case WGPUTextureFormat_EACR11Unorm:
        return .EacR11unorm
    case WGPUTextureFormat_EACR11Snorm:
        return .EacR11snorm
    case WGPUTextureFormat_EACRG11Unorm:
        return .EacRg11unorm
    case WGPUTextureFormat_EACRG11Snorm:
        return .EacRg11snorm
    case WGPUTextureFormat_ASTC4x4Unorm:
        return .Astc4x4Unorm
    case WGPUTextureFormat_ASTC4x4UnormSrgb:
        return .Astc4x4UnormSRGB
    case WGPUTextureFormat_ASTC5x4Unorm:
        return .Astc5x4Unorm
    case WGPUTextureFormat_ASTC5x4UnormSrgb:
        return .Astc5x4UnormSRGB
    case WGPUTextureFormat_ASTC5x5Unorm:
        return .Astc5x5Unorm
    case WGPUTextureFormat_ASTC5x5UnormSrgb:
        return .Astc5x5UnormSRGB
    case WGPUTextureFormat_ASTC6x5Unorm:
        return .Astc6x5Unorm
    case WGPUTextureFormat_ASTC6x5UnormSrgb:
        return .Astc6x5UnormSRGB
    case WGPUTextureFormat_ASTC6x6Unorm:
        return .Astc6x6Unorm
    case WGPUTextureFormat_ASTC6x6UnormSrgb:
        return .Astc6x6UnormSRGB
    case WGPUTextureFormat_ASTC8x5Unorm:
        return .Astc8x5Unorm
    case WGPUTextureFormat_ASTC8x5UnormSrgb:
        return .Astc8x5UnormSRGB
    case WGPUTextureFormat_ASTC8x6Unorm:
        return .Astc8x6Unorm
    case WGPUTextureFormat_ASTC8x6UnormSrgb:
        return .Astc8x6UnormSRGB
    case WGPUTextureFormat_ASTC8x8Unorm:
        return .Astc8x8Unorm
    case WGPUTextureFormat_ASTC8x8UnormSrgb:
        return .Astc8x8UnormSRGB
    case WGPUTextureFormat_ASTC10x5Unorm:
        return .Astc10x5Unorm
    case WGPUTextureFormat_ASTC10x5UnormSrgb:
        return .Astc10x5UnormSRGB
    case WGPUTextureFormat_ASTC10x6Unorm:
        return .Astc10x6Unorm
    case WGPUTextureFormat_ASTC10x6UnormSrgb:
        return .Astc10x6UnormSRGB
    case WGPUTextureFormat_ASTC10x8Unorm:
        return .Astc10x8Unorm
    case WGPUTextureFormat_ASTC10x8UnormSrgb:
        return .Astc10x8UnormSRGB
    case WGPUTextureFormat_ASTC10x10Unorm:
        return .Astc10x10Unorm
    case WGPUTextureFormat_ASTC10x10UnormSrgb:
        return .Astc10x10UnormSRGB
    case WGPUTextureFormat_ASTC12x10Unorm:
        return .Astc12x10Unorm
    case WGPUTextureFormat_ASTC12x10UnormSrgb:
        return .Astc12x10UnormSRGB
    case WGPUTextureFormat_ASTC12x12Unorm:
        return .Astc12x12Unorm
    case WGPUTextureFormat_ASTC12x12UnormSrgb:
        return .Astc12x12UnormSRGB
    case WGPUTextureFormat_Depth32FloatStencil8:
        return .Depth32floatStencil8
    default:
        return nil
    }
}

func toAPI(_ value: WebGPU.TextureFormat) -> WGPUTextureFormat {
    switch value {
    case .R8unorm:
        return WGPUTextureFormat_R8Unorm
    case .R8snorm:
        return WGPUTextureFormat_R8Snorm
    case .R8uint:
        return WGPUTextureFormat_R8Uint
    case .R8sint:
        return WGPUTextureFormat_R8Sint
    case .R16uint:
        return WGPUTextureFormat_R16Uint
    case .R16unorm:
        return WGPUTextureFormat_R16Unorm
    case .R16snorm:
        return WGPUTextureFormat_R16Snorm
    case .Rg16unorm:
        return WGPUTextureFormat_RG16Unorm
    case .Rg16snorm:
        return WGPUTextureFormat_RG16Snorm
    case .Rgba16unorm:
        return WGPUTextureFormat_RGBA16Unorm
    case .Rgba16snorm:
        return WGPUTextureFormat_RGBA16Snorm
    case .R16sint:
        return WGPUTextureFormat_R16Sint
    case .R16float:
        return WGPUTextureFormat_R16Float
    case .Rg8unorm:
        return WGPUTextureFormat_RG8Unorm
    case .Rg8snorm:
        return WGPUTextureFormat_RG8Snorm
    case .Rg8uint:
        return WGPUTextureFormat_RG8Uint
    case .Rg8sint:
        return WGPUTextureFormat_RG8Sint
    case .R32uint:
        return WGPUTextureFormat_R32Uint
    case .R32sint:
        return WGPUTextureFormat_R32Sint
    case .R32float:
        return WGPUTextureFormat_R32Float
    case .Rg16uint:
        return WGPUTextureFormat_RG16Uint
    case .Rg16sint:
        return WGPUTextureFormat_RG16Sint
    case .Rg16float:
        return WGPUTextureFormat_RG16Float
    case .Rgba8unorm:
        return WGPUTextureFormat_RGBA8Unorm
    case .Rgba8unormSRGB:
        return WGPUTextureFormat_RGBA8UnormSrgb
    case .Rgba8snorm:
        return WGPUTextureFormat_RGBA8Snorm
    case .Rgba8uint:
        return WGPUTextureFormat_RGBA8Uint
    case .Rgba8sint:
        return WGPUTextureFormat_RGBA8Sint
    case .Bgra8unorm:
        return WGPUTextureFormat_BGRA8Unorm
    case .Bgra8unormSRGB:
        return WGPUTextureFormat_BGRA8UnormSrgb
    case .Rgb9e5ufloat:
        return WGPUTextureFormat_RGB9E5Ufloat
    case .Rgb10a2uint:
        return WGPUTextureFormat_RGB10A2Uint
    case .Rgb10a2unorm:
        return WGPUTextureFormat_RGB10A2Unorm
    case .Rg11b10ufloat:
        return WGPUTextureFormat_RG11B10Ufloat
    case .Rg32uint:
        return WGPUTextureFormat_RG32Uint
    case .Rg32sint:
        return WGPUTextureFormat_RG32Sint
    case .Rg32float:
        return WGPUTextureFormat_RG32Float
    case .Rgba16uint:
        return WGPUTextureFormat_RGBA16Uint
    case .Rgba16sint:
        return WGPUTextureFormat_RGBA16Sint
    case .Rgba16float:
        return WGPUTextureFormat_RGBA16Float
    case .Rgba32uint:
        return WGPUTextureFormat_RGBA32Uint
    case .Rgba32sint:
        return WGPUTextureFormat_RGBA32Sint
    case .Rgba32float:
        return WGPUTextureFormat_RGBA32Float
    case .Stencil8:
        return WGPUTextureFormat_Stencil8
    case .Depth16unorm:
        return WGPUTextureFormat_Depth16Unorm
    case .Depth24plus:
        return WGPUTextureFormat_Depth24Plus
    case .Depth24plusStencil8:
        return WGPUTextureFormat_Depth24PlusStencil8
    case .Depth32float:
        return WGPUTextureFormat_Depth32Float
    case .Bc1RgbaUnorm:
        return WGPUTextureFormat_BC1RGBAUnorm
    case .Bc1RgbaUnormSRGB:
        return WGPUTextureFormat_BC1RGBAUnormSrgb
    case .Bc2RgbaUnorm:
        return WGPUTextureFormat_BC2RGBAUnorm
    case .Bc2RgbaUnormSRGB:
        return WGPUTextureFormat_BC2RGBAUnormSrgb
    case .Bc3RgbaUnorm:
        return WGPUTextureFormat_BC3RGBAUnorm
    case .Bc3RgbaUnormSRGB:
        return WGPUTextureFormat_BC3RGBAUnormSrgb
    case .Bc4RUnorm:
        return WGPUTextureFormat_BC4RUnorm
    case .Bc4RSnorm:
        return WGPUTextureFormat_BC4RSnorm
    case .Bc5RgUnorm:
        return WGPUTextureFormat_BC5RGUnorm
    case .Bc5RgSnorm:
        return WGPUTextureFormat_BC5RGSnorm
    case .Bc6hRgbUfloat:
        return WGPUTextureFormat_BC6HRGBUfloat
    case .Bc6hRgbFloat:
        return WGPUTextureFormat_BC6HRGBFloat
    case .Bc7RgbaUnorm:
        return WGPUTextureFormat_BC7RGBAUnorm
    case .Bc7RgbaUnormSRGB:
        return WGPUTextureFormat_BC7RGBAUnormSrgb
    case .Etc2Rgb8unorm:
        return WGPUTextureFormat_ETC2RGB8Unorm
    case .Etc2Rgb8unormSRGB:
        return WGPUTextureFormat_ETC2RGB8UnormSrgb
    case .Etc2Rgb8a1unorm:
        return WGPUTextureFormat_ETC2RGB8A1Unorm
    case .Etc2Rgb8a1unormSRGB:
        return WGPUTextureFormat_ETC2RGB8A1UnormSrgb
    case .Etc2Rgba8unorm:
        return WGPUTextureFormat_ETC2RGBA8Unorm
    case .Etc2Rgba8unormSRGB:
        return WGPUTextureFormat_ETC2RGBA8UnormSrgb
    case .EacR11unorm:
        return WGPUTextureFormat_EACR11Unorm
    case .EacR11snorm:
        return WGPUTextureFormat_EACR11Snorm
    case .EacRg11unorm:
        return WGPUTextureFormat_EACRG11Unorm
    case .EacRg11snorm:
        return WGPUTextureFormat_EACRG11Snorm
    case .Astc4x4Unorm:
        return WGPUTextureFormat_ASTC4x4Unorm
    case .Astc4x4UnormSRGB:
        return WGPUTextureFormat_ASTC4x4UnormSrgb
    case .Astc5x4Unorm:
        return WGPUTextureFormat_ASTC5x4Unorm
    case .Astc5x4UnormSRGB:
        return WGPUTextureFormat_ASTC5x4UnormSrgb
    case .Astc5x5Unorm:
        return WGPUTextureFormat_ASTC5x5Unorm
    case .Astc5x5UnormSRGB:
        return WGPUTextureFormat_ASTC5x5UnormSrgb
    case .Astc6x5Unorm:
        return WGPUTextureFormat_ASTC6x5Unorm
    case .Astc6x5UnormSRGB:
        return WGPUTextureFormat_ASTC6x5UnormSrgb
    case .Astc6x6Unorm:
        return WGPUTextureFormat_ASTC6x6Unorm
    case .Astc6x6UnormSRGB:
        return WGPUTextureFormat_ASTC6x6UnormSrgb
    case .Astc8x5Unorm:
        return WGPUTextureFormat_ASTC8x5Unorm
    case .Astc8x5UnormSRGB:
        return WGPUTextureFormat_ASTC8x5UnormSrgb
    case .Astc8x6Unorm:
        return WGPUTextureFormat_ASTC8x6Unorm
    case .Astc8x6UnormSRGB:
        return WGPUTextureFormat_ASTC8x6UnormSrgb
    case .Astc8x8Unorm:
        return WGPUTextureFormat_ASTC8x8Unorm
    case .Astc8x8UnormSRGB:
        return WGPUTextureFormat_ASTC8x8UnormSrgb
    case .Astc10x5Unorm:
        return WGPUTextureFormat_ASTC10x5Unorm
    case .Astc10x5UnormSRGB:
        return WGPUTextureFormat_ASTC10x5UnormSrgb
    case .Astc10x6Unorm:
        return WGPUTextureFormat_ASTC10x6Unorm
    case .Astc10x6UnormSRGB:
        return WGPUTextureFormat_ASTC10x6UnormSrgb
    case .Astc10x8Unorm:
        return WGPUTextureFormat_ASTC10x8Unorm
    case .Astc10x8UnormSRGB:
        return WGPUTextureFormat_ASTC10x8UnormSrgb
    case .Astc10x10Unorm:
        return WGPUTextureFormat_ASTC10x10Unorm
    case .Astc10x10UnormSRGB:
        return WGPUTextureFormat_ASTC10x10UnormSrgb
    case .Astc12x10Unorm:
        return WGPUTextureFormat_ASTC12x10Unorm
    case .Astc12x10UnormSRGB:
        return WGPUTextureFormat_ASTC12x10UnormSrgb
    case .Astc12x12Unorm:
        return WGPUTextureFormat_ASTC12x12Unorm
    case .Astc12x12UnormSRGB:
        return WGPUTextureFormat_ASTC12x12UnormSrgb
    case .Depth32floatStencil8:
        return WGPUTextureFormat_Depth32FloatStencil8
    @unknown default: preconditionFailure("unknown WebGPU::TextureFormat")
    }
}

func fromAPI(_ value: WGPUTextureSampleType) -> WebGPU.TextureSampleType? {
    switch value {
    case WGPUTextureSampleType_Float:
        return .Float
    case WGPUTextureSampleType_UnfilterableFloat:
        return .UnfilterableFloat
    case WGPUTextureSampleType_Depth:
        return .Depth
    case WGPUTextureSampleType_Sint:
        return .Sint
    case WGPUTextureSampleType_Uint:
        return .Uint
    default:
        return nil
    }
}

func fromAPI(_ value: WGPUTextureViewDimension) -> WebGPU.TextureViewDimension? {
    switch value {
    case WGPUTextureViewDimension_1D:
        return ._1d
    case WGPUTextureViewDimension_2D:
        return ._2d
    case WGPUTextureViewDimension_2DArray:
        return ._2dArray
    case WGPUTextureViewDimension_Cube:
        return .Cube
    case WGPUTextureViewDimension_CubeArray:
        return .CubeArray
    case WGPUTextureViewDimension_3D:
        return ._3d
    default:
        return nil
    }
}

// The flags as the raw bits of the OptionSet. A bit that is not a flag gives nil.
func colorWriteFromAPI(_ value: WGPUColorWriteMask) -> UInt8? {
    var rest = value
    var bits: UInt8 = 0
    if rest & WGPUColorWriteMask_Red != 0 {
        bits |= WebGPU.ColorWrite.Red.rawValue
        rest &= ~WGPUColorWriteMask_Red
    }
    if rest & WGPUColorWriteMask_Green != 0 {
        bits |= WebGPU.ColorWrite.Green.rawValue
        rest &= ~WGPUColorWriteMask_Green
    }
    if rest & WGPUColorWriteMask_Blue != 0 {
        bits |= WebGPU.ColorWrite.Blue.rawValue
        rest &= ~WGPUColorWriteMask_Blue
    }
    if rest & WGPUColorWriteMask_Alpha != 0 {
        bits |= WebGPU.ColorWrite.Alpha.rawValue
        rest &= ~WGPUColorWriteMask_Alpha
    }
    return rest == 0 ? bits : nil
}

// The flags as the raw bits of the OptionSet. A bit that is not a flag gives nil.
func shaderStageFromAPI(_ value: WGPUShaderStage) -> UInt8? {
    var rest = value
    var bits: UInt8 = 0
    if rest & WGPUShaderStage_Vertex != 0 {
        bits |= WebGPU.ShaderStage.Vertex.rawValue
        rest &= ~WGPUShaderStage_Vertex
    }
    if rest & WGPUShaderStage_Fragment != 0 {
        bits |= WebGPU.ShaderStage.Fragment.rawValue
        rest &= ~WGPUShaderStage_Fragment
    }
    if rest & WGPUShaderStage_Compute != 0 {
        bits |= WebGPU.ShaderStage.Compute.rawValue
        rest &= ~WGPUShaderStage_Compute
    }
    return rest == 0 ? bits : nil
}

// The flags as the raw bits of the OptionSet. A bit that is not a flag gives nil.
func textureUsageFromAPI(_ value: WGPUTextureUsage) -> UInt8? {
    var rest = value
    var bits: UInt8 = 0
    if rest & WGPUTextureUsage_CopySrc != 0 {
        bits |= WebGPU.TextureUsage.CopySource.rawValue
        rest &= ~WGPUTextureUsage_CopySrc
    }
    if rest & WGPUTextureUsage_CopyDst != 0 {
        bits |= WebGPU.TextureUsage.CopyDestination.rawValue
        rest &= ~WGPUTextureUsage_CopyDst
    }
    if rest & WGPUTextureUsage_TextureBinding != 0 {
        bits |= WebGPU.TextureUsage.TextureBinding.rawValue
        rest &= ~WGPUTextureUsage_TextureBinding
    }
    if rest & WGPUTextureUsage_StorageBinding != 0 {
        bits |= WebGPU.TextureUsage.StorageBinding.rawValue
        rest &= ~WGPUTextureUsage_StorageBinding
    }
    if rest & WGPUTextureUsage_RenderAttachment != 0 {
        bits |= WebGPU.TextureUsage.RenderAttachment.rawValue
        rest &= ~WGPUTextureUsage_RenderAttachment
    }
    if rest & WGPUTextureUsage_TransientAttachment != 0 {
        bits |= WebGPU.TextureUsage.Transient.rawValue
        rest &= ~WGPUTextureUsage_TransientAttachment
    }
    return rest == 0 ? bits : nil
}

// The flags from the raw bits of the OptionSet.
func bufferUsageToAPI(_ value: UInt16) -> WGPUBufferUsage {
    var result: WGPUBufferUsage = 0
    if value & WebGPU.BufferUsage.MapRead.rawValue != 0 {
        result |= WGPUBufferUsage_MapRead
    }
    if value & WebGPU.BufferUsage.MapWrite.rawValue != 0 {
        result |= WGPUBufferUsage_MapWrite
    }
    if value & WebGPU.BufferUsage.CopySource.rawValue != 0 {
        result |= WGPUBufferUsage_CopySrc
    }
    if value & WebGPU.BufferUsage.CopyDestination.rawValue != 0 {
        result |= WGPUBufferUsage_CopyDst
    }
    if value & WebGPU.BufferUsage.Index.rawValue != 0 {
        result |= WGPUBufferUsage_Index
    }
    if value & WebGPU.BufferUsage.Vertex.rawValue != 0 {
        result |= WGPUBufferUsage_Vertex
    }
    if value & WebGPU.BufferUsage.Uniform.rawValue != 0 {
        result |= WGPUBufferUsage_Uniform
    }
    if value & WebGPU.BufferUsage.Storage.rawValue != 0 {
        result |= WGPUBufferUsage_Storage
    }
    if value & WebGPU.BufferUsage.Indirect.rawValue != 0 {
        result |= WGPUBufferUsage_Indirect
    }
    if value & WebGPU.BufferUsage.QueryResolve.rawValue != 0 {
        result |= WGPUBufferUsage_QueryResolve
    }
    return result
}

// The flags from the raw bits of the OptionSet.
func textureUsageToAPI(_ value: UInt8) -> WGPUTextureUsage {
    var result: WGPUTextureUsage = 0
    if value & WebGPU.TextureUsage.CopySource.rawValue != 0 {
        result |= WGPUTextureUsage_CopySrc
    }
    if value & WebGPU.TextureUsage.CopyDestination.rawValue != 0 {
        result |= WGPUTextureUsage_CopyDst
    }
    if value & WebGPU.TextureUsage.TextureBinding.rawValue != 0 {
        result |= WGPUTextureUsage_TextureBinding
    }
    if value & WebGPU.TextureUsage.StorageBinding.rawValue != 0 {
        result |= WGPUTextureUsage_StorageBinding
    }
    if value & WebGPU.TextureUsage.RenderAttachment.rawValue != 0 {
        result |= WGPUTextureUsage_RenderAttachment
    }
    if value & WebGPU.TextureUsage.Transient.rawValue != 0 {
        result |= WGPUTextureUsage_TransientAttachment
    }
    return result
}
