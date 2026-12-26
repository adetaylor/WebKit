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

#pragma once

#include <WebCore/FloatRect.h>
#include <WebCore/RectCorners.h>
#include <span>

namespace WebCore {

class Path;

struct CornerInput {
    double x { 0 };
    double y { 0 };
    double width { 0 };
    double height { 0 };
    double curvature { 0 }; // superellipse parameter s
    double startInset { 0 };
    double endInset { 0 };
    BoxCorner orientation { BoxCorner::TopRight };
};

// A non-template name for the corner inputs, which Swift can take by value.
using CornerInputs = RectCorners<CornerInput>;

enum class ContourStart : bool { FirstCorner, TopEdge };
enum class ContourResult : bool { Contour, Empty };

// https://drafts.csswg.org/css-borders-4/#contour-path
WEBCORE_EXPORT ContourResult borderContourPath(Path&, const RectCorners<CornerInput>&, const FloatRect* targetRect = nullptr, ContourStart = ContourStart::FirstCorner);

// https://drafts.csswg.org/css-borders-4/#corner-shape-constrain-radii
WEBCORE_EXPORT double oppositeCornerScaleFactor(CornerInputs);

// What CornerShapeUtilities.swift implements. The contour comes back as a run of path elements that borderContourPath
// replays into the Path. borderContourElements, which takes the span, is declared in WebCore-Swift.h.
//
// MoveTo and LineTo use v0, v1 for the point. BezierTo uses v0...v5 for the two control points and the end point.
// Ellipse uses v0, v1 for the center, v2, v3 for the radii and v4, v5 for the start and end angles.
enum class ContourElementType : uint8_t { MoveTo, LineTo, BezierTo, Ellipse, Close };

struct ContourElement {
    ContourElementType type { ContourElementType::MoveTo };
    bool counterclockwise { false };
    float v0 { 0 };
    float v1 { 0 };
    float v2 { 0 };
    float v3 { 0 };
    float v4 { 0 };
    float v5 { 0 };
};

using ContourElementOutputSpan = std::span<ContourElement>;

struct ContourElements {
    bool isEmpty { false };
    size_t count { 0 };
};

WEBCORE_EXPORT double oppositeCornerScaleFactorOfCorners(CornerInput topLeft, CornerInput topRight, CornerInput bottomLeft, CornerInput bottomRight);

} // namespace WebCore
