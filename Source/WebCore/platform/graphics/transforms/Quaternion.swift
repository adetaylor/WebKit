// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2023 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.CompositeOperation
internal import WebCore_Private.Core.FloatPoint3D
internal import WebCore_Private.Core.Quaternion

#if canImport(Darwin)
internal import Darwin
#elseif canImport(ucrt)
internal import ucrt
#elseif canImport(Glibc)
internal import Glibc
#endif

@inline(always)
private func contractedMultiplyAdd(_ sum: Float, _ a: Float, _ b: Float) -> Float {
    #if arch(arm64)
    sum.addingProduct(a, b)
    #else
    sum + a * b
    #endif
}

extension WebCore.Quaternion {
    // Perform a spherical linear interpolation between the two
    // passed quaternions with 0 <= t <= 1.
    @cxx
    @implementation
    public mutating func slerp(_ other: WebCore.Quaternion, _ t: Double) -> WebCore.Quaternion {
        let epsilon = 1e-5
        var copy = self

        var cosHalfAngle = contractedMultiplyAdd(
            contractedMultiplyAdd(contractedMultiplyAdd(other.y * copy.y, copy.x, other.x), copy.z, other.z),
            copy.w,
            other.w
        )

        if cosHalfAngle < 0.0 {
            copy.x = -copy.x
            copy.y = -copy.y
            copy.z = -copy.z
            copy.w = -copy.w
            cosHalfAngle = -cosHalfAngle
        }

        if cosHalfAngle > 1 {
            cosHalfAngle = 1
        }

        let sinHalfAngle = contractedMultiplyAdd(1.0, -cosHalfAngle, cosHalfAngle).squareRoot()
        if sinHalfAngle < epsilon {
            // Quaternions share common axis and angle.
            return self
        }

        let halfAngle = acos(cosHalfAngle)
        let scale = sin((1 - t) * halfAngle) / sinHalfAngle
        let invscale = sin(t * halfAngle) / sinHalfAngle

        return WebCore.Quaternion(
            x: contractedMultiplyAdd(other.x * invscale, copy.x, scale),
            y: contractedMultiplyAdd(other.y * invscale, copy.y, scale),
            z: contractedMultiplyAdd(other.z * invscale, copy.z, scale),
            w: contractedMultiplyAdd(other.w * invscale, copy.w, scale)
        )
    }

    // Compute quaternion multiplication
    @cxx
    @implementation
    public func accumulate(_ other: WebCore.Quaternion) -> WebCore.Quaternion {
        WebCore.Quaternion(
            x: contractedMultiplyAdd(
                contractedMultiplyAdd(contractedMultiplyAdd(other.w * x, w, other.x), y, other.z),
                -z,
                other.y
            ),
            y: contractedMultiplyAdd(
                contractedMultiplyAdd(contractedMultiplyAdd(-(other.z * x), w, other.y), y, other.w),
                z,
                other.x
            ),
            z: contractedMultiplyAdd(
                contractedMultiplyAdd(contractedMultiplyAdd(other.y * x, w, other.z), -y, other.x),
                z,
                other.w
            ),
            w: contractedMultiplyAdd(
                contractedMultiplyAdd(contractedMultiplyAdd(-(other.x * x), w, other.w), -y, other.y),
                -z,
                other.z
            )
        )
    }

    @cxx
    @implementation
    public func conjugate() -> WebCore.Quaternion {
        WebCore.Quaternion(x: -x, y: -y, z: -z, w: w)
    }

    // Rotate the passed vector by this (unit) quaternion, as v + 2w(u × v) + 2u × (u × v) with u the vector part.
    @cxx
    @implementation
    public func rotate(_ vector: WebCore.FloatPoint3D) -> WebCore.FloatPoint3D {
        let ux = Float(x)
        let uy = Float(y)
        let uz = Float(z)
        let vx = vector.x()
        let vy = vector.y()
        let vz = vector.z()

        let tx = contractedMultiplyAdd(-(uz * vy), uy, vz) * 2
        let ty = contractedMultiplyAdd(-(ux * vz), uz, vx) * 2
        let tz = contractedMultiplyAdd(-(uy * vx), ux, vy) * 2
        let utx = contractedMultiplyAdd(-(uz * ty), uy, tz)
        let uty = contractedMultiplyAdd(-(ux * tz), uz, tx)
        let utz = contractedMultiplyAdd(-(uy * tx), ux, ty)

        return WebCore.FloatPoint3D(
            Float(contractedMultiplyAdd(Double(vx), w, Double(tx)) + Double(utx)),
            Float(contractedMultiplyAdd(Double(vy), w, Double(ty)) + Double(uty)),
            Float(contractedMultiplyAdd(Double(vz), w, Double(tz)) + Double(utz))
        )
    }

    @cxx
    @implementation
    public mutating func interpolate(
        _ other: WebCore.Quaternion,
        _ progress: Double,
        _ compositeOperation: WebCore.CompositeOperation
    ) -> WebCore.Quaternion {
        if compositeOperation.rawValue == WebCore.CompositeOperation.Accumulate.rawValue {
            return accumulate(other)
        }
        return slerp(other, progress)
    }
}
