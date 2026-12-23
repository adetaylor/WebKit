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
public func wgpuTextureDestroy(_ texture: WGPUTexture) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).destroy()
    }
}

@c
@implementation
public func wgpuTextureGetDepthOrArrayLayers(_ texture: WGPUTexture) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).depthOrArrayLayers()
    }
}

@c
@implementation
public func wgpuTextureGetDimension(_ texture: WGPUTexture) -> WGPUTextureDimension {
    autoreleasepool {
        toAPI(WebGPU.CAPI.fromAPI(texture).dimension())
    }
}

/// A format that the implementation does not know, as for some invalid textures, is Undefined.
@c
@implementation
public func wgpuTextureGetFormat(_ texture: WGPUTexture) -> WGPUTextureFormat {
    autoreleasepool {
        guard let format = Optional(fromCxx: WebGPU.CAPI.fromAPI(texture).optionalFormat()) else { return WGPUTextureFormat_Undefined }
        return toAPI(format)
    }
}

@c
@implementation
public func wgpuTextureGetHeight(_ texture: WGPUTexture) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).height()
    }
}

@c
@implementation
public func wgpuTextureGetWidth(_ texture: WGPUTexture) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).width()
    }
}

@c
@implementation
public func wgpuTextureGetMipLevelCount(_ texture: WGPUTexture) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).mipLevelCount()
    }
}

@c
@implementation
public func wgpuTextureGetSampleCount(_ texture: WGPUTexture) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(texture).sampleCount()
    }
}

@c
@implementation
public func wgpuTextureGetUsage(_ texture: WGPUTexture) -> WGPUTextureUsage {
    autoreleasepool {
        textureUsageToAPI(WebGPU.CAPI.fromAPI(texture).usage().toRaw())
    }
}

@c
@implementation
public func wgpuTextureSetLabel(_ texture: WGPUTexture, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPITexture.mm:70
        WebGPU.CAPI.fromAPI(texture).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
