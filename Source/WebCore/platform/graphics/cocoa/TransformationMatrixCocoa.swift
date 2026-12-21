// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2024 Apple Inc. All rights reserved.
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

#if canImport(simd)

internal import WebCore_Private.Core.TransformationMatrix

internal import simd

extension WebCore.TransformationMatrix {
    @cxx
    @implementation
    public func toSIMDFloat4x4() -> simd_float4x4 {
        simd_float4x4(
            columns: (
                simd_float4(Float(m11()), Float(m12()), Float(m13()), Float(m14())),
                simd_float4(Float(m21()), Float(m22()), Float(m23()), Float(m24())),
                simd_float4(Float(m31()), Float(m32()), Float(m33()), Float(m34())),
                simd_float4(Float(m41()), Float(m42()), Float(m43()), Float(m44()))
            )
        )
    }

    @cxx
    @implementation
    public static func makeLookAt(_ origin: simd_float3, _ direction: simd_float3) -> WebCore.TransformationMatrix {
        var y = simd_make_float3(0.0, 1.0, 0.0)
        let z = -direction
        // NOTE: This could produce 0 if y and z are almost collinear. This behaviour copies ARKit
        let x = simd_normalize(simd_cross(y, z))
        y = simd_normalize(simd_cross(z, x))

        return WebCore.TransformationMatrix(
            Double(x[0]),
            Double(x[1]),
            Double(x[2]),
            0.0,
            Double(y[0]),
            Double(y[1]),
            Double(y[2]),
            0.0,
            Double(z[0]),
            Double(z[1]),
            Double(z[2]),
            0.0,
            Double(origin[0]),
            Double(origin[1]),
            Double(origin[2]),
            1.0
        )
    }
}

#endif // canImport(simd)
