/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if !__has_feature(objc_arc)
#error This header requires ARC. Include it only from files compiled with -fobjc-arc.
#endif

#import "CAPIConversions.h"
#import <WebGPU/WebGPU.h>
#import <WebGPU/WebGPUCpp.h>
#import <algorithm>
#import <optional>
#import <type_traits>
#import <wtf/Borrow.h>
#import <wtf/FastMalloc.h>
#import <wtf/IndexedRange.h>
#import <wtf/OptionSet.h>
#import <wtf/StdLibExtras.h>
#import <wtf/Vector.h>
#import <wtf/text/WTFString.h>

// Conversions between the WebGPU C API (webgpu.h) and the WebGPU C++ API, for the C API entry points
// that stay C++ (CAPIDescriptorConversions.swift and CAPIEnumConversions.swift hold the others): enums,
// flags, strings and descriptors. fromAPI() returns std::nullopt for C API values that have no C++ API
// equivalent, such as the _Undefined values and unknown bits, and for descriptors that contain such a value.
// The descriptor conversions are the conversions of the C API entry points, so they do not depend
// on the implementation.
//
// C++ API descriptors borrow their arrays as spans. A descriptor conversion that has to convert the
// elements of an array takes a caller-owned XDescriptorStorage, stores the converted elements in it
// and returns a descriptor whose spans point into it. The storage has to outlive every use of the
// descriptor, and it must not be modified while the descriptor is in use.
//
// Handles in descriptors resolve to the C++ API objects through the handle conversions of
// CAPIConversions.h, so the conversions do not depend on the implementation that created them.

namespace WebGPU::CAPI {

inline String fromAPI(WGPUStringView string)
{
    if (!string.data)
        return { };
    if (string.length == WGPU_STRLEN)
        return String::fromUTF8(string.data);
    return String::fromUTF8(unsafeMakeSpan(string.data, string.length));
}

// Associates a chainable extension struct with its sType tag. Specialize for each struct
// that findChainedStruct() is used with.
template<typename T> struct ChainedStructSType;

template<> struct ChainedStructSType<WGPUShaderSourceWGSL> {
    static constexpr WGPUSType value = WGPUSType_ShaderSourceWGSL;
};

template<> struct ChainedStructSType<WGPUExternalTextureBindingEntry> {
    static constexpr WGPUSType value = WGPUSType_ExternalTextureBindingEntry;
};

template<> struct ChainedStructSType<WGPUExternalTextureBindingLayout> {
    static constexpr WGPUSType value = WGPUSType_ExternalTextureBindingLayout;
};

template<> struct ChainedStructSType<WGPUTextureComponentSwizzleDescriptor> {
    static constexpr WGPUSType value = WGPUSType_TextureComponentSwizzleDescriptor;
};

template<> struct ChainedStructSType<WGPURenderPassMaxDrawCount> {
    static constexpr WGPUSType value = WGPUSType_RenderPassMaxDrawCount;
};

// Walks a descriptor's nextInChain looking for one particular extension struct. Every
// chainable struct starts with its WGPUChainedStruct, so the match can be cast to it.
template<typename T>
inline const T* findChainedStruct(const WGPUChainedStruct* chain)
{
    static_assert(std::is_same_v<decltype(T::chain), WGPUChainedStruct>);
    for (; chain; chain = chain->next) {
        if (chain->sType == ChainedStructSType<T>::value)
            return reinterpret_cast<const T*>(chain);
    }
    return nullptr;
}

constexpr std::optional<WebGPU::AddressMode> fromAPI(WGPUAddressMode value)
{
    switch (value) {
    // _Undefined is the default.
    case WGPUAddressMode_Undefined:
        return WebGPU::AddressMode::ClampToEdge;
    case WGPUAddressMode_ClampToEdge:
        return WebGPU::AddressMode::ClampToEdge;
    case WGPUAddressMode_Repeat:
        return WebGPU::AddressMode::Repeat;
    case WGPUAddressMode_MirrorRepeat:
        return WebGPU::AddressMode::MirrorRepeat;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::CompareFunction> fromAPI(WGPUCompareFunction value)
{
    switch (value) {
    case WGPUCompareFunction_Never:
        return WebGPU::CompareFunction::Never;
    case WGPUCompareFunction_Less:
        return WebGPU::CompareFunction::Less;
    case WGPUCompareFunction_Equal:
        return WebGPU::CompareFunction::Equal;
    case WGPUCompareFunction_LessEqual:
        return WebGPU::CompareFunction::LessEqual;
    case WGPUCompareFunction_Greater:
        return WebGPU::CompareFunction::Greater;
    case WGPUCompareFunction_NotEqual:
        return WebGPU::CompareFunction::NotEqual;
    case WGPUCompareFunction_GreaterEqual:
        return WebGPU::CompareFunction::GreaterEqual;
    case WGPUCompareFunction_Always:
        return WebGPU::CompareFunction::Always;
    default:
        return std::nullopt;
    }
}

constexpr WGPUCompilationMessageType toAPI(WebGPU::CompilationMessageType value)
{
    switch (value) {
    case WebGPU::CompilationMessageType::Error:
        return WGPUCompilationMessageType_Error;
    case WebGPU::CompilationMessageType::Warning:
        return WGPUCompilationMessageType_Warning;
    case WebGPU::CompilationMessageType::Info:
        return WGPUCompilationMessageType_Info;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

constexpr std::optional<WebGPU::FeatureName> fromAPI(WGPUFeatureName value)
{
    switch (value) {
    case WGPUFeatureName_DepthClipControl:
        return WebGPU::FeatureName::DepthClipControl;
    case WGPUFeatureName_Depth32FloatStencil8:
        return WebGPU::FeatureName::Depth32floatStencil8;
    case WGPUFeatureName_TextureCompressionBC:
        return WebGPU::FeatureName::TextureCompressionBc;
    case WGPUFeatureName_TextureCompressionBCSliced3D:
        return WebGPU::FeatureName::TextureCompressionBcSliced3d;
    case WGPUFeatureName_TextureCompressionETC2:
        return WebGPU::FeatureName::TextureCompressionEtc2;
    case WGPUFeatureName_TextureCompressionASTC:
        return WebGPU::FeatureName::TextureCompressionAstc;
    case WGPUFeatureName_TextureCompressionASTCSliced3D:
        return WebGPU::FeatureName::TextureCompressionAstcSliced3d;
    case WGPUFeatureName_TimestampQuery:
        return WebGPU::FeatureName::TimestampQuery;
    case WGPUFeatureName_IndirectFirstInstance:
        return WebGPU::FeatureName::IndirectFirstInstance;
    case WGPUFeatureName_BGRA8UnormStorage:
        return WebGPU::FeatureName::Bgra8unormStorage;
    case WGPUFeatureName_ShaderF16:
        return WebGPU::FeatureName::ShaderF16;
    case WGPUFeatureName_RG11B10UfloatRenderable:
        return WebGPU::FeatureName::Rg11b10ufloatRenderable;
    case WGPUFeatureName_Float32Filterable:
        return WebGPU::FeatureName::Float32Filterable;
    case WGPUFeatureName_Float32Blendable:
        return WebGPU::FeatureName::Float32Blendable;
    case WGPUFeatureName_ClipDistances:
        return WebGPU::FeatureName::ClipDistances;
    case WGPUFeatureName_DualSourceBlending:
        return WebGPU::FeatureName::DualSourceBlending;
    case WGPUFeatureName_CoreFeaturesAndLimits:
        return WebGPU::FeatureName::CoreFeaturesAndLimits;
    case WGPUFeatureName_TextureFormatsTier1:
        return WebGPU::FeatureName::TextureFormatsTier1;
    case WGPUFeatureName_TextureFormatsTier2:
        return WebGPU::FeatureName::TextureFormatsTier2;
    case WGPUFeatureName_PrimitiveIndex:
        return WebGPU::FeatureName::PrimitiveIndex;
    case WGPUFeatureName_Subgroups:
        return WebGPU::FeatureName::Subgroups;
    case WGPUFeatureName_TextureComponentSwizzle:
        return WebGPU::FeatureName::TextureComponentSwizzle;
    default:
        return std::nullopt;
    }
}

// Float16Renderable and Float32Renderable have no C API equivalent.
constexpr std::optional<WGPUFeatureName> toAPI(WebGPU::FeatureName value)
{
    switch (value) {
    case WebGPU::FeatureName::DepthClipControl:
        return WGPUFeatureName_DepthClipControl;
    case WebGPU::FeatureName::Depth32floatStencil8:
        return WGPUFeatureName_Depth32FloatStencil8;
    case WebGPU::FeatureName::TextureCompressionBc:
        return WGPUFeatureName_TextureCompressionBC;
    case WebGPU::FeatureName::TextureCompressionBcSliced3d:
        return WGPUFeatureName_TextureCompressionBCSliced3D;
    case WebGPU::FeatureName::TextureCompressionEtc2:
        return WGPUFeatureName_TextureCompressionETC2;
    case WebGPU::FeatureName::TextureCompressionAstc:
        return WGPUFeatureName_TextureCompressionASTC;
    case WebGPU::FeatureName::TextureCompressionAstcSliced3d:
        return WGPUFeatureName_TextureCompressionASTCSliced3D;
    case WebGPU::FeatureName::TimestampQuery:
        return WGPUFeatureName_TimestampQuery;
    case WebGPU::FeatureName::IndirectFirstInstance:
        return WGPUFeatureName_IndirectFirstInstance;
    case WebGPU::FeatureName::ShaderF16:
        return WGPUFeatureName_ShaderF16;
    case WebGPU::FeatureName::Rg11b10ufloatRenderable:
        return WGPUFeatureName_RG11B10UfloatRenderable;
    case WebGPU::FeatureName::Bgra8unormStorage:
        return WGPUFeatureName_BGRA8UnormStorage;
    case WebGPU::FeatureName::Float32Filterable:
        return WGPUFeatureName_Float32Filterable;
    case WebGPU::FeatureName::Float32Blendable:
        return WGPUFeatureName_Float32Blendable;
    case WebGPU::FeatureName::ClipDistances:
        return WGPUFeatureName_ClipDistances;
    case WebGPU::FeatureName::DualSourceBlending:
        return WGPUFeatureName_DualSourceBlending;
    case WebGPU::FeatureName::Float16Renderable:
    case WebGPU::FeatureName::Float32Renderable:
        return std::nullopt;
    case WebGPU::FeatureName::CoreFeaturesAndLimits:
        return WGPUFeatureName_CoreFeaturesAndLimits;
    case WebGPU::FeatureName::TextureFormatsTier1:
        return WGPUFeatureName_TextureFormatsTier1;
    case WebGPU::FeatureName::TextureFormatsTier2:
        return WGPUFeatureName_TextureFormatsTier2;
    case WebGPU::FeatureName::PrimitiveIndex:
        return WGPUFeatureName_PrimitiveIndex;
    case WebGPU::FeatureName::Subgroups:
        return WGPUFeatureName_Subgroups;
    case WebGPU::FeatureName::TextureComponentSwizzle:
        return WGPUFeatureName_TextureComponentSwizzle;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

constexpr std::optional<WebGPU::FilterMode> fromAPI(WGPUFilterMode value)
{
    switch (value) {
    // _Undefined is the default.
    case WGPUFilterMode_Undefined:
        return WebGPU::FilterMode::Nearest;
    case WGPUFilterMode_Nearest:
        return WebGPU::FilterMode::Nearest;
    case WGPUFilterMode_Linear:
        return WebGPU::FilterMode::Linear;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::MipmapFilterMode> fromAPI(WGPUMipmapFilterMode value)
{
    switch (value) {
    // _Undefined is the default.
    case WGPUMipmapFilterMode_Undefined:
        return WebGPU::MipmapFilterMode::Nearest;
    case WGPUMipmapFilterMode_Nearest:
        return WebGPU::MipmapFilterMode::Nearest;
    case WGPUMipmapFilterMode_Linear:
        return WebGPU::MipmapFilterMode::Linear;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::PowerPreference> fromAPI(WGPUPowerPreference value)
{
    switch (value) {
    case WGPUPowerPreference_LowPower:
        return WebGPU::PowerPreference::LowPower;
    case WGPUPowerPreference_HighPerformance:
        return WebGPU::PowerPreference::HighPerformance;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::TextureAspect> fromAPI(WGPUTextureAspect value)
{
    switch (value) {
    // _Undefined is the default.
    case WGPUTextureAspect_Undefined:
        return WebGPU::TextureAspect::All;
    case WGPUTextureAspect_All:
        return WebGPU::TextureAspect::All;
    case WGPUTextureAspect_StencilOnly:
        return WebGPU::TextureAspect::StencilOnly;
    case WGPUTextureAspect_DepthOnly:
        return WebGPU::TextureAspect::DepthOnly;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::TextureFormat> fromAPI(WGPUTextureFormat value)
{
    switch (value) {
    case WGPUTextureFormat_R8Unorm:
        return WebGPU::TextureFormat::R8unorm;
    case WGPUTextureFormat_R8Snorm:
        return WebGPU::TextureFormat::R8snorm;
    case WGPUTextureFormat_R8Uint:
        return WebGPU::TextureFormat::R8uint;
    case WGPUTextureFormat_R8Sint:
        return WebGPU::TextureFormat::R8sint;
    case WGPUTextureFormat_R16Uint:
        return WebGPU::TextureFormat::R16uint;
    case WGPUTextureFormat_R16Unorm:
        return WebGPU::TextureFormat::R16unorm;
    case WGPUTextureFormat_R16Snorm:
        return WebGPU::TextureFormat::R16snorm;
    case WGPUTextureFormat_RG16Unorm:
        return WebGPU::TextureFormat::Rg16unorm;
    case WGPUTextureFormat_RG16Snorm:
        return WebGPU::TextureFormat::Rg16snorm;
    case WGPUTextureFormat_RGBA16Unorm:
        return WebGPU::TextureFormat::Rgba16unorm;
    case WGPUTextureFormat_RGBA16Snorm:
        return WebGPU::TextureFormat::Rgba16snorm;
    case WGPUTextureFormat_R16Sint:
        return WebGPU::TextureFormat::R16sint;
    case WGPUTextureFormat_R16Float:
        return WebGPU::TextureFormat::R16float;
    case WGPUTextureFormat_RG8Unorm:
        return WebGPU::TextureFormat::Rg8unorm;
    case WGPUTextureFormat_RG8Snorm:
        return WebGPU::TextureFormat::Rg8snorm;
    case WGPUTextureFormat_RG8Uint:
        return WebGPU::TextureFormat::Rg8uint;
    case WGPUTextureFormat_RG8Sint:
        return WebGPU::TextureFormat::Rg8sint;
    case WGPUTextureFormat_R32Uint:
        return WebGPU::TextureFormat::R32uint;
    case WGPUTextureFormat_R32Sint:
        return WebGPU::TextureFormat::R32sint;
    case WGPUTextureFormat_R32Float:
        return WebGPU::TextureFormat::R32float;
    case WGPUTextureFormat_RG16Uint:
        return WebGPU::TextureFormat::Rg16uint;
    case WGPUTextureFormat_RG16Sint:
        return WebGPU::TextureFormat::Rg16sint;
    case WGPUTextureFormat_RG16Float:
        return WebGPU::TextureFormat::Rg16float;
    case WGPUTextureFormat_RGBA8Unorm:
        return WebGPU::TextureFormat::Rgba8unorm;
    case WGPUTextureFormat_RGBA8UnormSrgb:
        return WebGPU::TextureFormat::Rgba8unormSRGB;
    case WGPUTextureFormat_RGBA8Snorm:
        return WebGPU::TextureFormat::Rgba8snorm;
    case WGPUTextureFormat_RGBA8Uint:
        return WebGPU::TextureFormat::Rgba8uint;
    case WGPUTextureFormat_RGBA8Sint:
        return WebGPU::TextureFormat::Rgba8sint;
    case WGPUTextureFormat_BGRA8Unorm:
        return WebGPU::TextureFormat::Bgra8unorm;
    case WGPUTextureFormat_BGRA8UnormSrgb:
        return WebGPU::TextureFormat::Bgra8unormSRGB;
    case WGPUTextureFormat_RGB9E5Ufloat:
        return WebGPU::TextureFormat::Rgb9e5ufloat;
    case WGPUTextureFormat_RGB10A2Uint:
        return WebGPU::TextureFormat::Rgb10a2uint;
    case WGPUTextureFormat_RGB10A2Unorm:
        return WebGPU::TextureFormat::Rgb10a2unorm;
    case WGPUTextureFormat_RG11B10Ufloat:
        return WebGPU::TextureFormat::Rg11b10ufloat;
    case WGPUTextureFormat_RG32Uint:
        return WebGPU::TextureFormat::Rg32uint;
    case WGPUTextureFormat_RG32Sint:
        return WebGPU::TextureFormat::Rg32sint;
    case WGPUTextureFormat_RG32Float:
        return WebGPU::TextureFormat::Rg32float;
    case WGPUTextureFormat_RGBA16Uint:
        return WebGPU::TextureFormat::Rgba16uint;
    case WGPUTextureFormat_RGBA16Sint:
        return WebGPU::TextureFormat::Rgba16sint;
    case WGPUTextureFormat_RGBA16Float:
        return WebGPU::TextureFormat::Rgba16float;
    case WGPUTextureFormat_RGBA32Uint:
        return WebGPU::TextureFormat::Rgba32uint;
    case WGPUTextureFormat_RGBA32Sint:
        return WebGPU::TextureFormat::Rgba32sint;
    case WGPUTextureFormat_RGBA32Float:
        return WebGPU::TextureFormat::Rgba32float;
    case WGPUTextureFormat_Stencil8:
        return WebGPU::TextureFormat::Stencil8;
    case WGPUTextureFormat_Depth16Unorm:
        return WebGPU::TextureFormat::Depth16unorm;
    case WGPUTextureFormat_Depth24Plus:
        return WebGPU::TextureFormat::Depth24plus;
    case WGPUTextureFormat_Depth24PlusStencil8:
        return WebGPU::TextureFormat::Depth24plusStencil8;
    case WGPUTextureFormat_Depth32Float:
        return WebGPU::TextureFormat::Depth32float;
    case WGPUTextureFormat_BC1RGBAUnorm:
        return WebGPU::TextureFormat::Bc1RgbaUnorm;
    case WGPUTextureFormat_BC1RGBAUnormSrgb:
        return WebGPU::TextureFormat::Bc1RgbaUnormSRGB;
    case WGPUTextureFormat_BC2RGBAUnorm:
        return WebGPU::TextureFormat::Bc2RgbaUnorm;
    case WGPUTextureFormat_BC2RGBAUnormSrgb:
        return WebGPU::TextureFormat::Bc2RgbaUnormSRGB;
    case WGPUTextureFormat_BC3RGBAUnorm:
        return WebGPU::TextureFormat::Bc3RgbaUnorm;
    case WGPUTextureFormat_BC3RGBAUnormSrgb:
        return WebGPU::TextureFormat::Bc3RgbaUnormSRGB;
    case WGPUTextureFormat_BC4RUnorm:
        return WebGPU::TextureFormat::Bc4RUnorm;
    case WGPUTextureFormat_BC4RSnorm:
        return WebGPU::TextureFormat::Bc4RSnorm;
    case WGPUTextureFormat_BC5RGUnorm:
        return WebGPU::TextureFormat::Bc5RgUnorm;
    case WGPUTextureFormat_BC5RGSnorm:
        return WebGPU::TextureFormat::Bc5RgSnorm;
    case WGPUTextureFormat_BC6HRGBUfloat:
        return WebGPU::TextureFormat::Bc6hRgbUfloat;
    case WGPUTextureFormat_BC6HRGBFloat:
        return WebGPU::TextureFormat::Bc6hRgbFloat;
    case WGPUTextureFormat_BC7RGBAUnorm:
        return WebGPU::TextureFormat::Bc7RgbaUnorm;
    case WGPUTextureFormat_BC7RGBAUnormSrgb:
        return WebGPU::TextureFormat::Bc7RgbaUnormSRGB;
    case WGPUTextureFormat_ETC2RGB8Unorm:
        return WebGPU::TextureFormat::Etc2Rgb8unorm;
    case WGPUTextureFormat_ETC2RGB8UnormSrgb:
        return WebGPU::TextureFormat::Etc2Rgb8unormSRGB;
    case WGPUTextureFormat_ETC2RGB8A1Unorm:
        return WebGPU::TextureFormat::Etc2Rgb8a1unorm;
    case WGPUTextureFormat_ETC2RGB8A1UnormSrgb:
        return WebGPU::TextureFormat::Etc2Rgb8a1unormSRGB;
    case WGPUTextureFormat_ETC2RGBA8Unorm:
        return WebGPU::TextureFormat::Etc2Rgba8unorm;
    case WGPUTextureFormat_ETC2RGBA8UnormSrgb:
        return WebGPU::TextureFormat::Etc2Rgba8unormSRGB;
    case WGPUTextureFormat_EACR11Unorm:
        return WebGPU::TextureFormat::EacR11unorm;
    case WGPUTextureFormat_EACR11Snorm:
        return WebGPU::TextureFormat::EacR11snorm;
    case WGPUTextureFormat_EACRG11Unorm:
        return WebGPU::TextureFormat::EacRg11unorm;
    case WGPUTextureFormat_EACRG11Snorm:
        return WebGPU::TextureFormat::EacRg11snorm;
    case WGPUTextureFormat_ASTC4x4Unorm:
        return WebGPU::TextureFormat::Astc4x4Unorm;
    case WGPUTextureFormat_ASTC4x4UnormSrgb:
        return WebGPU::TextureFormat::Astc4x4UnormSRGB;
    case WGPUTextureFormat_ASTC5x4Unorm:
        return WebGPU::TextureFormat::Astc5x4Unorm;
    case WGPUTextureFormat_ASTC5x4UnormSrgb:
        return WebGPU::TextureFormat::Astc5x4UnormSRGB;
    case WGPUTextureFormat_ASTC5x5Unorm:
        return WebGPU::TextureFormat::Astc5x5Unorm;
    case WGPUTextureFormat_ASTC5x5UnormSrgb:
        return WebGPU::TextureFormat::Astc5x5UnormSRGB;
    case WGPUTextureFormat_ASTC6x5Unorm:
        return WebGPU::TextureFormat::Astc6x5Unorm;
    case WGPUTextureFormat_ASTC6x5UnormSrgb:
        return WebGPU::TextureFormat::Astc6x5UnormSRGB;
    case WGPUTextureFormat_ASTC6x6Unorm:
        return WebGPU::TextureFormat::Astc6x6Unorm;
    case WGPUTextureFormat_ASTC6x6UnormSrgb:
        return WebGPU::TextureFormat::Astc6x6UnormSRGB;
    case WGPUTextureFormat_ASTC8x5Unorm:
        return WebGPU::TextureFormat::Astc8x5Unorm;
    case WGPUTextureFormat_ASTC8x5UnormSrgb:
        return WebGPU::TextureFormat::Astc8x5UnormSRGB;
    case WGPUTextureFormat_ASTC8x6Unorm:
        return WebGPU::TextureFormat::Astc8x6Unorm;
    case WGPUTextureFormat_ASTC8x6UnormSrgb:
        return WebGPU::TextureFormat::Astc8x6UnormSRGB;
    case WGPUTextureFormat_ASTC8x8Unorm:
        return WebGPU::TextureFormat::Astc8x8Unorm;
    case WGPUTextureFormat_ASTC8x8UnormSrgb:
        return WebGPU::TextureFormat::Astc8x8UnormSRGB;
    case WGPUTextureFormat_ASTC10x5Unorm:
        return WebGPU::TextureFormat::Astc10x5Unorm;
    case WGPUTextureFormat_ASTC10x5UnormSrgb:
        return WebGPU::TextureFormat::Astc10x5UnormSRGB;
    case WGPUTextureFormat_ASTC10x6Unorm:
        return WebGPU::TextureFormat::Astc10x6Unorm;
    case WGPUTextureFormat_ASTC10x6UnormSrgb:
        return WebGPU::TextureFormat::Astc10x6UnormSRGB;
    case WGPUTextureFormat_ASTC10x8Unorm:
        return WebGPU::TextureFormat::Astc10x8Unorm;
    case WGPUTextureFormat_ASTC10x8UnormSrgb:
        return WebGPU::TextureFormat::Astc10x8UnormSRGB;
    case WGPUTextureFormat_ASTC10x10Unorm:
        return WebGPU::TextureFormat::Astc10x10Unorm;
    case WGPUTextureFormat_ASTC10x10UnormSrgb:
        return WebGPU::TextureFormat::Astc10x10UnormSRGB;
    case WGPUTextureFormat_ASTC12x10Unorm:
        return WebGPU::TextureFormat::Astc12x10Unorm;
    case WGPUTextureFormat_ASTC12x10UnormSrgb:
        return WebGPU::TextureFormat::Astc12x10UnormSRGB;
    case WGPUTextureFormat_ASTC12x12Unorm:
        return WebGPU::TextureFormat::Astc12x12Unorm;
    case WGPUTextureFormat_ASTC12x12UnormSrgb:
        return WebGPU::TextureFormat::Astc12x12UnormSRGB;
    case WGPUTextureFormat_Depth32FloatStencil8:
        return WebGPU::TextureFormat::Depth32floatStencil8;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<WebGPU::TextureViewDimension> fromAPI(WGPUTextureViewDimension value)
{
    switch (value) {
    case WGPUTextureViewDimension_1D:
        return WebGPU::TextureViewDimension::_1d;
    case WGPUTextureViewDimension_2D:
        return WebGPU::TextureViewDimension::_2d;
    case WGPUTextureViewDimension_2DArray:
        return WebGPU::TextureViewDimension::_2dArray;
    case WGPUTextureViewDimension_Cube:
        return WebGPU::TextureViewDimension::Cube;
    case WGPUTextureViewDimension_CubeArray:
        return WebGPU::TextureViewDimension::CubeArray;
    case WGPUTextureViewDimension_3D:
        return WebGPU::TextureViewDimension::_3d;
    default:
        return std::nullopt;
    }
}

constexpr std::optional<OptionSet<WebGPU::MapMode>> mapModeFromAPI(WGPUMapMode value)
{
    OptionSet<WebGPU::MapMode> result;
    if (value & WGPUMapMode_Read) {
        result.add(WebGPU::MapMode::Read);
        value &= ~WGPUMapMode_Read;
    }
    if (value & WGPUMapMode_Write) {
        result.add(WebGPU::MapMode::Write);
        value &= ~WGPUMapMode_Write;
    }
    if (value)
        return std::nullopt;
    return result;
}

constexpr std::optional<OptionSet<WebGPU::TextureUsage>> textureUsageFromAPI(WGPUTextureUsage value)
{
    OptionSet<WebGPU::TextureUsage> result;
    if (value & WGPUTextureUsage_CopySrc) {
        result.add(WebGPU::TextureUsage::CopySource);
        value &= ~WGPUTextureUsage_CopySrc;
    }
    if (value & WGPUTextureUsage_CopyDst) {
        result.add(WebGPU::TextureUsage::CopyDestination);
        value &= ~WGPUTextureUsage_CopyDst;
    }
    if (value & WGPUTextureUsage_TextureBinding) {
        result.add(WebGPU::TextureUsage::TextureBinding);
        value &= ~WGPUTextureUsage_TextureBinding;
    }
    if (value & WGPUTextureUsage_StorageBinding) {
        result.add(WebGPU::TextureUsage::StorageBinding);
        value &= ~WGPUTextureUsage_StorageBinding;
    }
    if (value & WGPUTextureUsage_RenderAttachment) {
        result.add(WebGPU::TextureUsage::RenderAttachment);
        value &= ~WGPUTextureUsage_RenderAttachment;
    }
    if (value & WGPUTextureUsage_TransientAttachment) {
        result.add(WebGPU::TextureUsage::Transient);
        value &= ~WGPUTextureUsage_TransientAttachment;
    }
    if (value)
        return std::nullopt;
    return result;
}

constexpr WebGPU::Extent3D fromAPI(const WGPUExtent3D& extent)
{
    return { .width = extent.width, .height = extent.height, .depthOrArrayLayers = extent.depthOrArrayLayers };
}

constexpr WebGPU::Origin3D fromAPI(const WGPUOrigin3D& origin)
{
    return { .x = origin.x, .y = origin.y, .z = origin.z };
}

// WGPU_COPY_STRIDE_UNDEFINED is std::nullopt.
constexpr WebGPU::TexelCopyBufferLayout fromAPI(const WGPUTexelCopyBufferLayout& layout)
{
    auto stride = [](uint32_t value) {
        return value == WGPU_COPY_STRIDE_UNDEFINED ? std::nullopt : std::optional { value };
    };
    return { .offset = layout.offset, .bytesPerRow = stride(layout.bytesPerRow), .rowsPerImage = stride(layout.rowsPerImage) };
}

inline std::optional<WebGPU::TexelCopyBufferInfo> fromAPI(const WGPUTexelCopyBufferInfo& info)
{
    if (!info.buffer)
        return std::nullopt;
    return WebGPU::TexelCopyBufferInfo { .layout = fromAPI(info.layout), .buffer = WebGPU::CAPI::fromAPI(info.buffer) };
}

inline std::optional<WebGPU::TexelCopyTextureInfo> fromAPI(const WGPUTexelCopyTextureInfo& info)
{
    auto aspect = fromAPI(info.aspect);
    if (!info.texture || !aspect)
        return std::nullopt;
    return WebGPU::TexelCopyTextureInfo {
        .texture = WebGPU::CAPI::fromAPI(info.texture),
        .mipLevel = info.mipLevel,
        .origin = fromAPI(info.origin),
        .aspect = *aspect,
    };
}

// The size argument of wgpuBufferMapAsync() and wgpuBufferGetMappedRange(). WGPU_WHOLE_MAP_SIZE
// means the rest of the buffer after the offset.
constexpr std::optional<uint64_t> mapSizeFromAPI(size_t size)
{
    if (size == WGPU_WHOLE_MAP_SIZE)
        return std::nullopt;
    return size;
}

inline std::optional<WebGPU::SamplerDescriptor> fromAPI(const WGPUSamplerDescriptor& descriptor)
{
    auto addressModeU = fromAPI(descriptor.addressModeU);
    auto addressModeV = fromAPI(descriptor.addressModeV);
    auto addressModeW = fromAPI(descriptor.addressModeW);
    auto magFilter = fromAPI(descriptor.magFilter);
    auto minFilter = fromAPI(descriptor.minFilter);
    auto mipmapFilter = fromAPI(descriptor.mipmapFilter);
    if (!addressModeU || !addressModeV || !addressModeW || !magFilter || !minFilter || !mipmapFilter)
        return std::nullopt;

    // WGPUCompareFunction_Undefined means that the sampler is not a comparison sampler.
    std::optional<WebGPU::CompareFunction> compare;
    if (descriptor.compare != WGPUCompareFunction_Undefined) {
        compare = fromAPI(descriptor.compare);
        if (!compare)
            return std::nullopt;
    }

    return WebGPU::SamplerDescriptor {
        .label = fromAPI(descriptor.label),
        .addressModeU = *addressModeU,
        .addressModeV = *addressModeV,
        .addressModeW = *addressModeW,
        .magFilter = *magFilter,
        .minFilter = *minFilter,
        .mipmapFilter = *mipmapFilter,
        .lodMinClamp = descriptor.lodMinClamp,
        .lodMaxClamp = descriptor.lodMaxClamp,
        .compare = compare,
        .maxAnisotropy = descriptor.maxAnisotropy,
    };
}

// WGPUComponentSwizzle_Undefined selects the component of the channel itself.
inline std::optional<WebGPU::ComponentSwizzle> fromAPI(WGPUComponentSwizzle component, WebGPU::ComponentSwizzle channel)
{
    switch (component) {
    case WGPUComponentSwizzle_Undefined:
        return channel;
    case WGPUComponentSwizzle_Zero:
        return WebGPU::ComponentSwizzle::Zero;
    case WGPUComponentSwizzle_One:
        return WebGPU::ComponentSwizzle::One;
    case WGPUComponentSwizzle_R:
        return WebGPU::ComponentSwizzle::R;
    case WGPUComponentSwizzle_G:
        return WebGPU::ComponentSwizzle::G;
    case WGPUComponentSwizzle_B:
        return WebGPU::ComponentSwizzle::B;
    case WGPUComponentSwizzle_A:
        return WebGPU::ComponentSwizzle::A;
    case WGPUComponentSwizzle_Force32:
        break;
    }
    return std::nullopt;
}

inline std::optional<WebGPU::TextureComponentSwizzle> fromAPI(const WGPUTextureComponentSwizzle& swizzle)
{
    auto r = fromAPI(swizzle.r, WebGPU::ComponentSwizzle::R);
    auto g = fromAPI(swizzle.g, WebGPU::ComponentSwizzle::G);
    auto b = fromAPI(swizzle.b, WebGPU::ComponentSwizzle::B);
    auto a = fromAPI(swizzle.a, WebGPU::ComponentSwizzle::A);
    if (!r || !g || !b || !a)
        return std::nullopt;
    return WebGPU::TextureComponentSwizzle { *r, *g, *b, *a };
}

inline std::optional<WebGPU::TextureViewDescriptor> fromAPI(const WGPUTextureViewDescriptor& descriptor)
{
    // WGPUTextureFormat_Undefined, WGPUTextureViewDimension_Undefined, WGPU_MIP_LEVEL_COUNT_UNDEFINED
    // and WGPU_ARRAY_LAYER_COUNT_UNDEFINED mean that the value comes from the texture.
    std::optional<WebGPU::TextureFormat> format;
    if (descriptor.format != WGPUTextureFormat_Undefined) {
        format = fromAPI(descriptor.format);
        if (!format)
            return std::nullopt;
    }

    std::optional<WebGPU::TextureViewDimension> dimension;
    if (descriptor.dimension != WGPUTextureViewDimension_Undefined) {
        dimension = fromAPI(descriptor.dimension);
        if (!dimension)
            return std::nullopt;
    }

    auto aspect = fromAPI(descriptor.aspect);
    auto usage = textureUsageFromAPI(descriptor.usage);
    // Without a chained swizzle descriptor, the view does not swizzle.
    std::optional<WebGPU::TextureComponentSwizzle> swizzle = WebGPU::TextureComponentSwizzle { };
    if (auto* swizzleDescriptor = findChainedStruct<WGPUTextureComponentSwizzleDescriptor>(descriptor.nextInChain))
        swizzle = fromAPI(swizzleDescriptor->swizzle);
    if (!aspect || !usage || !swizzle)
        return std::nullopt;

    return WebGPU::TextureViewDescriptor {
        .label = fromAPI(descriptor.label),
        .format = format,
        .dimension = dimension,
        .baseMipLevel = descriptor.baseMipLevel,
        .mipLevelCount = descriptor.mipLevelCount == WGPU_MIP_LEVEL_COUNT_UNDEFINED ? std::nullopt : std::optional<uint32_t> { descriptor.mipLevelCount },
        .baseArrayLayer = descriptor.baseArrayLayer,
        .arrayLayerCount = descriptor.arrayLayerCount == WGPU_ARRAY_LAYER_COUNT_UNDEFINED ? std::nullopt : std::optional<uint32_t> { descriptor.arrayLayerCount },
        .aspect = *aspect,
        .usage = *usage,
        .swizzle = *swizzle,
    };
}

// The C API line positions stay zero-based, as they were. The messages point into the UTF-8
// strings of messageStorage.
inline Vector<WGPUCompilationMessage> toAPI(const WebGPU::CompilationInfo& compilationInfo, Vector<UTF8CString>& messageStorage LIFETIME_BOUND)
{
    messageStorage.clear();
    for (auto& message : borrow(compilationInfo.messages))
        messageStorage.append(makeUTF8CString(message.message));
    Vector<WGPUCompilationMessage> result(ReserveCapacityTag { }, compilationInfo.messages.size());
    for (auto [i, message] : indexedRange(compilationInfo.messages)) {
        auto utf8 = byteCast<char>(messageStorage[i].span());
        result.append(WGPUCompilationMessage {
            .nextInChain = nullptr,
            .message = { .data = utf8.data(), .length = utf8.size() },
            .type = toAPI(message.type),
            .lineNum = message.lineNum,
            .linePos = message.linePos - 1,
            .offset = message.offset,
            .length = message.length,
        });
    }
    return result;
}

// WGPU_QUERY_SET_INDEX_UNDEFINED is std::nullopt.
inline std::optional<WebGPU::PassTimestampWrites> fromAPI(const WGPUPassTimestampWrites& timestampWrites)
{
    if (!timestampWrites.querySet)
        return std::nullopt;
    auto writeIndex = [](uint32_t value) {
        return value == WGPU_QUERY_SET_INDEX_UNDEFINED ? std::nullopt : std::optional { value };
    };
    return WebGPU::PassTimestampWrites {
        .querySet = WebGPU::CAPI::fromAPI(timestampWrites.querySet),
        .beginningOfPassWriteIndex = writeIndex(timestampWrites.beginningOfPassWriteIndex),
        .endOfPassWriteIndex = writeIndex(timestampWrites.endOfPassWriteIndex),
    };
}

inline std::optional<WebGPU::ComputePassDescriptor> fromAPI(const WGPUComputePassDescriptor& descriptor)
{
    std::optional<WebGPU::PassTimestampWrites> timestampWrites;
    if (auto* wgpuTimestampWrites = descriptor.timestampWrites) {
        timestampWrites = fromAPI(*wgpuTimestampWrites);
        if (!timestampWrites)
            return std::nullopt;
    }
    return WebGPU::ComputePassDescriptor {
        .label = fromAPI(descriptor.label),
        .timestampWrites = WTF::move(timestampWrites),
    };
}

constexpr WebGPU::Limits fromAPI(const WGPULimits& limits)
{
    return {
        .maxTextureDimension1D = limits.maxTextureDimension1D,
        .maxTextureDimension2D = limits.maxTextureDimension2D,
        .maxTextureDimension3D = limits.maxTextureDimension3D,
        .maxTextureArrayLayers = limits.maxTextureArrayLayers,
        .maxBindGroups = limits.maxBindGroups,
        .maxBindGroupsPlusVertexBuffers = limits.maxBindGroupsPlusVertexBuffers,
        .maxBindingsPerBindGroup = limits.maxBindingsPerBindGroup,
        .maxDynamicUniformBuffersPerPipelineLayout = limits.maxDynamicUniformBuffersPerPipelineLayout,
        .maxDynamicStorageBuffersPerPipelineLayout = limits.maxDynamicStorageBuffersPerPipelineLayout,
        .maxSampledTexturesPerShaderStage = limits.maxSampledTexturesPerShaderStage,
        .maxSamplersPerShaderStage = limits.maxSamplersPerShaderStage,
        .maxStorageBuffersPerShaderStage = limits.maxStorageBuffersPerShaderStage,
        .maxStorageTexturesPerShaderStage = limits.maxStorageTexturesPerShaderStage,
        .maxUniformBuffersPerShaderStage = limits.maxUniformBuffersPerShaderStage,
        .maxUniformBufferBindingSize = limits.maxUniformBufferBindingSize,
        .maxStorageBufferBindingSize = limits.maxStorageBufferBindingSize,
        .minUniformBufferOffsetAlignment = limits.minUniformBufferOffsetAlignment,
        .minStorageBufferOffsetAlignment = limits.minStorageBufferOffsetAlignment,
        .maxVertexBuffers = limits.maxVertexBuffers,
        .maxBufferSize = limits.maxBufferSize,
        .maxVertexAttributes = limits.maxVertexAttributes,
        .maxVertexBufferArrayStride = limits.maxVertexBufferArrayStride,
        .maxInterStageShaderVariables = limits.maxInterStageShaderVariables,
        .maxColorAttachments = limits.maxColorAttachments,
        .maxColorAttachmentBytesPerSample = limits.maxColorAttachmentBytesPerSample,
        .maxComputeWorkgroupStorageSize = limits.maxComputeWorkgroupStorageSize,
        .maxComputeInvocationsPerWorkgroup = limits.maxComputeInvocationsPerWorkgroup,
        .maxComputeWorkgroupSizeX = limits.maxComputeWorkgroupSizeX,
        .maxComputeWorkgroupSizeY = limits.maxComputeWorkgroupSizeY,
        .maxComputeWorkgroupSizeZ = limits.maxComputeWorkgroupSizeZ,
        .maxComputeWorkgroupsPerDimension = limits.maxComputeWorkgroupsPerDimension,
        // The C API has no per-stage storage limits. They default to the per-shader-stage ones.
        .maxStorageBuffersInFragmentStage = limits.maxStorageBuffersPerShaderStage,
        .maxStorageTexturesInFragmentStage = limits.maxStorageTexturesPerShaderStage,
        .maxStorageBuffersInVertexStage = limits.maxStorageBuffersPerShaderStage,
        .maxStorageTexturesInVertexStage = limits.maxStorageTexturesPerShaderStage,
    };
}

constexpr WGPULimits toAPI(const WebGPU::Limits& limits)
{
    return {
        .nextInChain = nullptr,
        .maxTextureDimension1D = limits.maxTextureDimension1D,
        .maxTextureDimension2D = limits.maxTextureDimension2D,
        .maxTextureDimension3D = limits.maxTextureDimension3D,
        .maxTextureArrayLayers = limits.maxTextureArrayLayers,
        .maxBindGroups = limits.maxBindGroups,
        .maxBindGroupsPlusVertexBuffers = limits.maxBindGroupsPlusVertexBuffers,
        .maxBindingsPerBindGroup = limits.maxBindingsPerBindGroup,
        .maxDynamicUniformBuffersPerPipelineLayout = limits.maxDynamicUniformBuffersPerPipelineLayout,
        .maxDynamicStorageBuffersPerPipelineLayout = limits.maxDynamicStorageBuffersPerPipelineLayout,
        .maxSampledTexturesPerShaderStage = limits.maxSampledTexturesPerShaderStage,
        .maxSamplersPerShaderStage = limits.maxSamplersPerShaderStage,
        .maxStorageBuffersPerShaderStage = limits.maxStorageBuffersPerShaderStage,
        .maxStorageTexturesPerShaderStage = limits.maxStorageTexturesPerShaderStage,
        .maxUniformBuffersPerShaderStage = limits.maxUniformBuffersPerShaderStage,
        .maxUniformBufferBindingSize = limits.maxUniformBufferBindingSize,
        .maxStorageBufferBindingSize = limits.maxStorageBufferBindingSize,
        .minUniformBufferOffsetAlignment = limits.minUniformBufferOffsetAlignment,
        .minStorageBufferOffsetAlignment = limits.minStorageBufferOffsetAlignment,
        .maxVertexBuffers = limits.maxVertexBuffers,
        .maxBufferSize = limits.maxBufferSize,
        .maxVertexAttributes = limits.maxVertexAttributes,
        .maxVertexBufferArrayStride = limits.maxVertexBufferArrayStride,
        .maxInterStageShaderVariables = limits.maxInterStageShaderVariables,
        .maxColorAttachments = limits.maxColorAttachments,
        .maxColorAttachmentBytesPerSample = limits.maxColorAttachmentBytesPerSample,
        .maxComputeWorkgroupStorageSize = limits.maxComputeWorkgroupStorageSize,
        .maxComputeInvocationsPerWorkgroup = limits.maxComputeInvocationsPerWorkgroup,
        .maxComputeWorkgroupSizeX = limits.maxComputeWorkgroupSizeX,
        .maxComputeWorkgroupSizeY = limits.maxComputeWorkgroupSizeY,
        .maxComputeWorkgroupSizeZ = limits.maxComputeWorkgroupSizeZ,
        .maxComputeWorkgroupsPerDimension = limits.maxComputeWorkgroupsPerDimension,
        // Immediates are not implemented.
        .maxImmediateSize = 0,
    };
}

// WGPUPowerPreference_Undefined is std::nullopt.
inline std::optional<WebGPU::RequestAdapterOptions> fromAPI(const WGPURequestAdapterOptions& options)
{
    std::optional<WebGPU::PowerPreference> powerPreference;
    if (options.powerPreference != WGPUPowerPreference_Undefined) {
        powerPreference = fromAPI(options.powerPreference);
        if (!powerPreference)
            return std::nullopt;
    }
    return WebGPU::RequestAdapterOptions {
        .powerPreference = powerPreference,
        .forceFallbackAdapter = !!options.forceFallbackAdapter,
        .xrCompatible = false,
    };
}

struct DeviceDescriptorStorage {
    Vector<WebGPU::FeatureName> requiredFeatures;
};

inline std::optional<WebGPU::DeviceDescriptor> fromAPI(const WGPUDeviceDescriptor& descriptor, DeviceDescriptorStorage& storage LIFETIME_BOUND)
{
    storage.requiredFeatures.clear();
    for (auto feature : unsafeMakeSpan(descriptor.requiredFeatures, descriptor.requiredFeatureCount)) {
        auto apiFeature = fromAPI(feature);
        if (!apiFeature)
            return std::nullopt;
        storage.requiredFeatures.append(*apiFeature);
    }
    return WebGPU::DeviceDescriptor {
        .label = fromAPI(descriptor.label),
        .requiredFeatures = storage.requiredFeatures.span(),
        .requiredLimits = descriptor.requiredLimits ? std::optional { fromAPI(*descriptor.requiredLimits) } : std::nullopt,
    };
}

// The features of the C API that have a C++ API equivalent.
inline Vector<WebGPU::FeatureName> featuresFromAPI(std::span<const WGPUFeatureName> features)
{
    Vector<WebGPU::FeatureName> result;
    for (auto feature : features) {
        if (auto apiFeature = fromAPI(feature))
            result.append(*apiFeature);
    }
    return result;
}

inline WGPUErrorType toAPI(const std::optional<WebGPU::Error>& error)
{
    if (!error)
        return WGPUErrorType_NoError;
    switch (error->type) {
    case WebGPU::ErrorType::Validation:
        return WGPUErrorType_Validation;
    case WebGPU::ErrorType::OutOfMemory:
        return WGPUErrorType_OutOfMemory;
    case WebGPU::ErrorType::Internal:
        return WGPUErrorType_Internal;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

// Literals have static storage, so the view can borrow them freely.
inline WGPUStringView toAPI(ASCIILiteral literal)
{
    return { literal.characters(), literal.length() };
}

// The view borrows the UTF-8 string.
inline WGPUStringView toAPI(const UTF8CString& string LIFETIME_BOUND)
{
    auto characters = byteCast<char>(string.span());
    return { characters.data(), characters.size() };
}

// A string that the caller of the C API frees, with fastFree() of its data. The *FreeMembers
// functions free the strings of the structs they are for.
inline WGPUStringView toAPIAllocated(const String& string)
{
    auto utf8 = makeUTF8CString(string);
    auto source = utf8.spanIncludingNullTerminator();
    auto* data = static_cast<char*>(fastMalloc(source.size()));
    memcpySpan(unsafeMakeSpan(data, source.size()), source);
    return { data, utf8.length() };
}

inline void freeAllocated(WGPUStringView string)
{
    fastFree(const_cast<char*>(string.data));
}

// The C API features of a feature list, as wgpuAdapterGetFeatures() and wgpuDeviceGetFeatures()
// return them: in increasing order of their WGPUFeatureName values, without duplicates and without
// the features that have no C API equivalent. The caller of the C API frees the array with
// wgpuSupportedFeaturesFreeMembers(). An empty list has no array.
inline WGPUSupportedFeatures toAPIAllocated(const Vector<WebGPU::FeatureName>& features)
{
    Vector<WGPUFeatureName> apiFeatures;
    for (auto feature : features) {
        if (auto apiFeature = toAPI(feature); apiFeature && !apiFeatures.contains(*apiFeature))
            apiFeatures.append(*apiFeature);
    }
    if (apiFeatures.isEmpty())
        return { 0, nullptr };
    std::ranges::sort(apiFeatures);
    auto* data = static_cast<WGPUFeatureName*>(fastMalloc(apiFeatures.sizeInBytes()));
    memcpySpan(unsafeMakeSpan(data, apiFeatures.size()), apiFeatures.span());
    return { apiFeatures.size(), data };
}

inline void freeAllocated(WGPUSupportedFeatures features)
{
    fastFree(const_cast<WGPUFeatureName*>(features.features));
}


} // namespace WebGPU::CAPI
