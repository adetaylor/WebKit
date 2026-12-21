// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2005, 2006 Apple Inc. All rights reserved.
// Copyright (C) 2014 Google Inc. All rights reserved.
//               2010 Dirk Schulze <krit@webkit.org>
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

internal import WebCore_Private.Core.AffineTransform
internal import WebCore_Private.Core.CompositeOperation
internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatQuad
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatSize
internal import WebCore_Private.Core.IntPoint
internal import WebCore_Private.Core.IntRect
internal import WebCore_Private.Core.IntSize
internal import WebCore_Private.Core.TransformationMatrix
internal import wtf.Core.MathExtras

#if canImport(Darwin)
internal import Darwin
#elseif canImport(ucrt)
internal import ucrt
#elseif canImport(Glibc)
internal import Glibc
#endif

private struct Coefficients {
    var a: Double
    var b: Double
    var c: Double
    var d: Double
    var e: Double
    var f: Double

    @inline(always)
    init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.e = e
        self.f = f
    }

    @inline(always)
    init(_ transform: WebCore.AffineTransform) {
        self.init(transform.a(), transform.b(), transform.c(), transform.d(), transform.e(), transform.f())
    }

    @inline(always)
    var transform: WebCore.AffineTransform {
        WebCore.AffineTransform(a, b, c, d, e, f)
    }

    @inline(always)
    var isIdentityOrTranslation: Bool {
        a == 1 && b == 0 && c == 0 && d == 1
    }

    @inline(always)
    mutating func multiply(_ other: Coefficients) {
        let newA = contractedMultiplyAdd(other.b * c, other.a, a)
        let newB = contractedMultiplyAdd(other.b * d, other.a, b)
        let newC = contractedMultiplyAdd(other.d * c, other.c, a)
        let newD = contractedMultiplyAdd(other.d * d, other.c, b)
        let newE = contractedMultiplyAdd(other.f * c, other.e, a) + e
        let newF = contractedMultiplyAdd(other.f * d, other.e, b) + f
        a = newA
        b = newB
        c = newC
        d = newD
        e = newE
        f = newF
    }

    @inline(always)
    mutating func rotate(cosine: Double, sine: Double) {
        multiply(Coefficients(cosine, sine, -sine, cosine, 0, 0))
    }

    @inline(always)
    mutating func rotateRadians(_ angle: Double) {
        rotate(cosine: cos(angle), sine: sin(angle))
    }

    @inline(always)
    mutating func rotate(degrees: Double) {
        rotateRadians(wtf.deg2rad(degrees))
    }

    @inline(always)
    mutating func scale(_ sx: Double, _ sy: Double) {
        a *= sx
        b *= sx
        c *= sy
        d *= sy
    }

    @inline(always)
    mutating func translate(_ tx: Double, _ ty: Double) {
        if isIdentityOrTranslation {
            e += tx
            f += ty
            return
        }
        e += contractedMultiplyAdd(ty * c, tx, a)
        f += contractedMultiplyAdd(ty * d, tx, b)
    }

    @inline(always)
    mutating func shear(_ sx: Double, _ sy: Double) {
        let oldA = a
        let oldB = b
        a = contractedMultiplyAdd(a, c, sy)
        b = contractedMultiplyAdd(b, d, sy)
        c = contractedMultiplyAdd(c, oldA, sx)
        d = contractedMultiplyAdd(d, oldB, sx)
    }

    @inline(always)
    func mappedX(_ x: Double, _ y: Double) -> Double {
        contractedMultiplyAdd(c * y, a, x) + e
    }

    @inline(always)
    func mappedY(_ x: Double, _ y: Double) -> Double {
        contractedMultiplyAdd(d * y, b, x) + f
    }

    func decomposed() -> WebCore.AffineTransform.DecomposedType {
        var m = self

        // Compute scaling factors
        var sx = hypot(a, b)
        var sy = hypot(c, d)

        // Compute cross product of transformed unit vectors. If negative,
        // one axis was flipped.
        if contractedMultiplyAdd(-(m.c * m.b), m.a, m.d) < 0 {
            // Flip axis with minimum unit vector dot product
            if m.a < m.d {
                sx = -sx
            } else {
                sy = -sy
            }
        }

        // Remove scale from matrix
        m.scale(1 / sx, 1 / sy)

        // Compute rotation
        let angle = atan2(m.b, m.a)
        // Remove rotation from matrix
        m.rotateRadians(-angle)

        // Return results
        var result = WebCore.AffineTransform.DecomposedType()
        result.scaleX = sx
        result.scaleY = sy
        result.angle = angle
        result.remainderA = m.a
        result.remainderB = m.b
        result.remainderC = m.c
        result.remainderD = m.d
        result.translateX = m.e
        result.translateY = m.f
        return result
    }

    init(recomposing decomp: WebCore.AffineTransform.DecomposedType) {
        self.init(decomp.remainderA, decomp.remainderB, decomp.remainderC, decomp.remainderD, decomp.translateX, decomp.translateY)
        rotateRadians(decomp.angle)
        scale(decomp.scaleX, decomp.scaleY)
    }
}

@inline(always)
private func standardMinimum(_ a: Float, _ b: Float) -> Float {
    b < a ? b : a
}

@inline(always)
private func standardMaximum(_ a: Float, _ b: Float) -> Float {
    a < b ? b : a
}

@inline(always)
private func roundedToInt32(_ value: Double) -> Int32 {
    Int32(truncatingIfNeeded: lround(value))
}

extension WebCore.AffineTransform {
    @cxx
    @implementation
    public static func makeRotation(_ angleInDegrees: Double, _ center: WebCore.FloatPoint) -> WebCore.AffineTransform {
        if center.x() == 0 && center.y() == 0 {
            return makeRotation(angleInDegrees)
        }

        var matrix = Coefficients(1, 0, 0, 1, Double(center.x()), Double(center.y()))
        matrix.rotate(degrees: angleInDegrees)
        matrix.translate(Double(-center.x()), Double(-center.y()))
        return matrix.transform
    }

    @cxx
    @implementation
    public static func makeRotation(_ angleInDegrees: Double) -> WebCore.AffineTransform {
        let angleInRadians = wtf.deg2rad(angleInDegrees)
        let cosAngle = cos(angleInRadians)
        let sinAngle = sin(angleInRadians)
        return WebCore.AffineTransform(cosAngle, sinAngle, -sinAngle, cosAngle, 0, 0)
    }

    @cxx
    @implementation
    public mutating func makeIdentity() {
        self = WebCore.AffineTransform(1, 0, 0, 1, 0, 0)
    }

    @cxx
    @implementation
    public mutating func setMatrix(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        self = WebCore.AffineTransform(a, b, c, d, e, f)
    }

    @cxx
    @implementation
    public func isIdentity() -> Bool {
        a() == 1 && b() == 0 && c() == 0 && d() == 1 && e() == 0 && f() == 0
    }

    @cxx
    @implementation
    public func xScale() -> Double {
        hypot(a(), b())
    }

    @cxx
    @implementation
    public func yScale() -> Double {
        hypot(c(), d())
    }

    @cxx
    @implementation
    public func isInvertible() -> Bool {
        contractedMultiplyAdd(-(b() * c()), a(), d()).isNormal
    }

    // Multiplies this AffineTransform by the provided AffineTransform - i.e.
    // this = this * other;
    @cxx
    @implementation
    public mutating func multiplyInPlace(_ other: WebCore.AffineTransform) {
        var m = Coefficients(self)
        m.multiply(Coefficients(other))
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func rotateInPlace(_ a: Double) {
        // angle is in degree. Switch to radian
        let radians = wtf.deg2rad(a)
        let cosine = cos(radians)
        let sine = sin(radians)
        var m = Coefficients(self)
        m.rotate(cosine: cosine, sine: sine)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func rotateRadiansInPlace(_ a: Double) {
        let cosine = cos(a)
        let sine = sin(a)
        var m = Coefficients(self)
        m.rotate(cosine: cosine, sine: sine)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func scaleInPlace(_ s: Double) {
        var m = Coefficients(self)
        m.scale(s, s)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func scaleInPlace(_ sx: Double, _ sy: Double) {
        var m = Coefficients(self)
        m.scale(sx, sy)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func scaleNonUniformInPlace(_ sx: Double, _ sy: Double) {
        var m = Coefficients(self)
        m.scale(sx, sy)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func scaleInPlace(_ s: WebCore.FloatSize) {
        var m = Coefficients(self)
        m.scale(Double(s.width()), Double(s.height()))
        self = m.transform
    }

    // *this = *this * translation
    @cxx
    @implementation
    public mutating func translateInPlace(_ tx: Double, _ ty: Double) {
        var m = Coefficients(self)
        m.translate(tx, ty)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func translateInPlace(_ t: WebCore.FloatPoint) {
        var m = Coefficients(self)
        m.translate(Double(t.x()), Double(t.y()))
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func translateInPlace(_ t: WebCore.FloatSize) {
        var m = Coefficients(self)
        m.translate(Double(t.width()), Double(t.height()))
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func rotateFromVectorInPlace(_ x: Double, _ y: Double) {
        let angle = atan2(y, x)
        let cosine = cos(angle)
        let sine = sin(angle)
        var m = Coefficients(self)
        m.rotate(cosine: cosine, sine: sine)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func flipXInPlace() {
        var m = Coefficients(self)
        m.scale(-1, 1)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func flipYInPlace() {
        var m = Coefficients(self)
        m.scale(1, -1)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func shearInPlace(_ sx: Double, _ sy: Double) {
        var m = Coefficients(self)
        m.shear(sx, sy)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func skewInPlace(_ angleX: Double, _ angleY: Double) {
        let shearX = tan(wtf.deg2rad(angleX))
        let shearY = tan(wtf.deg2rad(angleY))
        var m = Coefficients(self)
        m.shear(shearX, shearY)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func skewXInPlace(_ angle: Double) {
        let shear = tan(wtf.deg2rad(angle))
        var m = Coefficients(self)
        m.shear(shear, 0)
        self = m.transform
    }

    @cxx
    @implementation
    public mutating func skewYInPlace(_ angle: Double) {
        let shear = tan(wtf.deg2rad(angle))
        var m = Coefficients(self)
        m.shear(0, shear)
        self = m.transform
    }
}

@cxx
@implementation
public func makeMapBetweenRects(_ source: WebCore.FloatRect, _ dest: WebCore.FloatRect) -> WebCore.AffineTransform {
    var transform = Coefficients(1, 0, 0, 1, 0, 0)
    transform.translate(Double(dest.x() - source.x()), Double(dest.y() - source.y()))
    transform.scale(Double(dest.width() / source.width()), Double(dest.height() / source.height()))
    return transform.transform
}

extension WebCore.AffineTransform {
    @cxx
    @implementation
    public func map(_ x: Double, _ y: Double) -> WebCore.AffineTransform.Vector2D {
        let m = Coefficients(self)
        var result = WebCore.AffineTransform.Vector2D()
        result[0] = m.mappedX(x, y)
        result[1] = m.mappedY(x, y)
        return result
    }

    @cxx
    @implementation
    public func mapPoint(_ point: WebCore.IntPoint) -> WebCore.IntPoint {
        let m = Coefficients(self)
        let x = Double(Int(point.x()))
        let y = Double(Int(point.y()))
        // Round the point.
        return WebCore.IntPoint(roundedToInt32(m.mappedX(x, y)), roundedToInt32(m.mappedY(x, y)))
    }

    @cxx
    @implementation
    public func mapPoint(_ point: WebCore.FloatPoint) -> WebCore.FloatPoint {
        let m = Coefficients(self)
        let x = Double(point.x())
        let y = Double(point.y())
        return WebCore.FloatPoint(Float(m.mappedX(x, y)), Float(m.mappedY(x, y)))
    }

    @cxx
    @implementation
    public func mapSize(_ size: WebCore.IntSize) -> WebCore.IntSize {
        let width2 = Double(Int(size.width())) * hypot(a(), b())
        let height2 = Double(Int(size.height())) * hypot(c(), d())
        return WebCore.IntSize(roundedToInt32(width2), roundedToInt32(height2))
    }

    @cxx
    @implementation
    public func mapSize(_ size: WebCore.FloatSize) -> WebCore.FloatSize {
        let width2 = Double(size.width()) * hypot(a(), b())
        let height2 = Double(size.height()) * hypot(c(), d())
        return WebCore.FloatSize(Float(width2), Float(height2))
    }

    @cxx
    @implementation
    public func mapRect(_ rect: WebCore.IntRect) -> WebCore.IntRect {
        enclosingIntRect(mapRect(WebCore.FloatRect(rect)))
    }

    @cxx
    @implementation
    public func mapRect(_ rect: WebCore.FloatRect) -> WebCore.FloatRect {
        let m = Coefficients(self)
        if m.isIdentityOrTranslation {
            var mappedRect = rect
            mappedRect.move(Float(m.e), Float(m.f))
            return mappedRect
        }

        // This is equivalent to mapPoint() on each corner, then finding the bounds of the resulting quad.
        // Map point is:
        // x2 = a * x + c * y + tx;
        // y2 = b * x + d * y + ty;
        // and since x and y are the same for points sharing a side, we can save some computation.
        let left = Double(rect.x())
        let top = Double(rect.y())

        let right = Double(rect.maxX())
        let bottom = Double(rect.maxY())

        let aLeft = m.a * left
        let aRight = m.a * right

        let bLeft = m.b * left
        let bRight = m.b * right

        let cTop = m.c * top
        let cBottom = m.c * bottom

        let dTop = m.d * top
        let dBottom = m.d * bottom

        let x1 = Float(aLeft + cTop + m.e)
        let y1 = Float(bLeft + dTop + m.f)
        let x2 = Float(aRight + cTop + m.e)
        let y2 = Float(bRight + dTop + m.f)
        let x3 = Float(aRight + cBottom + m.e)
        let y3 = Float(bRight + dBottom + m.f)
        let x4 = Float(aLeft + cBottom + m.e)
        let y4 = Float(bLeft + dBottom + m.f)

        let minX = standardMinimum(standardMinimum(x1, x2), standardMinimum(x3, x4))
        let minY = standardMinimum(standardMinimum(y1, y2), standardMinimum(y3, y4))
        let maxX = standardMaximum(standardMaximum(x1, x2), standardMaximum(x3, x4))
        let maxY = standardMaximum(standardMaximum(y1, y2), standardMaximum(y3, y4))

        return WebCore.FloatRect(minX, minY, maxX - minX, maxY - minY)
    }

    @cxx
    @implementation
    public func mapQuad(_ q: WebCore.FloatQuad) -> WebCore.FloatQuad {
        let m = Coefficients(self)
        if m.isIdentityOrTranslation {
            var mappedQuad = q
            mappedQuad.move(Float(m.e), Float(m.f))
            return mappedQuad
        }

        var result = WebCore.FloatQuad()
        result.setP1(mapPoint(q.p1()))
        result.setP2(mapPoint(q.p2()))
        result.setP3(mapPoint(q.p3()))
        result.setP4(mapPoint(q.p4()))
        return result
    }

    @cxx
    @implementation
    public mutating func blend(_ from: WebCore.AffineTransform, _ progress: Double, _ compositeOperation: WebCore.CompositeOperation) {
        var srA = Coefficients(from).decomposed()
        var srB = Coefficients(self).decomposed()

        // If x-axis of one is flipped, and y-axis of the other, convert to an unflipped rotation.
        if (srA.scaleX < 0 && srB.scaleY < 0) || (srA.scaleY < 0 && srB.scaleX < 0) {
            srA.scaleX = -srA.scaleX
            srA.scaleY = -srA.scaleY
            srA.angle += srA.angle < 0 ? Double.pi : -Double.pi
        }

        // Don't rotate the long way around.
        srA.angle = fmod(srA.angle, 2 * Double.pi)
        srB.angle = fmod(srB.angle, 2 * Double.pi)

        if (srA.angle - srB.angle).magnitude > Double.pi {
            if srA.angle > srB.angle {
                srA.angle -= Double.pi * 2
            } else {
                srB.angle -= Double.pi * 2
            }
        }

        srA.scaleX = contractedMultiplyAdd(srA.scaleX, progress, srB.scaleX - srA.scaleX)
        srA.scaleY = contractedMultiplyAdd(srA.scaleY, progress, srB.scaleY - srA.scaleY)
        srA.angle = contractedMultiplyAdd(srA.angle, progress, srB.angle - srA.angle)
        srA.remainderA = contractedMultiplyAdd(srA.remainderA, progress, srB.remainderA - srA.remainderA)
        srA.remainderB = contractedMultiplyAdd(srA.remainderB, progress, srB.remainderB - srA.remainderB)
        srA.remainderC = contractedMultiplyAdd(srA.remainderC, progress, srB.remainderC - srA.remainderC)
        srA.remainderD = contractedMultiplyAdd(srA.remainderD, progress, srB.remainderD - srA.remainderD)
        srA.translateX = contractedMultiplyAdd(srA.translateX, progress, srB.translateX - srA.translateX)
        srA.translateY = contractedMultiplyAdd(srA.translateY, progress, srB.translateY - srA.translateY)

        if compositeOperation.rawValue != WebCore.CompositeOperation.Replace.rawValue {
            srA.scaleX += srA.scaleX
            srA.scaleY += srA.scaleY
            srA.angle += srA.angle
            srA.remainderA += srA.remainderA
            srA.remainderB += srA.remainderB
            srA.remainderC += srA.remainderC
            srA.remainderD += srA.remainderD
            srA.translateX += srA.translateX
            srA.translateY += srA.translateY
        }

        self = Coefficients(recomposing: srA).transform
    }

    @cxx
    @implementation
    public func toTransformationMatrix() -> WebCore.TransformationMatrix {
        WebCore.TransformationMatrix(a(), b(), c(), d(), e(), f())
    }

    @cxx
    @implementation
    public func decomposed() -> WebCore.AffineTransform.DecomposedType {
        Coefficients(self).decomposed()
    }

    @cxx
    @implementation
    public mutating func recompose(_ decomp: WebCore.AffineTransform.DecomposedType) {
        self = Coefficients(recomposing: decomp).transform
    }
}
