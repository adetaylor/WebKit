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
#include <WebCore/AV1Utilities.h>
#include <WebCore/H264Utilities.h>
#include <WebCore/HEVCUtilities.h>
#include <WebCore/MIMESniffer.h>
#include <WebCore/VP9Utilities.h>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/StringView.h>
#include <wtf/text/WTFString.h>

#if PLATFORM(COCOA) && ENABLE(MEDIA_SOURCE)
#include <WebCore/ISOBMFFTrackInfoParser.h>
#endif

#if PLATFORM(COCOA) && ENABLE(VP9)
#include <WebCore/VP9UtilitiesCocoa.h>
#endif

// The media codec parsers and sniffers, one test for each input shape, through their production entry points. Each
// test runs one pass over its inputs and checks the checksum of the results. With WEBKIT_RUN_BENCHMARKS=1 in the
// environment, it then times a fixed number of passes and prints "<Shape>: <ms> ms <MB/s> MB/s checksum=<checksum>".
// With WEBKIT_BENCH_SETUP_ONLY=1 as well, it returns before the timed passes and prints nothing.
//
// The expected checksums are the recorded checksums of each shape's results. A test that fails on one prints the value
// its pass produced.

namespace TestWebKitAPI {

using namespace WebCore;

namespace MediaCodecsBench {

// FNV-1a over every output, in a fixed order.
class Digest {
public:
    void addInteger(uint64_t value)
    {
        for (unsigned i = 0; i < 8; ++i)
            addByte(static_cast<uint8_t>(value >> (8 * i)));
    }
    void addBoolean(bool value) { addByte(value ? 1 : 2); }
    void addString(const String& string)
    {
        if (string.isNull()) {
            addByte(0xFF);
            return;
        }
        addInteger(string.length());
        StringView view { string };
        for (char16_t character : view.codeUnits()) {
            addByte(static_cast<uint8_t>(character));
            addByte(static_cast<uint8_t>(character >> 8));
        }
    }
    uint64_t value() const { return m_hash; }

private:
    void addByte(uint8_t byte) { m_hash = (m_hash ^ byte) * 0x100000001B3ULL; }

    uint64_t m_hash { 0xCBF29CE484222325ULL };
};

// The timed passes read each output's scalars and lengths only, so that their time is the entry points'.
class Tally {
public:
    void addInteger(uint64_t value) { m_value += value; }
    void addBoolean(bool value) { m_value += value; }
    void addString(const String& string) { m_value += string.length() + string.isNull(); }
    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0 };
};

// splitmix64.
class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }

    uint64_t next()
    {
        m_state += 0x9E3779B97F4A7C15ULL;
        uint64_t z = m_state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        return z ^ (z >> 31);
    }
    unsigned below(unsigned bound) { return static_cast<unsigned>(next() % bound); }
    uint8_t byte() { return static_cast<uint8_t>(next() >> 24); }

private:
    uint64_t m_state;
};

static volatile uint64_t timedSink;

static bool environmentFlag(const char* name)
{
    auto* value = std::getenv(name);
    return value && *value && *value != '0';
}

template<typename Pass>
static void runShape(ASCIILiteral shape, uint64_t bytesPerPass, unsigned benchmarkPasses, uint64_t expectedChecksum, const Pass& pass)
{
    Digest digest;
    pass(digest);
    uint64_t checksum = digest.value();

    EXPECT_EQ(checksum, expectedChecksum) << shape.characters() << " checksum=0x" << std::hex << checksum;

    if (!environmentFlag("WEBKIT_RUN_BENCHMARKS") || environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    Tally tally;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < benchmarkPasses; ++i)
        pass(tally);
    auto elapsed = MonotonicTime::now() - start;
    timedSink = tally.value();
    double megabytes = static_cast<double>(bytesPerPass) * benchmarkPasses / 1000000;
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=0x%016llx\n", shape, elapsed.milliseconds(), megabytes / elapsed.seconds(), static_cast<unsigned long long>(checksum));
    fflush(stdout);
}

static void appendBE32(Vector<uint8_t>& out, uint32_t value)
{
    out.append(static_cast<uint8_t>(value >> 24));
    out.append(static_cast<uint8_t>(value >> 16));
    out.append(static_cast<uint8_t>(value >> 8));
    out.append(static_cast<uint8_t>(value));
}

static void appendText(Vector<uint8_t>& out, ASCIILiteral text)
{
    for (auto character : text.span())
        out.append(static_cast<uint8_t>(character));
}

static void appendRandom(Vector<uint8_t>& out, Random& random, size_t count)
{
    for (size_t i = 0; i < count; ++i)
        out.append(random.byte());
}

// Writes bits most significant first.
class BitWriter {
public:
    void writeBits(uint32_t value, unsigned count)
    {
        for (unsigned i = count; i--;)
            writeBit((value >> i) & 1);
    }
    void writeFlag(bool flag) { writeBit(flag); }
    void writeExpGolomb(uint32_t value)
    {
        uint64_t shifted = static_cast<uint64_t>(value) + 1;
        unsigned length = 0;
        while ((shifted >> length) > 1)
            ++length;
        writeBits(0, length);
        for (unsigned i = length + 1; i--;)
            writeBit((shifted >> i) & 1);
    }
    Vector<uint8_t> takeBytes()
    {
        if (m_bitCount)
            m_bytes.append(m_current << (8 - m_bitCount));
        m_current = 0;
        m_bitCount = 0;
        return std::exchange(m_bytes, { });
    }

private:
    void writeBit(unsigned bit)
    {
        m_current = static_cast<uint8_t>((m_current << 1) | (bit & 1));
        if (++m_bitCount == 8) {
            m_bytes.append(m_current);
            m_current = 0;
            m_bitCount = 0;
        }
    }

    Vector<uint8_t> m_bytes;
    uint8_t m_current { 0 };
    unsigned m_bitCount { 0 };
};

// A list of byte sequences held in one allocation.
struct ByteSequences {
    Vector<uint8_t> bytes;
    Vector<std::pair<size_t, size_t>> ranges; // offset, size

    void add(const Vector<uint8_t>& sequence)
    {
        ranges.append({ bytes.size(), sequence.size() });
        bytes.appendVector(sequence);
    }
    std::span<const uint8_t> at(size_t index) const
    {
        auto [offset, size] = ranges[index];
        return bytes.span().subspan(offset, size);
    }
    size_t count() const { return ranges.size(); }
};

template<typename Sink>
static void addMIMEType(Sink& sink, const String& mimeType)
{
    sink.addString(mimeType);
}

// MARK: Sniffers

// A 4 KB ftyp box whose brand list ends with "mp42": the brand loop runs to the last of about 1,020 entries.
static Vector<uint8_t> makeMP4Input()
{
    constexpr uint32_t size = 4096;
    Vector<uint8_t> data;
    appendBE32(data, size);
    appendText(data, "ftyp"_s);
    appendText(data, "isom"_s); // major brand: not mp4, so the loop runs
    appendBE32(data, 0x200); // minor version
    static constexpr std::array<ASCIILiteral, 4> brands { "iso2"_s, "avc1"_s, "dash"_s, "cmfc"_s };
    for (unsigned i = 0; data.size() + 4 < size; ++i)
        appendText(data, brands[i % brands.size()]);
    appendText(data, "mp42"_s);
    return data;
}

// The EBML header of a WebM file, as MIMESniffer's unit test has it, padded to 64 bytes.
static Vector<uint8_t> makeWebMInput()
{
    static constexpr std::array<uint8_t, 41> header { 0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F, 0x42, 0x86, 0x81, 0x01, 0x42, 0xF7, 0x81, 0x01, 0x42, 0xF2, 0x81, 0x04, 0x42, 0xF3, 0x81, 0x08, 0x42, 0x82, 0x84, 0x77, 0x65, 0x62, 0x6D, 0x42, 0x87, 0x81, 0x04, 0x42, 0x85 };
    Vector<uint8_t> data;
    data.append(std::span { header });
    while (data.size() < 64)
        data.append(0);
    return data;
}

// An MPEG-1 Layer III frame header, 128 kbps at 48 kHz (a frame of 384 bytes) with no ID3 tag, then the next frame's
// header, in a 512-byte buffer.
static Vector<uint8_t> makeMP3Input()
{
    Vector<uint8_t> data(FillWith { }, 512, 0);
    data[0] = 0xFF;
    data[1] = 0xFB;
    data[2] = 0x94;
    data[3] = 0x64;
    data[384] = 0xFF;
    data[385] = 0xFB;
    data[386] = 0xC4;
    data[387] = 0x64;
    return data;
}

// 512 pseudo-random bytes that no signature matches: every pattern of the table and the three sniffers is tried.
static Vector<uint8_t> makeNoMatchInput(uint64_t seed)
{
    Random random(seed);
    Vector<uint8_t> data;
    data.append(0x7E);
    appendRandom(data, random, 511);
    return data;
}

struct SniffInputs {
    Vector<Vector<uint8_t>> inputs;
    uint64_t bytes { 0 };

    void add(Vector<uint8_t>&& input)
    {
        bytes += input.size();
        inputs.append(WTF::move(input));
    }
};

template<typename Sink>
static void runSniffPass(const SniffInputs& inputs, Sink& sink, unsigned repetitions)
{
    for (unsigned i = 0; i < repetitions; ++i) {
        for (auto& input : inputs.inputs)
            addMIMEType(sink, MIMESniffer::getMIMETypeFromContent(input.span()));
    }
}

template<typename Sink>
static void runModelSniffPass(const SniffInputs& inputs, Sink& sink, unsigned repetitions)
{
    for (unsigned i = 0; i < repetitions; ++i) {
        for (auto& input : inputs.inputs)
            addMIMEType(sink, MIMESniffer::getModelMIMETypeFromContent(input.span()));
    }
}

static SniffInputs makeSniffModelInputs()
{
    Random random(0x4d6f64656cULL);
    SniffInputs inputs;

    Vector<uint8_t> gltf;
    appendText(gltf, "glTF"_s);
    appendBE32(gltf, 2);
    appendRandom(gltf, random, 248);
    inputs.add(WTF::move(gltf));

    Vector<uint8_t> usdz;
    appendText(usdz, "PK"_s);
    usdz.append(3);
    usdz.append(4);
    appendRandom(usdz, random, 252);
    inputs.add(WTF::move(usdz));

    // Binary STL: an 80-byte header that is not "solid", a little-endian count of 20 triangles, 50 bytes each.
    Vector<uint8_t> stl;
    appendText(stl, "binary STL exported by a modelling tool"_s);
    while (stl.size() < 80)
        stl.append(' ');
    constexpr uint32_t triangleCount = 20;
    stl.append(static_cast<uint8_t>(triangleCount));
    stl.append(0);
    stl.append(0);
    stl.append(0);
    appendRandom(stl, random, triangleCount * 50);
    inputs.add(WTF::move(stl));

    inputs.add(makeNoMatchInput(0x4e6f4d6f64656cULL));
    return inputs;
}

// MARK: ISO-BMFF moov

#if PLATFORM(COCOA) && ENABLE(MEDIA_SOURCE)

static void appendBE64(Vector<uint8_t>& out, uint64_t value)
{
    appendBE32(out, static_cast<uint32_t>(value >> 32));
    appendBE32(out, static_cast<uint32_t>(value));
}

static Vector<uint8_t> makeBox(ASCIILiteral type, const Vector<uint8_t>& body)
{
    Vector<uint8_t> out;
    appendBE32(out, static_cast<uint32_t>(8 + body.size()));
    appendText(out, type);
    out.appendVector(body);
    return out;
}

static Vector<uint8_t> makeMvhd(uint32_t timescale)
{
    Vector<uint8_t> body;
    appendBE32(body, 0); // version 0, flags 0
    appendBE32(body, 0); // creation_time
    appendBE32(body, 0); // modification_time
    appendBE32(body, timescale);
    appendBE32(body, 0); // duration
    appendBE32(body, 0x00010000); // rate
    return makeBox("mvhd"_s, body);
}

static Vector<uint8_t> makeTkhd(uint32_t trackID)
{
    Vector<uint8_t> body;
    appendBE32(body, 0x00000003); // version 0, flags: enabled, in movie
    appendBE32(body, 0); // creation_time
    appendBE32(body, 0); // modification_time
    appendBE32(body, trackID);
    appendBE32(body, 0); // reserved
    appendBE32(body, 0); // duration
    return makeBox("tkhd"_s, body);
}

static Vector<uint8_t> makeElst(bool version1, uint64_t segmentDuration, int64_t mediaTime)
{
    Vector<uint8_t> body;
    appendBE32(body, version1 ? 0x01000000 : 0);
    appendBE32(body, 1); // entry_count
    if (version1) {
        appendBE64(body, segmentDuration);
        appendBE64(body, static_cast<uint64_t>(mediaTime));
    } else {
        appendBE32(body, static_cast<uint32_t>(segmentDuration));
        appendBE32(body, static_cast<uint32_t>(static_cast<int32_t>(mediaTime)));
    }
    appendBE32(body, 0x00010000); // media_rate
    return makeBox("elst"_s, body);
}

// A moov body of an mvhd, a udta, and eight traks. Tracks 1 to 7 have an edts, in a version 0 elst box for the even
// track IDs and version 1 for the odd. Tracks 1, 2, 4, 5 and 7 start with an empty edit (media_time -1) and are in
// the result; tracks 3 and 6 have a real edit, and track 8 has no edts, so they are left out.
static Vector<uint8_t> makeMoovBody()
{
    Vector<uint8_t> moov;
    moov.appendVector(makeMvhd(600));

    Vector<uint8_t> userData;
    for (unsigned i = 0; i < 48; ++i)
        userData.append(static_cast<uint8_t>(i));
    moov.appendVector(makeBox("udta"_s, userData));

    for (uint32_t trackID = 1; trackID <= 8; ++trackID) {
        Vector<uint8_t> trak;
        trak.appendVector(makeTkhd(trackID));
        bool hasEdit = trackID != 8;
        if (hasEdit) {
            bool emptyEdit = trackID % 3;
            auto elst = makeElst(trackID % 2, 300 * trackID, emptyEdit ? -1 : 0);
            trak.appendVector(makeBox("edts"_s, elst));
        }
        Vector<uint8_t> mediaBox;
        for (unsigned i = 0; i < 24; ++i)
            mediaBox.append(static_cast<uint8_t>(trackID + i));
        trak.appendVector(makeBox("mdia"_s, mediaBox));
        moov.appendVector(makeBox("trak"_s, trak));
    }
    return moov;
}

template<typename Sink>
static void runMoovPass(const Vector<uint8_t>& moov, Sink& sink, unsigned repetitions)
{
    for (unsigned i = 0; i < repetitions; ++i) {
        auto tracks = ISOBMFFTrackInfoParser::parseMoovBody(moov.span());
        sink.addInteger(tracks.size());
        for (auto& track : tracks) {
            sink.addInteger(track.trackID);
            sink.addInteger(static_cast<uint64_t>(track.emptyEditOffset.timeValue()));
            sink.addInteger(track.emptyEditOffset.timeScale());
        }
    }
}

#endif // PLATFORM(COCOA) && ENABLE(MEDIA_SOURCE)

// MARK: VP8 and VP9 frames

#if PLATFORM(COCOA) && ENABLE(VP9)

constexpr uint32_t vp09FourCC = 0x76703039; // 'vp09'
constexpr uint32_t vp08FourCC = 0x76703038; // 'vp08'

static void writeVP9FrameStart(BitWriter& writer, unsigned profile)
{
    writer.writeBits(2, 2); // frame_marker
    writer.writeBits(profile & 1, 1);
    writer.writeBits(profile >> 1, 1);
    if (profile == 3)
        writer.writeBits(0, 1); // reserved_zero
}

static Vector<uint8_t> makeVP9KeyFrame(Random& random, unsigned profile)
{
    BitWriter writer;
    writeVP9FrameStart(writer, profile);
    writer.writeFlag(false); // show_existing_frame
    writer.writeFlag(false); // frame_type: key frame
    writer.writeFlag(true); // show_frame
    writer.writeFlag(false); // error_resilient_mode
    writer.writeBits(0x49, 8);
    writer.writeBits(0x83, 8);
    writer.writeBits(0x42, 8);
    if (profile >= 2)
        writer.writeFlag(random.below(2)); // ten_or_twelve_bit
    writer.writeBits(2, 3); // color_space: BT.709
    writer.writeFlag(false); // color_range
    if (profile == 1 || profile == 3) {
        writer.writeFlag(false); // subsampling_x
        writer.writeFlag(false); // subsampling_y
        writer.writeFlag(false); // reserved_zero
    }
    writer.writeBits(1279, 16); // frame_width_minus_1
    writer.writeBits(719, 16); // frame_height_minus_1
    writer.writeFlag(false); // render_and_frame_size_different
    auto frame = writer.takeBytes();
    appendRandom(frame, random, 16 + random.below(48));
    return frame;
}

static Vector<uint8_t> makeVP9InterFrame(Random& random, unsigned profile)
{
    BitWriter writer;
    writeVP9FrameStart(writer, profile);
    writer.writeFlag(false); // show_existing_frame
    writer.writeFlag(true); // frame_type: non-key frame
    writer.writeFlag(true); // show_frame
    writer.writeFlag(false); // error_resilient_mode
    writer.writeBits(0, 2); // reset_frame_context
    auto frame = writer.takeBytes();
    appendRandom(frame, random, 8 + random.below(600));
    return frame;
}

static Vector<uint8_t> makeVP9ShowExistingFrame(Random& random, unsigned profile)
{
    BitWriter writer;
    writeVP9FrameStart(writer, profile);
    writer.writeFlag(true); // show_existing_frame
    writer.writeBits(random.below(8), 3); // frame_to_show_map_idx
    return writer.takeBytes();
}

static Vector<uint8_t> makeVP8KeyFrame(Random& random)
{
    Vector<uint8_t> frame;
    // The frame tag, then the start code that the parser reads from bytes 3 to 5.
    frame.append(0x10);
    frame.append(0x02);
    frame.append(0x00);
    frame.append(0x9D);
    frame.append(0x01);
    frame.append(0x2A);
    frame.append(0x00); // width 1280
    frame.append(0x05);
    frame.append(0xD0); // height 720
    frame.append(0x02);
    frame.append(0x00);
    appendRandom(frame, random, 16 + random.below(48));
    return frame;
}

static Vector<uint8_t> makeVP8InterFrame(Random& random)
{
    Vector<uint8_t> frame;
    frame.append(0x11);
    frame.append(0x02);
    frame.append(0x00);
    frame.append(random.byte() & 0x7F);
    appendRandom(frame, random, 7 + random.below(600));
    return frame;
}

struct FrameInputs {
    ByteSequences frames;
    uint32_t codec { 0 };
    uint64_t bytes { 0 };
};

// 1,000 frames: a key frame every 30th, profiles 0 to 3 in turn, a show_existing_frame and a one-byte frame at
// intervals, and the rest inter frames.
static FrameInputs makeVP9Frames()
{
    Random random(0x56503946726d73ULL);
    FrameInputs inputs;
    inputs.codec = vp09FourCC;
    for (unsigned i = 0; i < 1000; ++i) {
        unsigned profile = (i / 30) % 4;
        if (!(i % 30))
            inputs.frames.add(makeVP9KeyFrame(random, profile));
        else if (i % 97 == 50)
            inputs.frames.add(makeVP9ShowExistingFrame(random, profile));
        else if (i % 211 == 100)
            inputs.frames.add({ });
        else
            inputs.frames.add(makeVP9InterFrame(random, profile));
    }
    inputs.bytes = inputs.frames.bytes.size();
    return inputs;
}

static FrameInputs makeVP8Frames()
{
    Random random(0x56503846726d73ULL);
    FrameInputs inputs;
    inputs.codec = vp08FourCC;
    for (unsigned i = 0; i < 1000; ++i) {
        if (!(i % 30))
            inputs.frames.add(makeVP8KeyFrame(random));
        else if (i % 211 == 100)
            inputs.frames.add({ });
        else
            inputs.frames.add(makeVP8InterFrame(random));
    }
    inputs.bytes = inputs.frames.bytes.size();
    return inputs;
}

template<typename Sink>
static void runVPXKeyframePass(const FrameInputs& inputs, Sink& sink)
{
    uint64_t keyframes = 0;
    for (size_t i = 0; i < inputs.frames.count(); ++i)
        keyframes += vpxFrameIsKeyframe(inputs.codec, inputs.frames.at(i));
    sink.addInteger(keyframes);
}

#endif // PLATFORM(COCOA) && ENABLE(VP9)

// MARK: avcC

// An SPS NAL unit whose VUI bitstream_restriction() sets max_num_reorder_frames, so that the walk has to go through
// the frame size and the VUI.
static Vector<uint8_t> makeSPSWithMaxNumReorderFrames(uint32_t reorderFrames, uint8_t profile, uint32_t widthInMacroblocks)
{
    BitWriter writer;
    writer.writeBits(profile, 8); // profile_idc
    writer.writeBits(0, 8); // constraint flags
    writer.writeBits(30, 8); // level_idc
    writer.writeExpGolomb(0); // seq_parameter_set_id
    writer.writeExpGolomb(0); // log2_max_frame_num_minus4
    writer.writeExpGolomb(0); // pic_order_cnt_type
    writer.writeExpGolomb(0); // log2_max_pic_order_cnt_lsb_minus4
    writer.writeExpGolomb(reorderFrames + 1); // max_num_ref_frames
    writer.writeFlag(false); // gaps_in_frame_num_value_allowed_flag
    writer.writeExpGolomb(widthInMacroblocks - 1); // pic_width_in_mbs_minus1
    writer.writeExpGolomb(widthInMacroblocks / 2); // pic_height_in_map_units_minus1
    writer.writeFlag(true); // frame_mbs_only_flag
    writer.writeFlag(false); // direct_8x8_inference_flag
    writer.writeFlag(false); // frame_cropping_flag
    writer.writeFlag(true); // vui_parameters_present_flag
    writer.writeFlag(true); // aspect_ratio_info_present_flag
    writer.writeBits(1, 8); // aspect_ratio_idc: 1:1
    writer.writeFlag(false); // overscan_info_present_flag
    writer.writeFlag(true); // video_signal_type_present_flag
    writer.writeBits(5, 3); // video_format
    writer.writeFlag(false); // video_full_range_flag
    writer.writeFlag(true); // colour_description_present_flag
    writer.writeBits(1, 8); // colour_primaries
    writer.writeBits(1, 8); // transfer_characteristics
    writer.writeBits(1, 8); // matrix_coefficients
    writer.writeFlag(false); // chroma_loc_info_present_flag
    writer.writeFlag(true); // timing_info_present_flag
    writer.writeBits(1001, 32); // num_units_in_tick
    writer.writeBits(60000, 32); // time_scale
    writer.writeFlag(true); // fixed_frame_rate_flag
    writer.writeFlag(false); // nal_hrd_parameters_present_flag
    writer.writeFlag(false); // vcl_hrd_parameters_present_flag
    writer.writeFlag(false); // pic_struct_present_flag
    writer.writeFlag(true); // bitstream_restriction_flag
    writer.writeFlag(true); // motion_vectors_over_pic_boundaries_flag
    writer.writeExpGolomb(2); // max_bytes_per_pic_denom
    writer.writeExpGolomb(1); // max_bits_per_mb_denom
    writer.writeExpGolomb(15); // log2_max_mv_length_horizontal
    writer.writeExpGolomb(15); // log2_max_mv_length_vertical
    writer.writeExpGolomb(reorderFrames); // max_num_reorder_frames
    writer.writeExpGolomb(reorderFrames + 1); // max_dec_frame_buffering

    Vector<uint8_t> sps;
    sps.append(0x67); // nal_ref_idc 3, nal_unit_type 7
    sps.appendVector(writer.takeBytes());
    return sps;
}

static Vector<uint8_t> makeAVCC(const Vector<uint8_t>& sps)
{
    Vector<uint8_t> avcC;
    avcC.append(0x01); // configurationVersion
    avcC.append(sps[1]); // AVCProfileIndication
    avcC.append(0x00); // profile_compatibility
    avcC.append(0x1E); // AVCLevelIndication
    avcC.append(0xFF); // lengthSizeMinusOne 3
    avcC.append(0xE1); // one SPS
    avcC.append(static_cast<uint8_t>(sps.size() >> 8));
    avcC.append(static_cast<uint8_t>(sps.size() & 0xFF));
    avcC.appendVector(sps);
    avcC.append(0x01); // one PPS
    avcC.append(0x00);
    avcC.append(0x04);
    avcC.append(0x68);
    avcC.append(0xCE);
    avcC.append(0x3C);
    avcC.append(0x80);
    return avcC;
}

// MARK: Codec strings

static Vector<String> makeVPCodecStrings()
{
    return {
        "vp09.00.10.08"_s,
        "vp09.00.41.08.01.01.01.01.00"_s,
        "vp09.02.10.10.01.09.16.09.01"_s,
        "vp09.01.62.12.03.22.18.00.01"_s,
        "vp08.00.41.08.01.01.01.01.00"_s,
        "vp09.03.21.12"_s,
        "vp9"_s,
        "vp09.00.10.09"_s,
        "vp09.04.10.08"_s,
    };
}

static Vector<String> makeAV1CodecStrings()
{
    return {
        "av01.0.04M.08"_s,
        "av01.2.19H.12.1.110.09.16.09.1"_s,
        "av01.0.08M.10.0.110.09.16.09.0"_s,
        "av01.1.12H.10"_s,
        "av01.0.31M.08"_s,
        "av01.0.04M.08.0.110.01.01"_s,
        "av01.0.24M.08"_s,
        "av01.3.04M.08"_s,
    };
}

static Vector<String> makeAV1ProfileAndLevelStrings()
{
    return { "0"_s, "1"_s, "2"_s, "3"_s, "4"_s, "8"_s, "13"_s, "19"_s, "31"_s };
}

static Vector<String> makeAVCCodecStrings()
{
    return {
        "avc1.64001f"_s,
        "avc1.42E01E"_s,
        "avc1.4d401f"_s,
        "avc1.640028"_s,
        "avc3.42E01E"_s,
        "avc1.100000000"_s,
    };
}

static Vector<String> makeDoViCodecStrings()
{
    return {
        "dvh1.05.06"_s,
        "dvhe.stn.13"_s,
        "dva1.09.00.extra"_s,
        "dvhe.08.09"_s,
        "dvh1.09.05"_s,
        "dvh1.04.10"_s,
    };
}

static uint64_t charactersIn(const Vector<String>& strings)
{
    uint64_t total = 0;
    for (auto& string : strings)
        total += string.length();
    return total;
}

template<typename Sink>
static void addVPRecord(Sink& sink, const std::optional<VPCodecConfigurationRecord>& record)
{
    sink.addBoolean(record.has_value());
    if (!record)
        return;
    sink.addString(record->codecName);
    sink.addInteger(record->profile);
    sink.addInteger(record->level);
    sink.addInteger(record->bitDepth);
    sink.addInteger(record->chromaSubsampling);
    sink.addInteger(record->videoFullRangeFlag);
    sink.addInteger(record->colorPrimaries);
    sink.addInteger(record->transferCharacteristics);
    sink.addInteger(record->matrixCoefficients);
    sink.addInteger(record->frameWidth);
    sink.addInteger(record->frameHeight);
}

template<typename Sink>
static void addAV1Record(Sink& sink, const std::optional<AV1CodecConfigurationRecord>& record)
{
    sink.addBoolean(record.has_value());
    if (!record)
        return;
    sink.addString(record->codecName);
    sink.addInteger(static_cast<uint64_t>(record->profile));
    sink.addInteger(static_cast<uint64_t>(record->level));
    sink.addInteger(static_cast<uint64_t>(record->tier));
    sink.addInteger(record->bitDepth);
    sink.addInteger(record->monochrome);
    sink.addInteger(record->chromaSubsampling);
    sink.addInteger(record->colorPrimaries);
    sink.addInteger(record->transferCharacteristics);
    sink.addInteger(record->matrixCoefficients);
    sink.addInteger(static_cast<uint64_t>(record->videoFullRangeFlag));
    sink.addInteger(record->width);
    sink.addInteger(record->height);
}

template<typename Sink>
static void addAVCParameters(Sink& sink, const std::optional<AVCParameters>& parameters)
{
    sink.addBoolean(parameters.has_value());
    if (!parameters)
        return;
    sink.addInteger(parameters->profileIDC);
    sink.addInteger(parameters->constraintsFlags);
    sink.addInteger(parameters->levelIDC);
}

template<typename Sink>
static void addDoViParameters(Sink& sink, const std::optional<DoViParameters>& parameters)
{
    sink.addBoolean(parameters.has_value());
    if (!parameters)
        return;
    sink.addInteger(static_cast<uint64_t>(parameters->codec));
    sink.addInteger(parameters->bitstreamProfileID);
    sink.addInteger(parameters->bitstreamLevelID);
}

} // namespace MediaCodecsBench

// The empty test is the start-up process whose cost is subtracted from each shape.
TEST(MediaCodecsBench, StartUp)
{
}

TEST(MediaCodecsBench, SniffMP4)
{
    MediaCodecsBench::SniffInputs inputs;
    inputs.add(MediaCodecsBench::makeMP4Input());
    constexpr unsigned repetitions = 16;
    MediaCodecsBench::runShape("SniffMP4"_s, inputs.bytes * repetitions, 280000, 0xc4bfc7717435eda5ULL, [&](auto& sink) {
        MediaCodecsBench::runSniffPass(inputs, sink, repetitions);
    });
}

TEST(MediaCodecsBench, SniffWebM)
{
    MediaCodecsBench::SniffInputs inputs;
    inputs.add(MediaCodecsBench::makeWebMInput());
    constexpr unsigned repetitions = 256;
    MediaCodecsBench::runShape("SniffWebM"_s, inputs.bytes * repetitions, 240000, 0x437d991c66885b25ULL, [&](auto& sink) {
        MediaCodecsBench::runSniffPass(inputs, sink, repetitions);
    });
}

TEST(MediaCodecsBench, SniffMP3)
{
    MediaCodecsBench::SniffInputs inputs;
    inputs.add(MediaCodecsBench::makeMP3Input());
    constexpr unsigned repetitions = 256;
    MediaCodecsBench::runShape("SniffMP3"_s, inputs.bytes * repetitions, 360000, 0x2ec422a462d85325ULL, [&](auto& sink) {
        MediaCodecsBench::runSniffPass(inputs, sink, repetitions);
    });
}

TEST(MediaCodecsBench, SniffNoMatch)
{
    MediaCodecsBench::SniffInputs inputs;
    inputs.add(MediaCodecsBench::makeNoMatchInput(0x4e6f4d61746368ULL));
    constexpr unsigned repetitions = 256;
    MediaCodecsBench::runShape("SniffNoMatch"_s, inputs.bytes * repetitions, 660000, 0x28c31cf8df2ec325ULL, [&](auto& sink) {
        MediaCodecsBench::runSniffPass(inputs, sink, repetitions);
    });
}

TEST(MediaCodecsBench, SniffModel)
{
    auto inputs = MediaCodecsBench::makeSniffModelInputs();
    constexpr unsigned repetitions = 256;
    MediaCodecsBench::runShape("SniffModel"_s, inputs.bytes * repetitions, 100000, 0x6808bc52f0b98025ULL, [&](auto& sink) {
        MediaCodecsBench::runModelSniffPass(inputs, sink, repetitions);
    });
}

TEST(MediaCodecsBench, ParseMoovBody)
{
#if PLATFORM(COCOA) && ENABLE(MEDIA_SOURCE)
    auto moov = MediaCodecsBench::makeMoovBody();
    constexpr unsigned repetitions = 64;
    MediaCodecsBench::runShape("ParseMoovBody"_s, moov.size() * repetitions, 9000, 0xa007bb35c4f30725ULL, [&](auto& sink) {
        MediaCodecsBench::runMoovPass(moov, sink, repetitions);
    });
#endif
}

TEST(MediaCodecsBench, VPXKeyframeVP9)
{
#if PLATFORM(COCOA) && ENABLE(VP9)
    auto inputs = MediaCodecsBench::makeVP9Frames();
    MediaCodecsBench::runShape("VPXKeyframeVP9"_s, inputs.bytes, 80000, 0x0764a522e00f89e7ULL, [&](auto& sink) {
        MediaCodecsBench::runVPXKeyframePass(inputs, sink);
    });
#endif
}

TEST(MediaCodecsBench, VPXKeyframeVP8)
{
#if PLATFORM(COCOA) && ENABLE(VP9)
    auto inputs = MediaCodecsBench::makeVP8Frames();
    MediaCodecsBench::runShape("VPXKeyframeVP8"_s, inputs.bytes, 480000, 0x0764a522e00f89e7ULL, [&](auto& sink) {
        MediaCodecsBench::runVPXKeyframePass(inputs, sink);
    });
#endif
}

TEST(MediaCodecsBench, FindAVCCReorder)
{
    Vector<Vector<uint8_t>> avccs;
    uint64_t bytes = 0;
    static constexpr std::array<uint8_t, 4> profiles { 66, 77, 88, 66 };
    for (uint32_t reorderFrames = 0; reorderFrames < 4; ++reorderFrames) {
        avccs.append(MediaCodecsBench::makeAVCC(MediaCodecsBench::makeSPSWithMaxNumReorderFrames(reorderFrames, profiles[reorderFrames], 20 + 4 * reorderFrames)));
        bytes += avccs.last().size();
    }
    constexpr unsigned repetitions = 64;
    MediaCodecsBench::runShape("FindAVCCReorder"_s, bytes * repetitions, 32000, 0x3a6104ba3e0b0025ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& avcc : avccs) {
                auto reorder = findAVCCMaxNumReorderFrames(avcc.span());
                sink.addBoolean(reorder.has_value());
                sink.addInteger(reorder.value_or(0));
            }
        }
    });
}

TEST(MediaCodecsBench, ParseVPCodecString)
{
    auto strings = MediaCodecsBench::makeVPCodecStrings();
    constexpr unsigned repetitions = 16;
    MediaCodecsBench::runShape("ParseVPCodecString"_s, MediaCodecsBench::charactersIn(strings) * repetitions, 140000, 0x900e892af16aa1c5ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& string : strings) {
                MediaCodecsBench::addVPRecord(sink, parseVPCodecParameters(string));
                MediaCodecsBench::addVPRecord(sink, parseVPCodecParametersIgnoringColorFields(string));
            }
        }
    });
}

TEST(MediaCodecsBench, ParseAV1CodecString)
{
    auto strings = MediaCodecsBench::makeAV1CodecStrings();
    auto profilesAndLevels = MediaCodecsBench::makeAV1ProfileAndLevelStrings();
    constexpr unsigned repetitions = 16;
    uint64_t bytes = (MediaCodecsBench::charactersIn(strings) + 2 * MediaCodecsBench::charactersIn(profilesAndLevels)) * repetitions;
    MediaCodecsBench::runShape("ParseAV1CodecString"_s, bytes, 220000, 0xa0f9951f8e257d25ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& string : strings)
                MediaCodecsBench::addAV1Record(sink, parseAV1CodecParameters(string));
            for (auto& string : profilesAndLevels) {
                auto profile = parseAV1ProfileString(string);
                sink.addBoolean(profile.has_value());
                if (profile)
                    sink.addInteger(static_cast<uint64_t>(*profile));
                auto level = parseAV1LevelString(string);
                sink.addBoolean(level.has_value());
                if (level)
                    sink.addInteger(static_cast<uint64_t>(*level));
            }
        }
    });
}

TEST(MediaCodecsBench, ParseAVCCodecString)
{
    auto strings = MediaCodecsBench::makeAVCCodecStrings();
    constexpr unsigned repetitions = 64;
    MediaCodecsBench::runShape("ParseAVCCodecString"_s, MediaCodecsBench::charactersIn(strings) * repetitions, 300000, 0x905f1f9098979ea5ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& string : strings)
                MediaCodecsBench::addAVCParameters(sink, parseAVCCodecParameters(string));
        }
    });
}

TEST(MediaCodecsBench, ParseDoViCodecString)
{
    auto strings = MediaCodecsBench::makeDoViCodecStrings();
    constexpr unsigned repetitions = 64;
    MediaCodecsBench::runShape("ParseDoViCodecString"_s, MediaCodecsBench::charactersIn(strings) * repetitions, 225000, 0xb3f0fe102b678ba5ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& string : strings)
                MediaCodecsBench::addDoViParameters(sink, parseDoViCodecParameters(string));
        }
    });
}

// A parse and print round trip: each string is parsed, and the record it gives is printed again.
TEST(MediaCodecsBench, CreateCodecStrings)
{
    auto vpStrings = MediaCodecsBench::makeVPCodecStrings();
    auto av1Strings = MediaCodecsBench::makeAV1CodecStrings();
    auto doViStrings = MediaCodecsBench::makeDoViCodecStrings();
    constexpr unsigned repetitions = 32;
    uint64_t bytes = (MediaCodecsBench::charactersIn(vpStrings) + MediaCodecsBench::charactersIn(av1Strings) + MediaCodecsBench::charactersIn(doViStrings)) * repetitions;
    MediaCodecsBench::runShape("CreateCodecStrings"_s, bytes, 28000, 0x1ec5e05a001198c5ULL, [&](auto& sink) {
        for (unsigned i = 0; i < repetitions; ++i) {
            for (auto& string : vpStrings) {
                auto record = parseVPCodecParameters(string);
                sink.addBoolean(record.has_value());
                if (record)
                    sink.addString(createVPCodecParametersString(*record));
            }
            for (auto& string : av1Strings) {
                auto record = parseAV1CodecParameters(string);
                sink.addBoolean(record.has_value());
                if (record)
                    sink.addString(createAV1CodecParametersString(*record));
            }
            for (auto& string : doViStrings) {
                auto record = parseDoViCodecParameters(string);
                sink.addBoolean(record.has_value());
                if (record)
                    sink.addString(createDoViCodecParametersString(*record));
            }
        }
    });
}

} // namespace TestWebKitAPI
