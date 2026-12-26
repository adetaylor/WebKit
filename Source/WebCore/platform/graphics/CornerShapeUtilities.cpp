/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "CornerShapeUtilities.h"

#include "FloatPoint.h"
#include "FloatRect.h"
#include "Path.h"
#include "WebCore-Swift.h"
#include <array>
#include <wtf/Vector.h>

namespace WebCore {

namespace {

static void addContourElements(Path& path, std::span<const ContourElement> elements)
{
    for (const auto& element : elements) {
        switch (element.type) {
        case ContourElementType::MoveTo:
            path.moveTo({ element.v0, element.v1 });
            break;
        case ContourElementType::LineTo:
            path.addLineTo({ element.v0, element.v1 });
            break;
        case ContourElementType::BezierTo:
            path.addBezierCurveTo({ element.v0, element.v1 }, { element.v2, element.v3 }, { element.v4, element.v5 });
            break;
        case ContourElementType::Ellipse:
            path.addEllipse({ element.v0, element.v1 }, element.v2, element.v3, 0.0f, element.v4, element.v5, element.counterclockwise ? RotationDirection::Counterclockwise : RotationDirection::Clockwise);
            break;
        case ContourElementType::Close:
            path.closeSubpath();
            break;
        }
    }
}

} // namespace

// https://drafts.csswg.org/css-borders-4/#contour-path
// FIXME: Call borderContourElements() from the callers, and delete this, when Swift can receive a std::span safely
// (rdar://186723514).
ContourResult borderContourPath(Path& path, const RectCorners<CornerInput>& cornerRects, const FloatRect* targetRect, ContourStart contourStart)
{
    auto contourElements = [&](ContourElementOutputSpan output) {
        return borderContourElements(cornerRects.topLeft(), cornerRects.topRight(), cornerRects.bottomLeft(), cornerRects.bottomRight(), !!targetRect, targetRect ? *targetRect : FloatRect { }, contourStart == ContourStart::TopEdge, output);
    };

    std::array<ContourElement, 64> storage;
    auto contour = contourElements(storage);
    if (contour.count <= storage.size()) {
        addContourElements(path, std::span<const ContourElement> { storage }.first(contour.count));
        return contour.isEmpty ? ContourResult::Empty : ContourResult::Contour;
    }

    Vector<ContourElement> overflow(contour.count);
    contour = contourElements(overflow.mutableSpan());
    addContourElements(path, overflow.span());
    return contour.isEmpty ? ContourResult::Empty : ContourResult::Contour;
}

// https://drafts.csswg.org/css-borders-4/#corner-shape-constrain-radii
double oppositeCornerScaleFactor(CornerInputs cornerRects)
{
    return oppositeCornerScaleFactorOfCorners(cornerRects.topLeft(), cornerRects.topRight(), cornerRects.bottomLeft(), cornerRects.bottomRight());
}

} // namespace WebCore
