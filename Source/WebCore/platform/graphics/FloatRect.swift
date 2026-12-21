// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2003, 2006, 2007 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatSize
internal import WebCore_Private.Core.IntPoint
internal import WebCore_Private.Core.IntRect
internal import WebCore_Private.Core.IntSize

#if canImport(Darwin)
internal import Darwin
#elseif canImport(ucrt)
internal import ucrt
#elseif canImport(Glibc)
internal import Glibc
#endif

private func isWithinInt32Range(_ value: Float) -> Bool {
    value > -2147483648.0 && value < 2147483648.0
}

private func clampedToInt32(_ value: Float) -> Int32 {
    if value >= 2147483648.0 {
        return Int32.max
    }
    if !(value > -2147483648.0) {
        return Int32.min
    }
    return Int32(value)
}

private func isZeroSize(_ size: WebCore.FloatSize) -> Bool {
    let width = size.width()
    let height = size.height()
    let absoluteWidth = width < 0 ? -width : width
    let absoluteHeight = height < 0 ? -height : height
    return absoluteWidth < 0x1p-23 && absoluteHeight < 0x1p-23
}

extension WebCore.FloatRect {
    @cxx
    @implementation
    public static func narrowPrecision(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> WebCore.FloatRect {
        .init(Float(x), Float(y), Float(width), Float(height))
    }

    @cxx
    @implementation
    public func isExpressibleAsIntRect() -> Bool {
        isWithinInt32Range(x()) && isWithinInt32Range(y())
            && isWithinInt32Range(width()) && isWithinInt32Range(height())
            && isWithinInt32Range(maxX()) && isWithinInt32Range(maxY())
    }

    @cxx
    @implementation
    public func inclusivelyIntersects(_ other: WebCore.FloatRect) -> Bool {
        width() >= 0 && height() >= 0 && other.width() >= 0 && other.height() >= 0
            && x() <= other.maxX() && other.x() <= maxX() && y() <= other.maxY() && other.y() <= maxY()
    }

    @cxx
    @implementation
    public func intersects(_ other: WebCore.FloatRect) -> Bool {
        // Checking emptiness handles negative widths and heights as well as zero.
        !isEmpty() && !other.isEmpty()
            && x() < other.maxX() && other.x() < maxX()
            && y() < other.maxY() && other.y() < maxY()
    }

    @cxx
    @implementation
    public func contains(_ other: WebCore.FloatRect) -> Bool {
        x() <= other.x() && maxX() >= other.maxX()
            && y() <= other.y() && maxY() >= other.maxY()
    }

    @cxx
    @implementation
    public func contains(_ point: WebCore.FloatPoint, _ containsMode: WebCore.FloatRect.ContainsMode) -> Bool {
        if containsMode.rawValue == WebCore.FloatRect.InsideOrOnStroke.rawValue {
            return contains(point.x(), point.y())
        }
        return x() < point.x() && maxX() > point.x() && y() < point.y() && maxY() > point.y()
    }

    @cxx
    @implementation
    public mutating func intersect(_ other: WebCore.FloatRect) {
        let otherX = other.x()
        let otherY = other.y()
        let otherMaxX = other.maxX()
        let otherMaxY = other.maxY()
        let thisX = x()
        let thisY = y()
        let thisMaxX = maxX()
        let thisMaxY = maxY()
        var l = thisX < otherX ? otherX : thisX
        var t = thisY < otherY ? otherY : thisY
        var r = otherMaxX < thisMaxX ? otherMaxX : thisMaxX
        var b = otherMaxY < thisMaxY ? otherMaxY : thisMaxY

        // Return a clean empty rectangle for non-intersecting cases.
        if l >= r || t >= b {
            l = 0
            t = 0
            r = 0
            b = 0
        }

        shiftEdgesTo(l, t, r, b)
    }

    @cxx
    @implementation
    public mutating func edgeInclusiveIntersect(_ other: WebCore.FloatRect) -> Bool {
        let otherX = other.x()
        let otherY = other.y()
        let otherMaxX = other.maxX()
        let otherMaxY = other.maxY()
        let thisX = x()
        let thisY = y()
        let thisMaxX = maxX()
        let thisMaxY = maxY()
        var locationX = thisX < otherX ? otherX : thisX
        var locationY = thisY < otherY ? otherY : thisY
        var maxPointX = otherMaxX < thisMaxX ? otherMaxX : thisMaxX
        var maxPointY = otherMaxY < thisMaxY ? otherMaxY : thisMaxY

        var intersects = true

        // Return a clean empty rectangle for non-intersecting cases.
        if locationX > maxPointX || locationY > maxPointY {
            locationX = 0
            locationY = 0
            maxPointX = 0
            maxPointY = 0
            intersects = false
        }

        shiftEdgesTo(locationX, locationY, maxPointX, maxPointY)
        return intersects
    }

    @cxx
    @implementation
    public mutating func unite(_ other: WebCore.FloatRect) {
        // Handle empty special cases first.
        if other.isEmpty() {
            return
        }
        if isEmpty() {
            self = other
            return
        }

        uniteEvenIfEmpty(other)
    }

    @cxx
    @implementation
    public mutating func uniteEvenIfEmpty(_ other: WebCore.FloatRect) {
        let otherX = other.x()
        let otherY = other.y()
        let otherMaxX = other.maxX()
        let otherMaxY = other.maxY()
        let thisX = x()
        let thisY = y()
        let thisMaxX = maxX()
        let thisMaxY = maxY()
        let minX = otherX < thisX ? otherX : thisX
        let minY = otherY < thisY ? otherY : thisY
        let newMaxX = thisMaxX < otherMaxX ? otherMaxX : thisMaxX
        let newMaxY = thisMaxY < otherMaxY ? otherMaxY : thisMaxY

        shiftEdgesTo(minX, minY, newMaxX, newMaxY)
    }

    @cxx
    @implementation
    public mutating func uniteIfNonZero(_ other: WebCore.FloatRect) {
        // Handle empty special cases first.
        if isZeroSize(other.size()) {
            return
        }
        if isZeroSize(size()) {
            self = other
            return
        }

        uniteEvenIfEmpty(other)
    }

    @cxx
    @implementation
    public mutating func extend(_ p: WebCore.FloatPoint) {
        let pointX = p.x()
        let pointY = p.y()
        let thisX = x()
        let thisY = y()
        let thisMaxX = maxX()
        let thisMaxY = maxY()
        let minX = pointX < thisX ? pointX : thisX
        let minY = pointY < thisY ? pointY : thisY
        let newMaxX = thisMaxX < pointX ? pointX : thisMaxX
        let newMaxY = thisMaxY < pointY ? pointY : thisMaxY

        shiftEdgesTo(minX, minY, newMaxX, newMaxY)
    }

    @cxx
    @implementation
    public mutating func extend(_ minPoint: WebCore.FloatPoint, _ maxPoint: WebCore.FloatPoint) {
        let minPointX = minPoint.x()
        let minPointY = minPoint.y()
        let maxPointX = maxPoint.x()
        let maxPointY = maxPoint.y()
        let thisX = x()
        let thisY = y()
        let thisMaxX = maxX()
        let thisMaxY = maxY()
        let minX = minPointX < thisX ? minPointX : thisX
        let minY = minPointY < thisY ? minPointY : thisY
        let newMaxX = thisMaxX < maxPointX ? maxPointX : thisMaxX
        let newMaxY = thisMaxY < maxPointY ? maxPointY : thisMaxY

        shiftEdgesTo(minX, minY, newMaxX, newMaxY)
    }

    @cxx
    @implementation
    public mutating func scale(_ sx: Float, _ sy: Float) {
        setX(x() * sx)
        setY(y() * sy)
        setWidth(width() * sx)
        setHeight(height() * sy)
    }
}

@cxx
@implementation
public func normalizeRect(_ rect: WebCore.FloatRect) -> WebCore.FloatRect {
    let x = rect.x()
    let maxX = rect.maxX()
    let y = rect.y()
    let maxY = rect.maxY()
    let width = rect.width()
    let height = rect.height()
    return .init(
        maxX < x ? maxX : x,
        maxY < y ? maxY : y,
        width < -width ? -width : width,
        height < -height ? -height : height
    )
}

@cxx
@implementation
public func encloseRectToDevicePixels(_ rect: WebCore.FloatRect, _ deviceScaleFactor: Float) -> WebCore.FloatRect {
    let minCorner = rect.minXMinYCorner()
    let maxCorner = rect.maxXMaxYCorner()
    let locationX = floorf(minCorner.x() * deviceScaleFactor) / deviceScaleFactor
    let locationY = floorf(minCorner.y() * deviceScaleFactor) / deviceScaleFactor
    let maxPointX = ceilf(maxCorner.x() * deviceScaleFactor) / deviceScaleFactor
    let maxPointY = ceilf(maxCorner.y() * deviceScaleFactor) / deviceScaleFactor
    return .init(
        WebCore.FloatPoint(locationX, locationY),
        WebCore.FloatSize(maxPointX - locationX, maxPointY - locationY)
    )
}

@cxx
@implementation
public func enclosingIntRect(_ rect: WebCore.FloatRect) -> WebCore.IntRect {
    let minCorner = rect.minXMinYCorner()
    let maxCorner = rect.maxXMaxYCorner()
    let locationX = Float(Int(clampedToInt32(floorf(minCorner.x()))))
    let locationY = Float(Int(clampedToInt32(floorf(minCorner.y()))))
    let maxPointX = Float(Int(clampedToInt32(ceilf(maxCorner.x()))))
    let maxPointY = Float(Int(clampedToInt32(ceilf(maxCorner.y()))))
    return .init(
        WebCore.IntPoint(clampedToInt32(locationX), clampedToInt32(locationY)),
        WebCore.IntSize(clampedToInt32(maxPointX - locationX), clampedToInt32(maxPointY - locationY))
    )
}

@cxx
@implementation
public func enclosingIntRectPreservingEmptyRects(_ rect: WebCore.FloatRect) -> WebCore.IntRect {
    // Empty rects with fractional x, y values turn into non-empty rects when converting to enclosing.
    // We want to ensure that empty rects stay empty after the conversion, since some callers
    // prefer this behavior.
    let minCorner = rect.minXMinYCorner()
    let locationX = Float(Int(clampedToInt32(floorf(minCorner.x()))))
    let locationY = Float(Int(clampedToInt32(floorf(minCorner.y()))))
    let location = WebCore.IntPoint(clampedToInt32(locationX), clampedToInt32(locationY))
    if rect.isEmpty() {
        return .init(location, WebCore.IntSize())
    }
    let maxCorner = rect.maxXMaxYCorner()
    let maxPointX = Float(Int(clampedToInt32(ceilf(maxCorner.x()))))
    let maxPointY = Float(Int(clampedToInt32(ceilf(maxCorner.y()))))
    return .init(
        location,
        WebCore.IntSize(clampedToInt32(maxPointX - locationX), clampedToInt32(maxPointY - locationY))
    )
}

@cxx
@implementation
public func roundedIntRect(_ rect: WebCore.FloatRect) -> WebCore.IntRect {
    let location = rect.location()
    let size = rect.size()
    return .init(
        WebCore.IntPoint(clampedToInt32(roundf(location.x())), clampedToInt32(roundf(location.y()))),
        WebCore.IntSize(clampedToInt32(roundf(size.width())), clampedToInt32(roundf(size.height())))
    )
}
