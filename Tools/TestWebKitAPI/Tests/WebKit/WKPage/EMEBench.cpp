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

#if WK_HAVE_C_SPI && ENABLE(ENCRYPTED_MEDIA)

#include "Helpers/PlatformUtilities.h"
#include "Helpers/PlatformWebView.h"
#include "Helpers/Test.h"
#include <WebKit/WKPagePrivate.h>
#include <WebKit/WKPreferencesRefPrivate.h>
#include <WebKit/WKRetainPtr.h>
#include <cstdio>
#include <cstdlib>
#include <libproc.h>
#include <memory>
#include <string>
#include <string_view>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>

// EME benchmarks through the web-facing API, so they run in Release (the IPC testing API does not): a page in a
// fresh process pool with the GPU process hosting media runs a shape's JavaScript, which reaches the web process's
// remote CDM classes and the GPU process's CDM receivers. Each shape's checksum is a hash of what the page observed
// (message events, key statuses, the names of rejections). Each TEST runs once and compares the checksum with the
// value recorded below. With WEBKIT_RUN_BENCHMARKS=1 it repeats for at least a second and prints
//     <shape>: <ms> ms <n> MB/s checksum=<digest>
// WEBKIT_BENCH_SETUP_ONLY=1 returns after the first, checked pass: no timed loop and no timing line.

namespace TestWebKitAPI {

namespace {

struct RecordedChecksums {
    std::string_view gpuCDMSession;
    std::string_view fairPlayLicenseRequest;
    std::string_view keyStatusUpdate;
    std::string_view legacyClearKeySession;
};
// Recorded at the C++ baseline, on macOS Release.
constexpr RecordedChecksums recordedChecksums { "d85aa5e5", "885b37a1", "a6d0797c", "0235fee3" };

constexpr unsigned gpuCDMSessionIterations = 300;
constexpr unsigned fairPlayIterations = 300;
constexpr unsigned keyStatusIterations = 40000;
constexpr unsigned keyStatusKeyCount = 64;
constexpr unsigned legacyIterations = 3000;

bool environmentFlag(const char* name)
{
    auto* value = getenv(name);
    return value && *value && std::string_view(value) != "0";
}

bool runsBenchmarks() { return environmentFlag("WEBKIT_RUN_BENCHMARKS"); }
bool setupOnly() { return environmentFlag("WEBKIT_BENCH_SETUP_ONLY"); }

constexpr auto commonScript = R"JS(
function fnv(bytes) {
    let hash = 0x811c9dc5;
    for (let i = 0; i < bytes.length; ++i)
        hash = Math.imul(hash ^ bytes[i], 0x01000193) >>> 0;
    return hash.toString(16).padStart(8, '0');
}
let transcript = '';
let replyBytes = 0;
function note(line)
{
    replyBytes += line.length;
    transcript += line + '\n';
}
const encoder = new TextEncoder();
const decoder = new TextDecoder();
function base64url(bytes)
{
    return btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}
function keyID(i)
{
    return encoder.encode(String.fromCharCode(0x41 + (i >> 4), 0x61 + (i & 15)) + '0123456');
}
function keyValue(i)
{
    return encoder.encode('fedcba98' + decoder.decode(keyID(i)));
}
function licenseFor(count)
{
    const keys = [];
    for (let i = 0; i < count; ++i)
        keys.push({ kty: 'oct', alg: 'A128KW', kid: base64url(keyID(i)), k: base64url(keyValue(i)) });
    return encoder.encode(JSON.stringify({ keys, type: 'temporary' }));
}
function requestFor(count)
{
    const kids = [];
    for (let i = 0; i < count; ++i)
        kids.push(base64url(keyID(i)));
    return encoder.encode(JSON.stringify({ kids }));
}
function withTimeout(promise, milliseconds)
{
    return Promise.race([promise, new Promise(resolve => setTimeout(() => resolve('timeout'), milliseconds))]);
}
async function attempt(name, body)
{
    try {
        return await body();
    } catch (error) {
        note(name + ' failed: ' + (error?.name ?? String(error)));
        return null;
    }
}
function statusSummary(session)
{
    const statuses = [];
    for (const [id, status] of session.keyStatuses)
        statuses.push(base64url(new Uint8Array(id instanceof ArrayBuffer ? id : id.buffer)) + '=' + status);
    return session.keyStatuses.size + ' ' + fnv(encoder.encode(statuses.sort().join(',')));
}
// A session of the standard API whose message events are noted as they arrive.
async function openSession(keySystem, configuration)
{
    const access = await attempt('access', () => navigator.requestMediaKeySystemAccess(keySystem, [configuration]));
    if (!access)
        return null;
    const mediaKeys = await attempt('createMediaKeys', () => access.createMediaKeys());
    if (!mediaKeys)
        return null;
    const session = mediaKeys.createSession();
    session.mediaKeys = mediaKeys;
    session.messages = 0;
    session.firstMessage = new Promise(resolve => session.addEventListener('message', event => {
        ++session.messages;
        note('message ' + event.messageType + ' ' + decoder.decode(event.message));
        resolve('message');
    }, { once: true }));
    return session;
}
async function startPass(iterations)
{
    transcript = '';
    replyBytes = 0;
    const start = performance.now();
    await shape(iterations);
    const milliseconds = performance.now() - start;
    return milliseconds + '|' + fnv(encoder.encode(transcript)) + '|' + replyBytes;
}
function startBench(iterations)
{
    window.benchResult = null;
    startPass(iterations).then(result => { window.benchResult = result; }, error => { window.benchResult = 'error: ' + error; });
}
)JS"_s;

// Shape 1: the ClearKey CDM, instance and session created, a licence requested and answered, the session closed.
constexpr auto gpuCDMSessionScript = R"JS(
async function shape(iterations) {
    const configuration = { initDataTypes: ['keyids'], videoCapabilities: [{ contentType: 'video/mp4; codecs="avc1.640028"' }] };
    const license = licenseFor(1);
    for (let i = 0; i < iterations; ++i) {
        const session = await openSession('org.w3.clearkey', configuration);
        if (!session)
            continue;
        if (await attempt('generateRequest', () => session.generateRequest('keyids', requestFor(1))) !== null)
            note('requested ' + await withTimeout(session.firstMessage, 2000));
        await attempt('update', () => session.update(license));
        note('statuses ' + statusSummary(session));
        await attempt('close', () => session.close());
    }
}
)JS"_s;

// Shape 2: a FairPlay Streaming licence request. Without a server certificate the request fails at once; the shape
// times the request through to its outcome.
constexpr auto fairPlayScript = R"JS(
async function shape(iterations) {
    const sinf = 'AAAADGZybWFtcDRhAAAAFHNjaG0AAAAAY2JjcwABAAAAAAA5c2NoaQAAADF0ZW5jAQAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAENwoLj77jCjwCAAw3SqKao8=';
    const configuration = { initDataTypes: ['sinf'], videoCapabilities: [{ contentType: 'video/mp4; codecs="avc1.640028"' }] };
    for (let i = 0; i < iterations; ++i) {
        const session = await openSession('com.apple.fps', configuration);
        if (!session)
            continue;
        note('certificate ' + await attempt('setServerCertificate', () => session.mediaKeys.setServerCertificate(new Uint8Array(64).fill(1))));
        const outcome = await withTimeout(attempt('generateRequest', () => session.generateRequest('sinf', encoder.encode(JSON.stringify({ sinf: [sinf] })))), 3000);
        note('outcome ' + outcome + ' messages ' + session.messages);
        await attempt('close', () => session.close());
    }
}
)JS"_s;

// Shape 3: a licence of 64 keys answered repeatedly on one session, converting 64 key statuses each time.
constexpr auto keyStatusScript = R"JS(
async function shape(iterations) {
    const count = KEYCOUNT;
    const configuration = { initDataTypes: ['keyids'], videoCapabilities: [{ contentType: 'video/mp4; codecs="avc1.640028"' }] };
    const session = await openSession('org.w3.clearkey', configuration);
    if (!session)
        return;
    if (await attempt('generateRequest', () => session.generateRequest('keyids', requestFor(count))) !== null)
        await withTimeout(session.firstMessage, 2000);
    const license = licenseFor(count);
    for (let i = 0; i < iterations; ++i) {
        await attempt('update', () => session.update(license));
        replyBytes += license.length; // the throughput counts the licence bytes converted: the transcript holds only the first and last statuses
        if (!i || i + 1 == iterations)
            note('statuses ' + statusSummary(session));
    }
    await attempt('close', () => session.close());
}
)JS"_s;

// Shape 4: a legacy (prefixed) ClearKey session.
constexpr auto legacyScript = R"JS(
async function shape(iterations) {
    if (!window.WebKitMediaKeys) {
        note('no WebKitMediaKeys');
        return;
    }
    const license = licenseFor(1);
    // The legacy ClearKey system needs a platform player that supports it; where there is none, the legacy FairPlay system
    // stands in, with the init data and 64-byte certificate of LayoutTests/ipc/cocoa/legacy-cdm-session-avcontentkeysession-destruction-race.html.
    const keySystem = WebKitMediaKeys.isTypeSupported('org.w3c.clearkey', 'video/mp4') ? 'org.w3c.clearkey' : 'com.apple.fps.3_0';
    note('keySystem ' + keySystem);
    const sinf = 'AAAADGZybWFtcDRhAAAAFHNjaG0AAAAAY2JjcwABAAAAAAA5c2NoaQAAADF0ZW5jAQAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAENwoLj77jCjwCAAw3SqKao8=';
    const initData = keySystem == 'org.w3c.clearkey' ? keyID(0) : encoder.encode(JSON.stringify({ sinf: [sinf] }));
    const update = keySystem == 'org.w3c.clearkey' ? license : new Uint8Array(64);
    for (let i = 0; i < iterations; ++i) {
        let keys;
        try {
            note('supported ' + WebKitMediaKeys.isTypeSupported(keySystem, 'video/mp4'));
            keys = new WebKitMediaKeys(keySystem);
            // About one session in 3000 never delivers its message (the C++ does it too, in the same way): a lost message is
            // retried with a fresh session, up to three times, and is not part of the transcript, which records the outcome.
            let outcome = 'timeout';
            for (let tries = 0; tries < 3 && outcome != 'message'; ++tries) {
                const session = keys.createSession('video/mp4', initData);
                const message = new Promise(resolve => session.addEventListener('webkitkeymessage', () => resolve('message'), { once: true }));
                outcome = await withTimeout(message, 2000);
                if (outcome == 'message') {
                    session.update(update);
                    session.close();
                }
            }
            note('outcome ' + outcome);
        } catch (error) {
            note('legacy failed: ' + (error?.name ?? String(error)));
        }
    }
}
)JS"_s;

// The capacity check: the time of 50 FairPlay MediaKeys creations with `live` others held, for growing `live`.
constexpr auto capacityScript = R"JS(
async function shape(batch) {
    const configuration = { initDataTypes: ['sinf'], videoCapabilities: [{ contentType: 'video/mp4; codecs="avc1.640028"' }] };
    const access = await attempt('access', () => navigator.requestMediaKeySystemAccess('com.apple.fps', [configuration]));
    if (!access)
        return;
    const held = [];
    for (const level of [0, 200, 500, 1000, 2000]) {
        while (held.length < level) {
            const keys = await attempt('createMediaKeys', () => access.createMediaKeys());
            if (!keys)
                return;
            held.push(keys);
        }
        const start = performance.now();
        for (let i = 0; i < batch; ++i)
            held.push(await access.createMediaKeys());
        note(held.length - batch + ' live: ' + ((performance.now() - start)).toFixed(1) + ' ms for ' + batch);
    }
}
)JS"_s;

std::string replaceAll(std::string text, std::string_view from, const std::string& to)
{
    for (size_t position = text.find(from); position != std::string::npos; position = text.find(from, position + to.size()))
        text.replace(position, from.size(), to);
    return text;
}

struct EvaluationResult {
    std::string value;
    bool done { false };
};

void didEvaluate(WKTypeRef result, WKErrorRef, void* context)
{
    auto* evaluation = static_cast<EvaluationResult*>(context);
    if (result && WKGetTypeID(result) == WKStringGetTypeID())
        evaluation->value = Util::toSTD(static_cast<WKStringRef>(result));
    evaluation->done = true;
}

std::string evaluate(WKPageRef page, const std::string& script)
{
    EvaluationResult evaluation;
    WKPageEvaluateJavaScriptInMainFrame(page, Util::toWK(script.c_str()).get(), &evaluation, didEvaluate);
    Util::run(&evaluation.done);
    return evaluation.value;
}

bool didFinishLoading;

void didFinishNavigation(WKPageRef, WKNavigationRef, WKTypeRef, const void*)
{
    didFinishLoading = true;
}

struct Measurement {
    bool succeeded { false };
    double milliseconds { 0 };
    std::string digest;
    double replyBytes { 0 };
};

// A page whose script defines startBench(iterations), which leaves "<ms>|<digest>|<reply bytes>" or "error: ..." in
// window.benchResult.
class BenchPage {
public:
    explicit BenchPage(const std::string& html)
        : m_context(adoptWK(WKContextCreateWithConfiguration(nullptr)))
    {
        auto configuration = adoptWK(WKPageConfigurationCreate());
        WKPageConfigurationSetContext(configuration.get(), m_context.get());
        auto preferences = adoptWK(WKPreferencesCreate());
        WKPageConfigurationSetPreferences(configuration.get(), preferences.get());
        WKPreferencesSetBoolValueForKeyForTesting(preferences.get(), true, Util::toWK("EncryptedMediaAPIEnabled").get());
        WKPreferencesSetBoolValueForKeyForTesting(preferences.get(), true, Util::toWK("LegacyEncryptedMediaAPIEnabled").get());
        WKPreferencesSetBoolValueForKeyForTesting(preferences.get(), true, Util::toWK("UseGPUProcessForMediaEnabled").get());
        m_webView = makeUnique<PlatformWebView>(configuration.get());

        WKPageNavigationClientV0 navigationClient;
        zeroBytes(navigationClient);
        navigationClient.base.version = 0;
        navigationClient.didFinishNavigation = didFinishNavigation;
        WKPageSetPageNavigationClient(m_webView->page(), &navigationClient.base);

        // localhost is a secure context, which the EME API requires.
        didFinishLoading = false;
        WKPageLoadHTMLString(m_webView->page(), Util::toWK(html.c_str()).get(), adoptWK(WKURLCreateWithUTF8CString("http://localhost/")).get());
        Util::run(&didFinishLoading);
    }

    Measurement run(const std::string& startCall)
    {
        auto page = m_webView->page();
        evaluate(page, startCall + "; 'started'");
        MonotonicTime deadline = MonotonicTime::now() + 1200_s;
        std::string result;
        do {
            Util::runFor(0.01_s);
            result = evaluate(page, "String(window.benchResult)");
        } while (result == "null" && MonotonicTime::now() < deadline);

        Measurement measurement;
        auto first = result.find('|');
        auto second = first == std::string::npos ? first : result.find('|', first + 1);
        if (second == std::string::npos) {
            ADD_FAILURE() << "benchmark script did not finish: " << result;
            return measurement;
        }
        measurement.succeeded = true;
        measurement.milliseconds = atof(result.substr(0, first).c_str());
        measurement.digest = result.substr(first + 1, second - first - 1);
        measurement.replyBytes = atof(result.substr(second + 1).c_str());
        return measurement;
    }

    std::string transcript() { return evaluate(m_webView->page(), "transcript"); }

    // The footprints of the web content and GPU processes, in bytes: the current one and the lifetime peak.
    struct Footprint {
        uint64_t current { 0 };
        uint64_t peak { 0 };
    };
    Footprint footprint(bool gpu)
    {
        auto pid = gpu ? WKPageGetGPUProcessIdentifier(m_webView->page()) : WKPageGetProcessIdentifier(m_webView->page());
        rusage_info_v4 usage { };
        if (pid <= 0 || proc_pid_rusage(pid, RUSAGE_INFO_V4, reinterpret_cast<rusage_info_t*>(&usage)))
            return { };
        return { usage.ri_phys_footprint, usage.ri_lifetime_max_phys_footprint };
    }

private:
    WKRetainPtr<WKContextRef> m_context;
    std::unique_ptr<PlatformWebView> m_webView;
};

std::string benchPage(const std::string& script)
{
    return "<body></body><script>" + std::string(commonScript.characters()) + script + "</script>";
}

void printResult(ASCIILiteral name, double milliseconds, double bytes, const std::string& digest)
{
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", name, milliseconds, bytes / (milliseconds / 1000) / 1e6, ASCIICString(digest));
}

// A diagnosis: with ISLAND_BENCH_TRANSCRIPT=<absolute directory>, a pass's transcript goes to <directory>/<shape>-<digest>.txt.
void writeTranscript(ASCIILiteral name, const std::string& digest, const std::string& transcript)
{
    auto* directory = getenv("ISLAND_BENCH_TRANSCRIPT");
    if (!directory || *directory != '/')
        return;
    auto path = std::string(directory) + "/" + std::string(name.characters()) + "-" + digest + ".txt";
    if (auto* file = fopen(path.c_str(), "w")) {
        fwrite(transcript.data(), 1, transcript.size(), file);
        fclose(file);
    }
}

void runShape(ASCIILiteral name, const std::string& script, unsigned iterations, std::string_view recorded)
{
    BenchPage page(benchPage(script));
    auto start = "startBench(" + std::to_string(iterations) + ")";

    auto first = page.run(start);
    ASSERT_TRUE(first.succeeded);
    EXPECT_EQ(first.digest, std::string(recorded)) << "checksum=" << first.digest;
    writeTranscript(name, first.digest, page.transcript());

    // The memory baseline (R6b): with ISLAND_BENCH_FOOTPRINT=1, the footprint after setup and the first pass is the
    // baseline, three more passes follow, and the web content and GPU processes' peak added and retained bytes print.
    if (environmentFlag("ISLAND_BENCH_FOOTPRINT")) {
        auto webBefore = page.footprint(false);
        auto gpuBefore = page.footprint(true);
        for (int i = 0; i < 3; ++i)
            EXPECT_TRUE(page.run(start).succeeded);
        auto webAfter = page.footprint(false);
        auto gpuAfter = page.footprint(true);
        auto added = [](uint64_t from, uint64_t to) {
            return static_cast<long long>(to) - static_cast<long long>(from);
        };
        SAFE_PRINTF("Footprint %s: web baseline %llu peak-added %lld retained %lld; gpu baseline %llu peak-added %lld retained %lld bytes\n", name,
            webBefore.current, added(webBefore.current, webAfter.peak), added(webBefore.current, webAfter.current),
            gpuBefore.current, added(gpuBefore.current, gpuAfter.peak), added(gpuBefore.current, gpuAfter.current));
    }

    if (!runsBenchmarks() || setupOnly())
        return;

    double milliseconds = 0;
    double bytes = 0;
    do {
        auto pass = page.run(start);
        ASSERT_TRUE(pass.succeeded);
        EXPECT_EQ(pass.digest, first.digest);
        if (pass.digest != first.digest)
            writeTranscript(name, pass.digest, page.transcript());
        milliseconds += pass.milliseconds;
        bytes += pass.replyBytes;
    } while (milliseconds < 1000);
    printResult(name, milliseconds, bytes, first.digest);
}

} // namespace

TEST(EMEBench, StartUp)
{
}

TEST(EMEBench, GPUCDMSession)
{
    runShape("GPUCDMSession"_s, std::string(gpuCDMSessionScript.characters()), gpuCDMSessionIterations, recordedChecksums.gpuCDMSession);
}

TEST(EMEBench, FairPlayLicenseRequest)
{
    runShape("FairPlayLicenseRequest"_s, std::string(fairPlayScript.characters()), fairPlayIterations, recordedChecksums.fairPlayLicenseRequest);

    // The capacity check (PREREG): with ISLAND_BENCH_CAPACITY=1, the cost of creating a FairPlay MediaKeys, whose CDM
    // instance joins the token registry, while 0 up to 2000 others stay alive. It prints "<live> <ms for 50 creations>".
    if (environmentFlag("ISLAND_BENCH_CAPACITY")) {
        BenchPage page(benchPage(std::string(capacityScript.characters())));
        auto result = page.run("startBench(50)");
        SAFE_PRINTF("Capacity FairPlay token registry (succeeded %d):\n%s", result.succeeded, ASCIICString(page.transcript()));
    }
}

TEST(EMEBench, KeyStatusUpdate)
{
    runShape("KeyStatusUpdate"_s, replaceAll(std::string(keyStatusScript.characters()), "KEYCOUNT", std::to_string(keyStatusKeyCount)), keyStatusIterations, recordedChecksums.keyStatusUpdate);
}

TEST(EMEBench, LegacyClearKeySession)
{
    runShape("LegacyClearKeySession"_s, std::string(legacyScript.characters()), legacyIterations, recordedChecksums.legacyClearKeySession);
}

} // namespace TestWebKitAPI

#endif // WK_HAVE_C_SPI && ENABLE(ENCRYPTED_MEDIA)
