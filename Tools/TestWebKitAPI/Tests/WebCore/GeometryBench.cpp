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

#include "config.h"

#include "Helpers/Test.h"
#include "TestPageHarness.h"
#include <WebCore/AffineTransform.h>
#include <WebCore/ContainerNodeInlines.h>
#include <WebCore/Document.h>
#include <WebCore/Element.h>
#include <WebCore/FloatLine.h>
#include <WebCore/FloatPoint.h>
#include <WebCore/FloatQuad.h>
#include <WebCore/FloatRect.h>
#include <WebCore/FloatRoundedRect.h>
#include <WebCore/FloatSize.h>
#include <WebCore/GeometryUtilities.h>
#include <WebCore/IntPoint.h>
#include <WebCore/IntRect.h>
#include <WebCore/IntSize.h>
#include <WebCore/LayoutRect.h>
#include <WebCore/LayoutRoundedRect.h>
#include <WebCore/LayoutUnit.h>
#include <WebCore/LocalFrameView.h>
#include <WebCore/RenderBox.h>
#include <WebCore/RenderObject.h>
#include <WebCore/RenderView.h>
#include <WebCore/TransformationMatrix.h>
#include <WebCore/UnitBezier.h>
#include <bit>
#include <cmath>
#include <cstdlib>
#include <limits>
#include <optional>
#include <string_view>
#include <vector>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>

#if USE(CA)
#include <QuartzCore/QuartzCore.h>
#endif

// Times the geometry value types whose bodies move from C++ to Swift (FloatRect, IntRect,
// LayoutRect, FloatQuad, FloatLine, the rounded rects, GeometryUtilities, UnitBezier, AffineTransform and
// TransformationMatrix), one test per shape. Every shape calls the production entry points and nothing else, so it
// measures the same thing before and after a body moves. Each test checks a checksum of one pass, on ARM64 only because
// rounding differs by CPU. With WEBKIT_RUN_BENCHMARKS=1 it also repeats the pass for about a second and prints
//     <Shape>: <ms> ms <n> MB/s checksum=<digest>
//
// TestWebKitAPI is C++ only and cannot call Swift. SwiftCallerGeometry therefore drives exported RenderBox and
// RenderObject entry points whose bodies are Swift (pixelSnappedAbsoluteClippedOverflowRect, localToAbsolute), and those
// bodies call the moved geometry from Swift.
//
// The reference checksums are those of an optimized build (__OPTIMIZE__), the values the shipped code computes. A shape whose
// unoptimized value differs in the last bits keeps that value under #else. This file is in the Xcode project and the CMake
// list, so both builds check them.

namespace TestWebKitAPI {

using namespace WebCore;

namespace {

constexpr unsigned passSize = 4096;
// Reference checksums of an optimized build, on ARM64: the values the shipped code computes.
constexpr uint64_t floatRectIntersectUniteChecksum = 0x787aab59df6256c3ull;
constexpr uint64_t enclosingIntRectChecksum = 0xfa26a548ecce7bb1ull;
constexpr uint64_t layoutRectOpsChecksum = 0x10aaf23d90f99951ull;
constexpr uint64_t roundedRectContainsChecksum = 0x7f3a892955a2f0acull;
constexpr uint64_t matrixMapRectChecksum = 0x1cb5b4d0e4638368ull;
#if defined(__OPTIMIZE__)
constexpr uint64_t matrixMutatorsChecksum = 0xff91437cbc0f6363ull;
#else
constexpr uint64_t matrixMutatorsChecksum = 0x9d1c5fdc028d5695ull;
#endif
constexpr uint64_t affineMapRectChecksum = 0x92c9538c33e4b28bull;
constexpr uint64_t unitBezierSolveChecksum = 0x96c1e19d8f915e3full;
constexpr uint64_t intRectEdgesChecksum = 0x54e118aa982d1defull;
constexpr uint64_t floatQuadTestsChecksum = 0x3e698f1f5f96f7eaull;
constexpr uint64_t floatLineOpsChecksum = 0xbee5205f037ba55eull;
constexpr uint64_t geometryUtilitiesOpsChecksum = 0xecb2d2b5c633d901ull;
#if defined(__OPTIMIZE__)
constexpr uint64_t decomposeBlendChecksum = 0xa9e4c98d61751adcull;
constexpr uint64_t affineMutatorsChecksum = 0xcffd185fed12a7d9ull;
#else
constexpr uint64_t decomposeBlendChecksum = 0x073c5d3cd240fc4cull;
constexpr uint64_t affineMutatorsChecksum = 0x0f1be181250c46c7ull;
#endif
constexpr uint64_t matrixInverseChecksum = 0xeb5ee22115bba478ull;
constexpr uint64_t projectQuadChecksum = 0xaa6af449268c4037ull;
#if defined(__OPTIMIZE__)
constexpr uint64_t geometryDistancesChecksum = 0x14cc4cbd792bd310ull;
#else
constexpr uint64_t geometryDistancesChecksum = 0xe1ea52344530634aull;
#endif
constexpr uint64_t unitBezierBisectionChecksum = 0x1017532cd308d01aull;
constexpr uint64_t caConversionChecksum = 0x33139e5064c419f2ull;
constexpr uint64_t swiftCallerGeometryChecksum = 0x33a6a5690d5f1c4dull;

class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }

    // A value in [low, high).
    double between(double low, double high)
    {
        m_state ^= m_state >> 12;
        m_state ^= m_state << 25;
        m_state ^= m_state >> 27;
        uint64_t bits = m_state * 2685821657736338717ull;
        return low + (high - low) * (static_cast<double>(bits >> 11) * 0x1p-53);
    }

    float real(float low, float high) { return static_cast<float>(between(low, high)); }
    // A multiple of 1/64, which LayoutUnit holds exactly.
    float layout(float low, float high) { return std::floor(real(low, high) * 64) / 64; }
    int integer(int low, int high) { return static_cast<int>(between(low, high)); }

private:
    uint64_t m_state;
};

struct Checksum {
    uint64_t value { 1469598103934665603ull };

    void add(uint64_t word)
    {
        for (unsigned i = 0; i < 8; ++i) {
            value ^= (word >> (8 * i)) & 0xff;
            value *= 1099511628211ull;
        }
    }

    void add(double number)
    {
        add(std::isnan(number) ? 0x7ff8000000000000ull : std::bit_cast<uint64_t>(number));
    }

    void add(float number) { add(static_cast<double>(number)); }
    void add(int number) { add(static_cast<uint64_t>(static_cast<int64_t>(number))); }
    void add(bool flag) { add(static_cast<uint64_t>(flag)); }
    void add(FloatPoint point) { add(point.x()); add(point.y()); }
    void add(FloatSize size) { add(size.width()); add(size.height()); }
    void add(FloatRect rect) { add(rect.location()); add(rect.size()); }
    void add(IntPoint point) { add(point.x()); add(point.y()); }
    void add(IntSize size) { add(size.width()); add(size.height()); }
    void add(IntRect rect) { add(rect.location()); add(rect.size()); }
    void add(LayoutRect rect) { add(rect.x().rawValue()); add(rect.y().rawValue()); add(rect.width().rawValue()); add(rect.height().rawValue()); }
    void add(const FloatQuad& quad) { add(quad.p1()); add(quad.p2()); add(quad.p3()); add(quad.p4()); }
    void add(const AffineTransform& transform) { add(transform.a()); add(transform.b()); add(transform.c()); add(transform.d()); add(transform.e()); add(transform.f()); }

    void add(const TransformationMatrix& matrix)
    {
        auto numbers = { matrix.m11(), matrix.m12(), matrix.m13(), matrix.m14(), matrix.m21(), matrix.m22(), matrix.m23(), matrix.m24(),
            matrix.m31(), matrix.m32(), matrix.m33(), matrix.m34(), matrix.m41(), matrix.m42(), matrix.m43(), matrix.m44() };
        for (double number : numbers)
            add(number);
    }

    void add(const TransformationMatrix::Decomposed4Type& decomposition)
    {
        auto numbers = { decomposition.scaleX, decomposition.scaleY, decomposition.scaleZ, decomposition.skewXY, decomposition.skewXZ, decomposition.skewYZ,
            decomposition.quaternion.x, decomposition.quaternion.y, decomposition.quaternion.z, decomposition.quaternion.w,
            decomposition.translateX, decomposition.translateY, decomposition.translateZ,
            decomposition.perspectiveX, decomposition.perspectiveY, decomposition.perspectiveZ, decomposition.perspectiveW };
        for (double number : numbers)
            add(number);
    }
};

bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string_view(value) != "0";
}

// Keeps the optimizer from dropping repeated passes under WEBKIT_RUN_BENCHMARKS=1.
volatile uint64_t benchmarkSink = 0;

// `pass` takes a Checksum* (null when only timing) and returns the number of operations it did. bytesPerOperation is a
// nominal size so MB/s stays readable across shapes.
template<typename Pass>
void runShape(ASCIILiteral name, uint64_t expectedChecksum, unsigned bytesPerOperation, Pass&& pass)
{
    Checksum checksum;
    pass(&checksum);
    SAFE_PRINTF("%s: checksum=%016llx\n", name, static_cast<unsigned long long>(checksum.value));
#if CPU(ARM64)
    EXPECT_EQ(checksum.value, expectedChecksum);
#else
    UNUSED_PARAM(expectedChecksum);
#endif

    if (!runsBenchmarks())
        return;

    uint64_t operations = 0;
    auto start = MonotonicTime::now();
    double seconds = 0;
    do {
        operations += pass(static_cast<Checksum*>(nullptr));
        seconds = (MonotonicTime::now() - start).seconds();
    } while (seconds < 1.0);

    Checksum lastPass;
    pass(&lastPass);
    EXPECT_EQ(lastPass.value, checksum.value);
    benchmarkSink = lastPass.value;
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, seconds * 1000, static_cast<double>(operations) * bytesPerOperation / seconds / 1e6, static_cast<unsigned long long>(checksum.value));
}

#define ADD(...) do { if (checksum) checksum->add(__VA_ARGS__); } while (0)

FloatRect randomFloatRect(Random& random)
{
    return FloatRect(random.real(-500, 500), random.real(-500, 500), random.real(-50, 300), random.real(-50, 300));
}

// Small values only, so intersect() and unite() cannot overflow int.
IntRect randomIntRect(Random& random)
{
    return IntRect(random.integer(-1000, 1000), random.integer(-1000, 1000), random.integer(-100, 600), random.integer(-100, 600));
}

LayoutRect randomLayoutRect(Random& random)
{
    return LayoutRect(FloatRect(random.layout(-500, 500), random.layout(-500, 500), random.layout(-50, 300), random.layout(-50, 300)));
}

FloatQuad randomQuad(Random& random)
{
    FloatQuad quad(randomFloatRect(random));
    quad.move(random.real(-20, 20), random.real(-20, 20));
    return FloatQuad(quad.p1(), FloatPoint(quad.p2().x() + random.real(-10, 10), quad.p2().y()), quad.p3(), FloatPoint(quad.p4().x(), quad.p4().y() + random.real(-10, 10)));
}

// A 2D affine transform close to a scale.
TransformationMatrix affineMatrix(Random& random)
{
    return TransformationMatrix(random.between(1, 2), random.between(-0.5, 0.5), random.between(-0.5, 0.5), random.between(1, 2),
        random.between(-100, 100), random.between(-100, 100));
}

// An invertible 3D transform with small perspective terms.
TransformationMatrix invertibleMatrix(Random& random)
{
    auto diagonal = [&] {
        return (random.between(0, 1) < 0.5 ? -1 : 1) * random.between(3, 5);
    };
    double m11 = diagonal();
    double m12 = random.between(-1, 1);
    double m13 = random.between(-1, 1);
    double m14 = random.between(-0.01, 0.01);
    double m21 = random.between(-1, 1);
    double m22 = diagonal();
    double m23 = random.between(-1, 1);
    double m24 = random.between(-0.01, 0.01);
    double m31 = random.between(-1, 1);
    double m32 = random.between(-1, 1);
    double m33 = diagonal();
    double m34 = random.between(-0.01, 0.01);
    return TransformationMatrix(m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34,
        random.between(-100, 100), random.between(-100, 100), random.between(-100, 100), 1);
}

AffineTransform randomAffine(Random& random)
{
    return AffineTransform(random.between(0.5, 2), random.between(-0.5, 0.5), random.between(-0.5, 0.5), random.between(0.5, 2),
        random.between(-100, 100), random.between(-100, 100));
}

AffineTransform randomAffineFrom(const TransformationMatrix& matrix)
{
    return AffineTransform(matrix.a(), matrix.b(), matrix.c(), matrix.d(), matrix.e(), matrix.f());
}

} // namespace

// FloatRect::intersect(), unite(), intersects(), contains(), uniteEvenIfEmpty(), uniteIfNonZero(), extend() and normalizeRect().
TEST(GeometryBench, FloatRectIntersectUnite)
{
    Random random(0x1001);
    std::vector<FloatRect> rects;
    for (unsigned i = 0; i < passSize * 2; ++i)
        rects.push_back(randomFloatRect(random));

    runShape("FloatRectIntersectUnite"_s, floatRectIntersectUniteChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            FloatRect a = rects[2 * i];
            FloatRect b = rects[2 * i + 1];
            FloatRect intersection = a;
            intersection.intersect(b);
            FloatRect united = a;
            united.unite(b);
            FloatRect evenIfEmpty = a;
            evenIfEmpty.uniteEvenIfEmpty(b);
            FloatRect ifNonZero = a;
            ifNonZero.uniteIfNonZero(b);
            FloatRect extended = a;
            extended.extend(b.center());
            ADD(intersection);
            ADD(united);
            ADD(evenIfEmpty);
            ADD(ifNonZero);
            ADD(extended);
            ADD(normalizeRect(b));
            ADD(a.intersects(b));
            ADD(a.contains(b));
            ADD(a.contains(b.center()));
        }
        return passSize * 9;
    });
}

// enclosingIntRect(FloatRect), enclosingIntRectPreservingEmptyRects(), roundedIntRect(), encloseRectToDevicePixels(), IntRect(FloatRect).
TEST(GeometryBench, EnclosingIntRect)
{
    Random random(0x1002);
    std::vector<FloatRect> rects;
    for (unsigned i = 0; i < passSize; ++i)
        rects.push_back(randomFloatRect(random));

    runShape("EnclosingIntRect"_s, enclosingIntRectChecksum, 32, [&](Checksum* checksum) {
        for (auto& rect : rects) {
            ADD(enclosingIntRect(rect));
            ADD(enclosingIntRectPreservingEmptyRects(rect));
            ADD(roundedIntRect(rect));
            ADD(encloseRectToDevicePixels(rect, 2));
            ADD(IntRect(rect));
            ADD(enclosingIntRect(LayoutRect(rect)));
            ADD(enclosingLayoutRect(rect));
        }
        return rects.size() * 7;
    });
}

// LayoutRect::intersect(), unite(), uniteEvenIfEmpty(), uniteIfNonZero(), intersects(), contains(), edgeInclusiveIntersect(),
// scale(), expandToInfiniteX/Y() and makeRenderable().
TEST(GeometryBench, LayoutRectOps)
{
    Random random(0x1003);
    std::vector<LayoutRect> rects;
    for (unsigned i = 0; i < passSize * 2; ++i)
        rects.push_back(randomLayoutRect(random));

    runShape("LayoutRectOps"_s, layoutRectOpsChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            LayoutRect a = rects[2 * i];
            LayoutRect b = rects[2 * i + 1];
            LayoutRect intersection = a;
            intersection.intersect(b);
            LayoutRect united = a;
            united.unite(b);
            LayoutRect evenIfEmpty = a;
            evenIfEmpty.uniteEvenIfEmpty(b);
            LayoutRect ifNonZero = a;
            ifNonZero.uniteIfNonZero(b);
            LayoutRect inclusive = a;
            bool inclusiveResult = inclusive.edgeInclusiveIntersect(b);
            LayoutRect scaled = a;
            scaled.scale(1.5f);
            LayoutRect infiniteX = a;
            infiniteX.expandToInfiniteX();
            LayoutRect infiniteY = b;
            infiniteY.expandToInfiniteY();
            infiniteX.makeRenderable();
            ADD(intersection);
            ADD(united);
            ADD(evenIfEmpty);
            ADD(ifNonZero);
            ADD(inclusive);
            ADD(inclusiveResult);
            ADD(scaled);
            ADD(infiniteX);
            ADD(infiniteY);
            ADD(a.intersects(b));
            ADD(a.contains(b));
        }
        return passSize * 11;
    });
}

// LayoutRoundedRect::contains() and the FloatRoundedRect constructors.
TEST(GeometryBench, RoundedRectContains)
{
    Random random(0x1004);
    std::vector<LayoutRoundedRect> rounded;
    std::vector<LayoutRect> probes;
    for (unsigned i = 0; i < 256; ++i) {
        LayoutRect rect(FloatRect(random.layout(-100, 100), random.layout(-100, 100), random.layout(40, 300), random.layout(40, 300)));
        auto radius = [&] {
            return LayoutSize(LayoutUnit(random.layout(0, 30)), LayoutUnit(random.layout(0, 30)));
        };
        rounded.push_back(LayoutRoundedRect(rect, radius(), radius(), radius(), radius()));
    }
    for (unsigned i = 0; i < passSize; ++i)
        probes.push_back(LayoutRect(FloatRect(random.layout(-120, 380), random.layout(-120, 380), random.layout(0, 60), random.layout(0, 60))));

    runShape("RoundedRectContains"_s, roundedRectContainsChecksum, 48, [&](Checksum* checksum) {
        for (unsigned i = 0; i < probes.size(); ++i)
            ADD(rounded[i % rounded.size()].contains(probes[i]));
        for (auto& roundedRect : rounded) {
            FloatRoundedRect floatRounded(FloatRect(roundedRect.rect()), FloatSize(3, 4), FloatSize(5, 6), FloatSize(7, 8), FloatSize(9, 10));
            ADD(floatRounded.rect());
        }
        return probes.size() + rounded.size();
    });
}

// TransformationMatrix::mapRect(FloatRect), mapRect(IntRect), mapPoint(), mapQuad() and clampedBoundsOfProjectedQuad().
TEST(GeometryBench, MatrixMapRect)
{
    Random random(0x1005);
    std::vector<TransformationMatrix> matrices;
    std::vector<FloatRect> rects;
    std::vector<FloatQuad> quads;
    for (unsigned i = 0; i < passSize; ++i) {
        matrices.push_back(i % 2 ? invertibleMatrix(random) : affineMatrix(random));
        rects.push_back(randomFloatRect(random));
        quads.push_back(randomQuad(random));
    }

    runShape("MatrixMapRect"_s, matrixMapRectChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            ADD(matrices[i].mapRect(rects[i]));
            ADD(matrices[i].mapRect(enclosingIntRect(rects[i])));
            ADD(matrices[i].mapPoint(rects[i].center()));
            ADD(matrices[i].mapQuad(quads[i]));
            if (i % 2)
                ADD(matrices[i].clampedBoundsOfProjectedQuad(quads[i]));
        }
        return passSize * 4 + passSize / 2;
    });
}

// The TransformationMatrix mutators that are moving: multiply(), scale*(), rotate*(), translate*(), skew(), flip*(),
// applyPerspective(), zoom(), rectToRect(), makeAffine(), flatten().
TEST(GeometryBench, MatrixMutators)
{
    Random random(0x1006);
    std::vector<TransformationMatrix> matrices;
    std::vector<double> parameters;
    for (unsigned i = 0; i < passSize; ++i) {
        matrices.push_back(invertibleMatrix(random));
        for (unsigned j = 0; j < 4; ++j)
            parameters.push_back(random.between(-3, 3));
    }

    runShape("MatrixMutators"_s, matrixMutatorsChecksum, 128, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            const double* p = &parameters[4 * i];
            TransformationMatrix m = matrices[i];
            m.multiply(matrices[(i + 1) % passSize]);
            m.scale(1 + std::abs(p[0]) / 8);
            m.scaleNonUniform(1 + std::abs(p[1]) / 8, 1 + std::abs(p[2]) / 8);
            m.scale3d(1 + std::abs(p[3]) / 8, 1.25, 0.75);
            m.rotate(p[0] * 20);
            m.rotateRadians(p[1] / 4);
            m.rotate3d(p[0], p[1], p[2]);
            m.translate(p[0], p[1]);
            m.translate3d(p[1], p[2], p[3]);
            m.translateRight3d(p[2], p[3], p[0]);
            m.skew(p[0], p[1]);
            m.flipX();
            m.flipY();
            m.applyPerspective(500 + std::abs(p[3]) * 100);
            m.zoom(1.5);
            ADD(m);
            ADD(TransformationMatrix::rectToRect(FloatRect(0, 0, 100, 50), FloatRect(static_cast<float>(p[0]), static_cast<float>(p[1]), 200, 120)));
            TransformationMatrix flattened = m;
            flattened.flatten();
            ADD(flattened);
            flattened.makeAffine();
            ADD(flattened);
        }
        return passSize * 18;
    });
}

// AffineTransform::mapRect(FloatRect), mapRect(IntRect), mapPoint(), mapSize(), mapQuad() and makeMapBetweenRects().
TEST(GeometryBench, AffineMapRect)
{
    Random random(0x1007);
    std::vector<AffineTransform> transforms;
    std::vector<FloatRect> rects;
    std::vector<FloatQuad> quads;
    for (unsigned i = 0; i < passSize; ++i) {
        transforms.push_back(randomAffine(random));
        rects.push_back(randomFloatRect(random));
        quads.push_back(randomQuad(random));
    }

    runShape("AffineMapRect"_s, affineMapRectChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            ADD(transforms[i].mapRect(rects[i]));
            ADD(transforms[i].mapRect(enclosingIntRect(rects[i])));
            ADD(transforms[i].mapPoint(rects[i].center()));
            ADD(transforms[i].mapPoint(roundedIntRect(rects[i]).location()));
            ADD(transforms[i].mapSize(rects[i].size()));
            ADD(transforms[i].mapQuad(quads[i]));
            ADD(makeMapBetweenRects(rects[i], rects[(i + 1) % passSize]));
        }
        return passSize * 7;
    });
}

// UnitBezier::solve() for cubic-bezier, ease and linear curves, including times outside [0, 1].
TEST(GeometryBench, UnitBezierSolve)
{
    Random random(0x1008);
    std::vector<UnitBezier> curves;
    std::vector<double> times;
    for (unsigned i = 0; i < 64; ++i)
        curves.push_back(UnitBezier(random.between(0, 1), random.between(-1, 2), random.between(0, 1), random.between(-1, 2)));
    curves.push_back(UnitBezier(0.25, 0.1, 0.25, 1)); // ease
    curves.push_back(UnitBezier(0, 0, 1, 1)); // linear
    for (unsigned i = 0; i < passSize; ++i)
        times.push_back(random.between(-0.25, 1.25));

    runShape("UnitBezierSolve"_s, unitBezierSolveChecksum, 16, [&](Checksum* checksum) {
        for (auto& curve : curves) {
            for (double time : times)
                ADD(curve.solve(time, UnitBezier::kBezierEpsilon));
        }
        return curves.size() * times.size();
    });
}

// IntPoint, IntSize and IntRect arithmetic: IntRect::intersect(), unite(), uniteIfNonZero(), intersects(), contains(), scale(),
// differenceToPoint(), isValid(), toRectWithExtentsClippedToNumericLimits() and the IntPoint and IntSize operators. Every
// eighth rectangle sits near INT_MAX or INT_MIN, where the extents clip and isValid() fails.
TEST(GeometryBench, IntRectEdges)
{
    Random random(0x1009);
    std::vector<IntRect> rects;
    for (unsigned i = 0; i < passSize * 2; ++i)
        rects.push_back(randomIntRect(random));
    for (unsigned i = 0; i < rects.size(); i += 8) {
        int origin = (i & 8) ? std::numeric_limits<int>::max() - random.integer(0, 200) : std::numeric_limits<int>::min() + random.integer(0, 200);
        rects[i] = IntRect(origin, origin, random.integer(0, 600), random.integer(0, 600));
    }

    runShape("IntRectEdges"_s, intRectEdgesChecksum, 48, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            IntRect a = rects[2 * i];
            IntRect b = rects[2 * i + 1];
            IntRect intersection = a;
            intersection.intersect(b);
            IntRect united = a;
            united.unite(b);
            IntRect ifNonZero = a;
            ifNonZero.uniteIfNonZero(b);
            IntRect scaled = a;
            scaled.scale(1.5f);
            ADD(intersection);
            ADD(united);
            ADD(ifNonZero);
            ADD(scaled);
            ADD(a.intersects(b));
            ADD(a.contains(b));
            ADD(a.differenceToPoint(b.center()));
            ADD(a.isValid());
            ADD(a.toRectWithExtentsClippedToNumericLimits());
            ADD(a.location() + b.size());
            ADD(a.size() - b.size());
            ADD(a.center() - b.location());
        }
        return passSize * 12;
    });
}

// FloatQuad::boundingBox(), isEmpty(), isRectilinear(), containsPoint(), containsQuad(), intersectsQuad(), move(),
// scale(), center(), unitedBoundingBoxes(), intersectsRect() and intersectsCircle().
TEST(GeometryBench, FloatQuadTests)
{
    Random random(0x100a);
    std::vector<FloatQuad> quads;
    for (unsigned i = 0; i < passSize * 2; ++i)
        quads.push_back(randomQuad(random));

    runShape("FloatQuadTests"_s, floatQuadTestsChecksum, 64, [&](Checksum* checksum) {
        Vector<FloatQuad> group;
        for (unsigned i = 0; i < passSize; ++i) {
            FloatQuad a = quads[2 * i];
            const FloatQuad& b = quads[2 * i + 1];
            ADD(a.boundingBox());
            ADD(a.isEmpty());
            ADD(a.isRectilinear());
            ADD(a.containsPoint(b.center()));
            ADD(a.containsQuad(b));
            ADD(a.intersectsQuad(b));
            ADD(a.intersectsRect(b.boundingBox()));
            ADD(a.intersectsCircle(b.center(), 25));
            ADD(a.center());
            a.move(3, 4);
            a.scale(1.5f);
            ADD(a);
            group.append(a);
            if (group.size() == 8) {
                ADD(unitedBoundingBoxes(group));
                group.clear();
            }
        }
        return passSize * 11;
    });
}

// FloatLine::pointAtAbsoluteDistance(), pointAtRelativeDistance(), extendedToBounds() and intersectionWith().
TEST(GeometryBench, FloatLineOps)
{
    Random random(0x100b);
    std::vector<FloatLine> lines;
    std::vector<FloatRect> bounds;
    for (unsigned i = 0; i < passSize * 2; ++i) {
        lines.push_back(FloatLine(FloatPoint(random.real(-200, 200), random.real(-200, 200)), FloatPoint(random.real(-200, 200), random.real(-200, 200))));
        bounds.push_back(randomFloatRect(random));
    }

    runShape("FloatLineOps"_s, floatLineOpsChecksum, 32, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            const FloatLine& a = lines[2 * i];
            const FloatLine& b = lines[2 * i + 1];
            ADD(a.pointAtAbsoluteDistance(a.length() / 3));
            ADD(a.pointAtRelativeDistance(0.75f));
            FloatLine extended = a.extendedToBounds(bounds[i]);
            ADD(extended.start());
            ADD(extended.end());
            auto intersection = a.intersectionWith(b);
            ADD(intersection.has_value());
            if (intersection)
                ADD(*intersection);
        }
        return passSize * 4;
    });
}

// GeometryUtilities: euclidianDistance(), findIntersection(), mapRect(), unionRect(), the aspect-ratio rects,
// scaledRectAtOrigin(), boundsOfRotatingRect() and normalizeAngleInRadians().
TEST(GeometryBench, GeometryUtilitiesOps)
{
    Random random(0x100c);
    std::vector<FloatRect> rects;
    std::vector<FloatPoint> points;
    for (unsigned i = 0; i < passSize; ++i)
        rects.push_back(randomFloatRect(random));
    for (unsigned i = 0; i < passSize * 4; ++i)
        points.push_back(FloatPoint(random.real(-300, 300), random.real(-300, 300)));

    runShape("GeometryUtilitiesOps"_s, geometryUtilitiesOpsChecksum, 64, [&](Checksum* checksum) {
        Vector<FloatRect> group;
        for (unsigned i = 0; i < passSize; ++i) {
            FloatPoint p1 = points[4 * i], p2 = points[4 * i + 1], p3 = points[4 * i + 2];
            const FloatRect& rect = rects[i];
            ADD(euclidianDistance(p1, p2));
            ADD(euclidianDistance(FloatSize(p3.x(), p3.y())));
            auto crossing = findIntersection(p1, p2, FloatPoint(1, 0), FloatPoint(0.25f, 1));
            ADD(crossing.has_value());
            if (crossing)
                ADD(*crossing);
            ADD(mapRect(rect, rects[(i + 1) % passSize], rects[(i + 2) % passSize]));
            ADD(largestRectWithAspectRatioInsideRect(1.5f, rect));
            ADD(smallestRectWithAspectRatioAroundRect(1.5f, rect));
            ADD(scaledRectAtOrigin(rect, 2, p1));
            ADD(boundsOfRotatingRect(rect));
            ADD(normalizeAngleInRadians(p1.x() / 20));
            group.append(rect);
            if (group.size() == 8) {
                ADD(unionRect(group));
                ADD(unionRectIgnoringZeroRects(group));
                group.clear();
            }
        }
        return passSize * 11;
    });
}

// decompose4() (an out-parameter), recompose4(), blend(), blend2(), blend4(), fromQuaternion(), map() and map4ComponentPoint()
// (out-parameters) and AffineTransform::decompose(), recompose() and blend().
TEST(GeometryBench, DecomposeBlend)
{
    Random random(0x100d);
    std::vector<TransformationMatrix> matrices;
    std::vector<double> progress;
    for (unsigned i = 0; i < passSize; ++i) {
        matrices.push_back(i % 2 ? invertibleMatrix(random) : affineMatrix(random));
        progress.push_back(random.between(-0.5, 1.5));
    }

    runShape("DecomposeBlend"_s, decomposeBlendChecksum, 256, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            const TransformationMatrix& m = matrices[i];
            const TransformationMatrix& other = matrices[(i + 1) % passSize];
            TransformationMatrix::Decomposed4Type decomposition;
            bool decomposed = m.decompose4(decomposition);
            ADD(decomposed);
            if (decomposed) {
                ADD(decomposition);
                ADD(TransformationMatrix::fromQuaternion(decomposition.quaternion));
                TransformationMatrix recomposed;
                recomposed.recompose4(decomposition);
                ADD(recomposed);
            }
            AffineTransform affine = randomAffineFrom(m);
            AffineTransform::DecomposedType affineParts;
            bool affineDecomposed = affine.decompose(affineParts);
            ADD(affineDecomposed);
            if (affineDecomposed) {
                AffineTransform recomposedAffine;
                recomposedAffine.recompose(affineParts);
                ADD(recomposedAffine);
            }
            AffineTransform affineBlended = affine;
            affineBlended.blend(randomAffineFrom(other), progress[i]);
            ADD(affineBlended);
            TransformationMatrix blended = m;
            blended.blend(other, progress[i]);
            ADD(blended);
            TransformationMatrix blended2 = m;
            blended2.blend2(other, progress[i]);
            ADD(blended2);
            TransformationMatrix blended4 = m;
            blended4.blend4(other, progress[i]);
            ADD(blended4);
            double x = 0;
            double y = 0;
            double z = 0;
            m.map(i, 2.0 * i, x, y);
            ADD(x);
            ADD(y);
            x = i;
            y = 2.0 * i;
            z = 3.0;
            double w = 1;
            m.map4ComponentPoint(x, y, z, w);
            ADD(z);
            ADD(w);
        }
        return passSize * 13;
    });
}

// The AffineTransform mutators and queries: multiply(), scale(), rotate(), translate(), shear(), skew(), flipX/Y(), makeIdentity(),
// inverse(), isInvertible(), xScale(), yScale(), blend(), toTransformationMatrix() and makeRotation().
TEST(GeometryBench, AffineMutators)
{
    Random random(0x100e);
    std::vector<AffineTransform> transforms;
    std::vector<double> parameters;
    for (unsigned i = 0; i < passSize; ++i) {
        transforms.push_back(randomAffine(random));
        for (unsigned j = 0; j < 4; ++j)
            parameters.push_back(random.between(-3, 3));
    }

    runShape("AffineMutators"_s, affineMutatorsChecksum, 96, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            const double* p = &parameters[4 * i];
            AffineTransform t = transforms[i];
            t.multiply(transforms[(i + 1) % passSize]);
            t.scale(1 + std::abs(p[0]) / 8);
            t.scale(1 + std::abs(p[1]) / 8, 1 + std::abs(p[2]) / 8);
            t.scaleNonUniform(1.25, 0.75);
            t.scale(FloatSize(1.5f, 0.5f));
            t.rotate(p[0] * 20);
            t.rotateRadians(p[1] / 4);
            t.translate(p[0], p[1]);
            t.translate(FloatPoint(static_cast<float>(p[2]), static_cast<float>(p[3])));
            t.translate(FloatSize(static_cast<float>(p[3]), static_cast<float>(p[0])));
            t.shear(p[1] / 8, p[2] / 8);
            t.skew(p[0] * 5, p[1] * 5);
            t.flipX();
            t.flipY();
            ADD(t);
            ADD(t.isInvertible());
            auto inverse = t.inverse();
            ADD(inverse.has_value());
            if (inverse)
                ADD(*inverse);
            ADD(t.xScale());
            ADD(t.yScale());
            AffineTransform blended = transforms[i];
            blended.blend(transforms[(i + 1) % passSize], (p[3] + 3) / 6);
            ADD(blended);
            ADD(t.toTransformationMatrix());
            ADD(AffineTransform::makeRotation(p[0] * 30));
            ADD(AffineTransform::makeRotation(p[1] * 30, FloatPoint(10, 20)));
            AffineTransform identity = t;
            identity.makeIdentity();
            ADD(identity.isIdentity());
        }
        return passSize * 18;
    });
}

// TransformationMatrix::inverse() and isInvertible() on affine matrices (the fast path), general 3D matrices and perspective
// matrices (the 4x4 path), with one matrix in 16 singular; and AffineTransform::inverse() with one in 16 singular.
TEST(GeometryBench, MatrixInverse)
{
    Random random(0x1010);
    std::vector<TransformationMatrix> matrices;
    std::vector<AffineTransform> transforms;
    for (unsigned i = 0; i < passSize; ++i) {
        if (i % 16 == 15) {
            matrices.push_back(TransformationMatrix(1, 2, 3, 4, 1, 2, 3, 4, 0, 0, 1, 0, 0, 0, 0, 1));
            transforms.push_back(AffineTransform(1, 2, 2, 4, 5, 6));
        } else {
            matrices.push_back(!(i % 3) ? affineMatrix(random) : invertibleMatrix(random));
            transforms.push_back(randomAffine(random));
        }
    }

    runShape("MatrixInverse"_s, matrixInverseChecksum, 128, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            ADD(matrices[i].isInvertible());
            auto inverse = matrices[i].inverse();
            ADD(inverse.has_value());
            if (inverse)
                ADD(*inverse);
            auto affineInverse = transforms[i].inverse();
            ADD(affineInverse.has_value());
            if (affineInverse)
                ADD(*affineInverse);
        }
        return passSize * 3;
    });
}

// TransformationMatrix::projectPoint() and projectQuad() with their clamped flags, and clampedBoundsOfProjectedQuad(). Points
// run to 500 against perspective terms up to 0.01, so some reach w <= 0 and clamp.
TEST(GeometryBench, ProjectQuad)
{
    Random random(0x1011);
    std::vector<TransformationMatrix> matrices;
    std::vector<FloatQuad> quads;
    std::vector<FloatPoint> points;
    for (unsigned i = 0; i < passSize; ++i) {
        matrices.push_back(invertibleMatrix(random));
        quads.push_back(randomQuad(random));
        points.push_back(FloatPoint(random.real(-600, 600), random.real(-600, 600)));
    }

    runShape("ProjectQuad"_s, projectQuadChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            bool pointClamped = false;
            bool quadClamped = false;
            ADD(matrices[i].projectPoint(points[i], &pointClamped));
            ADD(pointClamped);
            ADD(matrices[i].projectQuad(quads[i], &quadClamped));
            ADD(quadClamped);
            ADD(matrices[i].clampedBoundsOfProjectedQuad(quads[i]));
        }
        return passSize * 3;
    });
}

// distanceToClosestCorner(), distanceToFarthestSide(), rotatedBoundingRectWithMinimumAngleOfRotation(), ellipseContainsPoint()
// and the three ray functions, with ray origins inside the box and, for one in eight, outside it.
TEST(GeometryBench, GeometryDistances)
{
    Random random(0x1012);
    std::vector<FloatRect> rects;
    std::vector<FloatPoint> points;
    std::vector<float> angles;
    std::vector<FloatQuad> quads;
    for (unsigned i = 0; i < passSize; ++i) {
        rects.push_back(FloatRect(0, 0, random.real(20, 400), random.real(20, 400)));
        points.push_back(i % 8 == 7 ? FloatPoint(random.real(-100, 600), random.real(-100, 600)) : FloatPoint(random.real(0, 20), random.real(0, 20)));
        angles.push_back(random.real(-360, 360));
        quads.push_back(randomQuad(random));
    }

    runShape("GeometryDistances"_s, geometryDistancesChecksum, 64, [&](Checksum* checksum) {
        for (unsigned i = 0; i < passSize; ++i) {
            FloatPoint point = i % 8 == 7 ? points[i] : FloatPoint(points[i].x() * rects[i].width() / 20, points[i].y() * rects[i].height() / 20);
            FloatPointRay ray { point, angles[i] };
            ADD(distanceToClosestCorner(point, rects[i].size()));
            ADD(distanceToFarthestSide(point, rects[i].size()));
            ADD(lengthOfRayIntersectionWithBoundingBox(rects[i], ray));
            ADD(lengthOfPointToSideOfIntersection(rects[i], ray));
            ADD(angleOfPointToSideOfIntersection(rects[i], ray));
            ADD(ellipseContainsPoint(rects[i].center(), rects[i].size() / 2, point));
            auto rotated = rotatedBoundingRectWithMinimumAngleOfRotation(quads[i], 0.01f);
            ADD(rotated.center);
            ADD(rotated.size);
            ADD(rotated.angleInRadians);
        }
        return passSize * 7;
    });
}

// UnitBezier::solve() on curves whose x(t) is flat or steep, with epsilons from 1e-4 to 1e-12, so the spline guess, the
// Newton step and the bisection fallback each run. The bisection is reached through solve().
TEST(GeometryBench, UnitBezierBisection)
{
    Random random(0x1013);
    std::vector<UnitBezier> curves;
    std::vector<double> times;
    for (unsigned i = 0; i < 32; ++i)
        curves.push_back(UnitBezier(random.between(0.8, 1), random.between(-1, 2), random.between(0, 0.2), random.between(-1, 2)));
    curves.push_back(UnitBezier(1, 0, 0, 1));
    curves.push_back(UnitBezier(0, 1, 1, 0));
    curves.push_back(UnitBezier(0.9, 0, 0.1, 1));
    for (unsigned i = 0; i < passSize; ++i)
        times.push_back(random.between(0, 1));
    constexpr double epsilons[] = { 1e-4, 1e-7, 1e-9, 1e-12 };

    runShape("UnitBezierBisection"_s, unitBezierBisectionChecksum, 16, [&](Checksum* checksum) {
        for (auto& curve : curves) {
            for (unsigned i = 0; i < times.size(); ++i)
                ADD(curve.solve(times[i], epsilons[i % 4]));
        }
        return curves.size() * times.size();
    });
}

// The conversions to CATransform3D and simd_float4x4 and back, the way layers take transforms from WebCore. Cocoa only.
TEST(GeometryBench, CAConversion)
{
#if USE(CA)
    Random random(0x1014);
    std::vector<TransformationMatrix> matrices;
    for (unsigned i = 0; i < passSize; ++i)
        matrices.push_back(i % 2 ? invertibleMatrix(random) : affineMatrix(random));

    runShape("CAConversion"_s, caConversionChecksum, 128, [&](Checksum* checksum) {
        for (auto& matrix : matrices) {
            CATransform3D layerTransform = matrix;
            ADD(TransformationMatrix(layerTransform));
            ADD(static_cast<double>(layerTransform.m11));
            ADD(static_cast<double>(layerTransform.m42));
            simd_float4x4 simdMatrix = matrix;
            ADD(TransformationMatrix(simdMatrix));
        }
        return matrices.size() * 2;
    });
#endif
}

// Not a shape: the comparison script runs it as the start-up process whose cost it subtracts.
TEST(GeometryBench, StartUp)
{
}

namespace {

// Nested clipped, transformed and absolutely positioned boxes: a scene whose geometry queries run Swift-side bodies.
struct Scene {
    String markup;
    unsigned count { 0 };
};

Scene makeScene()
{
    Random random(0x100f);
    StringBuilder body;
    unsigned count = 0;
    for (unsigned column = 0; column < 6; ++column) {
        body.append("<div id=\"b"_s, count++, "\" style=\"position:relative;overflow:hidden;width:260px;height:240px;border:2px solid #444;margin:4px;display:inline-block;\">"_s);
        for (unsigned row = 0; row < 5; ++row) {
            body.append("<div id=\"b"_s, count++, "\" style=\"position:absolute;left:"_s, random.integer(0, 120), "px;top:"_s, random.integer(0, 120), "px;width:"_s, random.integer(60, 200),
                "px;height:"_s, random.integer(40, 160), "px;overflow:hidden;transform:rotate("_s, random.integer(-30, 30), "deg) translate("_s, random.integer(-20, 20), "px,"_s, random.integer(-20, 20),
                "px);border-radius:6px;\">"_s);
            body.append("<div id=\"b"_s, count++, "\" style=\"position:absolute;left:"_s, random.integer(-20, 40), "px;top:"_s, random.integer(-20, 40), "px;width:90px;height:70px;transform:scale(1.2);\"></div>"_s);
            body.append("</div>"_s);
        }
        body.append("</div>"_s);
    }
    return { makeString("<!DOCTYPE html><html><head><style>html, body { margin: 0; padding: 0; }</style></head><body>"_s, body.toString(), "</body></html>"_s), count };
}

} // namespace

// The geometry queries that RenderObject.swift, RenderBox.swift and RenderLayerTree.swift answer: the production Swift
// bodies, reached through the C++ entry points RenderObject::pixelSnappedAbsoluteClippedOverflowRect() and
// RenderObject::localToAbsolute(), which call the moved FloatRect, LayoutRect, enclosingIntRect and
// TransformationMatrix::mapRect from Swift. This shape covers the moved code even though no body of its own moves.
TEST(GeometryBench, SwiftCallerGeometry)
{
    auto scene = makeScene();
    auto harness = TestPageHarness::create();
    harness.loadHTML(scene.markup);
    Vector<Ref<Element>> elements;
    for (unsigned i = 0; i < scene.count; ++i) {
        RefPtr element = harness.getElementById(makeString("b"_s, i));
        RELEASE_ASSERT(element);
        elements.append(element.releaseNonNull());
    }
    harness.document().updateLayout();

    runShape("SwiftCallerGeometry"_s, swiftCallerGeometryChecksum, 64, [&](Checksum* checksum) {
        uint64_t operations = 0;
        for (auto& element : elements) {
            auto* box = dynamicDowncast<RenderBox>(element->renderer());
            if (!box)
                continue;
            ADD(box->pixelSnappedAbsoluteClippedOverflowRect());
            ADD(box->localToAbsolute(FloatPoint(4, 4), MapCoordinatesMode::UseTransforms));
            operations += 2;
        }
        return operations;
    });
}

} // namespace TestWebKitAPI
