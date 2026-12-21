// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2003, 2006, 2009 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.IntPoint
internal import WebCore_Private.Core.IntRect
internal import WebCore_Private.Core.IntSize

private func distanceToInterval(_ pos: Int32, _ start: Int32, _ end: Int32) -> Int32 {
    if pos < start {
        return start &- pos
    }
    if pos > end {
        return end &- pos
    }
    return 0
}

extension WebCore.IntRect {
    @cxx
    @implementation
    public func intersects(_ other: WebCore.IntRect) -> Bool {
        // Checking emptiness handles negative widths as well as zero.
        !isEmpty() && !other.isEmpty()
            && x() < other.maxX() && other.x() < maxX()
            && y() < other.maxY() && other.y() < maxY()
    }

    @cxx
    @implementation
    public func contains(_ other: WebCore.IntRect) -> Bool {
        x() <= other.x() && maxX() >= other.maxX()
            && y() <= other.y() && maxY() >= other.maxY()
    }

    @cxx
    @implementation
    public mutating func intersect(_ other: WebCore.IntRect) {
        var l = x() < other.x() ? other.x() : x()
        var t = y() < other.y() ? other.y() : y()
        var r = other.maxX() < maxX() ? other.maxX() : maxX()
        var b = other.maxY() < maxY() ? other.maxY() : maxY()

        // Return a clean empty rectangle for non-intersecting cases.
        if l >= r || t >= b {
            l = 0
            t = 0
            r = 0
            b = 0
        }

        setLocation(WebCore.IntPoint(l, t))
        setSize(WebCore.IntSize(r &- l, b &- t))
    }

    @cxx
    @implementation
    public mutating func unite(_ other: WebCore.IntRect) {
        // Handle empty special cases first.
        if other.isEmpty() {
            return
        }
        if isEmpty() {
            self = other
            return
        }

        let l = other.x() < x() ? other.x() : x()
        let t = other.y() < y() ? other.y() : y()
        let r = maxX() < other.maxX() ? other.maxX() : maxX()
        let b = maxY() < other.maxY() ? other.maxY() : maxY()

        setLocation(WebCore.IntPoint(l, t))
        setSize(WebCore.IntSize(r &- l, b &- t))
    }

    @cxx
    @implementation
    public mutating func uniteIfNonZero(_ other: WebCore.IntRect) {
        // Handle empty special cases first.
        if other.isZero() {
            return
        }
        if isZero() {
            self = other
            return
        }

        let left = other.x() < x() ? other.x() : x()
        let top = other.y() < y() ? other.y() : y()
        let right = maxX() < other.maxX() ? other.maxX() : maxX()
        let bottom = maxY() < other.maxY() ? other.maxY() : maxY()

        setLocation(WebCore.IntPoint(left, top))
        setSize(WebCore.IntSize(right &- left, bottom &- top))
    }

    @cxx
    @implementation
    public mutating func scale(_ s: Float) {
        setLocation(
            WebCore.IntPoint(
                Int32(arm64Truncating: Float(Int(x())) * s),
                Int32(arm64Truncating: Float(Int(y())) * s)
            )
        )
        setSize(
            WebCore.IntSize(
                Int32(arm64Truncating: Float(Int(width())) * s),
                Int32(arm64Truncating: Float(Int(height())) * s)
            )
        )
    }

    @cxx
    @implementation
    public func differenceToPoint(_ point: WebCore.IntPoint) -> WebCore.IntSize {
        let xdistance = distanceToInterval(point.x(), x(), maxX())
        let ydistance = distanceToInterval(point.y(), y(), maxY())
        return WebCore.IntSize(xdistance, ydistance)
    }

    @cxx
    @implementation
    public func isValid() -> Bool {
        if x().addingReportingOverflow(width()).overflow {
            return false
        }
        return !y().addingReportingOverflow(height()).overflow
    }

    @cxx
    @implementation
    public func toRectWithExtentsClippedToNumericLimits() -> WebCore.IntRect {
        var clippedRect = self
        let max = Int32.max
        if x().addingReportingOverflow(width()).overflow {
            clippedRect.setWidth(max &- x())
        }
        if y().addingReportingOverflow(height()).overflow {
            clippedRect.setHeight(max &- y())
        }
        return clippedRect
    }
}
