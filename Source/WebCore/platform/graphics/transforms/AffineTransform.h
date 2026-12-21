/*
 * Copyright (C) 2005-2016 Apple Inc. All rights reserved.
 * Copyright (C) 2014 Google Inc. All rights reserved.
 *               2010 Dirk Schulze <krit@webkit.org>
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

#include <WebCore/CompositeOperation.h>
#include <WebCore/FloatConversion.h>
#include <WebCore/FloatPoint.h>
#include <WebCore/FloatSize.h>
#include <array>
#include <optional>
#include <span>
#include <wtf/Compiler.h>
#include <wtf/Forward.h>
#include <wtf/TZoneMalloc.h>

#if USE(CG)
typedef struct CGAffineTransform CGAffineTransform;
#endif

#if USE(SKIA)
class SkMatrix;
#endif

namespace WTF {
class TextStream;
}

namespace WebCore {

class FloatPoint;
class FloatQuad;
class FloatRect;
class FloatSize;
class IntPoint;
class IntSize;
class IntRect;
class Region;
class TransformationMatrix;

class AffineTransform {
    WTF_MAKE_TZONE_ALLOCATED(AffineTransform);
public:
    constexpr AffineTransform();
    constexpr AffineTransform(double a, double b, double c, double d, double e, double f);
    constexpr AffineTransform(std::span<const double, 6>);

#if USE(CG)
    NODELETE WEBCORE_EXPORT AffineTransform(const CGAffineTransform&);
#endif

#if USE(SKIA)
    WEBCORE_EXPORT AffineTransform(const SkMatrix&);
#endif

    NODELETE void setMatrix(double a, double b, double c, double d, double e, double f);

    // FIXME: Move callers to the by-value map() below, then remove this forwarder.
    void map(double x, double y, double& x2, double& y2) const
    {
        auto result = map(x, y);
        x2 = result[0];
        y2 = result[1];
    }
    // FIXME: Remove this alias once Swift can spell a C++ class template specialization.
    using Vector2D = std::array<double, 2>;
    NODELETE WEBCORE_EXPORT Vector2D map(double x, double y) const;

    // Rounds the mapped point to the nearest integer value.
    WEBCORE_EXPORT IntPoint mapPoint(IntPoint) const;

    NODELETE WEBCORE_EXPORT FloatPoint mapPoint(FloatPoint) const;

    WEBCORE_EXPORT IntSize mapSize(IntSize) const;

    WEBCORE_EXPORT FloatSize mapSize(FloatSize) const;

    // Rounds the resulting mapped rectangle out. This is helpful for bounding
    // box computations but may not be what is wanted in other contexts.
    WEBCORE_EXPORT IntRect mapRect(IntRect) const;

    NODELETE WEBCORE_EXPORT FloatRect mapRect(FloatRect) const;
    NODELETE WEBCORE_EXPORT FloatQuad mapQuad(FloatQuad) const;

    WEBCORE_EXPORT Region mapRegion(const Region&) const;

    NODELETE WEBCORE_EXPORT bool isIdentity() const;

    double a() const { return m_transform[0]; }
    void setA(double a) { m_transform[0] = a; }
    double b() const { return m_transform[1]; }
    void setB(double b) { m_transform[1] = b; }
    double c() const { return m_transform[2]; }
    void setC(double c) { m_transform[2] = c; }
    double d() const { return m_transform[3]; }
    void setD(double d) { m_transform[3] = d; }
    double e() const { return m_transform[4]; }
    void setE(double e) { m_transform[4] = e; }
    double f() const { return m_transform[5]; }
    void setF(double f) { m_transform[5] = f; }

    NODELETE WEBCORE_EXPORT void makeIdentity();

    // FIXME: Each member returning *this forwards to its InPlace form; remove these once callers use the InPlace forms.
    AffineTransform& multiply(AffineTransform other) { multiplyInPlace(other); return *this; }
    NODELETE WEBCORE_EXPORT void multiplyInPlace(AffineTransform other);
    AffineTransform& scale(double s) { scaleInPlace(s); return *this; }
    NODELETE WEBCORE_EXPORT void scaleInPlace(double s);
    AffineTransform& scale(double sx, double sy) { scaleInPlace(sx, sy); return *this; }
    NODELETE WEBCORE_EXPORT void scaleInPlace(double sx, double sy);
    AffineTransform& scaleNonUniform(double sx, double sy) { scaleNonUniformInPlace(sx, sy); return *this; } // Same as scale(sx, sy).
    NODELETE WEBCORE_EXPORT void scaleNonUniformInPlace(double sx, double sy);
    AffineTransform& scale(FloatSize s) { scaleInPlace(s); return *this; }
    NODELETE WEBCORE_EXPORT void scaleInPlace(FloatSize);
    AffineTransform& rotate(double a) { rotateInPlace(a); return *this; }
    WEBCORE_EXPORT void rotateInPlace(double a);
    AffineTransform& rotateRadians(double a) { rotateRadiansInPlace(a); return *this; }
    WEBCORE_EXPORT void rotateRadiansInPlace(double a);
    AffineTransform& rotateFromVector(double x, double y) { rotateFromVectorInPlace(x, y); return *this; }
    WEBCORE_EXPORT void rotateFromVectorInPlace(double x, double y);
    AffineTransform& translate(double tx, double ty) { translateInPlace(tx, ty); return *this; }
    NODELETE WEBCORE_EXPORT void translateInPlace(double tx, double ty);
    AffineTransform& translate(FloatPoint t) { translateInPlace(t); return *this; }
    NODELETE WEBCORE_EXPORT void translateInPlace(FloatPoint);
    AffineTransform& translate(FloatSize t) { translateInPlace(t); return *this; }
    NODELETE WEBCORE_EXPORT void translateInPlace(FloatSize);
    AffineTransform& shear(double sx, double sy) { shearInPlace(sx, sy); return *this; }
    NODELETE WEBCORE_EXPORT void shearInPlace(double sx, double sy);
    AffineTransform& flipX() { flipXInPlace(); return *this; }
    NODELETE WEBCORE_EXPORT void flipXInPlace();
    AffineTransform& flipY() { flipYInPlace(); return *this; }
    NODELETE WEBCORE_EXPORT void flipYInPlace();
    AffineTransform& skew(double angleX, double angleY) { skewInPlace(angleX, angleY); return *this; }
    WEBCORE_EXPORT void skewInPlace(double angleX, double angleY);
    AffineTransform& skewX(double angle) { skewXInPlace(angle); return *this; }
    WEBCORE_EXPORT void skewXInPlace(double angle);
    AffineTransform& skewY(double angle) { skewYInPlace(angle); return *this; }
    WEBCORE_EXPORT void skewYInPlace(double angle);

    // These functions get the length of an axis-aligned unit vector
    // once it has been mapped through the transform
    WEBCORE_EXPORT double xScale() const;
    WEBCORE_EXPORT double yScale() const;

    NODELETE WEBCORE_EXPORT bool isInvertible() const; // If you call this, you're probably doing it wrong.
    NODELETE WEBCORE_EXPORT std::optional<AffineTransform> inverse() const;

    WEBCORE_EXPORT void blend(AffineTransform from, double progress, CompositeOperation = CompositeOperation::Replace);

    NODELETE WEBCORE_EXPORT TransformationMatrix toTransformationMatrix() const;

    bool isIdentityOrTranslation() const
    {
        return m_transform[0] == 1 && m_transform[1] == 0 && m_transform[2] == 0 && m_transform[3] == 1;
    }
    
    bool isIdentityOrTranslationOrFlipped() const
    {
        return m_transform[0] == 1 && m_transform[1] == 0 && m_transform[2] == 0 && (m_transform[3] == 1 || m_transform[3] == -1);
    }
    
    bool isRotateOrShear() const
    {
        return m_transform[1] || m_transform[2];
    }

    bool preservesAxisAlignment() const
    {
        return (m_transform[1] == 0 && m_transform[2] == 0) || (m_transform[0] == 0 && m_transform[3] == 0);
    }

    bool isEssentiallyEqualToAsFloats(const AffineTransform& m2) const
    {
        return WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[0]), narrowPrecisionToFloat(m2.m_transform[0]))
            && WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[1]), narrowPrecisionToFloat(m2.m_transform[1]))
            && WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[2]), narrowPrecisionToFloat(m2.m_transform[2]))
            && WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[3]), narrowPrecisionToFloat(m2.m_transform[3]))
            && WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[4]), narrowPrecisionToFloat(m2.m_transform[4]))
            && WTF::areEssentiallyEqual(narrowPrecisionToFloat(m_transform[5]), narrowPrecisionToFloat(m2.m_transform[5]));
    }

    friend bool operator==(const AffineTransform&, const AffineTransform&) = default;

    // *this = *this * t (i.e., a multRight)
    AffineTransform& operator*=(const AffineTransform& t)
    {
        return multiply(t);
    }
    
    // result = *this * t (i.e., a multRight)
    AffineTransform operator*(const AffineTransform& t) const
    {
        AffineTransform result = *this;
        result *= t;
        return result;
    }

#if USE(CG)
    NODELETE WEBCORE_EXPORT operator CGAffineTransform() const;
#endif

#if USE(SKIA)
    WEBCORE_EXPORT operator SkMatrix() const;
#endif

    constexpr std::span<const double, 6> span() const LIFETIME_BOUND;

    static AffineTransform makeTranslation(FloatSize delta)
    {
        return AffineTransform(1, 0, 0, 1, delta.width(), delta.height());
    }

    static AffineTransform makeScale(FloatSize scale)
    {
        return AffineTransform(scale.width(), 0, 0, scale.height(), 0, 0);
    }

    WEBCORE_EXPORT static AffineTransform makeRotation(double angleInDegrees, FloatPoint center);
    WEBCORE_EXPORT static AffineTransform makeRotation(double angleInDegrees);

    // decompose the matrix into its component parts
    typedef struct {
        double scaleX, scaleY;
        double angle;
        double remainderA, remainderB, remainderC, remainderD;
        double translateX, translateY;
    } DecomposedType;
    
    // FIXME: Move callers to decomposed(), then remove this forwarder.
    bool decompose(DecomposedType& decomp) const
    {
        decomp = decomposed();
        return true;
    }
    WEBCORE_EXPORT DecomposedType decomposed() const;
    WEBCORE_EXPORT void recompose(DecomposedType);

private:
    std::array<double, 6> m_transform;
};

WEBCORE_EXPORT WTF::TextStream& operator<<(WTF::TextStream&, const AffineTransform&);

constexpr AffineTransform::AffineTransform()
    : m_transform { { 1, 0, 0, 1, 0, 0 } }
{
}

constexpr AffineTransform::AffineTransform(double a, double b, double c, double d, double e, double f)
    : m_transform { { a, b, c, d, e, f } }
{
}

constexpr AffineTransform::AffineTransform(std::span<const double, 6> transform)
    : m_transform { transform[0], transform[1], transform[2], transform[3], transform[4], transform[5] }
{
}

constexpr std::span<const double, 6> AffineTransform::span() const LIFETIME_BOUND
{
    return m_transform;
}

static constexpr inline AffineTransform identity;

}

// FIXME: Declare this in namespace WebCore, with the Swift body in an extension of WebCore.
NODELETE WEBCORE_EXPORT WebCore::AffineTransform makeMapBetweenRects(WebCore::FloatRect source, WebCore::FloatRect dest);

namespace WebCore {
using ::makeMapBetweenRects;
}
