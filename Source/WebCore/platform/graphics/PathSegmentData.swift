// Copyright (C) 2023-2026 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT

// std::optional's value comes from Cxx. Xcode builds don't find it unless this file imports Cxx.
private import Cxx
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.FloatRoundedRect
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.PathSegmentData
import WebCore_Private.Core.RotationDirection

// pi_v<float> and the angles built from it: pi rounded to float (Swift's Float.pi is rounded down).
private let pi = Float(Double.pi)
private let radiansPerTurn = 2 * pi

private func deg2rad(_ degrees: Float) -> Float {
    degrees * (pi / 180)
}

private func extendRect(
    _ rect: inout WebCore.FloatRect,
    _ a: WebCore.FloatPoint,
    _ b: WebCore.FloatPoint,
    _ c: WebCore.FloatPoint
) {
    let minX = stdMin(stdMin(a.x(), b.x()), c.x())
    let maxX = stdMax(stdMax(a.x(), b.x()), c.x())
    let minY = stdMin(stdMin(a.y(), b.y()), c.y())
    let maxY = stdMax(stdMax(a.y(), b.y()), c.y())

    rect.extend(WebCore.FloatPoint(minX, minY), WebCore.FloatPoint(maxX, maxY))
}

private func extendRect(
    _ rect: inout WebCore.FloatRect,
    _ a: WebCore.FloatPoint,
    _ b: WebCore.FloatPoint,
    _ c: WebCore.FloatPoint,
    _ d: WebCore.FloatPoint
) {
    let minX = stdMin(stdMin(a.x(), b.x()), stdMin(c.x(), d.x()))
    let maxX = stdMax(stdMax(a.x(), b.x()), stdMax(c.x(), d.x()))
    let minY = stdMin(stdMin(a.y(), b.y()), stdMin(c.y(), d.y()))
    let maxY = stdMax(stdMax(a.y(), b.y()), stdMax(c.y(), d.y()))

    rect.extend(WebCore.FloatPoint(minX, minY), WebCore.FloatPoint(maxX, maxY))
}

private func offsetPoint(_ center: WebCore.FloatPoint, offsetX: Float, offsetY: Float) -> WebCore.FloatPoint {
    WebCore.FloatPoint(center.x() + offsetX, center.y() + offsetY)
}

private func pathEndPoint(_ endPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
    WebCore.PathEndPoint(endPoint: endPoint, lastMoveToPoint: lastMoveToPoint)
}

private func endPointWithoutContext(_ segmentEndPoint: WebCore.PathEndPoint) -> WebCore.OptionalFloatPoint {
    WebCore.OptionalFloatPoint(segmentEndPoint.endPoint)
}

// The rect of a rounded rect the caller holds.
private func rectOf(_ roundedRect: borrowing WebCore.FloatRoundedRect) -> WebCore.FloatRect {
    // Safety: rect() returns a reference into roundedRect, which is borrowed here, not copied, and which the caller
    // holds until the reference is loaded here.
    #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
    unsafe roundedRect.rect().pointee
    #else
    unsafe roundedRect.__rectUnsafe().pointee
    #endif
}

private func calculateQuadratic(_ t: Float, _ p0: Float, _ p1: Float, _ p2: Float) -> Float {
    // Fallback to a value which won't affect the calculations.
    if !(t >= 0 && t <= 1) {
        return p0
    }

    let s = 1 - t

    // B(t) = (1 - t)^2 P0 + 2 (1 - t)t P1 + t^2 P2, 0 <= t <= 1
    return (2 * s * t * p1).addingProduct(s * s, p0).addingProduct(t * t, p2)
}

private func calculateQuadraticExtremity(_ p0: Float, _ p1: Float, _ p2: Float) -> Float {
    // B(t)  = (1 - t)^2 P0 + 2 (1 - t)t P1 + t^2 P2, 0 <= t <= 1
    // B'(t) = 2(1 - t) (P1 - P0) + 2t (P2 - P1)
    //       = 2 (P1 - P0) + 2t (P0 - 2P1 + P2)
    //
    // Let i = P1 - P0
    //     j = P2 - P1
    //
    // B'(t) = 2i - 2t (i - j)
    //
    // Let k = i - j
    //
    // B'(t) = 2i - 2kt
    //
    // Solve for B'(t) = 0
    //
    //     t = i / k
    //
    let i = p1 - p0
    let j = p2 - p1

    let k = i - j

    let epsilon: Float = 0.1

    if k.magnitude < epsilon {
        return calculateQuadratic(0.5, p0, p1, p2)
    }

    return calculateQuadratic(i / k, p0, p1, p2)
}

private func calculateQuadraticExtremity(
    _ currentPoint: WebCore.FloatPoint,
    _ controlPoint: WebCore.FloatPoint,
    _ endPoint: WebCore.FloatPoint
) -> WebCore.FloatPoint {
    let x = calculateQuadraticExtremity(currentPoint.x(), controlPoint.x(), endPoint.x())
    let y = calculateQuadraticExtremity(currentPoint.y(), controlPoint.y(), endPoint.y())
    return WebCore.FloatPoint(x, y)
}

private func calculateBezier(_ t: Float, _ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float) -> Float {
    // Fallback to a value which won't affect the calculations.
    if !(t >= 0 && t <= 1) {
        return p0
    }

    let s = 1 - t

    // B(t)  = (1 - t)^3 P0 + 3 (1 - t)^2 t P1 + 3 (1 -t) t^2 P2 + t^3 p3, 0 <= t <= 1
    return (3 * s * s * t * p1)
        .addingProduct(s * s * s, p0)
        .addingProduct(3 * s * t * t, p2)
        .addingProduct(t * t * t, p3)
}

private func calculateBezierExtremities(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float) -> (Float, Float) {
    // B(t)  = (1 - t)^3 P0 + 3 (1 - t)^2 t P1 + 3 (1 -t) t^2 P2 + t^3 p3, 0 <= t <= 1
    // B'(t) = 3(1 - t)^2 (P1 - P0) + 6(1 - t)t (P2 - P1) + 3t^2 (P3 - P2)
    //
    // Let i = P1 - P0
    //     j = P2 - P1
    //     k = P3 - P2
    //
    // B'(t) = 3i(1 - t)^2 + 6j(1 - t)t + 3kt^2
    //       = (3i - 6j + 3k)t^2 + (-6i + 6j)t + 3i
    //
    // Let a = 3i - 6j + 3k
    //     b = -6i + 6j
    //     c = 3i
    //
    // B'(t) = at^2 + bt + c
    //
    // Solve for B'(t) = 0
    //
    //     t = (-b (+/-) sqrt(b^2 - 4ac))) / 2a
    //
    let i = p1 - p0
    let j = p2 - p1
    let k = p3 - p2

    let a = (-(6 * j)).addingProduct(3, i).addingProduct(3, k)
    let b = (-(6 * i)).addingProduct(6, j)
    let c = 3 * i

    let epsilon: Float = 0.1

    // Solve for the linear equation bt + c = 0.
    if a.magnitude < epsilon {
        let t: Float
        // Get the t-coordinate of the quadartic curve vertex. It has to
        // be the mid-point between the current point and the end point.
        if b.magnitude < epsilon {
            t = 0.5
        } else {
            t = -c / b
        }
        let s = calculateBezier(t, p0, p1, p2, p3)
        return (s, s)
    }

    let sqrtPart = (-(4 * a * c)).addingProduct(b, b)
    if sqrtPart < 0 {
        return (p0, p0)
    }

    let t1 = (-b + sqrtPart.squareRoot()) / (2 * a)
    let t2 = (-b - sqrtPart.squareRoot()) / (2 * a)

    let s1 = calculateBezier(t1, p0, p1, p2, p3)
    let s2 = calculateBezier(t2, p0, p1, p2, p3)

    return (s1, s2)
}

private func calculateBezierExtremities(
    _ currentPoint: WebCore.FloatPoint,
    _ controlPoint1: WebCore.FloatPoint,
    _ controlPoint2: WebCore.FloatPoint,
    _ endPoint: WebCore.FloatPoint
) -> (WebCore.FloatPoint, WebCore.FloatPoint) {
    let x = calculateBezierExtremities(currentPoint.x(), controlPoint1.x(), controlPoint2.x(), endPoint.x())
    let y = calculateBezierExtremities(currentPoint.y(), controlPoint1.y(), controlPoint2.y(), endPoint.y())

    return (WebCore.FloatPoint(x.0, y.0), WebCore.FloatPoint(x.1, y.1))
}

private func angleOfLine(_ p1: WebCore.FloatPoint, _ p2: WebCore.FloatPoint) -> Float {
    if Double((p1.x() - p2.x()).magnitude) < 0.00001 {
        return p1.y() - p2.y() >= 0 ? pi / 2 : 3 * pi / 2
    }
    return atan2f(p1.y() - p2.y(), p1.x() - p2.x())
}

private func calculateArcToEndPoint(
    _ currentPoint: WebCore.FloatPoint,
    _ controlPoint1: WebCore.FloatPoint,
    _ controlPoint2: WebCore.FloatPoint,
    _ radius: Float
) -> WebCore.FloatPoint {
    let angle1 = angleOfLine(currentPoint, controlPoint1)
    let angle2 = angleOfLine(controlPoint1, controlPoint2)
    let angleBteweenLines = angle2 - angle1

    if Double(angleBteweenLines.magnitude) < 0.00001 || angleBteweenLines.magnitude >= pi / 2 {
        return controlPoint1
    }

    let adjacent = (radius / tanf(angleBteweenLines / 2)).magnitude

    let x = controlPoint1.x().addingProduct(adjacent, cosf(angle2))
    let y = controlPoint1.y().addingProduct(-adjacent, sinf(angle2))
    return WebCore.FloatPoint(x, y)
}

private func angleInClockwise(_ angle: Float, _ direction: WebCore.RotationDirection) -> Float {
    direction == .Clockwise ? angle : angle - radiansPerTurn
}

private func isInRange(_ a: Float, _ minimum: Float, _ maximum: Float) -> Bool {
    a >= minimum && a <= maximum
}

private func arcEndPoint(
    center: WebCore.FloatPoint,
    radiusX: Float,
    radiusY: Float,
    angle: Float
) -> WebCore.FloatPoint {
    offsetPoint(center, offsetX: radiusX * cosf(angle), offsetY: -radiusY * sinf(angle))
}

private func arcBoundingRect(
    _ arc: WebCore.PathArc,
    extending boundingRect: WebCore.FloatRect
) -> WebCore.FloatRect {
    var boundingRect = boundingRect
    let center = arc.center
    let radius = arc.radius
    let circleRect = rectBetween(
        WebCore.FloatPoint(center.x() - radius, center.y() - radius),
        WebCore.FloatPoint(center.x() + radius, center.y() + radius)
    )

    if arc.endAngle - arc.startAngle >= radiansPerTurn {
        boundingRect.extend(circleRect.minXMinYCorner(), circleRect.maxXMaxYCorner())
        return boundingRect
    }

    var x1 = center.x().addingProduct(radius, cosf(arc.startAngle))
    var y1 = center.y().addingProduct(radius, sinf(arc.startAngle))

    var x2 = center.x().addingProduct(radius, cosf(arc.endAngle))
    var y2 = center.y().addingProduct(radius, sinf(arc.endAngle))

    var startAngle = arc.startAngle
    var endAngle = arc.endAngle

    if x1 > x2 {
        swap(&x1, &x2)
    }

    if y1 > y2 {
        swap(&y1, &y2)
    }

    if arc.direction == .Counterclockwise {
        swap(&startAngle, &endAngle)
        startAngle = angleInClockwise(startAngle, arc.direction)
    }

    if isInRange(0, startAngle, endAngle) {
        x2 = circleRect.maxX()
    }

    if isInRange(angleInClockwise(pi / 2, arc.direction), startAngle, endAngle) {
        y2 = circleRect.maxY()
    }

    if isInRange(angleInClockwise(pi, arc.direction), startAngle, endAngle) {
        x1 = circleRect.x()
    }

    if isInRange(angleInClockwise(3 * pi / 2, arc.direction), startAngle, endAngle) {
        y1 = circleRect.y()
    }

    boundingRect.extend(WebCore.FloatPoint(x1, y1))
    boundingRect.extend(WebCore.FloatPoint(x2, y2))
    return boundingRect
}

private func arcFastBoundingRect(
    _ arc: WebCore.PathArc,
    extending boundingRect: WebCore.FloatRect
) -> WebCore.FloatRect {
    var boundingRect = boundingRect
    let center = arc.center
    let radius = arc.radius
    let minXMinYCorner = WebCore.FloatPoint(center.x() - radius, center.y() - radius)
    let maxXMaxYCorner = WebCore.FloatPoint(center.x() + radius, center.y() + radius)
    boundingRect.extend(minXMinYCorner, maxXMaxYCorner)
    return boundingRect
}

// AffineTransform::mapPoint(const FloatPoint&), in double and narrowed to float. clang contracts each
// m0 * x + m2 * y + m4 to fma(m0, x, m2 * y) + m4, so the product of c and y is rounded and the product of a and x is
// fused with the add. The final add of the translation is not fused, as neither operand is a product.
extension WebCore.AffineTransform {
    fileprivate func mappedPoint(_ point: WebCore.FloatPoint) -> WebCore.FloatPoint {
        let x = Double(point.x())
        let y = Double(point.y())
        let mappedX = (c() * y).addingProduct(a(), x) + e()
        let mappedY = (d() * y).addingProduct(b(), x) + f()
        return WebCore.FloatPoint(Float(mappedX), Float(mappedY))
    }
}

// FloatRect(topLeft, bottomRight): the size is each difference of corners, in float.
private func rectBetween(_ topLeft: WebCore.FloatPoint, _ bottomRight: WebCore.FloatPoint) -> WebCore.FloatRect {
    WebCore.FloatRect(
        topLeft.x(),
        topLeft.y(),
        bottomRight.x() - topLeft.x(),
        bottomRight.y() - topLeft.y()
    )
}

// FloatRect::uniteEvenIfEmpty: std::min and std::max of the edges, then shiftEdgesTo.
private func uniting(_ boundingRect: WebCore.FloatRect, _ rect: WebCore.FloatRect) -> WebCore.FloatRect {
    let minX = stdMin(boundingRect.x(), rect.x())
    let minY = stdMin(boundingRect.y(), rect.y())
    let maxX = stdMax(boundingRect.maxX(), rect.maxX())
    let maxY = stdMax(boundingRect.maxY(), rect.maxY())
    return WebCore.FloatRect(minX, minY, maxX - minX, maxY - minY)
}

private func extending(_ boundingRect: WebCore.FloatRect, by points: WebCore.FloatPoint...) -> WebCore.FloatRect {
    var boundingRect = boundingRect
    for point in points {
        boundingRect.extend(point)
    }
    return boundingRect
}

extension WebCore.PathMoveTo {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(point, point)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        boundingRect
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        point = transform.mappedPoint(point)
    }
}

extension WebCore.PathLineTo {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(point, lastMoveToPoint)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extending(boundingRect, by: currentPoint, point)
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        point = transform.mappedPoint(point)
    }
}

extension WebCore.PathQuadCurveTo {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(self.endPoint, lastMoveToPoint)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, currentPoint, controlPoint, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let extremity = calculateQuadraticExtremity(currentPoint, controlPoint, endPoint)
        extendRect(&boundingRect, currentPoint, extremity, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        controlPoint = transform.mappedPoint(controlPoint)
        endPoint = transform.mappedPoint(endPoint)
    }
}

extension WebCore.PathBezierCurveTo {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(self.endPoint, lastMoveToPoint)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, currentPoint, controlPoint1, controlPoint2, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let bezierExtremities = calculateBezierExtremities(currentPoint, controlPoint1, controlPoint2, endPoint)
        extendRect(&boundingRect, currentPoint, bezierExtremities.0, bezierExtremities.1, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        controlPoint1 = transform.mappedPoint(controlPoint1)
        controlPoint2 = transform.mappedPoint(controlPoint2)
        endPoint = transform.mappedPoint(endPoint)
    }
}

extension WebCore.PathArcTo {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(calculateArcToEndPoint(currentPoint, controlPoint1, controlPoint2, radius), lastMoveToPoint)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        WebCore.OptionalFloatPoint()
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, currentPoint, controlPoint1, controlPoint2)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let endPoint = calculateArcToEndPoint(currentPoint, controlPoint1, controlPoint2, radius)
        extendRect(&boundingRect, currentPoint, controlPoint1, endPoint)
        return boundingRect
    }
}

extension WebCore.PathArc {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(
            arcEndPoint(center: center, radiusX: radius, radiusY: radius, angle: endAngle),
            arcEndPoint(center: center, radiusX: radius, radiusY: radius, angle: startAngle)
        )
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        arcFastBoundingRect(self, extending: boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        arcBoundingRect(self, extending: boundingRect)
    }
}

extension WebCore.PathClosedArc {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        let start = arcEndPoint(center: arc.center, radiusX: arc.radius, radiusY: arc.radius, angle: arc.startAngle)
        return pathEndPoint(start, start)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        arc.extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        arc.extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }
}

extension WebCore.PathEllipse {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        let start = arcEndPoint(center: center, radiusX: radiusX, radiusY: radiusY, angle: startAngle)
        let end = arcEndPoint(center: center, radiusX: radiusX, radiusY: radiusY, angle: endAngle)
        if rotation == 0 {
            return pathEndPoint(end, start)
        }

        let rotation = WebCore.AffineTransform.makeRotation(Double(deg2rad(self.rotation)))
        return pathEndPoint(rotation.mappedPoint(end), rotation.mappedPoint(start))
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let minXMinYCorner = WebCore.FloatPoint(center.x() - radiusX, center.y() - radiusY)
        let maxXMaxYCorner = WebCore.FloatPoint(center.x() + radiusX, center.y() + radiusY)

        if rotation == 0 {
            boundingRect.extend(minXMinYCorner, maxXMaxYCorner)
            return boundingRect
        }

        var rect = rectBetween(minXMinYCorner, maxXMaxYCorner)
        let rotation = WebCore.AffineTransform.makeRotation(Double(deg2rad(self.rotation)))
        rect = rotation.mapRect(rect)
        return uniting(boundingRect, rect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        // FIXME: Implement this function.
        extending(boundingRect, by: currentPoint)
    }
}

extension WebCore.PathEllipseInRect {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        let start = offsetPoint(rect.center(), offsetX: rect.width() / 2, offsetY: 0)
        return pathEndPoint(start, start)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        uniting(boundingRect, rect)
    }
}

extension WebCore.PathRect {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(rect.location(), rect.location())
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        uniting(boundingRect, rect)
    }
}

extension WebCore.PathRoundedRect {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        let rect = rectOf(roundedRect)
        return pathEndPoint(rect.location(), rect.location())
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        uniting(boundingRect, rectOf(roundedRect))
    }
}

extension WebCore.PathContinuousRoundedRect {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(rect.location(), rect.location())
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        uniting(boundingRect, rect)
    }
}

extension WebCore.PathDataLine {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(self.endPoint(), start())
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extendedBoundingRect(currentPoint, lastMoveToPoint, boundingRect)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extending(boundingRect, by: start(), endPoint())
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        setStart(transform.mappedPoint(start()))
        setEnd(transform.mappedPoint(endPoint()))
    }
}

extension WebCore.PathDataQuadCurve {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(self.endPoint, start)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, start, controlPoint, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let extremity = calculateQuadraticExtremity(start, controlPoint, endPoint)
        extendRect(&boundingRect, start, extremity, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        start = transform.mappedPoint(start)
        controlPoint = transform.mappedPoint(controlPoint)
        endPoint = transform.mappedPoint(endPoint)
    }
}

extension WebCore.PathDataBezierCurve {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(self.endPoint, start)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, start, controlPoint1, controlPoint2, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let bezierExtremities = calculateBezierExtremities(start, controlPoint1, controlPoint2, endPoint)
        extendRect(&boundingRect, start, bezierExtremities.0, bezierExtremities.1, endPoint)
        return boundingRect
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
        start = transform.mappedPoint(start)
        controlPoint1 = transform.mappedPoint(controlPoint1)
        controlPoint2 = transform.mappedPoint(controlPoint2)
        endPoint = transform.mappedPoint(endPoint)
    }
}

extension WebCore.PathDataArc {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(calculateArcToEndPoint(start, controlPoint1, controlPoint2, radius), start)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        endPointWithoutContext(calculatedEndPoint(WebCore.FloatPoint(), WebCore.FloatPoint()))
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        extendRect(&boundingRect, start, controlPoint1, controlPoint2)
        return boundingRect
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        var boundingRect = boundingRect
        let endPoint = calculateArcToEndPoint(start, controlPoint1, controlPoint2, radius)
        extendRect(&boundingRect, start, controlPoint1, endPoint)
        return boundingRect
    }
}

extension WebCore.PathCloseSubpath {
    @cxx
    @implementation
    func calculatedEndPoint(_ currentPoint: WebCore.FloatPoint, _ lastMoveToPoint: WebCore.FloatPoint) -> WebCore.PathEndPoint {
        pathEndPoint(lastMoveToPoint, lastMoveToPoint)
    }

    @cxx
    @implementation
    func tryGetEndPointWithoutContext() -> WebCore.OptionalFloatPoint {
        WebCore.OptionalFloatPoint()
    }

    @cxx
    @implementation
    func extendedFastBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extending(boundingRect, by: lastMoveToPoint)
    }

    @cxx
    @implementation
    func extendedBoundingRect(
        _ currentPoint: WebCore.FloatPoint,
        _ lastMoveToPoint: WebCore.FloatPoint,
        _ boundingRect: WebCore.FloatRect
    ) -> WebCore.FloatRect {
        extending(boundingRect, by: lastMoveToPoint)
    }

    @cxx
    @implementation
    mutating func transform(_ transform: WebCore.AffineTransform) {
    }
}

#endif
