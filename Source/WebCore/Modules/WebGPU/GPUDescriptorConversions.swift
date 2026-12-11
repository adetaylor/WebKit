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

internal import CxxStdlib
internal import WebCore_Private.Core.GPUBufferDescriptor
internal import WebCore_Private.Core.GPUCommandEncoderDescriptor
internal import WebCore_Private.Core.GPUQuerySetDescriptor
internal import WebCore_Private.Core.GPURequestAdapterOptions
internal import WebCore_Private.Core.GPUSamplerDescriptor
internal import WebCore_Private.Core.WebGPUCppAPI
internal import wtf

// FIXME: WTF::ASCIILiteral has no safe Swift constructor.
func asciiString(_ text: Swift.String) -> WTF.String {
    assert(text.utf8.allSatisfy { $0 < 0x80 })
    return WTF.String(WTF.latin1CharactersOfBytes(text.utf8.span))
}

extension WebCore {
    static func convertToBacking(_ descriptor: WebCore.GPUBufferDescriptor) -> WebGPU.BufferDescriptor {
        WebGPU.BufferDescriptor(
            label: descriptor.label,
            usage: WebCore.convertBufferUsageFlagsToBacking(descriptor.usage),
            size: descriptor.size,
            mappedAtCreation: descriptor.mappedAtCreation
        )
    }

    @cxx
    @implementation
    static func convertToBacking(_ descriptor: WebCore.GPUCommandEncoderDescriptor) -> WebGPU.CommandEncoderDescriptor {
        WebGPU.CommandEncoderDescriptor(label: descriptor.label)
    }

    @cxx
    @implementation
    static func convertToBacking(_ descriptor: WebCore.GPUQuerySetDescriptor) -> WebGPU.QuerySetDescriptor {
        WebGPU.QuerySetDescriptor(
            label: descriptor.label,
            type: WebCore.convertToBacking(descriptor.type),
            count: descriptor.count
        )
    }

    static func convertToBacking(_ descriptor: WebCore.GPUSamplerDescriptor) -> WebGPU.SamplerDescriptor {
        let compare =
            Optional(fromCxx: descriptor.compare).map { WebCore.OptionalWebGPUCompareFunction(WebCore.convertToBacking($0)) } ?? .init()
        return WebGPU.SamplerDescriptor(
            label: descriptor.label,
            addressModeU: WebCore.convertToBacking(descriptor.addressModeU),
            addressModeV: WebCore.convertToBacking(descriptor.addressModeV),
            addressModeW: WebCore.convertToBacking(descriptor.addressModeW),
            magFilter: WebCore.convertToBacking(descriptor.magFilter),
            minFilter: WebCore.convertToBacking(descriptor.minFilter),
            mipmapFilter: WebCore.convertToBacking(descriptor.mipmapFilter),
            lodMinClamp: descriptor.lodMinClamp,
            lodMaxClamp: descriptor.lodMaxClamp,
            compare: compare,
            maxAnisotropy: descriptor.maxAnisotropy
        )
    }

    @cxx
    @implementation
    static func convertToBacking(_ options: WebCore.GPURequestAdapterOptions) -> WebGPU.RequestAdapterOptions {
        let powerPreference =
            Optional(fromCxx: options.powerPreference).map { WebCore.OptionalWebGPUPowerPreference(WebCore.convertToBacking($0)) }
            ?? .init()
        return WebGPU.RequestAdapterOptions(
            powerPreference: powerPreference,
            forceFallbackAdapter: options.forceFallbackAdapter,
            xrCompatible: options.xrCompatible
        )
    }
}
