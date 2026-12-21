// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2004, 2006, 2007 Apple Inc. All rights reserved.
// Copyright (C) 2005 Nokia. All rights reserved.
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

internal import WebCore_Private.Core.AffineTransform
internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.TransformationMatrix

#if canImport(Darwin)
internal import Darwin
#elseif canImport(ucrt)
internal import ucrt
#elseif canImport(Glibc)
internal import Glibc
#endif

extension WebCore.FloatPoint {
    @cxx
    @implementation
    public func constrainedBetween(_ min: WebCore.FloatPoint, _ max: WebCore.FloatPoint) -> WebCore.FloatPoint {
        let upperX = x() < max.x() ? x() : max.x()
        let upperY = y() < max.y() ? y() : max.y()
        return .init(
            min.x() < upperX ? upperX : min.x(),
            min.y() < upperY ? upperY : min.y()
        )
    }

    @cxx
    @implementation
    public func constrainedWithin(_ rect: WebCore.FloatRect) -> WebCore.FloatPoint {
        constrainedBetween(rect.minXMinYCorner(), rect.maxXMaxYCorner())
    }

    @cxx
    @implementation
    public mutating func normalize() {
        let tempLength = length()

        if tempLength != 0 {
            set(x() / tempLength, y() / tempLength)
        }
    }

    @cxx
    @implementation
    public func slopeAngleRadians() -> Float {
        atan2f(y(), x())
    }

    @cxx
    @implementation
    public func matrixTransform(_ transform: WebCore.AffineTransform) -> WebCore.FloatPoint {
        var newX: Double = 0
        var newY: Double = 0
        transform.map(Double(x()), Double(y()), &newX, &newY)
        return .init(Float(newX), Float(newY))
    }

    @cxx
    @implementation
    public func matrixTransform(_ transform: WebCore.TransformationMatrix) -> WebCore.FloatPoint {
        var newX: Double = 0
        var newY: Double = 0
        transform.map(Double(x()), Double(y()), &newX, &newY)
        return .init(Float(newX), Float(newY))
    }

    @cxx
    @implementation
    public static func narrowPrecision(_ x: Double, _ y: Double) -> WebCore.FloatPoint {
        .init(Float(x), Float(y))
    }
}
