/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "PathSegmentData.h"

#include <wtf/HexNumber.h>
#include <wtf/text/TextStream.h>

namespace WebCore {

void PathMoveTo::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::MoveToPoint, { point } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathMoveTo& data)
{
    ts << "move to "_s << data.point;
    return ts;
}

void PathLineTo::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::AddLineToPoint, { point } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathLineTo& data)
{
    ts << "add line to "_s << data.point;
    return ts;
}

void PathQuadCurveTo::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::AddQuadCurveToPoint, { controlPoint, endPoint } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathQuadCurveTo& data)
{
    ts << "add quad curve to "_s << data.controlPoint << ' ' << data.endPoint;
    return ts;
}

void PathBezierCurveTo::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::AddCurveToPoint, { controlPoint1, controlPoint2, endPoint } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathBezierCurveTo& data)
{
    ts << "add curve to "_s << data.controlPoint1 << ' ' << data.controlPoint2 << ' ' << data.endPoint;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathArcTo& data)
{
    ts << "add arc to "_s << data.controlPoint1 << ' ' << data.controlPoint2 << ' ' << data.radius;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathArc& data)
{
    ts << "add arc "_s << data.center << ' ' << data.radius  << ' ' << data.startAngle  << ' ' << data.endAngle  << ' ' << data.direction;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathArcColorThickness& data)
{
    ts << data.arc();
    ts << " #"_s << hex(data.color.value, 8);
    ts << ' ' << data.thickness;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathClosedArc& data)
{
    ts << "add closed arc "_s << data.arc.center << ' ' << data.arc.radius << ' ' << data.arc.startAngle  << ' ' << data.arc.endAngle  << ' ' << data.arc.direction;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathEllipse& data)
{
    ts << "add ellipse "_s << data.center << ' ' << data.radiusX << ' ' << data.radiusY  << ' ' << data.rotation << ' ' << data.startAngle  << ' ' << data.endAngle  << ' ' << data.direction;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathEllipseInRect& data)
{
    ts << "add ellipse in rect "_s << data.rect;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathRect& data)
{
    ts << "add rect "_s << data.rect;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathRoundedRect& data)
{
    ts << "add rounded rect "_s << data.roundedRect;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathContinuousRoundedRect& data)
{
    ts << "add continuous rounded rect "_s << data.rect << ' ' << data.cornerWidth << ' ' << data.cornerHeight;
    return ts;
}

void PathDataLine::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::MoveToPoint, { start() } });
    applier({ PathElement::Type::AddLineToPoint, { end() } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathDataLine& data)
{
    ts << "move to "_s << data.start();
    ts << ", "_s;
    ts << "add line to "_s << data.end();
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathDataLineColorThickness& data)
{
    ts << data.line;
    ts << " #"_s << hex(data.color.value, 8);
    ts << ' ' << data.thickness;
    return ts;
}

void PathDataQuadCurve::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::MoveToPoint, { start } });
    applier({ PathElement::Type::AddQuadCurveToPoint, { controlPoint, endPoint } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathDataQuadCurve& data)
{
    ts << "move to "_s << data.start;
    ts << ", "_s;
    ts << "add quad curve to "_s << data.controlPoint << ' ' << data.endPoint;
    return ts;
}

void PathDataBezierCurve::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::MoveToPoint, { start } });
    applier({ PathElement::Type::AddCurveToPoint, { controlPoint1, controlPoint2, endPoint } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathDataBezierCurve& data)
{
    ts << "move to "_s << data.start;
    ts << ", "_s;
    ts << "add curve to "_s << data.controlPoint1 << ' ' << data.controlPoint2 << ' ' << data.endPoint;
    return ts;
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathDataArc& data)
{
    ts << "move to "_s << data.start;
    ts << ", "_s;
    ts << "add arc to "_s << data.controlPoint1 << ' ' << data.controlPoint2 << ' ' << data.radius;
    return ts;
}

void PathCloseSubpath::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    applier({ PathElement::Type::CloseSubpath, { } });
}

WTF::TextStream& operator<<(WTF::TextStream& ts, const PathCloseSubpath&)
{
    ts << "close subpath"_s;
    return ts;
}

} // namespace WebCore
