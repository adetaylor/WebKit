/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 * Copyright (C) 2026 Devin Rousso <webkit@devinrousso.com>. All rights reserved.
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

#include "GPUBindGroupLayoutEntry.h"
#include "GPUBlendComponent.h"
#include "GPUBlendState.h"
#include "GPUBufferBindingLayout.h"
#include "GPUBufferDescriptor.h"
#include "GPUColorDict.h"
#include "GPUColorTargetState.h"
#include "GPUComputePassDescriptor.h"
#include "GPUComputePassTimestampWrites.h"
#include "GPUDepthStencilState.h"
#include "GPUDrawElementImageDestination.h"
#include "GPUDrawElementImageSource.h"
#include "GPUExtent3DDict.h"
#include "GPUExternalTextureBindingLayout.h"
#include "GPUExternalTextureDescriptor.h"
#include "GPUFragmentState.h"
#include "GPUImageCopyBuffer.h"
#include "GPUImageCopyExternalImage.h"
#include "GPUImageCopyTexture.h"
#include "GPUImageCopyTextureTagged.h"
#include "GPUImageDataLayout.h"
#include "GPUMultisampleState.h"
#include "GPUObjectDescriptorBase.h"
#include "GPUOrigin2DDict.h"
#include "GPUOrigin3DDict.h"
#include "GPUPipelineDescriptorBase.h"
#include "GPUPrimitiveState.h"
#include "GPUProgrammableStage.h"
#include "GPUQuerySetDescriptor.h"
#include "GPURenderBundleEncoderDescriptor.h"
#include "GPURenderPassColorAttachment.h"
#include "GPURenderPassDepthStencilAttachment.h"
#include "GPURenderPassLayout.h"
#include "GPURenderPassTimestampWrites.h"
#include "GPURenderPipelineDescriptor.h"
#include "GPUSamplerBindingLayout.h"
#include "GPUSamplerDescriptor.h"
#include "GPUShaderModuleCompilationHint.h"
#include "GPUStencilFaceState.h"
#include "GPUStorageTextureBindingLayout.h"
#include "GPUTextureBindingLayout.h"
#include "GPUTextureDescriptor.h"
#include "GPUTextureViewDescriptor.h"
#include "GPUVertexAttribute.h"
#include "GPUVertexBufferLayout.h"
#include "GPUVertexState.h"
#include <wtf/JSONValues.h>

namespace WebCore {

// FIXME: Swift cannot call convertEnumerationToString: a call to the overloaded name imports every overload in scope,
// which fails on SourceBufferPrivate's incomplete TrackBuffer.
#define GPU_ENUM_NAME(Type) String convertEnumerationToString(Type); inline String gpuEnumName(Type value) { return convertEnumerationToString(value); }

GPU_ENUM_NAME(GPUBlendOperation)
GPU_ENUM_NAME(GPUBlendFactor)
GPU_ENUM_NAME(GPUBufferBindingType)
GPU_ENUM_NAME(GPUTextureFormat)
GPU_ENUM_NAME(GPUCompareFunction)
GPU_ENUM_NAME(PredefinedColorSpace)
GPU_ENUM_NAME(GPUTextureAspect)
GPU_ENUM_NAME(GPUPrimitiveTopology)
GPU_ENUM_NAME(GPUIndexFormat)
GPU_ENUM_NAME(GPUFrontFace)
GPU_ENUM_NAME(GPUCullMode)
GPU_ENUM_NAME(GPUQueryType)
GPU_ENUM_NAME(GPULoadOp)
GPU_ENUM_NAME(GPUStoreOp)
GPU_ENUM_NAME(GPUSamplerBindingType)
GPU_ENUM_NAME(GPUAddressMode)
GPU_ENUM_NAME(GPUFilterMode)
GPU_ENUM_NAME(GPUMipmapFilterMode)
GPU_ENUM_NAME(GPUStencilOperation)
GPU_ENUM_NAME(GPUStorageTextureAccess)
GPU_ENUM_NAME(GPUTextureViewDimension)
GPU_ENUM_NAME(GPUTextureSampleType)
GPU_ENUM_NAME(GPUTextureDimension)
GPU_ENUM_NAME(GPUVertexFormat)
GPU_ENUM_NAME(GPUVertexStepMode)

#undef GPU_ENUM_NAME

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation.
using RefJSONObject = Ref<JSON::Object>;
using RefJSONArray = Ref<JSON::Array>;

// FIXME: Swift cannot convert Ref<JSON::Object> to the Ref<ObjectBase> that setObject and pushObject take.
inline void setJSONObject(JSON::Object& parent, const String& key, Ref<JSON::Object> child) { parent.setObject(key, WTF::move(child)); }
inline void setJSONArray(JSON::Object& parent, const String& key, Ref<JSON::Array> child) { parent.setArray(key, WTF::move(child)); }
inline void pushJSONObject(JSON::Array& parent, Ref<JSON::Object> child) { parent.pushObject(WTF::move(child)); }
// FIXME: (rdar://155050719) Swift cannot read a C++ variant's alternatives.
inline bool gpuLayoutIsAuto(const GPULayoutMode& layout) { return std::holds_alternative<GPUAutoLayoutMode>(layout); }
template<typename V> inline bool gpuVariantIsSequence(const V& variant) { return !variant.index(); }
template<typename V> inline size_t gpuVariantSequenceSize(const V& variant) { return std::get<0>(variant).size(); }
template<typename V> inline double gpuVariantSequenceItem(const V& variant, size_t index) { return std::get<0>(variant)[index]; }
inline GPUColorDict gpuVariantDictionary(const GPUColor& variant) { return std::get<1>(variant); }
inline GPUExtent3DDict gpuVariantDictionary(const GPUExtent3D& variant) { return std::get<1>(variant); }
inline GPUOrigin2DDict gpuVariantDictionary(const GPUOrigin2D& variant) { return std::get<1>(variant); }
inline GPUOrigin3DDict gpuVariantDictionary(const GPUOrigin3D& variant) { return std::get<1>(variant); }

RefJSONObject toJSON(GPUBindGroupLayoutEntry);
RefJSONObject toJSON(GPUBufferDescriptor);
RefJSONObject toJSON(GPUColorDict);
RefJSONObject toJSON(GPUComputePassDescriptor);
RefJSONObject toJSON(GPUComputePassTimestampWrites);
RefJSONObject toJSON(GPUDrawElementImageDestination);
RefJSONObject toJSON(GPUDrawElementImageSource);
RefJSONObject toJSON(GPUExtent3DDict);
RefJSONObject toJSON(GPUExternalTextureDescriptor);
RefJSONObject toJSON(GPUFragmentState);
RefJSONObject toJSON(GPUImageCopyBuffer);
RefJSONObject toJSON(GPUImageCopyExternalImage);
RefJSONObject toJSON(GPUImageCopyTexture);
RefJSONObject toJSON(GPUImageCopyTextureTagged);
RefJSONObject toJSON(GPUImageDataLayout);
RefJSONObject toJSON(GPUObjectDescriptorBase);
RefJSONObject toJSON(GPUPipelineDescriptorBase);
RefJSONObject toJSON(GPUProgrammableStage);
RefJSONObject toJSON(GPUQuerySetDescriptor);
RefJSONObject toJSON(GPURenderBundleEncoderDescriptor);
RefJSONObject toJSON(GPURenderPassColorAttachment);
RefJSONObject toJSON(GPURenderPassDepthStencilAttachment);
RefJSONObject toJSON(GPURenderPassTimestampWrites);
RefJSONObject toJSON(GPURenderPipelineDescriptor);
RefJSONObject toJSON(GPUSamplerDescriptor);
RefJSONObject toJSON(GPUShaderModuleCompilationHint);
RefJSONObject toJSON(GPUTextureDescriptor);
RefJSONObject toJSON(GPUTextureViewDescriptor);
RefJSONObject toJSON(GPUVertexState);

}
