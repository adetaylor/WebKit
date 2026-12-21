// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2003, 2006, 2009 Apple Inc. All rights reserved.
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2013 Xidorn Quan (quanxunzhen@gmail.com)
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1.  Redistributions of source code must retain the above copyright
//     notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.CornerRadii
internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatQuad
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatRoundedRect
internal import WebCore_Private.Core.FloatSize
internal import WebCore_Private.Core.GeometryUtilities
internal import WebCore_Private.Core.LayoutRect
internal import WebCore_Private.Core.LayoutRoundedRect
internal import WebCore_Private.Core.LayoutSize
internal import WebCore_Private.Core.LayoutUnit

@inline(always)
private func saturatingAdd(_ a: Int32, _ b: Int32) -> Int32 {
    let (sum, overflow) = a.addingReportingOverflow(b)
    return overflow ? Int32.max &+ (a < 0 ? 1 : 0) : sum
}

@inline(always)
private func saturatingSubtract(_ a: Int32, _ b: Int32) -> Int32 {
    let (difference, overflow) = a.subtractingReportingOverflow(b)
    return overflow ? Int32.max &+ (a < 0 ? 1 : 0) : difference
}

@inline(always)
private func greater(_ a: Int32, _ b: Int32) -> Int32 {
    a < b ? b : a
}

@inline(always)
private func toFloat(_ raw: Int32) -> Float {
    Float(Int(raw)) / 64
}

@inline(always)
private func layoutUnitRaw(_ value: Float) -> Int32 {
    let scaled = Double(value) * 64
    let converted = Int32(arm64TruncatingWithinRange: scaled)
    if scaled >= Double(Int(Int32.max)) {
        return Int32.max
    }
    if !(scaled > Double(Int(Int32.min))) {
        return Int32.min
    }
    return converted
}

@inline(always)
private func unit(_ raw: Int32) -> WebCore.LayoutUnit {
    WebCore.LayoutUnit.fromRawValue(raw)
}

@inline(always)
private func scaledCorner(_ corner: WebCore.LayoutSize, _ factor: Float) -> WebCore.LayoutSize {
    let width = layoutUnitRaw(toFloat(corner.width().rawValue()) * factor)
    let height = layoutUnitRaw(toFloat(corner.height().rawValue()) * factor)
    if width == 0 || height == 0 {
        return WebCore.LayoutSize()
    }
    return WebCore.LayoutSize(unit(width), unit(height))
}

@inline(always)
private func expandedCorner(_ corner: WebCore.LayoutSize, _ widthDelta: Int32, _ heightDelta: Int32) -> WebCore.LayoutSize {
    let width = corner.width().rawValue()
    let height = corner.height().rawValue()
    if width > 0 && height > 0 {
        return WebCore.LayoutSize(
            unit(greater(0, saturatingAdd(width, widthDelta))),
            unit(greater(0, saturatingAdd(height, heightDelta)))
        )
    }
    return corner
}

@inline(always)
private func maximumRadiusSums(_ radii: WebCore.LayoutRoundedRectRadii) -> (width: Int32, height: Int32) {
    let topLeft = radii.topLeft()
    let topRight = radii.topRight()
    let bottomLeft = radii.bottomLeft()
    let bottomRight = radii.bottomRight()
    let width = greater(
        saturatingAdd(topLeft.width().rawValue(), topRight.width().rawValue()),
        saturatingAdd(bottomLeft.width().rawValue(), bottomRight.width().rawValue())
    )
    let height = greater(
        saturatingAdd(topLeft.height().rawValue(), bottomLeft.height().rawValue()),
        saturatingAdd(topRight.height().rawValue(), bottomRight.height().rawValue())
    )
    return (width, height)
}

@inline(always)
private func floatRect(_ x: Int32, _ y: Int32, _ width: Int32, _ height: Int32) -> WebCore.FloatRect {
    WebCore.FloatRect(toFloat(x), toFloat(y), toFloat(width), toFloat(height))
}

extension WebCore.LayoutRoundedRectRadii {
    @cxx
    @implementation
    public func isZero() -> Bool {
        topLeft().isZero() && topRight().isZero() && bottomLeft().isZero() && bottomRight().isZero()
    }

    @cxx
    @implementation
    public mutating func scale(_ factor: Float) {
        if factor == 1 {
            return
        }

        // If either radius on a corner becomes zero, reset both radii on that corner.
        setTopLeft(scaledCorner(topLeft(), factor))
        setTopRight(scaledCorner(topRight(), factor))
        setBottomLeft(scaledCorner(bottomLeft(), factor))
        setBottomRight(scaledCorner(bottomRight(), factor))
    }

    @cxx
    @implementation
    public mutating func expand(
        _ topWidth: WebCore.LayoutUnit,
        _ bottomWidth: WebCore.LayoutUnit,
        _ leftWidth: WebCore.LayoutUnit,
        _ rightWidth: WebCore.LayoutUnit
    ) {
        let top = topWidth.rawValue()
        let bottom = bottomWidth.rawValue()
        let left = leftWidth.rawValue()
        let right = rightWidth.rawValue()
        setTopLeft(expandedCorner(topLeft(), left, top))
        setTopRight(expandedCorner(topRight(), right, top))
        setBottomLeft(expandedCorner(bottomLeft(), left, bottom))
        setBottomRight(expandedCorner(bottomRight(), right, bottom))
    }
}

extension WebCore.LayoutRoundedRect {
    @cxx
    @implementation
    public mutating func inflateWithRadii(_ amount: WebCore.LayoutUnit) {
        let old = rect()
        let oldWidth = old.width().rawValue()
        let oldHeight = old.height().rawValue()
        let delta = amount.rawValue()

        var x = old.x().rawValue()
        var y = old.y().rawValue()
        var width = oldWidth
        var height = oldHeight
        var dx = delta
        var dy = delta
        if delta < 0 {
            let negatedWidth = oldWidth == Int32.min ? Int32.max : -oldWidth
            let negatedHeight = oldHeight == Int32.min ? Int32.max : -oldHeight
            dx = greater(negatedWidth / 2, delta)
            dy = greater(negatedHeight / 2, delta)
        }
        x = saturatingSubtract(x, dx)
        width = saturatingAdd(saturatingAdd(width, dx), dx)
        y = saturatingSubtract(y, dy)
        height = saturatingAdd(saturatingAdd(height, dy), dy)
        setRect(WebCore.LayoutRect(unit(x), unit(y), unit(width), unit(height)))

        // Considering the inflation factor of shorter size to scale the radii seems appropriate here
        var factor: Float
        if width < height {
            factor = oldWidth != 0 ? toFloat(width) / toFloat(oldWidth) : 0.0
        } else {
            factor = oldHeight != 0 ? toFloat(height) / toFloat(oldHeight) : 0.0
        }

        var scaledRadii = radii()
        scaledRadii.scale(factor)
        setRadii(scaledRadii)
    }
}

extension WebCore.LayoutRoundedRectRadii {
    @cxx
    @implementation
    public mutating func setRadiiForEdges(
        _ radii: WebCore.LayoutRoundedRectRadii,
        _ includeEdges: WebCore.LayoutRoundedRectRadii.IncludedEdges
    ) {
        if includeEdges.top() {
            if includeEdges.left() {
                setTopLeft(radii.topLeft())
            }
            if includeEdges.right() {
                setTopRight(radii.topRight())
            }
        }
        if includeEdges.bottom() {
            if includeEdges.left() {
                setBottomLeft(radii.bottomLeft())
            }
            if includeEdges.right() {
                setBottomRight(radii.bottomRight())
            }
        }
    }

    @cxx
    @implementation
    public func areRenderableInRect(_ rect: WebCore.LayoutRect) -> Bool {
        let topLeft = self.topLeft()
        let topRight = self.topRight()
        let bottomLeft = self.bottomLeft()
        let bottomRight = self.bottomRight()
        let rectWidth = rect.width().rawValue()
        let rectHeight = rect.height().rawValue()
        return topLeft.width().rawValue() >= 0 && topLeft.height().rawValue() >= 0
            && bottomLeft.width().rawValue() >= 0 && bottomLeft.height().rawValue() >= 0
            && topRight.width().rawValue() >= 0 && topRight.height().rawValue() >= 0
            && bottomRight.width().rawValue() >= 0 && bottomRight.height().rawValue() >= 0
            && saturatingAdd(topLeft.width().rawValue(), topRight.width().rawValue()) <= rectWidth
            && saturatingAdd(bottomLeft.width().rawValue(), bottomRight.width().rawValue()) <= rectWidth
            && saturatingAdd(topLeft.height().rawValue(), bottomLeft.height().rawValue()) <= rectHeight
            && saturatingAdd(topRight.height().rawValue(), bottomRight.height().rawValue()) <= rectHeight
    }

    @cxx
    @implementation
    public mutating func makeRenderableInRect(_ rect: WebCore.LayoutRect) {
        var sums = maximumRadiusSums(self)

        if sums.width <= 0 || sums.height <= 0 {
            scale(0)
            return
        }

        let rectWidth = toFloat(rect.width().rawValue())
        let rectHeight = toFloat(rect.height().rawValue())
        var widthRatio = rectWidth / toFloat(sums.width)
        var heightRatio = rectHeight / toFloat(sums.height)
        scale(widthRatio < heightRatio ? widthRatio : heightRatio)

        if !areRenderableInRect(rect) {
            sums = maximumRadiusSums(self)

            widthRatio = rectWidth / toFloat(sums.width)
            heightRatio = rectHeight / toFloat(sums.height)
            scale(widthRatio < heightRatio ? widthRatio : heightRatio)
        }
    }
}

extension WebCore.LayoutRoundedRect {
    @cxx
    @implementation
    public func isRenderable() -> Bool {
        radii().areRenderableInRect(rect())
    }

    @cxx
    @implementation
    public mutating func adjustRadii() {
        var adjustedRadii = radii()
        adjustedRadii.makeRenderableInRect(rect())
        setRadii(adjustedRadii)
    }

    @cxx
    @implementation
    public func intersectsQuad(_ quad: WebCore.FloatQuad) -> Bool {
        let rect = self.rect()
        let x = rect.x().rawValue()
        let y = rect.y().rawValue()
        let maxX = saturatingAdd(x, rect.width().rawValue())
        let maxY = saturatingAdd(y, rect.height().rawValue())
        if !quad.intersectsRect(floatRect(x, y, rect.width().rawValue(), rect.height().rawValue())) {
            return false
        }

        let radii = self.radii()

        let topLeft = radii.topLeft()
        if !topLeft.isEmpty() {
            let width = topLeft.width().rawValue()
            let height = topLeft.height().rawValue()
            if quad.intersectsRect(floatRect(x, y, width, height)) {
                let center = WebCore.FloatPoint(toFloat(saturatingAdd(x, width)), toFloat(saturatingAdd(y, height)))
                let size = WebCore.FloatSize(toFloat(width), toFloat(height))
                if !quad.intersectsEllipse(center, size) {
                    return false
                }
            }
        }

        let topRight = radii.topRight()
        if !topRight.isEmpty() {
            let width = topRight.width().rawValue()
            let height = topRight.height().rawValue()
            if quad.intersectsRect(floatRect(saturatingSubtract(maxX, width), y, width, height)) {
                let center = WebCore.FloatPoint(
                    toFloat(saturatingSubtract(maxX, width)),
                    toFloat(saturatingAdd(y, height))
                )
                let size = WebCore.FloatSize(toFloat(width), toFloat(height))
                if !quad.intersectsEllipse(center, size) {
                    return false
                }
            }
        }

        let bottomLeft = radii.bottomLeft()
        if !bottomLeft.isEmpty() {
            let width = bottomLeft.width().rawValue()
            let height = bottomLeft.height().rawValue()
            if quad.intersectsRect(floatRect(x, saturatingSubtract(maxY, height), width, height)) {
                let center = WebCore.FloatPoint(
                    toFloat(saturatingAdd(x, width)),
                    toFloat(saturatingSubtract(maxY, height))
                )
                let size = WebCore.FloatSize(toFloat(width), toFloat(height))
                if !quad.intersectsEllipse(center, size) {
                    return false
                }
            }
        }

        let bottomRight = radii.bottomRight()
        if !bottomRight.isEmpty() {
            let width = bottomRight.width().rawValue()
            let height = bottomRight.height().rawValue()
            if quad.intersectsRect(
                floatRect(saturatingSubtract(maxX, width), saturatingSubtract(maxY, height), width, height)
            ) {
                let center = WebCore.FloatPoint(
                    toFloat(saturatingSubtract(maxX, width)),
                    toFloat(saturatingSubtract(maxY, height))
                )
                let size = WebCore.FloatSize(toFloat(width), toFloat(height))
                if !quad.intersectsEllipse(center, size) {
                    return false
                }
            }
        }

        return true
    }

    @cxx
    @implementation
    public func contains(_ otherRect: WebCore.LayoutRect) -> Bool {
        let rect = self.rect()
        if !rect.contains(otherRect) || !isRenderable() {
            return false
        }

        let x = rect.x().rawValue()
        let y = rect.y().rawValue()
        let maxX = saturatingAdd(x, rect.width().rawValue())
        let maxY = saturatingAdd(y, rect.height().rawValue())
        let otherX = otherRect.x().rawValue()
        let otherY = otherRect.y().rawValue()
        let otherMaxX = saturatingAdd(otherX, otherRect.width().rawValue())
        let otherMaxY = saturatingAdd(otherY, otherRect.height().rawValue())
        let radii = self.radii()

        let topLeft = radii.topLeft()
        if !topLeft.isEmpty() {
            let width = topLeft.width().rawValue()
            let height = topLeft.height().rawValue()
            let center = WebCore.FloatPoint(toFloat(saturatingAdd(x, width)), toFloat(saturatingAdd(y, height)))
            if toFloat(otherX) <= center.x() && toFloat(otherY) <= center.y() {
                if !ellipseContainsPoint(
                    center,
                    WebCore.FloatSize(toFloat(width), toFloat(height)),
                    WebCore.FloatPoint(toFloat(otherX), toFloat(otherY))
                ) {
                    return false
                }
            }
        }

        let topRight = radii.topRight()
        if !topRight.isEmpty() {
            let width = topRight.width().rawValue()
            let height = topRight.height().rawValue()
            let center = WebCore.FloatPoint(
                toFloat(saturatingSubtract(maxX, width)),
                toFloat(saturatingAdd(y, height))
            )
            if toFloat(otherMaxX) >= center.x() && toFloat(otherY) <= center.y() {
                if !ellipseContainsPoint(
                    center,
                    WebCore.FloatSize(toFloat(width), toFloat(height)),
                    WebCore.FloatPoint(toFloat(otherMaxX), toFloat(otherY))
                ) {
                    return false
                }
            }
        }

        let bottomLeft = radii.bottomLeft()
        if !bottomLeft.isEmpty() {
            let width = bottomLeft.width().rawValue()
            let height = bottomLeft.height().rawValue()
            let center = WebCore.FloatPoint(
                toFloat(saturatingAdd(x, width)),
                toFloat(saturatingSubtract(maxY, height))
            )
            if toFloat(otherX) <= center.x() && toFloat(otherMaxY) >= center.y() {
                if !ellipseContainsPoint(
                    center,
                    WebCore.FloatSize(toFloat(width), toFloat(height)),
                    WebCore.FloatPoint(toFloat(otherX), toFloat(otherMaxY))
                ) {
                    return false
                }
            }
        }

        let bottomRight = radii.bottomRight()
        if !bottomRight.isEmpty() {
            let width = bottomRight.width().rawValue()
            let height = bottomRight.height().rawValue()
            let center = WebCore.FloatPoint(
                toFloat(saturatingSubtract(maxX, width)),
                toFloat(saturatingSubtract(maxY, height))
            )
            if toFloat(otherMaxX) >= center.x() && toFloat(otherMaxY) >= center.y() {
                if !ellipseContainsPoint(
                    center,
                    WebCore.FloatSize(toFloat(width), toFloat(height)),
                    WebCore.FloatPoint(toFloat(otherMaxX), toFloat(otherMaxY))
                ) {
                    return false
                }
            }
        }

        return true
    }

    @cxx
    @implementation
    public func pixelSnappedRoundedRectForPainting(_ deviceScaleFactor: Float) -> WebCore.FloatRoundedRect {
        let originalRect = rect()
        let originalWidth = originalRect.width().rawValue()
        let originalHeight = originalRect.height().rawValue()
        if originalRect.isEmpty() {
            return WebCore.FloatRoundedRect(
                floatRect(originalRect.x().rawValue(), originalRect.y().rawValue(), originalWidth, originalHeight),
                WebCore.CornerRadii(radii())
            )
        }

        let pixelSnappedRect = WebCore.snapRectToDevicePixels(originalRect, deviceScaleFactor)

        if !isRenderable() {
            return WebCore.FloatRoundedRect(pixelSnappedRect, WebCore.CornerRadii(radii()))
        }

        // Snapping usually does not alter size, but when it does, we need to make sure that the final rect is still renderable by distributing the size delta proportionally.
        var adjustedRadii = WebCore.CornerRadii(radii())
        adjustedRadii.scale(
            pixelSnappedRect.width() / toFloat(originalWidth),
            pixelSnappedRect.height() / toFloat(originalHeight)
        )
        var snappedRoundedRect = WebCore.FloatRoundedRect(pixelSnappedRect, adjustedRadii)
        if !snappedRoundedRect.isRenderable() {
            // Floating point mantissa overflow can produce a non-renderable rounded rect.
            adjustedRadii.shrink(1 / deviceScaleFactor)
            snappedRoundedRect.setRadii(adjustedRadii)
        }
        return snappedRoundedRect
    }
}
