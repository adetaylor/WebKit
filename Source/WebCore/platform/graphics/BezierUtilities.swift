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
import WebCore_Private.Core.BezierUtilities
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect

// Parameters within this of an interval boundary are snapped to it.
private let parameterEpsilon = 1e-7
private let nearZeroEpsilon = 1e-12

// Boxes below this are treated as a point when locating a crossing, and the subdivision depth is capped in case a pair of
// curves overlaps rather than crossing cleanly.
private let crossingTolerance: Float = 1.0 / 256
private let maximumCrossingDepth = 40

// The C++ std::clamp (libc++), which keeps `value` when a comparison with NaN is false. stdMin and stdMax are in
// ScrollPhysicsGeometry.swift.
@inline(always)
func stdClamp<T: FloatingPoint>(_ value: T, _ low: T, _ high: T) -> T {
    value < low ? low : (high < value ? high : value)
}

struct BezierPoint {
    var x: Float
    var y: Float

    init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }

    init(_ point: WebCore.FloatPoint) {
        x = point.x()
        y = point.y()
    }

    var cxxPoint: WebCore.FloatPoint { WebCore.FloatPoint(x, y) }
}

struct BezierCurve {
    var start: BezierPoint
    var control1: BezierPoint
    var control2: BezierPoint
    var end: BezierPoint

    init(start: BezierPoint, control1: BezierPoint, control2: BezierPoint, end: BezierPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
    }

    init(_ segment: WebCore.BezierSegment) {
        start = BezierPoint(segment.start)
        control1 = BezierPoint(segment.controlPoint1)
        control2 = BezierPoint(segment.controlPoint2)
        end = BezierPoint(segment.end)
    }

    var segment: WebCore.BezierSegment {
        WebCore.BezierSegment(
            start: start.cxxPoint,
            controlPoint1: control1.cxxPoint,
            controlPoint2: control2.cxxPoint,
            end: end.cxxPoint
        )
    }
}

struct BezierBox {
    var x: Float
    var y: Float
    var width: Float
    var height: Float

    init(x: Float, y: Float, width: Float, height: Float) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: WebCore.FloatRect) {
        self.init(x: rect.x(), y: rect.y(), width: rect.width(), height: rect.height())
    }

    init(at point: BezierPoint) {
        self.init(x: point.x, y: point.y, width: 0, height: 0)
    }

    var maxX: Float { x + width }
    var maxY: Float { y + height }

    mutating func extend(_ point: BezierPoint) {
        let minX = stdMin(x, point.x)
        let minY = stdMin(y, point.y)
        let newMaxX = stdMax(maxX, point.x)
        let newMaxY = stdMax(maxY, point.y)
        x = minX
        y = minY
        width = newMaxX - minX
        height = newMaxY - minY
    }

    mutating func inflate(_ delta: Float) {
        x = x - delta
        width = width + delta + delta
        y = y - delta
        height = height + delta + delta
    }

    func contains(_ other: BezierBox) -> Bool {
        x <= other.x && maxX >= other.maxX && y <= other.y && maxY >= other.maxY
    }

    // Inclusive overlap test, zero-area boxes (e.g. an axis-aligned line) and touching edges count as overlapping.
    func touchesOrOverlaps(_ other: BezierBox) -> Bool {
        maxX >= other.x && x <= other.maxX && maxY >= other.y && y <= other.maxY
    }
}

@inline(always)
private func signedDistanceToLine(_ point: BezierPoint, _ lineStart: BezierPoint, _ lineEnd: BezierPoint) -> Float {
    let toPointX = point.x - lineStart.x
    let toPointY = point.y - lineStart.y
    let perpendicularX = -(lineEnd.y - lineStart.y)
    let perpendicularY = lineEnd.x - lineStart.x
    return (toPointY * perpendicularY).addingProduct(toPointX, perpendicularX)
}

@inline(always)
private func linearInterpolation(_ from: BezierPoint, _ to: BezierPoint, _ t: Float) -> BezierPoint {
    BezierPoint(x: from.x.addingProduct(to.x - from.x, t), y: from.y.addingProduct(to.y - from.y, t))
}

// De Casteljau's algorithm
func splitBezier(_ curve: BezierCurve, _ parameter: Float) -> (before: BezierCurve, after: BezierCurve) {
    let startToControl1 = linearInterpolation(curve.start, curve.control1, parameter)
    let control1ToControl2 = linearInterpolation(curve.control1, curve.control2, parameter)
    let control2ToEnd = linearInterpolation(curve.control2, curve.end, parameter)
    let leftControl2 = linearInterpolation(startToControl1, control1ToControl2, parameter)
    let rightControl1 = linearInterpolation(control1ToControl2, control2ToEnd, parameter)
    let splitPoint = linearInterpolation(leftControl2, rightControl1, parameter)

    return (
        BezierCurve(start: curve.start, control1: startToControl1, control2: leftControl2, end: splitPoint),
        BezierCurve(start: splitPoint, control1: rightControl1, control2: control2ToEnd, end: curve.end)
    )
}

// `parameter` is the Bézier curve parameter t in [0, 1] (the variable of the Bernstein basis below, and of
// solveCubicForParametersInUnitInterval): t = 0 is curve.start, t = 1 is curve.end.
func pointOnBezier(_ curve: BezierCurve, _ parameter: Double) -> BezierPoint {
    let oneMinusParameter = 1.0 - parameter
    let weightStart = oneMinusParameter * oneMinusParameter * oneMinusParameter
    let weightControl1 = 3.0 * oneMinusParameter * oneMinusParameter * parameter
    let weightControl2 = 3.0 * oneMinusParameter * parameter * parameter
    let weightEnd = parameter * parameter * parameter
    let x = (Double(curve.control1.x) * weightControl1)
        .addingProduct(Double(curve.start.x), weightStart)
        .addingProduct(Double(curve.control2.x), weightControl2)
        .addingProduct(Double(curve.end.x), weightEnd)
    let y = (Double(curve.control1.y) * weightControl1)
        .addingProduct(Double(curve.start.y), weightStart)
        .addingProduct(Double(curve.control2.y), weightControl2)
        .addingProduct(Double(curve.end.y), weightEnd)
    return BezierPoint(x: Float(x), y: Float(y))
}

private struct Roots {
    private(set) var count = 0
    private var first = 0.0
    private var second = 0.0
    private var third = 0.0

    subscript(index: Int) -> Double {
        switch index {
        case 0: first
        case 1: second
        default: third
        }
    }

    mutating func addRoot(_ root: Double) {
        if root < -parameterEpsilon || root > 1.0 + parameterEpsilon {
            return
        }
        let clamped = stdClamp(root, 0.0, 1.0)
        switch count {
        case 0: first = clamped
        case 1: second = clamped
        case 2: third = clamped
        default: preconditionFailure("a cubic has at most three roots")
        }
        count += 1
    }
}

// Solves cubic equation where roots are the parameters t at which a cubic Bézier curve crosses a line
private func solveCubicForParametersInUnitInterval(
    _ cubicCoefficient: Double,
    _ quadraticCoefficient: Double,
    _ linearCoefficient: Double,
    _ constantCoefficient: Double
) -> Roots {
    var roots = Roots()

    // Nearly-zero cubic term, solve for quadratic
    if cubicCoefficient.magnitude < nearZeroEpsilon {
        if quadraticCoefficient.magnitude < nearZeroEpsilon {
            // Linear linearCoefficient·t + constantCoefficient = 0.
            if linearCoefficient.magnitude >= nearZeroEpsilon {
                roots.addRoot(-constantCoefficient / linearCoefficient)
            }
            return roots
        }
        let discriminant = (-(4 * quadraticCoefficient * constantCoefficient))
            .addingProduct(linearCoefficient, linearCoefficient)
        if discriminant < 0 {
            return roots
        }
        let sqrtDiscriminant = discriminant.squareRoot()
        roots.addRoot((-linearCoefficient + sqrtDiscriminant) / (2 * quadraticCoefficient))
        roots.addRoot((-linearCoefficient - sqrtDiscriminant) / (2 * quadraticCoefficient))
        return roots
    }

    // Make the cubic monic, depress it to y^3 + depressedLinear·y + depressedConstant = 0, and solve via Cardano / Viète.
    let monicQuadratic = quadraticCoefficient / cubicCoefficient
    let monicLinear = linearCoefficient / cubicCoefficient
    let monicConstant = constantCoefficient / cubicCoefficient

    let shift = monicQuadratic / 3.0
    let depressedLinear = monicLinear - monicQuadratic * monicQuadratic / 3.0
    let depressedConstant =
        2.0 * monicQuadratic * monicQuadratic * monicQuadratic / 27.0 - monicQuadratic * monicLinear / 3.0
        + monicConstant

    let discriminant = depressedConstant * depressedConstant / 4.0 + depressedLinear * depressedLinear * depressedLinear / 27.0

    if discriminant > 0 {
        // One real root (Cardano).
        let sqrtDiscriminant = discriminant.squareRoot()
        let firstCubeRoot = cbrt(-depressedConstant / 2.0 + sqrtDiscriminant)
        let secondCubeRoot = cbrt(-depressedConstant / 2.0 - sqrtDiscriminant)
        roots.addRoot(firstCubeRoot + secondCubeRoot - shift)
        return roots
    }

    if discriminant.magnitude <= nearZeroEpsilon {
        // Repeated roots.
        let cubeRoot = cbrt(-depressedConstant / 2.0)
        roots.addRoot((-shift).addingProduct(2.0, cubeRoot))
        roots.addRoot(-cubeRoot - shift)
        return roots
    }

    // Three distinct real roots — trigonometric (Viète) form.
    let magnitude = 2.0 * (-depressedLinear / 3.0).squareRoot()
    let cosineArgument = stdClamp(3.0 * depressedConstant / (depressedLinear * magnitude), -1.0, 1.0)
    let angle = acos(cosineArgument)
    let twoPi = 2.0 * Double.pi
    for rootIndex in 0..<3 {
        let rootAngle = angle.addingProduct(-twoPi, Double(rootIndex))
        roots.addRoot((-shift).addingProduct(magnitude, cos(rootAngle / 3.0)))
    }
    return roots
}

struct Crossings {
    private(set) var count = 0
    private var first: Float = 0
    private var second: Float = 0
    private var third: Float = 0

    subscript(index: Int) -> Float {
        switch index {
        case 0: first
        case 1: second
        default: third
        }
    }

    mutating func append(_ parameter: Float) {
        switch count {
        case 0: first = parameter
        case 1: second = parameter
        case 2: third = parameter
        default: preconditionFailure("a cubic has at most three crossings")
        }
        count += 1
    }

    mutating func sort() {
        if count >= 2, second < first {
            (first, second) = (second, first)
        }
        if count >= 3, third < second {
            (second, third) = (third, second)
            if second < first {
                (first, second) = (second, first)
            }
        }
    }
}

func intersectBezierAndLine(_ curve: BezierCurve, _ lineStart: BezierPoint, _ lineEnd: BezierPoint) -> Crossings {
    let directionX = Double(lineEnd.x - lineStart.x)
    let directionY = Double(lineEnd.y - lineStart.y)

    // Control points' signed distances = Bernstein coefficients of the distance-from-line cubic in t (scale doesn't affect roots).
    let distanceStart = Double(signedDistanceToLine(curve.start, lineStart, lineEnd))
    let distanceControl1 = Double(signedDistanceToLine(curve.control1, lineStart, lineEnd))
    let distanceControl2 = Double(signedDistanceToLine(curve.control2, lineStart, lineEnd))
    let distanceEnd = Double(signedDistanceToLine(curve.end, lineStart, lineEnd))

    // Convert the Bernstein cubic to power form
    let cubicCoefficient =
        (-distanceStart).addingProduct(3, distanceControl1).addingProduct(-3, distanceControl2)
        + distanceEnd
    let quadraticCoefficient = (-(6 * distanceControl1)).addingProduct(3, distanceStart)
        .addingProduct(3, distanceControl2)
    let linearCoefficient = (3 * distanceControl1).addingProduct(-3, distanceStart)
    let constantCoefficient = distanceStart

    let parameters = solveCubicForParametersInUnitInterval(
        cubicCoefficient,
        quadraticCoefficient,
        linearCoefficient,
        constantCoefficient
    )

    let lineLengthSquared = (directionY * directionY).addingProduct(directionX, directionX)

    var crossings = Crossings()
    for index in 0..<parameters.count {
        let parameter = parameters[index]
        let point = pointOnBezier(curve, parameter)

        // Parameter of the crossing along the (finite) line segment.
        let positionOnLine =
            lineLengthSquared > 0
            ? ((Double(point.y - lineStart.y) * directionY).addingProduct(Double(point.x - lineStart.x), directionX))
                / lineLengthSquared
            : 0.0

        // Keep only crossings that fall within the segment as well as the curve.
        if positionOnLine < -parameterEpsilon || positionOnLine > 1.0 + parameterEpsilon {
            continue
        }

        crossings.append(Float(parameter))
    }

    crossings.sort()
    return crossings
}

private func appendTrimmedBezier(
    _ curve: BezierCurve,
    _ lineStart: BezierPoint,
    _ lineEnd: BezierPoint,
    _ keepLeftOfLine: Bool,
    to kept: inout [BezierCurve]
) {
    let crossings = intersectBezierAndLine(curve, lineStart, lineEnd)

    // Between successive crossings the pieces alternate sides of the line, so keep those whose midpoint is on the requested side.
    var remaining = curve
    var consumedParameter: Float = 0.0
    for index in 0..<crossings.count {
        let crossing = crossings[index]
        // Re-map the crossing parameter into the shrinking `remaining` curve's own [0, 1] range.
        var localParameter = (crossing - consumedParameter) / (1.0 - consumedParameter)
        localParameter = stdClamp(localParameter, 0.0, 1.0)
        let (piece, rest) = splitBezier(remaining, localParameter)

        let pieceOnLeft = signedDistanceToLine(pointOnBezier(piece, 0.5), lineStart, lineEnd) > 0
        if pieceOnLeft == keepLeftOfLine {
            kept.append(piece)
        }

        remaining = rest
        consumedParameter = crossing
    }
    let tailOnLeft = signedDistanceToLine(pointOnBezier(remaining, 0.5), lineStart, lineEnd) > 0
    if tailOnLeft == keepLeftOfLine {
        kept.append(remaining)
    }
}

func trimBezier(_ curve: BezierCurve, to rect: BezierBox) -> [BezierCurve] {
    var controlBounds = BezierBox(at: curve.start)
    controlBounds.extend(curve.control1)
    controlBounds.extend(curve.control2)
    controlBounds.extend(curve.end)

    // Inside -> no trim; disjoint -> empty. Inclusive test keeps zero-area (axis-aligned line) bounds.
    if rect.contains(controlBounds) {
        return [curve]
    }
    if !controlBounds.touchesOrOverlaps(rect) {
        return []
    }

    let center = BezierPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
    let minXMinY = BezierPoint(x: rect.x, y: rect.y)
    let maxXMinY = BezierPoint(x: rect.x + rect.width, y: rect.y)
    let maxXMaxY = BezierPoint(x: rect.x + rect.width, y: rect.y + rect.height)
    let minXMaxY = BezierPoint(x: rect.x, y: rect.y + rect.height)
    let edges = [(minXMinY, maxXMinY), (maxXMinY, maxXMaxY), (maxXMaxY, minXMaxY), (minXMaxY, minXMinY)]

    var curves = [curve]
    for edge in edges {
        let keepCenterSide = signedDistanceToLine(center, edge.0, edge.1) > 0
        var clipped: [BezierCurve] = []
        for piece in curves {
            appendTrimmedBezier(piece, edge.0, edge.1, keepCenterSide, to: &clipped)
        }
        curves = clipped
    }
    return curves
}

private func monotonicBounds(_ curve: BezierCurve) -> BezierBox {
    var bounds = BezierBox(at: curve.start)
    bounds.extend(curve.end)
    return bounds
}

private func boxesCanReach(_ first: BezierBox, _ second: BezierBox) -> Bool {
    var inflated = first
    inflated.inflate(crossingTolerance)
    return inflated.touchesOrOverlaps(second)
}

private struct FoundIntersection {
    var indexOnFirst: Int
    var parameterOnFirst: Float
    var indexOnSecond: Int
    var parameterOnSecond: Float
}

private func recordCandidate(
    _ firstIndex: Int,
    _ parameterOnFirst: Float,
    _ secondIndex: Int,
    _ parameterOnSecond: Float,
    _ found: inout FoundIntersection?
) {
    if let current = found {
        let isLater =
            firstIndex > current.indexOnFirst
            || (firstIndex == current.indexOnFirst && parameterOnFirst > current.parameterOnFirst)
        if !isLater {
            return
        }
    }
    found = FoundIntersection(
        indexOnFirst: firstIndex,
        parameterOnFirst: parameterOnFirst,
        indexOnSecond: secondIndex,
        parameterOnSecond: parameterOnSecond
    )
}

private func appendCurveCrossings(
    _ first: BezierCurve,
    _ firstStart: Float,
    _ firstEnd: Float,
    _ second: BezierCurve,
    _ secondStart: Float,
    _ secondEnd: Float,
    _ depth: Int,
    _ firstIndex: Int,
    _ secondIndex: Int,
    _ found: inout FoundIntersection?
) {
    let firstBounds = monotonicBounds(first)
    let secondBounds = monotonicBounds(second)
    if !firstBounds.touchesOrOverlaps(secondBounds) {
        return
    }

    let firstExtent = stdMax(firstBounds.width, firstBounds.height)
    let secondExtent = stdMax(secondBounds.width, secondBounds.height)

    let firstMiddle = (firstStart + firstEnd) / 2
    let secondMiddle = (secondStart + secondEnd) / 2

    if depth >= maximumCrossingDepth || (firstExtent <= crossingTolerance && secondExtent <= crossingTolerance) {
        recordCandidate(firstIndex, firstMiddle, secondIndex, secondMiddle, &found)
        return
    }

    if firstExtent >= secondExtent {
        let (before, after) = splitBezier(first, 0.5)
        appendCurveCrossings(
            before,
            firstStart,
            firstMiddle,
            second,
            secondStart,
            secondEnd,
            depth + 1,
            firstIndex,
            secondIndex,
            &found
        )
        appendCurveCrossings(
            after,
            firstMiddle,
            firstEnd,
            second,
            secondStart,
            secondEnd,
            depth + 1,
            firstIndex,
            secondIndex,
            &found
        )
        return
    }

    let (before, after) = splitBezier(second, 0.5)
    appendCurveCrossings(
        first,
        firstStart,
        firstEnd,
        before,
        secondStart,
        secondMiddle,
        depth + 1,
        firstIndex,
        secondIndex,
        &found
    )
    appendCurveCrossings(
        first,
        firstStart,
        firstEnd,
        after,
        secondMiddle,
        secondEnd,
        depth + 1,
        firstIndex,
        secondIndex,
        &found
    )
}

@inline(always)
private func fractionAlong(_ index: Int, _ parameter: Float, _ count: Int) -> Float {
    (Float(index) + parameter) / Float(count)
}

struct BezierCurvesCrossing {
    var indexOnFirst: Int
    var parameterOnFirst: Float
    var indexOnSecond: Int
    var parameterOnSecond: Float
    var fractionAlongFirst: Float
    var fractionAlongSecond: Float

    var isTailToHead: Bool { fractionAlongFirst > fractionAlongSecond }
}

func findMonotonicCrossing(_ first: [BezierCurve], _ second: [BezierCurve]) -> BezierCurvesCrossing? {
    if first.isEmpty || second.isEmpty {
        return nil
    }

    var firstBounds = BezierBox(at: first[0].start)
    firstBounds.extend(first[first.count - 1].end)
    var secondBounds = BezierBox(at: second[0].start)
    secondBounds.extend(second[second.count - 1].end)
    if !boxesCanReach(firstBounds, secondBounds) {
        return nil
    }

    var found: FoundIntersection?
    for firstIndex in 0..<first.count {
        for secondIndex in 0..<second.count {
            if !boxesCanReach(monotonicBounds(first[firstIndex]), monotonicBounds(second[secondIndex])) {
                continue
            }

            appendCurveCrossings(first[firstIndex], 0, 1, second[secondIndex], 0, 1, 0, firstIndex, secondIndex, &found)
        }
    }

    guard let found else {
        return nil
    }
    return BezierCurvesCrossing(
        indexOnFirst: found.indexOnFirst,
        parameterOnFirst: found.parameterOnFirst,
        indexOnSecond: found.indexOnSecond,
        parameterOnSecond: found.parameterOnSecond,
        fractionAlongFirst: fractionAlong(found.indexOnFirst, found.parameterOnFirst, first.count),
        fractionAlongSecond: fractionAlong(found.indexOnSecond, found.parameterOnSecond, second.count)
    )
}

func curvesUpToCrossing(_ curves: [BezierCurve], _ index: Int, _ parameter: Float) -> [BezierCurve] {
    var kept = Array(curves[0..<index])
    if Double(parameter) > parameterEpsilon {
        kept.append(splitBezier(curves[index], parameter).before)
    }
    return kept
}

func curvesFromCrossing(_ curves: [BezierCurve], _ index: Int, _ parameter: Float) -> [BezierCurve] {
    var kept: [BezierCurve] = []
    if Double(parameter) < 1.0 - parameterEpsilon {
        kept.append(splitBezier(curves[index], parameter).after)
    }
    kept.append(contentsOf: curves[(index + 1)...])
    return kept
}

extension WebCore {
    /// `parameter` is the Bézier curve parameter t in [0, 1]: 0 is the start point, 1 is the end point (not arc length).
    @cxx
    @implementation
    public static func pointOnBezierAtParameter(
        _ curve: WebCore.BezierSegment,
        _ parameter: Double
    ) -> WebCore.FloatPoint {
        pointOnBezier(BezierCurve(curve), parameter).cxxPoint
    }

    /// How many times `curve` crosses the line segment from `segmentStart` to `segmentEnd`.
    @cxx
    @implementation
    public static func numberOfCrossingsWithSegment(
        _ curve: WebCore.BezierSegment,
        _ segmentStart: WebCore.FloatPoint,
        _ segmentEnd: WebCore.FloatPoint
    ) -> UInt32 {
        UInt32(intersectBezierAndLine(BezierCurve(curve), BezierPoint(segmentStart), BezierPoint(segmentEnd)).count)
    }
}

// The three functions below are the entries that take a std::span. Each has its own safety contract in its doc comment,
// which the `// Safety:` comment at its Span(_unsafeCxxSpan:) call relies on.

/// The last crossing along `first` of two chains of monotonic curves, if they cross.
///
/// Safety contract of the two spans. Owner: the C++ caller, whose Vectors of curves they view. Nothing else writes them:
/// the call is synchronous, makes no call back into C++, and the caller touches neither until it returns; both are
/// only read here. No overlap needed: the two chains are read only, so `first` and `second` may be one chain. Valid
/// elements: BezierSegment is four FloatPoints of floats, with no invalid bit pattern.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func findMonotonicIntersection(
    _ first: WebCore.BezierSegmentSpan,
    _ second: WebCore.BezierSegmentSpan
) -> WebCore.MonotonicIntersectionResult {
    var result = WebCore.MonotonicIntersectionResult()
    // Safety: the caller owns `first` for the call and nothing else writes it meanwhile.
    let firstCurves = unsafe Span<WebCore.BezierSegment>(_unsafeCxxSpan: first)
    // Safety: the caller owns `second` for the call and nothing else writes it meanwhile.
    let secondCurves = unsafe Span<WebCore.BezierSegment>(_unsafeCxxSpan: second)
    var firstChain: [BezierCurve] = []
    for index in 0..<firstCurves.count {
        firstChain.append(BezierCurve(firstCurves[index]))
    }
    var secondChain: [BezierCurve] = []
    for index in 0..<secondCurves.count {
        secondChain.append(BezierCurve(secondCurves[index]))
    }

    if let found = findMonotonicCrossing(firstChain, secondChain) {
        result.found = true
        result.intersection.indexOnFirst = found.indexOnFirst
        result.intersection.parameterOnFirst = found.parameterOnFirst
        result.intersection.indexOnSecond = found.indexOnSecond
        result.intersection.parameterOnSecond = found.parameterOnSecond
        result.intersection.fractionAlongFirst = found.fractionAlongFirst
        result.intersection.fractionAlongSecond = found.fractionAlongSecond
    }
    return result
}

// The two functions below trim a chain of curves in place, at a crossing found by findMonotonicIntersection, and return
// how many curves are left at the front of `curves`. The caller shrinks its Vector to that. The result never has more
// curves than the input. A crossing index past the end trims nothing for the first function and everything for the
// second.

/// Keeps the curves before `index`, and the part of the curve at `index` before `parameter` unless that is empty.
///
/// Safety contract of `curves`. Owner: the C++ caller, whose Vector of curves it views and which it shrinks after the
/// call. Nothing else reads or writes it: the call is synchronous, makes no call back into C++, and the caller touches
/// the Vector only after it returns. No overlap: it is the one span the call takes. Valid elements: BezierSegment is four
/// FloatPoints of floats, with no invalid bit pattern.
///
/// FIXME: Take the span as a MutableSpan when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func keepCurvesUpToIntersection(
    _ curves: WebCore.BezierSegmentOutputSpan,
    _ index: Int,
    _ parameter: Float
) -> Int {
    // Safety: the caller owns `curves` for the call and nothing else reads or writes it meanwhile.
    var span = unsafe MutableSpan<WebCore.BezierSegment>(_unsafeCxxSpan: curves)
    if index < 0 || index >= span.count {
        return span.count
    }

    var chain: [BezierCurve] = []
    for position in 0..<span.count {
        chain.append(BezierCurve(span[position]))
    }
    let kept = curvesUpToCrossing(chain, index, parameter)
    for (position, curve) in kept.enumerated() {
        span[position] = curve.segment
    }
    return kept.count
}

/// Keeps the part of the curve at `index` after `parameter` unless that is empty, and the curves after `index`.
///
/// Safety contract of `curves`. Owner: the C++ caller, whose Vector of curves it views and which it shrinks after the
/// call. Nothing else reads or writes it: the call is synchronous, makes no call back into C++, and the caller touches
/// the Vector only after it returns. No overlap: it is the one span the call takes. Valid elements: BezierSegment is four
/// FloatPoints of floats, with no invalid bit pattern.
///
/// FIXME: Take the span as a MutableSpan when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func keepCurvesFromIntersection(
    _ curves: WebCore.BezierSegmentOutputSpan,
    _ index: Int,
    _ parameter: Float
) -> Int {
    // Safety: the caller owns `curves` for the call and nothing else reads or writes it meanwhile.
    var span = unsafe MutableSpan<WebCore.BezierSegment>(_unsafeCxxSpan: curves)
    if index < 0 || index >= span.count {
        return 0
    }

    var chain: [BezierCurve] = []
    for position in 0..<span.count {
        chain.append(BezierCurve(span[position]))
    }
    let kept = curvesFromCrossing(chain, index, parameter)
    for (position, curve) in kept.enumerated() {
        span[position] = curve.segment
    }
    return kept.count
}

#endif
