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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.Gradient

extension WebCore.Gradient {
    /// Gradient::adjustParametersForTiledDrawing().
    @cxx
    @implementation
    public func adjustParametersForTiledDrawing(
        _ size: WebCore.FloatSize,
        _ srcRect: WebCore.FloatRect,
        _ spacing: WebCore.FloatSize
    ) -> WebCore.FloatSizeAndRect {
        let linear = Optional(fromCxx: linearData())
        var size = size
        var srcRect = srcRect
        if srcRect.isEmpty() || !spacing.isZero() {
            return WebCore.FloatSizeAndRect(first: size, second: srcRect)
        }
        if let data = linear {
            if data.point0.x() == data.point1.x() {
                size.setWidth(1)
                srcRect.setWidth(1)
                srcRect.setX(0)
            } else if data.point0.y() == data.point1.y() {
                size.setHeight(1)
                srcRect.setHeight(1)
                srcRect.setY(0)
            }
        }
        return WebCore.FloatSizeAndRect(first: size, second: srcRect)
    }

    /// Gradient::isZeroSize(): the gradient's two points are the same, and for a radial gradient its two radii too.
    @cxx
    @implementation
    public func isZeroSize() -> Bool {
        if let data = Optional(fromCxx: linearData()) {
            return data.point0.x() == data.point1.x() && data.point0.y() == data.point1.y()
        }
        if let data = Optional(fromCxx: radialData()) {
            return data.point0.x() == data.point1.x() && data.point0.y() == data.point1.y()
                && data.startRadius == data.endRadius
        }
        return false
    }
}

#endif // ENABLE_WEBCORE_SWIFT
