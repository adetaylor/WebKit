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
public func wgpuQuerySetDestroy(_ querySet: WGPUQuerySet) {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(querySet).destroy()
    }
}

@c
@implementation
public func wgpuQuerySetGetCount(_ querySet: WGPUQuerySet) -> UInt32 {
    autoreleasepool {
        WebGPU.CAPI.fromAPI(querySet).count()
    }
}

/// An unknown type, as for some invalid query sets, is the value that forces the width of the enum.
@c
@implementation
public func wgpuQuerySetGetType(_ querySet: WGPUQuerySet) -> WGPUQueryType {
    autoreleasepool {
        guard let type = Optional(fromCxx: WebGPU.CAPI.fromAPI(querySet).type()) else { return WGPUQueryType_Force32 }
        return toAPI(type)
    }
}

@c
@implementation
public func wgpuQuerySetSetLabel(_ querySet: WGPUQuerySet, _ label: WGPUStringView) {
    autoreleasepool {
        // Safety: the string view is the caller's, valid for the call. C++: CAPIQuerySet.mm:53
        WebGPU.CAPI.fromAPI(querySet).setLabel(unsafe WebGPU.CAPI.stringFromAPI(label))
    }
}
