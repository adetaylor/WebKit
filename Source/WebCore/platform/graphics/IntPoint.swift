// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2013 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.IntPoint
internal import WebCore_Private.Core.IntRect

extension WebCore.IntPoint {
    @cxx
    @implementation
    public func constrainedBetween(_ min: WebCore.IntPoint, _ max: WebCore.IntPoint) -> WebCore.IntPoint {
        let upperX = max.x() < x() ? max.x() : x()
        let upperY = max.y() < y() ? max.y() : y()
        return WebCore.IntPoint(
            min.x() < upperX ? upperX : min.x(),
            min.y() < upperY ? upperY : min.y()
        )
    }

    @cxx
    @implementation
    public func constrainedWithin(_ rect: WebCore.IntRect) -> WebCore.IntPoint {
        constrainedBetween(rect.minXMinYCorner(), rect.maxXMaxYCorner())
    }
}
