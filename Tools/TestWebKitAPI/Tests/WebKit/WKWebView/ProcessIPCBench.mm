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

#import "Helpers/PlatformUtilities.h"
#import "Helpers/Test.h"
#import "Helpers/cocoa/HTTPServer.h"
#import "Helpers/cocoa/ProcessTerminationTestUtilities.h"
#import "Helpers/cocoa/TestNavigationDelegate.h"
#import "Helpers/cocoa/TestWKWebView.h"
#import "ProcessIPCBenchPage.h"
#import <WebKit/WKContextPrivate.h>
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKProcessPoolPrivate.h>
#import <WebKit/WKUIDelegatePrivate.h>
#import <WebKit/WKUserContentController.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <WebKit/WKWebsiteDataStorePrivate.h>
#import <WebKit/_WKFeature.h>
#import <cstdio>
#import <cstdlib>
#import <signal.h>
#import <wtf/HexNumber.h>
#import <wtf/MonotonicTime.h>
#import <wtf/NeverDestroyed.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/cocoa/SpanCocoa.h>
#import <wtf/text/MakeString.h>
#import <wtf/text/StringToIntegerConversion.h>

// Measures the messages between the UI process, the web process and the GPU process, and the processes' lifecycle,
// through WebKit's API and the web platform alone (the IPC testing API is compiled out of Release builds). Each shape
// runs one pass and checks its digest; with WEBKIT_RUN_BENCHMARKS=1 it runs the pass repeatedly and prints the time of
// the calls that cross a process boundary and the megabytes the pass moves per second.
//
//  * UI process to web process: evaluateJavaScript and callAsyncJavaScript, asynchronous messages with a reply, many
//    in flight at once (small) and with 256 KB of script argument and result each (large).
//  * Web process to UI process: a script message handler with a reply (asynchronous, with a reply), and confirm and
//    prompt through the UI delegate (synchronous), small and large.
//  * Web process to GPU process: a 2D canvas, whose drawing is a stream of messages (small calls, and 4 MB image
//    writes) and whose reads are synchronous messages (one pixel, and 4 MB).
//    A shape that switches between two canvases and writes images over the stream buffer's size (the stream server's
//    destination lookup and its out-of-stream messages), and the stream shapes on four web views at once (four stream
//    work queues in the one GPU process).
//  * Web process to network process: a page on a local HTTP server fetching 256 subresources at once, in a persistent
//    session (the loads an ephemeral session does not track).
//  * The lifecycle: a web process launched with its pool and exited with it, a web process killed and relaunched, and a
//    GPU process launched through a page's canvas and terminated.

@interface ProcessIPCBenchDelegate : NSObject <WKUIDelegate, WKScriptMessageHandlerWithReply>
@end

@implementation ProcessIPCBenchDelegate
- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL result))completionHandler
{
    completionHandler(!(message.length % 2));
}

- (void)webView:(WKWebView *)webView runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)defaultText initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString *result))completionHandler
{
    completionHandler(defaultText);
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id reply, NSString *errorMessage))replyHandler
{
    if ([message.body isKindOfClass:NSNumber.class])
        replyHandler(@([message.body integerValue] + 1), nil);
    else
        replyHandler(message.body, nil);
}
@end

namespace TestWebKitAPI {

using namespace ProcessIPCBenchInputs;

namespace ProcessIPCBench {

enum class Kind : uint8_t {
    Page, // the page's script runs the pass (bench.run)
    UIToWebSmall,
    UIToWebLarge,
    UIToWebManyConnections, // the small messages spread over several web views, each with its own process and connection
    PageFromServer, // the page's script runs the pass, in a page served from the local server (a secure context)
    LaunchTerminate,
    WebProcessRelaunch,
    GPUProcessRelaunch,
    NetworkSubresourceLoad,
    PageFourQueues, // the page's script runs the pass on four web views at once, each in its own pool and sharing the one GPU process
};

struct Shape {
    ASCIILiteral name;
    Kind kind;
    unsigned iterations; // passes in the timed run, chosen so that a shape runs for about a second
    uint64_t expectedChecksum;
};

struct PassResult {
    double milliseconds { 0 };
    double bytes { 0 };
    String checksum;
};

static constexpr unsigned smallCount = 1000;
static constexpr unsigned largeCount = 32;
static constexpr size_t largeLength = 256 * 1024;

static bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string(value) != "0";
}

// FNV-1a over the bytes of what a pass observed.
class Digest {
public:
    void add(std::span<const uint8_t> bytes)
    {
        for (auto byte : bytes)
            m_value = (m_value ^ byte) * 0x100000001b3ull;
    }
    void add(NSString *string) { add(span([string dataUsingEncoding:NSUTF8StringEncoding])); }
    void add(uint64_t number) { add([NSString stringWithFormat:@"%llu;", number]); }
    String hexString() const { return makeString(WTF::hex(m_value, 16, WTF::Lowercase)); }

private:
    uint64_t m_value { 0xcbf29ce484222325ull };
};

static RetainPtr<NSString> largeText(unsigned index)
{
    static NeverDestroyed<RetainPtr<NSString>> source = [] {
        RetainPtr<NSMutableString> text = adoptNS([[NSMutableString alloc] initWithCapacity:largeLength]);
        uint32_t state = 0x5eed;
        for (size_t i = 0; i < largeLength; ++i) {
            state = state * 1664525 + 1013904223;
            [text appendFormat:@"%c", static_cast<char>('a' + (state >> 8) % 26)];
        }
        return RetainPtr<NSString> { text };
    }();
    NSUInteger offset = (index * 7919) % largeLength;
    return [[source.get() substringFromIndex:offset] stringByAppendingString:[source.get() substringToIndex:offset]];
}

static void enableFeature(WKWebViewConfiguration *configuration, NSString *key)
{
    for (_WKFeature *feature in [WKPreferences _features]) {
        if ([feature.key isEqualToString:key])
            [configuration.preferences _setEnabled:YES forFeature:feature];
    }
}

enum class FixturePage : uint8_t { Blank, Bench, BenchFromServer };
enum class FixtureDataStore : bool { NonPersistent, Persistent };

// A web view with its own process pool and a non-persistent data store (or the default, persistent one), the delegate
// that answers the page's messages, and, for the page's shapes, the page.
class Fixture {
public:
    explicit Fixture(FixturePage page, FixtureDataStore dataStore = FixtureDataStore::NonPersistent, const HTTPServer* server = nullptr)
        : m_server(server)
        , m_delegate(adoptNS([[ProcessIPCBenchDelegate alloc] init]))
        , m_pool(adoptNS([[WKProcessPool alloc] init]))
        , m_configuration(adoptNS([[WKWebViewConfiguration alloc] init]))
        , m_page(page)
    {
        [m_configuration setProcessPool:m_pool.get()];
        [m_configuration setWebsiteDataStore:dataStore == FixtureDataStore::Persistent ? [WKWebsiteDataStore defaultDataStore] : [WKWebsiteDataStore nonPersistentDataStore]];
        enableFeature(m_configuration.get(), @"UseGPUProcessForCanvasRenderingEnabled");
        [[m_configuration userContentController] addScriptMessageHandlerWithReply:m_delegate.get() contentWorld:WKContentWorld.pageWorld name:@"bench"];
        openPage();
    }

    TestWKWebView *webView() const { return m_webView.get(); }
    WKProcessPool *pool() const { return m_pool.get(); }

    // The page's reply to `bench.<call>`: { ms, bytes, checksum }, or nil with the error printed.
    NSDictionary *call(NSString *script, NSDictionary *arguments)
    {
        NSError *error = nil;
        id result = [m_webView objectByCallingAsyncFunction:script withArguments:arguments error:&error];
        EXPECT_NULL(error);
        if (error)
            SAFE_PRINTF("script failed: %s\n", makeUTF8CString(String { (NSString *)(error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription) }));
        return [result isKindOfClass:NSDictionary.class] ? (NSDictionary *)result : nil;
    }

private:
    void openPage()
    {
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:m_configuration.get()]);
        [m_webView setUIDelegate:m_delegate.get()];
        if (m_page == FixturePage::Bench)
            [m_webView synchronouslyLoadHTMLString:makeString("<!DOCTYPE html><meta charset=utf-8><script>"_s, pageScript, "</script>"_s).createNSString().get()];
        else if (m_page == FixturePage::BenchFromServer)
            [m_webView synchronouslyLoadRequest:m_server->request()];
        else
            [m_webView synchronouslyLoadHTMLString:@"<!DOCTYPE html><p>process IPC bench</p>"];
    }

    const HTTPServer* m_server { nullptr };
    RetainPtr<ProcessIPCBenchDelegate> m_delegate;
    RetainPtr<WKProcessPool> m_pool;
    RetainPtr<WKWebViewConfiguration> m_configuration;
    RetainPtr<TestWKWebView> m_webView;
    FixturePage m_page { FixturePage::Blank };
};

static bool waitForExit(pid_t pid)
{
    for (unsigned i = 0; i < 2000 && processStillRunning(pid); ++i)
        Util::runFor(5_ms);
    return !processStillRunning(pid);
}

static PassResult runPagePass(Fixture& fixture, const Shape& shape, unsigned pass)
{
    PassResult result;
    NSDictionary *reply = fixture.call(@"return await bench.run(name, pass)", @{ @"name": @(shape.name.characters()), @"pass": @(pass) });
    EXPECT_NOT_NULL(reply);
    if (!reply)
        return result;
    result.milliseconds = [reply[@"ms"] doubleValue];
    result.bytes = [reply[@"bytes"] doubleValue];
    result.checksum = String { (NSString *)reply[@"checksum"] };
    return result;
}

// Many evaluations in flight at once, completed in the UI process's run loop.
static PassResult runUIToWebPass(Fixture& fixture, const Shape& shape, bool large)
{
    unsigned count = large ? largeCount : smallCount;
    RetainPtr inputs = adoptNS([[NSMutableArray alloc] init]);
    if (large) {
        for (unsigned i = 0; i < count; ++i)
            [inputs addObject:largeText(i).get()];
    }
    RetainPtr results = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < count; ++i)
        [results addObject:NSNull.null];

    __block unsigned remaining = count;
    __block bool done = false;
    auto finish = ^(unsigned index, id value, NSError *error) {
        EXPECT_NULL(error);
        if (value)
            [results replaceObjectAtIndex:index withObject:value];
        if (!--remaining)
            done = true;
    };

    MonotonicTime start = MonotonicTime::now();
    for (unsigned i = 0; i < count; ++i) {
        if (large) {
            [fixture.webView() callAsyncJavaScript:@"return a" arguments:@{ @"a": [inputs objectAtIndex:i] } inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) {
                finish(i, value, error);
            }];
        } else {
            [fixture.webView() evaluateJavaScript:[NSString stringWithFormat:@"%u + 1", i] completionHandler:^(id value, NSError *error) {
                finish(i, value, error);
            }];
        }
    }
    Util::run(&done);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.bytes = large ? count * largeLength * 2.0 : count * 16.0;

    Digest digest;
    digest.add(@(shape.name.characters()));
    for (id value in results.get()) {
        if ([value isKindOfClass:NSString.class])
            digest.add((NSString *)value);
        else
            digest.add([value unsignedLongLongValue]);
    }
    result.checksum = digest.hexString();
    return result;
}

// The small evaluations of runUIToWebPass, the same total, spread over several web views at once, each in its own
// process pool and so with its own connections to the UI process: what the cost per message does as the connections
// that share the process-wide reply-handler table multiply.
static constexpr unsigned manyConnectionsCount = 8;
using ManyFixtures = std::array<std::optional<Fixture>, manyConnectionsCount>;

static PassResult runUIToWebManyConnectionsPass(ManyFixtures& fixtures, const Shape& shape)
{
    unsigned count = smallCount;
    RetainPtr results = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < count; ++i)
        [results addObject:NSNull.null];

    __block unsigned remaining = count;
    __block bool done = false;
    auto finish = ^(unsigned index, id value, NSError *error) {
        EXPECT_NULL(error);
        if (value)
            [results replaceObjectAtIndex:index withObject:value];
        if (!--remaining)
            done = true;
    };

    MonotonicTime start = MonotonicTime::now();
    for (unsigned i = 0; i < count; ++i) {
        [fixtures[i % fixtures.size()]->webView() evaluateJavaScript:[NSString stringWithFormat:@"%u + 1", i] completionHandler:^(id value, NSError *error) {
            finish(i, value, error);
        }];
    }
    Util::run(&done);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.bytes = count * 16.0;

    Digest digest;
    digest.add(@(shape.name.characters()));
    for (id value in results.get())
        digest.add([value unsignedLongLongValue]);
    result.checksum = digest.hexString();
    return result;
}

// The page's pass of a stream shape on four web views at once. Each view has its own process pool and web process, and
// they share the one GPU process; each page has its own rendering backend, so each has its own stream work queue in
// that process. What the cost of a stream message does as the work queues that run at once multiply. The time is the
// UI process's wall time from starting the four passes to the last reply.
static constexpr unsigned fourQueuesCount = 4;
using FourQueueFixtures = std::array<std::optional<Fixture>, fourQueuesCount>;

static PassResult runPageFourQueuesPass(FourQueueFixtures& fixtures, const Shape& shape, unsigned pass)
{
    RetainPtr replies = adoptNS([[NSMutableArray alloc] init]);
    for (unsigned i = 0; i < fourQueuesCount; ++i)
        [replies addObject:NSNull.null];

    __block unsigned remaining = fourQueuesCount;
    __block bool done = false;
    auto finish = ^(unsigned index, id value, NSError *error) {
        EXPECT_NULL(error);
        if (error)
            SAFE_PRINTF("script failed: %s\n", makeUTF8CString(String { (NSString *)(error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription) }));
        if (value)
            [replies replaceObjectAtIndex:index withObject:value];
        if (!--remaining)
            done = true;
    };

    MonotonicTime start = MonotonicTime::now();
    for (unsigned i = 0; i < fourQueuesCount; ++i) {
        [fixtures[i]->webView() callAsyncJavaScript:@"return await bench.run(name, pass)" arguments:@{ @"name": @(shape.name.characters()), @"pass": @(pass) } inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) {
            finish(i, value, error);
        }];
    }
    Util::run(&done);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();

    Digest digest;
    digest.add(@(shape.name.characters()));
    for (id reply in replies.get()) {
        EXPECT_TRUE([reply isKindOfClass:NSDictionary.class]);
        if (![reply isKindOfClass:NSDictionary.class])
            continue;
        result.bytes += [reply[@"bytes"] doubleValue];
        digest.add((NSString *)reply[@"checksum"] ?: @"");
    }
    result.checksum = digest.hexString();
    return result;
}

// A web process launched in a new pool, killed, and its pool released: the web process's launch (its connection to the
// UI process, the page's creation), its termination and the pool's teardown. (A released pool's web process stays alive
// for tens of seconds, so the pass ends the process itself.)
static PassResult runLaunchTerminatePass(const Shape& shape)
{
    MonotonicTime start = MonotonicTime::now();
    pid_t pid = 0;
    bool exited = false;
    @autoreleasepool {
        RetainPtr pool = adoptNS([[WKProcessPool alloc] init]);
        RetainPtr configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
        [configuration setProcessPool:pool.get()];
        [configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
        RetainPtr webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:configuration.get()]);
        [webView synchronouslyLoadHTMLString:@"<!DOCTYPE html><p>process lifecycle</p>"];
        pid = [webView _webProcessIdentifier];
        EXPECT_NE(pid, 0);
        if (pid) {
            [webView _killWebContentProcess];
            exited = waitForExit(pid);
        }
        webView = nil;
        configuration = nil;
        pool = nil;
    }
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    Digest digest;
    digest.add(@(shape.name.characters()));
    digest.add(static_cast<uint64_t>(!!pid));
    digest.add(static_cast<uint64_t>(exited));
    result.checksum = digest.hexString();
    return result;
}

// A web process killed, its termination reported to the UI process, and a new one launched for the same view.
static PassResult runWebProcessRelaunchPass(Fixture& fixture, const Shape& shape)
{
    MonotonicTime start = MonotonicTime::now();
    pid_t before = [fixture.webView() _webProcessIdentifier];
    [fixture.webView() _killWebContentProcess];
    [fixture.webView() _test_waitForWebContentProcessDidTerminate];
    [fixture.webView() synchronouslyLoadHTMLString:@"<!DOCTYPE html><p>process relaunch</p>"];
    pid_t after = [fixture.webView() _webProcessIdentifier];
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    EXPECT_NE(before, 0);
    EXPECT_NE(after, 0);
    EXPECT_NE(before, after);
    Digest digest;
    digest.add(@(shape.name.characters()));
    digest.add(static_cast<uint64_t>(before && after && before != after));
    result.checksum = digest.hexString();
    return result;
}

// The GPU process killed, and a new one launched and connected by the page's next canvas read: the GPU process's
// termination reaching the UI and web processes, and its launch. (What the second read returns is not checked: it
// reads back blank in Debug and drawn in Release.) Each pass has its own process pool, since the UI process kills the
// web processes of a pool whose GPU process has crashed more than twice.
static PassResult runGPUProcessRelaunchPass(const Shape& shape)
{
    Fixture fixture(FixturePage::Bench);
    auto waitForGPUProcess = [&](pid_t previous) {
        pid_t gpuProcess = [fixture.pool() _gpuProcessIdentifier];
        for (unsigned i = 0; i < 2000 && (!gpuProcess || gpuProcess == previous); ++i) {
            Util::runFor(5_ms);
            gpuProcess = [fixture.pool() _gpuProcessIdentifier];
        }
        return gpuProcess;
    };

    MonotonicTime start = MonotonicTime::now();
    NSDictionary *first = fixture.call(@"return await bench.run(name, 0)", @{ @"name": @"Lifecycle" });
    EXPECT_NOT_NULL(first);
    pid_t before = waitForGPUProcess(0);
    EXPECT_NE(before, 0);
    bool exited = false;
    if (before) {
        kill(before, SIGKILL);
        exited = waitForExit(before);
    }
    NSDictionary *second = fixture.call(@"return await bench.run(name, 0)", @{ @"name": @"Lifecycle" });
    EXPECT_NOT_NULL(second);
    pid_t after = waitForGPUProcess(before);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    EXPECT_NE(after, 0);
    EXPECT_NE(after, before);
    Digest digest;
    digest.add(@(shape.name.characters()));
    digest.add((NSString *)first[@"checksum"] ?: @"");
    digest.add(static_cast<uint64_t>(!!before));
    digest.add(static_cast<uint64_t>(exited));
    digest.add(static_cast<uint64_t>(after && after != before));
    result.checksum = digest.hexString();
    return result;
}

static HTTPServer makeNetworkServer()
{
    HTTPServer::ResponseMap responses;
    Vector<WTF::KeyValuePair<String, String>> pageHeaders { { "Content-Type"_s, "text/html"_s }, { "Cache-Control"_s, "no-store"_s } };
    responses.add("/"_s, HTTPResponse { WTF::move(pageHeaders), String { networkPage } });
    for (unsigned i = 0; i < networkSubresourceCount; ++i) {
        Vector<uint8_t> body(networkSubresourceLength);
        uint32_t state = i * 2654435761u + 1;
        for (auto& byte : body) {
            state = state * 1664525 + 1013904223;
            byte = static_cast<uint8_t>('a' + (state >> 8) % 26);
        }
        HTTPResponse response { WTF::move(body) };
        response.setHeaderField("Cache-Control"_s, "no-store"_s);
        responses.add(makeString("/resource/"_s, i), WTF::move(response));
    }
    return HTTPServer(WTF::move(responses));
}

// A server whose one page is the bench page, so that the page runs in a secure context (the Cache API needs one).
static HTTPServer makeBenchPageServer()
{
    HTTPServer::ResponseMap responses;
    Vector<WTF::KeyValuePair<String, String>> pageHeaders { { "Content-Type"_s, "text/html"_s }, { "Cache-Control"_s, "no-store"_s } };
    responses.add("/"_s, HTTPResponse { WTF::move(pageHeaders), makeString("<!DOCTYPE html><meta charset=utf-8><script>"_s, pageScript, "</script>"_s) });
    return HTTPServer(WTF::move(responses));
}

// A navigation to the server's page, timed until the page has fetched every subresource.
static PassResult runNetworkSubresourceLoadPass(Fixture& fixture, const HTTPServer& server, const Shape& shape)
{
    __block RetainPtr<NSString> message;
    __block bool done = false;
    [fixture.webView() performAfterReceivingAnyMessage:^(NSString *body) {
        message = body;
        done = true;
    }];
    MonotonicTime start = MonotonicTime::now();
    [fixture.webView() loadRequest:server.request()];
    Util::run(&done);
    PassResult result;
    result.milliseconds = (MonotonicTime::now() - start).milliseconds();
    result.bytes = networkSubresourceCount * networkSubresourceLength;
    EXPECT_EQ([[message componentsSeparatedByString:@" "].firstObject integerValue], static_cast<NSInteger>(networkSubresourceCount));
    Digest digest;
    digest.add(@(shape.name.characters()));
    digest.add(message.get());
    result.checksum = digest.hexString();
    return result;
}

static void runShape(const Shape& shape)
{
    auto page = shape.kind == Kind::Page ? FixturePage::Bench : FixturePage::Blank;
    if (shape.kind == Kind::PageFromServer)
        page = FixturePage::BenchFromServer;
    bool usesFixture = shape.kind != Kind::LaunchTerminate && shape.kind != Kind::GPUProcessRelaunch && shape.kind != Kind::PageFourQueues;
    bool loadsSubresources = shape.kind == Kind::NetworkSubresourceLoad;
    std::optional<HTTPServer> server;
    if (loadsSubresources)
        server.emplace(makeNetworkServer());
    else if (page == FixturePage::BenchFromServer)
        server.emplace(makeBenchPageServer());
    std::optional<Fixture> fixture;
    if (usesFixture)
        fixture.emplace(page, loadsSubresources ? FixtureDataStore::Persistent : FixtureDataStore::NonPersistent, server ? &*server : nullptr);
    ManyFixtures fixtures;
    if (shape.kind == Kind::UIToWebManyConnections) {
        for (auto& manyFixture : fixtures)
            manyFixture.emplace(FixturePage::Blank);
    }
    FourQueueFixtures fourQueueFixtures;
    if (shape.kind == Kind::PageFourQueues) {
        for (auto& fourQueueFixture : fourQueueFixtures)
            fourQueueFixture.emplace(FixturePage::Bench);
        for (auto& fourQueueFixture : fourQueueFixtures)
            EXPECT_NOT_NULL(fourQueueFixture->call(@"await bench.setup(name); return { ok: true }", @{ @"name": @(shape.name.characters()) }));
    } else if (page != FixturePage::Blank)
        EXPECT_NOT_NULL(fixture->call(@"await bench.setup(name); return { ok: true }", @{ @"name": @(shape.name.characters()) }));

    auto runPass = [&](unsigned pass) {
        switch (shape.kind) {
        case Kind::Page:
        case Kind::PageFromServer:
            return runPagePass(*fixture, shape, pass);
        case Kind::PageFourQueues:
            return runPageFourQueuesPass(fourQueueFixtures, shape, pass);
        case Kind::UIToWebSmall:
            return runUIToWebPass(*fixture, shape, false);
        case Kind::UIToWebLarge:
            return runUIToWebPass(*fixture, shape, true);
        case Kind::UIToWebManyConnections:
            return runUIToWebManyConnectionsPass(fixtures, shape);
        case Kind::LaunchTerminate:
            return runLaunchTerminatePass(shape);
        case Kind::WebProcessRelaunch:
            return runWebProcessRelaunchPass(*fixture, shape);
        case Kind::GPUProcessRelaunch:
            return runGPUProcessRelaunchPass(shape);
        case Kind::NetworkSubresourceLoad:
            return runNetworkSubresourceLoadPass(*fixture, *server, shape);
        }
        RELEASE_ASSERT_NOT_REACHED();
    };

    PassResult first = runPass(0);
    uint64_t digest = parseInteger<uint64_t>(first.checksum, 16).value_or(0);
    EXPECT_EQ(digest, shape.expectedChecksum);

    double milliseconds = first.milliseconds;
    double bytes = first.bytes;
    if (runsBenchmarks()) {
        milliseconds = 0;
        bytes = 0;
        for (unsigned i = 0; i < shape.iterations; ++i) {
            auto result = runPass(i + 1);
            milliseconds += result.milliseconds;
            bytes += result.bytes;
        }
    }
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", shape.name, milliseconds, milliseconds ? bytes / (milliseconds * 1000) : 0.0, makeUTF8CString(first.checksum));
    fflush(stdout);
}

} // namespace ProcessIPCBench

using namespace ProcessIPCBench;

// The process start-up cost alone: the same process start and exit, no shape.
TEST(ProcessIPCBench, StartUp)
{
}

TEST(ProcessIPCBench, UIToWebAsyncSmall)
{
    runShape({ "UIToWebAsyncSmall"_s, Kind::UIToWebSmall, 30, 0xeaaa7fffb04a47c8ull });
}

TEST(ProcessIPCBench, UIToWebAsyncLarge)
{
    runShape({ "UIToWebAsyncLarge"_s, Kind::UIToWebLarge, 100, 0xecfd5ac3e299f277ull });
}

TEST(ProcessIPCBench, WebToUIAsyncSmall)
{
    runShape({ "WebToUIAsyncSmall"_s, Kind::Page, 150, 0xc6ff0fe71c9d396cull });
}

TEST(ProcessIPCBench, WebToUIAsyncLarge)
{
    runShape({ "WebToUIAsyncLarge"_s, Kind::Page, 300, 0xd9e91b485d71394dull });
}

TEST(ProcessIPCBench, WebToUISyncSmall)
{
    runShape({ "WebToUISyncSmall"_s, Kind::Page, 40, 0x65ca9c4045ed2063ull });
}

TEST(ProcessIPCBench, WebToUISyncLarge)
{
    runShape({ "WebToUISyncLarge"_s, Kind::Page, 140, 0xa663fc907b8f754full });
}

TEST(ProcessIPCBench, WebToGPUStreamDraw)
{
    runShape({ "WebToGPUStreamDraw"_s, Kind::Page, 12, 0x97dc28e9952e78baull });
}

TEST(ProcessIPCBench, WebToGPUSyncSmall)
{
    runShape({ "WebToGPUSyncSmall"_s, Kind::Page, 8, 0x6ba1a3bcf165c19bull });
}

TEST(ProcessIPCBench, WebToGPUSyncLarge)
{
    runShape({ "WebToGPUSyncLarge"_s, Kind::Page, 12, 0xa6fd6e4f70e89646ull });
}

TEST(ProcessIPCBench, WebToGPUStreamLarge)
{
    runShape({ "WebToGPUStreamLarge"_s, Kind::Page, 14, 0x3ad8c686df786989ull });
}

TEST(ProcessIPCBench, LifecycleLaunchTerminate)
{
    runShape({ "LifecycleLaunchTerminate"_s, Kind::LaunchTerminate, 3, 0xf8a08e485d999207ull });
}

TEST(ProcessIPCBench, LifecycleWebProcessRelaunch)
{
    runShape({ "LifecycleWebProcessRelaunch"_s, Kind::WebProcessRelaunch, 7, 0xfbd188a59f5eff82ull });
}

TEST(ProcessIPCBench, LifecycleGPUProcessRelaunch)
{
    runShape({ "LifecycleGPUProcessRelaunch"_s, Kind::GPUProcessRelaunch, 2, 0x50c59989fe0c9f2bull });
}

TEST(ProcessIPCBench, NetworkSubresourceLoad)
{
    runShape({ "NetworkSubresourceLoad"_s, Kind::NetworkSubresourceLoad, 20, 0x0c90a0387f452715ull });
}

// Cache API lookups in flight at once: asynchronous messages to the network process, each with a promised reply.
TEST(ProcessIPCBench, WebToNetworkPromisedReply)
{
    runShape({ "WebToNetworkPromisedReply"_s, Kind::PageFromServer, 200, 0xb26200280856c763ull });
}

// The small evaluations of UIToWebAsyncSmall, spread over eight web views and so eight connections.
TEST(ProcessIPCBench, UIToWebAsyncSmallManyConnections)
{
    runShape({ "UIToWebAsyncSmallManyConnections"_s, Kind::UIToWebManyConnections, 250, 0xa32387d97befeca6ull });
}

// The destination lookup and the out-of-stream message of the GPU process's stream server, not two receivers: with the
// Swift CG renderer on, fillRect and fillText both go to RemoteCGRenderer, one receiver per canvas. The drawing moves
// between two canvases every 16 calls (SetStreamDestinationID, then the receiver lookup), and every 1024th call is a
// 2.25 MB image write, over the 2 MB stream buffer, which goes out of stream. A pass takes about
// 100 ms, so 10 passes.
TEST(ProcessIPCBench, WebToGPUStreamDestinationSwitch)
{
    runShape({ "WebToGPUStreamDestinationSwitch"_s, Kind::Page, 10, 0xe47d83d69d956c5bull });
}

// The stream shapes on four web views at once: four stream work queues in the one GPU process, as one is in the shapes
// above. Each runs the passes of its single-view shape, so the counts are theirs.
TEST(ProcessIPCBench, WebToGPUStreamDrawFourQueues)
{
    runShape({ "WebToGPUStreamDrawFourQueues"_s, Kind::PageFourQueues, 58, 0xd73291f1b4642648ull });
}

TEST(ProcessIPCBench, WebToGPUStreamLargeFourQueues)
{
    runShape({ "WebToGPUStreamLargeFourQueues"_s, Kind::PageFourQueues, 53, 0x61f769e38f95104dull });
}

TEST(ProcessIPCBench, WebToGPUStreamDestinationSwitchFourQueues)
{
    runShape({ "WebToGPUStreamDestinationSwitchFourQueues"_s, Kind::PageFourQueues, 24, 0xe779d74f499ac402ull });
}

} // namespace TestWebKitAPI
