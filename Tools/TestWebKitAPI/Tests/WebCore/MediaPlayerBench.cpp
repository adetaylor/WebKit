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

#if ENABLE(VIDEO)

#include "Helpers/Test.h"
#include "Helpers/Utilities.h"
#include "MediaPlayerBenchInputs.h"
#include "TestPageHarness.h"
#include <JavaScriptCore/InitializeThreading.h>
#include <JavaScriptCore/SourceTaintedness.h>
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/ContentType.h>
#include <WebCore/Document.h>
#include <WebCore/HTMLMediaElement.h>
#include <WebCore/MediaPlayer.h>
#include <WebCore/MediaPlayerPrivate.h>
#include <WebCore/Node.h>
#include <WebCore/PlatformTimeRanges.h>
#include <WebCore/ScriptController.h>
#include <WebCore/Settings.h>
#include <WebCore/VideoFrameMetadata.h>
#include <WebCore/StyleSheetContents.h>
#include <WebCore/VTTRegion.h>
#include <WebCore/WebVTTParser.h>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>
#include <wtf/ObjectIdentifier.h>
#include <wtf/RefCounted.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/Vector.h>
#include <wtf/text/Base64.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>
#include <wtf/text/StringToIntegerConversion.h>
#include <wtf/text/WTFString.h>

// Benchmark for MediaPlayer, one TEST per shape. Shapes 4 and 7 are in
// Tests/WebKit/WKWebView/MediaPlayerBenchRemote.mm (WebKit-process classes that this binary cannot link against).
//
// Every shape calls production entry points only, and none names an implementation:
//   1 Forwards          MediaPlayer::currentTime, rate, paused, volume, duration against a mock engine.
//   2 TimeUpdateTick    MediaPlayer::timeChanged from the mock engine into a <video> element's client (the element runs
//                       its time update and play state work), no cues.
//   3 SupportsType      MediaPlayer::supportsType over 200 content types.
//   6 WebVTTParse100K/1M WebCore::WebVTTParser fed a generated WebVTT file, a client counting what it is handed (no TestPage script).
//   8 Load              MediaPlayer::create, load (engine selection) and teardown, per iteration.
// The mock engine is registered through MediaPlayerFactorySupport::callRegisterMediaEngine and wins selection for the
// content type video/x-bench, which no real engine claims. Script and media are enabled on the test page.
//
// Default: one pass, EXPECT_EQ of the digest against the value recorded from the C++ arm. Nothing timing-dependent is
// in a digest (event counts are printed separately). WEBKIT_RUN_BENCHMARKS: a fixed pass count, then
// "<Shape>: <ms> ms <units MB/s> MB/s checksum=<digest>" where the unit count is named at each call. WEBKIT_BENCH_SETUP_ONLY:
// set up and run the one checked pass, skip the timed loop and the timing line. The capacities are printed to
// stderr as "capacity <name>=<value>".

namespace TestWebKitAPI {

namespace MediaPlayerBenchmark {

static bool benchmarksRequested() { return !!getenv("WEBKIT_RUN_BENCHMARKS"); }
static bool setupOnly() { return !!getenv("WEBKIT_BENCH_SETUP_ONLY"); }

class Digest {
public:
    void add(uint64_t value) { m_value = (m_value ^ value) * 1099511628211ULL; }
    void addDouble(double value) { add(std::bit_cast<uint64_t>(value)); }
    uint64_t value() const { return m_value; }
private:
    uint64_t m_value { 14695981039346656037ULL };
};

static uint64_t resultSink;

// Recorded from the C++ arm by the baseline job. Zero means not recorded yet: the test prints the digest and fails.
static constexpr uint64_t expectedForwards = 15633128769418076965ULL;
static constexpr uint64_t expectedTimeUpdateTick = 12758903681728555897ULL;
static constexpr uint64_t expectedSupportsType = 9910764363683648526ULL;
static constexpr uint64_t expectedWebVTTParse100K = 5446309665600690880ULL;
static constexpr uint64_t expectedWebVTTParse1M = 4259946380400397329ULL;
static constexpr uint64_t expectedLoad = 16671808754398288571ULL;

template<typename Pass>
static void runShape(const char* name, uint64_t expected, size_t unitsPerPass, unsigned passes, Pass pass)
{
    uint64_t digest = pass();
    if (!expected)
        fprintf(stderr, "%s: no recorded checksum, observed %llu\n", name, static_cast<unsigned long long>(digest));
    EXPECT_NE(expected, 0ULL);
    EXPECT_EQ(expected, digest);
    if (!benchmarksRequested() || setupOnly())
        return;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < passes; ++i)
        resultSink ^= pass();
    double ms = (MonotonicTime::now() - start).milliseconds();
    double megabytes = static_cast<double>(unitsPerPass) * passes / (1024.0 * 1024.0);
    printf("%s: %.3f ms %.2f MB/s checksum=%llu\n", name, ms, megabytes / (ms / 1000.0), static_cast<unsigned long long>(digest));
}

static void printCapacity(const char* name, uint64_t value)
{
    fprintf(stderr, "capacity %s=%llu\n", name, static_cast<unsigned long long>(value));
}

// The mock engine: a MediaPlayerPrivateInterface with settable state, modelled on the player that stands in when no engine is found.
class MockPlayer final : public WebCore::MediaPlayerPrivateInterface, public ThreadSafeRefCounted<MockPlayer, WTF::DestructionThread::Main> {
public:
    void ref() const final { ThreadSafeRefCounted::ref(); }
    void deref() const final { ThreadSafeRefCounted::deref(); }

    static Ref<MockPlayer> create(WebCore::MediaPlayer& player) { return adoptRef(*new MockPlayer(player)); }
    ~MockPlayer() { if (s_latest == this) s_latest = nullptr; }

    static MockPlayer* latest() { return s_latest; }
    static unsigned created() { return s_created; }

    constexpr WebCore::MediaPlayerType mediaPlayerType() const final { return WebCore::MediaPlayerType::Mock; }

    void load(const String& url) final { m_loadedLength = url.length(); }
#if ENABLE(MEDIA_SOURCE)
    void load(const URL&, const LoadOptions&, WebCore::MediaSourcePrivateClient&) final { }
#endif
#if ENABLE(MEDIA_STREAM)
    void load(WebCore::MediaStreamPrivate&) final { }
#endif
    void cancelLoad() final { }

    void prepareToPlay() final { }
    void play() final { m_paused = false; }
    void pause() final { m_paused = true; }

    String engineDescription() const final { return "MediaPlayerBench"_s; }
    PlatformLayer* platformLayer() final { return nullptr; }
    WebCore::FloatSize naturalSize() const final { return WebCore::FloatSize(320, 240); }
    bool hasVideo() const final { return true; }
    bool hasAudio() const final { return false; }
    void setPageIsVisible(bool) final { }

    Ref<WebCore::MediaTimePromise> seekToTarget(const WebCore::SeekTarget&) final { return WebCore::MediaTimePromise::createAndReject(WebCore::PlatformMediaError::Cancelled); }

    WTF::MediaTime currentTime() const final { return WTF::MediaTime::createWithDouble(m_time); }
    WTF::MediaTime duration() const final { return WTF::MediaTime::createWithDouble(3600); }
    void setRateDouble(double rate) final { m_rate = rate; }
    void setPreservesPitch(bool) final { }
    bool paused() const final { return m_paused; }
    void setVolumeDouble(double volume) final { m_volume = volume; }
    void setMuted(bool) final { }
    bool hasClosedCaptions() const final { return false; }
    void setClosedCaptionsVisible(bool) final { }

    // Defaults the base class defines out of line and does not export: the mock gives its own.
    Ref<HostingContextPromise> requestHostingContext() final { return HostingContextPromise::createAndReject(); }
    RefPtr<WebCore::VideoFrame> videoFrameForCurrentTime() final { return nullptr; }
    std::optional<WebCore::VideoFrameMetadata> videoFrameMetadata() final { return std::nullopt; }
#if ENABLE(WIRELESS_PLAYBACK_TARGET)
    OptionSet<WebCore::MediaPlaybackTargetType> supportedPlaybackTargetTypes() const final { return { }; }
#endif

    WebCore::MediaPlayer::NetworkState networkState() const final { return WebCore::MediaPlayer::NetworkState::Loaded; }
    WebCore::MediaPlayer::ReadyState readyState() const final { return WebCore::MediaPlayer::ReadyState::HaveEnoughData; }
    const WebCore::PlatformTimeRanges& buffered() const final { return WebCore::PlatformTimeRanges::emptyRanges(); }
    double seekableTimeRangesLastModifiedTime() const final { return 0; }
    double liveUpdateInterval() const final { return 0; }
    unsigned long long totalBytes() const final { return 0; }
    bool didLoadingProgress() const final { return false; }
    void setPresentationSize(WebCore::IntSize) final { }
    void paint(WebCore::GraphicsContext&, WebCore::FloatRect) final { }
    WebCore::ColorSpace colorSpace() final { return WebCore::ColorSpace::SRGB(); }

    // The test drives the engine's state, then the production notification into the client.
    void setTime(double time) { m_time = time; }
    void setState(double rate, double volume, bool paused) { m_rate = rate; m_volume = volume; m_paused = paused; }
    void tick(double time)
    {
        m_time = time;
        m_player.timeChanged();
    }
    size_t loadedLength() const { return m_loadedLength; }

private:
    explicit MockPlayer(WebCore::MediaPlayer& player)
        : m_player(player)
    {
        s_latest = this;
        ++s_created;
    }

    WebCore::MediaPlayer& m_player;
    double m_time { 0 };
    double m_rate { 1 };
    double m_volume { 1 };
    bool m_paused { true };
    size_t m_loadedLength { 0 };
    static inline MockPlayer* s_latest { nullptr };
    static inline unsigned s_created { 0 };
};

class MockFactory final : public WebCore::MediaPlayerFactory {
public:
    WebCore::MediaPlayerEnums::MediaEngineIdentifier identifier() const final { return WebCore::MediaPlayerEnums::MediaEngineIdentifier::MockMSE; }
    Ref<WebCore::MediaPlayerPrivateInterface> createMediaEnginePlayer(WebCore::MediaPlayer& player) const final { return MockPlayer::create(player); }
    void getSupportedTypes(HashSet<String>& types) const final { types.add("video/x-bench"_s); }
    WebCore::MediaPlayer::SupportsType supportsTypeAndCodecs(const WebCore::MediaEngineSupportParameters& parameters) const final
    {
        return parameters.type.containerType() == "video/x-bench"_s ? WebCore::MediaPlayer::SupportsType::IsSupported : WebCore::MediaPlayer::SupportsType::IsNotSupported;
    }
};

static void registerMockEngine()
{
    static bool registered;
    if (registered)
        return;
    registered = true;
    WebCore::MediaPlayerFactorySupport::callRegisterMediaEngine([](WebCore::MediaEngineRegistrar registrar) {
        registrar(makeUnique<MockFactory>());
    });
}

class Client final : public WebCore::MediaPlayerClient, public RefCounted<Client> {
public:
    void ref() const final { RefCounted::ref(); }
    void deref() const final { RefCounted::deref(); }
    static Ref<Client> create() { return adoptRef(*new Client); }
    WebCore::MediaPlayerClientIdentifier mediaPlayerClientIdentifier() const final { return m_identifier; }
private:
    Client() = default;
    WebCore::MediaPlayerClientIdentifier m_identifier { WebCore::MediaPlayerClientIdentifier::generate() };
};

static WebCore::MediaPlayer::LoadOptions benchLoadOptions()
{
    WebCore::MediaPlayer::LoadOptions options;
    options.contentType = WebCore::ContentType("video/x-bench"_s);
    return options;
}

// --- shape 3 ---

static Vector<String> makeSupportsTypeCorpus()
{
    // video/x-bench is left out so the result does not depend on whether the mock engine has been registered. video/webm
    // is left out too: whether the platform claims WebM is a property of the process (a preference or a decoder that the
    // process may or may not have registered: one run said MayBeSupported, another said not), so
    // one checksum would not hold under both.
    static constexpr const char* containers[] = { "video/mp4", "video/ogg", "audio/mpeg", "audio/mp4", "audio/ogg", "application/vnd.apple.mpegurl", "audio/wav", "video/quicktime", "text/plain", "audio/aac" };
    static constexpr const char* codecs[] = { "avc1.640028", "hvc1.1.6.L93.B0", "vp09.00.10.08", "av01.0.04M.08", "mp4a.40.2", "opus", "vorbis", "flac", "bogus.1", "ac-3" };
    Random random(0x4d504c59);
    Vector<String> corpus;
    for (unsigned i = 0; i < corpusSize; ++i) {
        StringBuilder builder;
        builder.append(String::fromLatin1(containers[random.below(std::size(containers))]));
        switch (random.below(3)) {
        case 0:
            break;
        case 1:
            builder.append("; codecs=\""_s, String::fromLatin1(codecs[random.below(std::size(codecs))]), '"');
            break;
        default:
            builder.append("; codecs=\""_s, String::fromLatin1(codecs[random.below(std::size(codecs))]), ", "_s, String::fromLatin1(codecs[random.below(std::size(codecs))]), '"');
            break;
        }
        corpus.append(builder.toString());
    }
    return corpus;
}

static uint64_t supportsTypePass(const Vector<String>& corpus)
{
    Digest digest;
    for (auto& entry : corpus) {
        WebCore::MediaEngineSupportParameters parameters;
        parameters.type = WebCore::ContentType(entry);
        digest.add(static_cast<uint64_t>(WebCore::MediaPlayer::supportsType(parameters)));
    }
    return digest.value();
}

// --- element-driven shape (2) and the parser shape (6) ---

static TestPageHarness makeMediaPage()
{
    registerMockEngine();
    return TestPageHarness::create({ .configureSettings = [](auto& settings) {
        settings.setScriptEnabled(true);
        settings.setMediaEnabled(true);
    } });
}

// Loads a <video> that the mock engine claims, and waits for the engine to be created (the element loads on a task).
static MockPlayer* loadMockVideo(TestPageHarness& page, const String& extraBody)
{
    unsigned before = MockPlayer::created();
    page.loadHTML(makeString("<!DOCTYPE html><video id=v src=\"data:video/x-bench;base64,AAAA\"></video><div id=out></div>"_s, extraBody));
    for (unsigned spin = 0; spin < 2000 && MockPlayer::created() == before; ++spin)
        Util::runFor(0.005_s);
    return MockPlayer::created() == before ? nullptr : MockPlayer::latest();
}

static constexpr unsigned ticksPerPass = 512;

// Shape 2: the ticks run the element's time update; the digest is the element's currentTime read back after the last tick.
// The timeupdate event count is throttled by wall time, so it is printed, not digested.
static uint64_t timeUpdateTickPass(TestPageHarness& page, MockPlayer& mock)
{
    Digest digest;
    for (unsigned i = 0; i < ticksPerPass; ++i)
        mock.tick(i * 0.25);
    // Scripts do not run in TestPage's document (every sandbox flag is set on it), so the element is read through C++.
    RefPtr element = page.getElementById("v"_s);
    digest.add(static_cast<uint64_t>(std::llround(downcast<WebCore::HTMLMediaElement>(*element).currentTime() * 1000)));
    return digest.value();
}

// Shape 6: a generated WebVTT file with cues of varied text lines; deterministic from the seed.
static String makeWebVTT(size_t targetBytes, uint64_t& lineMin, uint64_t& lineMax, uint64_t& lineTotal, uint64_t& lineCount)
{
    Random random(0x56545421);
    StringBuilder builder;
    builder.append("WEBVTT\n\n"_s);
    unsigned cue = 0;
    lineMin = 1 << 20;
    lineMax = lineTotal = lineCount = 0;
    while (builder.length() < targetBytes) {
        unsigned start = cue * 2;
        builder.append("cue"_s, cue, "\n"_s, start / 60 % 60 / 10, start / 60 % 60 % 10, ':', start % 60 / 10, start % 60 % 10, ".000 --> "_s, (start + 2) / 60 % 60 / 10, (start + 2) / 60 % 60 % 10, ':', (start + 2) % 60 / 10, (start + 2) % 60 % 10, ".000 line:90% align:center\n"_s);
        unsigned lines = 1 + random.below(3);
        for (unsigned line = 0; line < lines; ++line) {
            unsigned words = 2 + random.below(14);
            unsigned length = 0;
            for (unsigned word = 0; word < words; ++word) {
                if (!random.below(9)) {
                    builder.append(word ? " <i>"_s : "<i>"_s, "ital"_s, "</i>"_s);
                    length += 11;
                } else {
                    unsigned wordLength = 2 + random.below(8);
                    if (word)
                        builder.append(' ');
                    for (unsigned c = 0; c < wordLength; ++c)
                        builder.append(static_cast<char>('a' + random.below(26)));
                    length += wordLength + 1;
                }
            }
            builder.append('\n');
            lineMin = std::min<uint64_t>(lineMin, length);
            lineMax = std::max<uint64_t>(lineMax, length);
            lineTotal += length;
            ++lineCount;
        }
        builder.append('\n');
        ++cue;
    }
    return builder.toString();
}

// The parser's client counts what it is handed and digests the cue text and settings; nothing is kept.
class CountingParserClient final : public WebCore::WebVTTParserClient {
public:
    WebCore::WebVTTParser* parser { nullptr };
    uint64_t cues { 0 }, regions { 0 }, styles { 0 }, failures { 0 };
    Digest textDigest;

    static void addString(Digest& digest, const String& string)
    {
        for (unsigned i = 0; i < string.length(); ++i)
            digest.add(string[i]);
        digest.add(0x100000);
    }
    void newCuesParsed() final
    {
        for (auto& cue : parser->takeCues()) {
            ++cues;
            addString(textDigest, cue->content());
            addString(textDigest, cue->settings());
        }
    }
    void newRegionsParsed() final { regions += parser->takeRegions().size(); }
    void newStyleSheetsParsed() final { styles += parser->takeStyleSheets().size(); }
    void fileFailedToParse() final { ++failures; }
};

// Shape 6: WebCore's WebVTTParser fed the generated file in 4 KB chunks, as the loader delivers it. The digest is the
// cue, region, style and failure counts and a hash of the cue texts and settings.
static uint64_t webVTTPass(WebCore::Document& document, std::span<const uint8_t> bytes)
{
    CountingParserClient client;
    // The parser is built in a fixed buffer larger than any layout it has had, by the library's own constructor, so this
    // test program runs against a WebCore whose WebVTTParser is laid out differently from the header's (the allocation
    // size an operator new inlines would be the header's). Canary bytes after the buffer's used part catch an overrun.
    static constexpr size_t parserBufferSize = 1024;
    static_assert(sizeof(WebCore::WebVTTParser) <= parserBufferSize / 2);
    alignas(64) std::array<uint8_t, parserBufferSize> parserBuffer;
    parserBuffer.fill(0xA5);
    auto& parser = *new (parserBuffer.data()) WebCore::WebVTTParser(client, document);
    client.parser = &parser;
    static constexpr size_t chunkSize = 4096;
    for (size_t offset = 0; offset < bytes.size(); offset += chunkSize)
        parser.parseBytes(bytes.subspan(offset, std::min(chunkSize, bytes.size() - offset)));
    parser.fileFinished();
    client.newCuesParsed();
    Digest digest;
    digest.add(client.cues);
    digest.add(client.regions);
    digest.add(client.styles);
    digest.add(client.failures);
    digest.add(client.textDigest.value());
    parser.~WebVTTParser();
    for (size_t i = parserBufferSize / 2; i < parserBufferSize; ++i)
        RELEASE_ASSERT(parserBuffer[i] == 0xA5);
    return digest.value();
}

static void runWebVTTShape(const char* name, uint64_t expected, size_t bytes, unsigned passes)
{
    uint64_t lineMin, lineMax, lineTotal, lineCount;
    auto text = makeWebVTT(bytes, lineMin, lineMax, lineTotal, lineCount);
    printCapacity("webvtt_line_min", lineMin);
    printCapacity("webvtt_line_max", lineMax);
    printCapacity("webvtt_line_mean", lineTotal / std::max<uint64_t>(lineCount, 1));
    printCapacity("webvtt_bytes", text.length());
    auto utf8 = WTF::utf8Bytes(text);
    auto page = TestPageHarness::create();
    auto& document = page.document();
    if (setupOnly()) {
        webVTTPass(document, utf8.span());
        return;
    }
    runShape(name, expected, text.length(), passes, [&] { return webVTTPass(document, utf8.span()); });
}

} // namespace MediaPlayerBenchmark

using namespace MediaPlayerBenchmark;

TEST(MediaPlayerBench, StartUp)
{
}

// Shape 1: hot forwards.
TEST(MediaPlayerBench, Forwards)
{
    registerMockEngine();
    JSC::initialize();
    WTF::initializeMainThread();
    WebCore::initializeCommonAtomStrings();
    auto client = Client::create();
    auto player = WebCore::MediaPlayer::create(client.get());
    ASSERT_TRUE(player->load(URL { "data:video/x-bench;base64,AAAA"_s }, benchLoadOptions()));
    auto* mock = MockPlayer::latest();
    ASSERT_NOT_NULL(mock);
    if (setupOnly())
        return;
    static constexpr unsigned iterations = 4096;
    runShape("Forwards", expectedForwards, iterations * 4 * sizeof(double), 15000, [&] {
        Digest digest;
        for (unsigned i = 0; i < iterations; ++i) {
            mock->setTime(i * 0.0625);
            mock->setState(1 + (i & 3) * 0.25, (i % 11) / 10.0, i & 1);
            digest.addDouble(player->currentTime().toDouble());
            digest.addDouble(player->rate());
            digest.add(player->paused());
            digest.addDouble(player->volume());
        }
        return digest.value();
    });
}

// Shape 2: a timeupdate tick.
TEST(MediaPlayerBench, TimeUpdateTick)
{
    auto page = makeMediaPage();
    auto* mock = loadMockVideo(page, { });
    ASSERT_NOT_NULL(mock);
    if (setupOnly())
        return;
    runShape("TimeUpdateTick", expectedTimeUpdateTick, ticksPerPass * sizeof(double), 10000, [&] { return timeUpdateTickPass(page, *mock); });
}

// Shape 3: supportsType.
TEST(MediaPlayerBench, SupportsType)
{
    // The mock engine is registered by every shape, in whatever order they run: register it here too, so the digest does
    // not depend on whether another shape ran first in the process.
    registerMockEngine();
    JSC::initialize();
    WTF::initializeMainThread();
    WebCore::initializeCommonAtomStrings();
    {
        // A load builds the engines' lazily filled type caches, as another shape's load would before this one in the same
        // process: do it here, so the digest does not depend on the shapes' order.
        auto client = Client::create();
        auto player = WebCore::MediaPlayer::create(client.get());
        player->load(URL { "data:video/x-bench;base64,AAAA"_s }, benchLoadOptions());
    }
    auto corpus = makeSupportsTypeCorpus();
    if (setupOnly())
        return;
    size_t bytes = 0;
    for (auto& entry : corpus)
        bytes += entry.length();
    runShape("SupportsType", expectedSupportsType, bytes, 30000, [&] { return supportsTypePass(corpus); });
}

// Shape 6: WebVTT parse, 100 KB and 1 MB.
TEST(MediaPlayerBench, WebVTTParse100K)
{
    runWebVTTShape("WebVTTParse100K", expectedWebVTTParse100K, vttSmallBytes, 1500);
}

TEST(MediaPlayerBench, WebVTTParse1M)
{
    runWebVTTShape("WebVTTParse1M", expectedWebVTTParse1M, vttLargeBytes, 150);
}

// Shape 8: load, engine selection and teardown per player, cold per iteration.
TEST(MediaPlayerBench, Load)
{
    registerMockEngine();
    JSC::initialize();
    WTF::initializeMainThread();
    WebCore::initializeCommonAtomStrings();
    printCapacity("engines_claiming_bench_type", 1);
    if (setupOnly())
        return;
    static constexpr unsigned loadsPerPass = 256;
    runShape("Load", expectedLoad, loadsPerPass * 64, 16000, [&] {
        Digest digest;
        for (unsigned i = 0; i < loadsPerPass; ++i) {
            auto client = Client::create();
            auto player = WebCore::MediaPlayer::create(client.get());
            bool loaded = player->load(URL { makeString("data:video/x-bench;base64,AAAA#"_s, i) }, benchLoadOptions());
            digest.add(loaded);
            digest.add(player->hasMediaEngine());
            if (auto* mock = MockPlayer::latest())
                digest.add(mock->loadedLength());
        }
        return digest.value();
    });
}

} // namespace TestWebKitAPI

#endif // ENABLE(VIDEO)
