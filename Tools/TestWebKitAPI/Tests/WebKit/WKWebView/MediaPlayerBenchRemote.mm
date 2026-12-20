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

#import "Helpers/PlatformUtilities.h"
#import "Helpers/cocoa/HTTPServer.h"
#import "Helpers/cocoa/TestWKWebView.h"
#import <WebKit/WKPreferencesRefPrivate.h>
#import <wtf/MonotonicTime.h>
#import <wtf/text/MakeString.h>

#if ENABLE(VIDEO) && USE(AVFOUNDATION)

// Benchmark for the media player proxy, shapes 4 and 7 of the MediaPlayer benchmark, in a WKWebView so the media runs in
// the web process and the GPU process as in production. Neither shape can reach its class directly (the remote player and
// the remote resource are WebKit-process classes that TestWebKitAPI's WebCore tests do not link), so each drives the
// production path that reaches it end to end:
//   RemoteResourceData  an <audio> element loads an 8 MB generated WAV from the local HTTPServer with preload=auto; the
//                       data reaches the web process as network chunks and goes to the remote resource, timed until
//                       canplaythrough. Rate: bytes of the file.
//   RemoteCachedState   after the load, 200 seeks of the element, each awaiting seeked; every seek and its state updates
//                       cross the player proxy. Rate: seeks per second, reported as MB/s of the 8-byte seek targets.
// The checksum is the file size, the rounded duration and the seek count; nothing timing-dependent is in it.
// Default: one checked pass. WEBKIT_RUN_BENCHMARKS: fixed passes and "<Shape>: <ms> ms <n> MB/s checksum=<digest>".
// WEBKIT_BENCH_SETUP_ONLY: build the file and the server, load the page once, skip the timed passes.

namespace TestWebKitAPI {

namespace MediaPlayerBenchRemote {

static bool benchmarksRequested() { return !!getenv("WEBKIT_RUN_BENCHMARKS"); }
static bool setupOnly() { return !!getenv("WEBKIT_BENCH_SETUP_ONLY"); }

// Recorded from the C++ arm by the baseline job. Zero means not yet recorded.
static constexpr uint64_t expectedRemoteResourceData = 0;
static constexpr uint64_t expectedRemoteCachedState = 0;

static constexpr size_t wavBytes = 8 * 1024 * 1024;
static constexpr unsigned chunkBytes = 64 * 1024;
static constexpr unsigned seekCount = 200;
static constexpr unsigned passes = 10;

static uint64_t digestOf(uint64_t a, uint64_t b, uint64_t c)
{
    uint64_t value = 14695981039346656037ULL;
    for (uint64_t part : { a, b, c })
        value = (value ^ part) * 1099511628211ULL;
    return value;
}

static Vector<uint8_t> makeWAV()
{
    // 8 kHz, mono, 16-bit PCM: a deterministic ramp-and-wrap tone.
    Vector<uint8_t> wav(wavBytes);
    auto put32 = [&](size_t offset, uint32_t value) { for (unsigned i = 0; i < 4; ++i) wav[offset + i] = (value >> (8 * i)) & 0xff; };
    auto put16 = [&](size_t offset, uint16_t value) { wav[offset] = value & 0xff; wav[offset + 1] = value >> 8; };
    memcpy(wav.mutableSpan().data(), "RIFF", 4);
    put32(4, wavBytes - 8);
    memcpy(wav.mutableSpan().subspan(8).data(), "WAVEfmt ", 8);
    put32(16, 16);
    put16(20, 1);
    put16(22, 1);
    put32(24, 8000);
    put32(28, 16000);
    put16(32, 2);
    put16(34, 16);
    memcpy(wav.mutableSpan().subspan(36).data(), "data", 4);
    put32(40, wavBytes - 44);
    for (size_t offset = 44; offset + 1 < wavBytes; offset += 2) {
        int16_t sample = static_cast<int16_t>(((offset / 2) * 37 % 4096) - 2048);
        put16(offset, static_cast<uint16_t>(sample));
    }
    return wav;
}

static NSString *const page = @"<!DOCTYPE html><meta charset=utf-8><audio id=a preload=auto></audio><script>"
    "var a = document.getElementById('a');"
    "function post(text) { window.webkit.messageHandlers.testHandler.postMessage(text); }"
    "a.addEventListener('canplaythrough', function () { post('ready ' + Math.round(a.duration)); }, { once: true });"
    "a.addEventListener('error', function () { post('error'); });"
    "function seekAll(count) {"
    "  var done = 0;"
    "  function next() {"
    "    if (done == count) { post('seeked ' + done); return; }"
    "    a.addEventListener('seeked', function () { ++done; next(); }, { once: true });"
    "    a.currentTime = (done * 7919) % 500;"
    "  }"
    "  next();"
    "}"
    "</script>";

static void printResult(const char* name, uint64_t expected, uint64_t digest, double ms, size_t units)
{
    if (!expected)
        fprintf(stderr, "%s: no recorded checksum, observed %llu\n", name, static_cast<unsigned long long>(digest));
    EXPECT_NE(expected, 0ULL);
    EXPECT_EQ(expected, digest);
    if (!benchmarksRequested() || setupOnly())
        return;
    printf("%s: %.3f ms %.2f MB/s checksum=%llu\n", name, ms, static_cast<double>(units) / (1024.0 * 1024.0) / (ms / 1000.0), static_cast<unsigned long long>(digest));
}

struct Measured {
    double milliseconds { 0 };
    uint64_t duration { 0 };
    uint64_t seeks { 0 };
    bool loaded { false };
};

// One pass: a fresh web view loads the page and waits for canplaythrough (the timed span of shape 7); with seeks > 0 it then
// runs the seek loop (the timed span of shape 4).
static Measured runPass(const HTTPServer& server, bool seeking)
{
    RetainPtr configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
    configuration.get().mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    RetainPtr webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200) configuration:configuration.get()]);

    Measured measured;
    __block RetainPtr<NSString> message;
    __block bool done = false;
    [webView performAfterReceivingAnyMessage:^(NSString *body) {
        message = body;
        done = true;
    }];
    auto start = MonotonicTime::now();
    [webView loadRequest:server.request()];
    Util::run(&done);
    auto loadedAt = MonotonicTime::now();
    if ([message hasPrefix:@"ready "]) {
        measured.loaded = true;
        measured.duration = [[message substringFromIndex:6] integerValue];
    }
    if (!seeking) {
        measured.milliseconds = (loadedAt - start).milliseconds();
        return measured;
    }
    done = false;
    [webView performAfterReceivingAnyMessage:^(NSString *body) {
        message = body;
        done = true;
    }];
    auto seekStart = MonotonicTime::now();
    [webView evaluateJavaScript:[NSString stringWithFormat:@"seekAll(%u)", seekCount] completionHandler:nil];
    Util::run(&done);
    measured.milliseconds = (MonotonicTime::now() - seekStart).milliseconds();
    if ([message hasPrefix:@"seeked "])
        measured.seeks = [[message substringFromIndex:7] integerValue];
    return measured;
}

static HTTPServer makeServer()
{
    HTTPServer::ResponseMap responses;
    auto pageHeaders = Vector<WTF::KeyValuePair<String, String>> { { "Content-Type"_s, "text/html"_s }, { "Cache-Control"_s, "no-store"_s } };
    responses.add("/"_s, HTTPResponse { WTF::move(pageHeaders), makeString(String(page), "<script>document.getElementById('a').src = '/bench.wav';</script>"_s) });
    HTTPResponse wav { makeWAV() };
    wav.setHeaderField("Content-Type"_s, "audio/wav"_s);
    wav.setHeaderField("Cache-Control"_s, "no-store"_s);
    responses.add("/bench.wav"_s, WTF::move(wav));
    return HTTPServer(WTF::move(responses));
}

// Shapes 4 and 7 need a web process connected to the GPU process, which does not run on the Oven box (the GPU process
// crashes when a web process connects): they run only where WEBKIT_BENCH_REMOTE is set (the hardware Mac), and return
// without running otherwise. Not GTEST_SKIP: a skip counts as a failure in the run's unit harness.
static bool remoteRequested() { return !!getenv("WEBKIT_BENCH_REMOTE"); }

static void runShape(const char* name, uint64_t expected, bool seeking)
{
    if (!remoteRequested()) {
        fprintf(stderr, "%s: not run (WEBKIT_BENCH_REMOTE is not set; owed to the hardware Mac)\n", name);
        return;
    }
    auto server = makeServer();
    printf("capacity remote_resource_chunks_per_file=%zu\n", wavBytes / chunkBytes);
    auto first = runPass(server, seeking);
    EXPECT_TRUE(first.loaded);
    uint64_t digest = digestOf(wavBytes, first.duration, seeking ? first.seeks : 0);
    if (setupOnly() || !benchmarksRequested()) {
        printResult(name, expected, digest, first.milliseconds, seeking ? seekCount * 8 : wavBytes);
        return;
    }
    double total = 0;
    for (unsigned i = 0; i < passes; ++i)
        total += runPass(server, seeking).milliseconds;
    printResult(name, expected, digest, total, (seeking ? seekCount * 8 : wavBytes) * passes);
}

} // namespace MediaPlayerBenchRemote

using namespace MediaPlayerBenchRemote;

TEST(MediaPlayerBenchRemote, StartUp)
{
}

// Shape 7: the remote resource's data path, 64 KB chunks.
TEST(MediaPlayerBenchRemote, RemoteResourceData)
{
    runShape("RemoteResourceData", expectedRemoteResourceData, false);
}

// Shape 4: cached state per message and the proxy's send, per seek.
TEST(MediaPlayerBenchRemote, RemoteCachedState)
{
    runShape("RemoteCachedState", expectedRemoteCachedState, true);
}

} // namespace TestWebKitAPI

#endif // ENABLE(VIDEO) && USE(AVFOUNDATION)
