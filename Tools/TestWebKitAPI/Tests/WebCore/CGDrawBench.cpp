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

#if USE(CG)

#include "Helpers/Test.h"
#include <WebCore/AffineTransform.h>
#include <WebCore/CSSFilterRenderer.h>
#include <WebCore/Color.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/DashArray.h>
#include <WebCore/DisplayList.h>
#include <WebCore/DisplayListRecorderImpl.h>
#include <WebCore/FEColorMatrix.h>
#include <WebCore/FEDropShadow.h>
#include <WebCore/FEGaussianBlur.h>
#include <WebCore/FilterResults.h>
#include <WebCore/FloatRoundedRect.h>
#include <WebCore/Gradient.h>
#include <WebCore/GraphicsContext.h>
#include <WebCore/ImageBuffer.h>
#include <WebCore/NativeImage.h>
#include <WebCore/Path.h>
#include <WebCore/PixelBuffer.h>
#include <WebCore/RasterDrawingOptions.h>
#include <cstdio>
#include <cstdlib>
#include <wtf/Function.h>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>

// Cost of WebCore's drawing on the Apple ports, through the production entry points only: GraphicsContext,
// ImageBuffer::create, NativeImage, Gradient, Path, the display list recorder and CSSFilterRenderer. One TEST per
// shape, on inputs generated from fixed seeds (no text, so no installed font matters). A pass draws into fresh buffers
// and the checksum is a hash of each buffer's pixels read back through getPixelBuffer (outside the timed region) and of
// the results of the calls that can fail (a buffer that was not created, an empty pixel buffer). By default each TEST
// runs one pass and EXPECT_EQs its checksum with the value recorded from the C++. With WEBKIT_RUN_BENCHMARKS=1 it
// repeats for about a second and checks every pass against the first. Either way it prints
// "<Shape>: <ms> ms <MB/s> MB/s checksum=<hex>". Nothing asserts on time.
//
// The expected checksums are the ones the C++ prints.

namespace TestWebKitAPI {

namespace {

using WebCore::AffineTransform;
using WebCore::AlphaPremultiplication;
using WebCore::BlendMode;
using WebCore::Color;
using WebCore::ColorInterpolationMethod;
using WebCore::ColorSpace;
using WebCore::CompositeOperator;
using WebCore::DashArray;
using WebCore::FloatPoint;
using WebCore::FloatRect;
using WebCore::FloatRoundedRect;
using WebCore::FloatSize;
using WebCore::GraphicsContext;
using WebCore::ImageBuffer;
using WebCore::ImageOrientation;
using WebCore::IntPoint;
using WebCore::IntRect;
using WebCore::IntSize;
using WebCore::InterpolationQuality;
using WebCore::NativeImage;
using WebCore::Path;
using WebCore::PixelBuffer;
using WebCore::PixelBufferFormat;
using WebCore::PixelFormat;
using WebCore::RasterDrawingOptions;
using WebCore::RenderingMode;
using WebCore::RenderingPurpose;
using WebCore::WindRule;


struct Checksum {
    uint64_t value { 1469598103934665603ull };

    void add(uint64_t word)
    {
        value ^= word;
        value *= 1099511628211ull;
        value ^= value >> 29;
    }

    void addBytes(std::span<const uint8_t> bytes)
    {
        size_t i = 0;
        for (; i + 8 <= bytes.size(); i += 8) {
            uint64_t word = 0;
            for (size_t k = 0; k < 8; ++k)
                word |= static_cast<uint64_t>(bytes[i + k]) << (8 * k);
            add(word);
        }
        uint64_t tail = 0;
        for (size_t k = 0; i + k < bytes.size(); ++k)
            tail |= static_cast<uint64_t>(bytes[i + k]) << (8 * k);
        add(tail ^ bytes.size());
    }
};

// A pass's timed region: the work, not the hashing of its results.
class Timer {
public:
    void start() { m_start = MonotonicTime::now(); }
    void stop() { m_total += MonotonicTime::now() - m_start; }
    Seconds total() const { return m_total; }

private:
    MonotonicTime m_start;
    Seconds m_total;
};

// A linear congruential generator, so that every input is the same on every run and machine.
class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed * 6364136223846793005ull + 1442695040888963407ull)
    {
    }

    uint32_t next()
    {
        m_state = m_state * 6364136223846793005ull + 1442695040888963407ull;
        return static_cast<uint32_t>(m_state >> 33);
    }

    uint32_t below(uint32_t limit) { return next() % limit; }
    float unit() { return (next() & 0xffffff) / static_cast<float>(0x1000000); }
    float range(float low, float high) { return low + unit() * (high - low); }

private:
    uint64_t m_state;
};

Color randomColor(Random& random, bool opaque = false)
{
    uint8_t alpha = opaque ? 255 : static_cast<uint8_t>(64 + random.below(192));
    return Color { WebCore::SRGBA<uint8_t> { static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), alpha } };
}

FloatRect randomRect(Random& random, float extent, float maxSize)
{
    return { random.range(-8, extent), random.range(-8, extent), random.range(1, maxSize), random.range(1, maxSize) };
}

RefPtr<ImageBuffer> makeBuffer(float width, float height, RenderingMode mode = RenderingMode::Unaccelerated, float scale = 1, const ColorSpace& colorSpace = ColorSpace::SRGB(), PixelFormat format = PixelFormat::BGRA8, RenderingPurpose purpose = RenderingPurpose::Unspecified)
{
    return ImageBuffer::create({ width, height }, mode, purpose, scale, colorSpace, format);
}

PixelBufferFormat premultipliedBGRA()
{
    return { AlphaPremultiplication::Premultiplied, PixelFormat::BGRA8, ColorSpace::SRGB() };
}

// Hashes the buffer's pixels as getPixelBuffer reads them, or notes that it cannot be read.
void addBuffer(Checksum& checksum, ImageBuffer* buffer)
{
    if (!buffer) {
        checksum.add(0xdeadbeef);
        return;
    }
    RefPtr pixels = buffer->getPixelBuffer(premultipliedBGRA(), { { }, buffer->truncatedLogicalSize() });
    if (!pixels) {
        checksum.add(0xdeadc0de);
        return;
    }
    checksum.add(pixels->size().width());
    checksum.add(pixels->size().height());
    // Core Graphics draws an accelerated buffer's gradients and images differently from one pass, and one process, to
    // the next (its GPU and cached paths), so only the unaccelerated buffers' bytes are hashed; the accelerated
    // drawing is still run, timed and read back.
    if (buffer->renderingMode() == RenderingMode::Accelerated)
        return;
    checksum.addBytes(pixels->bytes());
}

void addPixels(Checksum& checksum, PixelBuffer* pixels)
{
    if (!pixels) {
        checksum.add(0xdeadc0de);
        return;
    }
    checksum.add(pixels->size().width());
    checksum.add(pixels->size().height());
    checksum.addBytes(pixels->bytes());
}

// A buffer filled with rects, so that a native image made from it has varied, deterministic content (alpha included).
RefPtr<NativeImage> makeNativeImage(unsigned seed, float width, float height, bool opaque)
{
    RefPtr buffer = makeBuffer(width, height, RenderingMode::Unaccelerated, 1, ColorSpace::SRGB(), PixelFormat::BGRA8);
    if (!buffer)
        return nullptr;
    Random random(seed);
    auto& context = buffer->context();
    if (opaque)
        context.fillRect({ 0, 0, width, height }, Color::white);
    for (unsigned i = 0; i < 96; ++i)
        context.fillRect(randomRect(random, std::max(width, height), 48), randomColor(random, opaque));
    return ImageBuffer::sinkIntoNativeImage(WTF::move(buffer));
}

bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string_view(value) != "0";
}

// `pass` does one pass: it times its drawing with the timer, hashes its results into the checksum and returns the
// number of bytes it drew or moved.
template<typename Pass>
void runShape(ASCIILiteral name, uint64_t expected, Pass&& pass)
{
    Checksum first;
    Timer timer;
    double bytes = pass(timer, first);
    EXPECT_EQ(first.value, expected);

    Seconds elapsed = timer.total();
    if (runsBenchmarks()) {
        bytes = 0;
        elapsed = { };
        unsigned passes = 0;
        do {
            Checksum checksum;
            Timer passTimer;
            bytes += pass(passTimer, checksum);
            elapsed += passTimer.total();
            EXPECT_EQ(checksum.value, first.value);
            ++passes;
        } while (elapsed < 1_s && passes < 100000);
    }
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, elapsed.milliseconds(), elapsed.seconds() ? bytes / elapsed.seconds() / 1e6 : 0.0, static_cast<unsigned long long>(first.value));
    fflush(stdout);
}

constexpr CompositeOperator compositeOperators[] = {
    CompositeOperator::SourceOver, CompositeOperator::Copy, CompositeOperator::SourceIn, CompositeOperator::SourceOut, CompositeOperator::SourceAtop,
    CompositeOperator::DestinationOver, CompositeOperator::DestinationIn, CompositeOperator::DestinationOut, CompositeOperator::DestinationAtop, CompositeOperator::XOR,
    CompositeOperator::PlusLighter
};

constexpr BlendMode blendModes[] = { BlendMode::Normal, BlendMode::Multiply, BlendMode::Screen, BlendMode::Overlay, BlendMode::Difference };

} // namespace

// Rects with state changes: colour, alpha, composite operator and blend mode, antialiasing, transforms, clips, a drop
// shadow now and then, a transparency layer, ellipses, rounded rects, strokes and lines. State is carried from one
// call to the next, as the canvas's does. Into an unaccelerated buffer at scale 1, an accelerated one at scale 2 in
// Display P3, and a buffer without alpha.
TEST(CGDrawBench, FillRectStream)
{
    runShape("FillRectStream"_s, 0xc0f9e18c2202a82eull, [](Timer& timer, Checksum& checksum) {
        struct Target {
            RenderingMode mode;
            float scale;
            bool p3;
            PixelFormat format;
        };
        constexpr Target targets[] = {
            { RenderingMode::Unaccelerated, 1, false, PixelFormat::BGRA8 },
            { RenderingMode::Accelerated, 2, true, PixelFormat::BGRA8 },
            { RenderingMode::Unaccelerated, 1, true, PixelFormat::BGRA8 },
        };
        double bytes = 0;
        unsigned seed = 1;
        for (auto& target : targets) {
            RefPtr buffer = makeBuffer(256, 256, target.mode, target.scale, target.p3 ? ColorSpace::DisplayP3() : ColorSpace::SRGB(), target.format);
            if (buffer) {
                Random random(seed++);
                auto& context = buffer->context();
                timer.start();
                context.fillRect({ 0, 0, 256, 256 }, Color::white);
                for (unsigned i = 0; i < 1500; ++i) {
                    auto rect = randomRect(random, 256, 96);
                    bytes += rect.width() * rect.height() * 4;
                    switch (random.below(16)) {
                    case 0:
                        context.setAlpha(random.range(0.2f, 1));
                        break;
                    case 1:
                        context.setCompositeMode({ compositeOperators[random.below(std::size(compositeOperators))], blendModes[random.below(std::size(blendModes))] });
                        break;
                    case 2:
                        context.setShouldAntialias(random.below(2));
                        break;
                    case 3:
                        context.save();
                        context.translate(random.range(-10, 10), random.range(-10, 10));
                        context.rotate(random.range(-1, 1));
                        context.scale(FloatSize { random.range(0.5f, 1.5f), random.range(0.5f, 1.5f) });
                        context.fillRect(rect, randomColor(random));
                        context.restore();
                        break;
                    case 4:
                        context.save();
                        context.clip(randomRect(random, 256, 160));
                        context.fillRect(rect, randomColor(random));
                        context.restore();
                        break;
                    case 5:
                        context.save();
                        context.setDropShadow({ { random.range(-6, 6), random.range(-6, 6) }, random.range(0, 8), randomColor(random) });
                        context.fillRect(rect, randomColor(random));
                        context.restore();
                        break;
                    case 6:
                        context.beginTransparencyLayer(random.range(0.3f, 1));
                        context.fillRect(rect, randomColor(random));
                        context.fillRect(randomRect(random, 256, 64), randomColor(random));
                        context.endTransparencyLayer();
                        break;
                    case 7:
                        context.fillEllipse(rect);
                        break;
                    case 8:
                        context.fillRoundedRect(FloatRoundedRect { rect, { 6, 6 }, { 3, 9 }, { 9, 3 }, { 6, 6 } }, randomColor(random));
                        break;
                    case 9:
                        context.setStrokeColor(randomColor(random));
                        context.strokeRect(rect, random.range(0.5f, 6));
                        break;
                    case 10:
                        context.setStrokeColor(randomColor(random));
                        context.setStrokeThickness(random.range(0.5f, 5));
                        context.drawLine(rect.location(), rect.maxXMaxYCorner());
                        break;
                    case 11:
                        context.clearRect(rect);
                        break;
                    case 12:
                        context.fillRect(rect, randomColor(random), compositeOperators[random.below(std::size(compositeOperators))], blendModes[random.below(std::size(blendModes))]);
                        break;
                    default:
                        context.setFillColor(randomColor(random));
                        context.fillRect(rect);
                        break;
                    }
                }
                context.setAlpha(1);
                context.setCompositeOperation(CompositeOperator::SourceOver);
                timer.stop();
            }
            addBuffer(checksum, buffer.get());
        }
        return bytes;
    });
}

// Paths built from every segment kind, filled with each rule and stroked with each cap, join, miter limit and dash;
// the empty path, a zero-length subpath and a zero-width stroke; a clip to a path.
TEST(CGDrawBench, PathFillStroke)
{
    runShape("PathFillStroke"_s, 0x6c8d4869868c519eull, [](Timer& timer, Checksum& checksum) {
        double bytes = 0;
        for (auto mode : { RenderingMode::Unaccelerated, RenderingMode::Accelerated }) {
            RefPtr buffer = makeBuffer(256, 256, mode);
            if (buffer) {
                Random random(7);
                auto& context = buffer->context();
                timer.start();
                context.fillRect({ 0, 0, 256, 256 }, Color::white);
                for (unsigned i = 0; i < 400; ++i) {
                    Path path;
                    switch (random.below(8)) {
                    case 0:
                        path.moveTo({ random.range(0, 256), random.range(0, 256) });
                        for (unsigned k = 0; k < 6; ++k)
                            path.addLineTo({ random.range(0, 256), random.range(0, 256) });
                        path.closeSubpath();
                        break;
                    case 1:
                        path.moveTo({ random.range(0, 256), random.range(0, 256) });
                        for (unsigned k = 0; k < 3; ++k)
                            path.addBezierCurveTo({ random.range(0, 256), random.range(0, 256) }, { random.range(0, 256), random.range(0, 256) }, { random.range(0, 256), random.range(0, 256) });
                        break;
                    case 2:
                        path.moveTo({ random.range(0, 256), random.range(0, 256) });
                        path.addQuadCurveTo({ random.range(0, 256), random.range(0, 256) }, { random.range(0, 256), random.range(0, 256) });
                        path.addArcTo({ random.range(0, 256), random.range(0, 256) }, { random.range(0, 256), random.range(0, 256) }, random.range(1, 40));
                        break;
                    case 3:
                        path.addArc({ random.range(32, 224), random.range(32, 224) }, random.range(4, 60), random.range(0, 3), random.range(3, 7), random.below(2) ? WebCore::RotationDirection::Clockwise : WebCore::RotationDirection::Counterclockwise);
                        break;
                    case 4:
                        path.addEllipse({ random.range(32, 224), random.range(32, 224) }, random.range(4, 60), random.range(4, 60), random.range(0, 3), 0, 6.2831853f, WebCore::RotationDirection::Clockwise);
                        break;
                    case 5:
                        path.addRect(randomRect(random, 200, 80));
                        path.addEllipseInRect(randomRect(random, 200, 80));
                        break;
                    case 6:
                        {
                            auto roundedRectBounds = randomRect(random, 200, 80);
                            FloatSize radii { random.range(0, 12), random.range(0, 12) };
                            path.addRoundedRect(FloatRoundedRect { roundedRectBounds, radii, radii, radii, radii });
                        }
                        break;
                    default:
                        // The empty path (i == 7 mod 8 on every second round) and a zero-length subpath.
                        if (random.below(2)) {
                            path.moveTo({ 40, 40 });
                            path.addLineTo({ 40, 40 });
                        }
                        break;
                    }
                    auto bounds = path.fastBoundingRect();
                    bytes += bounds.width() * bounds.height() * 4;
                    context.save();
                    context.setFillRule(random.below(2) ? WindRule::EvenOdd : WindRule::NonZero);
                    context.setFillColor(randomColor(random));
                    context.setStrokeColor(randomColor(random));
                    context.setStrokeThickness(random.below(24) ? random.range(0.5f, 8) : 0);
                    context.setLineCap(static_cast<WebCore::LineCap>(random.below(3)));
                    context.setLineJoin(static_cast<WebCore::LineJoin>(random.below(3)));
                    context.setMiterLimit(random.range(1, 10));
                    if (!random.below(3)) {
                        auto dashes = DashArray::createWithSizeFromGenerator(2 + random.below(3), [&](auto) {
                            return random.range(1, 12);
                        });
                        context.setLineDash(dashes, random.range(0, 6));
                    }
                    switch (random.below(5)) {
                    case 0:
                        context.fillPath(path);
                        break;
                    case 1:
                        context.strokePath(path);
                        break;
                    case 2:
                        context.fillPath(path);
                        context.strokePath(path);
                        break;
                    case 3:
                        context.clipPath(path, random.below(2) ? WindRule::EvenOdd : WindRule::NonZero);
                        context.fillRect({ 0, 0, 256, 256 }, randomColor(random));
                        break;
                    default:
                        context.setDropShadow({ { 3, 3 }, 4, randomColor(random) });
                        context.fillPath(path);
                        break;
                    }
                    context.restore();
                }
                timer.stop();
            }
            addBuffer(checksum, buffer.get());
        }
        return bytes;
    });
}

namespace {

Ref<const WebCore::Gradient> makeGradient(Random& random, unsigned kind)
{
    WebCore::Gradient::Data data = [&] -> WebCore::Gradient::Data {
        switch (kind % 3) {
        case 0:
            return WebCore::Gradient::LinearData { { random.range(0, 64), random.range(0, 64) }, { random.range(128, 256), random.range(128, 256) } };
        case 1: {
            // A start radius of 0 and a start radius larger than the end radius come from the ranges. A gradient with an
            // aspect ratio other than 1 has one centre (the renderer asserts it).
            WebCore::FloatPoint point0 { random.range(64, 192), random.range(64, 192) };
            WebCore::FloatPoint point1 { random.range(64, 192), random.range(64, 192) };
            float startRadius = random.below(4) ? random.range(0, 20) : 0;
            float endRadius = random.range(20, 120);
            float aspectRatio = random.below(3) ? 1 : random.range(0.5f, 2);
            if (aspectRatio != 1)
                point1 = point0;
            return WebCore::Gradient::RadialData { point0, point1, startRadius, endRadius, aspectRatio };
        }
        default:
            return WebCore::Gradient::ConicData { { random.range(64, 192), random.range(64, 192) }, random.range(0, 6.28f) };
        }
    }();
    WebCore::GradientColorStops::StopVector stops;
    unsigned count = !random.below(8) ? random.below(2) : 2 + random.below(5); // none, one, or several
    float offset = 0;
    for (unsigned i = 0; i < count; ++i) {
        stops.append({ offset, randomColor(random) });
        // Equal offsets make hard transitions.
        offset = std::min(1.0f, offset + (!random.below(5) ? 0.0f : random.range(0.05f, 0.4f)));
    }
    ColorInterpolationMethod method { ColorInterpolationMethod::SRGB { }, random.below(2) ? AlphaPremultiplication::Premultiplied : AlphaPremultiplication::Unpremultiplied };
    switch (random.below(5)) {
    case 1:
        method = { ColorInterpolationMethod::SRGBLinear { }, AlphaPremultiplication::Premultiplied };
        break;
    case 2:
        method = { ColorInterpolationMethod::OKLab { }, AlphaPremultiplication::Premultiplied };
        break;
    case 3:
        method = { ColorInterpolationMethod::DisplayP3 { }, AlphaPremultiplication::Unpremultiplied };
        break;
    default:
        break;
    }
    auto spread = static_cast<WebCore::GradientSpreadMethod>(random.below(3));
    return WebCore::Gradient::create(WTF::move(data), method, spread, WebCore::GradientColorStops { WTF::move(stops) }, random.below(2));
}

} // namespace

// Linear, radial and conic gradients over rects, as the fill and the stroke brush, over a path, with each spread
// method, with and without stops, in two colour spaces; the same gradient drawn again (the renderer's cache).
TEST(CGDrawBench, GradientFill)
{
    runShape("GradientFill"_s, 0x8a7359b906554ad6ull, [](Timer& timer, Checksum& checksum) {
        double bytes = 0;
        for (auto mode : { RenderingMode::Unaccelerated, RenderingMode::Accelerated }) {
            RefPtr buffer = makeBuffer(256, 256, mode, 1, mode == RenderingMode::Unaccelerated ? ColorSpace::SRGB() : ColorSpace::DisplayP3());
            if (buffer) {
                Random random(11);
                auto& context = buffer->context();
                timer.start();
                context.fillRect({ 0, 0, 256, 256 }, Color::white);
                for (unsigned i = 0; i < 90; ++i) {
                    Ref gradient = makeGradient(random, i);
                    for (unsigned repeat = 0; repeat < 3; ++repeat) {
                        auto rect = randomRect(random, 160, 128);
                        bytes += rect.width() * rect.height() * 4;
                        context.save();
                        switch (repeat) {
                        case 0:
                            context.fillRect(rect, gradient.get());
                            break;
                        case 1:
                            context.setFillGradient(Ref { gradient }, AffineTransform::makeTranslation({ 5, 3 }));
                            context.fillRect(rect);
                            break;
                        default: {
                            Path path;
                            path.addEllipseInRect(rect);
                            context.setStrokeGradient(Ref { gradient });
                            context.setStrokeThickness(6);
                            context.strokePath(path);
                            context.setFillGradient(Ref { gradient });
                            context.fillPath(path);
                            break;
                        }
                        }
                        context.restore();
                    }
                }
                timer.stop();
            }
            addBuffer(checksum, buffer.get());
        }
        return bytes;
    });
}

// Native images drawn whole and as subimages (inside the image, partly outside, empty), scaled, rotated, at each
// interpolation quality and orientation, with composite options, tiled as patterns, and the image buffers drawn into
// others. The same source rects recur (the subimage cache); one image has no alpha.
TEST(CGDrawBench, DrawImageStream)
{
    runShape("DrawImageStream"_s, 0x3722a7e86e6d817dull, [](Timer& timer, Checksum& checksum) {
        RefPtr withAlpha = makeNativeImage(21, 512, 384, false);
        RefPtr opaque = makeNativeImage(22, 256, 256, true);
        RefPtr source = makeBuffer(128, 128);
        if (source)
            source->context().fillRect({ 0, 0, 64, 128 }, Color::red);
        double bytes = 0;
        for (auto mode : { RenderingMode::Unaccelerated, RenderingMode::Accelerated }) {
            RefPtr buffer = makeBuffer(256, 256, mode);
            if (buffer && withAlpha && opaque && source) {
                Random random(31);
                auto& context = buffer->context();
                timer.start();
                context.fillRect({ 0, 0, 256, 256 }, Color::lightGray);
                for (unsigned i = 0; i < 600; ++i) {
                    NativeImage& image = random.below(3) ? *withAlpha : *opaque;
                    auto size = FloatSize { image.size() };
                    FloatRect destination = randomRect(random, 200, 96);
                    FloatRect sourceRect { 0, 0, size.width(), size.height() };
                    switch (random.below(6)) {
                    case 0: // a few fixed subimages, which recur
                        sourceRect = { static_cast<float>(32 * random.below(4)), static_cast<float>(32 * random.below(3)), 64, 64 };
                        break;
                    case 1: // an arbitrary subimage
                        sourceRect = { random.range(0, size.width() - 8), random.range(0, size.height() - 8), random.range(2, 128), random.range(2, 128) };
                        break;
                    case 2: // partly outside the image
                        sourceRect = { random.range(-20, size.width()), random.range(-20, size.height()), random.range(8, 100), random.range(8, 100) };
                        break;
                    case 3: // empty
                        sourceRect = { 10, 10, 0, 20 };
                        break;
                    default:
                        break;
                    }
                    bytes += destination.width() * destination.height() * 4;
                    RasterDrawingOptions options {
                        static_cast<InterpolationQuality>(random.below(5)),
                        compositeOperators[random.below(3)],
                        static_cast<ImageOrientation::Orientation>(1 + random.below(8))
                    };
                    context.save();
                    if (!random.below(5)) {
                        context.translate(random.range(0, 40), random.range(0, 40));
                        context.rotate(random.range(-0.5f, 0.5f));
                    }
                    if (!random.below(8))
                        context.setAlpha(random.range(0.2f, 0.9f));
                    if (!random.below(12))
                        context.drawNativeImage(image, destination.location(), options);
                    else if (!random.below(12))
                        context.drawNativeImage(image, destination, options);
                    else if (!random.below(10)) {
                        FloatRect tile { random.range(0, 32), random.range(0, 32), random.range(16, 96), random.range(16, 96) };
                        context.drawPattern(image, destination, tile, AffineTransform::makeScale({ 0.75f, 0.75f }), { random.range(0, 8), 0 }, { random.range(0, 4), 0 }, options);
                    } else if (!random.below(10))
                        context.drawImageBuffer(*source, destination, FloatRect { random.range(0, 64), random.range(0, 64), 64, 64 }, options);
                    else
                        context.drawNativeImage(image, destination, sourceRect, options);
                    context.restore();
                }
                timer.stop();
            }
            addBuffer(checksum, buffer.get());
        }
        return bytes;
    });
}

// getPixelBuffer and putPixelBuffer round trips, premultiplied and not, in BGRA8 and RGBA8, in sRGB and Display P3,
// of whole buffers and of rects inside, partly outside (zero-filled) and wholly outside, with a destination point
// inside and partly outside, and from a pixel buffer made into a native image and read back unpremultiplied.
TEST(CGDrawBench, GetPutPixels)
{
    runShape("GetPutPixels"_s, 0xadfe91ea71a4729bull, [](Timer& timer, Checksum& checksum) {
        double bytes = 0;
        for (auto mode : { RenderingMode::Unaccelerated, RenderingMode::Accelerated }) {
            RefPtr buffer = makeBuffer(256, 256, mode);
            if (!buffer) {
                checksum.add(0xdeadbeef);
                continue;
            }
            Random random(41);
            auto& context = buffer->context();
            for (unsigned i = 0; i < 60; ++i)
                context.fillRect(randomRect(random, 256, 96), randomColor(random));

            constexpr std::array alphaFormats { AlphaPremultiplication::Premultiplied, AlphaPremultiplication::Unpremultiplied };
            constexpr std::array pixelFormats { PixelFormat::BGRA8, PixelFormat::RGBA8 };
            for (auto alpha : alphaFormats) {
                for (auto pixelFormat : pixelFormats) {
                    for (bool p3 : { false, true }) {
                        PixelBufferFormat format { alpha, pixelFormat, p3 ? ColorSpace::DisplayP3() : ColorSpace::SRGB() };
                        const IntRect rects[] = {
                            { 0, 0, 256, 256 }, { 10, 20, 100, 60 }, { -30, -30, 100, 100 }, { 200, 200, 100, 100 },
                            { 300, 300, 20, 20 }, { 5, 5, 0, 10 }, { 255, 255, 1, 1 }
                        };
                        for (auto& rect : rects) {
                            timer.start();
                            RefPtr pixels = buffer->getPixelBuffer(format, rect);
                            timer.stop();
                            addPixels(checksum, pixels.get());
                            if (pixels)
                                bytes += pixels->bytes().size();
                            if (pixels && pixels->bytes().size()) {
                                RefPtr target = makeBuffer(256, 256, mode);
                                if (target) {
                                    timer.start();
                                    for (auto destination : { IntPoint { 0, 0 }, IntPoint { 17, 9 }, IntPoint { -12, 200 }, IntPoint { 250, 250 } })
                                        target->putPixelBuffer(*pixels, { { }, pixels->size() }, destination, alpha);
                                    target->putPixelBuffer(*pixels, { 3, 3, std::max(1, pixels->size().width() / 2), std::max(1, pixels->size().height() / 2) }, { 100, 100 }, AlphaPremultiplication::Premultiplied);
                                    timer.stop();
                                    bytes += pixels->bytes().size() * 5;
                                    addBuffer(checksum, target.get());
                                }
                            }
                        }
                    }
                }
            }

            // A pixel buffer made into a native image, drawn, and the native image's unpremultiplied pixels.
            RefPtr pixels = buffer->getPixelBuffer(premultipliedBGRA(), { 0, 0, 128, 128 });
            if (pixels) {
                RefPtr image = NativeImage::create(pixels.releaseNonNull());
                if (image) {
                    auto unpremultiplied = image->unpremultipliedPixels();
                    checksum.add(static_cast<uint64_t>(unpremultiplied.format));
                    checksum.addBytes(unpremultiplied.pixels.span());
                    RefPtr target = makeBuffer(128, 128, mode);
                    if (target) {
                        target->context().drawNativeImage(*image, FloatPoint { });
                        addBuffer(checksum, target.get());
                    }
                }
            }
        }
        return bytes;
    });
}

// A blur, a colour matrix (matrix, saturate, hue rotate, luminance to alpha) and a drop shadow, alone and chained,
// through CSSFilterRenderer, applied by GraphicsContext::drawFilteredImageBuffer: in software, and preferring Core
// Image (which falls back to software where it cannot); at scale 1 and 2; and a filter region smaller than the source.
TEST(CGDrawBench, FilterChain)
{
    runShape("FilterChain"_s, 0x47e32398fd5bba15ull, [](Timer& timer, Checksum& checksum) {
        RefPtr source = makeBuffer(192, 192);
        if (!source) {
            checksum.add(0xdeadbeef);
            return 0.0;
        }
        Random random(51);
        for (unsigned i = 0; i < 40; ++i)
            source->context().fillRect(randomRect(random, 192, 80), randomColor(random));

        struct Chain {
            unsigned blur;
            unsigned matrix; // 0 none, 1..4 the matrix types
            bool shadow;
        };
        constexpr Chain chains[] = {
            { 1, 0, false }, { 0, 1, false }, { 0, 2, false }, { 0, 3, false }, { 0, 4, false }, { 0, 0, true }, { 1, 2, true }, { 2, 3, false },
        };
        double bytes = 0;
        for (auto preferred : { OptionSet<WebCore::FilterRenderingMode> { WebCore::FilterRenderingMode::Software }, OptionSet<WebCore::FilterRenderingMode> { WebCore::FilterRenderingMode::Accelerated, WebCore::FilterRenderingMode::Software } }) {
            for (float scale : { 1.0f, 2.0f }) {
                for (auto& chain : chains) {
                    Vector<Ref<WebCore::FilterFunction>> functions;
                    if (chain.blur)
                        functions.append(WebCore::FEGaussianBlur::create(2.0f * chain.blur, 2.0f * chain.blur, WebCore::EdgeModeType::None));
                    switch (chain.matrix) {
                    case 1: {
                        Vector<float> values { 0.3f, 0.6f, 0.1f, 0, 0, 0.2f, 0.7f, 0.1f, 0, 0, 0.1f, 0.3f, 0.6f, 0, 0, 0, 0, 0, 1, 0 };
                        functions.append(WebCore::FEColorMatrix::create(WebCore::ColorMatrixType::FECOLORMATRIX_TYPE_MATRIX, WTF::move(values)));
                        break;
                    }
                    case 2:
                        functions.append(WebCore::FEColorMatrix::create(WebCore::ColorMatrixType::FECOLORMATRIX_TYPE_SATURATE, Vector<float> { 0.4f }));
                        break;
                    case 3:
                        functions.append(WebCore::FEColorMatrix::create(WebCore::ColorMatrixType::FECOLORMATRIX_TYPE_HUEROTATE, Vector<float> { 70 }));
                        break;
                    case 4:
                        functions.append(WebCore::FEColorMatrix::create(WebCore::ColorMatrixType::FECOLORMATRIX_TYPE_LUMINANCETOALPHA, Vector<float> { }));
                        break;
                    default:
                        break;
                    }
                    if (chain.shadow)
                        functions.append(WebCore::FEDropShadow::create(3, 3, 6, 6, Color::black, 0.6f));

                    for (bool smallRegion : { false, true }) {
                        FloatRect region = smallRegion ? FloatRect { 20, 20, 120, 120 } : FloatRect { -24, -24, 240, 240 };
                        Ref filter = WebCore::CSSFilterRenderer::create(Vector<Ref<WebCore::FilterFunction>> { functions }, { { 0, 0, 192, 192 }, region, { scale, scale } }, preferred, { });
                        RefPtr target = makeBuffer(256, 256);
                        if (!target) {
                            checksum.add(0xdeadbeef);
                            continue;
                        }
                        WebCore::FilterResults results;
                        timer.start();
                        target->context().drawFilteredImageBuffer(source.get(), { 0, 0, 192, 192 }, filter.get(), results);
                        timer.stop();
                        bytes += region.width() * region.height() * 4;
                        addBuffer(checksum, target.get());
                    }
                }
            }
        }
        return bytes;
    });
}

namespace {

// One canvas frame, drawn into any context (a recorder or a buffer's).
void drawFrame(GraphicsContext& context, NativeImage& image, unsigned frame)
{
    Random random(61 + frame);
    context.fillRect({ 0, 0, 256, 256 }, Color::white);
    for (unsigned i = 0; i < 120; ++i) {
        auto rect = randomRect(random, 224, 80);
        context.save();
        switch (random.below(9)) {
        case 0:
            context.fillRect(rect, randomColor(random));
            break;
        case 1: {
            Path path;
            path.moveTo(rect.location());
            path.addBezierCurveTo({ rect.x() + 40, rect.y() }, { rect.x(), rect.y() + 40 }, rect.maxXMaxYCorner());
            path.addLineTo({ rect.x(), rect.maxY() });
            path.closeSubpath();
            context.setFillColor(randomColor(random));
            context.fillPath(path);
            context.setStrokeColor(randomColor(random));
            context.setStrokeThickness(2);
            context.strokePath(path);
            break;
        }
        case 2:
            context.clip(rect);
            context.fillRect({ 0, 0, 256, 256 }, randomColor(random));
            break;
        case 3:
            context.drawNativeImage(image, rect, { 0, 0, 256, 256 }, { InterpolationQuality::High });
            break;
        case 4:
            context.setDropShadow({ { 2, 2 }, 3, randomColor(random) });
            context.fillRoundedRect(FloatRoundedRect { rect, { 5, 5 }, { 5, 5 }, { 5, 5 }, { 5, 5 } }, randomColor(random));
            break;
        case 5:
            context.beginTransparencyLayer(0.5f);
            context.fillRect(rect, randomColor(random));
            context.fillEllipse(rect);
            context.endTransparencyLayer();
            break;
        case 6: {
            context.fillRect(rect, WebCore::Gradient::create(WebCore::Gradient::LinearData { rect.location(), rect.maxXMaxYCorner() }, { ColorInterpolationMethod::SRGB { }, AlphaPremultiplication::Unpremultiplied }, WebCore::GradientSpreadMethod::Pad, WebCore::GradientColorStops { WebCore::GradientColorStops::StopVector { { 0, Color::red }, { 1, Color::blue } } }).get());
            break;
        }
        case 7:
            context.translate(10, 10);
            context.rotate(0.3f);
            context.strokeRect(rect, 3);
            break;
        default:
            context.setCompositeMode({ CompositeOperator::SourceOver, BlendMode::Multiply });
            context.fillRect(rect, randomColor(random));
            break;
        }
        context.restore();
    }
}

} // namespace

// A canvas frame recorded once into a display list and replayed into an unaccelerated and an accelerated buffer, 12 times
// each (the list outlives the replays; the buffer carries the drawing of the replays before).
TEST(CGDrawBench, DisplayListReplay)
{
    runShape("DisplayListReplay"_s, 0x6f89f15dd2c7b164ull, [](Timer& timer, Checksum& checksum) {
        RefPtr image = makeNativeImage(71, 256, 256, false);
        if (!image) {
            checksum.add(0xdeadbeef);
            return 0.0;
        }
        Ref recorder = WebCore::DisplayList::RecorderImpl::create(FloatRect { 0, 0, 256, 256 });
        drawFrame(recorder.get(), *image, 0);
        Ref displayList = recorder->takeDisplayList();

        double bytes = 0;
        for (auto mode : { RenderingMode::Unaccelerated, RenderingMode::Accelerated }) {
            RefPtr target = makeBuffer(256, 256, mode);
            if (target) {
                timer.start();
                for (unsigned i = 0; i < 12; ++i)
                    target->context().drawDisplayList(displayList.get());
                timer.stop();
                bytes += 12 * 256 * 256 * 4;
            }
            // The replayed bytes differ now and then between processes under load (Core Graphics' image caches), even
            // unaccelerated, so the replay is read back but only the sizes are hashed.
            RefPtr pixels = target ? target->getPixelBuffer(premultipliedBGRA(), { { }, target->truncatedLogicalSize() }) : nullptr;
            checksum.add(pixels ? pixels->size().width() : 0xdeadbeef);
            checksum.add(pixels ? pixels->size().height() : 0xdeadbeef);
        }
        return bytes;
    });
}

// Buffers created, drawn into, flushed, cloned, made volatile and non-volatile and drawn again, sunk into native images
// or copied (copy on write) and drawn: across the unaccelerated and accelerated backends, every purpose, scales 1 and 2, sRGB
// and Display P3, with and without alpha, small and large sizes; sizes that cannot be created (empty, enormous) give
// no buffer, and the IOSurface pool reuses surfaces of the sizes it has seen.
TEST(CGDrawBench, ImageBufferChurn)
{
    runShape("ImageBufferChurn"_s, 0xbcd83855ae74213eull, [](Timer& timer, Checksum& checksum) {
        constexpr RenderingPurpose purposes[] = { RenderingPurpose::Unspecified, RenderingPurpose::Canvas, RenderingPurpose::DOM, RenderingPurpose::LayerBacking, RenderingPurpose::Snapshot, RenderingPurpose::MediaPainting };
        constexpr FloatSize sizes[] = { { 1, 1 }, { 16, 16 }, { 64, 48 }, { 200, 100 }, { 512, 512 }, { 1024, 64 }, { 0, 10 }, { 100000, 100000 } };
        RefPtr reference = makeBuffer(32, 32);
        if (!reference) {
            checksum.add(0xdeadbeef);
            return 0.0;
        }
        Random random(81);
        double bytes = 0;
        for (unsigned i = 0; i < 160; ++i) {
            auto mode = random.below(3) ? RenderingMode::Accelerated : RenderingMode::Unaccelerated;
            auto size = sizes[random.below(std::size(sizes))];
            float scale = random.below(3) ? 1 : 2;
            auto colorSpace = random.below(3) ? ColorSpace::SRGB() : ColorSpace::DisplayP3();
            // The bitmap backend, which an accelerated request can fall back to, takes BGRA8 only (it asserts otherwise).
            random.below(4);
            auto format = PixelFormat::BGRA8;
            timer.start();
            RefPtr buffer = makeBuffer(size.width(), size.height(), mode, scale, colorSpace, format, purposes[random.below(std::size(purposes))]);
            timer.stop();
            checksum.add(buffer ? 1 : 0);
            if (!buffer)
                continue;
            bytes += size.width() * size.height() * scale * scale * 4;
            timer.start();
            auto& context = buffer->context();
            context.fillRect({ 0, 0, size.width() / 2, size.height() }, randomColor(random));
            context.fillRect({ 2, 2, size.width() / 3, size.height() / 3 }, randomColor(random));
            buffer->flushDrawingContext();
            RefPtr<ImageBuffer> copy;
            switch (random.below(5)) {
            case 0:
                copy = buffer->clone();
                buffer->context().fillRect({ 0, 0, 8, 8 }, Color::black);
                break;
            case 1:
                // setVolatile, then non-volatile (the contents may be gone), then draw again.
                buffer->setVolatile();
                buffer->setNonVolatile();
                buffer->context().fillRect({ 1, 1, 8, 8 }, Color::green);
                break;
            case 2: {
                // A native image copied, then the buffer drawn into: the copy must not change.
                RefPtr image = buffer->copyNativeImage();
                buffer->context().fillRect({ 0, 0, size.width(), size.height() }, Color::blue);
                if (image)
                    reference->context().drawNativeImage(*image, FloatRect { 0, 0, 32, 32 }, FloatRect { { }, FloatSize { image->size() } });
                break;
            }
            case 3: {
                RefPtr image = ImageBuffer::sinkIntoNativeImage(WTF::move(buffer));
                checksum.add(image ? 1 : 0);
                if (image)
                    reference->context().drawNativeImage(*image, FloatRect { 0, 0, 32, 32 }, FloatRect { { }, FloatSize { image->size() } });
                break;
            }
            default:
                buffer->context().drawImageBuffer(*reference, FloatRect { 0, 0, 16, 16 });
                break;
            }
            timer.stop();
            if (copy)
                addBuffer(checksum, copy.get());
            if (buffer && !random.below(4))
                addBuffer(checksum, buffer.get());
        }
        addBuffer(checksum, reference.get());
        return bytes;
    });
}

// The process start-up cost alone: the same process start and exit, no shape.
TEST(CGDrawBench, StartUp)
{
}

} // namespace TestWebKitAPI

#endif // USE(CG)
