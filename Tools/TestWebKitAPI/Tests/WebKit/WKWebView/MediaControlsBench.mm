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

#import "config.h"

#if PLATFORM(MAC) && ENABLE(GPU_PROCESS) && ENABLE(MEDIA_SESSION)

#import "Helpers/PlatformUtilities.h"
#import "Helpers/Test.h"
#import "Helpers/cocoa/TestWKWebView.h"
#import "Helpers/cocoa/WKWebViewConfigurationExtras.h"
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <WebKit/WKWebViewPrivateForTesting.h>
#import <WebKit/WKWebsiteDataStorePrivate.h>
#import <cmath>
#import <cstdio>
#import <cstdlib>
#import <wtf/HexNumber.h>
#import <wtf/MonotonicTime.h>
#import <wtf/NeverDestroyed.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/cocoa/SpanCocoa.h>
#import <wtf/text/MakeString.h>

// The media controls' shapes: what a page's media session and its playback controls send between the web process, the GPU
// process and the UI process. Each TEST runs one pass and compares the digest of what the pass observed (final states and
// counts, never a timing or a count of messages that a timer can coalesce) with the value recorded below; with
// WEBKIT_RUN_BENCHMARKS=1 it repeats for at least a second and prints
//     <Shape>: <ms> ms <n> MB/s checksum=<digest>
// where n is the operations a pass performs per second, in millions: the rate of the operation, whose ratio between two
// arms is what counts. With WEBKIT_BENCH_SETUP_ONLY=1 as well, a TEST does everything but the timed passes and prints
// nothing. The page is loaded, its media is playing and the pass's script is called once, outside any timing.
//
//  * NowPlayingUpdate: a page's metadata and position change through to the now playing manager. Each iteration sets
//    navigator.mediaSession.metadata and calls setPositionState() and yields to the event loop, so that the web process's
//    manager sends its update (MediaSessionManagerCocoa::updateNowPlayingInfo, which coalesces the changes of one task)
//    to the GPU process's NowPlayingManager. A pass ends with a round trip to the GPU process, which answers after the
//    updates: whether its arbiter has the page's element as the active now playing session and as the remote command
//    target (Internals.elementIsActiveNowPlayingSessionInGPUProcess() and elementIsRemoteCommandTargetInGPUProcess()). The
//    digest also has the web process's own manager's state (Internals.nowPlayingState and nowPlayingMetadata) and the UI
//    process's _hasActiveNowPlayingSession. What the GPU process's NowPlayingManager holds (the title, the duration and
//    the position it was sent) has no getter in the GPU process, the UI process or the web process, so it is not read:
//    the digest covers what the web process sent only as far as the web process's manager's own state and the arbiter's
//    election show.
//  * RemoteCommandDispatch: the system's remote commands through the GPU process's NowPlayingManager and its listener to
//    the page's action handlers, with Internals.postSystemRemoteControlCommand() injecting them where the system's
//    would arrive. Each round posts play, pause, stop, toggleplaypause, seektoplaybackposition, beginscrubbing and
//    endscrubbing (in odd rounds beginscrubbing comes before seektoplaybackposition, so that its fastSeek is set); the
//    page has handlers for play, pause, stop and seekto, which run five times a round (toggleplaypause is a pause while
//    the element plays). Each call appends name, seekTime, fastSeek and whether the element is paused to an array, and
//    the digest is of that ordered array. Internals falls back to the web process's own manager when the GPU process
//    does not take a command, so the fixture requires a GPU process, and the digest has the arbiter's answer on whether
//    the element is the remote command target. Left out: BeginSeekingBackward, EndSeekingBackward, BeginSeekingForward and
//    EndSeekingForward, which MediaElementSession asserts on when the page has action handlers (and ignores in a Release
//    build), and SkipForward, SkipBackward, NextTrack and PreviousTrack, which the bench does not post.
//  * PlaybackModelTimeUpdate: the playback session model's fan-out on timeupdate: PlaybackSessionModelMediaElement
//    sends the new time to its client, and PlaybackSessionManager sends it on to the UI process's PlaybackSessionManagerProxy.
//    The model of a page on macOS has one client, the controls manager's; the events are the page's own, dispatched by script.
//  * ContextUpdate: the UI process's playback session context applying a batch of the model's messages: durationchange,
//    ratechange, volumechange, progress, timeupdate and canplay in turn, so that the model sends the time, rate, duration,
//    buffered time, mute and volume messages.
//  * The two playback shapes end their batch with a change of the element's wireless playback state, the one thing the UI
//    process keeps of the batch that a script decides and that a getter reads (_wirelessVideoPlaybackDisabled): after the
//    reply, which the UI process gets after the model's messages, the digest has that state set, and then, after the
//    script puts it back outside the timing, the state cleared. It also has _hasActiveVideoForControlsManager and
//    _maximumSeekableTime, which a file's seekable range makes a constant. The UI process has no getter for the time,
//    rate, duration, volume or mute that the messages carry, so those are not read; the digest has the volume, rate and
//    mute that the web process has for the element, which the fixture sets and the events do not change.
//  * AutoplayCheck: MediaElementSession's permission to play on a page of 25 audio and 25 video elements, in a web view
//    that requires a user gesture for all media: every play() with no gesture is refused with NotAllowedError, except
//    that of the five audio elements that are muted, which are allowed (and are paused again after the pass).

namespace TestWebKitAPI {

namespace MediaControlsBench {

// The digest of what one pass observed, recorded from the C++ (ISLAND_BASE) build. EXPECT_EQ prints the digest it
// computed as checksum=<hex>.
struct RecordedChecksums {
    uint64_t nowPlayingUpdate;
    uint64_t remoteCommandDispatch;
    uint64_t playbackModelTimeUpdate;
    uint64_t contextUpdate;
    uint64_t autoplayCheck;
};
static constexpr RecordedChecksums recordedChecksums { 0xe7f19aee24099780ull, 0xbcddf47b9452d35aull, 0xc8854694215c48b6ull, 0x02ca9317093d6e59ull, 0x7ec235d95ea6cd9eull };

static constexpr unsigned nowPlayingUpdateIterations = 2000;
static constexpr unsigned remoteCommandRounds = 100;
static constexpr unsigned remoteCommandsPerRound = 7;
static constexpr unsigned remoteHandlerCallsPerRound = 5;
static constexpr unsigned timeUpdateEvents = 20000;
static constexpr unsigned contextUpdateRounds = 4000;
static constexpr unsigned contextUpdateEventsPerRound = 6;
static constexpr unsigned autoplayRounds = 400;
static constexpr unsigned autoplayElements = 50;
static constexpr unsigned autoplayMutedElements = 5;

struct PassResult {
    double milliseconds { 0 };
    double operations { 0 };
    uint64_t digest { 0 };
};

static bool environmentFlag(const char* name)
{
    auto* value = getenv(name);
    return value && *value && *value != '0';
}

// FNV-1a over the bytes of what a pass observed.
class Digest {
public:
    void add(NSString *string)
    {
        for (uint8_t byte : span([string dataUsingEncoding:NSUTF8StringEncoding]))
            m_value = (m_value ^ byte) * 0x100000001b3ull;
        m_value = (m_value ^ 0x3b) * 0x100000001b3ull;
    }
    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ull };
};

static String& lastObservation()
{
    static NeverDestroyed<String> observation;
    return observation.get();
}

// Calls an asynchronous function body, a string result back, and with its arguments' values as variables.
static NSString *callScript(TestWKWebView *webView, NSString *script, NSDictionary *arguments = @{ })
{
    NSError *error = nil;
    id result = [webView objectByCallingAsyncFunction:script withArguments:arguments error:&error];
    EXPECT_NULL(error);
    if (error)
        SAFE_PRINTF("script failed: %s\n", makeUTF8CString(String { (NSString *)(error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription) }));
    return [result isKindOfClass:NSString.class] ? (NSString *)result : @"";
}

static NSString *evaluateScript(TestWKWebView *webView, NSString *script)
{
    id result = [webView objectByEvaluatingJavaScript:script];
    return [result isKindOfClass:NSString.class] ? (NSString *)result : @"";
}

static String hexString(uint64_t value)
{
    return makeString(WTF::hex(value, 16, WTF::Lowercase));
}

// A page with an audio element playing test media, as the now playing session of a web process whose GPU process
// registers it with the system, and with the web process's Internals.
class NowPlayingFixture {
public:
    NowPlayingFixture()
    {
        m_configuration = [WKWebViewConfiguration _test_configurationWithTestPlugInClassName:@"WebProcessPlugInWithInternals" configureJSCForTesting:YES];
        [m_configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
        [m_configuration _setAllowTestOnlyIPC:YES];
        [m_configuration setMediaTypesRequiringUserActionForPlayback:WKAudiovisualMediaTypeNone];
        [m_configuration preferences]._mediaSessionEnabled = YES;
        // A page in a non-persistent data store has no metadata in its now playing info.
        [m_configuration preferences]._allowPrivacySensitiveOperationsInNonPersistentDataStores = YES;
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:m_configuration.get() addToWindow:YES]);
        [m_webView synchronouslyLoadTestPageNamed:@"media-remote"];

        NSString *ready = callScript(m_webView.get(), @"const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));"
            "const element = document.getElementsByTagName('audio')[0];"
            "element.loop = true; element.src = 'video-with-audio.mp4';"
            "const canPlayThrough = new Promise(resolve => element.addEventListener('canplaythrough', () => resolve(true), { once: true }));"
            "element.load();"
            "if (!await Promise.race([canPlayThrough, sleep(20000).then(() => false)])) return 'no canplaythrough: readyState ' + element.readyState + ', networkState ' + element.networkState + ', error ' + (element.error ? element.error.code : 'none');"
            "if (!await Promise.race([element.play().then(() => true), sleep(20000).then(() => false)])) return 'play did not settle';"
            "let registered = false;"
            "for (let i = 0; i < 1000 && !registered; ++i) {"
            "    registered = internals.nowPlayingState.registeredAsNowPlayingApplication;"
            "    if (!registered) await sleep(10);"
            "}"
            "window.mediaElement = element;"
            "return registered ? 'ready' : 'not registered';");
        EXPECT_WK_STREQ(ready, "ready");
        // The element plays in the GPU process; Internals posts a remote command to the web process's own manager when
        // the GPU process does not take it, which a missing GPU process would turn into a pass of a different path.
        EXPECT_NE(static_cast<int>([m_webView _gpuProcessIdentifier]), 0);
    }

    TestWKWebView *webView() const { return m_webView.get(); }

private:
    RetainPtr<WKWebViewConfiguration> m_configuration;
    RetainPtr<TestWKWebView> m_webView;
};

static PassResult runNowPlayingUpdatePass(NowPlayingFixture& fixture)
{
    // Each iteration's changes are one task's, and the update that follows them is another's. The web process's manager
    // has applied the last one when its state has the last title, and the question to the GPU process, on the connection
    // that carried the updates, is answered after them. The limit of 30 seconds is for a lost answer.
    MonotonicTime start = MonotonicTime::now();
    RetainPtr<NSString> observed = callScript(fixture.webView(), @"const session = navigator.mediaSession;"
        "const channel = new MessageChannel(); let wake;"
        "channel.port1.onmessage = () => wake();"
        "const yieldTask = () => new Promise(resolve => { wake = resolve; channel.port2.postMessage(0); });"
        "for (let i = 0; i < count; ++i) {"
        "    session.metadata = new MediaMetadata({ title: 'Title ' + i, artist: 'Artist ' + (i & 7), album: 'Album ' + (i & 3) });"
        "    session.setPositionState({ duration: 100 + (i & 15), position: i & 31, playbackRate: 1 });"
        "    await yieldTask();"
        "}"
        "const last = 'Title ' + (count - 1);"
        "for (let i = 0; i < 20000 && internals.nowPlayingState.title !== last; ++i) await yieldTask();"
        "const element = window.mediaElement;"
        "const gpu = await Promise.race([Promise.all([internals.elementIsActiveNowPlayingSessionInGPUProcess(element), internals.elementIsRemoteCommandTargetInGPUProcess(element)]),"
        "    new Promise(resolve => setTimeout(() => resolve(['no answer', 'no answer']), 30000))]);"
        "const state = internals.nowPlayingState; const metadata = internals.nowPlayingMetadata;"
        "return [state.title, state.duration, state.hasActiveSession, state.registeredAsNowPlayingApplication, metadata ? [metadata.title, metadata.artist, metadata.album].join('/') : 'none',"
        "    'GPU process active session ' + gpu[0], 'GPU process remote command target ' + gpu[1]].join('|');",
        @{ @"count": @(nowPlayingUpdateIterations) });
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.operations = nowPlayingUpdateIterations;

    observed = [NSString stringWithFormat:@"%@|UI process active now playing session %d", observed.get(), [fixture.webView() _hasActiveNowPlayingSession]];
    lastObservation() = String { observed.get() };
    Digest digest;
    digest.add(@"NowPlayingUpdate");
    digest.add(observed.get());
    result.digest = digest.value();
    return result;
}

static PassResult runRemoteCommandDispatchPass(NowPlayingFixture& fixture)
{
    // The handlers record what reaches them, in order; a pass ends when the last of the expected calls has, with 30 seconds
    // as the limit of a lost command. The commands go through one connection, so their order is the page's.
    MonotonicTime start = MonotonicTime::now();
    RetainPtr<NSString> observed = callScript(fixture.webView(), @"const calls = []; let finish;"
        "const expected = rounds * handlerCalls;"
        "const finished = new Promise(resolve => finish = resolve);"
        "const element = window.mediaElement;"
        "for (const name of ['play', 'pause', 'stop', 'seekto'])"
        "    navigator.mediaSession.setActionHandler(name, details => {"
        "        calls.push([name, details.seekTime, details.fastSeek, element.paused].map(String).join(':'));"
        "        if (calls.length === expected) finish(true);"
        "    });"
        "const post = (command, argument) => internals.postSystemRemoteControlCommand(command, argument);"
        "for (let i = 0; i < rounds; ++i) {"
        "    for (const command of ['play', 'pause', 'stop', 'toggleplaypause']) post(command);"
        "    const seek = () => post('seektoplaybackposition', 2 + (i & 3));"
        "    if (i & 1) { post('beginscrubbing'); seek(); } else { seek(); post('beginscrubbing'); }"
        "    post('endscrubbing');"
        "}"
        "const arrived = await Promise.race([finished, new Promise(resolve => setTimeout(() => resolve(false), 30000))]);"
        "const target = await Promise.race([internals.elementIsRemoteCommandTargetInGPUProcess(element), new Promise(resolve => setTimeout(() => resolve('no answer'), 30000))]);"
        "return [arrived, calls.length, 'GPU process remote command target ' + target, calls.join(',')].join('|');",
        @{ @"rounds": @(remoteCommandRounds), @"handlerCalls": @(remoteHandlerCallsPerRound) });
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.operations = remoteCommandRounds * remoteCommandsPerRound;

    lastObservation() = String { observed.get() }.left(500);
    Digest digest;
    digest.add(@"RemoteCommandDispatch");
    digest.add(observed.get());
    result.digest = digest.value();
    return result;
}

// A web view whose page has a full-size video playing, which makes it the page's controls manager video, and so gives it
// a playback session model in the web process and a context in the UI process.
class PlaybackControlsFixture {
public:
    PlaybackControlsFixture()
    {
        m_configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
        [m_configuration setMediaTypesRequiringUserActionForPlayback:WKAudiovisualMediaTypeNone];
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 1600, 800) configuration:m_configuration.get() addToWindow:YES]);
        [m_webView loadTestPageNamed:@"full-size-autoplaying-video-with-audio"];
        for (unsigned i = 0; i < 2000 && ![m_webView _hasActiveVideoForControlsManager]; ++i)
            Util::runFor(10_ms);
        EXPECT_TRUE([m_webView _hasActiveVideoForControlsManager]);
        // The video goes on playing, so that it stays the controls manager video through any number of passes, and its
        // volume and rate are what the passes' digests have.
        EXPECT_WK_STREQ(evaluateScript(m_webView.get(), @"(() => { const video = document.getElementsByTagName('video')[0]; video.loop = true; video.volume = 0.25; video.playbackRate = 1.5; return 'configured'; })()"), "configured");
        // The state of the wireless playback the passes set and clear starts clear.
        EXPECT_WK_STREQ(evaluateScript(m_webView.get(), clearWirelessPlaybackDisabled()), "cleared");
        EXPECT_FALSE([m_webView _wirelessVideoPlaybackDisabled]);
    }

    TestWKWebView *webView() const { return m_webView.get(); }

    // A change of the page's wireless playback state: the attribute that disables it, and the event with which the video's
    // model sends the UI process the new state.
    static NSString *setWirelessPlaybackDisabled() { return @"video.setAttribute('x-webkit-wirelessvideoplaybackdisabled', ''); video.dispatchEvent(new Event('webkitcurrentplaybacktargetiswirelesschanged'));"; }
    static NSString *clearWirelessPlaybackDisabled() { return @"(() => { const video = document.getElementsByTagName('video')[0]; video.removeAttribute('x-webkit-wirelessvideoplaybackdisabled'); video.dispatchEvent(new Event('webkitcurrentplaybacktargetiswirelesschanged')); return 'cleared'; })()"; }

private:
    RetainPtr<WKWebViewConfiguration> m_configuration;
    RetainPtr<TestWKWebView> m_webView;
};

// Dispatches the page's own events at the video, whose model sends its client what each says, and ends with a change of
// the wireless playback state. The evaluation's reply goes to the UI process after every message it sent, so the time
// includes the UI process applying them, and the state it reads next is the one the batch ended with. The script
// that clears the state again is outside the timing.
static PassResult runPlaybackEventsPass(PlaybackControlsFixture& fixture, NSString *name, NSString *script, double operations)
{
    MonotonicTime start = MonotonicTime::now();
    RetainPtr<NSString> dispatched = evaluateScript(fixture.webView(), script);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.operations = operations;

    BOOL disabledAfterBatch = [fixture.webView() _wirelessVideoPlaybackDisabled];
    EXPECT_TRUE(disabledAfterBatch);
    EXPECT_WK_STREQ(evaluateScript(fixture.webView(), PlaybackControlsFixture::clearWirelessPlaybackDisabled()), "cleared");
    BOOL disabledAfterClearing = [fixture.webView() _wirelessVideoPlaybackDisabled];
    double maximumSeekableTime = [fixture.webView() _maximumSeekableTime];

    RetainPtr<NSString> observed = [NSString stringWithFormat:@"%@|controls manager video: %d|wireless playback disabled: %d, then %d|maximum seekable time: %@", dispatched.get(), [fixture.webView() _hasActiveVideoForControlsManager], disabledAfterBatch, disabledAfterClearing, std::isnan(maximumSeekableTime) ? @"none" : [NSString stringWithFormat:@"%.3f", maximumSeekableTime]];
    lastObservation() = String { observed.get() };
    Digest digest;
    digest.add(name);
    digest.add(observed.get());
    result.digest = digest.value();
    return result;
}

static PassResult runPlaybackModelTimeUpdatePass(PlaybackControlsFixture& fixture)
{
    return runPlaybackEventsPass(fixture, @"PlaybackModelTimeUpdate", [NSString stringWithFormat:@"(() => {"
        "const video = document.getElementsByTagName('video')[0]; const event = new Event('timeupdate');"
        "for (let i = 0; i < %u; ++i) video.dispatchEvent(event);"
        "%@"
        "return 'timeupdate x %u, loop ' + video.loop + ', volume ' + video.volume + ', rate ' + video.playbackRate + ', muted ' + video.muted + ', duration ' + (video.duration > 0);"
        "})()", timeUpdateEvents, PlaybackControlsFixture::setWirelessPlaybackDisabled(), timeUpdateEvents], timeUpdateEvents);
}

static PassResult runContextUpdatePass(PlaybackControlsFixture& fixture)
{
    return runPlaybackEventsPass(fixture, @"ContextUpdate", [NSString stringWithFormat:@"(() => {"
        "const video = document.getElementsByTagName('video')[0];"
        "const events = ['durationchange', 'ratechange', 'volumechange', 'progress', 'timeupdate', 'canplay'].map(type => new Event(type));"
        "for (let i = 0; i < %u; ++i) for (const event of events) video.dispatchEvent(event);"
        "%@"
        "return 'batches x %u, ' + events.length + ' events, loop ' + video.loop + ', volume ' + video.volume + ', rate ' + video.playbackRate + ', muted ' + video.muted + ', duration ' + (video.duration > 0);"
        "})()", contextUpdateRounds, PlaybackControlsFixture::setWirelessPlaybackDisabled(), contextUpdateRounds], contextUpdateRounds * contextUpdateEventsPerRound);
}

// A page of 25 audio and 25 video elements, with no source, in a web view that requires a user gesture for every kind
// of media, and a script run without one: play() consults MediaElementSession and is refused, except for the five audio
// elements that are muted, which it allows (an element with no source stays playing, with its promise pending).
class AutoplayFixture {
public:
    AutoplayFixture()
    {
        m_configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
        [m_configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
        [m_configuration setMediaTypesRequiringUserActionForPlayback:WKAudiovisualMediaTypeAll];
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:m_configuration.get() addToWindow:YES]);
        [m_webView synchronouslyLoadHTMLString:@"<!DOCTYPE html><meta charset=utf-8><body>"
            "<script>for (let i = 0; i < 25; ++i) {"
            "    const audio = document.createElement('audio'); audio.muted = i % 5 === 0;"
            "    document.body.appendChild(audio); document.body.appendChild(document.createElement('video'));"
            "}</script>"
            "</body>"];
    }

    TestWKWebView *webView() const { return m_webView.get(); }

private:
    RetainPtr<WKWebViewConfiguration> m_configuration;
    RetainPtr<TestWKWebView> m_webView;
};

static PassResult runAutoplayCheckPass(AutoplayFixture& fixture)
{
    // The script has no user gesture (an asynchronous function body would have one), and the refusals settle before it
    // ends, so the reply of the next evaluation has all of them. The allowed elements play until the script that follows
    // the timing pauses them, which settles their promises with AbortError.
    MonotonicTime start = MonotonicTime::now();
    evaluateScript(fixture.webView(), [NSString stringWithFormat:@"(() => {"
        "const elements = [...document.querySelectorAll('audio, video')];"
        "window.refusals = { count: 0, names: { } };"
        "const refused = error => { ++refusals.count; refusals.names[error.name] = (refusals.names[error.name] || 0) + 1; };"
        "for (let round = 0; round < %u; ++round) for (const element of elements) if (!element.muted) element.play().catch(refused);"
        "window.allowed = elements.filter(element => element.muted); window.aborts = { };"
        "for (const element of allowed) element.play().catch(error => aborts[error.name] = (aborts[error.name] || 0) + 1);"
        "return 'played';"
        "})()", autoplayRounds]);
    RetainPtr<NSString> observed = evaluateScript(fixture.webView(), @"(() => {"
        "const elements = [...document.querySelectorAll('audio, video')];"
        "return [elements.length, refusals.count, JSON.stringify(refusals.names), elements.filter(element => !element.paused).length, allowed.filter(element => !element.paused).length].join('|');"
        "})()");
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.operations = autoplayRounds * (autoplayElements - autoplayMutedElements) + autoplayMutedElements;

    // Pausing the allowed elements rejects their pending promises, in a task of each element's own, so the script waits
    // (for 10 seconds at most) until every promise has settled.
    RetainPtr<NSString> paused = callScript(fixture.webView(), @"for (const element of allowed) element.pause();"
        "const settled = () => Object.values(aborts).reduce((sum, count) => sum + count, 0);"
        "for (let i = 0; i < 1000 && settled() < allowed.length; ++i) await new Promise(resolve => setTimeout(resolve, 10));"
        "return [JSON.stringify(aborts), document.querySelectorAll('audio, video').length, [...document.querySelectorAll('audio, video')].filter(element => !element.paused).length].join('|');");
    observed = [NSString stringWithFormat:@"%@|paused again: %@", observed.get(), paused.get()];

    lastObservation() = String { observed.get() };
    Digest digest;
    digest.add(@"AutoplayCheck");
    digest.add(observed.get());
    result.digest = digest.value();
    return result;
}

template<typename Pass>
static void runShape(ASCIILiteral name, uint64_t expectedDigest, Pass&& pass)
{
    PassResult first = pass();
    EXPECT_EQ(first.digest, expectedDigest) << "checksum=" << hexString(first.digest) << " observed=" << lastObservation();

    if (!environmentFlag("WEBKIT_RUN_BENCHMARKS") || environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    double milliseconds = 0;
    double operations = 0;
    do {
        auto result = pass();
        EXPECT_EQ(result.digest, first.digest) << "observed=" << lastObservation();
        milliseconds += result.milliseconds;
        operations += result.operations;
    } while (milliseconds < 1000);
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", name, milliseconds, operations / (milliseconds * 1000), makeUTF8CString(hexString(first.digest)));
    fflush(stdout);
}

} // namespace MediaControlsBench

using namespace MediaControlsBench;

TEST(MediaControlsBench, StartUp)
{
}

TEST(MediaControlsBench, NowPlayingUpdate)
{
    NowPlayingFixture fixture;
    runShape("NowPlayingUpdate"_s, recordedChecksums.nowPlayingUpdate, [&] {
        return runNowPlayingUpdatePass(fixture);
    });
}

TEST(MediaControlsBench, RemoteCommandDispatch)
{
    NowPlayingFixture fixture;
    runShape("RemoteCommandDispatch"_s, recordedChecksums.remoteCommandDispatch, [&] {
        return runRemoteCommandDispatchPass(fixture);
    });
}

TEST(MediaControlsBench, PlaybackModelTimeUpdate)
{
    PlaybackControlsFixture fixture;
    runShape("PlaybackModelTimeUpdate"_s, recordedChecksums.playbackModelTimeUpdate, [&] {
        return runPlaybackModelTimeUpdatePass(fixture);
    });
}

TEST(MediaControlsBench, ContextUpdate)
{
    PlaybackControlsFixture fixture;
    runShape("ContextUpdate"_s, recordedChecksums.contextUpdate, [&] {
        return runContextUpdatePass(fixture);
    });
}

TEST(MediaControlsBench, AutoplayCheck)
{
    AutoplayFixture fixture;
    runShape("AutoplayCheck"_s, recordedChecksums.autoplayCheck, [&] {
        return runAutoplayCheckPass(fixture);
    });
}

} // namespace TestWebKitAPI

#endif // PLATFORM(MAC) && ENABLE(GPU_PROCESS) && ENABLE(MEDIA_SESSION)
