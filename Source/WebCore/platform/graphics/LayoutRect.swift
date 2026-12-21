// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (c) 2012 Google Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
//     * Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//     * Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//     * Neither the name of Google Inc. nor the names of its
// contributors may be used to endorse or promote products derived from
// this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import Darwin
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.IntRect
internal import WebCore_Private.Core.LayoutRect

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
private func lesser(_ a: Int32, _ b: Int32) -> Int32 {
    b < a ? b : a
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
private func layoutClampToInt32(_ value: Float) -> Int32 {
    if value >= Float(Int(Int32.max)) {
        return Int32.max
    }
    if !(value > Float(Int(Int32.min))) {
        return Int32.min
    }
    return Int32(arm64Truncating: value)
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
private func nearlyMin() -> Int32 {
    Int32.min + 32
}

@inline(always)
private func nearlyMax() -> Int32 {
    Int32.max - 32
}

private struct RawRect {
    var x: Int32
    var y: Int32
    var width: Int32
    var height: Int32

    @inline(always)
    init(_ rect: WebCore.LayoutRect) {
        x = rect.x().rawValue()
        y = rect.y().rawValue()
        width = rect.width().rawValue()
        height = rect.height().rawValue()
    }

    @inline(always)
    init(_ x: Int32, _ y: Int32, _ width: Int32, _ height: Int32) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var maxX: Int32 {
        @inline(always)
        get { saturatingAdd(x, width) }
    }

    var maxY: Int32 {
        @inline(always)
        get { saturatingAdd(y, height) }
    }

    var isEmpty: Bool {
        @inline(always)
        get { width <= 0 || height <= 0 }
    }

    @inline(always)
    static func infinite() -> RawRect {
        RawRect((nearlyMin()) / 2, (nearlyMin()) / 2, nearlyMax(), nearlyMax())
    }

    @inline(always)
    static func renderableInfinite() -> RawRect {
        RawRect((nearlyMin()) / 32, (nearlyMin()) / 32, (nearlyMax()) / 16, (nearlyMax()) / 16)
    }

    var layoutRect: WebCore.LayoutRect {
        @inline(always)
        get {
            WebCore.LayoutRect(
                WebCore.LayoutUnit.fromRawValue(x),
                WebCore.LayoutUnit.fromRawValue(y),
                WebCore.LayoutUnit.fromRawValue(width),
                WebCore.LayoutUnit.fromRawValue(height)
            )
        }
    }
}

@inline(always)
private func scaledRect(_ rect: WebCore.LayoutRect, _ xScale: Float, _ yScale: Float) -> WebCore.LayoutRect {
    let r = RawRect(rect)
    let infinite = RawRect.infinite()
    if r.x == infinite.x && r.y == infinite.y && r.width == infinite.width && r.height == infinite.height {
        return rect
    }
    return RawRect(
        layoutUnitRaw(toFloat(r.x) * xScale),
        layoutUnitRaw(toFloat(r.y) * yScale),
        layoutUnitRaw(toFloat(r.width) * xScale),
        layoutUnitRaw(toFloat(r.height) * yScale)
    )
    .layoutRect
}

extension WebCore.LayoutRect {
    @cxx
    @implementation
    public func intersects(_ other: WebCore.LayoutRect) -> Bool {
        let a = RawRect(self)
        let b = RawRect(other)
        // Checking emptiness handles negative widths as well as zero.
        return !a.isEmpty && !b.isEmpty
            && a.x < b.maxX && b.x < a.maxX
            && a.y < b.maxY && b.y < a.maxY
    }

    @cxx
    @implementation
    public func contains(_ other: WebCore.LayoutRect) -> Bool {
        let a = RawRect(self)
        let b = RawRect(other)
        return a.x <= b.x && a.maxX >= b.maxX
            && a.y <= b.y && a.maxY >= b.maxY
    }

    @cxx
    @implementation
    public mutating func intersect(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        var newX = greater(a.x, b.x)
        var newY = greater(a.y, b.y)
        var newMaxX = lesser(a.maxX, b.maxX)
        var newMaxY = lesser(a.maxY, b.maxY)

        // Return a clean empty rectangle for non-intersecting cases.
        if newX >= newMaxX || newY >= newMaxY {
            newX = 0
            newY = 0
            newMaxX = 0
            newMaxY = 0
        }
        self =
            RawRect(
                newX,
                newY,
                saturatingSubtract(newMaxX, newX),
                saturatingSubtract(newMaxY, newY)
            )
            .layoutRect
    }

    @cxx
    @implementation
    public mutating func edgeInclusiveIntersect(_ other: WebCore.LayoutRect) -> Bool {
        let a = RawRect(self)
        let b = RawRect(other)
        var newX = greater(a.x, b.x)
        var newY = greater(a.y, b.y)
        var newMaxX = lesser(a.maxX, b.maxX)
        var newMaxY = lesser(a.maxY, b.maxY)

        var intersects = true
        // Return a clean empty rectangle for non-intersecting cases.
        if newX > newMaxX || newY > newMaxY {
            newX = 0
            newY = 0
            newMaxX = 0
            newMaxY = 0
            intersects = false
        }
        self =
            RawRect(
                newX,
                newY,
                saturatingSubtract(newMaxX, newX),
                saturatingSubtract(newMaxY, newY)
            )
            .layoutRect
        return intersects
    }

    @cxx
    @implementation
    public mutating func unite(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        // Handle empty special cases first.
        if b.isEmpty {
            return
        }
        if a.isEmpty {
            self = other
            return
        }
        let minX = lesser(a.x, b.x)
        let minY = lesser(a.y, b.y)
        let maxX = greater(a.maxX, b.maxX)
        let maxY = greater(a.maxY, b.maxY)
        self = RawRect(minX, minY, saturatingSubtract(maxX, minX), saturatingSubtract(maxY, minY)).layoutRect
    }

    @cxx
    @implementation
    public mutating func uniteXEvenIfEmpty(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        let newX = lesser(a.x, b.x)
        let thisMaxX = saturatingAdd(newX, a.width)
        let newWidth = saturatingSubtract(greater(thisMaxX, b.maxX), newX)
        self = RawRect(newX, a.y, newWidth, a.height).layoutRect
    }

    @cxx
    @implementation
    public mutating func uniteYEvenIfEmpty(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        let newY = lesser(a.y, b.y)
        let thisMaxY = saturatingAdd(newY, a.height)
        let newHeight = saturatingSubtract(greater(thisMaxY, b.maxY), newY)
        self = RawRect(a.x, newY, a.width, newHeight).layoutRect
    }

    @cxx
    @implementation
    public mutating func uniteEvenIfEmpty(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        let minX = lesser(a.x, b.x)
        let minY = lesser(a.y, b.y)
        let maxX = greater(a.maxX, b.maxX)
        let maxY = greater(a.maxY, b.maxY)
        self = RawRect(minX, minY, saturatingSubtract(maxX, minX), saturatingSubtract(maxY, minY)).layoutRect
    }

    @cxx
    @implementation
    public mutating func checkedUnite(_ other: WebCore.LayoutRect) -> Bool {
        let a = RawRect(self)
        let b = RawRect(other)
        if b.isEmpty {
            return true
        }
        if a.isEmpty {
            self = other
            return true
        }
        if !isRepresentable(a) || !isRepresentable(b) {
            return false
        }
        let aX = toFloat(a.x)
        let bX = toFloat(b.x)
        let aY = toFloat(a.y)
        let bY = toFloat(b.y)
        let aMaxX = toFloat(a.maxX)
        let bMaxX = toFloat(b.maxX)
        let aMaxY = toFloat(a.maxY)
        let bMaxY = toFloat(b.maxY)
        let topLeftX = bX < aX ? bX : aX
        let topLeftY = bY < aY ? bY : aY
        let bottomRightX = aMaxX < bMaxX ? bMaxX : aMaxX
        let bottomRightY = aMaxY < bMaxY ? bMaxY : aMaxY
        let width = bottomRightX - topLeftX
        let height = bottomRightY - topLeftY

        if width >= toFloat(nearlyMax()) || height >= toFloat(nearlyMax()) {
            return false
        }
        self =
            RawRect(
                layoutUnitRaw(topLeftX),
                layoutUnitRaw(topLeftY),
                layoutUnitRaw(width),
                layoutUnitRaw(height)
            )
            .layoutRect
        return true
    }

    @cxx
    @implementation
    public mutating func uniteIfNonZero(_ other: WebCore.LayoutRect) {
        let a = RawRect(self)
        let b = RawRect(other)
        // Handle empty special cases first.
        if b.width == 0 && b.height == 0 {
            return
        }
        if a.width == 0 && a.height == 0 {
            self = other
            return
        }
        let newX = lesser(a.x, b.x)
        let newY = lesser(a.y, b.y)
        let newMaxX = greater(a.maxX, b.maxX)
        let newMaxY = greater(a.maxY, b.maxY)
        self = RawRect(newX, newY, saturatingSubtract(newMaxX, newX), saturatingSubtract(newMaxY, newY)).layoutRect
    }

    @cxx
    @implementation
    public mutating func scale(_ scaleValue: Float) {
        self = scaledRect(self, scaleValue, scaleValue)
    }

    @cxx
    @implementation
    public mutating func scale(_ xScale: Float, _ yScale: Float) {
        self = scaledRect(self, xScale, yScale)
    }

    @cxx
    @implementation
    public mutating func expandToInfiniteY() {
        let a = RawRect(self)
        let infinite = RawRect.infinite()
        self = RawRect(a.x, infinite.y, a.width, infinite.height).layoutRect
    }

    @cxx
    @implementation
    public mutating func expandToInfiniteX() {
        let a = RawRect(self)
        let infinite = RawRect.infinite()
        self = RawRect(infinite.x, a.y, infinite.width, a.height).layoutRect
    }

    @cxx
    @implementation
    public mutating func makeRenderable() {
        var a = RawRect(self)
        let infinite = RawRect.infinite()
        let renderable = RawRect.renderableInfinite()
        if a.width == infinite.width {
            a.x = renderable.x
            a.width = renderable.width
        }
        if a.height == infinite.height {
            a.y = renderable.y
            a.height = renderable.height
        }
        self = a.layoutRect
    }
}

@inline(always)
private func isRepresentable(_ rect: RawRect) -> Bool {
    let maxX = toFloat(rect.x) + toFloat(rect.width)
    let maxY = toFloat(rect.y) + toFloat(rect.height)
    return maxX > toFloat(nearlyMin()) && maxX < toFloat(nearlyMax())
        && maxY > toFloat(nearlyMin()) && maxY < toFloat(nearlyMax())
}

@cxx
@implementation
public func enclosingIntRect(_ rect: WebCore.LayoutRect) -> WebCore.IntRect {
    // Empty rects with fractional x, y values turn into non-empty rects when converting to enclosing.
    // We need to ensure that empty rects stay empty after the conversion, because the selection code expects them to be empty.
    let r = RawRect(rect)
    let locationX = rect.x().floor()
    let locationY = rect.y().floor()
    let maxPointX = r.width != 0 ? WebCore.LayoutUnit.fromRawValue(r.maxX).ceil() : locationX
    let maxPointY = r.height != 0 ? WebCore.LayoutUnit.fromRawValue(r.maxY).ceil() : locationY
    return WebCore.IntRect(
        WebCore.IntPoint(locationX, locationY),
        WebCore.IntSize(maxPointX &- locationX, maxPointY &- locationY)
    )
}

@cxx
@implementation
public func enclosingLayoutRect(_ rect: WebCore.FloatRect) -> WebCore.LayoutRect {
    let locationX = layoutClampToInt32(floorf(rect.x() * 64))
    let locationY = layoutClampToInt32(floorf(rect.y() * 64))
    let maxPointX = layoutClampToInt32(ceilf((rect.x() + rect.width()) * 64))
    let maxPointY = layoutClampToInt32(ceilf((rect.y() + rect.height()) * 64))
    return RawRect(
        locationX,
        locationY,
        saturatingSubtract(maxPointX, locationX),
        saturatingSubtract(maxPointY, locationY)
    )
    .layoutRect
}

@cxx
@implementation
public func encloseRectToDevicePixels(_ rect: WebCore.LayoutRect, _ pixelSnappingFactor: Float) -> WebCore.FloatRect {
    let r = RawRect(rect)
    let locationX = floorf((Float(Int(r.x)) * pixelSnappingFactor) / 64) / pixelSnappingFactor
    let locationY = floorf((Float(Int(r.y)) * pixelSnappingFactor) / 64) / pixelSnappingFactor
    let maxPointX = ceilf((Float(Int(r.maxX)) * pixelSnappingFactor) / 64) / pixelSnappingFactor
    let maxPointY = ceilf((Float(Int(r.maxY)) * pixelSnappingFactor) / 64) / pixelSnappingFactor
    return WebCore.FloatRect(locationX, locationY, maxPointX - locationX, maxPointY - locationY)
}
