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
#include <WebCore/BezierUtilities.h>
#include <WebCore/BorderShape.h>
#include <WebCore/Color.h>
#include <WebCore/ColorInterpolation.h>
#include <WebCore/ColorInterpolationMethod.h>
#include <WebCore/FloatRoundedRect.h>
#include <WebCore/FreeformGradient.h>
#include <WebCore/FreeformGradientRendererCPU.h>
#include <WebCore/IntSize.h>
#include <WebCore/MeshGradient.h>
#include <WebCore/OpenTypeCPAL.h>
#include <WebCore/Path.h>
#include <WebCore/PathSegmentData.h>
#include <WebCore/PathTraversalState.h>
#include <WebCore/PathUtilities.h>
#include <WebCore/PixelBufferConversion.h>
#include <WebCore/SVGPathByteStream.h>
#include <WebCore/SVGPathUtilities.h>
#if USE(CORE_TEXT) && ENABLE(OPENTYPE_MATH)
#include <CoreText/CoreText.h>
#include <WebCore/Font.h>
#include <WebCore/FontPlatformData.h>
#include <WebCore/OpenTypeMathData.h>
#endif
#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <string>
#include <string_view>
#include <utility>
#include <wtf/Function.h>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/WTFString.h>

// The value layer under the drawing code, through its production entry points: path bounds and traversal, border
// contour paths, flattening, Bezier trimming, the mesh and freeform gradients, hue fixup in color interpolation, the
// OpenType CPAL reader and the SVG path data entries. One test for each input shape. Each test runs one pass over
// deterministic inputs and checks the checksum of the results. With WEBKIT_RUN_BENCHMARKS=1 in the environment, it then
// times repeated passes and prints "<Shape>: <ms> ms <MB/s> MB/s checksum=<checksum>". With WEBKIT_BENCH_SETUP_ONLY=1 as
// well, it returns before the timed passes and prints nothing.
//
// A test that fails its checksum prints the value its pass produced.

namespace TestWebKitAPI {

using namespace WebCore;

namespace GraphicsValuesBench {

// ISLAND_BENCH_SEED=<n> adds n to every generator's seed, which must move every checksum of a shape built from
// generated inputs (the expected checksums are those of 0): a check that the checksums depend on the inputs. Setting it
// to 1 in the environment of a run gives the check.
static uint64_t seedOffset()
{
    static const uint64_t offset = [] {
        auto* value = getenv("ISLAND_BENCH_SEED");
        return value ? strtoull(value, nullptr, 10) : 0;
    }();
    return offset;
}

class Random {
public:
    explicit Random(uint64_t seed)
        : m_state((seed + seedOffset()) * 0x9E3779B97F4A7C15ull + 0x1234567ull)
    {
    }

    uint64_t next()
    {
        m_state ^= m_state >> 12;
        m_state ^= m_state << 25;
        m_state ^= m_state >> 27;
        return m_state * 2685821657736338717ull;
    }

    unsigned below(unsigned limit) { return static_cast<unsigned>((next() >> 11) % limit); }
    bool chance(unsigned inN) { return !below(inN); }

    // A value in [low, high).
    float between(float low, float high)
    {
        return low + (high - low) * static_cast<float>(static_cast<double>(next() >> 11) * 0x1p-53);
    }

    FloatPoint point(float low, float high) { return { between(low, high), between(low, high) }; }

private:
    uint64_t m_state;
};

// A float as the digest folds it. The same float math gives results that differ in the last bits between a build that
// fuses a multiply and an add (Release, and the Swift port, which always does) and one that does not (the CMake Debug
// build at -O0), so the checksum folds the result rounded to 8 mantissa bits, its low 15 bits dropped after a rounding
// bias, a magnitude under 2^-12 as zero and every NaN as one. It still moves with any change to an output that is
// larger than that rounding. A result within an ulp or so of a rounding boundary can fall either side: the number of
// dropped bits was chosen as one where Release and Debug agree on every shape (13, and 15 to 19, do; 12 and 14 do not,
// for SVGPathBlend and SVGPathByteStream), and the expected checksums were taken there.
static uint32_t quantisedFloatBits(float value)
{
    constexpr unsigned droppedBits = 15;
    if (std::isnan(value))
        return 0x7fc00000u;
    if (std::fabs(value) < 0x1p-12f)
        return 0;
    uint32_t bits = std::bit_cast<uint32_t>(value);
    // The magnitude is the low 31 bits, so adding half the dropped range rounds it to nearest; an infinity stays one.
    if (!std::isinf(value))
        bits += 1u << (droppedBits - 1);
    return bits & ~((1u << droppedBits) - 1);
}

// FNV-style hash over every output word, in a fixed order. Floats go in as quantisedFloatBits.
class Digest {
public:
    void addInteger(uint64_t value)
    {
        m_hash = (m_hash ^ value) * 0x100000001B3ull;
        m_hash ^= m_hash >> 29;
    }
    void addFloat(float value) { addInteger(quantisedFloatBits(value)); }
    void addPoint(FloatPoint point)
    {
        addFloat(point.x());
        addFloat(point.y());
    }
    void addRect(const FloatRect& rect)
    {
        addPoint(rect.location());
        addFloat(rect.width());
        addFloat(rect.height());
    }
    void addColor(const Color& color)
    {
        auto [red, green, blue, alpha] = color.toResolvedColorComponentsInColorSpace(ColorSpaceName::SRGB);
        addFloat(red);
        addFloat(green);
        addFloat(blue);
        addFloat(alpha);
    }
    void addPath(const Path& path)
    {
        size_t count = 0;
        path.applyElements([&](const PathElement& element) {
            ++count;
            addInteger(static_cast<uint64_t>(element.type));
            for (auto& point : element.points)
                addPoint(point);
        });
        addInteger(count);
    }
    void addBytes(std::span<const uint8_t> bytes)
    {
        size_t i = 0;
        for (; i + 8 <= bytes.size(); i += 8) {
            uint64_t word;
            memcpySpan(asWritableBytes(singleElementSpan(word)), bytes.subspan(i, 8));
            addInteger(word);
        }
        for (; i < bytes.size(); ++i)
            addInteger(bytes[i]);
    }
    uint64_t value() const { return m_hash; }

private:
    uint64_t m_hash { 0xCBF29CE484222325ull };
};

static std::atomic<uint64_t> timedSink;

static bool environmentFlag(const char* name)
{
    auto* value = getenv(name);
    return value && *value && std::string_view(value) != "0";
}

static void printTiming(ASCIILiteral shape, double milliseconds, uint64_t bytes, uint64_t checksum)
{
    double megabytes = static_cast<double>(bytes) / 1000000;
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=0x%016llx\n", shape, milliseconds, megabytes / (milliseconds / 1000), static_cast<unsigned long long>(checksum));
    fflush(stdout);
}

// `pass` runs the shape once over inputs built before the call, adding its outputs to the Digest. The checksum pass,
// and any set-up the caller did before this, are not timed passes.
template<typename Pass>
static void runShape(ASCIILiteral shape, uint64_t bytesPerPass, unsigned benchmarkPasses, uint64_t expectedChecksum, const Pass& pass)
{
    Digest digest;
    pass(digest);
    uint64_t checksum = digest.value();

    EXPECT_EQ(checksum, expectedChecksum) << shape.characters() << " checksum=0x" << std::hex << checksum;

    if (!environmentFlag("WEBKIT_RUN_BENCHMARKS") || environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    Digest sink;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < benchmarkPasses; ++i)
        pass(sink);
    auto elapsed = MonotonicTime::now() - start;
    timedSink.store(sink.value());
    printTiming(shape, elapsed.milliseconds(), bytesPerPass * benchmarkPasses, checksum);
}

// MARK: - Generators

static PathSegment segment(PathSegment::Data&& data)
{
    return PathSegment { WTF::move(data) };
}

static RotationDirection randomDirection(Random& random)
{
    return random.chance(2) ? RotationDirection::Clockwise : RotationDirection::Counterclockwise;
}

static PathSegment randomSegment(Random& random, unsigned kind)
{
    auto position = [&] {
        return random.point(-500, 500);
    };
    auto radius = [&] {
        return random.between(0, 200);
    };
    auto angle = [&] {
        return random.between(-12, 12);
    };
    auto rect = [&] {
        return FloatRect { position(), FloatSize { random.between(0, 300), random.between(0, 300) } };
    };
    switch (kind) {
    case 0:
        return segment(PathMoveTo { position() });
    case 1:
        return segment(PathLineTo { position() });
    case 2:
        return segment(PathQuadCurveTo { position(), position() });
    case 3:
        return segment(PathBezierCurveTo { position(), position(), position() });
    case 4:
        return segment(PathArcTo { position(), position(), radius() });
    case 5:
        return segment(PathArc { position(), radius(), angle(), angle(), randomDirection(random) });
    case 6:
        return segment(PathClosedArc { PathArc { position(), radius(), angle(), angle(), randomDirection(random) } });
    case 7:
        return segment(PathEllipse { position(), radius(), radius(), angle(), angle(), angle(), randomDirection(random) });
    case 8:
        return segment(PathEllipseInRect { rect() });
    case 9:
        return segment(PathRect { rect() });
    case 10: {
        auto bounds = rect();
        auto corner = [&] {
            return FloatSize { random.between(0, bounds.width() / 2), random.between(0, bounds.height() / 2) };
        };
        return segment(PathRoundedRect { FloatRoundedRect { bounds, corner(), corner(), corner(), corner() }, random.chance(2) ? PathRoundedRect::Strategy::PreferNative : PathRoundedRect::Strategy::PreferBezier });
    }
    case 11:
        return segment(PathContinuousRoundedRect { rect(), radius(), radius() });
    case 12:
        return segment(PathDataLine { position(), position() });
    case 13:
        return segment(PathDataQuadCurve { position(), position(), position() });
    case 14:
        return segment(PathDataBezierCurve { position(), position(), position(), position() });
    case 15:
        return segment(PathDataArc { position(), position(), position(), radius() });
    default:
        return segment(PathCloseSubpath { });
    }
}

// Paths of 4 to 64 segments of all 17 kinds, clockwise and counter-clockwise arcs among them.
static Vector<Path> genMixedPaths(uint64_t seed, unsigned count)
{
    Random random(seed);
    Vector<Path> paths;
    for (unsigned i = 0; i < count; ++i) {
        Vector<PathSegment> segments;
        unsigned segmentCount = 4 + random.below(61);
        for (unsigned j = 0; j < segmentCount; ++j)
            segments.append(randomSegment(random, random.below(17)));
        paths.append(Path { WTF::move(segments) });
    }
    return paths;
}

// Subpaths of lines, quadratic and cubic curves, some closed.
static Vector<Path> genCurvyPaths(uint64_t seed, unsigned count)
{
    Random random(seed);
    Vector<Path> paths;
    for (unsigned i = 0; i < count; ++i) {
        Vector<PathSegment> segments;
        unsigned subpaths = 1 + random.below(3);
        for (unsigned subpath = 0; subpath < subpaths; ++subpath) {
            segments.append(segment(PathMoveTo { random.point(-300, 300) }));
            unsigned elements = 2 + random.below(10);
            for (unsigned j = 0; j < elements; ++j) {
                switch (random.below(3)) {
                case 0:
                    segments.append(segment(PathLineTo { random.point(-300, 300) }));
                    break;
                case 1:
                    segments.append(segment(PathQuadCurveTo { random.point(-300, 300), random.point(-300, 300) }));
                    break;
                default:
                    segments.append(segment(PathBezierCurveTo { random.point(-300, 300), random.point(-300, 300), random.point(-300, 300) }));
                    break;
                }
            }
            if (random.chance(3))
                segments.append(segment(PathCloseSubpath { }));
        }
        paths.append(Path { WTF::move(segments) });
    }
    return paths;
}

struct CornerShapeInput {
    FloatRoundedRect roundedRect;
    RectCorners<float> curvatures;
};

// Curvature is the superellipse parameter: 1 is round, 2 squircle, 0 bevel, -1 scoop and -8 close to notch.
static Vector<CornerShapeInput> genCornerShapes(uint64_t seed, unsigned count)
{
    Random random(seed);
    static constexpr std::array curvatureChoices { 2.0f, 0.0f, -1.0f, -8.0f, 1.5f, 3.0f, 0.5f, -0.5f };
    Vector<CornerShapeInput> inputs;
    for (unsigned i = 0; i < count; ++i) {
        FloatRect rect { random.point(-100, 100), FloatSize { random.between(8, 400), random.between(8, 400) } };
        // Every sixteenth shape has radii past half the rect, which scales them back.
        float limit = random.chance(16) ? 1.0f : 0.5f;
        auto corner = [&] {
            return random.chance(8) ? FloatSize { } : FloatSize { random.between(0, rect.width() * limit), random.between(0, rect.height() * limit) };
        };
        auto curvature = [&] {
            return curvatureChoices[random.below(curvatureChoices.size())];
        };
        inputs.append({ FloatRoundedRect { rect, corner(), corner(), corner(), corner() }, RectCorners<float> { curvature(), curvature(), curvature(), curvature() } });
    }
    return inputs;
}

struct BezierAndClip {
    BezierSegment curve;
    FloatRect clip;
    FloatPoint segmentStart;
    FloatPoint segmentEnd;
};

static Vector<BezierAndClip> genBeziersAndClips(uint64_t seed, unsigned count)
{
    Random random(seed);
    Vector<BezierAndClip> inputs;
    for (unsigned i = 0; i < count; ++i) {
        BezierSegment curve { random.point(-100, 100), random.point(-150, 150), random.point(-150, 150), random.point(-100, 100) };
        FloatRect clip { random.point(-80, 20), FloatSize { random.between(5, 160), random.between(5, 160) } };
        // One curve in 16 is a straight line, one in 16 has coincident control points.
        if (random.chance(16))
            curve = { curve.start, curve.start, curve.end, curve.end };
        else if (random.chance(16))
            curve.controlPoint2 = curve.controlPoint1;
        inputs.append({ curve, clip, random.point(-120, 120), random.point(-120, 120) });
    }
    return inputs;
}

static Color randomColor(Random& random)
{
    return Color { SRGBA<uint8_t> { static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.chance(4) ? random.below(256) : 255) } };
}

static const ColorInterpolationMethod srgbPremultiplied { ColorInterpolationMethod::SRGB { }, AlphaPremultiplication::Premultiplied };

// Rows by columns points on a jittered grid of 300 by 300, curved edges, random colors.
static Vector<Ref<MeshGradient>> genMeshGrids(uint64_t seed, unsigned count)
{
    Random random(seed);
    Vector<Ref<MeshGradient>> grids;
    for (unsigned i = 0; i < count; ++i) {
        unsigned rows = 2 + random.below(7);
        unsigned columns = 2 + random.below(7);
        Vector<MeshGradient::Point> points;
        for (unsigned row = 0; row < rows; ++row) {
            for (unsigned column = 0; column < columns; ++column) {
                FloatPoint position { 300.0f * column / (columns - 1) + random.between(-8, 8), 300.0f * row / (rows - 1) + random.between(-8, 8) };
                auto handle = [&] {
                    return position + FloatSize { random.between(-30, 30), random.between(-30, 30) };
                };
                points.append({ position, randomColor(random), { handle(), handle(), handle(), handle() } });
            }
        }
        grids.append(MeshGradient::create(srgbPremultiplied, rows, columns, WTF::move(points), Color::transparentBlack));
    }
    return grids;
}

struct FreeformConfig {
    Ref<FreeformGradient> gradient;
};

static Vector<FreeformConfig> genFreeformStops(uint64_t seed, unsigned count)
{
    Random random(seed);
    static constexpr std::array<HueInterpolationMethod, 4> hueMethods { HueInterpolationMethod::Shorter, HueInterpolationMethod::Longer, HueInterpolationMethod::Increasing, HueInterpolationMethod::Decreasing };
    Vector<FreeformConfig> configs;
    for (unsigned i = 0; i < count; ++i) {
        Vector<FreeformGradient::Stop> stops;
        unsigned stopCount = 3 + random.below(14);
        for (unsigned j = 0; j < stopCount; ++j)
            stops.append({ random.point(0, 256), randomColor(random), random.between(0.1f, 2) });
        ColorInterpolationMethod method = srgbPremultiplied;
        switch (i % 3) {
        case 1:
            method = { ColorInterpolationMethod::OKLab { }, AlphaPremultiplication::Premultiplied };
            break;
        case 2:
            method = { ColorInterpolationMethod::OKLCH { hueMethods[random.below(4)] }, AlphaPremultiplication::Premultiplied };
            break;
        default:
            break;
        }
        configs.append({ FreeformGradient::create(method, WTF::move(stops)) });
    }
    return configs;
}

struct HuePair {
    Color first;
    Color second;
    double firstMultiplier;
};

static float randomHue(Random& random)
{
    switch (random.below(12)) {
    case 0:
        return 0;
    case 1:
        return 360;
    case 2:
        return -0.0f;
    case 3:
        return std::numeric_limits<float>::quiet_NaN();
    case 4:
        return random.between(0, 360);
    default:
        return random.between(0, 360);
    }
}

static float oppositeHue(float hue)
{
    return hue >= 180 ? hue - 180 : hue + 180;
}

// Pairs of colors in the interpolation color space, hues at and around the 0, 180 and 360 boundaries, some missing.
static Vector<HuePair> genHuePairs(uint64_t seed, unsigned count, bool isOKLCH)
{
    Random random(seed);
    Vector<HuePair> pairs;
    for (unsigned i = 0; i < count; ++i) {
        float hue1 = randomHue(random);
        float hue2 = random.chance(6) ? oppositeHue(hue1) : randomHue(random);
        auto make = [&](float hue) {
            float alpha = random.chance(8) ? random.between(0, 1) : 1;
            if (isOKLCH)
                return Color { OKLCHA<float> { random.between(0, 1), random.between(0, 0.4f), hue, alpha } };
            return Color { HSLA<float> { hue, random.between(0, 100), random.between(0, 100), alpha } };
        };
        pairs.append({ make(hue1), make(hue2), random.between(0, 1) });
    }
    return pairs;
}

// MARK: - Shapes

TEST(GraphicsValuesBench, PathBounds)
{
    auto paths = genMixedPaths(1, 1000);
    runShape("PathBounds"_s, paths.size() * 64 * 24, 1500, 0x2e6c924716fcb027ull, [&](Digest& digest) {
        for (auto& path : paths) {
            digest.addRect(path.boundingRect());
            digest.addRect(path.fastBoundingRect());
        }
    });
}

TEST(GraphicsValuesBench, PathLengthAtLength)
{
    auto paths = genCurvyPaths(2, 500);
    runShape("PathLengthAtLength"_s, paths.size() * 16 * 24, 3, 0x998248ab88c65fbbull, [&](Digest& digest) {
        for (auto& path : paths) {
            float length = path.length();
            digest.addFloat(length);
            for (unsigned i = 0; i < 16; ++i) {
                // The last lengths are past the end of the path.
                auto state = path.traversalStateAtLength(length * i / 14);
                digest.addInteger(state.success());
                digest.addFloat(state.totalLength());
                digest.addPoint(state.current());
                digest.addFloat(state.normalAngle());
            }
            digest.addPoint(path.pointAtLength(length / 2));
        }
    });
}

TEST(GraphicsValuesBench, BorderContourPath)
{
    auto inputs = genCornerShapes(3, 2000);
    runShape("BorderContourPath"_s, inputs.size() * 16 * 24, 1450, 0xb03c9f9d155cb6b2ull, [&](Digest& digest) {
        for (auto& input : inputs) {
            auto path = BorderShape::pathForShapedRect(input.roundedRect, input.curvatures);
            digest.addInteger(!!path);
            if (path)
                digest.addPath(*path);
        }
    });
}

TEST(GraphicsValuesBench, FlattenPath)
{
    auto paths = genCurvyPaths(4, 500);
    runShape("FlattenPath"_s, paths.size() * 64 * 8, 730, 0xc9a8ec142cf4b724ull, [&](Digest& digest) {
        for (auto& path : paths) {
            auto contours = PathUtilities::flattenPath(path, 0.5f);
            digest.addInteger(contours.size());
            for (auto& contour : contours) {
                digest.addInteger(contour.size());
                for (auto& point : contour)
                    digest.addPoint(point);
            }
        }
    });
}

TEST(GraphicsValuesBench, BezierTrim)
{
    auto inputs = genBeziersAndClips(5, 10000);
    runShape("BezierTrim"_s, inputs.size() * sizeof(BezierAndClip), 440, 0x126006964468df43ull, [&](Digest& digest) {
        for (auto& input : inputs) {
            auto trimmed = trimBezierToRect(input.curve, input.clip);
            digest.addInteger(trimmed.size());
            for (auto& piece : trimmed) {
                digest.addPoint(piece.start);
                digest.addPoint(piece.controlPoint1);
                digest.addPoint(piece.controlPoint2);
                digest.addPoint(piece.end);
            }
            digest.addInteger(numberOfCrossingsWithSegment(input.curve, input.segmentStart, input.segmentEnd));
        }
    });
}

TEST(GraphicsValuesBench, MeshGradientTriangles)
{
    auto grids = genMeshGrids(6, 200);
    runShape("MeshGradientTriangles"_s, grids.size() * 25 * 16 * 16 * sizeof(MeshGradient::Triangle), 1, 0x0196ef23decd46ccull, [&](Digest& digest) {
        for (auto& grid : grids) {
            auto triangles = grid->triangles(16);
            digest.addInteger(triangles.size());
            for (auto& triangle : triangles) {
                for (auto* vertex : { &triangle.a, &triangle.b, &triangle.c }) {
                    digest.addPoint(vertex->position);
                    digest.addFloat(vertex->u);
                    digest.addFloat(vertex->v);
                    digest.addInteger(vertex->patchIndex);
                }
            }
        }
    });
}

// 16 grids and 1,024 (u, v) points per patch: the default pass has to stay quick.
TEST(GraphicsValuesBench, MeshGradientInterpolatedColor)
{
    auto grids = genMeshGrids(7, 16);
    runShape("MeshGradientInterpolatedColor"_s, 16 * 25 * 1024 * 16, 280, 0x5752024dca4891e0ull, [&](Digest& digest) {
        for (auto& grid : grids) {
            unsigned patches = (grid->rows() - 1) * (grid->columns() - 1);
            for (unsigned patch = 0; patch < patches; ++patch) {
                for (unsigned step = 0; step < 1024; ++step) {
                    float u = (step % 32) / 31.0f;
                    float v = (step / 32) / 31.0f;
                    auto [red, green, blue, alpha] = grid->premultipliedColor(patch, u, v, ColorSpaceName::SRGB);
                    digest.addFloat(red);
                    digest.addFloat(green);
                    digest.addFloat(blue);
                    digest.addFloat(alpha);
                }
            }
        }
    });
}

// 8 configurations of 3 to 16 stops, each rendered 256 by 256 as RGBA8 and as RGBA16F.
TEST(GraphicsValuesBench, FreeformGradientRenderCPU)
{
    auto configs = genFreeformStops(8, 8);
    constexpr int side = 256;

    struct Target {
        PixelFormat pixelFormat;
        ColorSpace colorSpace;
        unsigned bytesPerPixel;
    };
    Vector<Target> targets;
    targets.append({ PixelFormat::RGBA8, ColorSpace::SRGB(), 4 });
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    targets.append({ PixelFormat::RGBA16F, ColorSpace::ExtendedSRGB(), 8 });
#endif

    Vector<uint8_t> buffer(side * side * 8);
    runShape("FreeformGradientRenderCPU"_s, configs.size() * targets.size() * side * side * 6, 250, 0x24b4aeb8eea50f1aull, [&](Digest& digest) {
        FreeformGradientRendererCPU renderer;
        for (auto& config : configs) {
            for (auto& target : targets) {
                unsigned bytesPerRow = side * target.bytesPerPixel;
                std::span<uint8_t> rows = buffer.mutableSpan().first(static_cast<size_t>(bytesPerRow) * side);
                zeroSpan(rows);
                PixelBufferConversionView destination { { AlphaPremultiplication::Premultiplied, target.pixelFormat, target.colorSpace }, bytesPerRow, rows };
                digest.addInteger(renderer.render(config.gradient, destination, IntSize { side, side }, 1));
                digest.addBytes(rows);
            }
        }
    });
}

// Hue fixup through interpolateColors, in OKLCH and HSL with each hue interpolation method.
TEST(GraphicsValuesBench, ColorFixupHue)
{
    static constexpr std::array<HueInterpolationMethod, 4> hueMethods { HueInterpolationMethod::Shorter, HueInterpolationMethod::Longer, HueInterpolationMethod::Increasing, HueInterpolationMethod::Decreasing };
    constexpr unsigned pairsPerCombination = 16384;
    auto oklchPairs = genHuePairs(9, pairsPerCombination, true);
    auto hslPairs = genHuePairs(10, pairsPerCombination, false);
    runShape("ColorFixupHue"_s, 8 * pairsPerCombination * 2 * 16, 170, 0xd5645d3acc657f9full, [&](Digest& digest) {
        for (auto hueMethod : hueMethods) {
            ColorInterpolationMethod oklch { ColorInterpolationMethod::OKLCH { hueMethod }, AlphaPremultiplication::Premultiplied };
            ColorInterpolationMethod hsl { ColorInterpolationMethod::HSL { hueMethod }, AlphaPremultiplication::Premultiplied };
            for (auto& pair : oklchPairs)
                digest.addColor(interpolateColors(oklch, pair.first, 1 - pair.firstMultiplier, pair.second, pair.firstMultiplier));
            for (auto& pair : hslPairs)
                digest.addColor(interpolateColors(hsl, pair.first, 1 - pair.firstMultiplier, pair.second, pair.firstMultiplier));
        }
    });
}

// An empty test: running it alone measures the cost of starting the process, which a comparison subtracts from every
// shape's time.
TEST(GraphicsValuesBench, StartUp) { }

// The first Path::boundingRect and the first MeshGradient::create of the process, the cost of first use. Run alone, since a
// process that has run another shape has done both: the time printed is that of the first pass, the one the checksum comes
// from. It takes far less than a second, by nature, so a comparison over it reads cycles of one cold pass.
TEST(GraphicsValuesBench, FirstUse)
{
    Digest digest;
    auto start = MonotonicTime::now();
    {
        Path path { Vector<PathSegment> { segment(PathMoveTo { { 1, 2 } }), segment(PathBezierCurveTo { { 10, 40 }, { 30, -20 }, { 50, 8 } }), segment(PathArc { { 20, 20 }, 15, 0.5f, 4, RotationDirection::Clockwise }), segment(PathCloseSubpath { }) } };
        digest.addRect(path.boundingRect());
    }
    {
        Vector<MeshGradient::Point> points;
        for (unsigned row = 0; row < 2; ++row) {
            for (unsigned column = 0; column < 2; ++column) {
                FloatPoint position { 100.0f * column, 100.0f * row };
                points.append({ position, Color { SRGBA<uint8_t> { static_cast<uint8_t>(60 * column), static_cast<uint8_t>(60 * row), 200, 255 } }, { position, position, position, position } });
            }
        }
        auto gradient = MeshGradient::create(srgbPremultiplied, 2, 2, WTF::move(points), Color::transparentBlack);
        digest.addInteger(gradient->rows() * 16 + gradient->columns());
    }
    auto elapsed = MonotonicTime::now() - start;

    EXPECT_EQ(digest.value(), 0x77b2049421c04cc7ull) << "FirstUse checksum=0x" << std::hex << digest.value();

    if (environmentFlag("WEBKIT_RUN_BENCHMARKS") && !environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        printTiming("FirstUse"_s, elapsed.milliseconds(), 0, digest.value());
}

// MARK: - OpenType CPAL (S5)

static void appendBigEndian(Vector<uint8_t>& out, uint32_t value, unsigned bytes)
{
    for (unsigned i = bytes; i--;)
        out.append(static_cast<uint8_t>(value >> (8 * i)));
}

// A CPAL table of version 0 or 1, as many palettes as asked and as many entries in each. Version 1 has palette types.
static Vector<uint8_t> makeCPAL(Random& random, unsigned palettes, unsigned entries, bool version1)
{
    Vector<uint8_t> table;
    unsigned headerSize = version1 ? 12 + 2 * palettes + 12 : 12 + 2 * palettes;
    unsigned typesSize = version1 ? 4 * palettes : 0;
    unsigned recordsOffset = headerSize + typesSize;
    appendBigEndian(table, version1 ? 1 : 0, 2);
    appendBigEndian(table, entries, 2);
    appendBigEndian(table, palettes, 2);
    appendBigEndian(table, palettes * entries, 2);
    appendBigEndian(table, recordsOffset, 4);
    for (unsigned palette = 0; palette < palettes; ++palette)
        appendBigEndian(table, palette * entries, 2);
    if (version1) {
        appendBigEndian(table, headerSize, 4);
        appendBigEndian(table, 0, 4);
        appendBigEndian(table, 0, 4);
        for (unsigned palette = 0; palette < palettes; ++palette)
            appendBigEndian(table, palette % 3 == 1 ? 1 : palette % 3 == 2 ? 2 : 0, 4);
    }
    for (unsigned record = 0; record < palettes * entries; ++record)
        appendBigEndian(table, static_cast<uint32_t>(random.next()), 4);
    return table;
}

TEST(GraphicsValuesBench, CPALParse)
{
    Random random(11);
    Vector<Vector<uint8_t>> tables;
    uint64_t bytes = 0;
    for (unsigned i = 0; i < 200; ++i) {
        tables.append(makeCPAL(random, 1 + random.below(64), 1 + random.below(256), i % 2));
        bytes += tables.last().size();
    }
    // Tables cut short, which parse() has to refuse or accept as it does.
    for (unsigned i = 0; i < 16; ++i) {
        auto table = makeCPAL(random, 4, 8, i % 2);
        table.shrink(table.size() - 1 - random.below(table.size() / 2));
        tables.append(WTF::move(table));
    }
    runShape("CPALParse"_s, bytes, 270, 0x24e06ddd20d43c8eull, [&](Digest& digest) {
        for (auto& table : tables) {
            auto cpal = OpenTypeCPAL::parse(table.span());
            digest.addInteger(!!cpal);
            if (!cpal)
                continue;
            digest.addInteger(cpal->numberOfPalettes());
            for (size_t palette = 0; palette < cpal->numberOfPalettes(); ++palette) {
                for (auto& color : cpal->colors(palette))
                    digest.addColor(color);
            }
            for (auto& colors : { cpal->defaultColors(), cpal->colorsForLightBackground(), cpal->colorsForDarkBackground() }) {
                digest.addInteger(colors.size());
                for (auto& color : colors)
                    digest.addColor(color);
            }
        }
    });
}

#if USE(CORE_TEXT) && ENABLE(OPENTYPE_MATH)

// MARK: - OpenType MATH (S5)

// The MATH table of a real font: STIX Two Math, which the system ships (the same one FontPlatformBench names). The
// checksums are those of this font on the OS the baseline ran on; a machine without it fails the first expectation.
static constexpr float mathFontSizes[] = { 12, 16, 48 };

static FontPlatformData mathPlatformData(float size)
{
    RetainPtr name = adoptCF(CFStringCreateWithCString(kCFAllocatorDefault, "STIXTwoMath-Regular", kCFStringEncodingUTF8));
    RetainPtr ctFont = adoptCF(CTFontCreateWithName(name.get(), size, nullptr));
    return FontPlatformData(WTF::move(ctFont), size, false, false, FontOrientation::Horizontal);
}

static unsigned mathGlyphCount()
{
    return CTFontGetGlyphCount(mathPlatformData(16).ctFont());
}

TEST(GraphicsValuesBench, MathConstant)
{
    Vector<Ref<Font>> fonts;
    for (float size : mathFontSizes)
        fonts.append(Font::create(mathPlatformData(size)));
    Ref data = OpenTypeMathData::create(fonts[0]->platformData());
    EXPECT_TRUE(data->hasMathData());
    constexpr unsigned constantCount = std::to_underlying(OpenTypeMathData::MathConstant::RadicalDegreeBottomRaisePercent) + 1;
    runShape("MathConstant"_s, 3 * constantCount * 200 * 4, 2500, 0x1a24b4b473f04c17ull, [&](Digest& digest) {
        for (unsigned repeat = 0; repeat < 200; ++repeat) {
            for (auto& font : fonts) {
                for (unsigned constant = 0; constant < constantCount; ++constant)
                    digest.addFloat(data->getMathConstant(font.get(), static_cast<OpenTypeMathData::MathConstant>(constant)));
            }
        }
    });
}

TEST(GraphicsValuesBench, MathItalicCorrection)
{
    Ref font = Font::create(mathPlatformData(16));
    Ref data = OpenTypeMathData::create(font->platformData());
    EXPECT_TRUE(data->hasMathData());
    unsigned glyphs = mathGlyphCount();
    runShape("MathItalicCorrection"_s, static_cast<uint64_t>(glyphs) * 4, 3600, 0x836888990994bad2ull, [&](Digest& digest) {
        for (unsigned glyph = 0; glyph < glyphs; ++glyph)
            digest.addFloat(data->getItalicCorrection(font.get(), static_cast<Glyph>(glyph)));
    });
}

TEST(GraphicsValuesBench, MathVariants)
{
    Ref font = Font::create(mathPlatformData(16));
    Ref data = OpenTypeMathData::create(font->platformData());
    EXPECT_TRUE(data->hasMathData());
    unsigned glyphs = mathGlyphCount();
    runShape("MathVariants"_s, static_cast<uint64_t>(glyphs) * 2 * 4, 2000, 0xabb0f2443959df90ull, [&](Digest& digest) {
        for (bool isVertical : { true, false }) {
            for (unsigned glyph = 0; glyph < glyphs; ++glyph) {
                Vector<Glyph> sizeVariants;
                Vector<OpenTypeMathData::AssemblyPart> assemblyParts;
                data->getMathVariants(static_cast<Glyph>(glyph), isVertical, sizeVariants, assemblyParts);
                digest.addInteger(sizeVariants.size());
                for (Glyph variant : sizeVariants)
                    digest.addInteger(variant);
                digest.addInteger(assemblyParts.size());
                for (auto& part : assemblyParts) {
                    digest.addInteger(part.glyph);
                    digest.addInteger(part.isExtender);
                }
            }
        }
    });
}

#endif // USE(CORE_TEXT) && ENABLE(OPENTYPE_MATH)

// MARK: - SVG path data (S4)

struct SVGPathStrings {
    Vector<String> strings;
    uint64_t bytes { 0 };
};

static void appendNumber(std::string& out, Random& random, float low, float high)
{
    char buffer[32];
    SAFE_SPRINTF(std::span { buffer }, "%.3f ", random.between(low, high));
    out += buffer;
}

// One path string: commands from `commandSeed`, numbers from `numberSeed`, so two strings of the same command seed
// can be blended.
static std::string genSVGPath(uint64_t commandSeed, uint64_t numberSeed, bool relative)
{
    Random commands(commandSeed);
    Random numbers(numberSeed);
    std::string out = "M ";
    appendNumber(out, numbers, 0, 400);
    appendNumber(out, numbers, 0, 400);
    unsigned count = 4 + commands.below(28);
    for (unsigned i = 0; i < count; ++i) {
        float low = relative ? -80 : 0;
        float high = relative ? 80 : 400;
        char letter = "LHVCSQTAZ"[commands.below(9)];
        if (relative)
            letter = static_cast<char>(letter + ('a' - 'A'));
        out += letter;
        out += ' ';
        switch (letter | 0x20) {
        case 'l':
        case 't':
            appendNumber(out, numbers, low, high);
            appendNumber(out, numbers, low, high);
            break;
        case 'h':
        case 'v':
            appendNumber(out, numbers, low, high);
            break;
        case 'c':
            for (unsigned j = 0; j < 6; ++j)
                appendNumber(out, numbers, low, high);
            break;
        case 's':
        case 'q':
            for (unsigned j = 0; j < 4; ++j)
                appendNumber(out, numbers, low, high);
            break;
        case 'a':
            appendNumber(out, numbers, 1, 100);
            appendNumber(out, numbers, 1, 100);
            appendNumber(out, numbers, 0, 90);
            out += commands.chance(2) ? "1 " : "0 ";
            out += commands.chance(2) ? "1 " : "0 ";
            appendNumber(out, numbers, low, high);
            appendNumber(out, numbers, low, high);
            break;
        default:
            break;
        }
    }
    return out;
}

static String makeSVGString(const std::string& text, bool sixteenBit)
{
    auto latin1 = byteCast<Latin1Character>(std::span { text.data(), text.size() });
    if (sixteenBit) {
        Vector<char16_t> wide;
        for (auto character : latin1)
            wide.append(static_cast<char16_t>(character));
        return String { wide.span() };
    }
    return String { latin1 };
}

// Absolute and relative paths, 8-bit and 16-bit strings, arcs among the commands.
static SVGPathStrings genSVGPathStrings(uint64_t seed, unsigned count)
{
    SVGPathStrings result;
    for (unsigned i = 0; i < count; ++i) {
        auto text = genSVGPath(seed * 1000003 + i, seed * 7919 + i, i % 2);
        result.bytes += text.size();
        result.strings.append(makeSVGString(text, i % 4 >= 2));
    }
    return result;
}

TEST(GraphicsValuesBench, SVGPathParse)
{
    auto input = genSVGPathStrings(12, 2000);
    runShape("SVGPathParse"_s, input.bytes, 520, 0xd965b08168ef767dull, [&](Digest& digest) {
        for (auto& string : input.strings)
            digest.addPath(buildPathFromString(string));
    });
}

TEST(GraphicsValuesBench, SVGPathByteStream)
{
    auto input = genSVGPathStrings(13, 2000);
    runShape("SVGPathByteStream"_s, input.bytes, 350, 0x425235115cf8f1c9ull, [&](Digest& digest) {
        for (auto& string : input.strings) {
            SVGPathByteStream stream;
            digest.addInteger(buildSVGPathByteStreamFromString(string, stream, UnalteredParsing));
            digest.addPath(buildPathFromByteStream(stream));
        }
    });
}

TEST(GraphicsValuesBench, SVGPathBlend)
{
    // 1,000 pairs with the same commands and different numbers.
    Vector<SVGPathByteStream> froms;
    Vector<SVGPathByteStream> tos;
    uint64_t bytes = 0;
    for (unsigned i = 0; i < 1000; ++i) {
        auto from = genSVGPath(5000 + i, 100000 + i, i % 2);
        auto to = genSVGPath(5000 + i, 200000 + i, i % 2);
        bytes += from.size() + to.size();
        SVGPathByteStream fromStream;
        SVGPathByteStream toStream;
        buildSVGPathByteStreamFromString(makeSVGString(from, false), fromStream, UnalteredParsing);
        buildSVGPathByteStreamFromString(makeSVGString(to, false), toStream, UnalteredParsing);
        froms.append(WTF::move(fromStream));
        tos.append(WTF::move(toStream));
    }
    runShape("SVGPathBlend"_s, bytes * 11, 95, 0xb50bf854f417f05dull, [&](Digest& digest) {
        for (size_t i = 0; i < froms.size(); ++i) {
            digest.addInteger(canBlendSVGPathByteStreams(froms[i], tos[i]));
            for (unsigned step = 0; step <= 10; ++step) {
                SVGPathByteStream result;
                digest.addInteger(buildAnimatedSVGPathByteStream(froms[i], tos[i], result, step / 10.0f));
                digest.addPath(buildPathFromByteStream(result));
            }
        }
    });
}

TEST(GraphicsValuesBench, SVGPathLength)
{
    auto input = genSVGPathStrings(14, 2000);
    Vector<SVGPathByteStream> streams;
    for (auto& string : input.strings) {
        SVGPathByteStream stream;
        buildSVGPathByteStreamFromString(string, stream, UnalteredParsing);
        streams.append(WTF::move(stream));
    }
    runShape("SVGPathLength"_s, input.bytes, 5, 0xfa26dda1962a7c37ull, [&](Digest& digest) {
        for (auto& stream : streams) {
            float length = getTotalLengthOfSVGPathByteStream(stream);
            digest.addFloat(length);
            digest.addPoint(getPointAtLengthOfSVGPathByteStream(stream, length / 3));
            digest.addInteger(getSVGPathSegAtLengthFromSVGPathByteStream(stream, length / 2));
        }
    });
}

TEST(GraphicsValuesBench, SVGPathToString)
{
    auto input = genSVGPathStrings(15, 2000);
    Vector<SVGPathByteStream> streams;
    for (auto& string : input.strings) {
        SVGPathByteStream stream;
        buildSVGPathByteStreamFromString(string, stream, UnalteredParsing);
        streams.append(WTF::move(stream));
    }
    runShape("SVGPathToString"_s, input.bytes, 250, 0xce973b1befda4dd2ull, [&](Digest& digest) {
        for (auto& stream : streams) {
            String result;
            digest.addInteger(buildStringFromByteStream(stream, result, UnalteredParsing));
            digest.addInteger(result.length());
            for (auto character : StringView { result }.codeUnits())
                digest.addInteger(character);
        }
    });
}

} // namespace GraphicsValuesBench

} // namespace TestWebKitAPI
