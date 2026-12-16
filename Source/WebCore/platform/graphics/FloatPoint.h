/*
 * Copyright (C) 2004-2016 Apple Inc. All rights reserved.
 * Copyright (C) 2005 Nokia. All rights reserved.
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

#include <WebCore/DoublePoint.h>
#include <WebCore/FloatSize.h>
#include <WebCore/IntPoint.h>
#include <wtf/Hasher.h>
#include <wtf/MathExtras.h>
#include <wtf/TZoneMalloc.h>

#if USE(CG)
typedef struct CGPoint CGPoint;
#endif

#if PLATFORM(MAC)
typedef struct CGPoint NSPoint;
#endif // PLATFORM(MAC)

namespace WTF {
class TextStream;
}

namespace WebCore {

class AffineTransform;
class TransformationMatrix;
class IntSize;
class FloatRect;

class FloatPoint {
    WTF_MAKE_TZONE_ALLOCATED(FloatPoint);
public:
    constexpr FloatPoint() = default;
    constexpr FloatPoint(float x, float y) : m_x(x), m_y(y) { }
    NODELETE WEBCORE_EXPORT FloatPoint(IntPoint);
    explicit FloatPoint(FloatSize size)
        : m_x(size.width()), m_y(size.height()) { }
    explicit FloatPoint(DoublePoint point)
        : m_x(static_cast<float>(point.x())), m_y(static_cast<float>(point.y())) { }

    static constexpr FloatPoint zero() { return FloatPoint(); }
    constexpr bool isZero() const { return !m_x && !m_y; }

    NODELETE WEBCORE_EXPORT static FloatPoint narrowPrecision(double x, double y);

    constexpr float x() const { return m_x; }
    constexpr float y() const { return m_y; }

    void setX(float x) { m_x = x; }
    void setY(float y) { m_y = y; }

    void set(float x, float y)
    {
        m_x = x;
        m_y = y;
    }

    void move(float dx, float dy)
    {
        m_x += dx;
        m_y += dy;
    }

    void move(IntSize a)
    {
        m_x += a.width();
        m_y += a.height();
    }

    void move(FloatSize a)
    {
        m_x += a.width();
        m_y += a.height();
    }

    void moveBy(IntPoint a)
    {
        m_x += a.x();
        m_y += a.y();
    }

    void moveBy(FloatPoint a)
    {
        m_x += a.x();
        m_y += a.y();
    }

    void scale(float scale)
    {
        m_x *= scale;
        m_y *= scale;
    }

    void scale(float scaleX, float scaleY)
    {
        m_x *= scaleX;
        m_y *= scaleY;
    }

    constexpr FloatPoint scaled(float scale) const
    {
        return { m_x * scale, m_y * scale };
    }

    constexpr FloatPoint scaled(float scaleX, float scaleY) const
    {
        return { m_x * scaleX, m_y * scaleY };
    }

    void rotate(double angleInRadians, FloatPoint aboutPoint);

    NODELETE WEBCORE_EXPORT void normalize();

    constexpr float dot(FloatPoint a) const
    {
        return m_x * a.x() + m_y * a.y();
    }

    // The z component of the 3D cross product of the two points taken as vectors in the z = 0 plane.
    constexpr float cross(FloatPoint a) const
    {
        return m_x * a.y() - m_y * a.x();
    }

    NODELETE WEBCORE_EXPORT float slopeAngleRadians() const;

    float length() const
    {
        return std::hypot(m_x, m_y);
    }

    constexpr float lengthSquared() const
    {
        return m_x * m_x + m_y * m_y;
    }

    NODELETE WEBCORE_EXPORT FloatPoint constrainedBetween(FloatPoint min, FloatPoint max) const;
    
    NODELETE WEBCORE_EXPORT FloatPoint constrainedWithin(FloatRect) const;

    constexpr FloatPoint shrunkTo(FloatPoint other) const
    {
        return { std::min(m_x, other.m_x), std::min(m_y, other.m_y) };
    }

    constexpr FloatPoint expandedTo(FloatPoint other) const
    {
        return { std::max(m_x, other.m_x), std::max(m_y, other.m_y) };
    }

    constexpr FloatPoint transposedPoint() const
    {
        return { m_y, m_x };
    }

    FloatPoint scaledBy(float scale) const
    {
        return FloatPoint(m_x * scale, m_y * scale);
    }

#if USE(CG)
    NODELETE WEBCORE_EXPORT FloatPoint(const CGPoint&);
    NODELETE WEBCORE_EXPORT operator CGPoint() const;
#endif

#if PLATFORM(WIN)
    NODELETE WEBCORE_EXPORT FloatPoint(const POINT&);
#endif

    NODELETE WEBCORE_EXPORT FloatPoint matrixTransform(TransformationMatrix) const;
    NODELETE WEBCORE_EXPORT FloatPoint matrixTransform(AffineTransform) const;

    static constexpr FloatPoint nanPoint();
    constexpr bool isNaN() const;

    bool isFinite() const { return std::isfinite(m_x) && std::isfinite(m_y); }

    WEBCORE_EXPORT String toJSONString() const;
    WEBCORE_EXPORT Ref<JSON::Object> toJSONObject() const;

    operator DoublePoint() const { return { m_x, m_y }; }

    friend bool operator==(FloatPoint, FloatPoint) = default;

private:
    float m_x { 0 };
    float m_y { 0 };
};

inline FloatPoint& operator+=(FloatPoint& a, FloatSize b)
{
    a.move(b.width(), b.height());
    return a;
}

inline FloatPoint& operator+=(FloatPoint& a, FloatPoint b)
{
    a.move(b.x(), b.y());
    return a;
}

inline FloatPoint& operator-=(FloatPoint& a, FloatSize b)
{
    a.move(-b.width(), -b.height());
    return a;
}

constexpr FloatPoint operator+(FloatPoint a, FloatSize b)
{
    return FloatPoint(a.x() + b.width(), a.y() + b.height());
}

constexpr FloatPoint operator+(FloatPoint a, FloatPoint b)
{
    return FloatPoint(a.x() + b.x(), a.y() + b.y());
}

constexpr FloatSize operator-(FloatPoint a, FloatPoint b)
{
    return FloatSize(a.x() - b.x(), a.y() - b.y());
}

constexpr FloatPoint operator-(FloatPoint a, FloatSize b)
{
    return FloatPoint(a.x() - b.width(), a.y() - b.height());
}

constexpr FloatPoint operator-(FloatPoint a)
{
    return FloatPoint(-a.x(), -a.y());
}

constexpr float operator*(FloatPoint a, FloatPoint b)
{
    // dot product
    return a.dot(b);
}

inline void FloatPoint::rotate(double angleInRadians, FloatPoint aboutPoint = { })
{
    auto sinAngle = sin(angleInRadians);
    auto cosAngle = cos(angleInRadians);
    m_x -= aboutPoint.x();
    m_y -= aboutPoint.y();
    auto newX = m_x * cosAngle - m_y * sinAngle + aboutPoint.x();
    m_y = m_x * sinAngle + m_y * cosAngle + aboutPoint.y();
    m_x = newX;
}

inline IntSize flooredIntSize(FloatPoint p)
{
    return IntSize(clampTo<int>(floorf(p.x())), clampTo<int>(floorf(p.y())));
}

#if USE(CG)
inline IntPoint roundedIntPoint(const CGPoint& p)
{
    return IntPoint(clampTo<int>(roundf(p.x)), clampTo<int>(roundf(p.y)));
}
#endif

inline IntPoint roundedIntPoint(FloatPoint p)
{
    return IntPoint(clampTo<int>(roundf(p.x())), clampTo<int>(roundf(p.y())));
}

inline IntPoint flooredIntPoint(FloatPoint p)
{
    return IntPoint(clampTo<int>(floorf(p.x())), clampTo<int>(floorf(p.y())));
}

inline IntPoint ceiledIntPoint(FloatPoint p)
{
    return IntPoint(clampTo<int>(ceilf(p.x())), clampTo<int>(ceilf(p.y())));
}

inline FloatPoint floorPointToDevicePixels(FloatPoint p, float deviceScaleFactor)
{
    return FloatPoint(floorf(p.x() * deviceScaleFactor)  / deviceScaleFactor, floorf(p.y() * deviceScaleFactor)  / deviceScaleFactor);
}

inline FloatPoint ceilPointToDevicePixels(FloatPoint p, float deviceScaleFactor)
{
    return FloatPoint(ceilf(p.x() * deviceScaleFactor)  / deviceScaleFactor, ceilf(p.y() * deviceScaleFactor)  / deviceScaleFactor);
}

inline FloatSize toFloatSize(FloatPoint a)
{
    return FloatSize(a.x(), a.y());
}

inline FloatPoint toFloatPoint(FloatSize a)
{
    return FloatPoint(a.width(), a.height());
}

inline bool areEssentiallyEqual(FloatPoint a, FloatPoint b)
{
    return WTF::areEssentiallyEqual(a.x(), b.x()) && WTF::areEssentiallyEqual(a.y(), b.y());
}

inline void add(Hasher& hasher, FloatPoint point)
{
    add(hasher, point.x(), point.y());
}

constexpr FloatPoint FloatPoint::nanPoint()
{
    return {
        std::numeric_limits<float>::quiet_NaN(),
        std::numeric_limits<float>::quiet_NaN()
    };
}

constexpr bool FloatPoint::isNaN() const
{
    return isNaNConstExpr(x());
}

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, FloatPoint);

}

namespace WTF {

template<typename Type> struct LogArgument;
template <>
struct LogArgument<WebCore::FloatPoint> {
    static String toString(const WebCore::FloatPoint& point)
    {
        return point.toJSONString();
    }
};

template<>
struct MarkableTraits<WebCore::FloatPoint> {
    constexpr static bool isEmptyValue(const WebCore::FloatPoint& point)
    {
        return point.isNaN();
    }

    constexpr static WebCore::FloatPoint emptyValue()
    {
        return WebCore::FloatPoint::nanPoint();
    }
};

} // namespace WTF
