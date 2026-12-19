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

#if USE(CORE_TEXT)

#include "Helpers/Test.h"
#include <CoreText/CoreText.h>
#include <WebCore/Font.h>
#include <WebCore/FontCascade.h>
#include <WebCore/FontCascadeDescription.h>
#include <WebCore/FontCustomPlatformData.h>
#include <WebCore/FontPlatformData.h>
#include <WebCore/FontSelector.h>
#include <WebCore/Glyph.h>
#include <WebCore/SharedBuffer.h>
#include <WebCore/TextFlags.h>
#include <WebCore/TextRun.h>
#include <WebCore/WidthIterator.h>
#include <algorithm>
#include <array>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>
#include <wtf/RetainPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

// Speed of the font platform layer, one test per shape. Every shape calls production entry points only
// (Font::create, Font::widthForGlyph and boundsForGlyph through the exported wrappers exportedFontWidthForGlyph and
// exportedFontBoundsForGlyph, Font::supportsCodePoint, variantCapsSupportedForSynthesis, supportsOpenTypeAlternateHalfWidths,
// isProbablyOnlyUsedToRenderIcons, FontCascade::width and the FontCascade and WidthIterator character predicates), on inputs
// built here from fixed seeds, so one source measures whichever implementation the tree has.
//
// Two kinds of font. System fonts are named through CoreText (their metrics belong to the machine and its OS, so the recorded
// checksums of the system-font shapes are valid on the machine that recorded them). Web fonts are built in memory by
// SyntheticFont below, a minimal TrueType font with whatever tables a shape needs (family and full names, OS/2 typo metrics,
// MATH, CPAL, GSUB small-caps features, a post fixed-pitch flag, a cmap), and handed to FontCustomPlatformData: the same bytes
// on every machine, so every branch of platformInit and determinePitch that depends on a name or a table is reached.
//
// By default each test runs its pass once and EXPECT_EQs the digest of what the pass observed against the value recorded from
// the C++. With WEBKIT_RUN_BENCHMARKS set it then runs the pass (a fresh setup, untimed, then the timed body) for a second or
// more and prints "<Shape>: <ms> ms <n> MB/s checksum=<digest>", counting nominal bytes (operations times the bytes an
// operation stands for, stated at each shape). Nothing asserts on time.
//
// The test reads Font and FontBase members that are inline (fontMetrics, avgCharWidth, allowsAntialiasing, pitch, ...): it is
// valid across builds only while the port leaves those classes' layout alone. A layout change needs exported
// readers first.

namespace WebCore {
// Exported by WebCore (FontCascadeFonts.cpp): Font::widthForGlyph and boundsForGlyph are always-inline.
float exportedFontWidthForGlyph(const Font&, Glyph);
FloatRect exportedFontBoundsForGlyph(const Font&, Glyph);
}

namespace TestWebKitAPI {

using namespace WebCore;

namespace FontPlatformBenchmark {

// The checksums of one pass, recorded from the C++ implementation.
static constexpr uint64_t expectedFontCreateSystem = 0x1d8978f472974470;
static constexpr uint64_t expectedFontCreateWeb = 0xcabd8bdd34dec783;
static constexpr uint64_t expectedGlyphWidthMiss = 0x7ffa23dc537ea185;
static constexpr uint64_t expectedGlyphBoundsMiss = 0xe01d1c3dcd8fc04d;
static constexpr uint64_t expectedCodePointProbeCold = 0x5d4fbd6b5147a569;
static constexpr uint64_t expectedCapsFresh = 0x7fbcf0cf013276a5;
static constexpr uint64_t expectedCapsWarm = 0x4459509fb95d1ea5;
static constexpr uint64_t expectedHalfWidthFeature = 0xb43e3d8110e4aa84;
static constexpr uint64_t expectedIconProbe = 0x10d34f4de8d08e25;
static constexpr uint64_t expectedCJKIdeographOrSymbolText = 0x258cfde8f5c84155;
static constexpr uint64_t expectedSimplifiedMeasuringRange = 0xecc19be7e8b25075;

static constexpr unsigned glyphMissCount = 4096;
static constexpr unsigned codePointProbeCount = 1000;
static constexpr unsigned capsWarmIterations = 250000; // times two fonts times four variants: a million calls a pass.
static constexpr unsigned textLength = 2000;
static constexpr unsigned textPasses = 5;
static constexpr char32_t maxCodePoint = 0x10FFFF;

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

class Digest {
public:
    void add(uint64_t value)
    {
        for (unsigned shift = 0; shift < 64; shift += 8) {
            m_value ^= (value >> shift) & 0xFF;
            m_value *= 0x100000001b3ULL;
        }
    }
    void add(float value) { add(static_cast<uint64_t>(std::bit_cast<uint32_t>(value))); }
    void add(bool value) { add(static_cast<uint64_t>(value ? 1 : 0)); }
    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ULL };
};

static bool benchmarksRequested()
{
    return getenv("WEBKIT_RUN_BENCHMARKS");
}

// A shape: setup builds the pass's inputs (fresh fonts and so on) untimed, body runs on them and adds what it saw to the digest.
template<typename Setup, typename Body>
static void runShape(WTF::ASCIILiteral name, uint64_t expectedChecksum, size_t nominalBytes, Setup&& setup, Body&& body)
{
    uint64_t checksum = 0;
    {
        auto state = setup();
        Digest digest;
        body(state, digest);
        checksum = digest.value();
    }
    EXPECT_EQ(expectedChecksum, checksum);
    if (expectedChecksum != checksum)
        SAFE_PRINTF("%s: checksum=%016llx (expected %016llx)\n", name, static_cast<unsigned long long>(checksum), static_cast<unsigned long long>(expectedChecksum));
    if (!benchmarksRequested())
        return;

    uint64_t passes = 0;
    double elapsedMicroseconds = 0;
    bool differed = false;
    do {
        auto state = setup();
        Digest digest;
        auto start = WTF::MonotonicTime::now();
        body(state, digest);
        elapsedMicroseconds += (WTF::MonotonicTime::now() - start).microseconds();
        ++passes;
        if (digest.value() != checksum)
            differed = true;
    } while (elapsedMicroseconds < 1000000.0);
    EXPECT_FALSE(differed);
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=%016llx\n", name, elapsedMicroseconds / 1000.0,
        static_cast<double>(nominalBytes) * passes / elapsedMicroseconds, static_cast<unsigned long long>(checksum));
}

// ---- Web fonts built in memory. ----

class ByteWriter {
public:
    void u8(unsigned value) { m_bytes.append(static_cast<uint8_t>(value)); }
    void u16(unsigned value)
    {
        u8(value >> 8);
        u8(value & 0xFF);
    }
    void i16(int value) { u16(static_cast<uint16_t>(value)); }
    void u32(uint32_t value)
    {
        u16(value >> 16);
        u16(value & 0xFFFF);
    }
    void tag(const char (&name)[5])
    {
        for (unsigned i = 0; i < 4; ++i)
            u8(static_cast<uint8_t>(name[i]));
    }
    void append(const ByteWriter& other) { m_bytes.appendVector(other.m_bytes); }
    void utf16(const char* text)
    {
        for (; *text; ++text)
            u16(static_cast<unsigned char>(*text));
    }
    size_t size() const { return m_bytes.size(); }
    const Vector<uint8_t>& bytes() const { return m_bytes; }

private:
    Vector<uint8_t> m_bytes;
};

enum class CmapKind : uint8_t {
    Latin, // space, A, a, x
    IconsOnly, // U+E000 and U+E001 alone: no 'a', nothing in Basic Latin
    EmptyLowercaseA, // space, a and x all on the empty glyph: 'a' maps to a glyph with an empty bounding box
};

struct SyntheticFontSpec {
    const char* family;
    const char* fullName;
    bool hasMath { false };
    bool useTypoMetrics { false };
    bool hasPalette { false };
    bool hasSmallCapsFeatures { false };
    bool fixedPitch { false };
    CmapKind cmap { CmapKind::Latin };
};

// The fonts of FontCreateWeb, with the branch each reaches.
static const std::array<SyntheticFontSpec, 12>& syntheticSpecs()
{
    static const std::array<SyntheticFontSpec, 12> specs { {
        { "BenchPlain", "BenchPlain Regular", false, false, false, false, false, CmapKind::Latin },
        { "Ahem", "Ahem", false, false, false, false, false, CmapKind::Latin },
        { "BenchMathTypo", "BenchMathTypo Regular", true, true, false, false, false, CmapKind::Latin },
        { "BenchMathNoTypo", "BenchMathNoTypo Regular", true, false, false, false, false, CmapKind::Latin },
        { "BenchTypoNoMath", "BenchTypoNoMath Regular", false, true, false, false, false, CmapKind::Latin },
        { "BenchPalette", "BenchPalette Regular", false, false, true, false, false, CmapKind::Latin },
        { "BenchSmallCaps", "BenchSmallCaps Regular", false, false, false, true, false, CmapKind::Latin },
        { "BenchMono", "BenchMono Regular", false, false, false, false, true, CmapKind::Latin },
        { "Courier New", "Courier New", false, false, false, false, true, CmapKind::Latin },
        { "BenchIcons", "BenchIcons Regular", false, false, false, false, false, CmapKind::IconsOnly },
        { "BenchEmptyA", "BenchEmptyA Regular", false, false, false, false, false, CmapKind::EmptyLowercaseA },
        { "BenchPGothic", "MS-PGothic", false, false, false, false, false, CmapKind::Latin },
    } };
    return specs;
}

// Full names the determinePitch name list tests, on fonts with no other reason to be fixed pitch.
static constexpr std::array<const char*, 2> pitchNameFullNames { "Osaka-Mono", "MonotypeCorsiva" };

static ByteWriter makeCmap(CmapKind kind)
{
    Vector<std::pair<unsigned, unsigned>> singles; // code point, glyph; ascending
    switch (kind) {
    case CmapKind::Latin:
        singles = { { 0x20, 1 }, { 0x41, 2 }, { 0x61, 3 }, { 0x78, 3 } };
        break;
    case CmapKind::IconsOnly:
        singles = { { 0xE000, 2 }, { 0xE001, 3 } };
        break;
    case CmapKind::EmptyLowercaseA:
        singles = { { 0x20, 1 }, { 0x61, 1 }, { 0x78, 1 } };
        break;
    }
    unsigned segCount = singles.size() + 1;
    unsigned log2 = 0;
    while ((2u << log2) <= segCount)
        ++log2;
    unsigned searchRange = 2 * (1u << log2);

    ByteWriter subtable;
    subtable.u16(4);
    subtable.u16(16 + segCount * 8);
    subtable.u16(0);
    subtable.u16(segCount * 2);
    subtable.u16(searchRange);
    subtable.u16(log2);
    subtable.u16(segCount * 2 - searchRange);
    for (auto& [codePoint, glyph] : singles)
        subtable.u16(codePoint);
    subtable.u16(0xFFFF);
    subtable.u16(0);
    for (auto& [codePoint, glyph] : singles)
        subtable.u16(codePoint);
    subtable.u16(0xFFFF);
    for (auto& [codePoint, glyph] : singles)
        subtable.u16((glyph - codePoint) & 0xFFFF);
    subtable.u16(1);
    for (unsigned i = 0; i < segCount; ++i)
        subtable.u16(0);

    ByteWriter cmap;
    cmap.u16(0);
    cmap.u16(1);
    cmap.u16(3);
    cmap.u16(1);
    cmap.u32(12);
    cmap.append(subtable);
    return cmap;
}

static ByteWriter makeName(const SyntheticFontSpec& spec, const char* fullName, unsigned index)
{
    char postScriptName[32];
    SAFE_SPRINTF(std::span { postScriptName }, "BenchFont%u", index);
    char uniqueName[48];
    SAFE_SPRINTF(std::span { uniqueName }, "BenchFont%u;1.0", index);
    struct Record {
        unsigned nameID;
        const char* text;
    };
    std::array<Record, 6> records { { { 1, spec.family }, { 2, "Regular" }, { 3, uniqueName }, { 4, fullName }, { 5, "Version 1.0" }, { 6, postScriptName } } };

    ByteWriter strings;
    ByteWriter name;
    name.u16(0);
    name.u16(records.size());
    name.u16(6 + records.size() * 12);
    for (auto& record : records) {
        size_t start = strings.size();
        strings.utf16(record.text);
        name.u16(3);
        name.u16(1);
        name.u16(0x409);
        name.u16(record.nameID);
        name.u16(strings.size() - start);
        name.u16(start);
    }
    name.append(strings);
    return name;
}

static ByteWriter makeOS2(const SyntheticFontSpec& spec)
{
    ByteWriter os2;
    os2.u16(4);
    os2.i16(spec.fixedPitch ? 600 : 700); // xAvgCharWidth
    os2.u16(400);
    os2.u16(5);
    os2.u16(0);
    for (int value : { 650, 600, 0, 75, 650, 600, 0, 350, 50, 300 })
        os2.i16(value);
    os2.i16(0);
    for (unsigned i = 0; i < 10; ++i)
        os2.u8(0);
    for (unsigned i = 0; i < 4; ++i)
        os2.u32(0);
    os2.tag("BNCH");
    os2.u16(spec.useTypoMetrics ? 0x00C0 : 0x0040); // fsSelection: REGULAR, with USE_TYPO_METRICS (bit 7) when asked
    os2.u16(0x20);
    os2.u16(0xFFFF);
    os2.i16(700); // sTypoAscender
    os2.i16(-300);
    os2.i16(100);
    os2.u16(800); // usWinAscent
    os2.u16(200);
    os2.u32(1);
    os2.u32(0);
    os2.i16(500); // sxHeight
    os2.i16(700); // sCapHeight
    os2.u16(0);
    os2.u16(0x20);
    os2.u16(0);
    return os2;
}

static ByteWriter makeMath()
{
    ByteWriter math;
    math.u16(1);
    math.u16(0);
    math.u16(10); // MathConstants
    math.u16(10 + 194); // MathGlyphInfo
    math.u16(10 + 194 + 8); // MathVariants
    math.i16(80);
    math.i16(60);
    math.u16(1500);
    math.u16(2000);
    for (unsigned i = 0; i < 46; ++i) {
        math.i16(100 + 7 * i);
        math.u16(0);
    }
    math.i16(60); // RadicalDegreeBottomRaisePercent
    for (unsigned i = 0; i < 4; ++i)
        math.u16(0);
    math.u16(50);
    for (unsigned i = 0; i < 4; ++i)
        math.u16(0);
    return math;
}

static ByteWriter makePalette()
{
    ByteWriter cpal;
    cpal.u16(1); // version
    cpal.u16(4); // entries per palette
    cpal.u16(3); // palettes
    cpal.u16(12); // color records
    cpal.u32(42);
    cpal.u16(0);
    cpal.u16(4);
    cpal.u16(8);
    cpal.u32(30); // palette types
    cpal.u32(0);
    cpal.u32(0);
    cpal.u32(0); // default palette
    cpal.u32(1); // usable with a light background
    cpal.u32(2); // usable with a dark background
    for (unsigned i = 0; i < 12; ++i) {
        cpal.u8(10 * i); // blue
        cpal.u8(255 - 20 * i); // green
        cpal.u8(30 + 15 * i); // red
        cpal.u8(i % 4 == 3 ? 128 : 255); // alpha
    }
    return cpal;
}

static ByteWriter makeSmallCapsSubstitution()
{
    constexpr std::array<const char*, 0> none { };
    (void)none;
    ByteWriter gsub;
    gsub.u16(1);
    gsub.u16(0);
    gsub.u16(10); // ScriptList
    gsub.u16(36); // FeatureList
    gsub.u16(86); // LookupList
    // ScriptList: one script, default language system with features 0 to 3.
    gsub.u16(1);
    gsub.tag("DFLT");
    gsub.u16(8);
    gsub.u16(4);
    gsub.u16(0);
    gsub.u16(0);
    gsub.u16(0xFFFF);
    gsub.u16(4);
    for (unsigned i = 0; i < 4; ++i)
        gsub.u16(i);
    // FeatureList.
    gsub.u16(4);
    gsub.tag("c2pc");
    gsub.u16(26);
    gsub.tag("c2sc");
    gsub.u16(32);
    gsub.tag("pcap");
    gsub.u16(38);
    gsub.tag("smcp");
    gsub.u16(44);
    for (unsigned i = 0; i < 4; ++i) {
        gsub.u16(0);
        gsub.u16(1);
        gsub.u16(0);
    }
    // LookupList: one single substitution, glyph 3 to glyph 2.
    gsub.u16(1);
    gsub.u16(4);
    gsub.u16(1);
    gsub.u16(0);
    gsub.u16(1);
    gsub.u16(8);
    gsub.u16(1);
    gsub.u16(6);
    gsub.i16(-1);
    gsub.u16(1);
    gsub.u16(1);
    gsub.u16(3);
    return gsub;
}

static Ref<SharedBuffer> makeSyntheticFontData(const SyntheticFontSpec& spec, const char* fullName, unsigned index)
{
    struct Table {
        std::array<char, 4> tag;
        ByteWriter data;
    };
    Vector<Table> tables;
    auto addTable = [&](const char (&tag)[5], ByteWriter&& data) {
        tables.append({ { tag[0], tag[1], tag[2], tag[3] }, WTF::move(data) });
    };

    // Four glyphs of 1000 units to the em: .notdef and space (empty), and two boxes from -200 to 800.
    ByteWriter glyf;
    for (unsigned glyph = 0; glyph < 2; ++glyph) {
        glyf.i16(1);
        glyf.i16(0);
        glyf.i16(-200);
        glyf.i16(1000);
        glyf.i16(800);
        glyf.u16(3);
        glyf.u16(0);
        for (unsigned i = 0; i < 4; ++i)
            glyf.u8(1);
        for (int dx : { 0, 0, 1000, 0 })
            glyf.i16(dx);
        for (int dy : { -200, 1000, 0, -1000 })
            glyf.i16(dy);
    }
    ByteWriter loca;
    for (unsigned offset : { 0u, 0u, 0u, 17u, 34u })
        loca.u16(offset);

    ByteWriter head;
    head.u32(0x00010000);
    head.u32(0x00010000);
    head.u32(0);
    head.u32(0x5F0F3CF5);
    head.u16(3);
    head.u16(1000);
    for (unsigned i = 0; i < 4; ++i)
        head.u32(0);
    head.i16(0);
    head.i16(-200);
    head.i16(1000);
    head.i16(800);
    head.u16(0);
    head.u16(8);
    head.i16(2);
    head.i16(0);
    head.i16(0);

    ByteWriter hhea;
    hhea.u32(0x00010000);
    for (int value : { 800, -200, 0, 1000, 0, 0, 1000, 1, 0, 0, 0, 0, 0, 0, 0 })
        hhea.i16(value);
    hhea.u16(4);

    ByteWriter hmtx;
    for (unsigned advance : spec.fixedPitch ? std::array<unsigned, 4> { 600, 600, 600, 600 } : std::array<unsigned, 4> { 500, 250, 1000, 600 }) {
        hmtx.u16(advance);
        hmtx.i16(0);
    }

    ByteWriter maxp;
    maxp.u32(0x00010000);
    for (unsigned value : { 4u, 4u, 1u, 0u, 0u, 2u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u })
        maxp.u16(value);

    ByteWriter post;
    post.u32(0x00030000);
    post.u32(0);
    post.i16(-100);
    post.i16(50);
    post.u32(spec.fixedPitch ? 1 : 0);
    for (unsigned i = 0; i < 4; ++i)
        post.u32(0);

    addTable("OS/2", makeOS2(spec));
    addTable("cmap", makeCmap(spec.cmap));
    addTable("glyf", WTF::move(glyf));
    addTable("head", WTF::move(head));
    addTable("hhea", WTF::move(hhea));
    addTable("hmtx", WTF::move(hmtx));
    addTable("loca", WTF::move(loca));
    addTable("maxp", WTF::move(maxp));
    addTable("name", makeName(spec, fullName, index));
    addTable("post", WTF::move(post));
    if (spec.hasPalette)
        addTable("CPAL", makePalette());
    if (spec.hasMath)
        addTable("MATH", makeMath());
    if (spec.hasSmallCapsFeatures)
        addTable("GSUB", makeSmallCapsSubstitution());
    std::sort(tables.begin(), tables.end(), [](auto& a, auto& b) {
        return std::lexicographical_compare(a.tag.begin(), a.tag.end(), b.tag.begin(), b.tag.end());
    });

    unsigned log2 = 0;
    while ((2u << log2) <= tables.size())
        ++log2;
    ByteWriter file;
    file.u32(0x00010000);
    file.u16(tables.size());
    file.u16(16 * (1u << log2));
    file.u16(log2);
    file.u16(tables.size() * 16 - 16 * (1u << log2));
    size_t offset = 12 + tables.size() * 16;
    for (auto& table : tables) {
        uint32_t sum = 0;
        auto& bytes = table.data.bytes();
        for (size_t i = 0; i < bytes.size(); ++i)
            sum += static_cast<uint32_t>(bytes[i]) << (8 * (3 - (i % 4)));
        for (unsigned i = 0; i < 4; ++i)
            file.u8(static_cast<uint8_t>(table.tag[i]));
        file.u32(sum);
        file.u32(offset);
        file.u32(bytes.size());
        offset += (bytes.size() + 3) & ~static_cast<size_t>(3);
    }
    for (auto& table : tables) {
        file.append(table.data);
        for (size_t i = table.data.size(); i % 4; ++i)
            file.u8(0);
    }
    return SharedBuffer::create(Vector<uint8_t>(file.bytes()));
}

// The synthetic fonts of the process: the specs, then one font per name the pitch list tests.
static Vector<RefPtr<FontCustomPlatformData>>& syntheticFonts()
{
    static NeverDestroyed<Vector<RefPtr<FontCustomPlatformData>>> fonts;
    if (fonts->isEmpty()) {
        unsigned index = 0;
        for (auto& spec : syntheticSpecs()) {
            Ref data = makeSyntheticFontData(spec, spec.fullName, index++);
            fonts->append(FontCustomPlatformData::create(data.get(), String()));
        }
        for (auto* fullName : pitchNameFullNames) {
            SyntheticFontSpec spec { fullName, fullName };
            Ref data = makeSyntheticFontData(spec, fullName, index++);
            fonts->append(FontCustomPlatformData::create(data.get(), String()));
        }
    }
    return fonts.get();
}

static RefPtr<FontCustomPlatformData> syntheticFont(const char* family)
{
    unsigned index = 0;
    for (auto& spec : syntheticSpecs()) {
        if (equalSpans(unsafeSpan(spec.family), unsafeSpan(family)))
            return syntheticFonts()[index];
        ++index;
    }
    return nullptr;
}

static FontPlatformData webPlatformData(const RefPtr<FontCustomPlatformData>& custom, float size, FontOrientation orientation = FontOrientation::Horizontal, bool syntheticBold = false)
{
    RetainPtr ctFont = adoptCF(CTFontCreateWithFontDescriptor(custom->fontDescriptor.get(), size, nullptr));
    return FontPlatformData(WTF::move(ctFont), size, syntheticBold, false, orientation, FontWidthVariant::RegularWidth, TextRenderingMode::Auto, { }, custom.get());
}

static FontPlatformData systemPlatformData(const char* postScriptName, float size, FontOrientation orientation = FontOrientation::Horizontal, bool syntheticBold = false)
{
    RetainPtr name = adoptCF(CFStringCreateWithCString(kCFAllocatorDefault, postScriptName, kCFStringEncodingUTF8));
    RetainPtr ctFont = adoptCF(CTFontCreateWithName(name.get(), size, nullptr));
    return FontPlatformData(WTF::move(ctFont), size, syntheticBold, false, orientation);
}

struct SystemFontSpec {
    const char* postScriptName;
    float size;
    FontOrientation orientation;
};

// Each reaches a branch of platformInit or determinePitch. A name the machine lacks resolves to CoreText's
// fallback font: the shape still runs, and its checksum is that of the machine.
static constexpr std::array<SystemFontSpec, 14> systemSpecs { {
    { "Times-Roman", 16, FontOrientation::Horizontal }, // needsAscentAdjustment
    { "Helvetica", 16, FontOrientation::Horizontal }, // needsAscentAdjustment
    { "Courier", 16, FontOrientation::Horizontal }, // needsAscentAdjustment, monospace trait
    { "Menlo-Regular", 13, FontOrientation::Horizontal }, // monospace trait
    { "Osaka-Mono", 12, FontOrientation::Horizontal }, // determinePitch full name
    { "CourierNewPSMT", 12, FontOrientation::Horizontal }, // family "Courier New"
    { "HiraginoSans-W3", 8, FontOrientation::Horizontal }, // Hiragino line-metrics hack (small size)
    { "HiraginoSans-W3", 16, FontOrientation::Horizontal },
    { "HiraginoSans-W3", 16, FontOrientation::Vertical }, // fontHasVerticalGlyphs
    { "STIXTwoMath-Regular", 16, FontOrientation::Horizontal }, // MATH table: typo-metrics branch
    { "AppleColorEmoji", 16, FontOrientation::Horizontal }, // color glyph coverage
    { "Times-Roman", 0, FontOrientation::Horizontal }, // size 0: no CoreText metrics
    { "HoeflerText-Regular", 16, FontOrientation::Horizontal }, // AAT small caps
    { "Baskerville", 16, FontOrientation::Horizontal },
} };

static void addFontDigest(Digest& digest, const Font& font)
{
    auto& metrics = font.fontMetrics();
    digest.add(static_cast<uint64_t>(metrics.unitsPerEm()));
    digest.add(metrics.ascent());
    digest.add(metrics.descent());
    digest.add(metrics.lineGap());
    digest.add(metrics.lineSpacing());
    digest.add(metrics.capHeight().value_or(-1.f));
    digest.add(metrics.xHeight().value_or(-1.f));
    digest.add(metrics.underlinePosition().value_or(-1.f));
    digest.add(metrics.underlineThickness().value_or(-1.f));
    digest.add(font.avgCharWidth());
    digest.add(font.maxCharWidth());
    digest.add(font.spaceWidth());
    digest.add(font.syntheticBoldOffset());
    digest.add(font.allowsAntialiasing());
    digest.add(font.pitch() == PitchType::Fixed);
    digest.add(font.canTakeFixedPitchFastContentMeasuring());
}

// Every platform data of a creation shape, built once per process.
static const Vector<FontPlatformData>& systemPlatformDatas()
{
    static NeverDestroyed<Vector<FontPlatformData>> datas = [] {
        Vector<FontPlatformData> result;
        for (auto& spec : systemSpecs)
            result.append(systemPlatformData(spec.postScriptName, spec.size, spec.orientation));
        return result;
    }();
    return datas.get();
}

static const Vector<FontPlatformData>& webPlatformDatas()
{
    static NeverDestroyed<Vector<FontPlatformData>> datas = [] {
        Vector<FontPlatformData> result;
        for (auto& custom : syntheticFonts()) {
            RELEASE_ASSERT(custom);
            result.append(webPlatformData(custom, 16));
        }
        result.append(webPlatformData(syntheticFont("BenchMathTypo"), 0));
        result.append(webPlatformData(syntheticFont("Ahem"), 40));
        result.append(webPlatformData(syntheticFont("BenchPlain"), 16, FontOrientation::Vertical));
        return result;
    }();
    return datas.get();
}

static Vector<Ref<Font>> freshSystemFonts(std::initializer_list<unsigned> specIndices)
{
    Vector<Ref<Font>> fonts;
    for (unsigned index : specIndices)
        fonts.append(Font::create(systemPlatformDatas()[index]));
    return fonts;
}

static Vector<Glyph> sequentialGlyphs(unsigned count)
{
    Vector<Glyph> glyphs;
    for (unsigned i = 1; i <= count; ++i)
        glyphs.append(static_cast<Glyph>(i));
    return glyphs;
}

static Vector<char32_t> probeCodePoints()
{
    Random random(0x6f6e74u);
    Vector<char32_t> codePoints;
    // A thousand code points: Latin, Greek, Cyrillic, CJK, symbols, emoji, a supplementary plane and some above Unicode.
    static constexpr std::array<std::pair<char32_t, char32_t>, 9> ranges { {
        { 0x20, 0x7E }, { 0xA0, 0x24F }, { 0x370, 0x4FF }, { 0x2000, 0x27BF }, { 0x3040, 0x30FF },
        { 0x4E00, 0x9FFF }, { 0x1F300, 0x1F64F }, { 0x20000, 0x2A6DF }, { 0xE000, 0xF8FF },
    } };
    while (codePoints.size() < codePointProbeCount - 2) {
        auto [first, last] = ranges[random.below(ranges.size())];
        codePoints.append(first + random.below(last - first + 1));
    }
    codePoints.append(0x10FFFF);
    codePoints.append(0x110000);
    return codePoints;
}

static String cjkText()
{
    Random random(0x636a6bu);
    Vector<char16_t> units;
    while (units.size() < textLength) {
        unsigned kind = random.below(10);
        if (kind < 5)
            units.append(0x4E00 + random.below(0x9FA5 - 0x4E00));
        else if (kind < 7)
            units.append(0x3041 + random.below(0x3096 - 0x3041));
        else if (kind < 8)
            units.append(0x30A1 + random.below(0x30FA - 0x30A1));
        else if (kind < 9)
            units.append(random.below(2) ? 0x3001 + random.below(0x11) : 0xFF01 + random.below(0x5E));
        else
            units.append(0x20 + random.below(0x5F));
    }
    return String(units.span());
}

static String latinText()
{
    static constexpr auto sentence = "The quick brown fox jumps over the lazy dog, 0123456789 times; then rests. "_s;
    StringBuilder builder;
    while (builder.length() < textLength)
        builder.append(sentence);
    return builder.toString().left(textLength);
}

} // namespace FontPlatformBenchmark

// Measures the cost of starting the test process: not a shape.
TEST(FontPlatformBench, StartUp) { }

// Font::create from a FontPlatformData, system fonts: platformInit, platformCharWidthInit and determinePitch. One operation
// stands for 1 KB (nominal).
TEST(FontPlatformBench, FontCreateSystem)
{
    using namespace FontPlatformBenchmark;
    auto& datas = systemPlatformDatas();
    runShape("FontCreateSystem"_s, expectedFontCreateSystem, datas.size() * 1024,
        [&] { return 0; },
        [&](int, Digest& digest) {
            for (auto& data : datas) {
                auto font = Font::create(data);
                addFontDigest(digest, font.get());
            }
        });
}

// Font::create on web fonts (FontCustomPlatformData::create on bytes built here, origin Remote): the name and table branches
// of platformInit and determinePitch, MATH with and without USE_TYPO_METRICS, Ahem, size 0, vertical orientation.
TEST(FontPlatformBench, FontCreateWeb)
{
    using namespace FontPlatformBenchmark;
    auto& datas = webPlatformDatas();
    runShape("FontCreateWeb"_s, expectedFontCreateWeb, datas.size() * 1024,
        [&] { return 0; },
        [&](int, Digest& digest) {
            for (auto& data : datas) {
                auto font = Font::create(data, Font::Origin::Remote);
                addFontDigest(digest, font.get());
            }
        });
}

// The first widthForGlyph over 4,096 glyph ids of a fresh font (Times at 16, the same font bold-synthesised, and Hiragino
// vertical, which takes platformWidthForGlyph's vertical branch). A glyph stands for 2 bytes.
TEST(FontPlatformBench, GlyphWidthMiss)
{
    using namespace FontPlatformBenchmark;
    auto glyphs = sequentialGlyphs(glyphMissCount);
    runShape("GlyphWidthMiss"_s, expectedGlyphWidthMiss, glyphs.size() * 3 * sizeof(Glyph),
        [&] {
            Vector<Ref<Font>> fonts;
            fonts.append(Font::create(systemPlatformData("Times-Roman", 16)));
            fonts.append(Font::create(systemPlatformData("Times-Roman", 16, FontOrientation::Horizontal, true)));
            fonts.append(Font::create(systemPlatformData("HiraginoSans-W3", 16, FontOrientation::Vertical)));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts) {
                for (Glyph glyph : glyphs)
                    digest.add(exportedFontWidthForGlyph(font.get(), glyph));
            }
        });
}

// The first boundsForGlyph over the same inputs; the bold-synthesised font adds the synthetic bold offset to each width.
TEST(FontPlatformBench, GlyphBoundsMiss)
{
    using namespace FontPlatformBenchmark;
    auto glyphs = sequentialGlyphs(glyphMissCount);
    runShape("GlyphBoundsMiss"_s, expectedGlyphBoundsMiss, glyphs.size() * 3 * sizeof(Glyph),
        [&] {
            Vector<Ref<Font>> fonts;
            fonts.append(Font::create(systemPlatformData("Times-Roman", 16)));
            fonts.append(Font::create(systemPlatformData("Times-Roman", 16, FontOrientation::Horizontal, true)));
            fonts.append(Font::create(systemPlatformData("HiraginoSans-W3", 16, FontOrientation::Vertical)));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts) {
                for (Glyph glyph : glyphs) {
                    FloatRect bounds = exportedFontBoundsForGlyph(font.get(), glyph);
                    digest.add(bounds.x());
                    digest.add(bounds.y());
                    digest.add(bounds.width());
                    digest.add(bounds.height());
                }
            }
        });
}

// supportsCodePoint over 1,000 code points on a fresh font (Times, and the web font BenchPlain), then platformSupportsCodePoint
// directly (no cache) and with a variation selector (the early false). A code point stands for 4 bytes.
TEST(FontPlatformBench, CodePointProbeCold)
{
    using namespace FontPlatformBenchmark;
    auto codePoints = probeCodePoints();
    runShape("CodePointProbeCold"_s, expectedCodePointProbeCold, codePoints.size() * 2 * 3 * sizeof(char32_t),
        [&] {
            Vector<Ref<Font>> fonts;
            fonts.append(Font::create(systemPlatformData("Times-Roman", 16)));
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchPlain"), 16), Font::Origin::Remote));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts) {
                uint64_t supported = 0;
                for (char32_t codePoint : codePoints)
                    supported += font->supportsCodePoint(codePoint);
                digest.add(supported);
                supported = 0;
                for (char32_t codePoint : codePoints)
                    supported += font->platformSupportsCodePoint(codePoint);
                digest.add(supported);
                supported = 0;
                for (char32_t codePoint : codePoints)
                    supported += font->platformSupportsCodePoint(codePoint, 0xFE0F);
                digest.add(supported);
            }
        });
}

// variantCapsSupportedForSynthesis, and with it supportsSmallCaps, AllSmallCaps, PetiteCaps and AllPetiteCaps, on fresh fonts:
// each feature is looked up once per font. A call stands for 1 byte.
TEST(FontPlatformBench, CapsFresh)
{
    using namespace FontPlatformBenchmark;
    static constexpr std::array variants { FontVariantCaps::Normal, FontVariantCaps::Small, FontVariantCaps::AllSmall, FontVariantCaps::Petite, FontVariantCaps::AllPetite, FontVariantCaps::Unicase, FontVariantCaps::Titling };
    runShape("CapsFresh"_s, expectedCapsFresh, 10 * variants.size(),
        [&] {
            Vector<Ref<Font>> fonts = freshSystemFonts({ 0, 1, 3, 6, 9, 10, 12, 13 });
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchSmallCaps"), 16), Font::Origin::Remote));
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchPlain"), 16), Font::Origin::Remote));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts) {
                for (auto variant : variants)
                    digest.add(font->variantCapsSupportedForSynthesis(variant));
            }
        });
}

// The same calls on warm fonts: a million per pass, so that a pass is milliseconds and a sum of its results resolves.
TEST(FontPlatformBench, CapsWarm)
{
    using namespace FontPlatformBenchmark;
    static constexpr std::array variants { FontVariantCaps::Small, FontVariantCaps::AllSmall, FontVariantCaps::Petite, FontVariantCaps::AllPetite };
    runShape("CapsWarm"_s, expectedCapsWarm, static_cast<size_t>(capsWarmIterations) * 2 * variants.size(),
        [&] {
            Vector<Ref<Font>> fonts;
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchSmallCaps"), 16), Font::Origin::Remote));
            fonts.append(Font::create(systemPlatformData("HoeflerText-Regular", 16)));
            for (auto& font : fonts) {
                for (auto variant : variants)
                    font->variantCapsSupportedForSynthesis(variant);
            }
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            std::array<uint64_t, 4> trues { };
            for (unsigned i = 0; i < capsWarmIterations; ++i) {
                for (auto& font : fonts) {
                    for (unsigned v = 0; v < variants.size(); ++v)
                        trues[v] += font->variantCapsSupportedForSynthesis(variants[v]);
                }
            }
            for (auto count : trues)
                digest.add(count);
        });
}

// supportsOpenTypeAlternateHalfWidths on fresh fonts, with and without a feature array. A call stands for 1 byte.
TEST(FontPlatformBench, HalfWidthFeature)
{
    using namespace FontPlatformBenchmark;
    runShape("HalfWidthFeature"_s, expectedHalfWidthFeature, 11,
        [&] {
            Vector<Ref<Font>> fonts = freshSystemFonts({ 0, 1, 6, 7, 8, 9, 10 });
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchSmallCaps"), 16), Font::Origin::Remote));
            fonts.append(Font::create(webPlatformData(syntheticFont("Ahem"), 16), Font::Origin::Remote));
            fonts.append(Font::create(webPlatformData(syntheticFont("BenchPlain"), 16), Font::Origin::Remote));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts)
                digest.add(font->supportsOpenTypeAlternateHalfWidths());
        });
}

// isProbablyOnlyUsedToRenderIcons: the early false on a drawn 'a', the plane test, and the Basic Latin and Arabic range scans.
TEST(FontPlatformBench, IconProbe)
{
    using namespace FontPlatformBenchmark;
    runShape("IconProbe"_s, expectedIconProbe, 8,
        [&] {
            Vector<Ref<Font>> fonts = freshSystemFonts({ 1, 10 });
            for (auto* family : { "BenchPlain", "BenchIcons", "BenchEmptyA" })
                fonts.append(Font::create(webPlatformData(syntheticFont(family), 16), Font::Origin::Remote));
            return fonts;
        },
        [&](Vector<Ref<Font>>& fonts, Digest& digest) {
            for (auto& font : fonts)
                digest.add(font->isProbablyOnlyUsedToRenderIcons());
        });
}

// FontCascade::width over a 2,000-character CJK-heavy TextRun and a Latin one, five passes, on a fresh FontCascade: the
// per-character isCJKIdeographOrSymbol, canReceiveTextEmphasis and the simplified-measuring tests run inside. A character
// stands for 2 bytes.
TEST(FontPlatformBench, CJKIdeographOrSymbolText)
{
    using namespace FontPlatformBenchmark;
    String cjk = cjkText();
    String latin = latinText();
    runShape("CJKIdeographOrSymbolText"_s, expectedCJKIdeographOrSymbolText, static_cast<size_t>(textLength) * 2 * textPasses * 2,
        [&] {
            FontCascadeDescription description;
            description.setOneFamily("Times"_s);
            description.setUsedSize(16);
            FontCascade fontCascade(WTF::move(description));
            fontCascade.update();
            return fontCascade;
        },
        [&](FontCascade& fontCascade, Digest& digest) {
            TextRun cjkRun { cjk };
            TextRun latinRun { latin };
            for (unsigned pass = 0; pass < textPasses; ++pass) {
                digest.add(fontCascade.width(cjkRun));
                digest.add(fontCascade.width(latinRun));
            }
        });
}

// The S5 predicates directly over every char32_t from 0 to 0x10FFFF (surrogates included; capitalized skips them, which it
// asserts on in Debug): isCJKIdeograph, isCJKIdeographOrSymbol, canReceiveTextEmphasis, shouldIgnoreRotation,
// characterCanUseSimplifiedTextMeasuring with both whitespace values, capitalized and resolveEmojiPolicy. About 9 million
// calls a pass. A code point stands for 4 bytes.
TEST(FontPlatformBench, SimplifiedMeasuringRange)
{
    using namespace FontPlatformBenchmark;
    runShape("SimplifiedMeasuringRange"_s, expectedSimplifiedMeasuringRange, static_cast<size_t>(maxCodePoint + 1) * sizeof(char32_t),
        [&] { return 0; },
        [&](int, Digest& digest) {
            std::array<uint64_t, 6> trues { };
            uint64_t mixed = 0xcbf29ce484222325ULL;
            for (char32_t codePoint = 0; codePoint <= maxCodePoint; ++codePoint) {
                unsigned mask = FontCascade::isCJKIdeograph(codePoint)
                    | FontCascade::isCJKIdeographOrSymbol(codePoint) << 1
                    | FontCascade::canReceiveTextEmphasis(codePoint) << 2
                    | exportedShouldIgnoreRotation(codePoint) << 3
                    | WidthIterator::characterCanUseSimplifiedTextMeasuring(codePoint, false) << 4
                    | WidthIterator::characterCanUseSimplifiedTextMeasuring(codePoint, true) << 5;
                for (unsigned i = 0; i < trues.size(); ++i)
                    trues[i] += (mask >> i) & 1;
                bool surrogate = codePoint >= 0xD800 && codePoint <= 0xDFFF;
                unsigned capitalizedValue = surrogate ? 0 : capitalized(codePoint).value_or(0);
                auto policy = FontCascade::resolveEmojiPolicy(static_cast<FontVariantEmoji>(codePoint & 3), codePoint);
                mixed = (mixed ^ (mask | static_cast<uint64_t>(capitalizedValue) << 8 | static_cast<uint64_t>(policy) << 40)) * 0x100000001b3ULL;
            }
            for (auto count : trues)
                digest.add(count);
            digest.add(mixed);
            // The counts recorded from the C++ implementation.
            EXPECT_EQ(99168u, trues[0]);
            EXPECT_EQ(101970u, trues[1]);
            EXPECT_EQ(298286u, trues[2]);
            EXPECT_EQ(185767u, trues[3]);
        });
}

} // namespace TestWebKitAPI

#endif // USE(CORE_TEXT)
