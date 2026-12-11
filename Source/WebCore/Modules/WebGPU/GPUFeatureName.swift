// Copyright (C) 2021-2023 Apple Inc. All rights reserved.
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

internal import CxxStdlib
internal import WebCore_Private.Core.GPUFeatureName
internal import WebCore_Private.Core.WebGPUCppAPI

extension WebCore {
    @cxx
    @implementation
    static func convertToBacking(_ featureName: WebCore.GPUFeatureName) -> WebGPU.FeatureName {
        switch featureName {
        case .DepthClipControl: return .DepthClipControl
        case .Depth32floatStencil8: return .Depth32floatStencil8
        case .TextureCompressionBc: return .TextureCompressionBc
        case .TextureCompressionBcSliced3d: return .TextureCompressionBcSliced3d
        case .TextureCompressionEtc2: return .TextureCompressionEtc2
        case .TextureCompressionAstc: return .TextureCompressionAstc
        case .TextureCompressionAstcSliced3d: return .TextureCompressionAstcSliced3d
        case .TimestampQuery: return .TimestampQuery
        case .IndirectFirstInstance: return .IndirectFirstInstance
        case .Bgra8unormStorage: return .Bgra8unormStorage
        case .ShaderF16: return .ShaderF16
        case .Rg11b10ufloatRenderable: return .Rg11b10ufloatRenderable
        case .Float32Filterable: return .Float32Filterable
        case .Float32Blendable: return .Float32Blendable
        case .Float16Renderable: return .Float16Renderable
        case .Float32Renderable: return .Float32Renderable
        case .DualSourceBlending: return .DualSourceBlending
        case .ClipDistances: return .ClipDistances
        case .CoreFeaturesAndLimits: return .CoreFeaturesAndLimits
        case .TextureFormatsTier1: return .TextureFormatsTier1
        case .TextureFormatsTier2: return .TextureFormatsTier2
        case .PrimitiveIndex: return .PrimitiveIndex
        case .Subgroups: return .Subgroups
        case .TextureComponentSwizzle: return .TextureComponentSwizzle
        @unknown default: fatalError()
        }
    }

    @cxx
    @implementation
    static func convertFromBacking(_ featureName: WebGPU.FeatureName) -> WebCore.GPUFeatureName {
        switch featureName {
        case .DepthClipControl: return .DepthClipControl
        case .Depth32floatStencil8: return .Depth32floatStencil8
        case .TextureCompressionBc: return .TextureCompressionBc
        case .TextureCompressionBcSliced3d: return .TextureCompressionBcSliced3d
        case .TextureCompressionEtc2: return .TextureCompressionEtc2
        case .TextureCompressionAstc: return .TextureCompressionAstc
        case .TextureCompressionAstcSliced3d: return .TextureCompressionAstcSliced3d
        case .TimestampQuery: return .TimestampQuery
        case .IndirectFirstInstance: return .IndirectFirstInstance
        case .ShaderF16: return .ShaderF16
        case .Rg11b10ufloatRenderable: return .Rg11b10ufloatRenderable
        case .Bgra8unormStorage: return .Bgra8unormStorage
        case .Float32Filterable: return .Float32Filterable
        case .Float32Blendable: return .Float32Blendable
        case .ClipDistances: return .ClipDistances
        case .DualSourceBlending: return .DualSourceBlending
        case .Float16Renderable: return .Float16Renderable
        case .Float32Renderable: return .Float32Renderable
        case .CoreFeaturesAndLimits: return .CoreFeaturesAndLimits
        case .TextureFormatsTier1: return .TextureFormatsTier1
        case .TextureFormatsTier2: return .TextureFormatsTier2
        case .PrimitiveIndex: return .PrimitiveIndex
        case .Subgroups: return .Subgroups
        case .TextureComponentSwizzle: return .TextureComponentSwizzle
        @unknown default: fatalError()
        }
    }
}
