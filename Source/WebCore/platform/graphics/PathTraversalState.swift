// Copyright (C) 2006, 2007 Eric Seidel <eric@webkit.org>
// Copyright (C) 2015-2026 Apple Inc. All rights reserved.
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

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.PathElement
import WebCore_Private.Core.PathTraversalState

private let kPathSegmentLengthTolerance: Float = 0.00001
private let curveStackDepthLimit = 20

// pi_v<float>: pi rounded to float (Swift's Float.pi is rounded down).
private let degreesPerRadian = 180 / Float(Double.pi)

private func distanceLine(_ start: WebCore.FloatPoint, _ end: WebCore.FloatPoint) -> Float {
    hypotf(end.x() - start.x(), end.y() - start.y())
}

// std::midpoint for float.
private func floatMidpoint(_ a: Float, _ b: Float) -> Float {
    let low = Float.leastNormalMagnitude * 2
    let high = Float.greatestFiniteMagnitude / 2
    if a.magnitude <= high && b.magnitude <= high {
        return (a + b) / 2
    }
    if a.magnitude < low {
        return a + b / 2
    }
    if b.magnitude < low {
        return a / 2 + b
    }
    return a / 2 + b / 2
}

private func midPoint(_ first: WebCore.FloatPoint, _ second: WebCore.FloatPoint) -> WebCore.FloatPoint {
    WebCore.FloatPoint(floatMidpoint(first.x(), second.x()), floatMidpoint(first.y(), second.y()))
}

private func pointsEqual(_ a: WebCore.FloatPoint, _ b: WebCore.FloatPoint) -> Bool {
    a.x() == b.x() && a.y() == b.y()
}

private protocol FlattenableCurve {
    var start: WebCore.FloatPoint { get }
    var end: WebCore.FloatPoint { get }

    func approximateDistance() -> Float

    // nil when halving no longer makes progress in float arithmetic.
    func split() -> (Self, Self)?
}

private struct QuadraticBezier: FlattenableCurve {
    let start: WebCore.FloatPoint
    let control: WebCore.FloatPoint
    let end: WebCore.FloatPoint

    func approximateDistance() -> Float {
        distanceLine(start, control) + distanceLine(control, end)
    }

    func split() -> (QuadraticBezier, QuadraticBezier)? {
        let leftControl = midPoint(start, control)
        let rightControl = midPoint(control, end)
        let leftControlToRightControl = midPoint(leftControl, rightControl)

        let left = QuadraticBezier(start: start, control: leftControl, end: leftControlToRightControl)
        let right = QuadraticBezier(start: leftControlToRightControl, control: rightControl, end: end)

        if left.isSame(as: self) || right.isSame(as: self) {
            return nil
        }

        return (left, right)
    }

    private func isSame(as other: QuadraticBezier) -> Bool {
        pointsEqual(start, other.start) && pointsEqual(control, other.control) && pointsEqual(end, other.end)
    }
}

private struct CubicBezier: FlattenableCurve {
    let start: WebCore.FloatPoint
    let control1: WebCore.FloatPoint
    let control2: WebCore.FloatPoint
    let end: WebCore.FloatPoint

    func approximateDistance() -> Float {
        distanceLine(start, control1) + distanceLine(control1, control2) + distanceLine(control2, end)
    }

    func split() -> (CubicBezier, CubicBezier)? {
        let startToControl1 = midPoint(control1, control2)

        let leftControl1 = midPoint(start, control1)
        let leftControl2 = midPoint(leftControl1, startToControl1)

        let rightControl2 = midPoint(control2, end)
        let rightControl1 = midPoint(rightControl2, startToControl1)

        let leftControl2ToRightControl1 = midPoint(leftControl2, rightControl1)

        let left = CubicBezier(start: start, control1: leftControl1, control2: leftControl2, end: leftControl2ToRightControl1)
        let right = CubicBezier(start: leftControl2ToRightControl1, control1: rightControl1, control2: rightControl2, end: end)

        if left.isSame(as: self) || right.isSame(as: self) {
            return nil
        }

        return (left, right)
    }

    private func isSame(as other: CubicBezier) -> Bool {
        pointsEqual(start, other.start) && pointsEqual(control1, other.control1)
            && pointsEqual(control2, other.control2) && pointsEqual(end, other.end)
    }
}

private func forEachFlattenedCurveLeaf<Curve: FlattenableCurve>(
    _ originalCurve: Curve,
    _ processLeaf: (Curve, Float, Bool) -> Bool
) {
    var curveStack = [originalCurve]
    curveStack.reserveCapacity(curveStackDepthLimit + 1)

    while let curve = curveStack.popLast() {
        let length = curve.approximateDistance()

        if length - distanceLine(curve.start, curve.end) > kPathSegmentLengthTolerance,
            curveStack.count < curveStackDepthLimit,
            let halves = curve.split()
        {
            curveStack.append(halves.1)
            curveStack.append(halves.0)
            continue
        }

        if !processLeaf(curve, length, curveStack.isEmpty) {
            break
        }
    }
}

extension WebCore.PathTraversalState {
    // FIXME: A possible speed-up would be to check up front whether approximateDistance() plus the
    // current total distance already exceeds the desired distance, and skip subdividing when it does not.
    private func curveLength<Curve: FlattenableCurve>(
        _ originalCurve: Curve
    ) -> (length: Float, previous: WebCore.FloatPoint, current: WebCore.FloatPoint) {
        let isVectorAtLength = m_action == .VectorAtLength
        let traversedLength = m_totalLength
        let desiredLength = m_desiredLength
        var totalLength: Float = 0
        var previous = m_previous
        var current = m_current

        forEachFlattenedCurveLeaf(originalCurve) { curve, length, isLastLeaf in
            assert(!isLastLeaf || pointsEqual(curve.end, originalCurve.end))
            totalLength += length
            previous = curve.start
            current = curve.end
            return !isVectorAtLength || traversedLength + totalLength <= desiredLength
        }

        return (totalLength, previous, current)
    }

    private mutating func closeSubpath() {
        m_totalLength += distanceLine(m_current, m_start)
        m_current = m_start
    }

    private mutating func moveTo(_ point: WebCore.FloatPoint) {
        m_current = point
        m_start = point
        m_previous = point
    }

    private mutating func lineTo(_ point: WebCore.FloatPoint) {
        m_totalLength += distanceLine(m_current, point)
        m_current = point
    }

    private mutating func quadraticBezierTo(_ newControl: WebCore.FloatPoint, _ newEnd: WebCore.FloatPoint) {
        let curve = curveLength(QuadraticBezier(start: m_current, control: newControl, end: newEnd))
        m_previous = curve.previous
        m_current = curve.current
        m_totalLength += curve.length
    }

    private mutating func cubicBezierTo(
        _ newControl1: WebCore.FloatPoint,
        _ newControl2: WebCore.FloatPoint,
        _ newEnd: WebCore.FloatPoint
    ) {
        let curve = curveLength(CubicBezier(start: m_current, control1: newControl1, control2: newControl2, end: newEnd))
        m_previous = curve.previous
        m_current = curve.current
        m_totalLength += curve.length
    }

    private mutating func finalizeAppendPathElement() -> Bool {
        if m_action == .TotalLength {
            return false
        }

        if m_action == .SegmentAtLength {
            if m_totalLength >= m_desiredLength {
                m_success = true
            }
            return m_success
        }

        assert(m_action == .VectorAtLength)
        if m_totalLength >= m_desiredLength {
            let slope = atan2f(m_current.y() - m_previous.y(), m_current.x() - m_previous.x())
            let offset = m_desiredLength - m_totalLength
            m_current.move(offset * cosf(slope), offset * sinf(slope))

            if !m_isZeroVector && m_desiredLength == 0 {
                m_isZeroVector = true
            } else {
                m_success = true
                m_normalAngle = slope * degreesPerRadian
            }
        }

        m_previous = m_current
        return m_success
    }

    private mutating func appendPathElement(
        _ type: WebCore.PathElement.`Type`,
        _ point0: WebCore.FloatPoint,
        _ point1: WebCore.FloatPoint,
        _ point2: WebCore.FloatPoint
    ) -> Bool {
        switch type {
        case .MoveToPoint:
            moveTo(point0)
        case .AddLineToPoint:
            lineTo(point0)
        case .AddQuadCurveToPoint:
            quadraticBezierTo(point0, point1)
        case .AddCurveToPoint:
            cubicBezierTo(point0, point1, point2)
        case .CloseSubpath:
            closeSubpath()
        @unknown default:
            break
        }

        return finalizeAppendPathElement()
    }

    /// Advances the traversal over one path element and returns whether the traversal has succeeded.
    @cxx
    @implementation
    public mutating func processPathElement(
        _ type: WebCore.PathElement.`Type`,
        _ point0: WebCore.FloatPoint,
        _ point1: WebCore.FloatPoint,
        _ point2: WebCore.FloatPoint
    ) -> Bool {
        if m_success {
            return true
        }

        if m_isZeroVector {
            var traversalState = self
            m_success = traversalState.appendPathElement(type, point0, point1, point2)
            m_normalAngle = traversalState.m_normalAngle
            return m_success
        }

        return appendPathElement(type, point0, point1, point2)
    }
}

#endif
