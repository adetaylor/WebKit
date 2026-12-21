// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2013 Adobe Systems Incorporated. All rights reserved.
// Copyright (C) 2024 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1. Redistributions of source code must retain the above
//    copyright notice, this list of conditions and the following
//    disclaimer.
// 2. Redistributions in binary form must reproduce the above
//    copyright notice, this list of conditions and the following
//    disclaimer in the documentation and/or other materials
//    provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS
// FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
// COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
// INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
// SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
// HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
// STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED
// OF THE POSSIBILITY OF SUCH DAMAGE.

internal import Darwin
internal import WebCore_Private.Core.CornerRadii
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatRoundedRect

@inline(always)
private func greater(_ a: Float, _ b: Float) -> Float {
    a < b ? b : a
}

@inline(always)
private func cornerRectIntercept(_ y: Float, _ cornerRect: WebCore.FloatRect) -> Float {
    cornerRect.width() * sqrtf(1 - (y * y) / (cornerRect.height() * cornerRect.height()))
}

extension WebCore.FloatRoundedRect {
    @cxx
    @implementation
    public func xIntercepts(_ y: Float) -> WebCore.FloatRoundedRect.OptionalXIntercepts {
        let rect = self.rect()
        if y < rect.y() || y > rect.maxY() {
            return .init()
        }

        if !hasNonZeroRadii() {
            return .init(WebCore.FloatRoundedRect.XIntercepts(minX: rect.x(), maxX: rect.maxX()))
        }

        let topLeftRect = topLeftCorner()
        let bottomLeftRect = bottomLeftCorner()

        var minXIntercept: Float
        if !topLeftRect.isEmpty() && y >= topLeftRect.y() && y < topLeftRect.maxY() {
            minXIntercept = topLeftRect.maxX() - cornerRectIntercept(topLeftRect.maxY() - y, topLeftRect)
        } else if !bottomLeftRect.isEmpty() && y >= bottomLeftRect.y() && y <= bottomLeftRect.maxY() {
            minXIntercept = bottomLeftRect.maxX() - cornerRectIntercept(y - bottomLeftRect.y(), bottomLeftRect)
        } else {
            minXIntercept = rect.x()
        }

        let topRightRect = topRightCorner()
        let bottomRightRect = bottomRightCorner()

        var maxXIntercept: Float
        if !topRightRect.isEmpty() && y >= topRightRect.y() && y <= topRightRect.maxY() {
            maxXIntercept = topRightRect.x() + cornerRectIntercept(topRightRect.maxY() - y, topRightRect)
        } else if !bottomRightRect.isEmpty() && y >= bottomRightRect.y() && y <= bottomRightRect.maxY() {
            maxXIntercept = bottomRightRect.x() + cornerRectIntercept(y - bottomRightRect.y(), bottomRightRect)
        } else {
            maxXIntercept = rect.maxX()
        }

        return .init(WebCore.FloatRoundedRect.XIntercepts(minX: minXIntercept, maxX: maxXIntercept))
    }

    @cxx
    @implementation
    public func isRenderable() -> Bool {
        let radii = self.radii()
        let rect = self.rect()
        let topLeft = radii.topLeft()
        let topRight = radii.topRight()
        let bottomLeft = radii.bottomLeft()
        let bottomRight = radii.bottomRight()
        return topLeft.width() >= 0 && topLeft.height() >= 0
            && bottomLeft.width() >= 0 && bottomLeft.height() >= 0
            && topRight.width() >= 0 && topRight.height() >= 0
            && bottomRight.width() >= 0 && bottomRight.height() >= 0
            && topLeft.width() + topRight.width() <= rect.width()
            && bottomLeft.width() + bottomRight.width() <= rect.width()
            && topLeft.height() + bottomLeft.height() <= rect.height()
            && topRight.height() + bottomRight.height() <= rect.height()
    }

    @cxx
    @implementation
    public mutating func inflateWithRadii(_ size: Float) {
        let old = rect()

        inflate(size)
        let inflated = rect()
        // Considering the inflation factor of shorter size to scale the radii seems appropriate here
        var factor: Float
        if inflated.width() < inflated.height() {
            factor = old.width() != 0 ? inflated.width() / old.width() : 0
        } else {
            factor = old.height() != 0 ? inflated.height() / old.height() : 0
        }

        var scaledRadii = radii()
        scaledRadii.scale(factor)
        setRadii(scaledRadii)
    }

    @cxx
    @implementation
    public mutating func adjustRadii() {
        var adjustedRadii = radii()
        let rect = self.rect()
        let topLeft = adjustedRadii.topLeft()
        let topRight = adjustedRadii.topRight()
        let bottomLeft = adjustedRadii.bottomLeft()
        let bottomRight = adjustedRadii.bottomRight()
        let maxRadiusWidth = greater(topLeft.width() + topRight.width(), bottomLeft.width() + bottomRight.width())
        let maxRadiusHeight = greater(topLeft.height() + bottomLeft.height(), topRight.height() + bottomRight.height())

        if maxRadiusWidth <= 0 || maxRadiusHeight <= 0 {
            adjustedRadii.scale(0.0)
            setRadii(adjustedRadii)
            return
        }
        let widthRatio = rect.width() / maxRadiusWidth
        let heightRatio = rect.height() / maxRadiusHeight
        adjustedRadii.scale(widthRatio < heightRatio ? widthRatio : heightRatio)
        setRadii(adjustedRadii)
    }

    // This is conservative; it does not test intrusion into the corner rects.
    @cxx
    @implementation
    public func intersectionIsRectangular(_ rect: WebCore.FloatRect) -> Bool {
        !(rect.intersects(topLeftCorner()) || rect.intersects(topRightCorner()) || rect.intersects(bottomLeftCorner())
            || rect.intersects(bottomRightCorner()))
    }
}
