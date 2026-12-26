// Copyright (C) 2003-2026 Apple Inc. All rights reserved.
// Copyright (C) 2008 Eric Seidel <eric@webkit.org>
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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.ShadowBlurSwiftBridge

// std::min's and std::max's choices: the first argument unless the second is less (greater), so -0 and NaN stay.
private func cxxMin(_ a: Float, _ b: Float) -> Float {
    b < a ? b : a
}

private func cxxMax(_ a: Float, _ b: Float) -> Float {
    a < b ? b : a
}

// Path::fastBoundingRect() of an empty Path with the rounded rect added: the zero rect for an empty rect. Otherwise the rect,
// as PathRoundedRect's and PathRect's extendFastBoundingRect() unite it with FloatRect::smallestRect(), edge by edge (the
// radii that add() adjusts leave the rect as it is). Takes the plain values of CGRendererRoundedRectOf(), since Swift can't
// call FloatRoundedRect::rect().
// swift-format-ignore: AlwaysUseLowerCamelCase
func CGRendererRoundedRectBounds(_ roundedRect: CGRendererRoundedRect) -> CGRect {
    let x = roundedRect.rect.x
    let y = roundedRect.rect.y
    let width = roundedRect.rect.width
    let height = roundedRect.rect.height
    if width <= 0 || height <= 0 {
        return .zero
    }
    // FloatRect::smallestRect().
    let smallestOrigin = Float.greatestFiniteMagnitude / 2
    let smallestSize = -Float.greatestFiniteMagnitude
    var minX = cxxMin(smallestOrigin, x)
    var minY = cxxMin(smallestOrigin, y)
    var maxX = cxxMax(smallestOrigin + smallestSize, x + width)
    var maxY = cxxMax(smallestOrigin + smallestSize, y + height)
    var boundsWidth = maxX - minX
    var boundsHeight = maxY - minY
    // PathSegment::fastBoundingRect(): a rect that was left the smallest one is extended by the segment's end point.
    if minX == smallestOrigin && minY == smallestOrigin && boundsWidth == smallestSize && boundsHeight == smallestSize {
        let oldMaxX = minX + boundsWidth
        let oldMaxY = minY + boundsHeight
        minX = cxxMin(minX, x)
        minY = cxxMin(minY, y)
        maxX = cxxMax(oldMaxX, x)
        maxY = cxxMax(oldMaxY, y)
        boundsWidth = maxX - minX
        boundsHeight = maxY - minY
    }
    return CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(boundsWidth), height: CGFloat(boundsHeight))
}

private func cgPoint(_ point: WebCore.FloatPoint) -> CGPoint {
    CGPoint(x: CGFloat(point.x()), y: CGFloat(point.y()))
}

private func cgRect(_ rect: WebCore.FloatRect) -> CGRect {
    CGRect(x: CGFloat(rect.x()), y: CGFloat(rect.y()), width: CGFloat(rect.width()), height: CGFloat(rect.height()))
}

// PathEllipse's transform: its center, rotation and radii.
private func ellipseTransform(_ ellipse: WebCore.PathEllipse) -> CGAffineTransform {
    CGAffineTransform.identity
        .translatedBy(x: CGFloat(ellipse.center.x()), y: CGFloat(ellipse.center.y()))
        .rotated(by: CGFloat(ellipse.rotation))
        .scaledBy(x: CGFloat(ellipse.radiusX), y: CGFloat(ellipse.radiusY))
}

// PathCG's leaves: the segment added to a CGPath, and to a CGContext's path. CG's coordinate system increases the angle in the
// anticlockwise direction.
extension WebCore {
    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathCloseSubpath) {
        path.closeSubpath()
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathCloseSubpath) {
        context.closePath()
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathMoveTo) {
        CGRendererMoveTo(path, cgPoint(segment.point))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathMoveTo) {
        context.move(to: cgPoint(segment.point))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathLineTo) {
        CGRendererAddLine(path, cgPoint(segment.point))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathLineTo) {
        context.addLine(to: cgPoint(segment.point))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathQuadCurveTo) {
        CGRendererAddQuadCurve(path, cgPoint(segment.controlPoint), cgPoint(segment.endPoint))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathQuadCurveTo) {
        context.addQuadCurve(to: cgPoint(segment.endPoint), control: cgPoint(segment.controlPoint))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathBezierCurveTo) {
        CGRendererAddCurve(
            path,
            cgPoint(segment.controlPoint1),
            cgPoint(segment.controlPoint2),
            cgPoint(segment.endPoint)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathBezierCurveTo) {
        context.addCurve(
            to: cgPoint(segment.endPoint),
            control1: cgPoint(segment.controlPoint1),
            control2: cgPoint(segment.controlPoint2)
        )
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathArcTo) {
        CGRendererAddArcToPoint(
            path,
            cgPoint(segment.controlPoint1),
            cgPoint(segment.controlPoint2),
            CGFloat(segment.radius)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathArcTo) {
        context.addArc(
            tangent1End: cgPoint(segment.controlPoint1),
            tangent2End: cgPoint(segment.controlPoint2),
            radius: CGFloat(segment.radius)
        )
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathArc) {
        CGRendererAddArc(
            path,
            cgPoint(segment.center),
            CGFloat(segment.radius),
            CGFloat(segment.startAngle),
            CGFloat(segment.endAngle),
            segment.direction == .Counterclockwise
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathArc) {
        context.addArc(
            center: cgPoint(segment.center),
            radius: CGFloat(segment.radius),
            startAngle: CGFloat(segment.startAngle),
            endAngle: CGFloat(segment.endAngle),
            clockwise: segment.direction == .Counterclockwise
        )
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathClosedArc) {
        addToCGPath(path, segment.arc)
        path.closeSubpath()
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathClosedArc) {
        addToCGContextPath(context, segment.arc)
        context.closePath()
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathEllipse) {
        path.addArc(
            center: .zero,
            radius: 1,
            startAngle: CGFloat(segment.startAngle),
            endAngle: CGFloat(segment.endAngle),
            clockwise: segment.direction == .Counterclockwise,
            transform: ellipseTransform(segment)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathEllipse) {
        let oldTransform = context.ctm
        context.concatenate(ellipseTransform(segment))
        context.addArc(
            center: .zero,
            radius: 1,
            startAngle: CGFloat(segment.startAngle),
            endAngle: CGFloat(segment.endAngle),
            clockwise: segment.direction == .Counterclockwise
        )
        CGContextSetCTM(context, oldTransform)
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathEllipseInRect) {
        CGRendererAddEllipseInRect(path, cgRect(segment.rect))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathEllipseInRect) {
        context.addEllipse(in: cgRect(segment.rect))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathRect) {
        CGRendererAddRect(path, cgRect(segment.rect))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathRect) {
        context.addRect(cgRect(segment.rect))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathRoundedRect) {
        let roundedRect = CGRendererRoundedRectOf(segment.roundedRect)
        if segment.strategy == .PreferNative {
            addRoundedRect(roundedRect, to: path)
        } else {
            addRoundedRectBeziers(roundedRect, to: path)
        }
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathRoundedRect) {
        // No API to add rounded rects to the context.
        let path = CGMutablePath()
        addToCGPath(path, segment)
        addPathInDeviceSpace(path, to: context)
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathContinuousRoundedRect) {
        #if HAVE_CG_PATH_CONTINUOUS_ROUNDED_RECT
        CGRendererAddContinuousRoundedRect(
            path,
            cgRect(segment.rect),
            CGFloat(segment.cornerWidth),
            CGFloat(segment.cornerHeight)
        )
        #else
        // Continuous rounded rects are unavailable. Add a normal rounded rect instead.
        let radius = WebCore.ShadowBlurSize(width: segment.cornerWidth, height: segment.cornerHeight)
        let rect = segment.rect
        addRoundedRect(
            CGRendererRoundedRect(
                rect: WebCore.ShadowBlurRect(x: rect.x(), y: rect.y(), width: rect.width(), height: rect.height()),
                radii: WebCore.ShadowBlurCornerRadii(
                    topLeft: radius,
                    topRight: radius,
                    bottomLeft: radius,
                    bottomRight: radius
                )
            ),
            to: path
        )
        #endif
    }

    // The zero rect for a null CGRect, otherwise the rect, narrowed to floats as FloatRect(CGRect) does.
    @cxx
    @implementation
    static func zeroRectIfNull(_ rect: CGRect) -> WebCore.FloatRect {
        if rect.isNull {
            return WebCore.FloatRect()
        }
        return WebCore.FloatRect(
            Swift.Float(rect.origin.x),
            Swift.Float(rect.origin.y),
            Swift.Float(rect.size.width),
            Swift.Float(rect.size.height)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathContinuousRoundedRect) {
        // No API to add continuous rounded rects to the context.
        let path = CGMutablePath()
        addToCGPath(path, segment)
        addPathInDeviceSpace(path, to: context)
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathDataLine) {
        CGRendererMoveTo(path, cgPoint(segment.start()))
        CGRendererAddLine(path, cgPoint(segment.endPoint()))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathDataLine) {
        context.move(to: cgPoint(segment.start()))
        context.addLine(to: cgPoint(segment.endPoint()))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathDataQuadCurve) {
        CGRendererMoveTo(path, cgPoint(segment.start))
        CGRendererAddQuadCurve(path, cgPoint(segment.controlPoint), cgPoint(segment.endPoint))
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathDataQuadCurve) {
        context.move(to: cgPoint(segment.start))
        context.addQuadCurve(to: cgPoint(segment.endPoint), control: cgPoint(segment.controlPoint))
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathDataBezierCurve) {
        CGRendererMoveTo(path, cgPoint(segment.start))
        CGRendererAddCurve(
            path,
            cgPoint(segment.controlPoint1),
            cgPoint(segment.controlPoint2),
            cgPoint(segment.endPoint)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathDataBezierCurve) {
        context.move(to: cgPoint(segment.start))
        context.addCurve(
            to: cgPoint(segment.endPoint),
            control1: cgPoint(segment.controlPoint1),
            control2: cgPoint(segment.controlPoint2)
        )
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathDataArc) {
        CGRendererMoveTo(path, cgPoint(segment.start))
        CGRendererAddArcToPoint(
            path,
            cgPoint(segment.controlPoint1),
            cgPoint(segment.controlPoint2),
            CGFloat(segment.radius)
        )
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathDataArc) {
        context.move(to: cgPoint(segment.start))
        context.addArc(
            tangent1End: cgPoint(segment.controlPoint1),
            tangent2End: cgPoint(segment.controlPoint2),
            radius: CGFloat(segment.radius)
        )
    }

    @cxx
    @implementation
    static func addToCGPath(_ path: CGMutablePath, _ segment: WebCore.PathSegment) {
        switch PathSegmentAlternative(segment) {
        case .moveTo(let moveTo): addToCGPath(path, moveTo)
        case .lineTo(let lineTo): addToCGPath(path, lineTo)
        case .quadCurveTo(let quadTo): addToCGPath(path, quadTo)
        case .bezierCurveTo(let bezierTo): addToCGPath(path, bezierTo)
        case .arcTo(let arcTo): addToCGPath(path, arcTo)
        case .arc(let arc): addToCGPath(path, arc)
        case .closedArc(let closedArc): addToCGPath(path, closedArc)
        case .ellipse(let ellipse): addToCGPath(path, ellipse)
        case .ellipseInRect(let ellipseInRect): addToCGPath(path, ellipseInRect)
        case .rect(let rect): addToCGPath(path, rect)
        case .roundedRect(let roundedRect): addToCGPath(path, roundedRect)
        case .continuousRoundedRect(let continuousRoundedRect): addToCGPath(path, continuousRoundedRect)
        case .dataLine(let line): addToCGPath(path, line)
        case .dataQuadCurve(let curve): addToCGPath(path, curve)
        case .dataBezierCurve(let curve): addToCGPath(path, curve)
        case .dataArc(let arc): addToCGPath(path, arc)
        case .closeSubpath(let closeSubpath): addToCGPath(path, closeSubpath)
        }
    }

    @cxx
    @implementation
    static func addToCGContextPath(_ context: CGContext, _ segment: WebCore.PathSegment) {
        switch PathSegmentAlternative(segment) {
        case .moveTo(let moveTo): addToCGContextPath(context, moveTo)
        case .lineTo(let lineTo): addToCGContextPath(context, lineTo)
        case .quadCurveTo(let quadTo): addToCGContextPath(context, quadTo)
        case .bezierCurveTo(let bezierTo): addToCGContextPath(context, bezierTo)
        case .arcTo(let arcTo): addToCGContextPath(context, arcTo)
        case .arc(let arc): addToCGContextPath(context, arc)
        case .closedArc(let closedArc): addToCGContextPath(context, closedArc)
        case .ellipse(let ellipse): addToCGContextPath(context, ellipse)
        case .ellipseInRect(let ellipseInRect): addToCGContextPath(context, ellipseInRect)
        case .rect(let rect): addToCGContextPath(context, rect)
        case .roundedRect(let roundedRect): addToCGContextPath(context, roundedRect)
        case .continuousRoundedRect(let continuousRoundedRect): addToCGContextPath(context, continuousRoundedRect)
        case .dataLine(let line): addToCGContextPath(context, line)
        case .dataQuadCurve(let curve): addToCGContextPath(context, curve)
        case .dataBezierCurve(let curve): addToCGContextPath(context, curve)
        case .dataArc(let arc): addToCGContextPath(context, arc)
        case .closeSubpath(let closeSubpath): addToCGContextPath(context, closeSubpath)
        }
    }
}

// The alternative a PathSegment holds, in the order of PathSegment::Data and CGRendererPathSegmentKind.
private enum PathSegmentAlternative {
    case moveTo(WebCore.PathMoveTo)
    case lineTo(WebCore.PathLineTo)
    case quadCurveTo(WebCore.PathQuadCurveTo)
    case bezierCurveTo(WebCore.PathBezierCurveTo)
    case arcTo(WebCore.PathArcTo)
    case arc(WebCore.PathArc)
    case closedArc(WebCore.PathClosedArc)
    case ellipse(WebCore.PathEllipse)
    case ellipseInRect(WebCore.PathEllipseInRect)
    case rect(WebCore.PathRect)
    case roundedRect(WebCore.PathRoundedRect)
    case continuousRoundedRect(WebCore.PathContinuousRoundedRect)
    case dataLine(WebCore.PathDataLine)
    case dataQuadCurve(WebCore.PathDataQuadCurve)
    case dataBezierCurve(WebCore.PathDataBezierCurve)
    case dataArc(WebCore.PathDataArc)
    case closeSubpath(WebCore.PathCloseSubpath)

    init(_ segment: WebCore.PathSegment) {
        guard let kind = CGRendererPathSegmentKind(rawValue: UInt8(WebCore.alternativeIndexOfPathSegment(segment))) else {
            preconditionFailure()
        }
        switch kind {
        case .MoveTo: self = .moveTo(WebCore.alternativeOfPathSegment(segment))
        case .LineTo: self = .lineTo(WebCore.alternativeOfPathSegment(segment))
        case .QuadCurveTo: self = .quadCurveTo(WebCore.alternativeOfPathSegment(segment))
        case .BezierCurveTo: self = .bezierCurveTo(WebCore.alternativeOfPathSegment(segment))
        case .ArcTo: self = .arcTo(WebCore.alternativeOfPathSegment(segment))
        case .Arc: self = .arc(WebCore.alternativeOfPathSegment(segment))
        case .ClosedArc: self = .closedArc(WebCore.alternativeOfPathSegment(segment))
        case .Ellipse: self = .ellipse(WebCore.alternativeOfPathSegment(segment))
        case .EllipseInRect: self = .ellipseInRect(WebCore.alternativeOfPathSegment(segment))
        case .Rect: self = .rect(WebCore.alternativeOfPathSegment(segment))
        case .RoundedRect: self = .roundedRect(WebCore.alternativeOfPathSegment(segment))
        case .ContinuousRoundedRect: self = .continuousRoundedRect(WebCore.alternativeOfPathSegment(segment))
        case .DataLine: self = .dataLine(WebCore.alternativeOfPathSegment(segment))
        case .DataQuadCurve: self = .dataQuadCurve(WebCore.alternativeOfPathSegment(segment))
        case .DataBezierCurve: self = .dataBezierCurve(WebCore.alternativeOfPathSegment(segment))
        case .DataArc: self = .dataArc(WebCore.alternativeOfPathSegment(segment))
        case .CloseSubpath: self = .closeSubpath(WebCore.alternativeOfPathSegment(segment))
        }
    }
}

// The values of a segment, `flag` last: the floats of its members in the order they are declared.
private func plainSegment(
    _ kind: CGRendererPathSegmentKind,
    _ v0: Float = 0,
    _ v1: Float = 0,
    _ v2: Float = 0,
    _ v3: Float = 0,
    _ v4: Float = 0,
    _ v5: Float = 0,
    _ v6: Float = 0,
    _ v7: Float = 0,
    _ v8: Float = 0,
    _ v9: Float = 0,
    _ v10: Float = 0,
    _ v11: Float = 0,
    flag: Bool = false
) -> CGRendererPathSegment {
    CGRendererPathSegment(values: (v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11), kind: kind, flag: flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The plain values of a PathSegment, for a Swift receiver of the segment in a message.
@cxx
@implementation
public func CGRendererPathSegmentValues(_ segment: WebCore.PathSegment) -> CGRendererPathSegment {
    switch PathSegmentAlternative(segment) {
    case .moveTo(let moveTo):
        return plainSegment(.MoveTo, moveTo.point.x(), moveTo.point.y())
    case .lineTo(let lineTo):
        return plainSegment(.LineTo, lineTo.point.x(), lineTo.point.y())
    case .quadCurveTo(let quadTo):
        return plainSegment(
            .QuadCurveTo,
            quadTo.controlPoint.x(),
            quadTo.controlPoint.y(),
            quadTo.endPoint.x(),
            quadTo.endPoint.y()
        )
    case .bezierCurveTo(let bezierTo):
        return plainSegment(
            .BezierCurveTo,
            bezierTo.controlPoint1.x(),
            bezierTo.controlPoint1.y(),
            bezierTo.controlPoint2.x(),
            bezierTo.controlPoint2.y(),
            bezierTo.endPoint.x(),
            bezierTo.endPoint.y()
        )
    case .arcTo(let arcTo):
        return plainSegment(
            .ArcTo,
            arcTo.controlPoint1.x(),
            arcTo.controlPoint1.y(),
            arcTo.controlPoint2.x(),
            arcTo.controlPoint2.y(),
            arcTo.radius
        )
    case .arc(let arc):
        return arcValues(.Arc, arc)
    case .closedArc(let closedArc):
        return arcValues(.ClosedArc, closedArc.arc)
    case .ellipse(let ellipse):
        return plainSegment(
            .Ellipse,
            ellipse.center.x(),
            ellipse.center.y(),
            ellipse.radiusX,
            ellipse.radiusY,
            ellipse.rotation,
            ellipse.startAngle,
            ellipse.endAngle,
            flag: ellipse.direction == .Counterclockwise
        )
    case .ellipseInRect(let ellipseInRect):
        let rect = ellipseInRect.rect
        return plainSegment(.EllipseInRect, rect.x(), rect.y(), rect.width(), rect.height())
    case .rect(let pathRect):
        let rect = pathRect.rect
        return plainSegment(.Rect, rect.x(), rect.y(), rect.width(), rect.height())
    case .roundedRect(let pathRoundedRect):
        let roundedRect = CGRendererRoundedRectOf(pathRoundedRect.roundedRect)
        let rect = roundedRect.rect
        let radii = roundedRect.radii
        return plainSegment(
            .RoundedRect,
            rect.x,
            rect.y,
            rect.width,
            rect.height,
            radii.topLeft.width,
            radii.topLeft.height,
            radii.topRight.width,
            radii.topRight.height,
            radii.bottomLeft.width,
            radii.bottomLeft.height,
            radii.bottomRight.width,
            radii.bottomRight.height,
            flag: pathRoundedRect.strategy == .PreferBezier
        )
    case .continuousRoundedRect(let continuousRoundedRect):
        let rect = continuousRoundedRect.rect
        return plainSegment(
            .ContinuousRoundedRect,
            rect.x(),
            rect.y(),
            rect.width(),
            rect.height(),
            continuousRoundedRect.cornerWidth,
            continuousRoundedRect.cornerHeight
        )
    case .dataLine(let line):
        return plainSegment(.DataLine, line.start().x(), line.start().y(), line.endPoint().x(), line.endPoint().y())
    case .dataQuadCurve(let curve):
        return plainSegment(
            .DataQuadCurve,
            curve.start.x(),
            curve.start.y(),
            curve.controlPoint.x(),
            curve.controlPoint.y(),
            curve.endPoint.x(),
            curve.endPoint.y()
        )
    case .dataBezierCurve(let curve):
        return plainSegment(
            .DataBezierCurve,
            curve.start.x(),
            curve.start.y(),
            curve.controlPoint1.x(),
            curve.controlPoint1.y(),
            curve.controlPoint2.x(),
            curve.controlPoint2.y(),
            curve.endPoint.x(),
            curve.endPoint.y()
        )
    case .dataArc(let arc):
        return plainSegment(
            .DataArc,
            arc.start.x(),
            arc.start.y(),
            arc.controlPoint1.x(),
            arc.controlPoint1.y(),
            arc.controlPoint2.x(),
            arc.controlPoint2.y(),
            arc.radius
        )
    case .closeSubpath:
        return plainSegment(.CloseSubpath)
    }
}

private func arcValues(_ kind: CGRendererPathSegmentKind, _ arc: WebCore.PathArc) -> CGRendererPathSegment {
    plainSegment(
        kind,
        arc.center.x(),
        arc.center.y(),
        arc.radius,
        arc.startAngle,
        arc.endAngle,
        flag: arc.direction == .Counterclockwise
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The PathSegment of the plain values CGRendererPathSegmentValues() makes.
@cxx
@implementation
public func CGRendererPathSegmentFromValues(_ values: CGRendererPathSegment) -> WebCore.PathSegment {
    let v = values.values
    let direction: WebCore.RotationDirection = values.flag ? .Counterclockwise : .Clockwise
    let arc = WebCore.PathArc(center: WebCore.FloatPoint(v.0, v.1), radius: v.2, startAngle: v.3, endAngle: v.4, direction: direction)

    switch values.kind {
    case .MoveTo:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathMoveTo(point: WebCore.FloatPoint(v.0, v.1))))
    case .LineTo:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathLineTo(point: WebCore.FloatPoint(v.0, v.1))))
    case .QuadCurveTo:
        let quadTo = WebCore.PathQuadCurveTo(controlPoint: WebCore.FloatPoint(v.0, v.1), endPoint: WebCore.FloatPoint(v.2, v.3))
        return WebCore.PathSegment(consuming: .fromAlternative(quadTo))
    case .BezierCurveTo:
        let bezierTo = WebCore.PathBezierCurveTo(
            controlPoint1: WebCore.FloatPoint(v.0, v.1),
            controlPoint2: WebCore.FloatPoint(v.2, v.3),
            endPoint: WebCore.FloatPoint(v.4, v.5)
        )
        return WebCore.PathSegment(consuming: .fromAlternative(bezierTo))
    case .ArcTo:
        let arcTo = WebCore.PathArcTo(controlPoint1: WebCore.FloatPoint(v.0, v.1), controlPoint2: WebCore.FloatPoint(v.2, v.3), radius: v.4)
        return WebCore.PathSegment(consuming: .fromAlternative(arcTo))
    case .Arc:
        return WebCore.PathSegment(consuming: .fromAlternative(arc))
    case .ClosedArc:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathClosedArc(arc: arc)))
    case .Ellipse:
        let ellipse = WebCore.PathEllipse(
            center: WebCore.FloatPoint(v.0, v.1),
            radiusX: v.2,
            radiusY: v.3,
            rotation: v.4,
            startAngle: v.5,
            endAngle: v.6,
            direction: direction
        )
        return WebCore.PathSegment(consuming: .fromAlternative(ellipse))
    case .EllipseInRect:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathEllipseInRect(rect: WebCore.FloatRect(v.0, v.1, v.2, v.3))))
    case .Rect:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathRect(rect: WebCore.FloatRect(v.0, v.1, v.2, v.3))))
    case .RoundedRect:
        let roundedRect = WebCore.FloatRoundedRect(
            WebCore.FloatRect(v.0, v.1, v.2, v.3),
            WebCore.FloatSize(v.4, v.5),
            WebCore.FloatSize(v.6, v.7),
            WebCore.FloatSize(v.8, v.9),
            WebCore.FloatSize(v.10, v.11)
        )
        let strategy: WebCore.PathRoundedRect.Strategy = values.flag ? .PreferBezier : .PreferNative
        return WebCore.PathSegment(
            consuming: .fromAlternative(WebCore.PathRoundedRect(roundedRect: roundedRect, strategy: strategy))
        )
    case .ContinuousRoundedRect:
        let continuousRoundedRect = WebCore.PathContinuousRoundedRect(
            rect: WebCore.FloatRect(v.0, v.1, v.2, v.3),
            cornerWidth: v.4,
            cornerHeight: v.5
        )
        return WebCore.PathSegment(consuming: .fromAlternative(continuousRoundedRect))
    case .DataLine:
        let line = WebCore.PathDataLine(WebCore.FloatPoint(v.0, v.1), WebCore.FloatPoint(v.2, v.3))
        return WebCore.PathSegment(consuming: .fromAlternative(line))
    case .DataQuadCurve:
        let curve = WebCore.PathDataQuadCurve(
            start: WebCore.FloatPoint(v.0, v.1),
            controlPoint: WebCore.FloatPoint(v.2, v.3),
            endPoint: WebCore.FloatPoint(v.4, v.5)
        )
        return WebCore.PathSegment(consuming: .fromAlternative(curve))
    case .DataBezierCurve:
        let curve = WebCore.PathDataBezierCurve(
            start: WebCore.FloatPoint(v.0, v.1),
            controlPoint1: WebCore.FloatPoint(v.2, v.3),
            controlPoint2: WebCore.FloatPoint(v.4, v.5),
            endPoint: WebCore.FloatPoint(v.6, v.7)
        )
        return WebCore.PathSegment(consuming: .fromAlternative(curve))
    case .DataArc:
        let dataArc = WebCore.PathDataArc(
            start: WebCore.FloatPoint(v.0, v.1),
            controlPoint1: WebCore.FloatPoint(v.2, v.3),
            controlPoint2: WebCore.FloatPoint(v.4, v.5),
            radius: v.6
        )
        return WebCore.PathSegment(consuming: .fromAlternative(dataArc))
    case .CloseSubpath:
        return WebCore.PathSegment(consuming: .fromAlternative(WebCore.PathCloseSubpath()))
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The CGPath that Path makes (PathCG) for a path of just the segment.
@cxx
@implementation
public func CGRendererCreatePath(_ segment: CGRendererPathSegment) -> CGMutablePath {
    let path = CGMutablePath()
    WebCore.addToCGPath(path, CGRendererPathSegmentFromValues(segment))
    return path
}

private func samePoint(_ a: WebCore.FloatPoint, _ b: WebCore.FloatPoint) -> Bool {
    a.x() == b.x() && a.y() == b.y()
}

/// As Path::pieWedgeArc(): a move to the arc's center, the arc, and a line back to its center.
private func pieWedgeArc(_ segments: borrowing CGRendererPathSegments) -> WebCore.PathArc? {
    guard segments.size() == 3,
        case .moveTo(let moveTo) = PathSegmentAlternative(segments[0]),
        case .arc(let arc) = PathSegmentAlternative(segments[1]),
        case .lineTo(let lineTo) = PathSegmentAlternative(segments[2]),
        samePoint(moveTo.point, arc.center), samePoint(lineTo.point, arc.center)
    else { return nil }
    return arc
}

private func pathFacts(_ segments: borrowing CGRendererPathSegments) -> CGRendererPathFacts {
    var facts = CGRendererPathFacts(
        segmentCount: segments.size(),
        segment: plainSegment(.CloseSubpath),
        pieWedgeArc: plainSegment(.CloseSubpath),
        fastBoundingRect: .zero,
        hasFastBoundingRect: false
    )
    if segments.size() == 1 {
        facts.segment = CGRendererPathSegmentValues(segments[0])
    }
    return facts
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// Adds the segments to the path, if it has one (a path of more than one segment), and returns the path's facts.
@cxx
@implementation
public func CGRendererAddSegmentsToPath(
    _ path: CGMutablePath?,
    _ segments: CGRendererPathSegments,
    _ computesFastBoundingRect: Bool
) -> CGRendererPathFacts {
    var facts = pathFacts(segments)
    // The decoder makes a path whenever there are two segments or more; C++ went on without one.
    assert(path != nil || segments.size() < 2)
    guard let path, segments.size() >= 2 else { return facts }
    if let arc = pieWedgeArc(segments) {
        facts.pieWedgeArc = arcValues(.Arc, arc)
    }
    if !computesFastBoundingRect {
        for index in 0..<segments.size() {
            WebCore.addToCGPath(path, segments[index])
        }
        return facts
    }
    var lastMoveToPoint = WebCore.FloatPoint()
    var currentPoint = WebCore.FloatPoint()
    var fastBoundingRect = WebCore.FloatRect.smallestRect()
    for index in 0..<segments.size() {
        let segment = segments[index]
        WebCore.addToCGPath(path, segment)
        segment.extendFastBoundingRect(currentPoint, lastMoveToPoint, &fastBoundingRect)
        currentPoint = segment.calculateEndPoint(currentPoint, &lastMoveToPoint)
    }
    if fastBoundingRect.isSmallest() {
        fastBoundingRect.extend(currentPoint)
    }
    facts.fastBoundingRect = CGRect(
        x: CGFloat(fastBoundingRect.x()),
        y: CGFloat(fastBoundingRect.y()),
        width: CGFloat(fastBoundingRect.width()),
        height: CGFloat(fastBoundingRect.height())
    )
    facts.hasFastBoundingRect = true
    return facts
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// Adds the segments of a path of more than one segment to the context's path, and returns the path's facts.
@cxx
@implementation
public func CGRendererAddSegmentsToContextPath(
    _ context: CGContext,
    _ segments: CGRendererPathSegments
) -> CGRendererPathFacts {
    let facts = pathFacts(segments)
    guard segments.size() >= 2 else { return facts }
    context.beginPath()
    for index in 0..<segments.size() {
        WebCore.addToCGContextPath(context, segments[index])
    }
    return facts
}

#endif
