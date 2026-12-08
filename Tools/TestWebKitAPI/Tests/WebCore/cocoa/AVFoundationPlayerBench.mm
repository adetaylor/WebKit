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

#if USE(AVFOUNDATION)

#include "Helpers/PlatformUtilities.h"
#include "MediaPlayerPrivateAVFoundationObjCReplay.h"
#include <AVFoundation/AVFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/InbandGenericCue.h>
#if ENABLE(LEGACY_ENCRYPTED_MEDIA)
#include <JavaScriptCore/ArrayBuffer.h>
#include <JavaScriptCore/Uint8Array.h>
#include <JavaScriptCore/WeakInlines.h>
#include <WebCore/LegacyCDM.h>
#include <WebCore/LegacyCDMSession.h>
#endif
#include <WebCore/InbandTextTrackPrivate.h>
#include <WebCore/InbandTextTrackPrivateClient.h>
#include <WebCore/MediaPlayerPrivateAVFoundationObjC.h>
#include <WebCore/NetworkLoadMetrics.h>
#include <WebCore/PlatformMediaResourceLoader.h>
#include <WebCore/ResourceError.h>
#include <WebCore/ResourceRequest.h>
#include <WebCore/ResourceResponse.h>
#include <WebCore/SharedBuffer.h>
#include <WebCore/VideoFrame.h>
#include <WebCore/WebCoreNSURLSession.h>
#include <array>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <objc/runtime.h>
#include <wtf/Logger.h>
#include <wtf/MonotonicTime.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/TZoneMallocInlines.h>

// The cost of MediaPlayerPrivateAVFoundationObjC's paths, one TEST per shape. By default a shape runs one pass and
// compares its checksum with the recorded value; with WEBKIT_RUN_BENCHMARKS=1 it runs a fixed number of passes (the
// same in every build, so process cycles compare) and prints "<Shape>: <ms> ms <n> MB/s checksum=<digest>".
// A shape whose recorded value is still zero prints the checksum and asserts only that it is not zero. A checksum
// holds the final state and the counts of a pass, never the time it took or whether playback had advanced.
//
// ProcessCueManyAttributes and TracksChangedManyTracks load captions-and-subtitles-many-tracks.mov (Resources/cocoa, a
// copy of LayoutTests/media/content/CC+Subtitles.mov: one video, three audio, eight text tracks).

#if !PLATFORM(IOS_FAMILY)

@interface AVFoundationPlayerBenchRangeDelegate : NSObject<NSURLSessionDataDelegate> {
    RetainPtr<NSMutableData> _data;
    BOOL _complete;
    BOOL _receivedResponse;
}
@property (nonatomic, readonly) NSMutableData *data;
@property (nonatomic, readonly) BOOL complete;
@property (nonatomic, readonly) BOOL receivedResponse;
@end

@implementation AVFoundationPlayerBenchRangeDelegate
- (instancetype)init
{
    if (!(self = [super init]))
        return nil;
    _data = adoptNS([[NSMutableData alloc] init]);
    return self;
}

- (NSMutableData *)data { return _data.get(); }
- (BOOL)complete { return _complete; }
- (BOOL)receivedResponse { return _receivedResponse; }

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition disposition))completionHandler
{
    _receivedResponse = YES;
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data
{
    [_data appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(nullable NSError *)error
{
    _complete = YES;
}
@end

#endif

#if ENABLE(LEGACY_ENCRYPTED_MEDIA)

// A duck-typed AVAssetResourceLoadingRequest for an skd:// key request: only the selectors the player and the legacy
// session send. The session's call is digested into keyBenchDigest, so the checksum holds the certificate and key ID
// bytes the parser extracted.
static uint64_t keyBenchDigest = 0xcbf29ce484222325ull;
static uint64_t keyBenchCalls;

static void keyBenchMix(NSData *data)
{
    const uint8_t* bytes = static_cast<const uint8_t*>(data.bytes);
    keyBenchDigest ^= data.length;
    keyBenchDigest *= 0x100000001b3ull;
    for (NSUInteger i = 0; i < data.length; ++i) {
        keyBenchDigest ^= bytes[i];
        keyBenchDigest *= 0x100000001b3ull;
    }
}

@interface AVFoundationPlayerBenchKeyURL : NSObject
@property (nonatomic, copy) NSString *text;
@end
@implementation AVFoundationPlayerBenchKeyURL
- (NSString *)scheme { return @"skd"; }
- (NSString *)absoluteString { return self.text; }
@end

@interface AVFoundationPlayerBenchKeyURLRequest : NSObject
@property (nonatomic, retain) AVFoundationPlayerBenchKeyURL *URL;
@end
@implementation AVFoundationPlayerBenchKeyURLRequest
@end

@interface AVFoundationPlayerBenchKeyDataRequest : NSObject
- (void)respondWithData:(NSData *)data;
@end
@implementation AVFoundationPlayerBenchKeyDataRequest
- (void)respondWithData:(NSData *)data { }
@end

@interface AVFoundationPlayerBenchKeyLoadingRequest : NSObject
@property (nonatomic, retain) AVFoundationPlayerBenchKeyURLRequest *request;
- (AVFoundationPlayerBenchKeyDataRequest *)dataRequest;
- (void)finishLoading;
- (void)finishLoadingWithError:(NSError *)error;
- (NSData *)streamingContentKeyRequestDataForApp:(NSData *)appIdentifier contentIdentifier:(NSData *)contentIdentifier options:(NSDictionary *)options error:(NSError **)outError;
@end
@implementation AVFoundationPlayerBenchKeyLoadingRequest
- (AVFoundationPlayerBenchKeyDataRequest *)dataRequest { return adoptNS([[AVFoundationPlayerBenchKeyDataRequest alloc] init]).autorelease(); }
- (void)finishLoading { }
- (void)finishLoadingWithError:(NSError *)error { }
- (NSData *)streamingContentKeyRequestDataForApp:(NSData *)app contentIdentifier:(NSData *)cid options:(NSDictionary *)options error:(NSError **)outError
{
    ++keyBenchCalls;
    keyBenchMix(app);
    keyBenchMix(cid);
    return [NSData dataWithBytes:"SPC" length:3];
}
@end

#endif

namespace TestWebKitAPI {

// The recorded checksums, recorded from the Objective-C++ implementation.
static constexpr uint64_t expectedCreateLoadDestroy = 0x55c236d018855b70ull;
static constexpr uint64_t expectedControlsCallCost = 0xb6291595b276f220ull;
static constexpr uint64_t expectedVideoOutputCost = 0x91623ab06482ae9full;
static constexpr uint64_t expectedReadinessCallCost = 0xaed7b84ba329c1f4ull;
static constexpr uint64_t expectedPerCallCost = 0xa3c6b409cc666a49ull;
static constexpr uint64_t expectedRangeRequestChunked = 0x12240091f42a7ac6ull;
static constexpr uint64_t expectedVideoFrameEntriesPurge = 0x1f14de49a38170ddull;
static constexpr uint64_t expectedProcessCueManyAttributes = 0xda1e5a1173ad16feull;
static constexpr uint64_t expectedProcessCueVTTSamples = 0x0a1667a5f178947bull;
static constexpr uint64_t expectedMetadataDidArrive = 0xf21e385da4f19240ull;
static constexpr uint64_t expectedTracksChangedManyTracks = 0x5f2a20ab4d63d528ull;
static constexpr uint64_t expectedMIMETypeCache = 0x5e85c63629e47b0bull;
static constexpr uint64_t expectedNotifyMediaPlayer = 0x4b85240a579602c0ull;
static constexpr uint64_t expectedKeyRequestInitData = 0xa41754023074e8a9ull;

namespace {

class Digest {
public:
    uint64_t value() const { return m_value; }

    void add(uint64_t word)
    {
        for (unsigned i = 0; i < 8; ++i)
            addByte((word >> (8 * i)) & 0xff);
    }

    void add(std::span<const uint8_t> bytes)
    {
        add(bytes.size());
        for (auto byte : bytes)
            addByte(byte);
    }

    void add(const WTF::String& string)
    {
        add(string.length());
        for (unsigned i = 0; i < string.length(); ++i)
            addByte(string[i] & 0xff);
    }

private:
    void addByte(uint8_t byte)
    {
        m_value ^= byte;
        m_value *= 0x100000001b3ull;
    }

    uint64_t m_value { 0xcbf29ce484222325ull };
};

// The client a text track's cues go to. Without one, InbandTextTrackPrivateAVF::processCue returns at once, so the
// ProcessCueManyAttributes and ProcessCueVTTSamples shapes need it. It digests every cue it is handed, and counts the WebVTT ones.
class CueDigestClient final : public WebCore::InbandTextTrackPrivateClient {
public:
    void ref() const final { }
    void deref() const final { }

    void reset()
    {
        m_digest = Digest { };
        m_added = 0;
        m_updated = 0;
        m_removed = 0;
        m_vttCues = 0;
    }

    uint64_t digestValue() const { return m_digest.value(); }
    uint64_t vttCues() const { return m_vttCues; }
    uint64_t added() const { return m_added; }
    uint64_t updated() const { return m_updated; }
    uint64_t removed() const { return m_removed; }

    void idChanged(WebCore::TrackID) final { }
    void labelChanged(const String&) final { }
    void languageChanged(const String&) final { }
    void willRemove() final { }

    void addDataCue(const MediaTime&, const MediaTime&, std::span<const uint8_t>) final { }
#if ENABLE(DATACUE_VALUE)
    void addDataCue(const MediaTime&, const MediaTime&, Ref<WebCore::SerializedPlatformDataCue>&&, const String&) final { }
    void updateDataCue(const MediaTime&, const MediaTime&, WebCore::SerializedPlatformDataCue&) final { }
    void removeDataCue(const MediaTime&, const MediaTime&, WebCore::SerializedPlatformDataCue&) final { }
#endif

    void addGenericCue(WebCore::InbandGenericCue& cue) final
    {
        ++m_added;
        addCue(1, cue);
    }

    void updateGenericCue(WebCore::InbandGenericCue& cue) final
    {
        ++m_updated;
        addCue(2, cue);
        m_digest.add(std::bit_cast<uint64_t>(cue.endTime().toDouble()));
    }

    void removeGenericCue(WebCore::InbandGenericCue& cue) final
    {
        ++m_removed;
        addCue(3, cue);
    }

    void parseWebVTTCueData(std::span<const uint8_t>) final { }
    void parseWebVTTFileHeader(String&&) final { }

    void parseWebVTTCueData(WebCore::ISOWebVTTCue&& cue) final
    {
        ++m_vttCues;
        m_digest.add(cue.id());
        m_digest.add(cue.cueText());
        m_digest.add(cue.settings());
        m_digest.add(std::bit_cast<uint64_t>(cue.presentationTime().toDouble()));
        m_digest.add(std::bit_cast<uint64_t>(cue.duration().toDouble()));
    }

private:
    void addCue(uint64_t kind, WebCore::InbandGenericCue& cue)
    {
        m_digest.add(kind);
        m_digest.add(cue.content());
        m_digest.add(std::bit_cast<uint64_t>(cue.line()));
        m_digest.add(std::bit_cast<uint64_t>(cue.position()));
        m_digest.add(std::bit_cast<uint64_t>(cue.size()));
        m_digest.add(std::bit_cast<uint64_t>(cue.baseFontSize()));
        m_digest.add(std::bit_cast<uint64_t>(cue.relativeFontSize()));
        m_digest.add(static_cast<uint64_t>(cue.align()));
        m_digest.add(static_cast<uint64_t>(cue.positionAlign()));
        m_digest.add(cue.fontName());
        m_digest.add(static_cast<uint64_t>(cue.foregroundColor().isValid()));
        m_digest.add(static_cast<uint64_t>(cue.backgroundColor().isValid()));
        m_digest.add(static_cast<uint64_t>(cue.highlightColor().isValid()));
    }

    Digest m_digest;
    uint64_t m_added { 0 };
    uint64_t m_updated { 0 };
    uint64_t m_removed { 0 };
    uint64_t m_vttCues { 0 };
};

// The frames the pull delegate takes from an output (QueuedVideoOutput's delegate calls earliestAvailablePixelBufferItemTime
// and copyPixelBufferForItemTime:itemTimeForDisplay: until no frame is left). The output it is handed is a subclass of
// AVPlayerItemVideoOutput made at run time (TestWebKitAPI does not link AVFoundation), which has frames to give: as many as
// vfepFramesLeft says, at times that grow by one tick each.
static unsigned vfepFramesLeft;
static int64_t vfepNextTick;
static uint64_t vfepFramesTaken;
static CVPixelBufferRef vfepPixelBuffer;

static CMTime vfepEarliestTime(id, SEL)
{
    return vfepFramesLeft ? CMTimeMake(vfepNextTick, 600) : kCMTimeInvalid;
}

static CVPixelBufferRef vfepCopyPixelBuffer(id, SEL, CMTime, CMTime*)
{
    if (!vfepFramesLeft)
        return nullptr;
    --vfepFramesLeft;
    ++vfepNextTick;
    ++vfepFramesTaken;
    return static_cast<CVPixelBufferRef>(const_cast<void*>(CFRetain(vfepPixelBuffer)));
}

struct ShapeResult {
    uint64_t checksum { 0 };
    uint64_t bytes { 0 };
};

template<typename Pass>
void runShape(ASCIILiteral name, uint64_t expected, unsigned passes, Pass&& pass)
{
    ShapeResult first;
    @autoreleasepool {
        first = pass();
    }
    if (expected)
        EXPECT_EQ(first.checksum, expected) << name.characters();
    else {
        SAFE_PRINTF("%s: checksum=0x%016llx (record as the expected value)\n", name, static_cast<unsigned long long>(first.checksum));
        EXPECT_NE(first.checksum, 0u);
    }

    if (!getenv("WEBKIT_RUN_BENCHMARKS"))
        return;

    uint64_t bytes = first.bytes;
    auto start = WTF::MonotonicTime::now();
    for (unsigned i = 1; i < passes; ++i) {
        @autoreleasepool {
            bytes += pass().bytes;
        }
    }
    double milliseconds = (WTF::MonotonicTime::now() - start).milliseconds();
    double megabytesPerSecond = milliseconds ? (bytes / 1048576.0) / (milliseconds / 1000.0) : 0;
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=0x%016llx\n", name, milliseconds, megabytesPerSecond, static_cast<unsigned long long>(first.checksum));
}

// Sleeps in the run loop until a source fires (the session's hand-off to the main queue), then checks `done` again;
// false at the 30 s deadline. It never polls, so the work it runs does not depend on the other thread's timing.
template<typename Done>
bool drainUntil(Done&& done)
{
    RetainPtr deadline = adoptNS([[NSDate alloc] initWithTimeIntervalSinceNow:30]);
    while (!done()) {
        if ([deadline timeIntervalSinceNow] <= 0)
            return false;
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline.get()];
    }
    return true;
}

} // namespace

class AVFoundationPlayerBenchClient : public MediaPlayerPrivateAVFoundationObjCReplayClient {
public:
    // One member per shape; each TEST makes a client and its player and runs one.
    void createLoadDestroy();
    void controlsCallCost();
    void videoOutputCost();
    void readinessCallCost();
    void perCallCost();
    void rangeRequestChunked();
    void videoFrameEntriesPurge();
    void processCueManyAttributes();
    void processCueVTTSamples();
    void metadataDidArrive();
    void tracksChangedManyTracks();
    void mimeTypeCache();
    void notifyMediaPlayer();
#if ENABLE(LEGACY_ENCRYPTED_MEDIA)
    void keyRequestInitData();
#endif

    // Tasks the engine queues on the event loop are held and run by drainTasks(), so a shape's timed pass does not wait for
    // the run loop.
    void mediaPlayerQueueTaskOnEventLoop(Function<void()>&& task) override
    {
        if (m_holdsTasks)
            m_tasks.append(WTF::move(task));
        else
            callOnMainThread(WTF::move(task));
    }
    void drainTasks()
    {
        while (!m_tasks.isEmpty()) {
            auto tasks = std::exchange(m_tasks, { });
            for (auto& task : tasks)
                task();
        }
    }
    Vector<Function<void()>> m_tasks;
    bool m_holdsTasks { false };

    // The tracks the engine reports to the media player, kept so a shape can select a text track and attach a cue client.
    void mediaPlayerDidAddTextTrack(WebCore::InbandTextTrackPrivate& track) override { m_textTracks.append(track); }
    void mediaPlayerDidAddAudioTrack(WebCore::AudioTrackPrivate&) override { ++m_audioTrackCount; }
    void mediaPlayerDidAddVideoTrack(WebCore::VideoTrackPrivate&) override { ++m_videoTrackCount; }

    RefPtr<WebCore::MediaPlayerPrivateInterface> loadAndWait(bool waitForLayer = false)
    {
        return loadURLAndWait(videoWithAudioURL(), waitForLayer);
    }

    RefPtr<WebCore::MediaPlayerPrivateInterface> loadURLAndWait(const URL& url, bool waitForLayer = false)
    {
        RefPtr engine = loadAVFoundation(url);
        if (!engine)
            return nullptr;
        Util::waitFor([&] {
            return engine->readyState() == WebCore::MediaPlayerReadyState::HaveEnoughData && (!waitForLayer || engine->platformLayer());
        });
        return engine;
    }

    // Loads the 12-track resource (captions-and-subtitles-many-tracks.mov: one video, three audio, eight text tracks)
    // and waits until the engine has reported its text tracks to the media player and the reports have settled.
    RefPtr<WebCore::MediaPlayerPrivateInterface> loadManyTracksAndWait()
    {
        RefPtr engine = loadURLAndWait(resourceURL(@"captions-and-subtitles-many-tracks", @"mov"));
        if (!engine)
            return nullptr;
        if (!Util::waitFor([&] { return !m_textTracks.isEmpty(); }))
            return nullptr;
        Util::runFor(0.25_s);
        return engine;
    }

    // Selects the first subtitles track the engine reported (the resource's first two reports are chapter tracks, which are
    // not InbandTextTrackPrivateAVF) in hidden mode, which the engine turns into its current text track, and attaches
    // the cue client, so the engine's processCue reaches InbandTextTrackPrivateAVF's cue processing.
    bool selectTextTrack(WebCore::MediaPlayerPrivateAVFoundationObjC& engine, CueDigestClient& client)
    {
        RefPtr<WebCore::InbandTextTrackPrivate> selected;
        for (auto& candidate : m_textTracks) {
            if (candidate->kind() == WebCore::InbandTextTrackPrivate::Kind::Subtitles) {
                selected = candidate.ptr();
                break;
            }
        }
        if (!selected)
            return false;
        Ref track = selected.releaseNonNull();
        // The engine does not give these tracks a logger, and the cue parser logs through it.
        track->setLogger(m_trackLogger, 1);
        track->addClient([](auto&& task) { task(); }, client);
        track->setMode(WebCore::InbandTextTrackPrivate::Mode::Hidden);
        Util::runFor(0.25_s);
        engine.flushCues();
        client.reset();
        return true;
    }

    Vector<Ref<WebCore::InbandTextTrackPrivate>> m_textTracks;
    Ref<WTF::Logger> m_trackLogger { WTF::Logger::create(this) };
    unsigned m_audioTrackCount { 0 };
    unsigned m_videoTrackCount { 0 };

    static void addState(Digest& digest, WebCore::MediaPlayerPrivateInterface& engine)
    {
        auto size = engine.naturalSize();
        digest.add(static_cast<uint64_t>(engine.readyState()));
        digest.add(static_cast<uint64_t>(engine.networkState()));
        digest.add(static_cast<uint64_t>(engine.paused()));
        digest.add(timeString(engine.duration()));
        digest.add(makeString(size.width(), 'x', size.height()));
        digest.add(static_cast<uint64_t>(engine.hasVideo()));
        digest.add(static_cast<uint64_t>(engine.hasAudio()));
    }

    void pauseAndWait()
    {
        mediaPlayer->pause();
        Util::waitFor([&] {
            return !mediaPlayer->effectiveRate();
        });
    }

    void playAndWait()
    {
        mediaPlayer->play();
        Util::waitFor([&] {
            return mediaPlayer->effectiveRate() > 0;
        });
    }
};

void AVFoundationPlayerBenchClient::createLoadDestroy()
{
    runShape("CreateLoadDestroy"_s, expectedCreateLoadDestroy, 15, [&] -> ShapeResult {
        mediaPlayer = WebCore::MediaPlayer::create(*this, WebCore::MediaPlayerMediaEngineIdentifier::AVFoundation);
        RefPtr engine = loadAndWait();
        if (!engine)
            return { };
        Util::waitFor([&] {
            return mediaPlayer->buffered().length() && mediaPlayer->buffered().maximumBufferedTime() >= mediaPlayer->duration();
        });
        Digest digest;
        addState(digest, *engine);
        digest.add(rangesString(mediaPlayer->buffered()));
        engine = nullptr;
        mediaPlayer = nullptr;
        return { digest.value(), 8 };
    });
}

void AVFoundationPlayerBenchClient::controlsCallCost()
{
    // With no preload the engine makes no asset and no AVPlayer, so each call runs the engine's own body and none waits
    // on AVPlayer's queue, whose work on other threads the instruction count would take in.
    mediaPlayer->setPreload(WebCore::MediaPlayerPreload::None);
    RefPtr engine = loadAVFoundation(videoWithAudioURL());
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);

    constexpr unsigned iterations = 2000;
    runShape("ControlsCallCost"_s, expectedControlsCallCost, 90, [&] -> ShapeResult {
        uint64_t sink = 0;
        for (unsigned i = 0; i < iterations; ++i) {
            engine->setMuted(i & 1);
            engine->setVolume(i & 1 ? 0.5 : 1);
            sink += static_cast<unsigned>(engine->wirelessPlaybackTargetType());
            engine->setShouldDisableHDR(i & 1);
        }
        Digest digest;
        digest.add(iterations);
        digest.add(sink);
        digest.add(static_cast<uint64_t>(objcEngine->isAudible()));
        addState(digest, *engine);
        return { digest.value(), iterations * 4 };
    });
}

void AVFoundationPlayerBenchClient::videoOutputCost()
{
    RefPtr engine = loadAndWait();
    ASSERT_TRUE(engine);
    RefPtr warm = engine->nativeImageForCurrentTime();

    constexpr unsigned iterations = 2000;
    constexpr uint64_t setupFrames = 4;
    mediaPlayer->setMuted(true);
    // The player plays, slowed so the clip outlasts the passes, and every pass runs while it does: the frames it
    // produces reach updateLastPixelBuffer's new-frame path. The one wait is here, for a fixed number of new frames.
    mediaPlayer->setRate(0.25);
    playAndWait();
    RefPtr lastImage = warm;
    uint64_t setupFramesTaken = 0;
    ASSERT_TRUE(Util::waitFor([&] {
        RefPtr image = engine->nativeImageForCurrentTime();
        if (image && image != lastImage) {
            ++setupFramesTaken;
            lastImage = image;
        }
        return setupFramesTaken >= setupFrames;
    }));

    // Playback sets how many frames a pass sees, so the count is printed, and checked only over the whole run. A pass
    // starts with one turn of the run loop that waits for nothing: the frames reach the output's map on it.
    uint64_t timedFrames = 0;
    runShape("VideoOutputCost"_s, expectedVideoOutputCost, 1000, [&] -> ShapeResult {
        Util::spinRunLoop();
        uint64_t sink = 0;
        for (unsigned i = 0; i < iterations; ++i) {
            RefPtr image = engine->nativeImageForCurrentTime();
            if (image && image != lastImage) {
                ++timedFrames;
                lastImage = image;
            }
            sink += !!image;
            sink += !!engine->videoFrameForCurrentTime();
        }

        Digest digest;
        digest.add(iterations);
        digest.add(sink);
        digest.add(setupFramesTaken);
        addState(digest, *engine);
        return { digest.value(), iterations * 2 };
    });
    pauseAndWait();
    if (getenv("WEBKIT_RUN_BENCHMARKS")) {
        SAFE_PRINTF("VideoOutputCost: frames=%llu\n", static_cast<unsigned long long>(timedFrames));
        EXPECT_GT(timedFrames, 0u);
    }
}

void AVFoundationPlayerBenchClient::readinessCallCost()
{
    mediaPlayer->setPageIsVisible(true);
    RefPtr engine = loadAndWait(true);
    ASSERT_TRUE(engine);

    constexpr unsigned iterations = 200000;
    runShape("ReadinessCallCost"_s, expectedReadinessCallCost, 22, [&] -> ShapeResult {
        double sink = 0;
        for (unsigned i = 0; i < iterations; ++i)
            sink += engine->paused() + engine->naturalSize().width() + static_cast<unsigned>(engine->movieLoadType()) + static_cast<unsigned>(engine->readyState()) + static_cast<unsigned>(engine->networkState());
        for (unsigned i = 0; i < iterations; ++i)
            engine->acceleratedRenderingStateChanged();
        for (unsigned i = 0; i < iterations / 10; ++i) {
            engine->setPageIsVisible(false);
            engine->setPageIsVisible(true);
        }
        Digest digest;
        digest.add(iterations);
        digest.add(static_cast<uint64_t>(sink));
        addState(digest, *engine);
        return { digest.value(), iterations * 2 + iterations / 10 };
    });
}

void AVFoundationPlayerBenchClient::perCallCost()
{
    RefPtr engine = loadAndWait();
    ASSERT_TRUE(engine);

    constexpr unsigned iterations = 200000;
    constexpr unsigned seeks = 20;
    mediaPlayer->setMuted(true);
    runShape("PerCallCost"_s, expectedPerCallCost, 10, [&] -> ShapeResult {
        seek(WebCore::SeekTarget { MediaTime::zeroTime() });

        double timeSink = 0;
        uint64_t rateSink = 0;
        for (unsigned i = 0; i < iterations; ++i)
            timeSink += mediaPlayer->currentTime().toDouble();
        for (unsigned i = 0; i < iterations; ++i)
            rateSink += static_cast<uint64_t>(!mediaPlayer->effectiveRate()) + mediaPlayer->paused() + static_cast<uint64_t>(mediaPlayer->rate());
        for (unsigned i = 0; i < iterations; ++i)
            rateSink += static_cast<uint64_t>(mediaPlayer->duration().toDouble()) + mediaPlayer->seekable().length() + mediaPlayer->buffered().length();

        mediaPlayer->setRate(0.0001);
        playAndWait();
        double playingSink = 0;
        for (unsigned i = 0; i < iterations; ++i)
            playingSink += mediaPlayer->currentTime().toDouble();
        pauseAndWait();
        mediaPlayer->setRate(1);

        Digest digest;
        digest.add(iterations);
        digest.add(static_cast<uint64_t>(timeSink * 1000));
        digest.add(rateSink);
        for (unsigned i = 0; i < seeks; ++i)
            digest.add(seek(WebCore::SeekTarget { MediaTime(i % 2 ? 3 : 1, 1) }));
        addState(digest, *engine);
        UNUSED_VARIABLE(playingSink);
        return { digest.value(), iterations * 3 + seeks };
    });
}

#if !PLATFORM(IOS_FAMILY)

namespace {

class RangeBenchMediaResource final : public WebCore::PlatformMediaResource {
public:
    static Ref<RangeBenchMediaResource> create() { return adoptRef(*new RangeBenchMediaResource()); }
};

class RangeBenchMediaResourceLoader final
    : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<RangeBenchMediaResourceLoader, WTF::DestructionThread::Main>
    , public WebCore::PlatformMediaResourceLoader {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(RangeBenchMediaResourceLoader);
public:
    static Ref<RangeBenchMediaResourceLoader> create() { return adoptRef(*new RangeBenchMediaResourceLoader()); }

    void ref() const final { ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::ref(); }
    void deref() const final { ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::deref(); }
    WTF::ThreadSafeWeakPtrControlBlock& controlBlock() const final { return ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::controlBlock(); }
    uint32_t weakRefCount() const final { return ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::weakRefCount(); }

    RefPtr<RangeBenchMediaResource> lastResource;

private:
    void sendH2Ping(const URL&, CompletionHandler<void(std::expected<WTF::Seconds, WebCore::ResourceError>&&)>&& completionHandler) final
    {
        completionHandler(makeUnexpected(WebCore::ResourceError { }));
    }

    RefPtr<WebCore::PlatformMediaResource> requestResource(WebCore::ResourceRequest&&, LoadOptions) final
    {
        lastResource = RangeBenchMediaResource::create();
        return lastResource;
    }
};

} // namespace

void AVFoundationPlayerBenchClient::rangeRequestChunked()
{
    // The resource is longer than the requested range, as in WebCoreNSURLSessionTest.RangeResponseDeliversLastByteAtChunkBoundary:
    // the task finishes when delivery passes the range's last byte.
    constexpr size_t rangeLength = 1 << 20;
    constexpr size_t totalLength = rangeLength + 64;
    constexpr std::array<size_t, 8> chunkSizes { 16, 4096, 64, 1024, 256, 2048, 128, 512 };

    WTF::Vector<uint8_t> resourceBytes(WTF::ReserveCapacityTag { }, totalLength);
    for (size_t i = 0; i < totalLength; ++i)
        resourceBytes.append(static_cast<uint8_t>((i * 31 + 7) & 0xff));

    // Each pass answers its own request. The waits the request needs (the session asks the loader for a resource on the
    // run loop, and the delegate must answer the response before the bytes follow, as the unit test does) are made here
    // for every pass, so a pass delivers its chunks and drains the run loop once, for the task's completion.
    constexpr unsigned passes = 140;
    struct Request {
        RetainPtr<AVFoundationPlayerBenchRangeDelegate> delegate;
        RefPtr<RangeBenchMediaResourceLoader> loader;
        RetainPtr<WebCoreNSURLSession> session;
        RetainPtr<NSURLSessionDataTask> task;
        RefPtr<RangeBenchMediaResource> resource;
        size_t offset { 0 };
        size_t chunks { 0 };
    };
    Vector<Request> requests;
    requests.reserveInitialCapacity(passes);
    auto deliverChunk = [&](Request& request) {
        size_t length = std::min(chunkSizes[request.chunks++ % chunkSizes.size()], totalLength - request.offset);
        Ref chunk = WebCore::SharedBuffer::create(resourceBytes.subspan(request.offset, length));
        request.resource->client()->dataReceived(*request.resource, chunk.get());
        request.offset += length;
    };
    for (unsigned i = 0; i < passes; ++i) {
        Request request;
        request.delegate = adoptNS([[AVFoundationPlayerBenchRangeDelegate alloc] init]);
        request.loader = RangeBenchMediaResourceLoader::create();
        request.session = adoptNS([[WebCoreNSURLSession alloc] initWithResourceLoader:*request.loader delegate:request.delegate.get() delegateQueue:[NSOperationQueue mainQueue]]);

        RetainPtr urlRequest = adoptNS([[NSMutableURLRequest alloc] initWithURL:[NSURL URLWithString:@"https://example.com/bench-range.mp4"]]);
        [urlRequest setValue:[NSString stringWithFormat:@"bytes=0-%zu", rangeLength - 1] forHTTPHeaderField:@"Range"];
        request.task = [request.session dataTaskWithRequest:urlRequest.get()];
        [request.task resume];

        ASSERT_TRUE(drainUntil([&] {
            return !!request.loader->lastResource;
        }));
        request.resource = request.loader->lastResource;
        WebCore::ResourceResponse response(URL { "https://example.com/bench-range.mp4"_str }, "video/mp4"_s, totalLength, String { });
        response.setHTTPStatusCode(200);
        request.resource->client()->responseReceived(*request.resource, response, [](WebCore::ShouldContinuePolicyCheck) { });
        deliverChunk(request);
        ASSERT_TRUE(drainUntil([&] {
            return [request.delegate data].length;
        }));
        requests.append(WTF::move(request));
    }

    unsigned next = 0;
    runShape("RangeRequestChunked"_s, expectedRangeRequestChunked, passes, [&] -> ShapeResult {
        Request& request = requests[next++];
        while (request.offset < totalLength)
            deliverChunk(request);
        request.resource->client()->loadFinished(*request.resource, WebCore::NetworkLoadMetrics { });
        EXPECT_TRUE(drainUntil([&] {
            return [request.delegate complete];
        }));

        NSMutableData *received = [request.delegate data];
        Digest digest;
        digest.add(static_cast<uint64_t>([request.delegate receivedResponse]));
        digest.add(request.chunks);
        digest.add(std::span { static_cast<const uint8_t*>(received.bytes), received.length });
        uint64_t bytes = received.length;
        request = Request { };
        return { digest.value(), bytes };
    });
}

#endif

void AVFoundationPlayerBenchClient::videoFrameEntriesPurge()
{
    mediaPlayer->setPageIsVisible(true);
    RefPtr engine = loadAndWait(true);
    ASSERT_TRUE(engine);
    mediaPlayer->setMuted(true);
    // The first frame request makes the engine's QueuedVideoOutput, whose delegate this shape drives.
    RefPtr warm = engine->videoFrameForCurrentTime();

    // The QueuedVideoOutput's delegate is the delegate of the engine's AVPlayerItemVideoOutput.
    id delegate = nil;
    for (id output in [[mediaPlayer->objCAVFoundationAVPlayer() currentItem] outputs]) {
        if ([output isKindOfClass:NSClassFromString(@"AVPlayerItemVideoOutput")] && [output delegate])
            delegate = [output delegate];
    }
    ASSERT_TRUE(delegate);
    ASSERT_TRUE([delegate respondsToSelector:@selector(outputMediaDataWillChange:)]);
    ASSERT_TRUE([delegate respondsToSelector:@selector(outputSequenceWasFlushed:)]);

    static Class outputClass;
    if (!outputClass) {
        outputClass = objc_allocateClassPair(NSClassFromString(@"AVPlayerItemVideoOutput"), "AVFoundationPlayerBenchVideoOutput", 0);
        class_addMethod(outputClass, sel_registerName("earliestAvailablePixelBufferItemTime"), reinterpret_cast<IMP>(vfepEarliestTime), "{?=qiIq}@:");
        class_addMethod(outputClass, @selector(copyPixelBufferForItemTime:itemTimeForDisplay:), reinterpret_cast<IMP>(vfepCopyPixelBuffer), "^{__CVBuffer=}@:{?=qiIq}^{?=qiIq}");
        objc_registerClassPair(outputClass);
    }
    if (!vfepPixelBuffer)
        ASSERT_EQ(CVPixelBufferCreate(kCFAllocatorDefault, 16, 16, kCVPixelFormatType_32BGRA, nullptr, &vfepPixelBuffer), kCVReturnSuccess);
    RetainPtr<NSObject> output = adoptNS((NSObject *)[[outputClass alloc] initWithPixelBufferAttributes:nil]);
    ASSERT_TRUE(output);

    constexpr unsigned framesPerBatch = 64;
    constexpr unsigned batches = 1000;
    runShape("VideoFrameEntriesPurge"_s, expectedVideoFrameEntriesPurge, 700, [&] -> ShapeResult {
        vfepNextTick = 0;
        vfepFramesTaken = 0;
        // Each batch's frames go to the QueuedVideoOutput's frame map on the main run loop, as the delegate queues them;
        // a task queued after the last batch says when all have been added.
        for (unsigned batch = 0; batch < batches; ++batch) {
            vfepFramesLeft = framesPerBatch;
            [delegate outputMediaDataWillChange:(AVPlayerItemOutput *)output.get()];
        }
        bool added = false;
        callOnMainRunLoop([&] {
            added = true;
        });
        Util::run(&added);
        uint64_t taken = vfepFramesTaken;
        // The paused player's time is 0, so this takes the first added entry, whose pixel buffer is 16 x 16.
        RefPtr entryFrame = engine->videoFrameForCurrentTime();
        auto entrySize = entryFrame ? entryFrame->presentationSize() : WebCore::IntSize { };
        EXPECT_EQ(entrySize.width(), 16);
        EXPECT_EQ(entrySize.height(), 16);
        [delegate outputSequenceWasFlushed:(AVPlayerItemOutput *)output.get()];
        bool purged = false;
        callOnMainRunLoop([&] {
            purged = true;
        });
        Util::run(&purged);

        Digest digest;
        digest.add(framesPerBatch);
        digest.add(batches);
        digest.add(taken);
        digest.add(static_cast<uint64_t>(vfepNextTick));
        digest.add(static_cast<uint64_t>(entrySize.width()));
        digest.add(static_cast<uint64_t>(entrySize.height()));
        digest.add(static_cast<uint64_t>(purged));
        return { digest.value(), taken };
    });
}

// ProcessCueManyAttributes reaches InbandTextTrackPrivateAVF::processCue: the many-track resource is loaded, its first text
// track is selected (so the engine's current text track is set) and given a client (without one processCue returns at once).
// The attributed strings carry the CoreMedia markup keys the cue parser looks for (fourteen of the 32 attributes; the
// other eighteen are keys it skips), and the strings alternate between two sets so a cue is never an extension of the one before
// it and every call adds a cue and completes the previous one.
static constexpr unsigned cueAttributeCount = 32;

static RetainPtr<NSArray> cueAttributedStrings(unsigned set, unsigned strings)
{
    RetainPtr result = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < strings; ++i) {
        RetainPtr attributes = adoptNS([@{
            (__bridge NSString *)kCMTextMarkupAttribute_Alignment: (__bridge NSString *)kCMTextMarkupAlignmentType_Start,
            (__bridge NSString *)kCMTextMarkupAttribute_BoldStyle: @YES,
            (__bridge NSString *)kCMTextMarkupAttribute_ItalicStyle: @YES,
            (__bridge NSString *)kCMTextMarkupAttribute_UnderlineStyle: @YES,
            (__bridge NSString *)kCMTextMarkupAttribute_OrthogonalLinePositionPercentageRelativeToWritingDirection: @(80 + i % 10),
            (__bridge NSString *)kCMTextMarkupAttribute_TextPositionPercentageRelativeToWritingDirection: @(10 + i),
            (__bridge NSString *)kCMTextMarkupAttribute_WritingDirectionSizePercentage: @(20 + i % 30),
            (__bridge NSString *)kCMTextMarkupAttribute_VerticalLayout: (__bridge NSString *)kCMTextVerticalLayout_LeftToRight,
            (__bridge NSString *)kCMTextMarkupAttribute_BaseFontSizePercentageRelativeToVideoHeight: @(5.0 + i % 3),
            (__bridge NSString *)kCMTextMarkupAttribute_RelativeFontSize: @(100 + i),
            (__bridge NSString *)kCMTextMarkupAttribute_FontFamilyName: @"Helvetica",
            (__bridge NSString *)kCMTextMarkupAttribute_ForegroundColorARGB: @[ @1, @(0.1 * (i % 10)), @0.5, @0.25 ],
            (__bridge NSString *)kCMTextMarkupAttribute_BackgroundColorARGB: @[ @0.5, @0, @0, @0 ],
            (__bridge NSString *)kCMTextMarkupAttribute_CharacterBackgroundColorARGB: @[ @0.25, @1, @1, @0 ]
        } mutableCopy]);
        for (unsigned extra = 14; extra < cueAttributeCount; ++extra)
            [attributes setObject:(extra & 1 ? (id)@(i) : (id)@"unused") forKey:[NSString stringWithFormat:@"unusedAttribute%u", extra]];
        [result addObject:adoptNS([[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"cue text %c %u", set ? 'B' : 'A', i] attributes:attributes.get()]).get()];
    }
    return result;
}

void AVFoundationPlayerBenchClient::processCueManyAttributes()
{
    RefPtr engine = loadManyTracksAndWait();
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);

    CueDigestClient client;
    ASSERT_TRUE(selectTextTrack(*objcEngine, client));

    constexpr unsigned strings = 40;
    constexpr unsigned attributes = cueAttributeCount;
    constexpr unsigned iterations = 2000;
    std::array<RetainPtr<NSArray>, 2> attributedStrings { cueAttributedStrings(0, strings), cueAttributedStrings(1, strings) };
    RetainPtr nativeSamples = adoptNS([[NSArray alloc] init]);

    runShape("ProcessCueManyAttributes"_s, expectedProcessCueManyAttributes, 5, [&] -> ShapeResult {
        objcEngine->flushCues();
        client.reset();
        for (unsigned i = 0; i < iterations; ++i)
            objcEngine->processCue(attributedStrings[i & 1].get(), nativeSamples.get(), MediaTime(i, 1));
        // The cues must have been parsed: each call adds `strings` cues and completes the previous call's.
        EXPECT_EQ(client.added(), static_cast<uint64_t>(iterations) * strings);
        EXPECT_EQ(client.updated(), static_cast<uint64_t>(iterations - 1) * strings);
        Digest digest;
        digest.add(iterations);
        digest.add(strings * attributes);
        digest.add(client.added());
        digest.add(client.updated());
        digest.add(client.removed());
        digest.add(client.digestValue());
        addState(digest, *engine);
        return { digest.value(), static_cast<uint64_t>(iterations) * strings * attributes };
    });
}

namespace {

constexpr uint64_t vttCuesPerCall = 13;

void appendBox(Vector<uint8_t>& out, ASCIILiteral type, std::span<const uint8_t> payload)
{
    uint32_t size = static_cast<uint32_t>(8 + payload.size());
    for (int shift = 24; shift >= 0; shift -= 8)
        out.append(static_cast<uint8_t>(size >> shift));
    out.append(byteCast<uint8_t>(type.span()));
    out.append(payload);
}

void appendTextBox(Vector<uint8_t>& out, ASCIILiteral type, unsigned length, unsigned seed)
{
    Vector<uint8_t> text;
    for (unsigned i = 0; i < length; ++i)
        text.append(i % 9 == 8 ? ' ' : static_cast<uint8_t>('a' + (seed + i * 7) % 26));
    appendBox(out, type, text.span());
}

Vector<uint8_t> vttCueBox(unsigned idLength, unsigned settingsLength, unsigned textLength, unsigned seed)
{
    Vector<uint8_t> children;
    if (idLength)
        appendTextBox(children, "iden"_s, idLength, seed);
    if (settingsLength)
        appendTextBox(children, "sttg"_s, settingsLength, seed + 1);
    appendTextBox(children, "payl"_s, textLength, seed + 2);
    Vector<uint8_t> cue;
    appendBox(cue, "vttc"_s, children.span());
    return cue;
}

RetainPtr<CMSampleBufferRef> vttSampleBuffer(std::span<const uint8_t> bytes, unsigned index, bool withHeader)
{
    RetainPtr<CMFormatDescriptionRef> description;
    if (withHeader) {
        constexpr std::array<uint8_t, 6> header { 'W', 'E', 'B', 'V', 'T', 'T' };
        RetainPtr headerData = adoptCF(CFDataCreate(kCFAllocatorDefault, header.data(), header.size()));
        RetainPtr atoms = adoptCF(CFDictionaryCreate(kCFAllocatorDefault, (const void*[]) { CFSTR("vttC") }, (const void*[]) { headerData.get() }, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
        RetainPtr extensions = adoptCF(CFDictionaryCreate(kCFAllocatorDefault, (const void*[]) { kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms }, (const void*[]) { atoms.get() }, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
        CMFormatDescriptionRef rawDescription = nullptr;
        if (CMFormatDescriptionCreate(kCFAllocatorDefault, kCMMediaType_Text, 'wvtt', extensions.get(), &rawDescription))
            return nullptr;
        description = adoptCF(rawDescription);
    }
    CMBlockBufferRef rawBlock = nullptr;
    if (CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, nullptr, bytes.size(), kCFAllocatorDefault, nullptr, 0, bytes.size(), kCMBlockBufferAssureMemoryNowFlag, &rawBlock))
        return nullptr;
    RetainPtr block = adoptCF(rawBlock);
    if (CMBlockBufferReplaceDataBytes(bytes.data(), block.get(), 0, bytes.size()))
        return nullptr;
    CMSampleTimingInfo timing { CMTimeMake(1 + index % 4, 10), CMTimeMake(index, 10), kCMTimeInvalid };
    size_t size = bytes.size();
    CMSampleBufferRef rawSample = nullptr;
    if (CMSampleBufferCreate(kCFAllocatorDefault, block.get(), true, nullptr, nullptr, description.get(), 1, 1, &timing, 1, &size, &rawSample))
        return nullptr;
    return adoptCF(rawSample);
}

struct VTTSampleSet {
    RetainPtr<NSArray> samples;
    uint64_t boxes { 0 };
    uint64_t cues { 0 };
    uint64_t bytes { 0 };
};

VTTSampleSet vttSampleSet()
{
    VTTSampleSet set;
    Vector<Vector<uint8_t>> raw(8);
    auto addCue = [&](unsigned sample, unsigned idLength, unsigned settingsLength, unsigned textLength) {
        raw[sample].appendVector(vttCueBox(idLength, settingsLength, textLength, static_cast<unsigned>(set.cues)));
        ++set.cues;
        ++set.boxes;
    };
    auto addOther = [&](unsigned sample, ASCIILiteral type, unsigned length) {
        appendTextBox(raw[sample], type, length, static_cast<unsigned>(set.boxes));
        ++set.boxes;
    };

    addCue(0, 3, 12, 24);
    addOther(0, "vtte"_s, 0);
    addCue(0, 0, 0, 5);
    addCue(1, 0, 0, 5);
    addCue(1, 5, 0, 120);
    addOther(2, "zzzz"_s, 12);
    addCue(2, 0, 14, 40);
    addCue(3, 4, 16, 300);
    // The next cue's box, split after five bytes of its header: the sample reader keeps them until sample 4 completes the box.
    auto split = vttCueBox(2, 0, 60, static_cast<unsigned>(set.cues));
    ++set.cues;
    ++set.boxes;
    raw[3].append(split.span().first(5));
    raw[4].append(split.span().subspan(5));
    addCue(4, 0, 0, 9);
    addCue(5, 0, 0, 1000);
    addCue(6, 6, 20, 48);
    addOther(6, "vtte"_s, 0);
    addOther(6, "zzzz"_s, 5);
    addCue(7, 0, 0, 16);
    addCue(7, 0, 0, 17);
    addCue(7, 0, 0, 18);

    RetainPtr samples = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < raw.size(); ++i) {
        RetainPtr sample = vttSampleBuffer(raw[i].span(), i, !i);
        if (!sample)
            return { };
        [samples addObject:(__bridge id)sample.get()];
        set.bytes += raw[i].size();
    }
    set.samples = WTF::move(samples);
    return set;
}

} // namespace

void AVFoundationPlayerBenchClient::processCueVTTSamples()
{
    RefPtr engine = loadManyTracksAndWait();
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);

    CueDigestClient client;
    ASSERT_TRUE(selectTextTrack(*objcEngine, client));

    constexpr unsigned iterations = 2000;
    auto set = vttSampleSet();
    ASSERT_TRUE(set.samples);
    ASSERT_EQ(set.cues, vttCuesPerCall);
    RetainPtr attributedStrings = adoptNS([[NSArray alloc] init]);

    // The log lines for each box are not what this shape times.
    m_trackLogger->setEnabled(this, false);
    runShape("ProcessCueVTTSamples"_s, expectedProcessCueVTTSamples, 50, [&] -> ShapeResult {
        objcEngine->flushCues();
        client.reset();
        for (unsigned i = 0; i < iterations; ++i)
            objcEngine->processCue(attributedStrings.get(), set.samples.get(), MediaTime(i, 1));
        // Every vttc box of every call, the reassembled one included, must have reached the client.
        EXPECT_EQ(client.vttCues(), static_cast<uint64_t>(iterations) * set.cues);
        Digest digest;
        digest.add(iterations);
        digest.add(set.samples.get().count);
        digest.add(set.boxes);
        digest.add(set.bytes);
        digest.add(client.vttCues());
        digest.add(client.added());
        digest.add(client.digestValue());
        addState(digest, *engine);
        return { digest.value(), static_cast<uint64_t>(iterations) * set.bytes };
    });
    m_trackLogger->setEnabled(this, true);
}

#if ENABLE(DATACUE_VALUE)

void AVFoundationPlayerBenchClient::metadataDidArrive()
{
    RefPtr engine = loadAndWait();
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);

    constexpr unsigned items = 256;
    constexpr unsigned iterations = 500;
    RetainPtr metadata = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < items; ++i) {
        // TestWebKitAPI does not link AVFoundation, so the class and the ID3 key space (org.id3) are looked up by name.
        RetainPtr<AVMutableMetadataItem> item = adoptNS((AVMutableMetadataItem *)[[NSClassFromString(@"AVMutableMetadataItem") alloc] init]);
        [item setKeySpace:@"org.id3"];
        [item setKey:[NSString stringWithFormat:@"TXX%u", i]];
        [item setValue:[NSString stringWithFormat:@"metadata value %u", i]];
        [item setTime:CMTimeMake(i, 10)];
        [item setDuration:CMTimeMake(5, 10)];
        [metadata addObject:item.get()];
    }

    // The same items as timed metadata groups of an HLS date range (AVDateRangeMetadataGroup, made by class name too).
    constexpr unsigned groupCount = 4;
    constexpr unsigned groupIterations = 100;
    RetainPtr groups = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned group = 0; group < groupCount; ++group) {
        RetainPtr groupItems = [metadata subarrayWithRange:NSMakeRange(group * (items / groupCount), items / groupCount)];
        RetainPtr start = adoptNS([[NSDate alloc] initWithTimeIntervalSince1970:1000 * group]);
        RetainPtr end = adoptNS([[NSDate alloc] initWithTimeIntervalSince1970:1000 * group + 500]);
        [groups addObject:adoptNS([[NSClassFromString(@"AVDateRangeMetadataGroup") alloc] initWithItems:groupItems.get() startDate:start.get() endDate:end.get()]).get()];
    }
    RetainPtr<NSArray> arrivedGroups = groups;

    RetainPtr<NSArray> arrivedMetadata = metadata;
    runShape("MetadataDidArrive"_s, expectedMetadataDidArrive, 180, [&] -> ShapeResult {
        for (unsigned i = 0; i < iterations; ++i) {
            objcEngine->metadataDidArrive(arrivedMetadata, MediaTime(i, 1));
            objcEngine->metadataDidArrive(RetainPtr<NSArray> { }, MediaTime(i, 1));
        }
        for (unsigned i = 0; i < groupIterations; ++i)
            objcEngine->metadataGroupDidArrive(arrivedGroups, MediaTime(i, 1));
        Digest digest;
        digest.add(iterations);
        digest.add(items);
        digest.add(groupIterations);
        digest.add(groupCount);
        addState(digest, *engine);
        return { digest.value(), iterations * items + groupIterations * items };
    });
}

#endif

// TracksChangedManyTracks loads captions-and-subtitles-many-tracks.mov (one video, three audio and eight text tracks, of
// which the engine reports the playable legible options), so each tracksChanged() walks the asset's cached tracks, updates
// the audio and video track lists and goes through processMediaSelectionOptions over the legible group's options.
void AVFoundationPlayerBenchClient::tracksChangedManyTracks()
{
    RefPtr engine = loadManyTracksAndWait();
    ASSERT_TRUE(engine);

    constexpr unsigned iterations = 2000;
    // What the engine reported while loading, not counted again by the passes: tracksChanged() reports a track once.
    unsigned reportedTextTracks = m_textTracks.size();
    EXPECT_GT(reportedTextTracks, 1u) << "the resource has several legible options";
    runShape("TracksChangedManyTracks"_s, expectedTracksChangedManyTracks, 24, [&] -> ShapeResult {
        for (unsigned i = 0; i < iterations; ++i)
            engine->tracksChanged();
        Digest digest;
        digest.add(iterations);
        digest.add(static_cast<uint64_t>(mediaPlayer->hasVideo()));
        digest.add(static_cast<uint64_t>(mediaPlayer->hasAudio()));
        digest.add(static_cast<uint64_t>(engine->hasClosedCaptions()));
        digest.add(reportedTextTracks);
        digest.add(m_textTracks.size());
        digest.add(m_audioTrackCount);
        digest.add(m_videoTrackCount);
        addState(digest, *engine);
        // Each report counts as 1 KB, so the MB/s the driver prints resolves a pass's time.
        return { digest.value(), static_cast<uint64_t>(iterations) * 1024 };
    });
}

static void runBenchShape(void (AVFoundationPlayerBenchClient::*shape)())
{
    AVFoundationPlayerBenchClient client;
    client.createPlayer();
    (client.*shape)();
    client.mediaPlayer = nullptr;
}

// The benchmark harness runs this test as its start-up calibration process.
TEST(AVFoundationPlayerBench, StartUp)
{
}

TEST(AVFoundationPlayerBench, CreateLoadDestroy)
{
    runBenchShape(&AVFoundationPlayerBenchClient::createLoadDestroy);
}

TEST(AVFoundationPlayerBench, ControlsCallCost)
{
    runBenchShape(&AVFoundationPlayerBenchClient::controlsCallCost);
}

TEST(AVFoundationPlayerBench, VideoOutputCost)
{
    runBenchShape(&AVFoundationPlayerBenchClient::videoOutputCost);
}

TEST(AVFoundationPlayerBench, ReadinessCallCost)
{
    runBenchShape(&AVFoundationPlayerBenchClient::readinessCallCost);
}

TEST(AVFoundationPlayerBench, PerCallCost)
{
    runBenchShape(&AVFoundationPlayerBenchClient::perCallCost);
}

#if !PLATFORM(IOS_FAMILY)
TEST(AVFoundationPlayerBench, RangeRequestChunked)
{
    runBenchShape(&AVFoundationPlayerBenchClient::rangeRequestChunked);
}
#endif

TEST(AVFoundationPlayerBench, VideoFrameEntriesPurge)
{
    runBenchShape(&AVFoundationPlayerBenchClient::videoFrameEntriesPurge);
}

TEST(AVFoundationPlayerBench, ProcessCueManyAttributes)
{
    runBenchShape(&AVFoundationPlayerBenchClient::processCueManyAttributes);
}

TEST(AVFoundationPlayerBench, ProcessCueVTTSamples)
{
    runBenchShape(&AVFoundationPlayerBenchClient::processCueVTTSamples);
}

#if ENABLE(DATACUE_VALUE)
TEST(AVFoundationPlayerBench, MetadataDidArrive)
{
    runBenchShape(&AVFoundationPlayerBenchClient::metadataDidArrive);
}
#endif

TEST(AVFoundationPlayerBench, TracksChangedManyTracks)
{
    runBenchShape(&AVFoundationPlayerBenchClient::tracksChangedManyTracks);
}

TEST(AVFoundationPlayerBench, MIMETypeCache)
{
    runBenchShape(&AVFoundationPlayerBenchClient::mimeTypeCache);
}

TEST(AVFoundationPlayerBench, NotifyMediaPlayer)
{
    runBenchShape(&AVFoundationPlayerBenchClient::notifyMediaPlayer);
}

#if ENABLE(LEGACY_ENCRYPTED_MEDIA)
TEST(AVFoundationPlayerBench, KeyRequestInitData)
{
    runBenchShape(&AVFoundationPlayerBenchClient::keyRequestInitData);
}
#endif

#if ENABLE(LEGACY_ENCRYPTED_MEDIA)

namespace {

// The checked-pointer base of the client deletes by its own size, so the client holds nothing: its player is this one.
static WebCore::MediaPlayer* keyBenchMediaPlayer;

class KeyBenchCDMClient final : public WebCore::LegacyCDMClient {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(KeyBenchCDMClient);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(KeyBenchCDMClient);
private:
    RefPtr<WebCore::MediaPlayer> cdmMediaPlayer(const WebCore::LegacyCDM*) const final { return keyBenchMediaPlayer; }
};

class KeyBenchSessionClient final : public WebCore::LegacyCDMSessionClient {
public:
    void ref() const final { }
    void deref() const final { }
    void sendMessage(JSC::Uint8Array*, String) final { }
    void sendError(MediaKeyErrorCode, uint32_t) final { }
    String mediaKeysStorageDirectory() const final { return emptyString(); }
    String mediaKeysHashSalt() const final { return "salt"_s; }
#if !RELEASE_LOG_DISABLED
    const WTF::Logger& logger() const final { return m_logger.get(); }
    uint64_t logIdentifier() const final { return 1; }
    const Ref<WTF::Logger> m_logger { WTF::Logger::create(this) };
#endif
};

} // namespace

// KeyRequestInitData parses a FairPlay legacy key request's initData ([u32 key URI length][key URI, UTF-16]
// [u32 key ID length][key ID, UTF-16][u32 certificate length][certificate]), the initData parser over bytes the page
// supplies. The stub request goes to the loader delegate's
// resourceLoader:shouldWaitForLoadingOfRequestedResource: (its skd branch), then the legacy FairPlay session's
// generateKeyRequest parses the initData, finds the request by its key URI and asks it for the key request data with the
// certificate and key ID. The stub request digests what it was given. The key lengths are even: an odd one traps.
void AVFoundationPlayerBenchClient::keyRequestInitData()
{
    RefPtr engine = loadAndWait();
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);
    objcEngine->setShouldContinueAfterKeyNeeded(true);

    AVPlayer *player = mediaPlayer->objCAVFoundationAVPlayer();
    id asset = [[player currentItem] asset];
    ASSERT_TRUE([asset respondsToSelector:@selector(resourceLoader)]);
    id resourceLoader = [asset resourceLoader];
    id loaderDelegate = [resourceLoader delegate];
    ASSERT_TRUE(loaderDelegate);
    ASSERT_TRUE([loaderDelegate respondsToSelector:@selector(resourceLoader:shouldWaitForLoadingOfRequestedResource:)]);

    // On the heap: the checked-pointer base of the CDM's client checks that it is deleted, not destroyed in place.
    auto cdmClient = makeUnique<KeyBenchCDMClient>();
    keyBenchMediaPlayer = mediaPlayer.get();
    RefPtr cdm = WebCore::LegacyCDM::create("com.apple.fps.1_0"_s);
    ASSERT_TRUE(cdm);
    cdm->setClient(cdmClient.get());
    KeyBenchSessionClient sessionClient;

    // Sixteen initData with key URIs, key IDs and certificates of different lengths, made once.
    constexpr unsigned variants = 16;
    struct Variant {
        String keyURI;
        RefPtr<JSC::Uint8Array> initData;
    };
    Vector<Variant> inputs;
    for (unsigned v = 0; v < variants; ++v) {
        Vector<uint8_t> bytes;
        auto put32 = [&](uint32_t value) {
            for (unsigned i = 0; i < 4; ++i)
                bytes.append(static_cast<uint8_t>(value >> (8 * i)));
        };
        auto putUTF16 = [&](const String& string) {
            for (unsigned i = 0; i < string.length(); ++i) {
                bytes.append(string[i] & 0xff);
                bytes.append(string[i] >> 8);
            }
        };
        String keyURI = makeString("skd://bench-key-"_s, v, '-', StringView { "abcdefghijklmnopqrstuvwxyz"_s }.left(v + 1));
        String keyID = makeString("content-identifier-"_s, StringView { "0123456789abcdef"_s }.left(8 + v % 8));
        size_t certificateLength = 16 + v * 5;
        put32(keyURI.length() * 2);
        putUTF16(keyURI);
        put32(keyID.length() * 2);
        putUTF16(keyID);
        put32(certificateLength);
        for (size_t i = 0; i < certificateLength; ++i)
            bytes.append(static_cast<uint8_t>(v * 17 + i * 5));
        // The parser makes a 16-bit view of the key URI (a count in bytes read as elements), which must lie inside the buffer.
        for (size_t i = 0; i < 256; ++i)
            bytes.append(0);
        auto buffer = JSC::ArrayBuffer::tryCreate(bytes.span());
        ASSERT_TRUE(buffer);
        RefPtr initData = JSC::Uint8Array::tryCreate(buffer.releaseNonNull(), 0, bytes.size() - 256);
        ASSERT_TRUE(initData);
        inputs.append({ keyURI, WTF::move(initData) });
    }

    m_holdsTasks = true;
    constexpr unsigned iterations = 2000;
    runShape("KeyRequestInitData"_s, expectedKeyRequestInitData, 8, [&] -> ShapeResult {
        keyBenchDigest = 0xcbf29ce484222325ull;
        keyBenchCalls = 0;
        uint64_t succeeded = 0;
        for (unsigned i = 0; i < iterations; ++i) {
            auto& input = inputs[i % variants];
            RetainPtr request = adoptNS([[AVFoundationPlayerBenchKeyLoadingRequest alloc] init]);
            RetainPtr urlRequest = adoptNS([[AVFoundationPlayerBenchKeyURLRequest alloc] init]);
            RetainPtr url = adoptNS([[AVFoundationPlayerBenchKeyURL alloc] init]);
            [url setText:input.keyURI.createNSString().get()];
            [urlRequest setURL:url.get()];
            [request setRequest:urlRequest.get()];
            [loaderDelegate resourceLoader:resourceLoader shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)request.get()];
            drainTasks();

            RefPtr session = cdm->createSession(sessionClient);
            if (!session)
                break;
            String destinationURL;
            unsigned short errorCode = 99;
            uint32_t systemCode = 99;
            succeeded += !!session->generateKeyRequest("video/mp4"_s, input.initData.get(), destinationURL, errorCode, systemCode);
            session->releaseKeys();
        }
        EXPECT_EQ(succeeded, static_cast<uint64_t>(iterations));
        EXPECT_EQ(keyBenchCalls, static_cast<uint64_t>(iterations));
        Digest digest;
        digest.add(iterations);
        digest.add(succeeded);
        digest.add(keyBenchCalls);
        digest.add(keyBenchDigest);
        return { digest.value(), iterations };
    });
    m_holdsTasks = false;
    cdm->setClient(nullptr);
    keyBenchMediaPlayer = nullptr;
}

#endif

// NotifyMediaPlayer reaches notifyMediaPlayer(CharacteristicChanged) synchronously: setHasAudioForTesting with a value
// other than the cached one calls characteristicsChanged(), which notifies the media player and so the client, with no
// wait for AVFoundation. Each pass makes iterations toggles, so the client counts exactly that many notifications.
void AVFoundationPlayerBenchClient::notifyMediaPlayer()
{
    RefPtr engine = loadAndWait();
    ASSERT_TRUE(engine);
    RefPtr objcEngine = dynamicDowncast<WebCore::MediaPlayerPrivateAVFoundationObjC>(*engine);
    ASSERT_TRUE(objcEngine);

    constexpr unsigned iterations = 100000;
    bool initialHasAudio = engine->hasAudio();
    runShape("NotifyMediaPlayer"_s, expectedNotifyMediaPlayer, 350, [&] -> ShapeResult {
        uint64_t before = m_characteristicChanges;
        for (unsigned i = 0; i < iterations; ++i)
            objcEngine->setHasAudioForTesting(initialHasAudio ? (i & 1) : !(i & 1));
        uint64_t notified = m_characteristicChanges - before;
        EXPECT_EQ(notified, static_cast<uint64_t>(iterations));
        Digest digest;
        digest.add(iterations);
        digest.add(notified);
        digest.add(static_cast<uint64_t>(engine->hasAudio()));
        return { digest.value(), iterations };
    });
}

// MIMETypeCache asks the AVFoundation engine whether it supports a type and its codecs through MediaPlayer::supportsType,
// which reaches the engine's MIME type cache, with a few types that repeat so the cache's answers are the cost.
void AVFoundationPlayerBenchClient::mimeTypeCache()
{
    constexpr unsigned iterations = 320000;
    // MediaPlayer::supportsType compares each container type with the common application/octet-stream atom.
    WebCore::initializeCommonAtomStrings();
    constexpr std::array<ASCIILiteral, 8> types {
        "video/mp4"_s,
        "video/mp4; codecs=\"avc1.42E01E, mp4a.40.2\""_s,
        "audio/mp4; codecs=\"mp4a.40.2\""_s,
        "video/quicktime"_s,
        "application/vnd.apple.mpegurl"_s,
        "video/mp4; codecs=\"avc1.64001F, mp4a.40.5\""_s,
        "audio/mpeg"_s,
        "video/x-unsupported-bench"_s
    };
    runShape("MIMETypeCache"_s, expectedMIMETypeCache, 10, [&] -> ShapeResult {
        Digest digest;
        uint64_t sink = 0;
        for (unsigned i = 0; i < iterations; ++i) {
            WebCore::MediaEngineSupportParameters parameters;
            parameters.type = WebCore::ContentType { String { types[i % types.size()] } };
            sink += static_cast<unsigned>(WebCore::MediaPlayer::supportsType(parameters, { .identifier = WebCore::MediaPlayerMediaEngineIdentifier::AVFoundation }));
        }
        digest.add(iterations);
        digest.add(sink);
        return { digest.value(), iterations };
    });
}

} // namespace TestWebKitAPI

#endif // USE(AVFOUNDATION)
