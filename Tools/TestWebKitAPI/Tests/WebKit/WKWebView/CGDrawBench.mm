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
#import "Helpers/cocoa/TestWKWebView.h"
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKProcessPoolPrivate.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <WebKit/WKWebsiteDataStorePrivate.h>
#import <WebKit/_WKFeature.h>
#import <cstdio>
#import <cstdlib>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/cocoa/NSStringExtras.h>

// The 2D canvas drawn by a page whose canvas renders in the GPU process, through WebKit's API and the web platform
// alone. Two shapes, as TEST(CGDrawBench, ...) like the WebCore ones:
//  * RemoteCanvasOps: a stream of canvas calls (rects, paths, gradients, images, shadows, composite operations, state
//    saved and restored) from fixed seeds, then a read of the whole canvas for the checksum (outside the timed region).
//  * RemoteGetImageData: getImageData and putImageData of whole canvases and of rects (partly outside, empty), on
//    canvases with and without alpha, in sRGB and Display P3.
// The page's time is the calls' time with a flush to the GPU process (a one-pixel read) inside the timed region. The
// checksum is an FNV-style hash of the pixels. By default each runs one pass and EXPECT_EQs its checksum with the
// recorded value; WEBKIT_RUN_BENCHMARKS=1 repeats for about a second. Output: "<Shape>: <ms> ms <n> MB/s checksum=<hex>".

static NSString * const benchPageScript = @R"JS(
function rng(seed) { let s = seed >>> 0; return () => { s = (Math.imul(s, 1664525) + 1013904223) >>> 0; return (s >>> 8) / 16777216; }; }
function hashPixels(data, h) {
    for (let i = 0; i < data.length; i++) { h ^= data[i]; h = Math.imul(h, 16777619) >>> 0; }
    return h >>> 0;
}
function rgba(r) { return `rgba(${Math.floor(r() * 256)},${Math.floor(r() * 256)},${Math.floor(r() * 256)},${(0.25 + r() * 0.75).toFixed(2)})`; }
function makeSource() {
    const c = document.createElement("canvas"); c.width = 64; c.height = 64;
    const x = c.getContext("2d"); const r = rng(5);
    for (let i = 0; i < 20; i++) { x.fillStyle = rgba(r); x.fillRect(r() * 56, r() * 56, 16, 16); }
    return c;
}
const composites = ["source-over", "source-in", "source-out", "source-atop", "destination-over", "destination-in", "destination-out", "destination-atop", "lighter", "copy", "xor", "multiply", "screen", "difference"];
function canvasOps(pass) {
    const canvas = document.createElement("canvas"); canvas.width = 256; canvas.height = 256;
    const ctx = canvas.getContext("2d"); const r = rng(101);
    const source = makeSource(); let bytes = 0;
    const t0 = performance.now();
    ctx.fillStyle = "white"; ctx.fillRect(0, 0, 256, 256);
    for (let i = 0; i < 1200; i++) {
        const x = r() * 240 - 8, y = r() * 240 - 8, w = 1 + r() * 80, h = 1 + r() * 80;
        bytes += w * h * 4;
        switch (Math.floor(r() * 14)) {
        case 0: ctx.fillStyle = rgba(r); ctx.fillRect(x, y, w, h); break;
        case 1: ctx.strokeStyle = rgba(r); ctx.lineWidth = 0.5 + r() * 6; ctx.strokeRect(x, y, w, h); break;
        case 2: ctx.save(); ctx.translate(x, y); ctx.rotate(r() - 0.5); ctx.scale(0.5 + r(), 0.5 + r()); ctx.fillStyle = rgba(r); ctx.fillRect(0, 0, w, h); ctx.restore(); break;
        case 3: ctx.beginPath(); ctx.moveTo(x, y); ctx.bezierCurveTo(x + w, y, x, y + h, x + w, y + h); ctx.lineTo(x, y + h); ctx.closePath(); ctx.fillStyle = rgba(r); ctx.fill(r() < 0.5 ? "evenodd" : "nonzero"); break;
        case 4: ctx.beginPath(); ctx.arc(x + w / 2, y + h / 2, w / 2, 0, 6.28 * r(), r() < 0.5); ctx.lineCap = ["butt", "round", "square"][Math.floor(r() * 3)]; ctx.lineJoin = ["miter", "round", "bevel"][Math.floor(r() * 3)]; ctx.setLineDash(r() < 0.3 ? [3, 5] : []); ctx.strokeStyle = rgba(r); ctx.stroke(); ctx.setLineDash([]); break;
        case 5: { const g = ctx.createLinearGradient(x, y, x + w, y + h); g.addColorStop(0, rgba(r)); g.addColorStop(1, rgba(r)); ctx.fillStyle = g; ctx.fillRect(x, y, w, h); break; }
        case 6: { const g = ctx.createRadialGradient(x + w / 2, y + h / 2, r() * 5, x + w / 2, y + h / 2, 10 + w / 2); g.addColorStop(0, rgba(r)); g.addColorStop(0.5, rgba(r)); g.addColorStop(1, rgba(r)); ctx.fillStyle = g; ctx.fillRect(x, y, w, h); break; }
        case 7: { const g = ctx.createConicGradient(r() * 6, x + w / 2, y + h / 2); g.addColorStop(0, rgba(r)); g.addColorStop(1, rgba(r)); ctx.fillStyle = g; ctx.fillRect(x, y, w, h); break; }
        case 8: ctx.drawImage(source, x, y); break;
        case 9: ctx.drawImage(source, r() * 32, r() * 32, 32, 32, x, y, w, h); break;
        case 10: ctx.save(); ctx.shadowColor = rgba(r); ctx.shadowBlur = r() * 8; ctx.shadowOffsetX = 3; ctx.shadowOffsetY = 3; ctx.fillStyle = rgba(r); ctx.fillRect(x, y, w, h); ctx.restore(); break;
        case 11: ctx.globalCompositeOperation = composites[Math.floor(r() * composites.length)]; ctx.globalAlpha = 0.3 + r() * 0.7; break;
        case 12: ctx.save(); ctx.beginPath(); ctx.rect(x, y, w, h); ctx.clip(); ctx.fillStyle = rgba(r); ctx.fillRect(0, 0, 256, 256); ctx.restore(); break;
        default: ctx.clearRect(x, y, w, h); break;
        }
    }
    ctx.globalCompositeOperation = "source-over"; ctx.globalAlpha = 1;
    ctx.getImageData(0, 0, 1, 1); // flush to the GPU process
    const ms = performance.now() - t0;
    return { ms, bytes, checksum: hashPixels(ctx.getImageData(0, 0, 256, 256).data, 2166136261) };
}
function getPut(pass) {
    let h = 2166136261, bytes = 0, ms = 0;
    for (const options of [{ }, { alpha: false }, { colorSpace: "display-p3" }, { willReadFrequently: true }]) {
        const canvas = document.createElement("canvas"); canvas.width = 256; canvas.height = 256;
        const ctx = canvas.getContext("2d", options); const r = rng(202);
        for (let i = 0; i < 40; i++) { ctx.fillStyle = rgba(r); ctx.fillRect(r() * 220, r() * 220, 20 + r() * 60, 20 + r() * 60); }
        const rects = [[0, 0, 256, 256], [10, 20, 100, 60], [-30, -30, 100, 100], [200, 200, 100, 100], [300, 300, 20, 20], [255, 255, 1, 1]];
        const t0 = performance.now();
        const reads = rects.map(([x, y, w, hh]) => ctx.getImageData(x, y, w, hh));
        const target = document.createElement("canvas"); target.width = 256; target.height = 256;
        const tctx = target.getContext("2d", options);
        reads.forEach((d, i) => { tctx.putImageData(d, i * 7 - 10, i * 5); if (i == 1) tctx.putImageData(d, 0, 0, 5, 5, 40, 30); });
        tctx.getImageData(0, 0, 1, 1);
        ms += performance.now() - t0;
        for (const d of reads) { bytes += d.data.length; h = hashPixels(d.data, h); }
        h = hashPixels(tctx.getImageData(0, 0, 256, 256).data, h);
    }
    return { ms, bytes, checksum: h };
}
window.bench = { run(name, pass) { return name == "RemoteCanvasOps" ? canvasOps(pass) : getPut(pass); } };
)JS";

namespace TestWebKitAPI {

namespace {

bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string(value) != "0";
}

struct Pass {
    double milliseconds { 0 };
    double bytes { 0 };
    uint64_t checksum { 0 };
};

class Fixture {
public:
    Fixture()
        : m_pool(adoptNS([[WKProcessPool alloc] init]))
        , m_configuration(adoptNS([[WKWebViewConfiguration alloc] init]))
    {
        [m_configuration setProcessPool:m_pool.get()];
        [m_configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
        for (_WKFeature *feature in [WKPreferences _features]) {
            if ([feature.key isEqualToString:@"UseGPUProcessForCanvasRenderingEnabled"])
                [[m_configuration preferences] _setEnabled:YES forFeature:feature];
        }
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:m_configuration.get()]);
        NSString *html = [NSString stringWithFormat:@"<!DOCTYPE html><meta charset=utf-8><script>%@</script>", benchPageScript];
        [m_webView synchronouslyLoadHTMLString:html];
    }

    Pass run(NSString *name, unsigned pass)
    {
        Pass result;
        NSError *error = nil;
        id reply = [m_webView objectByCallingAsyncFunction:@"return bench.run(name, pass)" withArguments:@{ @"name": name, @"pass": @(pass) } error:&error];
        EXPECT_NULL(error);
        if (![reply isKindOfClass:NSDictionary.class])
            return result;
        result.milliseconds = [reply[@"ms"] doubleValue];
        result.bytes = [reply[@"bytes"] doubleValue];
        result.checksum = [reply[@"checksum"] unsignedLongLongValue];
        return result;
    }

private:
    RetainPtr<WKProcessPool> m_pool;
    RetainPtr<WKWebViewConfiguration> m_configuration;
    RetainPtr<TestWKWebView> m_webView;
};

void runRemoteShape(NSString *name, uint64_t expected)
{
    Fixture fixture;
    Pass first = fixture.run(name, 0);
    EXPECT_NE(first.checksum, 0u);
    EXPECT_EQ(first.checksum, expected);

    double milliseconds = first.milliseconds;
    double bytes = first.bytes;
    if (runsBenchmarks()) {
        milliseconds = 0;
        bytes = 0;
        unsigned passes = 0;
        do {
            Pass pass = fixture.run(name, passes + 1);
            EXPECT_EQ(pass.checksum, first.checksum);
            milliseconds += pass.milliseconds;
            bytes += pass.bytes;
            ++passes;
        } while (milliseconds < 1000 && passes < 10000);
    }
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, milliseconds, milliseconds ? bytes / (milliseconds / 1000) / 1e6 : 0.0, static_cast<unsigned long long>(first.checksum));
    fflush(stdout);
}

} // namespace

TEST(CGDrawBench, RemoteCanvasOps)
{
    runRemoteShape(@"RemoteCanvasOps", 0x1e57f5abull);
}

TEST(CGDrawBench, RemoteGetImageData)
{
    runRemoteShape(@"RemoteGetImageData", 0xdfc6814bull);
}

} // namespace TestWebKitAPI
