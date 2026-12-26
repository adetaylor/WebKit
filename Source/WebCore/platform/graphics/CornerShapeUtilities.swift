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

// The safe Span overloads Swift synthesizes for the C++ span parameters call Cxx's Span(_unsafeCxxSpan:), which Xcode
// builds don't find unless this file imports Cxx.
private import Cxx
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebCore_Private.Core.CornerShapeUtilities
import WebCore_Private.Core.FloatRect

// Lengths below this are treated as zero (degenerate edge/radius)
private let degenerateLimit: Float = 1e-6

extension BezierPoint {
    fileprivate static func + (first: BezierPoint, second: BezierPoint) -> BezierPoint {
        BezierPoint(x: first.x + second.x, y: first.y + second.y)
    }

    fileprivate static func - (first: BezierPoint, second: BezierPoint) -> BezierPoint {
        BezierPoint(x: first.x - second.x, y: first.y - second.y)
    }

    fileprivate func scaled(_ factor: Float) -> BezierPoint {
        BezierPoint(x: x * factor, y: y * factor)
    }

    // `self + term`, where two NaNs give the term's NaN. arm64 returns the first operand's NaN and the compiler may
    // reorder a commutative add, so the NaN is picked here explicitly.
    fileprivate func adding(scaledTerm term: BezierPoint) -> BezierPoint {
        BezierPoint(
            x: term.x.isNaN ? term.x : term.x + x,
            y: term.y.isNaN ? term.y : term.y + y
        )
    }

    fileprivate var diagonalLength: Float { hypotf(x, y) }

    fileprivate var normalized: BezierPoint {
        let length = diagonalLength
        return length == 0 ? self : scaled(1.0 / length)
    }

    fileprivate var perpendicular: BezierPoint { BezierPoint(x: -y, y: x) }

    fileprivate var isZero: Bool { abs(x) < Float.ulpOfOne && abs(y) < Float.ulpOfOne }

    fileprivate func cross(_ other: BezierPoint) -> Float {
        (-(y * other.x)).addingProduct(x, other.y)
    }

    fileprivate var diagonalLengthSquared: Float {
        (y * y).addingProduct(x, x)
    }

    fileprivate func dot(_ other: BezierPoint) -> Float {
        (y * other.y).addingProduct(x, other.x)
    }
}

extension BezierBox {
    fileprivate func containsPoint(_ point: BezierPoint) -> Bool {
        point.x >= x && point.x <= maxX && point.y >= y && point.y <= maxY
    }
}

private func findIntersection(
    _ firstStart: BezierPoint,
    _ firstEnd: BezierPoint,
    _ secondStart: BezierPoint,
    _ secondEnd: BezierPoint
) -> BezierPoint? {
    let firstLengthX = firstEnd.x - firstStart.x
    let firstLengthY = firstEnd.y - firstStart.y

    let secondLengthX = secondEnd.x - secondStart.x
    let secondLengthY = secondEnd.y - secondStart.y

    let denominator = (-(firstLengthY * secondLengthX)).addingProduct(firstLengthX, secondLengthY)
    if denominator == 0 {
        return nil
    }

    let numerator = (-((secondStart.y - firstStart.y) * secondLengthX))
        .addingProduct(secondStart.x - firstStart.x, secondLengthY)
    let parameter = numerator / denominator

    return BezierPoint(
        x: firstStart.x.addingProduct(parameter, firstLengthX),
        y: firstStart.y.addingProduct(parameter, firstLengthY)
    )
}

private func findLineIntersection(
    _ firstOrigin: BezierPoint,
    _ firstDirection: BezierPoint,
    _ secondOrigin: BezierPoint,
    _ secondDirection: BezierPoint
) -> BezierPoint? {
    let parallelTolerance: Float = 1e-6
    let firstUnitDirection = firstDirection.normalized
    let secondUnitDirection = secondDirection.normalized

    if abs(firstUnitDirection.cross(secondUnitDirection)) < parallelTolerance {
        return nil
    }

    return findIntersection(
        firstOrigin,
        firstOrigin + firstUnitDirection,
        secondOrigin,
        secondOrigin + secondUnitDirection
    )
}

private func findSegmentLineIntersection(
    _ segmentStart: BezierPoint,
    _ segmentEnd: BezierPoint,
    _ lineStart: BezierPoint,
    _ lineEnd: BezierPoint
) -> BezierPoint? {
    guard let intersection = findIntersection(segmentStart, segmentEnd, lineStart, lineEnd) else {
        return nil
    }

    let segment = segmentEnd - segmentStart
    let lengthSquared = segment.diagonalLengthSquared
    if lengthSquared == 0 {
        return nil
    }

    let position = (intersection - segmentStart).dot(segment) / lengthSquared
    if position < 0 || position > 1 {
        return nil
    }
    return intersection
}

private func eccentricAngle(_ point: BezierPoint, _ center: BezierPoint, _ radiusX: Float, _ radiusY: Float) -> Float {
    atan2f((point.y - center.y) / radiusY, (point.x - center.x) / radiusX)
}

private struct ContourCorner {
    var start: BezierPoint
    var outer: BezierPoint
    var end: BezierPoint
    var center: BezierPoint
    var radii: BezierPoint
    var curvature: Double
    var orientation: WebCore.BoxCorner
}

private func cornerRadii(_ center: BezierPoint, _ outer: BezierPoint) -> BezierPoint {
    BezierPoint(x: abs(center.x - outer.x), y: abs(center.y - outer.y))
}

private func inwardDirection(_ orientation: WebCore.BoxCorner) -> (Float, Float) {
    let directionX: Float = (orientation == .TopLeft || orientation == .BottomLeft) ? 1.0 : -1.0 // left corners point right toward center
    let directionY: Float = (orientation == .TopLeft || orientation == .TopRight) ? 1.0 : -1.0 // top corners point down toward center
    return (directionX, directionY)
}

private func startsOnVerticalEdge(_ orientation: WebCore.BoxCorner) -> Bool {
    orientation == .TopLeft || orientation == .BottomRight
}

private func edgeBorders(_ orientation: WebCore.BoxCorner, _ startInset: Double, _ endInset: Double) -> (Float, Float) {
    let startOnVerticalEdge = startsOnVerticalEdge(orientation)
    let verticalEdgeBorder = Float(startOnVerticalEdge ? startInset : endInset)
    let horizontalEdgeBorder = Float(startOnVerticalEdge ? endInset : startInset)
    return (verticalEdgeBorder, horizontalEdgeBorder)
}

extension ContourCorner {
    fileprivate var isConcave: Bool { curvature < 0.0 }
    fileprivate var isRound: Bool { curvature == 1.0 }
    fileprivate var isBevel: Bool { curvature == 0.0 }
    fileprivate var isNotch: Bool { curvature.isInfinite && curvature < 0.0 }
    fileprivate var isSquare: Bool { curvature.isInfinite && curvature > 0.0 }

    // A shallow concave corner (scoop and anything between scoop and bevel) is drawn from its endpoint tangents
    // rather than from the superellipse exponent.
    fileprivate var isShallowConcave: Bool { curvature < 0.0 && curvature >= -1.0 }

    fileprivate var isEmpty: Bool {
        (outer - start).diagonalLength < degenerateLimit || (end - outer).diagonalLength < degenerateLimit
    }
}

private func inverseCorner(_ corner: ContourCorner) -> ContourCorner {
    ContourCorner(
        start: corner.start,
        outer: corner.center,
        end: corner.end,
        center: corner.outer,
        radii: corner.radii,
        curvature: -corner.curvature,
        orientation: corner.orientation
    )
}

private func makeCorner(_ input: WebCore.CornerInput) -> ContourCorner {
    let left = Float(input.x)
    let top = Float(input.y)
    let right = Float(input.x + input.width)
    let bottom = Float(input.y + input.height)
    func vertex(_ index: Int) -> BezierPoint {
        switch index % 4 {
        case 0: BezierPoint(x: left, y: top)
        case 1: BezierPoint(x: right, y: top)
        case 2: BezierPoint(x: right, y: bottom)
        default: BezierPoint(x: left, y: bottom)
        }
    }

    let outer: Int
    switch input.orientation {
    case .TopLeft: outer = 0
    case .TopRight: outer = 1
    case .BottomLeft: outer = 3
    default: outer = 2
    }
    return ContourCorner(
        start: vertex(outer + 3),
        outer: vertex(outer),
        end: vertex(outer + 1),
        center: vertex(outer + 2),
        radii: cornerRadii(vertex(outer + 2), vertex(outer)),
        curvature: input.curvature,
        orientation: input.orientation
    )
}

private struct ResolvedCorner {
    var adjusted: ContourCorner
    var miterStart: BezierPoint
    var miterEnd: BezierPoint
    var tangentVertex: BezierPoint?
    var collapsePoint: BezierPoint?
}

private func findMiterArmCrossing(
    _ startArmOuter: BezierPoint,
    _ startArmInner: BezierPoint,
    _ endArmOuter: BezierPoint,
    _ endArmInner: BezierPoint
) -> BezierPoint? {
    if let crossing = findSegmentLineIntersection(startArmOuter, startArmInner, endArmOuter, endArmInner) {
        return crossing
    }
    return findSegmentLineIntersection(endArmOuter, endArmInner, startArmOuter, startArmInner)
}

// The half corners and Bezier handles of the superellipse parameters one contour (or one hull) has already worked out. The
// corners of a contour mostly share their parameter, and each of these takes a few pow, exp and tanh calls, so the last
// result is kept. It is only a memo of a pure function, so what is returned is what a fresh calculation returns.
private struct SuperellipseCache {
    private var magnitude = Double.nan
    private var convexHalfCorner = 0.0
    private var handlesParameter = Double.nan
    private var handles = SuperellipseBezierHandles(handleA: 0, handleB: 0, halfCorner: 0)

    // Defined in https://drafts.csswg.org/css-borders-4/#corner-shape-interpolation
    mutating func halfCorner(_ superellipseParameter: Double) -> Double {
        if superellipseParameter.isInfinite {
            return superellipseParameter < 0.0 ? 0.0 : 1.0
        }

        let magnitude = superellipseParameter.magnitude
        if magnitude != self.magnitude {
            let exponent = pow(0.5, magnitude)
            convexHalfCorner = pow(0.5, exponent)
            self.magnitude = magnitude
        }

        return superellipseParameter < 0.0 ? 1.0 - convexHalfCorner : convexHalfCorner
    }

    mutating func bezierHandles(_ parameter: Double) -> SuperellipseBezierHandles {
        if parameter == handlesParameter {
            return handles
        }

        let fitCoefficients: InlineArray<7, Double> = [
            1.2430920942724248, 2.010479023614843, 0.32922901179443753,
            0.2823023142212073, 1.3473704261055421, 2.9149468637949814, 0.9106507102917086,
        ]

        let rise = (fitCoefficients[6] - fitCoefficients[0]) * 0.5
        let step = 1.0 + tanh(fitCoefficients[5] * (parameter - fitCoefficients[1]))
        let slope = fitCoefficients[0].addingProduct(rise, step)
        let base = 1.0 / (1.0 + exp(slope * fitCoefficients[1]))
        let logistic = 1.0 / (1.0 + exp(slope * (fitCoefficients[1] - parameter)))
        let handleA = (logistic - base) / (1.0 - base)
        let handleB = fitCoefficients[2] * exp(-fitCoefficients[3] * pow(parameter, fitCoefficients[4]))

        handles = SuperellipseBezierHandles(handleA: handleA, handleB: handleB, halfCorner: halfCorner(parameter))
        handlesParameter = parameter
        return handles
    }
}

// Moves the corner's curve endpoints to where the offset contour needs them, and works out where the
// contour leaves the corner for the target rect's edges.
private func resolveCorner(
    _ original: ContourCorner,
    _ startInset: Double,
    _ endInset: Double,
    _ cache: inout SuperellipseCache
) -> ResolvedCorner {
    func degenerateAt(_ point: BezierPoint) -> ResolvedCorner {
        ResolvedCorner(
            adjusted: ContourCorner(
                start: point,
                outer: point,
                end: point,
                center: point,
                radii: BezierPoint(x: 0, y: 0),
                curvature: original.curvature,
                orientation: original.orientation
            ),
            miterStart: point,
            miterEnd: point,
            tangentVertex: nil,
            collapsePoint: nil
        )
    }

    let vectorTowardStart = original.start - original.outer
    let vectorTowardEnd = original.end - original.outer
    // The curve's start point sits `endRadius` along one edge of the corner box and its end point `startRadius` along the other.
    let endRadius = Double(vectorTowardStart.diagonalLength)
    let startRadius = Double(vectorTowardEnd.diagonalLength)

    if original.isEmpty {
        let (directionX, directionY) = inwardDirection(original.orientation)
        let (verticalEdgeBorder, horizontalEdgeBorder) = edgeBorders(original.orientation, startInset, endInset)
        return degenerateAt(
            original.outer + BezierPoint(x: directionX * verticalEdgeBorder, y: directionY * horizontalEdgeBorder)
        )
    }

    let unitVectorTowardStart = vectorTowardStart.normalized
    let unitVectorTowardEnd = vectorTowardEnd.normalized
    let targetCornerOuter =
        original.outer + unitVectorTowardStart.scaled(Float(endInset)) + unitVectorTowardEnd.scaled(Float(startInset))

    // Where the endpoint offset directions sit between the corner's two edges: 0 runs along the edge the
    // endpoint lies on, 1 runs perpendicular to it, and 0.5 is the diagonal between the two.
    let squareRootOfTwo = 2.0.squareRoot()
    let halfCornerX = cache.halfCorner(original.curvature)
    let unclampedControlPointX = (-(1.0 / squareRootOfTwo))
        .addingProduct(
            1.0 / (squareRootOfTwo - 1.0),
            halfCornerX
        )
    let controlPointX =
        unclampedControlPointX < 0.0 ? 0.0 : (1.0 < unclampedControlPointX ? 1.0 : unclampedControlPointX)

    let insetDifference = endInset - startInset
    if original.curvature <= 0.0 && (insetDifference <= -startRadius || insetDifference >= endRadius) {
        return degenerateAt(targetCornerOuter)
    }

    var startControlPointX = controlPointX
    var endControlPointX = controlPointX
    if insetDifference != 0 {
        // Bevel corner as the common tangent to two circles centred on corner-start and corner-end with radii the signed insets
        // negative sign: outward, away from box, positive sign: inward, towards box center
        let rootSquared = (endRadius * endRadius)
            .addingProduct(startRadius, startRadius)
            .addingProduct(-insetDifference, insetDifference)
        let root = (0.0 < rootSquared ? rootSquared : 0.0).squareRoot()
        let bevelNormalVectorX = (startRadius * root).addingProduct(endRadius, insetDifference)
        let bevelNormalVectorY = (endRadius * root).addingProduct(-startRadius, insetDifference)
        let bevelDenominator = (endRadius * bevelNormalVectorX).addingProduct(startRadius, bevelNormalVectorY)
        let bevelControlPointX =
            bevelDenominator != 0.0 ? (startRadius * bevelNormalVectorY) / bevelDenominator : 0.5

        // The two endpoints get separate directions, placed symmetrically either side of controlPointX. How far
        // apart they land comes from the bevel tangent, which sits at the midpoint unless the two insets differ,
        // so equal insets give both endpoints the same direction.
        startControlPointX =
            original.curvature < 0.0
            ? bevelControlPointX * (2.0 * controlPointX)
            : (1.0).addingProduct(-(1.0 - bevelControlPointX), 2.0 * (1.0 - controlPointX))
        endControlPointX = (-startControlPointX).addingProduct(2.0, controlPointX)
    }

    // Per-axis normal vectors: the corner radii weight each component, so elliptical corners offset correctly.
    let unmappedStartNormal = BezierPoint(
        x: Float((1.0 - startControlPointX) * startRadius),
        y: Float(startControlPointX * endRadius)
    )
    .normalized
    let unmappedEndNormal = BezierPoint(
        x: Float(endControlPointX * startRadius),
        y: Float((1.0 - endControlPointX) * endRadius)
    )
    .normalized

    let startNormal =
        unitVectorTowardStart.scaled(unmappedStartNormal.x) + unitVectorTowardEnd.scaled(unmappedStartNormal.y)
    let endNormal = unitVectorTowardStart.scaled(unmappedEndNormal.x) + unitVectorTowardEnd.scaled(unmappedEndNormal.y)
    let startTangent = startNormal.perpendicular.scaled(-1)
    let endTangent = endNormal.perpendicular

    var adjustedStart = original.start + startNormal.scaled(Float(startInset))
    var adjustedEnd = original.end + endNormal.scaled(Float(endInset))

    var miterStart = adjustedStart
    var miterEnd = adjustedEnd

    if startInset < 0.0 {
        miterStart =
            findLineIntersection(adjustedStart, startTangent, targetCornerOuter, unitVectorTowardStart) ?? adjustedStart
        if original.curvature >= 0.0 {
            adjustedStart = miterStart
        }
    }
    if endInset < 0.0 {
        miterEnd =
            findLineIntersection(adjustedEnd, endTangent, targetCornerOuter, unitVectorTowardEnd) ?? adjustedEnd
        if original.curvature >= 0.0 {
            adjustedEnd = miterEnd
        }
    }

    let adjustedWidth = (adjustedStart - adjustedEnd).dot(unitVectorTowardStart)
    let adjustedOuter = adjustedStart - unitVectorTowardStart.scaled(adjustedWidth)
    let adjustedCenter = adjustedEnd.adding(scaledTerm: unitVectorTowardStart.scaled(adjustedWidth))

    let adjusted = ContourCorner(
        start: adjustedStart,
        outer: adjustedOuter,
        end: adjustedEnd,
        center: adjustedCenter,
        radii: cornerRadii(adjustedCenter, adjustedOuter),
        curvature: original.curvature,
        orientation: original.orientation
    )

    var resolved = ResolvedCorner(
        adjusted: adjusted,
        miterStart: miterStart,
        miterEnd: miterEnd,
        tangentVertex: nil,
        collapsePoint: nil
    )

    if adjusted.isShallowConcave {
        resolved.tangentVertex = findLineIntersection(adjustedStart, startTangent, adjustedEnd, endTangent)
    }

    if original.isConcave && startInset < 0.0 && endInset < 0.0
        && (-endInset >= startRadius || -startInset >= endRadius)
    {
        resolved.collapsePoint = findMiterArmCrossing(miterStart, adjustedStart, miterEnd, adjustedEnd)
    }

    return resolved
}

// The elements of a contour, written straight into the caller's storage. An element past the end of the storage is
// counted and not written, so the caller can size the storage from the count and run the contour again.
private struct ContourBuilder: ~Copyable, ~Escapable {
    private var output: MutableSpan<WebCore.ContourElement>
    private(set) var count = 0
    private var started = false

    @_lifetime(copy output)
    init(_ output: consuming MutableSpan<WebCore.ContourElement>) {
        self.output = output
    }

    private mutating func append(_ element: WebCore.ContourElement) {
        if count < output.count {
            output[count] = element
        }
        count += 1
    }

    mutating func moveTo(_ point: BezierPoint) {
        var element = WebCore.ContourElement()
        element.type = .MoveTo
        element.v0 = point.x
        element.v1 = point.y
        append(element)
    }

    mutating func addLineTo(_ point: BezierPoint) {
        var element = WebCore.ContourElement()
        element.type = .LineTo
        element.v0 = point.x
        element.v1 = point.y
        append(element)
    }

    mutating func addBezierCurveTo(_ control1: BezierPoint, _ control2: BezierPoint, _ end: BezierPoint) {
        var element = WebCore.ContourElement()
        element.type = .BezierTo
        element.v0 = control1.x
        element.v1 = control1.y
        element.v2 = control2.x
        element.v3 = control2.y
        element.v4 = end.x
        element.v5 = end.y
        append(element)
    }

    mutating func addEllipse(
        _ center: BezierPoint,
        _ radiusX: Float,
        _ radiusY: Float,
        _ startAngle: Float,
        _ endAngle: Float,
        _ counterclockwise: Bool
    ) {
        var element = WebCore.ContourElement()
        element.type = .Ellipse
        element.counterclockwise = counterclockwise
        element.v0 = center.x
        element.v1 = center.y
        element.v2 = radiusX
        element.v3 = radiusY
        element.v4 = startAngle
        element.v5 = endAngle
        append(element)
    }

    mutating func closeSubpath() {
        var element = WebCore.ContourElement()
        element.type = .Close
        append(element)
    }

    mutating func startAt(_ point: BezierPoint) {
        moveTo(point)
        started = true
    }

    mutating func lineOrMoveTo(_ point: BezierPoint) {
        if !started {
            startAt(point)
        } else {
            addLineTo(point)
        }
    }
}

private func extendPathForSharpCorner(_ builder: inout ContourBuilder, _ corner: ContourCorner) -> Bool {
    if corner.radii.x >= degenerateLimit && corner.radii.y >= degenerateLimit {
        return false
    }
    builder.addLineTo(corner.outer)
    builder.addLineTo(corner.end)
    return true
}

private func addEllipticalArc(_ builder: inout ContourBuilder, _ corner: ContourCorner) {
    if extendPathForSharpCorner(&builder, corner) {
        return
    }

    let radiusX = corner.radii.x
    let radiusY = corner.radii.y

    let startAngle = eccentricAngle(corner.start, corner.center, radiusX, radiusY)
    let endAngle = eccentricAngle(corner.end, corner.center, radiusX, radiusY)

    // 2.0f * std::numbers::pi_v<float>: pi rounded to nearest. Swift's Float.pi is rounded toward zero.
    let delta = (endAngle - startAngle).remainder(dividingBy: 2.0 * Float(Double.pi))
    let counterclockwise = !(delta >= 0.0)

    builder.addEllipse(corner.center, radiusX, radiusY, startAngle, startAngle + delta, counterclockwise)
}

private struct SuperellipseBezierHandles {
    var handleA: Double
    var handleB: Double
    var halfCorner: Double
}

private func mapPointToCorner(_ corner: ContourCorner, _ normalizedPoint: BezierPoint) -> BezierPoint {
    let curveCenter = corner.center
    let centerToEnd = corner.end - curveCenter
    let centerToStart = corner.start - curveCenter
    return curveCenter + centerToEnd.scaled(normalizedPoint.x) + centerToStart.scaled(normalizedPoint.y)
}

private func transpose(_ size: BezierPoint) -> BezierPoint { BezierPoint(x: size.y, y: size.x) }

// The one or two curves that make a corner, kept in the struct and not in an array so drawing a corner allocates nothing.
private struct CornerCurves {
    var first: BezierCurve
    var second: BezierCurve?

    init(_ first: BezierCurve, _ second: BezierCurve? = nil) {
        self.first = first
        self.second = second
    }

    var array: [BezierCurve] {
        if let second {
            return [first, second]
        }
        return [first]
    }
}

private func superellipseCornerBeziers(_ cornerInput: ContourCorner, _ cache: inout SuperellipseCache) -> CornerCurves {
    let corner = cornerInput.isConcave ? inverseCorner(cornerInput) : cornerInput
    let handles = cache.bezierHandles(corner.curvature)
    let firstControl = BezierPoint(x: Float(handles.handleA), y: 1.0)
    let secondControl = BezierPoint(
        x: Float(handles.halfCorner - handles.handleB),
        y: Float(handles.halfCorner + handles.handleB)
    )
    let midpointNormalized = BezierPoint(x: Float(handles.halfCorner), y: Float(handles.halfCorner))
    let midpoint = mapPointToCorner(corner, midpointNormalized)
    let firstHalf = BezierCurve(
        start: corner.start,
        control1: mapPointToCorner(corner, firstControl),
        control2: mapPointToCorner(corner, secondControl),
        end: midpoint
    )
    let secondHalf = BezierCurve(
        start: midpoint,
        control1: mapPointToCorner(corner, transpose(secondControl)),
        control2: mapPointToCorner(corner, transpose(firstControl)),
        end: corner.end
    )
    return CornerCurves(firstHalf, secondHalf)
}

private func shallowConcaveCornerBezier(_ corner: ContourCorner, _ tangentVertex: BezierPoint) -> BezierCurve {
    let circleHandle: Float = 0.5522847498307933 // 4 / 3 * (sqrt(2) - 1): cubic approximation of a quarter circle
    var mappingFrame = corner
    mappingFrame.center = tangentVertex
    return BezierCurve(
        start: corner.start,
        control1: mapPointToCorner(mappingFrame, BezierPoint(x: 0.0, y: 1.0 - circleHandle)),
        control2: mapPointToCorner(mappingFrame, BezierPoint(x: 1.0 - circleHandle, y: 0.0)),
        end: corner.end
    )
}

private func straightBezierSegment(_ start: BezierPoint, _ end: BezierPoint) -> BezierCurve {
    let delta = end - start
    return BezierCurve(
        start: start,
        control1: start + delta.scaled(1.0 / 3.0),
        control2: start + delta.scaled(2.0 / 3.0),
        end: end
    )
}

private func cornerCurveBeziers(_ corner: ResolvedCorner, _ cache: inout SuperellipseCache) -> CornerCurves {
    if corner.adjusted.isNotch || corner.adjusted.isSquare {
        let turningPoint = corner.adjusted.isNotch ? corner.adjusted.center : corner.adjusted.outer
        return CornerCurves(
            straightBezierSegment(corner.adjusted.start, turningPoint),
            straightBezierSegment(turningPoint, corner.adjusted.end)
        )
    }

    if corner.adjusted.isShallowConcave, let tangentVertex = corner.tangentVertex {
        return CornerCurves(shallowConcaveCornerBezier(corner.adjusted, tangentVertex))
    }

    return superellipseCornerBeziers(corner.adjusted, &cache)
}

private func addCurvedCorner(
    _ builder: inout ContourBuilder,
    _ corner: ResolvedCorner,
    _ cache: inout SuperellipseCache
) {
    let adjusted = corner.adjusted

    if adjusted.isNotch {
        builder.addLineTo(adjusted.center)
        builder.addLineTo(adjusted.end)
        return
    }

    if adjusted.isShallowConcave, let tangentVertex = corner.tangentVertex {
        let curve = shallowConcaveCornerBezier(adjusted, tangentVertex)
        builder.addBezierCurveTo(curve.control1, curve.control2, curve.end)
        return
    }

    if adjusted.isConcave {
        var inverted = corner
        inverted.adjusted = inverseCorner(adjusted)
        addCurvedCorner(&builder, inverted, &cache)
        return
    }

    if adjusted.isSquare {
        builder.addLineTo(adjusted.outer)
        builder.addLineTo(adjusted.end)
        return
    }
    if adjusted.isBevel {
        builder.addLineTo(adjusted.end)
        return
    }
    if adjusted.isRound {
        addEllipticalArc(&builder, adjusted)
        return
    }

    // General superellipse: squircle (s=2) and superellipse(n)
    if extendPathForSharpCorner(&builder, adjusted) {
        return
    }

    let curves = cornerCurveBeziers(corner, &cache)
    builder.addBezierCurveTo(curves.first.control1, curves.first.control2, curves.first.end)
    if let second = curves.second {
        builder.addBezierCurveTo(second.control1, second.control2, second.end)
    }
}

private func sharpInnerCornerPoint(_ innerRect: BezierBox, _ orientation: WebCore.BoxCorner) -> BezierPoint {
    switch orientation {
    case .TopRight: BezierPoint(x: innerRect.maxX, y: innerRect.y)
    case .BottomRight: BezierPoint(x: innerRect.maxX, y: innerRect.maxY)
    case .BottomLeft: BezierPoint(x: innerRect.x, y: innerRect.maxY)
    default: BezierPoint(x: innerRect.x, y: innerRect.y)
    }
}

private func curvesTrimmedToRect(_ curves: [BezierCurve], _ innerRect: BezierBox) -> [BezierCurve] {
    var clippedCurves: [BezierCurve] = []
    for bezier in curves {
        clippedCurves.append(contentsOf: trimBezier(bezier, to: innerRect))
    }
    return clippedCurves
}

private struct PreparedCorner {
    var resolved: ResolvedCorner
    var insetToTargetRect = false
    var isElided = false
    // The whole corner curve, describing the area this corner removes from the target rect.
    var fullCurves: [BezierCurve] = []
    // The part of that curve the contour draws: trimmed to the target rect, then to the neighboring corners.
    var curves: [BezierCurve] = []
}

// A corner's curve, together with the two edges that meet at its vertex, encloses the area that the corner
// removes from the target rect, so a point lies inside that area when the segment joining it to the vertex
// crosses the curve an even number of times.
private func cornerRemovesPoint(_ corner: PreparedCorner, _ point: BezierPoint) -> Bool {
    let adjusted = corner.resolved.adjusted

    if adjusted.isSquare {
        return false
    }

    var cornerBox = BezierBox(at: adjusted.outer)
    cornerBox.extend(adjusted.center)
    if !cornerBox.containsPoint(point) {
        return false
    }

    var crossings = 0
    for curve in corner.fullCurves {
        crossings += intersectBezierAndLine(curve, point, adjusted.outer).count
    }
    return crossings % 2 == 0
}

private func contourEnclosesArea(_ corners: InlineArray<4, PreparedCorner>, _ targetRect: BezierBox) -> Bool {
    var anyCornerIsConcave = false
    for index in corners.indices {
        if !corners[index].insetToTargetRect {
            return true
        }
        anyCornerIsConcave = anyCornerIsConcave || corners[index].resolved.adjusted.isConcave
    }

    if !anyCornerIsConcave {
        return true
    }

    func isRemovedByAnyCorner(_ point: BezierPoint, _ pointLiesOn: Int?) -> Bool {
        for index in 0..<corners.count where index != pointLiesOn {
            if cornerRemovesPoint(corners[index], point) {
                return true
            }
        }
        return false
    }

    for index in 0..<corners.count {
        let corner = corners[index]
        if corner.isElided {
            continue
        }

        if corner.curves.isEmpty {
            if !isRemovedByAnyCorner(sharpInnerCornerPoint(targetRect, corner.resolved.adjusted.orientation), nil) {
                return true
            }
            continue
        }

        for curve in corner.curves where !isRemovedByAnyCorner(pointOnBezier(curve, 0.5), index) {
            return true
        }
    }

    return false
}

private func addInsetCornerCurves(
    _ builder: inout ContourBuilder,
    _ curves: [BezierCurve],
    _ sharpCornerPoint: BezierPoint
) {
    if curves.isEmpty {
        builder.lineOrMoveTo(sharpCornerPoint)
        return
    }

    for curve in curves {
        builder.lineOrMoveTo(curve.start)
        builder.addBezierCurveTo(curve.control1, curve.control2, curve.end)
    }
}

// https://drafts.csswg.org/css-borders-4/#contour-path
//
// Draws the contour into `builder`, and returns whether it encloses nothing.
private func computeBorderContour(
    _ topLeft: WebCore.CornerInput,
    _ topRight: WebCore.CornerInput,
    _ bottomLeft: WebCore.CornerInput,
    _ bottomRight: WebCore.CornerInput,
    _ targetRect: BezierBox?,
    _ startsOnTopEdge: Bool,
    _ builder: inout ContourBuilder
) -> Bool {
    // offset-path's <coord-box> wants the contour to begin on the top edge instead of at the first corner.
    if startsOnTopEdge {
        builder.startAt(makeCorner(topLeft).end)
    }

    var cache = SuperellipseCache()

    // `cache` is passed and not captured: a var a closure captures is checked for exclusive access at run time, on every use.
    func resolve(_ input: WebCore.CornerInput, _ cache: inout SuperellipseCache) -> ResolvedCorner {
        resolveCorner(makeCorner(input), input.startInset, input.endInset, &cache)
    }

    // The corners in contour order, in the struct and not in an array so drawing a contour allocates nothing.
    guard let targetRect else {
        // With no target rect no corner is trimmed, so the corners are drawn as they resolve.
        var resolved = InlineArray<4, ResolvedCorner>(repeating: resolve(topRight, &cache))
        resolved[1] = resolve(bottomRight, &cache)
        resolved[2] = resolve(bottomLeft, &cache)
        resolved[3] = resolve(topLeft, &cache)
        for index in resolved.indices {
            addUntrimmedCorner(&builder, resolved[index], &cache)
        }
        builder.closeSubpath()
        return false
    }

    func prepare(_ input: WebCore.CornerInput, _ cache: inout SuperellipseCache) -> PreparedCorner {
        let resolved = resolve(input, &cache)
        let insetToTargetRect = input.startInset >= 0.0 && input.endInset >= 0.0 && !resolved.adjusted.isEmpty

        var prepared = PreparedCorner(resolved: resolved, insetToTargetRect: insetToTargetRect)
        if insetToTargetRect {
            let fullCurves = cornerCurveBeziers(resolved, &cache).array
            prepared.fullCurves = fullCurves
            prepared.curves = curvesTrimmedToRect(fullCurves, targetRect)
        }
        return prepared
    }

    var corners = InlineArray<4, PreparedCorner>(repeating: prepare(topRight, &cache))
    corners[1] = prepare(bottomRight, &cache)
    corners[2] = prepare(bottomLeft, &cache)
    corners[3] = prepare(topLeft, &cache)

    // Concave corners can intersect; trim them at the cusp. A corner's inset curve can also intersect with non-adjacent edges.
    // Trim non-adjacent pairs come first
    for gap in stride(from: corners.count / 2, to: 0, by: -1) {
        for index in 0..<corners.count {
            let secondIndex = (index + gap) % corners.count

            if !corners[index].insetToTargetRect || !corners[secondIndex].insetToTargetRect
                || corners[index].isElided || corners[secondIndex].isElided
            {
                continue
            }

            guard let intersection = findMonotonicCrossing(corners[index].curves, corners[secondIndex].curves) else {
                continue
            }

            // Corners sharing an edge are visited once, in contour order, so their ordering
            // is already the right way round. A non-adjacent pair gets visited both ways, and only
            // one of those describes the tail of the first running into the head of the second.
            if gap > 1 && !intersection.isTailToHead {
                continue
            }

            corners[index].curves = curvesUpToCrossing(
                corners[index].curves,
                intersection.indexOnFirst,
                intersection.parameterOnFirst
            )
            corners[secondIndex].curves = curvesFromCrossing(
                corners[secondIndex].curves,
                intersection.indexOnSecond,
                intersection.parameterOnSecond
            )

            for between in 1..<gap {
                corners[(index + between) % corners.count].isElided = true
            }
        }
    }

    if !contourEnclosesArea(corners, targetRect) {
        return true
    }

    for index in corners.indices {
        if corners[index].isElided {
            continue
        }

        let corner = corners[index].resolved

        if corners[index].insetToTargetRect {
            addInsetCornerCurves(
                &builder,
                corners[index].curves,
                sharpInnerCornerPoint(targetRect, corner.adjusted.orientation)
            )
            continue
        }

        addUntrimmedCorner(&builder, corner, &cache)
    }
    builder.closeSubpath()
    return false
}

// Draws a corner as it resolved, from the edge before it to the edge after it.
private func addUntrimmedCorner(
    _ builder: inout ContourBuilder,
    _ corner: ResolvedCorner,
    _ cache: inout SuperellipseCache
) {
    let adjusted = corner.adjusted

    builder.lineOrMoveTo(corner.miterStart)
    if let collapsePoint = corner.collapsePoint {
        builder.addLineTo(collapsePoint)
        builder.addLineTo(corner.miterEnd)
        return
    }

    if (adjusted.start - corner.miterStart).diagonalLength >= degenerateLimit {
        builder.addLineTo(adjusted.start)
    }

    addCurvedCorner(&builder, corner, &cache)
    builder.addLineTo(corner.miterEnd)
}

private func normalizedInnerCornerHull(_ curvature: Double, _ cache: inout SuperellipseCache) -> [BezierPoint] {
    if curvature >= 0.0 {
        return [BezierPoint(x: 1, y: 1), BezierPoint(x: 1, y: 0), BezierPoint(x: 0, y: 1)]
    }

    let tangentIntercept = Float(2.0 * cache.halfCorner(curvature))
    return [
        BezierPoint(x: 1, y: 1),
        BezierPoint(x: 1, y: 0),
        BezierPoint(x: tangentIntercept, y: 0),
        BezierPoint(x: 0, y: tangentIntercept),
        BezierPoint(x: 0, y: 1),
    ]
}

private func cornerHullPolygon(_ input: WebCore.CornerInput, _ cache: inout SuperellipseCache) -> [BezierPoint] {
    let corner = makeCorner(input)
    return normalizedInnerCornerHull(input.curvature, &cache).map { mapPointToCorner(corner, $0) }
}

private func offsetExtentAlongAxis(_ hull: [BezierPoint], _ axis: BezierPoint) -> (Double, Double) {
    let origin = hull[0]
    var low = 0.0
    var high = 0.0
    for point in hull {
        let projection = Double(((point.y - origin.y) * axis.y).addingProduct(point.x - origin.x, axis.x))
        low = projection < low ? projection : low
        high = high < projection ? projection : high
    }
    return (low, high)
}

private func largestScaleWithoutIntersection(_ first: [BezierPoint], _ second: [BezierPoint]) -> Double {
    func appendAxes(of hull: [BezierPoint], to axes: inout [BezierPoint]) {
        for index in 0..<hull.count {
            let edgeStart = hull[index]
            let edgeEnd = hull[(index + 1) % hull.count]
            let axis = BezierPoint(x: -(edgeEnd.y - edgeStart.y), y: edgeEnd.x - edgeStart.x)
            // A notch collapses two vertices onto the centre, leaving an edge with no normal.
            if !axis.isZero {
                axes.append(axis)
            }
        }
    }

    var axes: [BezierPoint] = []
    appendAxes(of: first, to: &axes)
    appendAxes(of: second, to: &axes)

    func projectPoint(_ point: BezierPoint, _ axis: BezierPoint) -> Float {
        (point.y * axis.y).addingProduct(point.x, axis.x)
    }

    var largest = 0.0
    for axis in axes {
        let (firstLow, firstHigh) = offsetExtentAlongAxis(first, axis)
        let (secondLow, secondHigh) = offsetExtentAlongAxis(second, axis)
        let originGap = Double(projectPoint(first[0], axis) - projectPoint(second[0], axis))

        func consider(_ gap: Double, _ closing: Double) -> Bool {
            if closing <= 0.0 {
                return gap >= 0.0
            }
            if gap >= 0.0 {
                let scale = gap / closing
                largest = stdMax(largest, scale)
            }
            return false
        }

        if consider(originGap, secondHigh - firstLow) || consider(-originGap, firstHigh - secondLow) {
            return 1.0
        }
    }

    return stdMin(largest, 1.0)
}

// The scale that keeps two opposite corners from intersecting.
private func oppositePairScale(
    _ first: WebCore.CornerInput,
    _ second: WebCore.CornerInput,
    _ cache: inout SuperellipseCache
) -> Double {
    if first.curvature >= 0.0 && second.curvature >= 0.0 {
        return 1.0
    }

    if first.width == 0 || first.height == 0 || second.width == 0 || second.height == 0 {
        return 1.0
    }

    return largestScaleWithoutIntersection(cornerHullPolygon(first, &cache), cornerHullPolygon(second, &cache))
}

/// Writes the elements of the contour to `elements` as far as it has room, and returns how many there are and whether
/// the contour encloses nothing.
///
/// Safety contract of `elements`, which the `// Safety:` comment below relies on. Owner: the C++ caller, whose stack
/// std::array of 64 ContourElements or, past that, whose overflow Vector it views. Nothing else reads or writes it: the
/// call is synchronous, makes no call back into C++, and the caller touches the storage only after it returns. No
/// overlap: it is the one span the call takes. Valid elements: the
/// caller's elements are constructed ones, so each holds a valid type and flag; this call only overwrites whole elements
/// and never reads one, and what it writes is a valid element, so no invalid bit pattern is made or read.
///
/// FIXME: Take the span as a MutableSpan when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func borderContourElements(
    _ topLeft: WebCore.CornerInput,
    _ topRight: WebCore.CornerInput,
    _ bottomLeft: WebCore.CornerInput,
    _ bottomRight: WebCore.CornerInput,
    _ hasTargetRect: Bool,
    _ targetRect: WebCore.FloatRect,
    _ startsOnTopEdge: Bool,
    _ elements: WebCore.ContourElementOutputSpan
) -> WebCore.ContourElements {
    // Safety: the caller owns `elements` for the call and nothing else reads or writes it meanwhile.
    let output = unsafe MutableSpan<WebCore.ContourElement>(_unsafeCxxSpan: elements)
    var builder = ContourBuilder(output)
    let isEmpty = computeBorderContour(
        topLeft,
        topRight,
        bottomLeft,
        bottomRight,
        hasTargetRect ? BezierBox(targetRect) : nil,
        startsOnTopEdge,
        &builder
    )

    var result = WebCore.ContourElements()
    result.isEmpty = isEmpty
    result.count = builder.count
    return result
}

extension WebCore {
    /// How much the corners' radii shrink so that opposite corners no longer intersect.
    ///
    /// https://drafts.csswg.org/css-borders-4/#corner-shape-constrain-radii
    @cxx
    @implementation
    public static func oppositeCornerScaleFactorOfCorners(
        _ topLeft: WebCore.CornerInput,
        _ topRight: WebCore.CornerInput,
        _ bottomLeft: WebCore.CornerInput,
        _ bottomRight: WebCore.CornerInput
    ) -> Double {
        var cache = SuperellipseCache()
        var scale = 1.0
        scale = stdMin(scale, oppositePairScale(topLeft, bottomRight, &cache))
        scale = stdMin(scale, oppositePairScale(topRight, bottomLeft, &cache))
        return scale
    }
}

#endif
