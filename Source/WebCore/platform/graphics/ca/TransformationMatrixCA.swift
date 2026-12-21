// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2010 Apple Inc. All rights reserved.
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

#if canImport(QuartzCore)

internal import WebCore_Private.Core.TransformationMatrix

internal import QuartzCore

extension WebCore.TransformationMatrix {
    @cxx
    @implementation
    public func toCATransform3D() -> CATransform3D {
        CATransform3D(
            m11: CGFloat(Float(m11())),
            m12: CGFloat(Float(m12())),
            m13: CGFloat(Float(m13())),
            m14: CGFloat(Float(m14())),
            m21: CGFloat(Float(m21())),
            m22: CGFloat(Float(m22())),
            m23: CGFloat(Float(m23())),
            m24: CGFloat(Float(m24())),
            m31: CGFloat(Float(m31())),
            m32: CGFloat(Float(m32())),
            m33: CGFloat(Float(m33())),
            m34: CGFloat(Float(m34())),
            m41: CGFloat(Float(m41())),
            m42: CGFloat(Float(m42())),
            m43: CGFloat(Float(m43())),
            m44: CGFloat(Float(m44()))
        )
    }
}

#endif // canImport(QuartzCore)
