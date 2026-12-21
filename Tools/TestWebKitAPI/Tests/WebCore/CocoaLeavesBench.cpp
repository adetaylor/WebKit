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

#include "config.h"

#if PLATFORM(COCOA)

#include "Helpers/Test.h"
#include "Helpers/Utilities.h"
#include <WebCore/AnimationFrameRate.h>
#include <WebCore/Color.h>
#include <WebCore/DisplayRefreshMonitor.h>
#include <WebCore/DisplayRefreshMonitorClient.h>
#include <WebCore/DisplayRefreshMonitorFactory.h>
#include <WebCore/DisplayRefreshMonitorManager.h>
#include <WebCore/DisplayUpdate.h>
#include <WebCore/IntSize.h>
#include <WebCore/MeshGradient.h>
#include <WebCore/MeshGradientRendererCPU.h>
#include <WebCore/PixelBuffer.h>
#include <WebCore/PixelBufferConversion.h>
#include <WebCore/UTIRegistry.h>
#include <algorithm>
#include <array>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/OptionSet.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

#if USE(METAL)
#include <WebCore/MeshGradientRendererMetal.h>
#endif

#if ENABLE(WIRELESS_PLAYBACK_TARGET) && !PLATFORM(IOS_FAMILY)
#include <WebCore/MediaPlaybackTargetMock.h>
#include <WebCore/MediaProducer.h>
#include <WebCore/WebMediaSessionManager.h>
#include <WebCore/WebMediaSessionManagerClient.h>
#endif

// Speed of the Cocoa leaves, one test per shape. Every shape calls production entry points only, on inputs built here from
// fixed seeds, so one source measures whichever implementation the tree has:
//   - DisplayRefreshMonitorManager::displayDidRefresh, scheduleAnimation and DisplayRefreshMonitorClient's
//     setPreferredFramesPerSecond (the display refresh monitors),
//   - preferredFramesPerSecond, preferredFrameInterval, framesPerSecondNearestFullSpeed and preferredFramesPerSecondFromInterval,
//   - MeshGradientRendererCPU::render and MeshGradientRendererMetal::render (through the MeshGradientRenderer interface),
//   - isSupportedImageType,
//   - WebMediaSessionManager::clientStateDidChange.
//
// By default each test runs its pass once and EXPECT_EQs the digest of what the pass observed against the value recorded from
// the C++. With WEBKIT_RUN_BENCHMARKS set it then runs the pass (a fresh setup, untimed, then the timed body, then the untimed
// observation) for a second or more and prints "<Shape>: <ms> ms <n> MB/s checksum=<digest>", counting nominal bytes
// (operations times the bytes an operation stands for, stated at each shape). With WEBKIT_BENCH_SETUP_ONLY set as well it does
// the setup and the checksum pass and nothing else. Nothing asserts on time.
//
// A shape's Metal checksum is a property of the machine's GPU and OS; the recorded value is valid on the machine that recorded it.

namespace TestWebKitAPI {

using namespace WebCore;

namespace CocoaLeavesBenchmark {

// The checksums of one pass, recorded from the C++ implementation. Zero is a value not recorded yet: the shape prints its
// checksum and asserts nothing.
static constexpr uint64_t expectedDisplayDidRefresh100 = 0xb1a021d8137e01f3;
static constexpr uint64_t expectedDisplayPreferredRateChange = 0x31a89c0b9a91ef5a;
static constexpr uint64_t expectedPreferredFramesPerSecond = 0xbf5a350ba995d4b8;
static constexpr uint64_t expectedPreferredFrameInterval = 0x84bae2ebecbac91d;
static constexpr uint64_t expectedMeshCPU256RGBA8 = 0xae9db1c92d20e488;
static constexpr uint64_t expectedMeshCPU256RGBA16F = 0xd0a4e883b84f266c;
static constexpr uint64_t expectedMeshCPU256OKLab = 0x4de4447da5f64e7e;
static constexpr uint64_t expectedMeshCPU1024RGBA8 = 0x61ef590ee29a2615;
static constexpr uint64_t expectedMeshCPU1024RGBA16F = 0x1c8303dbde700b4d;
static constexpr uint64_t expectedMeshMetal256RGBA8 = 0x7a3de7ae957e03ab;
static constexpr uint64_t expectedMeshMetal256RGBA16F = 0x86c6805c70dc7bec;
static constexpr uint64_t expectedMeshMetal1024RGBA8 = 0xe2a9733f6ee5151e;
static constexpr uint64_t expectedMeshMetal1024RGBA16F = 0x0f23bab3a4dbcf4e;
static constexpr uint64_t expectedImageTypeHit = 0x43d0db170d991de8;
static constexpr uint64_t expectedImageTypeMiss = 0x87e2027687988462;
static constexpr uint64_t expectedImageTypeEmpty = 0xfe02a0c10cd67607;
static constexpr uint64_t expectedClientStateDidChange50 = 0xcb11778f70a7f6f0;

static constexpr unsigned displayClientCount = 100;
static constexpr unsigned displayUpdatesPerPass = 120; // two seconds at 60 updates a second.
static constexpr unsigned rateChangeRounds = 40;
static constexpr unsigned frameRateRepetitions = 2000;
static constexpr unsigned imageTypeRepetitions = 4000;
static constexpr unsigned mediaClientCount = 50;
static constexpr unsigned mediaRounds = 100;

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
    void add(double value) { add(std::bit_cast<uint64_t>(value)); }
    void add(bool value) { add(static_cast<uint64_t>(value ? 1 : 0)); }
    void add(std::span<const uint8_t> bytes)
    {
        add(static_cast<uint64_t>(bytes.size()));
        for (size_t i = 0; i + 8 <= bytes.size(); i += 8) {
            uint64_t word = 0;
            for (unsigned b = 0; b < 8; ++b)
                word |= static_cast<uint64_t>(bytes[i + b]) << (8 * b);
            add(word);
        }
    }
    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ULL };
};

static bool benchmarksRequested()
{
    return getenv("WEBKIT_RUN_BENCHMARKS");
}

static bool setupOnly()
{
    return getenv("WEBKIT_BENCH_SETUP_ONLY");
}

// A shape: setup builds the pass's state untimed, body runs on it timed, observe adds what the pass produced to the digest,
// untimed.
template<typename Setup, typename Body, typename Observe>
static void runShape(ASCIILiteral name, uint64_t expectedChecksum, size_t nominalBytes, Setup&& setup, Body&& body, Observe&& observe)
{
    uint64_t checksum = 0;
    {
        auto state = setup();
        body(state);
        Digest digest;
        observe(state, digest);
        checksum = digest.value();
    }
    if (expectedChecksum) {
        EXPECT_EQ(expectedChecksum, checksum);
        if (expectedChecksum != checksum)
            SAFE_PRINTF("%s: checksum=%016llx (expected %016llx)\n", name, static_cast<unsigned long long>(checksum), static_cast<unsigned long long>(expectedChecksum));
    } else
        SAFE_PRINTF("%s: checksum=%016llx (not recorded)\n", name, static_cast<unsigned long long>(checksum));
    if (!benchmarksRequested() || setupOnly())
        return;

    uint64_t passes = 0;
    double elapsedMicroseconds = 0;
    bool differed = false;
    do {
        auto state = setup();
        auto start = MonotonicTime::now();
        body(state);
        elapsedMicroseconds += (MonotonicTime::now() - start).microseconds();
        ++passes;
        Digest digest;
        observe(state, digest);
        if (digest.value() != checksum)
            differed = true;
    } while (elapsedMicroseconds < 1000000.0);
    EXPECT_FALSE(differed);
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=%016llx\n", name, elapsedMicroseconds / 1000.0,
        static_cast<double>(nominalBytes) * passes / elapsedMicroseconds, static_cast<unsigned long long>(checksum));
}

// ---- Display refresh monitors. ----

class BenchDisplayRefreshMonitor final : public DisplayRefreshMonitor {
public:
    static Ref<BenchDisplayRefreshMonitor> create(PlatformDisplayID displayID)
    {
        return adoptRef(*new BenchDisplayRefreshMonitor(displayID));
    }

private:
    explicit BenchDisplayRefreshMonitor(PlatformDisplayID displayID)
        : DisplayRefreshMonitor(displayID)
    {
    }

    bool startNotificationMechanism() final { return true; }
    void stopNotificationMechanism() final { }
};

class BenchDisplayRefreshMonitorFactory final : public DisplayRefreshMonitorFactory {
public:
    RefPtr<DisplayRefreshMonitor> createDisplayRefreshMonitor(PlatformDisplayID displayID) final
    {
        m_monitor = BenchDisplayRefreshMonitor::create(displayID);
        return m_monitor;
    }

    BenchDisplayRefreshMonitor* monitor() const { return m_monitor.get(); }

private:
    RefPtr<BenchDisplayRefreshMonitor> m_monitor;
};

class BenchDisplayRefreshMonitorClient final : public DisplayRefreshMonitorClient {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(BenchDisplayRefreshMonitorClient);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(BenchDisplayRefreshMonitorClient);
public:
    BenchDisplayRefreshMonitorClient(DisplayRefreshMonitorFactory& factory, bool rearms)
        : m_factory(factory)
        , m_rearms(rearms)
    {
    }

    unsigned firedCount() const { return m_firedCount; }

private:
    void displayRefreshFired() final
    {
        ++m_firedCount;
        // What an animation does: ask for the next frame.
        if (m_rearms)
            DisplayRefreshMonitorManager::sharedManager().scheduleAnimation(*this);
    }
    DisplayRefreshMonitorFactory* displayRefreshMonitorFactory() const final { return &m_factory; }

    DisplayRefreshMonitorFactory& m_factory;
    unsigned m_firedCount { 0 };
    bool m_rearms { true };
};

// The manager caches a monitor by display ID for the life of the process, so each shape has its own ID and factory.
constexpr PlatformDisplayID displayDidRefreshID = 0x1ea5e001;
constexpr PlatformDisplayID rateChangeID = 0x1ea5e002;

static BenchDisplayRefreshMonitorFactory& displayDidRefreshFactory()
{
    static NeverDestroyed<BenchDisplayRefreshMonitorFactory> factory;
    return factory.get();
}

static BenchDisplayRefreshMonitorFactory& rateChangeFactory()
{
    static NeverDestroyed<BenchDisplayRefreshMonitorFactory> factory;
    return factory.get();
}

struct DisplayState {
    BenchDisplayRefreshMonitorFactory& factory;
    PlatformDisplayID displayID;
    Vector<std::unique_ptr<BenchDisplayRefreshMonitorClient>> clients;
};

// A hundred clients on one display, preferring 60, 30, 20 and 15 updates a second in turn, all scheduled.
static DisplayState makeDisplayState(BenchDisplayRefreshMonitorFactory& factory, PlatformDisplayID displayID, bool rearms)
{
    static constexpr std::array<FramesPerSecond, 4> rates { 60, 30, 20, 15 };
    DisplayState state { factory, displayID, { } };
    for (unsigned i = 0; i < displayClientCount; ++i) {
        auto client = makeUnique<BenchDisplayRefreshMonitorClient>(factory, rearms);
        client->setPreferredFramesPerSecond(rates[i % rates.size()]);
        client->setDisplayID(displayID);
        DisplayRefreshMonitorManager::sharedManager().scheduleAnimation(*client);
        state.clients.append(WTF::move(client));
    }
    return state;
}

static void observeDisplayState(DisplayState& state, Digest& digest)
{
    for (auto& client : state.clients) {
        digest.add(static_cast<uint64_t>(client->firedCount()));
        digest.add(static_cast<uint64_t>(client->preferredFramesPerSecond()));
        digest.add(client->isScheduled());
    }
    if (RefPtr monitor = state.factory.monitor()) {
        digest.add(static_cast<uint64_t>(monitor->maxClientPreferredFramesPerSecond().value_or(0)));
        digest.add(monitor->hasClients());
    }
}

// ---- Mesh gradients. ----

static constexpr ColorInterpolationMethod srgb { ColorInterpolationMethod::SRGB { }, AlphaPremultiplication::Premultiplied };
static constexpr ColorInterpolationMethod oklab { ColorInterpolationMethod::OKLab { }, AlphaPremultiplication::Premultiplied };

// Four by four patches: five by five points, the interior ones moved off the grid, straight edges, colors from a fixed seed
// with some alpha below one and a wide-gamut color.
static Ref<MeshGradient> makeBenchMeshGradient(ColorInterpolationMethod method, IntSize size)
{
    constexpr unsigned rows = 5;
    constexpr unsigned columns = 5;
    Random random(0x6d657368u);
    float cellWidth = static_cast<float>(size.width()) / (columns - 1);
    float cellHeight = static_cast<float>(size.height()) / (rows - 1);

    Vector<FloatPoint> positions;
    Vector<Color> colors;
    for (unsigned row = 0; row < rows; ++row) {
        for (unsigned column = 0; column < columns; ++column) {
            float x = cellWidth * column;
            float y = cellHeight * row;
            if (row && column && row < rows - 1 && column < columns - 1) {
                x += (static_cast<int>(random.below(1000)) - 500) / 500.f * cellWidth / 6;
                y += (static_cast<int>(random.below(1000)) - 500) / 500.f * cellHeight / 6;
            }
            positions.append({ x, y });
            if (!random.below(8))
                colors.append(Color { DisplayP3<float> { 0, random.below(1000) / 1000.f, random.below(1000) / 1000.f, 1 } });
            else
                colors.append(Color { SRGBA<uint8_t> { static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(256)), static_cast<uint8_t>(random.below(5) ? 255 : 64 + random.below(128)) } });
        }
    }

    Vector<MeshGradient::Point> points;
    for (unsigned row = 0; row < rows; ++row) {
        for (unsigned column = 0; column < columns; ++column) {
            auto position = positions[row * columns + column];
            auto towardNeighbor = [&](unsigned neighborRow, unsigned neighborColumn) {
                return position + (positions[neighborRow * columns + neighborColumn] - position) / 3;
            };
            points.append({
                .position = position,
                .color = colors[row * columns + column],
                .controlPoints = {
                    row ? towardNeighbor(row - 1, column) : position,
                    column < columns - 1 ? towardNeighbor(row, column + 1) : position,
                    row < rows - 1 ? towardNeighbor(row + 1, column) : position,
                    column ? towardNeighbor(row, column - 1) : position,
                },
            });
        }
    }
    return MeshGradient::create(method, rows, columns, WTF::move(points), Color::transparentBlack);
}

struct MeshState {
    Ref<MeshGradient> gradient;
    IntSize size;
    PixelBufferFormat format;
    unsigned bytesPerRow;
    Vector<uint8_t> bytes;
    bool rendered { false };
};

static MeshState makeMeshState(ColorInterpolationMethod method, int dimension, const PixelBufferFormat& format)
{
    IntSize size { dimension, dimension };
    unsigned bytesPerRow = static_cast<unsigned>(dimension) * PixelBuffer::bytesPerPixel(format.pixelFormat);
    return { makeBenchMeshGradient(method, size), size, format, bytesPerRow, Vector<uint8_t>(static_cast<size_t>(bytesPerRow) * dimension), false };
}

static void observeMeshState(MeshState& state, Digest& digest)
{
    digest.add(state.rendered);
    digest.add(state.bytes.span());
}

static size_t meshBytes(int dimension, PixelFormat pixelFormat)
{
    return static_cast<size_t>(dimension) * dimension * PixelBuffer::bytesPerPixel(pixelFormat);
}

static PixelBufferFormat format8() { return { AlphaPremultiplication::Premultiplied, PixelFormat::RGBA8, ColorSpace::SRGB() }; }

static void renderCPU(MeshState& state)
{
    state.rendered = MeshGradientRendererCPU { }.render(state.gradient, { state.format, state.bytesPerRow, state.bytes.mutableSpan() }, state.size, 1);
}

#if USE(METAL)
static void renderMetal(MeshState& state)
{
    if (auto* renderer = MeshGradientRendererMetal::singleton())
        state.rendered = renderer->render(state.gradient, { state.format, state.bytesPerRow, state.bytes.mutableSpan() }, state.size, 1);
}
#endif

#if ENABLE(PIXEL_FORMAT_RGBA16F) && ENABLE(DESTINATION_COLOR_SPACE_EXTENDED_SRGB)
#define BENCH_HAS_RGBA16F 1
static PixelBufferFormat format16F() { return { AlphaPremultiplication::Premultiplied, PixelFormat::RGBA16F, ColorSpace::ExtendedSRGB() }; }
#endif

// ---- Image types. ----

static Vector<String> imageTypeHits()
{
    return Vector<String> {
        "public.png"_s, "public.jpeg"_s, "com.compuserve.gif"_s, "public.tiff"_s, "com.microsoft.bmp"_s, "public.heic"_s, "public.heif"_s,
        "com.microsoft.ico"_s, "org.webmproject.webp"_s, "public.avif"_s, "public.svg-image"_s, "com.apple.icns"_s,
    };
}

static Vector<String> imageTypeMisses()
{
    Random random(0x757469u);
    Vector<String> types {
        "public.mp3"_s, "public.plain-text"_s, "com.adobe.pdf"_s, "image/png"_s, "PUBLIC.PNG"_s, "public.png "_s, "public"_s, "public."_s,
        "public.jpeg-2000x"_s, "com.apple.quicktime-movie"_s, "public.html"_s, "dyn.ah62d4rv4ge81k4pe"_s,
    };
    while (types.size() < 200)
        types.append(makeString("dyn."_s, random.below(0x7fffffff), '.', random.below(1000)));
    return types;
}

struct ImageTypeState {
    Vector<String> types;
    uint64_t supported { 0 };
    uint64_t calls { 0 };
};

static ImageTypeState makeImageTypeState(const Vector<String>& types)
{
    ImageTypeState state;
    state.types = types;
    return state;
}

static void runImageTypes(ImageTypeState& state)
{
    uint64_t supported = 0;
    for (unsigned repetition = 0; repetition < imageTypeRepetitions; ++repetition) {
        for (auto& type : state.types)
            supported += isSupportedImageType(type);
    }
    state.supported = supported;
    state.calls = static_cast<uint64_t>(imageTypeRepetitions) * state.types.size();
}

static void observeImageTypes(ImageTypeState& state, Digest& digest)
{
    digest.add(state.supported);
    digest.add(state.calls);
    for (auto& type : state.types)
        digest.add(isSupportedImageType(type));
}

// ---- Playback target clients. ----

#if ENABLE(WIRELESS_PLAYBACK_TARGET) && !PLATFORM(IOS_FAMILY)

class BenchMediaSessionClient final : public WebMediaSessionManagerClient {
public:
    void setPlaybackTarget(PlaybackTargetClientContextIdentifier, Ref<MediaPlaybackTarget>&&) final { ++m_setPlaybackTarget; }
    void externalOutputDeviceAvailableDidChange(PlaybackTargetClientContextIdentifier, bool) final { ++m_deviceAvailable; }
    void setShouldPlayToPlaybackTarget(PlaybackTargetClientContextIdentifier, bool shouldPlay) final { ++(shouldPlay ? m_shouldPlay : m_shouldNotPlay); }
    void playbackTargetPickerWasDismissed(PlaybackTargetClientContextIdentifier) final { ++m_dismissed; }
    RetainPtr<CocoaView> platformView() const final { return nullptr; }

    void digestInto(Digest& digest) const
    {
        for (unsigned count : { m_setPlaybackTarget, m_deviceAvailable, m_shouldPlay, m_shouldNotPlay, m_dismissed })
            digest.add(static_cast<uint64_t>(count));
    }

    void addCountsTo(std::array<uint64_t, 5>& totals) const
    {
        unsigned index = 0;
        for (unsigned count : { m_setPlaybackTarget, m_deviceAvailable, m_shouldPlay, m_shouldNotPlay, m_dismissed })
            totals[index++] += count;
    }

private:
    unsigned m_setPlaybackTarget { 0 };
    unsigned m_deviceAvailable { 0 };
    unsigned m_shouldPlay { 0 };
    unsigned m_shouldNotPlay { 0 };
    unsigned m_dismissed { 0 };
};

class MediaClient {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(MediaClient);
public:
    BenchMediaSessionClient client;
    PlaybackTargetClientContextIdentifier contextID { PlaybackTargetClientContextIdentifier::generate() };
};

struct MediaSessionState {
    Vector<std::unique_ptr<MediaClient>> clients;
    Vector<MediaProducerMediaStateFlags> sequence;
    uint64_t calls { 0 };
};

// The manager is a process-wide singleton. Once, a mock device is made available and one client that wants monitoring is
// added and removed, with the run loop spun so that the manager monitors the picker and receives the mock device as its
// playback target: from then on clientStateDidChange takes its auto-play branches, which call a client synchronously.
static void ensureMockPlaybackTarget()
{
    static bool done = false;
    if (done)
        return;
    done = true;

    auto& manager = WebMediaSessionManager::singleton();
    manager.setMockMediaPlaybackTargetPickerEnabled(true);
    manager.setMockMediaPlaybackTargetPickerState("CocoaLeavesBench"_s, MediaPlaybackTargetMockState::OutputDeviceAvailable);
    MediaClient seed;
    manager.addPlaybackTargetPickerClient(seed.client, seed.contextID);
    manager.clientStateDidChange(seed.client, seed.contextID, { MediaProducerMediaState::HasAudioOrVideo, MediaProducerMediaState::RequiresPlaybackTargetMonitoring, MediaProducerMediaState::HasPlaybackTargetAvailabilityListener });
    Util::runFor(0.5_s);
    manager.removePlaybackTargetPickerClient(seed.client, seed.contextID);
}

// A state of a client: playing audio or video, to the external device or not, a candidate for auto-play, played to the end,
// with or without the monitoring flags. Rounds walk the clients in order, each taking the next state of its own sequence.
static MediaProducerMediaStateFlags mediaState(Random& random)
{
    MediaProducerMediaStateFlags flags;
    constexpr std::array<MediaProducerMediaState, 8> candidates {
        MediaProducerMediaState::IsPlayingAudio, MediaProducerMediaState::IsPlayingVideo, MediaProducerMediaState::IsPlayingToExternalDevice,
        MediaProducerMediaState::RequiresPlaybackTargetMonitoring, MediaProducerMediaState::ExternalDeviceAutoPlayCandidate, MediaProducerMediaState::DidPlayToEnd,
        MediaProducerMediaState::HasPlaybackTargetAvailabilityListener, MediaProducerMediaState::HasAudioOrVideo,
    };
    unsigned bits = random.below(1 << candidates.size());
    // Playing video to the external device is rare, since one client doing so makes clientStateDidChange return before the
    // auto-play branch that calls the clients.
    if (random.below(64))
        bits &= ~(1u << 2);
    for (unsigned i = 0; i < candidates.size(); ++i) {
        if (bits & (1 << i))
            flags.add(candidates[i]);
    }
    return flags;
}

static MediaSessionState makeMediaSessionState()
{
    ensureMockPlaybackTarget();
    MediaSessionState state;
    auto& manager = WebMediaSessionManager::singleton();
    for (unsigned i = 0; i < mediaClientCount; ++i) {
        auto client = makeUnique<MediaClient>();
        manager.addPlaybackTargetPickerClient(client->client, client->contextID);
        state.clients.append(WTF::move(client));
    }
    Random random(0x6d656469u);
    for (unsigned i = 0; i < mediaRounds * mediaClientCount; ++i)
        state.sequence.append(mediaState(random));
    return state;
}

static void runClientStateDidChange(MediaSessionState& state)
{
    auto& manager = WebMediaSessionManager::singleton();
    size_t next = 0;
    for (unsigned round = 0; round < mediaRounds; ++round) {
        for (auto& client : state.clients)
            manager.clientStateDidChange(client->client, client->contextID, state.sequence[next++]);
    }
    state.calls = next;
}

static void observeMediaSessionState(MediaSessionState& state, Digest& digest)
{
    digest.add(state.calls);
    for (auto& client : state.clients)
        client->client.digestInto(digest);
    // Printed once: how many calls the clients received, so that a run shows the manager reached its auto-play branches.
    static bool printedCounts = false;
    if (!printedCounts) {
        printedCounts = true;
        std::array<uint64_t, 5> totals { };
        for (auto& client : state.clients)
            client->client.addCountsTo(totals);
        SAFE_PRINTF("ClientStateDidChange50: client calls setPlaybackTarget=%llu deviceAvailable=%llu shouldPlay=%llu shouldNotPlay=%llu dismissed=%llu\n",
            static_cast<unsigned long long>(totals[0]), static_cast<unsigned long long>(totals[1]), static_cast<unsigned long long>(totals[2]),
            static_cast<unsigned long long>(totals[3]), static_cast<unsigned long long>(totals[4]));
    }
    auto& manager = WebMediaSessionManager::singleton();
    for (auto& client : state.clients)
        manager.removePlaybackTargetPickerClient(client->client, client->contextID);
    state.clients.clear();
}

#endif // ENABLE(WIRELESS_PLAYBACK_TARGET) && !PLATFORM(IOS_FAMILY)

} // namespace CocoaLeavesBenchmark

// Measures the cost of starting the test process: not a shape.
TEST(CocoaLeavesBench, StartUp) { }

// DisplayRefreshMonitorManager::displayDidRefresh to a monitor with 100 clients (60, 30, 20 and 15 fps), 120 updates, each
// client asking for its next frame as it fires: the monitor's lock and previous-frame bookkeeping, the copy of the client set,
// the client's relevance test, and the manager's scheduleAnimation per fired client. A client delivery stands for 1 byte.
TEST(CocoaLeavesBench, DisplayDidRefresh100)
{
    using namespace CocoaLeavesBenchmark;
    runShape("DisplayDidRefresh100"_s, expectedDisplayDidRefresh100, static_cast<size_t>(displayClientCount) * displayUpdatesPerPass,
        [&] { return makeDisplayState(displayDidRefreshFactory(), displayDidRefreshID, true); },
        [&](DisplayState& state) {
            for (unsigned update = 0; update < displayUpdatesPerPass; ++update)
                DisplayRefreshMonitorManager::sharedManager().displayDidRefresh(state.displayID, DisplayUpdate { update % 60, 60 });
        },
        observeDisplayState);
}

// setPreferredFramesPerSecond on 100 clients of one monitor, 40 rounds, each client moving between 60 and 30 fps (the monitor
// recomputes the maximum over its clients on every change) with a change back of the first client at the end of each round.
// A change stands for 1 byte.
TEST(CocoaLeavesBench, DisplayPreferredRateChange)
{
    using namespace CocoaLeavesBenchmark;
    runShape("DisplayPreferredRateChange"_s, expectedDisplayPreferredRateChange, static_cast<size_t>(displayClientCount) * rateChangeRounds,
        [&] { return makeDisplayState(rateChangeFactory(), rateChangeID, false); },
        [&](DisplayState& state) {
            for (unsigned round = 0; round < rateChangeRounds; ++round) {
                for (unsigned i = 0; i < state.clients.size(); ++i)
                    state.clients[i]->setPreferredFramesPerSecond((i + round) % 2 ? 30 : 60);
                state.clients[0]->setPreferredFramesPerSecond(round % 3 ? 15 : 60);
            }
        },
        observeDisplayState);
}

struct FrameRateState {
    uint64_t accumulated { 0 };
};

static void observeFrameRateState(FrameRateState& state, CocoaLeavesBenchmark::Digest& digest)
{
    digest.add(state.accumulated);
}

// preferredFramesPerSecond, framesPerSecondNearestFullSpeed and preferredFramesPerSecondFromInterval over every combination of
// throttling reasons (64), eleven nominal rates (and none), and both frame-rate settings, 2,000 repetitions. A call stands for 1 byte.
TEST(CocoaLeavesBench, PreferredFramesPerSecond)
{
    using namespace CocoaLeavesBenchmark;
    static constexpr std::array<unsigned, 11> nominalRates { 24, 30, 48, 50, 60, 72, 90, 100, 120, 144, 240 };
    size_t callsPerRepetition = 64 * (nominalRates.size() + 1) * 2;
    runShape("PreferredFramesPerSecond"_s, expectedPreferredFramesPerSecond, callsPerRepetition * frameRateRepetitions * 2,
        [&] { return FrameRateState { }; },
        [&](FrameRateState& state) {
            uint64_t accumulated = 0;
            for (unsigned repetition = 0; repetition < frameRateRepetitions; ++repetition) {
                for (unsigned mask = 0; mask < 64; ++mask) {
                    auto reasons = OptionSet<ThrottlingReason>::fromRaw(mask);
                    for (unsigned rate = 0; rate <= nominalRates.size(); ++rate) {
                        std::optional<FramesPerSecond> nominal;
                        if (rate)
                            nominal = nominalRates[rate - 1];
                        for (bool near60 : { false, true }) {
                            accumulated = accumulated * 31 + preferredFramesPerSecond(reasons, nominal, near60).value_or(0xFFFFFFFFu);
                            accumulated = accumulated * 31 + framesPerSecondNearestFullSpeed(nominal.value_or(60));
                        }
                    }
                }
            }
            state.accumulated = accumulated;
        },
        observeFrameRateState);
}

// preferredFrameInterval over the same domain, and preferredFramesPerSecondFromInterval over the intervals it returns.
TEST(CocoaLeavesBench, PreferredFrameInterval)
{
    using namespace CocoaLeavesBenchmark;
    static constexpr std::array<unsigned, 11> nominalRates { 24, 30, 48, 50, 60, 72, 90, 100, 120, 144, 240 };
    size_t callsPerRepetition = 64 * (nominalRates.size() + 1) * 2;
    runShape("PreferredFrameInterval"_s, expectedPreferredFrameInterval, callsPerRepetition * frameRateRepetitions * 2,
        [&] { return FrameRateState { }; },
        [&](FrameRateState& state) {
            uint64_t accumulated = 0;
            for (unsigned repetition = 0; repetition < frameRateRepetitions; ++repetition) {
                for (unsigned mask = 0; mask < 64; ++mask) {
                    auto reasons = OptionSet<ThrottlingReason>::fromRaw(mask);
                    for (unsigned rate = 0; rate <= nominalRates.size(); ++rate) {
                        std::optional<FramesPerSecond> nominal;
                        if (rate)
                            nominal = nominalRates[rate - 1];
                        for (bool near60 : { false, true }) {
                            Seconds interval = preferredFrameInterval(reasons, nominal, near60);
                            accumulated = accumulated * 31 + std::bit_cast<uint64_t>(interval.value());
                            accumulated = accumulated * 31 + preferredFramesPerSecondFromInterval(interval);
                        }
                    }
                }
            }
            state.accumulated = accumulated;
        },
        observeFrameRateState);
}

// MeshGradientRendererCPU::render of a 4x4-patch mesh (sRGB interpolation, premultiplied, some alpha and a wide-gamut color)
// into RGBA8 sRGB, and into RGBA16F extended sRGB. A pixel stands for its bytes.
TEST(CocoaLeavesBench, MeshCPU256RGBA8)
{
    using namespace CocoaLeavesBenchmark;
    runShape("MeshCPU256RGBA8"_s, expectedMeshCPU256RGBA8, meshBytes(256, PixelFormat::RGBA8),
        [&] { return makeMeshState(srgb, 256, format8()); }, renderCPU, observeMeshState);
}

// The same mesh interpolated in OKLab: the per-pixel conversion into and out of the interpolation color space.
TEST(CocoaLeavesBench, MeshCPU256OKLab)
{
    using namespace CocoaLeavesBenchmark;
    runShape("MeshCPU256OKLab"_s, expectedMeshCPU256OKLab, meshBytes(256, PixelFormat::RGBA8),
        [&] { return makeMeshState(oklab, 256, format8()); }, renderCPU, observeMeshState);
}

TEST(CocoaLeavesBench, MeshCPU1024RGBA8)
{
    using namespace CocoaLeavesBenchmark;
    runShape("MeshCPU1024RGBA8"_s, expectedMeshCPU1024RGBA8, meshBytes(1024, PixelFormat::RGBA8),
        [&] { return makeMeshState(srgb, 1024, format8()); }, renderCPU, observeMeshState);
}

#if BENCH_HAS_RGBA16F

TEST(CocoaLeavesBench, MeshCPU256RGBA16F)
{
    using namespace CocoaLeavesBenchmark;
    runShape("MeshCPU256RGBA16F"_s, expectedMeshCPU256RGBA16F, meshBytes(256, PixelFormat::RGBA16F),
        [&] { return makeMeshState(srgb, 256, format16F()); }, renderCPU, observeMeshState);
}

TEST(CocoaLeavesBench, MeshCPU1024RGBA16F)
{
    using namespace CocoaLeavesBenchmark;
    runShape("MeshCPU1024RGBA16F"_s, expectedMeshCPU1024RGBA16F, meshBytes(1024, PixelFormat::RGBA16F),
        [&] { return makeMeshState(srgb, 1024, format16F()); }, renderCPU, observeMeshState);
}

#endif // BENCH_HAS_RGBA16F

#if USE(METAL)

// MeshGradientRendererMetal::render of the same meshes: GPU render and readback into the destination. Skipped where Metal is
// not available (a virtual machine without a GPU).
TEST(CocoaLeavesBench, MeshMetal256RGBA8)
{
    using namespace CocoaLeavesBenchmark;
    if (!MeshGradientRendererMetal::singleton())
        GTEST_SKIP() << "Metal is not available.";
    runShape("MeshMetal256RGBA8"_s, expectedMeshMetal256RGBA8, meshBytes(256, PixelFormat::RGBA8),
        [&] { return makeMeshState(srgb, 256, format8()); }, renderMetal, observeMeshState);
}

TEST(CocoaLeavesBench, MeshMetal1024RGBA8)
{
    using namespace CocoaLeavesBenchmark;
    if (!MeshGradientRendererMetal::singleton())
        GTEST_SKIP() << "Metal is not available.";
    runShape("MeshMetal1024RGBA8"_s, expectedMeshMetal1024RGBA8, meshBytes(1024, PixelFormat::RGBA8),
        [&] { return makeMeshState(srgb, 1024, format8()); }, renderMetal, observeMeshState);
}

#if BENCH_HAS_RGBA16F

TEST(CocoaLeavesBench, MeshMetal256RGBA16F)
{
    using namespace CocoaLeavesBenchmark;
    if (!MeshGradientRendererMetal::singleton())
        GTEST_SKIP() << "Metal is not available.";
    runShape("MeshMetal256RGBA16F"_s, expectedMeshMetal256RGBA16F, meshBytes(256, PixelFormat::RGBA16F),
        [&] { return makeMeshState(srgb, 256, format16F()); }, renderMetal, observeMeshState);
}

TEST(CocoaLeavesBench, MeshMetal1024RGBA16F)
{
    using namespace CocoaLeavesBenchmark;
    if (!MeshGradientRendererMetal::singleton())
        GTEST_SKIP() << "Metal is not available.";
    runShape("MeshMetal1024RGBA16F"_s, expectedMeshMetal1024RGBA16F, meshBytes(1024, PixelFormat::RGBA16F),
        [&] { return makeMeshState(srgb, 1024, format16F()); }, renderMetal, observeMeshState);
}

#endif // BENCH_HAS_RGBA16F

#endif // USE(METAL)

// isSupportedImageType on types the registry supports (the UTIs of the decoders), on types it does not (other UTIs, MIME types,
// case and spacing variants, 200 unknown dynamic identifiers), and on the empty string. A call stands for 1 byte.
TEST(CocoaLeavesBench, IsSupportedImageTypeHit)
{
    using namespace CocoaLeavesBenchmark;
    auto types = imageTypeHits();
    runShape("IsSupportedImageTypeHit"_s, expectedImageTypeHit, types.size() * imageTypeRepetitions,
        [&] {
            return makeImageTypeState(types);
        },
        runImageTypes, observeImageTypes);
}

TEST(CocoaLeavesBench, IsSupportedImageTypeMiss)
{
    using namespace CocoaLeavesBenchmark;
    auto types = imageTypeMisses();
    runShape("IsSupportedImageTypeMiss"_s, expectedImageTypeMiss, types.size() * imageTypeRepetitions,
        [&] {
            return makeImageTypeState(types);
        },
        runImageTypes, observeImageTypes);
}

TEST(CocoaLeavesBench, IsSupportedImageTypeEmpty)
{
    using namespace CocoaLeavesBenchmark;
    Vector<String> types { String { }, emptyString() };
    runShape("IsSupportedImageTypeEmpty"_s, expectedImageTypeEmpty, types.size() * imageTypeRepetitions * 8,
        [&] {
            ImageTypeState state { types, 0, 0 };
            for (unsigned i = 0; i < 7; ++i)
                state.types.appendVector(types);
            return state;
        }, runImageTypes, observeImageTypes);
}

#if ENABLE(WIRELESS_PLAYBACK_TARGET) && !PLATFORM(IOS_FAMILY)

// WebMediaSessionManager::clientStateDidChange with 50 clients, 100 rounds of each client taking a state from a fixed
// sequence (playing, to the external device, auto-play candidate, played to the end, monitoring flags): the client lookup, the
// flag comparisons, the delayed-task scheduling, the watchdog flag and the auto-play branches. A change stands for 1 byte.
TEST(CocoaLeavesBench, ClientStateDidChange50)
{
    using namespace CocoaLeavesBenchmark;
    runShape("ClientStateDidChange50"_s, expectedClientStateDidChange50, static_cast<size_t>(mediaClientCount) * mediaRounds,
        [&] {
            return makeMediaSessionState();
        },
        runClientStateDidChange, observeMediaSessionState);
}

#endif

} // namespace TestWebKitAPI

#endif // PLATFORM(COCOA)
