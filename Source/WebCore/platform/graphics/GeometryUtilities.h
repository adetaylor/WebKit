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

NODELETE WEBCORE_EXPORT IntRect unionRect(const Vector<IntRect>&);
NODELETE WEBCORE_EXPORT IntRect unionRectIgnoringZeroRects(const Vector<IntRect>&);
NODELETE WEBCORE_EXPORT FloatRect unionRect(const Vector<FloatRect>&);
NODELETE WEBCORE_EXPORT FloatRect unionRectIgnoringZeroRects(const Vector<FloatRect>&);

// A ray: its offset from the top left corner of a box and its angle from vertical in degrees. The alias names the
// specialization for Swift, which cannot spell an unspecialized class template.
using FloatPointRay = std::pair<FloatPoint, float>;

// FIXME: Remove these aliases once Swift can spell a C++ class template specialization.
using OptionalFloatPoint = std::optional<FloatPoint>;
using OptionalFloat = std::optional<float>;
using RectEdgesDouble = RectEdges<double>;
using BoxVertices = std::array<FloatPoint, 4>;

struct RotatedRect {
    FloatPoint center;
    FloatSize size;
    float angleInRadians;
};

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

// FIXME: Declare these in namespace WebCore, with the Swift bodies in an extension of WebCore.
NODELETE WEBCORE_EXPORT float euclidianDistance(WebCore::FloatSize);
NODELETE WEBCORE_EXPORT float euclidianDistance(WebCore::FloatPoint, WebCore::FloatPoint);

NODELETE WEBCORE_EXPORT float dotProduct(WebCore::FloatSize, WebCore::FloatSize);

// Find where two infinite lines intersect, each given by a pair of points lying on it. Returns std::nullopt if the lines are parallel.
NODELETE WEBCORE_EXPORT WebCore::OptionalFloatPoint findIntersection(WebCore::FloatPoint p1, WebCore::FloatPoint p2, WebCore::FloatPoint d1, WebCore::FloatPoint d2);

// Map point from srcRect to an equivalent point in destRect.
NODELETE WEBCORE_EXPORT WebCore::FloatPoint mapPoint(WebCore::FloatPoint, WebCore::FloatRect srcRect, WebCore::FloatRect destRect);

// Map rect from srcRect to an equivalent rect in destRect.
NODELETE WEBCORE_EXPORT WebCore::FloatRect mapRect(WebCore::FloatRect, WebCore::FloatRect srcRect, WebCore::FloatRect destRect);

NODELETE WEBCORE_EXPORT WebCore::FloatRect largestRectWithAspectRatioInsideRect(float aspectRatio, WebCore::FloatRect);
NODELETE WEBCORE_EXPORT WebCore::FloatRect smallestRectWithAspectRatioAroundRect(float aspectRatio, WebCore::FloatRect);

// Given a natural size and a subrect of it, compute the rect that natural-sized content
// would occupy such that subrect maps exactly onto destRect. Used by object-view-box rendering.
NODELETE WEBCORE_EXPORT WebCore::FloatRect fullRectFromSubrectAndSize(WebCore::FloatSize naturalSize, WebCore::FloatRect subrect, WebCore::FloatRect destRect);

NODELETE WEBCORE_EXPORT WebCore::FloatSize sizeWithAreaAndAspectRatio(float area, float aspectRatio);

// Compute a rect that encloses all points covered by the given rect if it were rotated a full turn around (0,0).
NODELETE WEBCORE_EXPORT WebCore::FloatRect boundsOfRotatingRect(WebCore::FloatRect);

NODELETE WEBCORE_EXPORT bool ellipseContainsPoint(WebCore::FloatPoint center, WebCore::FloatSize radii, WebCore::FloatPoint);

NODELETE WEBCORE_EXPORT WebCore::FloatPoint midPoint(WebCore::FloatPoint, WebCore::FloatPoint);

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
NODELETE WEBCORE_EXPORT double lengthOfRayIntersectionWithBoundingBox(WebCore::FloatRect boundingRect, const WebCore::FloatPointRay);

// Given a box and a ray (described by an offset from the top left corner of the box and angle from vertical in degrees),
// compute the closest length from the starting position to the side that the ray intersects with.
NODELETE WEBCORE_EXPORT double lengthOfPointToSideOfIntersection(WebCore::FloatRect boundingRect, const WebCore::FloatPointRay);

// Given a box and a ray (described by an offset from the top left corner of the box and angle from vertical in degrees)
// compute the acute angle between the ray and the line segment from the starting point to the closest point on the
// side that the ray intersects with.
NODELETE WEBCORE_EXPORT float angleOfPointToSideOfIntersection(WebCore::FloatRect boundingRect, const WebCore::FloatPointRay);

// Given a box and an offset from the top left corner, calculate the distance of the point from each side
NODELETE WEBCORE_EXPORT WebCore::RectEdgesDouble distanceOfPointToSidesOfRect(WebCore::FloatRect, WebCore::FloatPoint);

NODELETE WEBCORE_EXPORT float distanceToClosestSide(WebCore::FloatPoint, WebCore::FloatSize);
NODELETE WEBCORE_EXPORT float distanceToFarthestSide(WebCore::FloatPoint, WebCore::FloatSize);
NODELETE WEBCORE_EXPORT float distanceToClosestCorner(WebCore::FloatPoint, WebCore::FloatSize);
NODELETE WEBCORE_EXPORT float distanceToFarthestCorner(WebCore::FloatPoint, WebCore::FloatSize);

// Given a box and an offset from the top left corner, construct a coordinate system with this offset as the origin,
// and return the vertices of the box in this coordinate system
NODELETE WEBCORE_EXPORT WebCore::BoxVertices verticesForBox(WebCore::FloatRect, const WebCore::FloatPoint);

NODELETE WEBCORE_EXPORT float toPositiveAngle(float angle);
NODELETE WEBCORE_EXPORT float toRelatedAcuteAngle(float angle);

NODELETE WEBCORE_EXPORT float normalizeAngleInRadians(float radians);

NODELETE WEBCORE_EXPORT WebCore::FloatRect scaledRectAtOrigin(WebCore::FloatRect sourceRect, float scale, WebCore::FloatPoint origin);

NODELETE WEBCORE_EXPORT WebCore::RotatedRect rotatedBoundingRectWithMinimumAngleOfRotation(WebCore::FloatQuad, WebCore::OptionalFloat minRotationInRadians = std::nullopt);

namespace WebCore {
using ::euclidianDistance;
using ::dotProduct;
using ::findIntersection;
using ::mapPoint;
using ::mapRect;
using ::largestRectWithAspectRatioInsideRect;
using ::smallestRectWithAspectRatioAroundRect;
using ::fullRectFromSubrectAndSize;
using ::sizeWithAreaAndAspectRatio;
using ::boundsOfRotatingRect;
using ::ellipseContainsPoint;
using ::midPoint;
using ::lengthOfRayIntersectionWithBoundingBox;
using ::lengthOfPointToSideOfIntersection;
using ::angleOfPointToSideOfIntersection;
using ::distanceOfPointToSidesOfRect;
using ::distanceToClosestSide;
using ::distanceToFarthestSide;
using ::distanceToClosestCorner;
using ::distanceToFarthestCorner;
using ::verticesForBox;
using ::toPositiveAngle;
using ::toRelatedAcuteAngle;
using ::normalizeAngleInRadians;
using ::scaledRectAtOrigin;
using ::rotatedBoundingRectWithMinimumAngleOfRotation;
}
