// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2003-2023 Apple Inc. All rights reserved.
// Copyright (C) 2014 Google Inc. All rights reserved.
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

internal import WebCore_Private.Core.FloatSize

extension WebCore.FloatSize {
    @cxx
    @implementation
    public func constrainedBetween(_ min: WebCore.FloatSize, _ max: WebCore.FloatSize) -> WebCore.FloatSize {
        let upperWidth = width() < max.width() ? width() : max.width()
        let upperHeight = height() < max.height() ? height() : max.height()
        return .init(
            min.width() < upperWidth ? upperWidth : min.width(),
            min.height() < upperHeight ? upperHeight : min.height()
        )
    }

    @cxx
    @implementation
    public func isExpressibleAsIntSize() -> Bool {
        width() > -2147483648.0 && width() < 2147483648.0
            && height() > -2147483648.0 && height() < 2147483648.0
    }

    @cxx
    @implementation
    public static func narrowPrecision(_ width: Double, _ height: Double) -> WebCore.FloatSize {
        .init(Float(width), Float(height))
    }
}
