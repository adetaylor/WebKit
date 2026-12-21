// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2014-2023 Apple Inc. All rights reserved.
// Copyright (C) 2013 Google Inc. All rights reserved.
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

internal import Darwin
internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatQuad
internal import WebCore_Private.Core.FloatRect
internal import WebCore_Private.Core.FloatSize
internal import WebCore_Private.Core.GeometryUtilities
internal import wtf.Core.MathExtras

private let piFloat = Float(Double.pi)

@inline(always)
private func contractedMultiplyAdd(_ sum: Float, _ a: Float, _ b: Float) -> Float {
    #if arch(arm64)
    sum.addingProduct(a, b)
    #else
    sum + a * b
    #endif
}

@inline(always)
private func stdMin(_ a: Float, _ b: Float) -> Float {
    b < a ? b : a
}

@inline(always)
private func stdMax(_ a: Float, _ b: Float) -> Float {
    a < b ? b : a
}

private func libcxxMidpoint(_ a: Float, _ b: Float) -> Float {
    let lo = Float.leastNormalMagnitude * 2
    let hi = Float.greatestFiniteMagnitude / 2
    if abs(a) <= hi && abs(b) <= hi {
        return (a + b) / 2
    }
    if abs(a) < lo {
        return a + b / 2
    }
    if abs(b) < lo {
        return a / 2 + b
    }
    return a / 2 + b / 2
}

private func diagonalLength(_ width: Float, _ height: Float) -> Float {
    hypot(width, height)
}

private func dot(_ uWidth: Float, _ uHeight: Float, _ vWidth: Float, _ vHeight: Float) -> Float {
    contractedMultiplyAdd(uHeight * vHeight, uWidth, vWidth)
}

private func intersection(
    _ p1: (x: Float, y: Float),
    _ p2: (x: Float, y: Float),
    _ d1: (x: Float, y: Float),
    _ d2: (x: Float, y: Float)
) -> (x: Float, y: Float)? {
    let pxLength = p2.x - p1.x
    let pyLength = p2.y - p1.y

    let dxLength = d2.x - d1.x
    let dyLength = d2.y - d1.y

    let denom = contractedMultiplyAdd(-(pyLength * dxLength), pxLength, dyLength)
    if denom == 0 {
        return nil
    }

    let param = contractedMultiplyAdd(-((d1.y - p1.y) * dxLength), d1.x - p1.x, dyLength) / denom

    return (contractedMultiplyAdd(p1.x, param, pxLength), contractedMultiplyAdd(p1.y, param, pyLength))
}

private func optionalPoint(_ point: (x: Float, y: Float)?) -> WebCore.OptionalFloatPoint {
    guard let point else {
        return .init()
    }
    return .init(WebCore.FloatPoint(point.x, point.y))
}

private func angleBetweenVectors(_ u: (width: Float, height: Float), _ v: (width: Float, height: Float)) -> Float {
    let magnitudes = diagonalLength(u.width, u.height) * diagonalLength(v.width, v.height)
    if magnitudes == 0 {
        return 0
    }
    let cosine = dot(u.width, u.height, v.width, v.height) / magnitudes
    let clamped = cosine >= 1 ? 1 : (cosine <= -1 ? -1 : cosine)
    return acos(clamped)
}

// Get the side of box the ray intersects with
private func intersectionSide(
    _ boundingRect: WebCore.FloatRect,
    _ position: WebCore.FloatPoint,
    _ angle: Float
) -> (distance: Double, isHorizontalSide: Bool) {
    // Get possible intersection sides
    let angleInRadians = angle * wtf.radiansPerDegreeFloat
    let top = abs(Double(position.y()))
    let bottom = abs(Double(position.y() - boundingRect.height()))
    let left = abs(Double(position.x()))
    let right = abs(Double(position.x() - boundingRect.width()))
    let cosine = cos(angleInRadians)
    let sine = sin(angleInRadians)
    let s1 = cosine >= 0 ? top : bottom
    let s2 = sine >= 0 ? right : left
    let acuteAngle = toRelatedAcuteAngle(angle) * wtf.radiansPerDegreeFloat
    let acuteSine = sin(acuteAngle)
    let acuteCosine = cos(acuteAngle)
    if Double(acuteSine) * s1 > Double(acuteCosine) * s2 {
        return (s2, true)
    }
    return (s1, false)
}

@cxx
@implementation
public func euclidianDistance(_ delta: WebCore.FloatSize) -> Float {
    diagonalLength(delta.width(), delta.height())
}

@cxx
@implementation
public func euclidianDistance(_ p1: WebCore.FloatPoint, _ p2: WebCore.FloatPoint) -> Float {
    diagonalLength(p1.x() - p2.x(), p1.y() - p2.y())
}

@cxx
@implementation
public func findIntersection(
    _ p1: WebCore.FloatPoint,
    _ p2: WebCore.FloatPoint,
    _ d1: WebCore.FloatPoint,
    _ d2: WebCore.FloatPoint
) -> WebCore.OptionalFloatPoint {
    optionalPoint(
        intersection(
            (p1.x(), p1.y()),
            (p2.x(), p2.y()),
            (d1.x(), d1.y()),
            (d2.x(), d2.y())
        )
    )
}

@cxx
@implementation
public func mapPoint(_ p: WebCore.FloatPoint, _ srcRect: WebCore.FloatRect, _ destRect: WebCore.FloatRect) -> WebCore.FloatPoint {
    if srcRect.width() == 0 || srcRect.height() == 0 {
        return p
    }

    let widthScale = destRect.width() / srcRect.width()
    let heightScale = destRect.height() / srcRect.height()

    return WebCore.FloatPoint(
        contractedMultiplyAdd(destRect.x(), p.x() - srcRect.x(), widthScale),
        contractedMultiplyAdd(destRect.y(), p.y() - srcRect.y(), heightScale)
    )
}

@cxx
@implementation
public func mapRect(_ r: WebCore.FloatRect, _ srcRect: WebCore.FloatRect, _ destRect: WebCore.FloatRect) -> WebCore.FloatRect {
    if srcRect.width() == 0 || srcRect.height() == 0 {
        return WebCore.FloatRect()
    }

    let widthScale = destRect.width() / srcRect.width()
    let heightScale = destRect.height() / srcRect.height()
    return WebCore.FloatRect(
        contractedMultiplyAdd(destRect.x(), r.x() - srcRect.x(), widthScale),
        contractedMultiplyAdd(destRect.y(), r.y() - srcRect.y(), heightScale),
        r.width() * widthScale,
        r.height() * heightScale
    )
}

@cxx
@implementation
public func largestRectWithAspectRatioInsideRect(_ aspectRatio: Float, _ srcRect: WebCore.FloatRect) -> WebCore.FloatRect {
    var destRect = srcRect
    if aspectRatio > srcRect.width() / srcRect.height() {
        let dy = srcRect.width() / aspectRatio - srcRect.height()
        destRect.inflateY(dy / 2)
        return destRect
    }
    let dx = contractedMultiplyAdd(-srcRect.width(), srcRect.height(), aspectRatio)
    destRect.inflateX(dx / 2)
    return destRect
}

@cxx
@implementation
public func boundsOfRotatingRect(_ r: WebCore.FloatRect) -> WebCore.FloatRect {
    let minX = r.x()
    let minY = r.y()
    let maxX = r.x() + r.width()
    let maxY = r.y() + r.height()

    // Compute the furthest corner from the origin.
    var maxCornerDistance = diagonalLength(0 - minX, 0 - minY)
    maxCornerDistance = stdMax(maxCornerDistance, diagonalLength(0 - maxX, 0 - minY))
    maxCornerDistance = stdMax(maxCornerDistance, diagonalLength(0 - minX, 0 - maxY))
    maxCornerDistance = stdMax(maxCornerDistance, diagonalLength(0 - maxX, 0 - maxY))

    return WebCore.FloatRect(-maxCornerDistance, -maxCornerDistance, 2 * maxCornerDistance, 2 * maxCornerDistance)
}

@cxx
@implementation
public func smallestRectWithAspectRatioAroundRect(_ aspectRatio: Float, _ srcRect: WebCore.FloatRect) -> WebCore.FloatRect {
    var destRect = srcRect
    if aspectRatio < srcRect.width() / srcRect.height() {
        let dy = srcRect.width() / aspectRatio - srcRect.height()
        destRect.inflateY(dy / 2)
        return destRect
    }
    let dx = contractedMultiplyAdd(-srcRect.width(), srcRect.height(), aspectRatio)
    destRect.inflateX(dx / 2)
    return destRect
}

@cxx
@implementation
public func fullRectFromSubrectAndSize(
    _ naturalSize: WebCore.FloatSize,
    _ subrect: WebCore.FloatRect,
    _ destRect: WebCore.FloatRect
) -> WebCore.FloatRect {
    let scaleX = destRect.width() / subrect.width()
    let scaleY = destRect.height() / subrect.height()
    return WebCore.FloatRect(
        contractedMultiplyAdd(destRect.x(), -subrect.x(), scaleX),
        contractedMultiplyAdd(destRect.y(), -subrect.y(), scaleY),
        naturalSize.width() * scaleX,
        naturalSize.height() * scaleY
    )
}

@cxx
@implementation
public func sizeWithAreaAndAspectRatio(_ area: Float, _ aspectRatio: Float) -> WebCore.FloatSize {
    let scaledWidth = (area * aspectRatio).squareRoot()
    return WebCore.FloatSize(scaledWidth, scaledWidth / aspectRatio)
}

@cxx
@implementation
public func ellipseContainsPoint(_ center: WebCore.FloatPoint, _ radii: WebCore.FloatSize, _ point: WebCore.FloatPoint) -> Bool {
    let radiusX = radii.width()
    let radiusY = radii.height()
    if radiusX <= 0 || radiusY <= 0 {
        return false
    }

    // First, offset the query point so that the ellipse is effectively centered at the origin.
    var x = point.x() + -center.x()
    var y = point.y() + -center.y()

    // If the point lies outside of the bounding box determined by the radii of the ellipse, it can't possibly
    // be contained within the ellipse, so bail early.
    if x < -radiusX || x > radiusX || y < -radiusY || y > radiusY {
        return false
    }

    // Let (x, y) represent the translated point, and let (Rx, Ry) represent the radii of an ellipse centered at the origin.
    // (x, y) is contained within the ellipse if, after scaling the ellipse to be a unit circle, the identically scaled
    // point lies within that unit circle. In other words, the squared distance (x/Rx)^2 + (y/Ry)^2 of the transformed point
    // to the origin is no greater than 1. This is equivalent to checking whether or not the point (xRy, yRx) lies within a
    // circle of radius RxRy.
    x *= radiusY
    y *= radiusX
    let transformedRadius = radiusX * radiusY

    // We can bail early if |xRy| + |yRx| <= RxRy to avoid additional multiplications, since that means the Manhattan distance
    // of the transformed point is less than the radius, so the point must lie within the transformed circle.
    return x.magnitude + y.magnitude <= transformedRadius
        || contractedMultiplyAdd(y * y, x, x) <= transformedRadius * transformedRadius
}

@cxx
@implementation
public func midPoint(_ first: WebCore.FloatPoint, _ second: WebCore.FloatPoint) -> WebCore.FloatPoint {
    WebCore.FloatPoint(libcxxMidpoint(first.x(), second.x()), libcxxMidpoint(first.y(), second.y()))
}

@cxx
@implementation
public func dotProduct(_ u: WebCore.FloatSize, _ v: WebCore.FloatSize) -> Float {
    dot(u.width(), u.height(), v.width(), v.height())
}

@cxx
@implementation
public func rotatedBoundingRectWithMinimumAngleOfRotation(
    _ quad: WebCore.FloatQuad,
    _ minRotationInRadians: WebCore.OptionalFloat
) -> WebCore.RotatedRect {
    let twoPi = 2 * piFloat

    let minRotationAmount = Optional(fromCxx: minRotationInRadians) ?? Float.ulpOfOne

    let p1 = quad.p1()
    let p2 = quad.p2()
    let p3 = quad.p3()
    let p4 = quad.p4()

    let leftMidX = libcxxMidpoint(p1.x(), p4.x())
    let leftMidY = libcxxMidpoint(p1.y(), p4.y())
    let rightMidX = libcxxMidpoint(p2.x(), p3.x())
    let rightMidY = libcxxMidpoint(p2.y(), p3.y())
    let widthVectorWidth = rightMidX - leftMidX
    let widthVectorHeight = rightMidY - leftMidY

    let midPointToMidPointDistance = diagonalLength(widthVectorWidth, widthVectorHeight)
    let signOfWidthVectorHeight: Float = widthVectorHeight < 0 ? -1 : 1
    var angle: Float = 0
    if midPointToMidPointDistance != 0 {
        angle = signOfWidthVectorHeight * acos(widthVectorWidth / midPointToMidPointDistance)
    }
    if angle < 0 {
        angle += twoPi
    }

    if abs(angle) < minRotationAmount || abs(twoPi - angle) < minRotationAmount {
        let boundingBox = quad.boundingBox()
        let center = WebCore.FloatPoint(
            boundingBox.x() + boundingBox.width() / 2,
            boundingBox.y() + boundingBox.height() / 2
        )
        return WebCore.RotatedRect(
            center: center,
            size: WebCore.FloatSize(boundingBox.width(), boundingBox.height()),
            angleInRadians: 0
        )
    }

    let heightVector = (width: widthVectorHeight, height: -widthVectorWidth)
    let leftPerpendicularAngle = angleBetweenVectors(heightVector, (p1.x() - leftMidX, p1.y() - leftMidY))
    let rightPerpendicularAngle = angleBetweenVectors(heightVector, (p2.x() - rightMidX, p2.y() - rightMidY))

    let leftHypotenuseLength = diagonalLength(leftMidX - p1.x(), leftMidY - p1.y())
    let rightHypotenuseLength = diagonalLength(rightMidX - p2.x(), rightMidY - p2.y())

    let leftMargin = leftHypotenuseLength * sin(leftPerpendicularAngle)
    let leftHeight = leftHypotenuseLength * cos(leftPerpendicularAngle)
    let rightMargin = rightHypotenuseLength * sin(rightPerpendicularAngle)
    let rightHeight = rightHypotenuseLength * cos(rightPerpendicularAngle)
    let width = midPointToMidPointDistance + leftMargin + rightMargin
    let height = 2 * stdMax(leftHeight, rightHeight)

    let leftMidToCenterDistance = (midPointToMidPointDistance + rightMargin - leftMargin) / 2
    let center = WebCore.FloatPoint(
        leftMidX + widthVectorWidth * leftMidToCenterDistance / midPointToMidPointDistance,
        leftMidY + widthVectorHeight * leftMidToCenterDistance / midPointToMidPointDistance
    )
    return WebCore.RotatedRect(center: center, size: WebCore.FloatSize(width, height), angleInRadians: angle)
}

@cxx
@implementation
public func toPositiveAngle(_ angle: Float) -> Float {
    var result = angle.truncatingRemainder(dividingBy: 360)
    while result < 0 {
        result += 360
    }
    return result
}

// Compute acute angle from vertical axis
@cxx
@implementation
public func toRelatedAcuteAngle(_ angle: Float) -> Float {
    let reduced = toPositiveAngle(angle).truncatingRemainder(dividingBy: 180)
    return stdMin(reduced, 180 - reduced)
}

@cxx
@implementation
public func distanceOfPointToSidesOfRect(_ box: WebCore.FloatRect, _ position: WebCore.FloatPoint) -> WebCore.RectEdgesDouble {
    // Compute distance to each side of the containing box
    let top = abs(Double(position.y()))
    let bottom = abs(Double(position.y() - box.height()))
    let left = abs(Double(position.x()))
    let right = abs(Double(position.x() - box.width()))
    return WebCore.RectEdgesDouble(top, right, bottom, left)
}

@cxx
@implementation
public func distanceToClosestSide(_ p: WebCore.FloatPoint, _ size: WebCore.FloatSize) -> Float {
    let widthDelta = abs(size.width() - p.x())
    let heightDelta = abs(size.height() - p.y())

    return stdMin(stdMin(abs(p.x()), widthDelta), stdMin(abs(p.y()), heightDelta))
}

@cxx
@implementation
public func distanceToFarthestSide(_ p: WebCore.FloatPoint, _ size: WebCore.FloatSize) -> Float {
    let widthDelta = abs(size.width() - p.x())
    let heightDelta = abs(size.height() - p.y())

    return stdMax(stdMax(abs(p.x()), widthDelta), stdMax(abs(p.y()), heightDelta))
}

private func distancesToCorners(_ p: WebCore.FloatPoint, _ size: WebCore.FloatSize) -> (Float, Float, Float, Float) {
    let topLeft = diagonalLength(p.x() - 0, p.y() - 0)
    let topRight = diagonalLength(p.x() - size.width(), p.y() - 0)
    let bottomLeft = diagonalLength(p.x() - 0, p.y() - size.height())
    let bottomRight = diagonalLength(p.x() - size.width(), p.y() - size.height())
    return (topLeft, topRight, bottomLeft, bottomRight)
}

@cxx
@implementation
public func distanceToClosestCorner(_ p: WebCore.FloatPoint, _ size: WebCore.FloatSize) -> Float {
    let d = distancesToCorners(p, size)
    return stdMin(stdMin(d.0, d.1), stdMin(d.2, d.3))
}

@cxx
@implementation
public func distanceToFarthestCorner(_ p: WebCore.FloatPoint, _ size: WebCore.FloatSize) -> Float {
    let d = distancesToCorners(p, size)
    return stdMax(stdMax(d.0, d.1), stdMax(d.2, d.3))
}

@cxx
@implementation
public func verticesForBox(_ box: WebCore.FloatRect, _ position: WebCore.FloatPoint) -> WebCore.BoxVertices {
    var vertices = WebCore.BoxVertices()
    vertices[0] = WebCore.FloatPoint(-position.x(), -position.y())
    vertices[1] = WebCore.FloatPoint(box.width() - position.x(), -position.y())
    vertices[2] = WebCore.FloatPoint(box.width() - position.x(), box.height() - position.y())
    vertices[3] = WebCore.FloatPoint(-position.x(), box.height() - position.y())
    return vertices
}

@cxx
@implementation
public func lengthOfRayIntersectionWithBoundingBox(_ boundingRect: WebCore.FloatRect, _ ray: WebCore.FloatPointRay) -> Double {
    let length = lengthOfPointToSideOfIntersection(boundingRect, ray)
    let angleOfTriangle = angleOfPointToSideOfIntersection(boundingRect, ray)
    // Given a length and angle of a right triangle, calculate the hypotenuse, which corresponds to
    // the length from the given point to the intersecting point on the box
    return length / Double(cos(angleOfTriangle * wtf.radiansPerDegreeFloat))
}

@cxx
@implementation
public func lengthOfPointToSideOfIntersection(_ boundingRect: WebCore.FloatRect, _ ray: WebCore.FloatPointRay) -> Double {
    let position = ray.first
    if position.x() < 0 || position.x() > boundingRect.width() || position.y() < 0 || position.y() > boundingRect.height() {
        return 0
    }
    return intersectionSide(boundingRect, position, ray.second).distance
}

@cxx
@implementation
public func angleOfPointToSideOfIntersection(_ boundingRect: WebCore.FloatRect, _ ray: WebCore.FloatPointRay) -> Float {
    let side = intersectionSide(boundingRect, ray.first, ray.second)
    let angle = toRelatedAcuteAngle(ray.second)
    return side.isHorizontalSide ? 90 - angle : angle
}

@cxx
@implementation
public func normalizeAngleInRadians(_ radians: Float) -> Float {
    let circles = radians / wtf.radiansPerTurnFloat
    return wtf.radiansPerTurnFloat * (circles - circles.rounded(.down))
}

@cxx
@implementation
public func scaledRectAtOrigin(_ rect: WebCore.FloatRect, _ scale: Float, _ origin: WebCore.FloatPoint) -> WebCore.FloatRect {
    WebCore.FloatRect(
        origin.x() + (rect.x() - origin.x()) * scale,
        origin.y() + (rect.y() - origin.y()) * scale,
        rect.width() * scale,
        rect.height() * scale
    )
}
