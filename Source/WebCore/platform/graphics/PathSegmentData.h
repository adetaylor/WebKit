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

#pragma once

#include <WebCore/AffineTransform.h>
#include <WebCore/ColorTypes.h>
#include <WebCore/FloatRect.h>
#include <WebCore/FloatRoundedRect.h>
#include <WebCore/PathElement.h>
#include <WebCore/RotationDirection.h>
#include <cstddef>
#include <optional>
#include <type_traits>
#include <wtf/SwiftBridging.h>

namespace WTF {
class TextStream;
}

namespace WebCore {

// The result of calculatedEndPoint: the segment's end point and the last move-to point after it.
struct PathEndPoint {
    FloatPoint endPoint;
    FloatPoint lastMoveToPoint;
};

static_assert(std::is_trivially_copyable_v<PathEndPoint>);
static_assert(std::is_standard_layout_v<PathEndPoint>);
static_assert(sizeof(PathEndPoint) == 4 * sizeof(float));
static_assert(!offsetof(PathEndPoint, endPoint));
static_assert(offsetof(PathEndPoint, lastMoveToPoint) == 2 * sizeof(float));

// Swift names a class template specialization through an alias.
using OptionalFloatPoint = std::optional<FloatPoint>;

struct PathMoveTo {
    FloatPoint point;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathMoveTo&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathMoveTo&);

struct PathLineTo {
    FloatPoint point;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathLineTo&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathLineTo&);

struct PathQuadCurveTo {
    FloatPoint controlPoint;
    FloatPoint endPoint;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathQuadCurveTo&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathQuadCurveTo&);

struct PathBezierCurveTo {
    FloatPoint controlPoint1;
    FloatPoint controlPoint2;
    FloatPoint endPoint;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathBezierCurveTo&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathBezierCurveTo&);

struct PathArcTo {
    FloatPoint controlPoint1;
    FloatPoint controlPoint2;
    float radius;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathArcTo&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathArcTo&);

struct PathArc {
    FloatPoint center;
    float radius;
    float startAngle;
    float endAngle;
    RotationDirection direction;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathArc&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathArc&);

// A stroked arc with its stroke color and thickness, for batched arc strokes over
// IPC. Every field is a 32-bit value with no padding and no invalid bit patterns,
// so a span of these can be sent as raw bytes.
struct PathArcColorThickness {
    FloatPoint center;
    float radius;
    float startAngle;
    float endAngle;
    PackedColor::RGBA color;
    float thickness;
    uint32_t isClockwise; // Non-zero for RotationDirection::Clockwise.

    PathArc arc() const { return { center, radius, startAngle, endAngle, isClockwise ? RotationDirection::Clockwise : RotationDirection::Counterclockwise }; }

    bool operator==(const PathArcColorThickness&) const = default;
};

static_assert(sizeof(PathArcColorThickness) == 8 * sizeof(float));

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathArcColorThickness&);

struct PathClosedArc {
    PathArc arc;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathClosedArc&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathClosedArc&);

struct PathEllipse {
    FloatPoint center;
    float radiusX;
    float radiusY;
    float rotation;
    float startAngle;
    float endAngle;
    RotationDirection direction;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathEllipse&) const = default;

    PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathEllipse&);

struct PathEllipseInRect {
    FloatRect rect;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathEllipseInRect&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathEllipseInRect&);

struct PathRect {
    FloatRect rect;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathRect&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathRect&);

struct PathRoundedRect {
    enum class Strategy : uint8_t {
        PreferNative,
        PreferBezier
    };

    FloatRoundedRect roundedRect;
    Strategy strategy;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathRoundedRect&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathRoundedRect&);

struct PathContinuousRoundedRect {
    FloatRect rect;
    float cornerWidth;
    float cornerHeight;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathContinuousRoundedRect&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathContinuousRoundedRect&);

struct PathDataLine {
    PathDataLine(FloatPoint start, FloatPoint end)
        : m_values { { start.x(), start.y(), end.x(), end.y() } }
    {
    }
    PathDataLine(std::span<const float, 4> values)
        : m_values { values[0], values[1], values[2], values[3] }
    {
    }

    FloatPoint start() const { return { m_values[0], m_values[1] }; }
    void setStart(FloatPoint p) { m_values[0] = p.x(); m_values[1] = p.y(); }
    // Swift takes an end() to be a sequence's iterator.
    FloatPoint end() const SWIFT_RETURNS_INDEPENDENT_VALUE SWIFT_NAME(endPoint()) { return { m_values[2], m_values[3] }; }
    void setEnd(FloatPoint p) { m_values[2] = p.x(); m_values[3] = p.y(); }
    std::span<const float, 4> span() const LIFETIME_BOUND { return m_values; }
    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathDataLine&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
private:
    std::array<float, 4> m_values { };
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathDataLine&);

struct PathDataLineColorThickness {
    PathDataLine line;
    PackedColor::RGBA color;
    float thickness;

    bool operator==(const PathDataLineColorThickness&) const = default;
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathDataLineColorThickness&);

struct PathDataQuadCurve {
    FloatPoint start;
    FloatPoint controlPoint;
    FloatPoint endPoint;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathDataQuadCurve&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathDataQuadCurve&);

struct PathDataBezierCurve {
    FloatPoint start;
    FloatPoint controlPoint1;
    FloatPoint controlPoint2;
    FloatPoint endPoint;

    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathDataBezierCurve&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathDataBezierCurve&);

struct PathDataArc {
    FloatPoint start;
    FloatPoint controlPoint1;
    FloatPoint controlPoint2;
    float radius;

    static constexpr bool canApplyElements = false;
    static constexpr bool canTransform = false;

    bool operator==(const PathDataArc&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathDataArc&);

struct PathCloseSubpath {
    static constexpr bool canApplyElements = true;
    static constexpr bool canTransform = true;

    bool operator==(const PathCloseSubpath&) const = default;

    NODELETE PathEndPoint calculatedEndPoint(FloatPoint currentPoint, FloatPoint lastMoveToPoint) const;
    NODELETE FloatPoint calculateEndPoint(const FloatPoint& currentPoint, FloatPoint& lastMoveToPoint) const { auto result = calculatedEndPoint(currentPoint, lastMoveToPoint); lastMoveToPoint = result.lastMoveToPoint; return result.endPoint; }
    NODELETE std::optional<FloatPoint> tryGetEndPointWithoutContext() const;

    NODELETE FloatRect extendedFastBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;
    NODELETE void extendFastBoundingRect(const FloatPoint& currentPoint, const FloatPoint& lastMoveToPoint, FloatRect& boundingRect) const { boundingRect = extendedFastBoundingRect(currentPoint, lastMoveToPoint, boundingRect); }
    NODELETE FloatRect extendedBoundingRect(FloatPoint currentPoint, FloatPoint lastMoveToPoint, FloatRect boundingRect) const;

    void applyElements(NOESCAPE const PathElementApplier&) const;

    NODELETE void transform(AffineTransform);
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const PathCloseSubpath&);

} // namespace WebCore
