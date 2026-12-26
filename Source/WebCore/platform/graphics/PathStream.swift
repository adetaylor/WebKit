// Copyright (C) 2023 Apple Inc. All rights reserved.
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

import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.PathSegment
import WebCore_Private.Core.PathSegmentData
import WebCore_Private.Core.PathStream

extension WebCore.PathStream {
    /// PathStream::create(): a stream of one closed subpath through the points, or an empty one if there are fewer than two.
    @cxx
    @implementation
    public static func create(_ points: WebCore.PathPointVector) -> WebCore.RefPathStream {
        let stream = WebCore.PathStream.create()
        if points.size() < 2 {
            return stream
        }

        stream.get().add(WebCore.PathMoveTo(point: points[0]))
        for index in 1..<Int(points.size()) {
            stream.get().add(WebCore.PathLineTo(point: points[index]))
        }

        stream.get().add(WebCore.PathCloseSubpath())
        return stream
    }

    /// PathStream::transform(): transforms every segment in place, or none of them if one cannot be transformed.
    ///
    /// The segments are indexed through the Vector's subscript, which traps out of range.
    @cxx
    @implementation
    override func transform(_ transform: WebCore.AffineTransform) -> Bool {
        let count = Int(segmentCount())
        for index in 0..<count where !m_segments[index].canTransform() {
            return false
        }
        for index in 0..<count {
            _ = m_segments[index].transform(transform)
        }
        return true
    }

    /// PathStream::definitelyEqual(): whether the other path is a stream with equal segments.
    @cxx
    @implementation
    override func definitelyEqual(_ other: borrowing WebCore.PathImpl) -> Bool {
        guard let otherStream = WebCore.PathStream.asPathStream(other).get() else {
            return false
        }
        return WebCore.PathStream.streamsEqual(self, otherStream)
    }

    /// PathStream::copy(): a new stream of the same segments.
    @cxx
    @implementation
    override func copy() -> WebCore.RefPathImpl {
        copiedStream()
    }

    /// PathStream::lastIfMoveTo(): the point of the last segment when it is a move-to.
    private func lastMoveToPoint() -> WebCore.FloatPoint? {
        let count = Int(segmentCount())
        if count == 0 {
            return nil
        }
        return Optional(fromCxx: WebCore.PathStream.moveToPoint(m_segments[count - 1]))
    }

    /// Replaces the last segment, a move-to, with the one that starts at its point.
    private func replaceLast(_ segment: WebCore.PathSegment) {
        m_segments[Int(segmentCount()) - 1] = segment
    }

    @cxx
    @implementation
    override func add(_ moveTo: WebCore.PathMoveTo) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(moveTo))
    }

    @cxx
    @implementation
    override func add(_ lineTo: WebCore.PathLineTo) {
        if let start = lastMoveToPoint() {
            replaceLast(WebCore.PathStream.segmentOf(WebCore.PathDataLine(start, lineTo.point)))
        } else {
            m_segments.append(consuming: WebCore.PathStream.segmentOf(lineTo))
        }
    }

    @cxx
    @implementation
    override func add(_ quadTo: WebCore.PathQuadCurveTo) {
        if let start = lastMoveToPoint() {
            let curve = WebCore.PathDataQuadCurve(
                start: start,
                controlPoint: quadTo.controlPoint,
                endPoint: quadTo.endPoint
            )
            replaceLast(WebCore.PathStream.segmentOf(curve))
        } else {
            m_segments.append(consuming: WebCore.PathStream.segmentOf(quadTo))
        }
    }

    @cxx
    @implementation
    override func add(_ bezierTo: WebCore.PathBezierCurveTo) {
        if let start = lastMoveToPoint() {
            let curve = WebCore.PathDataBezierCurve(
                start: start,
                controlPoint1: bezierTo.controlPoint1,
                controlPoint2: bezierTo.controlPoint2,
                endPoint: bezierTo.endPoint
            )
            replaceLast(WebCore.PathStream.segmentOf(curve))
        } else {
            m_segments.append(consuming: WebCore.PathStream.segmentOf(bezierTo))
        }
    }

    @cxx
    @implementation
    override func add(_ arcTo: WebCore.PathArcTo) {
        if let start = lastMoveToPoint() {
            let arc = WebCore.PathDataArc(
                start: start,
                controlPoint1: arcTo.controlPoint1,
                controlPoint2: arcTo.controlPoint2,
                radius: arcTo.radius
            )
            replaceLast(WebCore.PathStream.segmentOf(arc))
        } else {
            m_segments.append(consuming: WebCore.PathStream.segmentOf(arcTo))
        }
    }

    @cxx
    @implementation
    override func add(_ arc: WebCore.PathArc) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(arc))
    }

    @cxx
    @implementation
    override func add(_ closedArc: WebCore.PathClosedArc) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(closedArc))
    }

    @cxx
    @implementation
    override func add(_ ellipse: WebCore.PathEllipse) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(ellipse))
    }

    @cxx
    @implementation
    override func add(_ ellipseInRect: WebCore.PathEllipseInRect) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(ellipseInRect))
    }

    @cxx
    @implementation
    override func add(_ rect: WebCore.PathRect) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(rect))
    }

    @cxx
    @implementation
    override func add(_ roundedRect: WebCore.PathRoundedRect) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(roundedRect))
    }

    @cxx
    @implementation
    override func add(_ continuousRoundedRect: WebCore.PathContinuousRoundedRect) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(continuousRoundedRect))
    }

    @cxx
    @implementation
    override func add(_ closeSubpath: WebCore.PathCloseSubpath) {
        m_segments.append(consuming: WebCore.PathStream.segmentOf(closeSubpath))
    }

    /// PathStream::singleSegment(): the only segment, or nothing when the stream holds none or several.
    @cxx
    @implementation
    override func singleSegment() -> WebCore.OptionalPathSegment {
        if segmentCount() != 1 {
            return WebCore.OptionalPathSegment()
        }
        return WebCore.OptionalPathSegment(m_segments[0])
    }
}

// The bounds of a path's segments, read in order through PathSegment's const methods.
// Each takes a Span, which the callers make once from a C++ std::span. The segments are never stored, returned or
// captured, and nothing the loops call changes them.

private func fastBounds(of segments: Span<WebCore.PathSegment>) -> WebCore.FloatRect {
    var lastMoveToPoint = WebCore.FloatPoint()
    var currentPoint = WebCore.FloatPoint()
    var boundingRect = WebCore.FloatRect.smallestRect()

    for index in segments.indices {
        let segment = segments[index]
        segment.extendFastBoundingRect(currentPoint, lastMoveToPoint, &boundingRect)
        currentPoint = segment.calculateEndPoint(currentPoint, &lastMoveToPoint)
    }

    if boundingRect.isSmallest() {
        boundingRect.extend(currentPoint)
    }
    return boundingRect
}

private func containsSubpaths(in segments: Span<WebCore.PathSegment>) -> Bool {
    var lastMoveToPoint = WebCore.FloatPoint()
    var currentPoint = WebCore.FloatPoint()
    var boundingRect = WebCore.FloatRect.smallestRect()

    for index in segments.indices {
        let segment = segments[index]
        segment.extendFastBoundingRect(currentPoint, lastMoveToPoint, &boundingRect)
        if !boundingRect.isSmallest() && (boundingRect.height() != 0 || boundingRect.width() != 0) {
            return true
        }
        currentPoint = segment.calculateEndPoint(currentPoint, &lastMoveToPoint)
    }

    if boundingRect.isSmallest() {
        boundingRect.extend(currentPoint)
    }
    return boundingRect.height() != 0 || boundingRect.width() != 0
}

private func bounds(of segments: Span<WebCore.PathSegment>) -> WebCore.FloatRect {
    var lastMoveToPoint = WebCore.FloatPoint()
    var currentPoint = WebCore.FloatPoint()
    var boundingRect = WebCore.FloatRect.smallestRect()

    for index in segments.indices {
        let segment = segments[index]
        segment.extendBoundingRect(currentPoint, lastMoveToPoint, &boundingRect)
        currentPoint = segment.calculateEndPoint(currentPoint, &lastMoveToPoint)
    }

    if boundingRect.isSmallest() {
        boundingRect.extend(currentPoint)
    }
    return boundingRect
}

/// PathStream's fast bounding rect of a C++ std::span of segments.
///
/// Safety: the C++ caller owns the segments (a PathStream's vector, or the one segment of a Path) and keeps them alive and
/// unchanged for the call, which calls no C++ that could change them. Each element is a PathSegment that C++ built, and
/// Swift never reads its variant storage or index, only its const methods. An empty span (null data, count 0) is a view
/// of no elements. The span is viewed once, and is never stored, returned or captured.
///
/// FIXME: rdar://186723514 Swift cannot receive a std::span as a Span safely, so each entry converts it with `unsafe`.
@_expose(Cxx)
internal func pathStreamComputeFastBoundingRect(_ segments: WebCore.PathSegmentSpan) -> WebCore.FloatRect {
    fastBounds(of: unsafe Span<WebCore.PathSegment>(_unsafeCxxSpan: segments))
}

/// PathStream's test for subpaths of a C++ std::span of segments.
///
/// Safety: as for pathStreamComputeFastBoundingRect(): the caller keeps the segments alive and unchanged for the call, Swift
/// reads only their const methods, an empty span is a view of no elements, and the span is viewed once and never kept.
///
/// FIXME: rdar://186723514 Swift cannot receive a std::span as a Span safely, so each entry converts it with `unsafe`.
@_expose(Cxx)
internal func pathStreamComputeHasSubpaths(_ segments: WebCore.PathSegmentSpan) -> Bool {
    containsSubpaths(in: unsafe Span<WebCore.PathSegment>(_unsafeCxxSpan: segments))
}

/// PathStream's bounding rect of a C++ std::span of segments.
///
/// Safety: as for pathStreamComputeFastBoundingRect(): the caller keeps the segments alive and unchanged for the call, Swift
/// reads only their const methods, an empty span is a view of no elements, and the span is viewed once and never kept.
///
/// FIXME: rdar://186723514 Swift cannot receive a std::span as a Span safely, so each entry converts it with `unsafe`.
@_expose(Cxx)
internal func pathStreamComputeBoundingRect(_ segments: WebCore.PathSegmentSpan) -> WebCore.FloatRect {
    bounds(of: unsafe Span<WebCore.PathSegment>(_unsafeCxxSpan: segments))
}

/// Whether the last of a C++ std::span of segments closes its subpath, false for an empty span.
///
/// Safety: as for pathStreamComputeFastBoundingRect(): the caller keeps the segments alive and unchanged for the call, Swift
/// reads only their const methods, an empty span is a view of no elements, and the span is viewed once and never kept.
///
/// FIXME: rdar://186723514 Swift cannot receive a std::span as a Span safely, so each entry converts it with `unsafe`.
@_expose(Cxx)
internal func pathStreamComputeIsClosed(_ segments: WebCore.PathSegmentSpan) -> Bool {
    let view = unsafe Span<WebCore.PathSegment>(_unsafeCxxSpan: segments)
    return view.isEmpty ? false : view[view.count - 1].closesSubpath()
}

/// The end point of the last of a C++ std::span of segments, the origin for an empty span.
///
/// Safety: as for pathStreamComputeFastBoundingRect(): the caller keeps the segments alive and unchanged for the call, Swift
/// reads only their const methods, an empty span is a view of no elements, and the span is viewed once and never kept.
///
/// FIXME: rdar://186723514 Swift cannot receive a std::span as a Span safely, so each entry converts it with `unsafe`.
@_expose(Cxx)
internal func pathStreamComputeCurrentPoint(_ segments: WebCore.PathSegmentSpan) -> WebCore.FloatPoint {
    let view = unsafe Span<WebCore.PathSegment>(_unsafeCxxSpan: segments)
    if view.isEmpty {
        return WebCore.FloatPoint()
    }
    if let result = Optional(fromCxx: view[view.count - 1].tryGetEndPointWithoutContext()) {
        return result
    }

    var lastMoveToPoint = WebCore.FloatPoint()
    var currentPoint = WebCore.FloatPoint()
    for index in view.indices {
        currentPoint = view[index].calculateEndPoint(currentPoint, &lastMoveToPoint)
    }
    return currentPoint
}

#endif // ENABLE_WEBCORE_SWIFT
