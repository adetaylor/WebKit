// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2008-2023 Apple Inc. All rights reserved.
// Copyright (C) 2016-2021 Google Inc. All rights reserved.
// Copyright (C) 2012 Nokia Corporation and/or its subsidiary(-ies)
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
// 3.  Neither the name of Apple Inc. ("Apple") nor the names of
//     its contributors may be used to endorse or promote products derived
//     from this software without specific prior written permission.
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

internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatQuad
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatSize

extension Float {
    @inline(always)
    fileprivate func quadAddingProduct(_ a: Float, _ b: Float) -> Float {
        #if arch(arm64)
        addingProduct(a, b)
        #else
        self + a * b
        #endif
    }
}

@inline(always)
private func quadMin(_ a: Float, _ b: Float) -> Float {
    b < a ? b : a
}

@inline(always)
private func quadMax(_ a: Float, _ b: Float) -> Float {
    a < b ? b : a
}

private func quadMin4(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
    quadMin(quadMin(a, b), quadMin(c, d))
}

private func quadMax4(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
    quadMax(quadMax(a, b), quadMax(c, d))
}

private func quadSafeFPDivision(_ u: Float, _ v: Float) -> Float {
    // Protect against overflow / underflow.
    if v < 1 && u > v * Float.greatestFiniteMagnitude {
        return Float.greatestFiniteMagnitude
    }
    if v > 1 && u < v * Float.leastNormalMagnitude {
        return 0
    }
    return u / v
}

private func quadAreEssentiallyEqual(_ u: Float, _ v: Float) -> Bool {
    if u == v {
        return true
    }
    let delta = (u - v).magnitude
    return quadSafeFPDivision(delta, u.magnitude) <= Float.ulpOfOne
        && quadSafeFPDivision(delta, v.magnitude) <= Float.ulpOfOne
}

private func quadAreEssentiallyEqual(_ a: WebCore.FloatPoint, _ b: WebCore.FloatPoint) -> Bool {
    quadAreEssentiallyEqual(a.x(), b.x()) && quadAreEssentiallyEqual(a.y(), b.y())
}

private func quadIsZero(_ s: WebCore.FloatSize) -> Bool {
    s.width().magnitude < Float.ulpOfOne && s.height().magnitude < Float.ulpOfOne
}

@inline(always)
private func quadDelta(_ a: WebCore.FloatPoint, _ b: WebCore.FloatPoint) -> WebCore.FloatSize {
    WebCore.FloatSize(a.x() - b.x(), a.y() - b.y())
}

private func quadDot(_ a: WebCore.FloatSize, _ b: WebCore.FloatSize) -> Float {
    (a.height() * b.height()).quadAddingProduct(a.width(), b.width())
}

private func quadDeterminant(_ a: WebCore.FloatSize, _ b: WebCore.FloatSize) -> Float {
    (-(a.height() * b.width())).quadAddingProduct(a.width(), b.height())
}

private func isPointInTriangle(
    _ p: WebCore.FloatPoint,
    _ t1: WebCore.FloatPoint,
    _ t2: WebCore.FloatPoint,
    _ t3: WebCore.FloatPoint
) -> Bool {
    // Compute vectors
    let v0 = quadDelta(t3, t1)
    let v1 = quadDelta(t2, t1)
    let v2 = quadDelta(p, t1)

    // Compute dot products
    let dot00 = quadDot(v0, v0)
    let dot01 = quadDot(v0, v1)
    let dot02 = quadDot(v0, v2)
    let dot11 = quadDot(v1, v1)
    let dot12 = quadDot(v1, v2)

    // Compute barycentric coordinates
    let invDenom = 1.0 / (-(dot01 * dot01)).quadAddingProduct(dot00, dot11)
    let u = (-(dot01 * dot12)).quadAddingProduct(dot11, dot02) * invDenom
    let v = (-(dot01 * dot02)).quadAddingProduct(dot00, dot12) * invDenom

    // Check if point is in triangle
    return (u >= 0) && (v >= 0) && (u + v <= 1)
}

private func quadClampToIntRange(_ value: Float) -> Float {
    if value.isInfinite || value.magnitude > Float(Int(Int32.max)) {
        return value < 0 ? Float(Int(Int32.min)) : Float(Int(Int32.max))
    }
    return value
}

// Return the corner of the rectangle that if it is to the left of the vector
// would mean all of the rectangle is to the left of the vector.
// The vector here represents the side between two points in a clockwise convex polygon.
//
//  Q  XXX
// QQQ XXX   If the lower left corner of X is left of the vector that goes from the top corner of Q to
//  QQQ      the right corner of Q, then all of X is left of the vector, and intersection impossible.
//   Q
private func rightMostCornerToVector(_ rect: WebCore.FloatRect, _ vector: WebCore.FloatSize) -> WebCore.FloatPoint {
    let y = vector.width() >= 0 ? rect.maxY() : rect.y()
    let x = vector.height() >= 0 ? rect.x() : rect.maxX()
    return WebCore.FloatPoint(x, y)
}

// Tests whether the line is contained by or intersected with the circle.
private func lineIntersectsCircle(
    _ center: WebCore.FloatPoint,
    _ radius: Float,
    _ p0: WebCore.FloatPoint,
    _ p1: WebCore.FloatPoint
) -> Bool {
    let x0 = p0.x() - center.x()
    let y0 = p0.y() - center.y()
    let x1 = p1.x() - center.x()
    let y1 = p1.y() - center.y()
    let radius2 = radius * radius
    if (y0 * y0).quadAddingProduct(x0, x0) <= radius2 || (y1 * y1).quadAddingProduct(x1, x1) <= radius2 {
        return true
    }
    if p0.x() == p1.x() && p0.y() == p1.y() {
        return false
    }

    let a = y0 - y1
    let b = x1 - x0
    let c = (-(x1 * y0)).quadAddingProduct(x0, y1)
    let denominator = (b * b).quadAddingProduct(a, a)
    let distance2 = c * c / denominator
    // If distance between the center point and the line > the radius,
    // the line doesn't cross (or is contained by) the ellipse.
    if distance2 > radius2 {
        return false
    }

    // The nearest point on the line is between p0 and p1?
    let x = -a * c / denominator
    let y = -b * c / denominator
    return ((x0 <= x && x <= x1) || (x0 >= x && x >= x1)) && ((y0 <= y && y <= y1) || (y1 <= y && y <= y0))
}

// Returns positive if point is to the right of edgeStart→edgeEnd, negative if to the left, zero if on the line.
private func sideOf(_ edgeStart: WebCore.FloatPoint, _ edgeEnd: WebCore.FloatPoint, _ point: WebCore.FloatPoint) -> Float {
    let edge = quadDelta(edgeEnd, edgeStart)
    let toPoint = quadDelta(point, edgeStart)
    return (-(edge.height() * toPoint.width())).quadAddingProduct(toPoint.height(), edge.width())
}

private func quadVertex(_ quad: WebCore.FloatQuad, _ index: Int) -> WebCore.FloatPoint {
    if index == 0 {
        return quad.p1()
    }
    if index == 1 {
        return quad.p2()
    }
    if index == 2 {
        return quad.p3()
    }
    return quad.p4()
}

private func areNormalizedVectorsLinearlyIndependent(_ u: WebCore.FloatSize, _ v: WebCore.FloatSize) -> Bool {
    if quadIsZero(u) || quadIsZero(v) {
        return false
    }

    let dotProduct = (u.height() * v.height()).quadAddingProduct(u.width(), v.width())
    return !quadAreEssentiallyEqual(dotProduct, 1) && !quadAreEssentiallyEqual(dotProduct, -1)
}

extension WebCore.FloatQuad {
    @cxx
    @implementation
    public func boundingBox() -> WebCore.FloatRect {
        let left = quadClampToIntRange(quadMin4(p1().x(), p2().x(), p3().x(), p4().x()))
        let top = quadClampToIntRange(quadMin4(p1().y(), p2().y(), p3().y(), p4().y()))

        let right = quadClampToIntRange(quadMax4(p1().x(), p2().x(), p3().x(), p4().x()))
        let bottom = quadClampToIntRange(quadMax4(p1().y(), p2().y(), p3().y(), p4().y()))

        return WebCore.FloatRect(left, top, right - left, bottom - top)
    }

    @cxx
    @implementation
    public func isRectilinear() -> Bool {
        (quadAreEssentiallyEqual(p1().x(), p2().x()) && quadAreEssentiallyEqual(p2().y(), p3().y())
            && quadAreEssentiallyEqual(p3().x(), p4().x()) && quadAreEssentiallyEqual(p4().y(), p1().y()))
            || (quadAreEssentiallyEqual(p1().y(), p2().y()) && quadAreEssentiallyEqual(p2().x(), p3().x())
                && quadAreEssentiallyEqual(p3().y(), p4().y()) && quadAreEssentiallyEqual(p4().x(), p1().x()))
    }

    @cxx
    @implementation
    public func containsPoint(_ p: WebCore.FloatPoint) -> Bool {
        isPointInTriangle(p, p1(), p2(), p3()) || isPointInTriangle(p, p1(), p3(), p4())
    }

    // Note that we only handle convex quads here.
    @cxx
    @implementation
    public func containsQuad(_ other: WebCore.FloatQuad) -> Bool {
        containsPoint(other.p1()) && containsPoint(other.p2()) && containsPoint(other.p3()) && containsPoint(other.p4())
    }

    @cxx
    @implementation
    public func intersectsRect(_ rect: WebCore.FloatRect) -> Bool {
        // For each side of the quad clockwise we check if the rectangle is to the left of it
        // since only content on the right can onlap with the quad.
        // This only works if the quad is convex.
        let v1: WebCore.FloatSize
        let v2: WebCore.FloatSize
        let v3: WebCore.FloatSize
        let v4: WebCore.FloatSize

        // Ensure we use clockwise vectors.
        if !isCounterclockwise() {
            v1 = quadDelta(p2(), p1())
            v2 = quadDelta(p3(), p2())
            v3 = quadDelta(p4(), p3())
            v4 = quadDelta(p1(), p4())
        } else {
            v1 = quadDelta(p4(), p1())
            v2 = quadDelta(p1(), p2())
            v3 = quadDelta(p2(), p3())
            v4 = quadDelta(p3(), p4())
        }

        var p = rightMostCornerToVector(rect, v1)
        if quadDeterminant(v1, quadDelta(p, p1())) < 0 {
            return false
        }

        p = rightMostCornerToVector(rect, v2)
        if quadDeterminant(v2, quadDelta(p, p2())) < 0 {
            return false
        }

        p = rightMostCornerToVector(rect, v3)
        if quadDeterminant(v3, quadDelta(p, p3())) < 0 {
            return false
        }

        p = rightMostCornerToVector(rect, v4)
        if quadDeterminant(v4, quadDelta(p, p4())) < 0 {
            return false
        }

        // If not all of the rectangle is outside one of the quad's four sides, then that means at least
        // a part of the rectangle is overlapping the quad.
        return true
    }

    @cxx
    @implementation
    public func intersectsCircle(_ center: WebCore.FloatPoint, _ radius: Float) -> Bool {
        // The circle may be totally contained by the quad.
        containsPoint(center)
            || lineIntersectsCircle(center, radius, p1(), p2())
            || lineIntersectsCircle(center, radius, p2(), p3())
            || lineIntersectsCircle(center, radius, p3(), p4())
            || lineIntersectsCircle(center, radius, p4(), p1())
    }

    @cxx
    @implementation
    public func intersectsEllipse(_ center: WebCore.FloatPoint, _ radii: WebCore.FloatSize) -> Bool {
        // Transform the ellipse to an origin-centered circle whose radius is the product of major radius and minor radius.
        // Here we apply the same transformation to the quad.
        var transformedQuad = self
        transformedQuad.move(-center.x(), -center.y())
        transformedQuad.scale(radii.height(), radii.width())

        return transformedQuad.intersectsCircle(WebCore.FloatPoint(0, 0), radii.height() * radii.width())
    }

    @cxx
    @implementation
    public func intersectsQuad(_ other: WebCore.FloatQuad) -> Bool {
        var edgeA = 0
        while edgeA < 4 {
            let aStart = quadVertex(self, edgeA)
            let aEnd = quadVertex(self, (edgeA &+ 1) % 4)
            var edgeB = 0
            while edgeB < 4 {
                let bStart = quadVertex(other, edgeB)
                let bEnd = quadVertex(other, (edgeB &+ 1) % 4)
                // Edges cross if each one's endpoints land on opposite sides of the other edge
                if (sideOf(bStart, bEnd, aStart) > 0) != (sideOf(bStart, bEnd, aEnd) > 0)
                    && (sideOf(aStart, aEnd, bStart) > 0) != (sideOf(aStart, aEnd, bEnd) > 0)
                {
                    return true
                }
                edgeB &+= 1
            }
            edgeA &+= 1
        }
        // Check if quad is entirely inside the other
        return containsPoint(other.p1()) || other.containsPoint(p1())
    }

    @cxx
    @implementation
    public func isCounterclockwise() -> Bool {
        // Return if the two first vectors are turning clockwise. If the quad is convex then all following vectors will turn the same way.
        quadDeterminant(quadDelta(p2(), p1()), quadDelta(p3(), p2())) < 0
    }

    @cxx
    @implementation
    public func isEmpty() -> Bool {
        if quadAreEssentiallyEqual(p1(), p3()) || quadAreEssentiallyEqual(p2(), p4()) {
            // If either diagonal is zero length, then the "quad" either consists of 1 or 2 line segments, or it's just a point.
            return true
        }

        if quadAreEssentiallyEqual(p1(), p2()) && quadAreEssentiallyEqual(p3(), p4()) {
            // If both top points and both bottom points are equal, then the "quad" is just a single line segment.
            return true
        }

        if quadAreEssentiallyEqual(p1(), p4()) && quadAreEssentiallyEqual(p2(), p3()) {
            // If both left points and both right points are equal, then the "quad" is just a single line segment.
            return true
        }

        // Fall back to checking whether the 4 points of the quad are colinear (in other words, check whether the three
        // vectors from one point to each of the other points are capable of forming a 2D basis).
        var b1 = quadDelta(p1(), p2())
        var b2 = quadDelta(p1(), p3())
        var b3 = quadDelta(p1(), p4())

        if !quadIsZero(b1) {
            let length = b1.diagonalLength()
            b1 = WebCore.FloatSize(b1.width() / length, b1.height() / length)
        }

        if !quadIsZero(b2) {
            let length = b2.diagonalLength()
            b2 = WebCore.FloatSize(b2.width() / length, b2.height() / length)
        }

        if !quadIsZero(b3) {
            let length = b3.diagonalLength()
            b3 = WebCore.FloatSize(b3.width() / length, b3.height() / length)
        }

        return !areNormalizedVectorsLinearlyIndependent(b1, b2) && !areNormalizedVectorsLinearlyIndependent(b2, b3)
            && !areNormalizedVectorsLinearlyIndependent(b1, b3)
    }
}
