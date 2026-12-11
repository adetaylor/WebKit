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

internal import WebCore_Private.Core.GPUSupportedLimits
internal import WebCore_Private.Core.WebGPUSupportedLimits

extension WebCore.GPUSupportedLimits {
    @cxx
    @implementation
    func maxTextureDimension1D() -> UInt32 {
        m_backing.get().maxTextureDimension1D()
    }

    @cxx
    @implementation
    func maxTextureDimension2D() -> UInt32 {
        m_backing.get().maxTextureDimension2D()
    }

    @cxx
    @implementation
    func maxTextureDimension3D() -> UInt32 {
        m_backing.get().maxTextureDimension3D()
    }

    @cxx
    @implementation
    func maxTextureArrayLayers() -> UInt32 {
        m_backing.get().maxTextureArrayLayers()
    }

    @cxx
    @implementation
    func maxBindGroups() -> UInt32 {
        m_backing.get().maxBindGroups()
    }

    @cxx
    @implementation
    func maxBindGroupsPlusVertexBuffers() -> UInt32 {
        m_backing.get().maxBindGroupsPlusVertexBuffers()
    }

    @cxx
    @implementation
    func maxBindingsPerBindGroup() -> UInt32 {
        m_backing.get().maxBindingsPerBindGroup()
    }

    @cxx
    @implementation
    func maxDynamicUniformBuffersPerPipelineLayout() -> UInt32 {
        m_backing.get().maxDynamicUniformBuffersPerPipelineLayout()
    }

    @cxx
    @implementation
    func maxDynamicStorageBuffersPerPipelineLayout() -> UInt32 {
        m_backing.get().maxDynamicStorageBuffersPerPipelineLayout()
    }

    @cxx
    @implementation
    func maxSampledTexturesPerShaderStage() -> UInt32 {
        m_backing.get().maxSampledTexturesPerShaderStage()
    }

    @cxx
    @implementation
    func maxSamplersPerShaderStage() -> UInt32 {
        m_backing.get().maxSamplersPerShaderStage()
    }

    @cxx
    @implementation
    func maxStorageBuffersPerShaderStage() -> UInt32 {
        m_backing.get().maxStorageBuffersPerShaderStage()
    }

    @cxx
    @implementation
    func maxStorageTexturesPerShaderStage() -> UInt32 {
        m_backing.get().maxStorageTexturesPerShaderStage()
    }

    @cxx
    @implementation
    func maxUniformBuffersPerShaderStage() -> UInt32 {
        m_backing.get().maxUniformBuffersPerShaderStage()
    }

    @cxx
    @implementation
    func maxUniformBufferBindingSize() -> UInt64 {
        m_backing.get().maxUniformBufferBindingSize()
    }

    @cxx
    @implementation
    func maxStorageBufferBindingSize() -> UInt64 {
        m_backing.get().maxStorageBufferBindingSize()
    }

    @cxx
    @implementation
    func minUniformBufferOffsetAlignment() -> UInt32 {
        m_backing.get().minUniformBufferOffsetAlignment()
    }

    @cxx
    @implementation
    func minStorageBufferOffsetAlignment() -> UInt32 {
        m_backing.get().minStorageBufferOffsetAlignment()
    }

    @cxx
    @implementation
    func maxVertexBuffers() -> UInt32 {
        m_backing.get().maxVertexBuffers()
    }

    @cxx
    @implementation
    func maxBufferSize() -> UInt64 {
        m_backing.get().maxBufferSize()
    }

    @cxx
    @implementation
    func maxVertexAttributes() -> UInt32 {
        m_backing.get().maxVertexAttributes()
    }

    @cxx
    @implementation
    func maxVertexBufferArrayStride() -> UInt32 {
        m_backing.get().maxVertexBufferArrayStride()
    }

    @cxx
    @implementation
    func maxInterStageShaderVariables() -> UInt32 {
        m_backing.get().maxInterStageShaderVariables()
    }

    @cxx
    @implementation
    func maxColorAttachments() -> UInt32 {
        m_backing.get().maxColorAttachments()
    }

    @cxx
    @implementation
    func maxColorAttachmentBytesPerSample() -> UInt32 {
        m_backing.get().maxColorAttachmentBytesPerSample()
    }

    @cxx
    @implementation
    func maxComputeWorkgroupStorageSize() -> UInt32 {
        m_backing.get().maxComputeWorkgroupStorageSize()
    }

    @cxx
    @implementation
    func maxComputeInvocationsPerWorkgroup() -> UInt32 {
        m_backing.get().maxComputeInvocationsPerWorkgroup()
    }

    @cxx
    @implementation
    func maxComputeWorkgroupSizeX() -> UInt32 {
        m_backing.get().maxComputeWorkgroupSizeX()
    }

    @cxx
    @implementation
    func maxComputeWorkgroupSizeY() -> UInt32 {
        m_backing.get().maxComputeWorkgroupSizeY()
    }

    @cxx
    @implementation
    func maxComputeWorkgroupSizeZ() -> UInt32 {
        m_backing.get().maxComputeWorkgroupSizeZ()
    }

    @cxx
    @implementation
    func maxComputeWorkgroupsPerDimension() -> UInt32 {
        m_backing.get().maxComputeWorkgroupsPerDimension()
    }

    @cxx
    @implementation
    func maxStorageBuffersInFragmentStage() -> UInt32 {
        m_backing.get().maxStorageBuffersInFragmentStage()
    }

    @cxx
    @implementation
    func maxStorageTexturesInFragmentStage() -> UInt32 {
        m_backing.get().maxStorageTexturesInFragmentStage()
    }

    @cxx
    @implementation
    func maxStorageBuffersInVertexStage() -> UInt32 {
        m_backing.get().maxStorageBuffersInVertexStage()
    }

    @cxx
    @implementation
    func maxStorageTexturesInVertexStage() -> UInt32 {
        m_backing.get().maxStorageTexturesInVertexStage()
    }
}
