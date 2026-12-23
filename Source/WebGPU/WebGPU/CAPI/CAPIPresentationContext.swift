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

@c
@implementation
public func wgpuSurfaceCapabilitiesFreeMembers(_ surfaceCapabilities: WGPUSurfaceCapabilities) {
    // The arrays that wgpuSurfaceGetCapabilities() returns are static, so there is nothing to free.
}

@c
@implementation
public func wgpuSurfaceUnconfigure(_ surface: WGPUSurface) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(surface).unconfigure()
    }
}

@c
@implementation
public func wgpuSurfacePresent(_ surface: WGPUSurface) -> WGPUStatus {
    autoreleasepool {
        let presentationContext = WebGPU.CAPI.fromAPI(surface)
        guard presentationContext.isValid() else {
            return WGPUStatus_Error
        }
        presentationContext.present(0)
        return WGPUStatus_Success
    }
}

@c
@implementation
public func wgpuSurfaceSetLabel(_ surface: WGPUSurface, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIPresentationContext.mm:130
        WebGPU.CAPI.fromAPI(surface).setLabel(consuming: unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
