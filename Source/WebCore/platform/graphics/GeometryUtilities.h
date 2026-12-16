/*
 * Copyright (C) 2014 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/FloatRect.h>
#include <WebCore/IntRect.h>
#include <wtf/Forward.h>

#include <wtf/Vector.h>

namespace WebCore {

class FloatQuad;

NODELETE WEBCORE_EXPORT float euclidianDistance(FloatSize);
NODELETE WEBCORE_EXPORT float euclidianDistance(FloatPoint, FloatPoint);

NODELETE WEBCORE_EXPORT float dotProduct(FloatSize, FloatSize);

// Find where two infinite lines intersect, each given by a pair of points lying on it. Returns std::nullopt if the lines are parallel.
NODELETE WEBCORE_EXPORT std::optional<FloatPoint> findIntersection(FloatPoint p1, FloatPoint p2, FloatPoint d1, FloatPoint d2);

NODELETE WEBCORE_EXPORT IntRect unionRect(const Vector<IntRect>&);
NODELETE WEBCORE_EXPORT IntRect unionRectIgnoringZeroRects(const Vector<IntRect>&);
NODELETE WEBCORE_EXPORT FloatRect unionRect(const Vector<FloatRect>&);
NODELETE WEBCORE_EXPORT FloatRect unionRectIgnoringZeroRects(const Vector<FloatRect>&);

// Map point from srcRect to an equivalent point in destRect.
NODELETE WEBCORE_EXPORT FloatPoint mapPoint(FloatPoint, FloatRect srcRect, FloatRect destRect);

// Map rect from srcRect to an equivalent rect in destRect.
NODELETE WEBCORE_EXPORT FloatRect mapRect(FloatRect, FloatRect srcRect, FloatRect destRect);

NODELETE WEBCORE_EXPORT FloatRect largestRectWithAspectRatioInsideRect(float aspectRatio, FloatRect);
NODELETE WEBCORE_EXPORT FloatRect smallestRectWithAspectRatioAroundRect(float aspectRatio, FloatRect);

// Given a natural size and a subrect of it, compute the rect that natural-sized content
// would occupy such that subrect maps exactly onto destRect. Used by object-view-box rendering.
NODELETE WEBCORE_EXPORT FloatRect fullRectFromSubrectAndSize(FloatSize naturalSize, FloatRect subrect, FloatRect destRect);

NODELETE WEBCORE_EXPORT FloatSize sizeWithAreaAndAspectRatio(float area, float aspectRatio);

// Compute a rect that encloses all points covered by the given rect if it were rotated a full turn around (0,0).
NODELETE WEBCORE_EXPORT FloatRect boundsOfRotatingRect(FloatRect);

NODELETE WEBCORE_EXPORT bool ellipseContainsPoint(FloatPoint center, FloatSize radii, FloatPoint);

NODELETE WEBCORE_EXPORT FloatPoint midPoint(FloatPoint, FloatPoint);

// A ray: its offset from the top left corner of a box and its angle from vertical in degrees. The alias names the
// specialization for Swift, which cannot spell an unspecialized class template.
using FloatPointRay = std::pair<FloatPoint, float>;

// -------------
// |   h\  |s  |
// |     \a|   |
// |      \|   |
// |       *   |
// |     (x,y) |
// -------------
// Given a box and a ray (described by an offset from the top left corner of the box and angle from vertical in degrees), compute
// the length from the starting position to the intersection of the ray with the box. Given the above diagram, we are
// trying to calculate h, with lengthOfPointToSideOfIntersection computing the length of s, and angleOfPointToSideOfIntersection
// computing a.
NODELETE WEBCORE_EXPORT double lengthOfRayIntersectionWithBoundingBox(FloatRect boundingRect, const FloatPointRay ray);

// Given a box and a ray (described by an offset from the top left corner of the box and angle from vertical in degrees),
// compute the closest length from the starting position to the side that the ray intersects with.
NODELETE WEBCORE_EXPORT double lengthOfPointToSideOfIntersection(FloatRect boundingRect, const FloatPointRay ray);

// Given a box and a ray (described by an offset from the top left corner of the box and angle from vertical in degrees)
// compute the acute angle between the ray and the line segment from the starting point to the closest point on the
// side that the ray intersects with.
NODELETE WEBCORE_EXPORT float angleOfPointToSideOfIntersection(FloatRect boundingRect, const FloatPointRay ray);

// Given a box and an offset from the top left corner, calculate the distance of the point from each side
NODELETE WEBCORE_EXPORT RectEdges<double> distanceOfPointToSidesOfRect(FloatRect, FloatPoint);

NODELETE WEBCORE_EXPORT float distanceToClosestSide(FloatPoint, FloatSize);
NODELETE WEBCORE_EXPORT float distanceToFarthestSide(FloatPoint, FloatSize);
NODELETE WEBCORE_EXPORT float distanceToClosestCorner(FloatPoint, FloatSize);
NODELETE WEBCORE_EXPORT float distanceToFarthestCorner(FloatPoint, FloatSize);

// Given a box and an offset from the top left corner, construct a coordinate system with this offset as the origin,
// and return the vertices of the box in this coordinate system
NODELETE WEBCORE_EXPORT std::array<FloatPoint, 4> verticesForBox(FloatRect, const FloatPoint);

NODELETE WEBCORE_EXPORT float toPositiveAngle(float angle);
NODELETE WEBCORE_EXPORT float toRelatedAcuteAngle(float angle);

NODELETE WEBCORE_EXPORT float normalizeAngleInRadians(float radians);

NODELETE WEBCORE_EXPORT FloatRect scaledRectAtOrigin(FloatRect sourceRect, float scale, FloatPoint origin);

struct RotatedRect {
    FloatPoint center;
    FloatSize size;
    float angleInRadians;
};

NODELETE WEBCORE_EXPORT RotatedRect rotatedBoundingRectWithMinimumAngleOfRotation(FloatQuad, std::optional<float> minRotationInRadians = std::nullopt);

static inline float min3(float a, float b, float c)
{
    return std::min(std::min(a, b), c);
}

static inline float max3(float a, float b, float c)
{
    return std::max(std::max(a, b), c);
}

static inline float min4(float a, float b, float c, float d)
{
    return std::min(std::min(a, b), std::min(c, d));
}

static inline float max4(float a, float b, float c, float d)
{
    return std::max(std::max(a, b), std::max(c, d));
}

}
