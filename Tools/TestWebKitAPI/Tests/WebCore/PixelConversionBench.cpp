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

#include <WebCore/GraphicsContextGL.h>
#include <WebCore/IntRect.h>
#include <algorithm>
#include <array>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

#if PLATFORM(COCOA)
#include <CoreVideo/CoreVideo.h>
#include <WebCore/PlanarImageConverterCV.h>
#include <WebCore/ShareableCVPixelFormat.h>
#endif

// Throughput of WebGL's texture upload pixel conversion and of the Cocoa pixel format tables, one test per input
// shape. Every shape calls a production entry point only, on inputs generated here from fixed seeds, so one source
// measures whichever implementation the tree has:
//   - the TexImage shapes call GraphicsContextGL::packImageData, which reaches the pixel converter;
//   - ShareableCVPixelFormatRoundTrip calls WebCore::toCVPixelFormat and WebCore::fromCVPixelFormat;
//   - PixelFormatLookup calls PlanarImageConverter::pixelFormatDescription and PlanarImageConverter::pixelFormat.
//
// By default each test runs its pass once and checks a digest of every result against a value recorded from the
// first build (a mismatch prints the digest). With
// WEBKIT_RUN_BENCHMARKS set it then runs the pass for a second or more and prints
// "<Shape>: <ms> ms <n> MB/s checksum=<digest>", the rate counting the source bytes of the TexImage shapes, and
// four bytes per call for the table shapes. The digest covers one pass. Nothing asserts on time.

namespace TestWebKitAPI {

namespace PixelConversionBenchmark {

using WebCore::GraphicsContextGL;
using WebCore::IntRect;

// Recorded from the first build on the base C++: each shape's digest of one pass.
static constexpr uint64_t kTexImageRGBA8PremultiplyChecksum = 0xd9fc0d34d92ac30fULL;
static constexpr uint64_t kTexImageRGBA8UnpremultiplyChecksum = 0x985598e875a00cb0ULL;
static constexpr uint64_t kTexImageBGRA8ToRGBA8Checksum = 0xf26a9f7aeabce7c1ULL;
static constexpr uint64_t kTexImagePacked16Checksum = 0xc3f8a99d7f502b17ULL;
static constexpr uint64_t kTexImageHalfFloatChecksum = 0x943fb4f160c6b214ULL;
static constexpr uint64_t kTexImageFloatChecksum = 0xfe2a543ba8ed56e1ULL;
static constexpr uint64_t kTexImageSmallRowsChecksum = 0x00a613a1fbcdbd26ULL;
static constexpr uint64_t kTexImageSmallRows1x1Checksum = 0xc8930c1d466e0178ULL;
static constexpr uint64_t kTexImageSmallRows4x4Checksum = 0xaf36fb456bb57d84ULL;
static constexpr uint64_t kTexImageSmallRows1x1024Checksum = 0xa8b262f086508d1aULL;
static constexpr uint64_t kTexImageFlipY3DChecksum = 0x00e73cf7c798fc49ULL;
static constexpr uint64_t kPixelFormatLookupChecksum = 0x75ad54f69d90f711ULL;
static constexpr uint64_t kShareableCVPixelFormatRoundTripChecksum = 0x349ea2c93820645cULL;

static constexpr unsigned bigSide = 1024;

static uint64_t resultSink;

class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }

    unsigned below(unsigned bound)
    {
        m_state = m_state * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<unsigned>(m_state >> 33) % bound;
    }

private:
    uint64_t m_state;
};

// The digest of one pass's results (FNV-1a, 64 bits).
class Digest {
public:
    void add(uint64_t value) { m_value = (m_value ^ value) * 1099511628211ULL; }

    void addBytes(std::span<const uint8_t> bytes)
    {
        add(bytes.size());
        for (auto byte : bytes)
            add(byte);
    }

    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 14695981039346656037ULL };
};

static bool benchmarksRequested()
{
    return getenv("WEBKIT_RUN_BENCHMARKS");
}

static void checkDigest(WTF::ASCIILiteral name, uint64_t expectedChecksum, const Digest& digest)
{
    EXPECT_EQ(expectedChecksum, digest.value());
    if (expectedChecksum != digest.value())
        SAFE_PRINTF("%s: checksum=%016llx (expected %016llx)\n", name, static_cast<unsigned long long>(digest.value()), static_cast<unsigned long long>(expectedChecksum));
}

// A pass takes a digest to fill, or null when only the time matters.
template<typename Pass>
static void measure(WTF::ASCIILiteral name, uint64_t expectedChecksum, size_t bytes, Pass&& pass)
{
    Digest digest;
    pass(&digest);
    checkDigest(name, expectedChecksum, digest);
    if (!benchmarksRequested())
        return;

    uint64_t passes = 0;
    auto start = WTF::MonotonicTime::now();
    WTF::Seconds elapsed;
    do {
        pass(nullptr);
        ++passes;
        elapsed = WTF::MonotonicTime::now() - start;
    } while (elapsed < 1_s);
    // Reads the sink, so the passes that fill no digest are not removed.
    EXPECT_NE(resultSink, 0x9e3779b97f4a7c15ULL);
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=%016llx\n", name, elapsed.milliseconds(),
        static_cast<double>(bytes) * passes / elapsed.microseconds(), static_cast<unsigned long long>(digest.value()));
}

// RGBA8 pixels whose alpha takes every value, with runs of 0 and 255 alpha.
static WTF::Vector<uint8_t> makeRGBA8(size_t pixels, uint64_t seed)
{
    Random random(seed);
    WTF::Vector<uint8_t> bytes;
    bytes.reserveInitialCapacity(pixels * 4);
    for (size_t i = 0; i < pixels; ++i) {
        bytes.append(static_cast<uint8_t>(random.below(256)));
        bytes.append(static_cast<uint8_t>(random.below(256)));
        bytes.append(static_cast<uint8_t>(random.below(256)));
        unsigned alpha = random.below(256);
        if (!(i & 0x300))
            alpha = (i & 0x400) ? 255 : 0;
        bytes.append(static_cast<uint8_t>(alpha));
    }
    return bytes;
}

// RGBA32F pixels, each component in [0, 1].
static WTF::Vector<uint8_t> makeRGBA32F(size_t pixels, uint64_t seed)
{
    Random random(seed);
    WTF::Vector<uint8_t> bytes;
    bytes.reserveInitialCapacity(pixels * 16);
    for (size_t i = 0; i < pixels * 4; ++i) {
        float value = static_cast<float>(random.below(65536)) / 65535.0f;
        auto valueBytes = std::bit_cast<std::array<uint8_t, 4>>(value);
        for (auto byte : valueBytes)
            bytes.append(byte);
    }
    return bytes;
}

struct Upload {
    GraphicsContextGL::DataFormat sourceFormat { GraphicsContextGL::DataFormat::RGBA8 };
    unsigned width { 0 }; // The source row length in pixels.
    unsigned height { 0 };
    IntRect rect;
    int depth { 1 };
    int unpackImageHeight { 0 };
    GCGLenum format { GraphicsContextGL::RGBA };
    GCGLenum type { GraphicsContextGL::UNSIGNED_BYTE };
    bool flipY { false };
    GraphicsContextGL::AlphaOp alphaOp { GraphicsContextGL::AlphaOp::DoNothing };
};

// The production entry point of the converter, with a source tightly packed in rows.
static bool upload(std::span<const uint8_t> source, const Upload& u, WTF::Vector<uint8_t>& destination)
{
    return GraphicsContextGL::packImageData(source, u.format, u.type, u.flipY, u.alphaOp, u.sourceFormat, u.width, u.height, u.rect, u.depth, 0, u.unpackImageHeight, destination);
}

static void addUpload(Digest* digest, bool succeeded, const WTF::Vector<uint8_t>& destination)
{
    if (!digest) {
        resultSink += succeeded + destination.size();
        return;
    }
    digest->add(succeeded);
    digest->addBytes(destination.span());
}

static Upload bigUpload(GraphicsContextGL::DataFormat sourceFormat, GCGLenum format, GCGLenum type, GraphicsContextGL::AlphaOp alphaOp)
{
    Upload u;
    u.sourceFormat = sourceFormat;
    u.width = bigSide;
    u.height = bigSide;
    u.rect = IntRect(0, 0, bigSide, bigSide);
    u.format = format;
    u.type = type;
    u.alphaOp = alphaOp;
    return u;
}

static void runSingle(WTF::ASCIILiteral name, uint64_t expectedChecksum, const WTF::Vector<uint8_t>& source, const Upload& u)
{
    WTF::Vector<uint8_t> destination;
    measure(name, expectedChecksum, source.size(), [&](Digest* digest) {
        bool succeeded = upload(source.span(), u, destination);
        addUpload(digest, succeeded, destination);
    });
}

// One size of TexImageSmallRows alone: many calls of one rect, RGBA8 to RGBA8 premultiply.
static void runSmallRows(WTF::ASCIILiteral name, uint64_t expectedChecksum, unsigned width, unsigned height, unsigned calls)
{
    auto source = makeRGBA8(width * height, 8 + height);
    Upload u;
    u.width = width;
    u.height = height;
    u.rect = IntRect(0, 0, width, height);
    u.alphaOp = GraphicsContextGL::AlphaOp::DoPremultiply;

    WTF::Vector<uint8_t> destination;
    measure(name, expectedChecksum, source.size() * calls, [&](Digest* digest) {
        bool succeeded = false;
        for (unsigned call = 0; call < calls; ++call)
            succeeded = upload(source.span(), u, destination);
        addUpload(digest, succeeded, destination);
    });
}

} // namespace PixelConversionBenchmark

TEST(PixelConversionBench, StartUp)
{
}

TEST(PixelConversionBench, TexImageRGBA8Premultiply)
{
    using namespace PixelConversionBenchmark;
    auto source = makeRGBA8(bigSide * bigSide, 1);
    runSingle("TexImageRGBA8Premultiply"_s, kTexImageRGBA8PremultiplyChecksum, source, bigUpload(GraphicsContextGL::DataFormat::RGBA8, GraphicsContextGL::RGBA, GraphicsContextGL::UNSIGNED_BYTE, GraphicsContextGL::AlphaOp::DoPremultiply));
}

TEST(PixelConversionBench, TexImageRGBA8Unpremultiply)
{
    using namespace PixelConversionBenchmark;
    auto source = makeRGBA8(bigSide * bigSide, 2);
    runSingle("TexImageRGBA8Unpremultiply"_s, kTexImageRGBA8UnpremultiplyChecksum, source, bigUpload(GraphicsContextGL::DataFormat::RGBA8, GraphicsContextGL::RGBA, GraphicsContextGL::UNSIGNED_BYTE, GraphicsContextGL::AlphaOp::DoUnmultiply));
}

TEST(PixelConversionBench, TexImageBGRA8ToRGBA8)
{
    using namespace PixelConversionBenchmark;
    auto source = makeRGBA8(bigSide * bigSide, 3);
    runSingle("TexImageBGRA8ToRGBA8"_s, kTexImageBGRA8ToRGBA8Checksum, source, bigUpload(GraphicsContextGL::DataFormat::BGRA8, GraphicsContextGL::RGBA, GraphicsContextGL::UNSIGNED_BYTE, GraphicsContextGL::AlphaOp::DoNothing));
}

// RGBA8 to 4444, 5551 and 565, each with the three alpha operations.
TEST(PixelConversionBench, TexImagePacked16)
{
    using namespace PixelConversionBenchmark;
    constexpr unsigned width = 1024;
    constexpr unsigned height = 512;
    auto source = makeRGBA8(width * height, 4);

    struct Target {
        GCGLenum format;
        GCGLenum type;
    };
    constexpr std::array targets { Target { GraphicsContextGL::RGBA, GraphicsContextGL::UNSIGNED_SHORT_4_4_4_4 }, Target { GraphicsContextGL::RGBA, GraphicsContextGL::UNSIGNED_SHORT_5_5_5_1 }, Target { GraphicsContextGL::RGB, GraphicsContextGL::UNSIGNED_SHORT_5_6_5 } };
    constexpr std::array operations { GraphicsContextGL::AlphaOp::DoNothing, GraphicsContextGL::AlphaOp::DoPremultiply, GraphicsContextGL::AlphaOp::DoUnmultiply };

    std::array<WTF::Vector<uint8_t>, targets.size() * operations.size()> destinations;
    measure("TexImagePacked16"_s, kTexImagePacked16Checksum, source.size() * destinations.size(), [&](Digest* digest) {
        size_t index = 0;
        for (auto& target : targets) {
            for (auto operation : operations) {
                Upload u;
                u.width = width;
                u.height = height;
                u.rect = IntRect(0, 0, width, height);
                u.format = target.format;
                u.type = target.type;
                u.alphaOp = operation;
                bool succeeded = upload(source.span(), u, destinations[index]);
                addUpload(digest, succeeded, destinations[index]);
                ++index;
            }
        }
    });
}

TEST(PixelConversionBench, TexImageHalfFloat)
{
    using namespace PixelConversionBenchmark;
    auto source = makeRGBA8(bigSide * bigSide / 2, 5);
    auto u = bigUpload(GraphicsContextGL::DataFormat::RGBA8, GraphicsContextGL::RGBA, GraphicsContextGL::HALF_FLOAT, GraphicsContextGL::AlphaOp::DoNothing);
    u.height = bigSide / 2;
    u.rect = IntRect(0, 0, bigSide, bigSide / 2);
    runSingle("TexImageHalfFloat"_s, kTexImageHalfFloatChecksum, source, u);
}

// RGBA32F premultiplied, and RGBA8 to RGBA32F (a float source converts only to float).
TEST(PixelConversionBench, TexImageFloat)
{
    using namespace PixelConversionBenchmark;
    constexpr unsigned width = 1024;
    constexpr unsigned height = 256;
    auto floatSource = makeRGBA32F(width * height, 6);
    auto byteSource = makeRGBA8(width * height, 7);

    auto premultiplied = bigUpload(GraphicsContextGL::DataFormat::RGBA32F, GraphicsContextGL::RGBA, GraphicsContextGL::FLOAT, GraphicsContextGL::AlphaOp::DoPremultiply);
    auto toFloat = bigUpload(GraphicsContextGL::DataFormat::RGBA8, GraphicsContextGL::RGBA, GraphicsContextGL::FLOAT, GraphicsContextGL::AlphaOp::DoNothing);
    for (auto* u : { &premultiplied, &toFloat }) {
        u->width = width;
        u->height = height;
        u->rect = IntRect(0, 0, width, height);
    }

    WTF::Vector<uint8_t> premultipliedDestination;
    WTF::Vector<uint8_t> floatDestination;
    measure("TexImageFloat"_s, kTexImageFloatChecksum, floatSource.size() + byteSource.size(), [&](Digest* digest) {
        bool premultipliedSucceeded = upload(floatSource.span(), premultiplied, premultipliedDestination);
        addUpload(digest, premultipliedSucceeded, premultipliedDestination);
        bool toFloatSucceeded = upload(byteSource.span(), toFloat, floatDestination);
        addUpload(digest, toFloatSucceeded, floatDestination);
    });
}

// 1x1, 4x4 and 1x1024 uploads, many calls each: the cost of a call and of a row.
TEST(PixelConversionBench, TexImageSmallRows)
{
    using namespace PixelConversionBenchmark;
    struct Size {
        unsigned width;
        unsigned height;
        unsigned calls;
    };
    constexpr std::array sizes { Size { 1, 1, 4000 }, Size { 4, 4, 4000 }, Size { 1, 1024, 200 } };

    WTF::Vector<WTF::Vector<uint8_t>> sources;
    for (auto& size : sizes)
        sources.append(makeRGBA8(size.width * size.height, 8 + size.height));

    std::array<WTF::Vector<uint8_t>, sizes.size()> destinations;
    size_t bytes = 0;
    for (size_t i = 0; i < sizes.size(); ++i)
        bytes += sources[i].size() * sizes[i].calls;

    measure("TexImageSmallRows"_s, kTexImageSmallRowsChecksum, bytes, [&](Digest* digest) {
        for (size_t i = 0; i < sizes.size(); ++i) {
            Upload u;
            u.width = sizes[i].width;
            u.height = sizes[i].height;
            u.rect = IntRect(0, 0, sizes[i].width, sizes[i].height);
            u.alphaOp = GraphicsContextGL::AlphaOp::DoPremultiply;
            bool succeeded = false;
            for (unsigned call = 0; call < sizes[i].calls; ++call)
                succeeded = upload(sources[i].span(), u, destinations[i]);
            addUpload(digest, succeeded, destinations[i]);
        }
    });
}

// The three sizes of TexImageSmallRows, each its own shape, with the same call counts.
TEST(PixelConversionBench, TexImageSmallRows1x1)
{
    using namespace PixelConversionBenchmark;
    runSmallRows("TexImageSmallRows1x1"_s, kTexImageSmallRows1x1Checksum, 1, 1, 4000);
}

TEST(PixelConversionBench, TexImageSmallRows4x4)
{
    using namespace PixelConversionBenchmark;
    runSmallRows("TexImageSmallRows4x4"_s, kTexImageSmallRows4x4Checksum, 4, 4, 4000);
}

TEST(PixelConversionBench, TexImageSmallRows1x1024)
{
    using namespace PixelConversionBenchmark;
    runSmallRows("TexImageSmallRows1x1024"_s, kTexImageSmallRows1x1024Checksum, 1, 1024, 200);
}

// Four images, flipped vertically, from a source whose rows are wider than the sub-rectangle taken from it.
TEST(PixelConversionBench, TexImageFlipY3D)
{
    using namespace PixelConversionBenchmark;
    constexpr unsigned width = 256;
    constexpr unsigned height = 256;
    constexpr unsigned padding = 16;
    constexpr unsigned xOffset = 8;
    constexpr int depth = 4;
    auto source = makeRGBA8((width + padding) * height * depth, 9);

    Upload u;
    u.width = width + padding;
    u.height = height;
    u.rect = IntRect(xOffset, 0, width, height);
    u.depth = depth;
    u.unpackImageHeight = height;
    u.flipY = true;
    u.alphaOp = GraphicsContextGL::AlphaOp::DoPremultiply;
    runSingle("TexImageFlipY3D"_s, kTexImageFlipY3DChecksum, source, u);
}

#if PLATFORM(COCOA)

TEST(PixelConversionBench, PixelFormatLookup)
{
    using namespace PixelConversionBenchmark;
    using namespace WebCore;
    using namespace WebCore::PlanarImageConverter;

    const std::array<OSType, 28> formats {
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr16BiPlanarVideoRange,
        pixelFormatWK420YpCbCr8FullRange8ATriPlanar, pixelFormatWK422YpCbCr8FullRange8ATriPlanar,
        pixelFormatWK444YpCbCr8FullRange8ATriPlanar, pixelFormatWK420YpCbCr10VideoRange16ATriPlanar,
        pixelFormatWK420YpCbCr10FullRange16ATriPlanar, pixelFormatWK422YpCbCr10FullRange16ATriPlanar,
        pixelFormatWK444YpCbCr10FullRange16ATriPlanar,
        // Not in the table.
        kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8Planar, kCVPixelFormatType_OneComponent8, 0, 'xxxx', 'Wf09', 'Wz0s'
    };
    const std::array subsamplings { ChromaSubsampling::None, ChromaSubsampling::Horizontal, ChromaSubsampling::HorizontalAndVertical };
    const std::array colors { eightBit, tenBitMSB, twelveBitMSB, sixteenBit, tenBitLSB };
    const std::array<std::optional<SampleFormat>, 4> alphas { std::nullopt, eightBit, sixteenBit, tenBitMSB };

    constexpr unsigned repetitions = 400;
    const size_t callsPerRepetition = formats.size() + subsamplings.size() * colors.size() * 2 * alphas.size();

    measure("PixelFormatLookup"_s, kPixelFormatLookupChecksum, callsPerRepetition * repetitions * sizeof(OSType), [&](Digest* digest) {
        for (unsigned repetition = 0; repetition < repetitions; ++repetition) {
            Digest* repetitionDigest = repetition ? nullptr : digest;
            for (auto format : formats) {
                auto description = PlanarImageConverter::pixelFormatDescription(format);
                if (!repetitionDigest) {
                    resultSink += description ? description->pixelFormat : 1;
                    continue;
                }
                repetitionDigest->add(format);
                repetitionDigest->add(!!description);
                if (!description)
                    continue;
                repetitionDigest->add(description->pixelFormat);
                repetitionDigest->add(static_cast<uint8_t>(description->subsampling));
                repetitionDigest->add(description->color.bitDepth);
                repetitionDigest->add(description->color.isMSBAligned);
                repetitionDigest->add(description->isFullRange);
                repetitionDigest->add(!!description->alpha);
                if (description->alpha) {
                    repetitionDigest->add(description->alpha->bitDepth);
                    repetitionDigest->add(description->alpha->isMSBAligned);
                }
            }
            for (auto subsampling : subsamplings) {
                for (auto color : colors) {
                    for (bool isFullRange : { false, true }) {
                        for (auto& alpha : alphas) {
                            auto format = PlanarImageConverter::pixelFormat(subsampling, color, isFullRange, alpha);
                            if (!repetitionDigest) {
                                resultSink += format ? *format : 1;
                                continue;
                            }
                            repetitionDigest->add(!!format);
                            if (format)
                                repetitionDigest->add(*format);
                        }
                    }
                }
            }
        }
    });
}

TEST(PixelConversionBench, ShareableCVPixelFormatRoundTrip)
{
    using namespace PixelConversionBenchmark;
    using namespace WebCore;
    using namespace WebCore::PlanarImageConverter;

    constexpr unsigned lastValue = static_cast<unsigned>(ShareableCVPixelFormat::Type_Lossy_422YpCbCr10PackedBiPlanarVideoRange);
    constexpr unsigned repetitions = 4000;
    constexpr size_t callsPerRepetition = (lastValue + 1) * 2;

    measure("ShareableCVPixelFormatRoundTrip"_s, kShareableCVPixelFormatRoundTripChecksum, callsPerRepetition * repetitions * sizeof(OSType), [&](Digest* digest) {
        for (unsigned repetition = 0; repetition < repetitions; ++repetition) {
            for (unsigned value = 0; value <= lastValue; ++value) {
                auto format = static_cast<ShareableCVPixelFormat>(value);
                OSType osType = toCVPixelFormat(format);
                ShareableCVPixelFormat roundTripped = fromCVPixelFormat(osType);
                if (digest && !repetition) {
                    digest->add(osType);
                    digest->add(static_cast<uint8_t>(roundTripped));
                } else
                    resultSink += osType + static_cast<uint8_t>(roundTripped);
            }
        }
    });
}

#endif // PLATFORM(COCOA)

} // namespace TestWebKitAPI
