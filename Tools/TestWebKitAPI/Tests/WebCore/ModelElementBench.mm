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
#import "Helpers/cocoa/TestWKWebView.h"
#import "TestPageHarness.h"
#import <WebCore/CSSPropertyNames.h>
#import <WebCore/ContainerNodeInlines.h>
#import <WebCore/DisplayList.h>
#import <WebCore/DisplayListRecorderImpl.h>
#import <WebCore/Document.h>
#import <WebCore/DocumentView.h>
#import <WebCore/Element.h>
#import <WebCore/FloatRect.h>
#import <WebCore/IntRect.h>
#import <WebCore/LocalFrameView.h>
#import <WebCore/RenderView.h>
#import <WebCore/StyledElement.h>
#import <WebKit/WKPreferencesRefPrivate.h>
#import <WebKit/WKString.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <bit>
#import <cstdio>
#import <cstdlib>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/Vector.h>
#import <wtf/text/MakeString.h>
#import <wtf/text/StringBuilder.h>
#import <wtf/text/StringToIntegerConversion.h>

// A benchmark of the <model> element's DOM, and of the layout and painting of replaced boxes, through the entry points
// a page reaches, so that one TestWebKitAPI binary measures any build of WebCore and WebKit.
//
// The element shapes (AttributeChurn, PromiseRoundTrip, ModelLoadCycle, EnvironmentMapChurn, ModelDocumentOpen) and
// ImageLayoutResize run in a WKWebView with ModelElementEnabled, as a page's script drives them, served from a local
// HTTP server with fixed bytes. In that web view the web process's provider makes the model players
// (WebModelPlayerProvider), never the dummy one, so each player shape measures whatever the build's provider and its
// backend do with the fixed bytes: the digest records the outcome of each load. The layout and paint shapes
// (ReplacedLayout, ReplacedPaint) lay out and paint 1,000 canvas and SVG boxes with object-fit and aspect-ratio in a
// WebCore page (TestPageHarness) and paint them into a display-list recorder.
//
// Each test runs one pass and checks the digest against the recorded value. With WEBKIT_RUN_BENCHMARKS=1 it runs a
// second pass (the in-process shapes a fixed number of passes) and prints
//     <Shape>: <ms> ms <n> MB/s checksum=<digest>
// where the rate counts nominal bytes processed per operation. Inputs come from a fixed LCG seeded with
// 0x5EED0001 plus the shape's index (the order the shapes are listed in); nothing reads the clock or a random source.

namespace TestWebKitAPI {

namespace ModelElementBench {

struct Shape {
    ASCIILiteral name;
    unsigned index;
    uint64_t expectedChecksum;
};

static bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string(value) != "0";
}

static void printResult(const Shape& shape, double milliseconds, double bytes, const String& checksum)
{
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", shape.name, milliseconds, milliseconds ? bytes / (milliseconds * 1000) : 0.0, makeUTF8CString(checksum));
    fflush(stdout);
}

// MARK: - The fixed bytes.

// Bytes from the shape's LCG: the same on every run and every arm.
static RetainPtr<NSData> fixedBytes(unsigned seedIndex, unsigned size)
{
    RetainPtr data = adoptNS([[NSMutableData alloc] initWithLength:size]);
    uint32_t state = 0x5EED0001 + seedIndex;
    auto* bytes = static_cast<uint8_t*>([data mutableBytes]);
    for (unsigned i = 0; i < size; ++i) {
        state = state * 1664525u + 1013904223u;
        bytes[i] = static_cast<uint8_t>(state >> 24);
    }
    return data;
}

// The shapes' SVG roots hold a <rect> in a release build. A debug build of this base asserts when a legacy SVG root lays
// out a child for the first time (RenderObject::localRectsForRepaint is reached for a legacy SVG child, through
// RenderObject::repaint), so there the roots are empty: the boxes' sizes and positions, which the layout digests record,
// do not depend on the child.
static String svgImage(unsigned width, unsigned height, unsigned hue)
{
#if ASSERT_ENABLED
    UNUSED_PARAM(hue);
    return makeString("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\""_s, width, "\" height=\""_s, height, "\" viewBox=\"0 0 "_s, width, ' ', height, "\"></svg>"_s);
#else
    return makeString("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\""_s, width, "\" height=\""_s, height, "\" viewBox=\"0 0 "_s, width, ' ', height, "\"><rect width=\"100%\" height=\"100%\" fill=\"hsl("_s, hue, ",60%,50%)\"/></svg>"_s);
#endif
}

// MARK: - The page's script.

// `bench.run(name, index, pass)` runs a shape's pass in the page and returns { ms, bytes, checksum, note }.
static NSString * const pageScript = @R"JS(
const lcg = (seed) => { let s = seed >>> 0; return () => { s = (Math.imul(s, 1664525) + 1013904223) >>> 0; return s; }; };
const fnv = (h, v) => { const s = String(v); for (let i = 0; i < s.length; ++i) h = Math.imul(h ^ s.charCodeAt(i), 16777619) >>> 0; return h; };
// A timeout is a failure of the shape, never an outcome that enters a digest.
const settle = (p, ms) => new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('settle timed out')), ms);
    p.then(() => { clearTimeout(timer); resolve('ok'); }, e => { clearTimeout(timer); resolve('err:' + (e && e.name)); });
});
// Whether a promise has settled after a fixed number of microtask turns: no wall-clock time.
const peek = (p) => {
    let state = 'pending';
    p.then(() => { state = 'ok'; }, () => { state = 'err'; });
    let chain = Promise.resolve();
    for (let i = 0; i < 8; ++i) chain = chain.then(() => { });
    return chain.then(() => state);
};
// One task turn without a timer's delay.
const turn = () => new Promise(r => { const c = new MessageChannel(); c.port1.onmessage = () => { c.port1.close(); r(); }; c.port2.postMessage(0); });
const loaded = (el, ms) => new Promise((resolve, reject) => {
    const done = (kind) => { clearTimeout(timer); el.removeEventListener('load', onLoad); el.removeEventListener('error', onError); resolve(kind); };
    const onLoad = () => done('load'), onError = () => done('error');
    const timer = setTimeout(() => reject(new Error('load timed out')), ms);
    el.addEventListener('load', onLoad);
    el.addEventListener('error', onError);
});
const hex = (h) => h.toString(16).padStart(16, '0');
const base = 0x5EED0001;

const shapes = {
    // attributeChanged on elements that are not connected: the attribute handlers and reflections.
    AttributeChurn(index) {
        const next = lcg(base + index);
        const elements = [];
        for (let i = 0; i < 16; ++i) { const m = document.createElement('model'); m.ready.catch(() => { }); elements.push(m); }
        const names = ['loop', 'autoplay', 'stagemode', 'environmentmap', 'src'];
        let h = 2166136261, bytes = 0;
        for (let i = 0; i < 2800000; ++i) {
            const m = elements[next() % 16], name = names[next() % 5], remove = (next() % 4) === 0, k = next() % 32;
            if (remove)
                m.removeAttribute(name);
            else if (name === 'loop' || name === 'autoplay')
                m.setAttribute(name, '');
            else if (name === 'stagemode')
                m.setAttribute(name, k & 1 ? 'orbit' : 'none');
            else
                m.setAttribute(name, '/m' + (k % 4) + '.usdz#u' + k);
            h = fnv(h, m.getAttribute(name));
            bytes += 64;
        }
        for (const m of elements)
            h = fnv(h, [m.loop, m.autoplay, m.stageMode, m.environmentMap, m.src].join('|').replaceAll(location.origin, ''));
        return { bytes, checksum: hex(h) };
    },
    async PromiseRoundTrip(index) {
        const m = document.createElement('model');
        m.src = '/m0.usdz';
        document.body.appendChild(m);
        let h = 2166136261, seq = 0, sum = 0, bytes = 0, timeouts = 0;
        const note = await settle(m.ready, 5000);
        for (let i = 0; i < 10000; ++i) {
            const p = (i & 1) ? m.pause() : m.play();
            const outcome = await settle(p, 2000);
            ++seq;
            sum += seq;
            h = fnv(h, outcome);
            if (!(i % 8)) { m.currentTime = (i % 5) * 0.25; h = fnv(h, m.paused); }
            bytes += 64;
        }
        m.remove();
        return { bytes, checksum: hex(fnv(h, sum)), note: 'ready ' + note + ', timeouts ' + timeouts };
    },
    // 4 fixed payloads swapped into one connected element, 500 times.
    async ModelLoadCycle(index) {
        const next = lcg(base + index);
        const m = document.createElement('model');
        m.ready.catch(() => { });
        document.body.appendChild(m);
        let h = 2166136261, bytes = 0; const counts = {};
        for (let i = 0; i < 500; ++i) {
            const k = next() % 4;
            const result = loaded(m, 5000);
            m.src = '/m' + k + '.usdz#c' + i;
            const kind = await result;
            h = fnv(h, kind + k); counts[kind] = (counts[kind] || 0) + 1;
            bytes += 32768;
        }
        m.remove();
        return { bytes, checksum: hex(h), note: JSON.stringify(counts) };
    },
    // 8 fixed payloads and one URL that fails, 2,000 changes; the ready promise is checked every 100th.
    async EnvironmentMapChurn(index) {
        const next = lcg(base + index);
        const m = document.createElement('model');
        m.ready.catch(() => { });
        m.src = '/m0.usdz';
        document.body.appendChild(m);
        await settle(m.ready, 5000);
        let h = 2166136261, bytes = 0;
        const counts = {};
        for (let i = 0; i < 2000; ++i) {
            const k = next() % 9;
            m.environmentMap = k === 8 ? '/bad.hdr#c' + i : '/e' + k + '.hdr#c' + i;
            h = fnv(h, m.environmentMap.replaceAll(location.origin, ''));
            bytes += 16384;
            if (i % 100 === 99) {
                const outcome = await peek(m.environmentMapReady);
                counts[outcome] = (counts[outcome] || 0) + 1;
                h = fnv(h, outcome);
            }
        }
        m.remove();
        return { bytes, checksum: hex(h), note: JSON.stringify(counts) };
    },
    // 2,700 frames navigated to a 64 KB model URL (they keep their initial document), in 90 batches of 30.
    async ModelDocumentOpen(index) {
        let h = 2166136261, bytes = 0, sample = ""; const counts = {};
        for (let batch = 0; batch < 90; ++batch) {
            // A model document fires no load event and commits no document in the frame here, so a batch of frames
            // is opened together and left for a fixed number of task turns.
            const frames = [];
            for (let i = 0; i < 30; ++i) {
                const frame = document.createElement('iframe');
                frame.src = '/doc.usdz';
                document.body.appendChild(frame);
                frames.push(frame);
            }
            // The frames never leave their initial document (the model's MIME type commits none), so there is no
            // condition to poll: a fixed number of task turns, no timer, lets the navigations run.
            for (let t = 0; t < 20; ++t)
                await turn();
            for (const frame of frames) {
                let tree = '';
                try { tree = frame.contentDocument.documentElement.outerHTML; } catch (e) { tree = 'inaccessible'; }
                h = fnv(h, tree);
                counts[tree.length] = (counts[tree.length] || 0) + 1;
                if (!sample) sample = tree.slice(0, 120);
                frame.remove();
                bytes += 65536;
            }
        }
        return { bytes, checksum: hex(h), note: JSON.stringify(counts) + ' ' + sample };
    },
    // 300 images with object-fit and aspect-ratio, in a container resized 2,200 times; each step reads every box.
    async ImageLayoutResize(index) {
        const next = lcg(base + index);
        const wrapper = document.createElement('div');
        wrapper.style.cssText = 'width:760px;overflow:hidden';
        const fits = ['fill', 'contain', 'cover', 'none', 'scale-down'], ratios = ['auto', '4 / 3', '16 / 9', '1 / 1', '3 / 4'];
        const images = [];
        for (let i = 0; i < 300; ++i) {
            const img = document.createElement('img');
            img.src = '/i' + (i % 4) + '.svg';
            img.style.cssText = 'float:left;width:' + (10 + next() % 40) + '%;height:' + (next() % 2 ? 'auto' : (30 + next() % 90) + 'px') +
                ';object-fit:' + fits[next() % 5] + ';aspect-ratio:' + ratios[next() % 5] + ';max-width:100%';
            wrapper.appendChild(img);
            images.push(img);
        }
        document.body.appendChild(wrapper);
        await Promise.all(images.map(img => img.decode().catch(() => { })));
        let h = 2166136261, bytes = 0;
        for (let step = 0; step < 2200; ++step) {
            wrapper.style.width = (300 + ((step * 37) % 9) * 60) + 'px';
            for (const img of images) {
                const r = img.getBoundingClientRect();
                h = fnv(h, [r.x, r.y, r.width, r.height, img.naturalWidth].join(','));
                bytes += 64;
            }
        }
        wrapper.remove();
        return { bytes, checksum: hex(h) };
    },
};

const bench = {
    async run(name, index) {
        if (!(name in shapes))
            throw new Error('unknown shape ' + name);
        if (name !== 'ImageLayoutResize' && !window.HTMLModelElement)
            throw new Error('HTMLModelElement is not exposed: ModelElementEnabled is off');
        const start = performance.now();
        const result = await shapes[name](index);
        result.ms = performance.now() - start;
        return result;
    },
};
)JS";

// MARK: - The page's web view.

static HTTPServer::ResponseMap pageResponses()
{
    Vector<WTF::KeyValuePair<String, String>> modelHeaders { { "Content-Type"_s, "model/vnd.usdz+zip"_s }, { "Cache-Control"_s, "no-store"_s } };
    Vector<WTF::KeyValuePair<String, String>> environmentHeaders { { "Content-Type"_s, "application/octet-stream"_s }, { "Cache-Control"_s, "no-store"_s } };
    Vector<WTF::KeyValuePair<String, String>> imageHeaders { { "Content-Type"_s, "image/svg+xml"_s }, { "Cache-Control"_s, "no-store"_s } };
    HTTPServer::ResponseMap responses;
    responses.add("/"_s, HTTPResponse(makeString("<!DOCTYPE html><body><script>"_s, String { pageScript }, "</script>"_s)));
    for (unsigned i = 0; i < 4; ++i) {
        responses.add(makeString("/m"_s, i, ".usdz"_s), HTTPResponse(Vector<WTF::KeyValuePair<String, String>> { modelHeaders }, fixedBytes(100 + i, 32768 + i * 4096).get()));
        responses.add(makeString("/i"_s, i, ".svg"_s), HTTPResponse(Vector<WTF::KeyValuePair<String, String>> { imageHeaders }, svgImage(40 + i * 30, 90 - i * 15, 40 + i * 70)));
    }
    for (unsigned i = 0; i < 8; ++i)
        responses.add(makeString("/e"_s, i, ".hdr"_s), HTTPResponse(Vector<WTF::KeyValuePair<String, String>> { environmentHeaders }, fixedBytes(200 + i, 16384).get()));
    responses.add("/doc.usdz"_s, HTTPResponse(Vector<WTF::KeyValuePair<String, String>> { modelHeaders }, fixedBytes(300, 65536).get()));
    responses.add("/bad.hdr"_s, HTTPResponse(Vector<WTF::KeyValuePair<String, String>> { environmentHeaders }, fixedBytes(400, 3).get()));
    return responses;
}

class Fixture {
public:
    Fixture()
        : m_server(pageResponses())
    {
        RetainPtr configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
        WKPreferencesSetBoolValueForKeyForTesting((__bridge WKPreferencesRef)[configuration preferences], true, WKStringCreateWithUTF8CString("ModelElementEnabled"));
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) configuration:configuration.get()]);
        [m_webView synchronouslyLoadRequest:m_server.request()];
    }

    NSDictionary *run(const Shape& shape)
    {
        NSError *error = nil;
        id result = [m_webView objectByCallingAsyncFunction:@"return await bench.run(name, index)" withArguments:@{ @"name": @(shape.name.characters()), @"index": @(shape.index) } error:&error];
        EXPECT_NULL(error);
        if (error)
            SAFE_PRINTF("script failed: %s\n", makeUTF8CString(String { error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription }));
        return [result isKindOfClass:NSDictionary.class] ? (NSDictionary *)result : nil;
    }

private:
    HTTPServer m_server;
    RetainPtr<TestWKWebView> m_webView;
};

static void runPageShape(const Shape& shape)
{
    Fixture fixture;
    NSDictionary *first = fixture.run(shape);
    ASSERT_NOT_NULL(first);
    String checksum { (NSString *)first[@"checksum"] };
    if (NSString *note = first[@"note"])
        SAFE_PRINTF("%s note: %s\n", shape.name, makeUTF8CString(String { note }));
    double milliseconds = [first[@"ms"] doubleValue];
    double bytes = [first[@"bytes"] doubleValue];
    if (runsBenchmarks()) {
        // The second pass runs in the same page, from the state the first left; it reaches the same digest.
        NSDictionary *second = fixture.run(shape);
        ASSERT_NOT_NULL(second);
        milliseconds = [second[@"ms"] doubleValue];
        bytes = [second[@"bytes"] doubleValue];
        EXPECT_WK_STREQ(checksum, String { (NSString *)second[@"checksum"] });
    } else
        EXPECT_EQ(parseInteger<uint64_t>(checksum, 16).value_or(0), shape.expectedChecksum);
    printResult(shape, milliseconds, bytes, checksum);
}

// MARK: - The in-process shapes.

class BenchRng {
public:
    explicit BenchRng(uint32_t seed)
        : m_state(seed)
    {
    }

    unsigned next()
    {
        m_state = m_state * 1664525u + 1013904223u;
        return m_state >> 8;
    }

    unsigned below(unsigned limit) { return next() % limit; }

private:
    uint32_t m_state;
};

class BenchDigest {
public:
    void mix(uint64_t value)
    {
        for (unsigned i = 0; i < 8; ++i) {
            m_value ^= (value >> (i * 8)) & 0xff;
            m_value *= 0x100000001b3ULL;
        }
    }

    void mixFloat(float value) { mix(std::bit_cast<uint32_t>(value == 0.0f ? 0.0f : value)); }

    void mixRect(const WebCore::FloatRect& rect)
    {
        mixFloat(rect.x());
        mixFloat(rect.y());
        mixFloat(rect.width());
        mixFloat(rect.height());
    }

    void mixString(const String& text)
    {
        mix(text.length());
        for (unsigned i = 0; i < text.length(); ++i)
            mix(text[i]);
    }

    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ULL };
};

struct PassResult {
    uint64_t checksum { 0 };
    uint64_t bytes { 0 };
};

constexpr unsigned replacedBoxCount = 1000;

// 1,000 canvas and SVG boxes (replaced elements with an intrinsic size or ratio) in a floated flow, each with its own
// object-fit, object-position, aspect-ratio and percentage or fixed size.
class ReplacedScene {
public:
    explicit ReplacedScene(const Shape& shape)
        : m_harness(TestPageHarness::create({ }))
    {
        BenchRng rng(0x5EED0001 + shape.index);
        constexpr ASCIILiteral fits[] = { "fill"_s, "contain"_s, "cover"_s, "none"_s, "scale-down"_s };
        constexpr ASCIILiteral positions[] = { "50% 50%"_s, "0 0"_s, "100% 0"_s, "25% 75%"_s, "10px 20px"_s };
        constexpr ASCIILiteral ratios[] = { "auto"_s, "4 / 3"_s, "16 / 9"_s, "1 / 1"_s, "auto 3 / 4"_s };
        StringBuilder body;
        for (unsigned i = 0; i < replacedBoxCount; ++i) {
            unsigned width = 20 + rng.below(160);
            unsigned height = 20 + rng.below(120);
            String style = makeString("float:left;margin:2px;max-width:100%;width:"_s, (rng.below(2) ? makeString(5 + rng.below(25), '%') : makeString(width, "px"_s)),
                ";height:"_s, (rng.below(2) ? "auto"_s : makeString(height, "px"_s)),
                ";object-fit:"_s, fits[rng.below(5)], ";object-position:"_s, positions[rng.below(5)], ";aspect-ratio:"_s, ratios[rng.below(5)], ';');
            if (i % 2)
                body.append("<canvas id=\"r"_s, i, "\" width=\""_s, width, "\" height=\""_s, height, "\" style=\""_s, style, "\"></canvas>"_s);
            else
#if ASSERT_ENABLED
                // A debug build asserts on inline SVG in a TestPage document: SMILTimeContainer::begin() requires a
                // non-utility page (Page::nonUtilityPageCount()), which a TestPage is not. Canvases stand in there.
                body.append("<canvas id=\"r"_s, i, "\" width=\""_s, width, "\" height=\""_s, height, "\" style=\""_s, style, "\"></canvas>"_s);
#else
                body.append("<svg id=\"r"_s, i, "\" viewBox=\"0 0 "_s, width, ' ', height, "\" style=\""_s, style, "\"><rect width=\"100%\" height=\"100%\"/></svg>"_s);
#endif
        }
        m_harness.loadHTML(makeString("<!DOCTYPE html><html><head><style>html, body { margin: 0; }</style></head><body><div id=\"w\" style=\"width:760px\">"_s, body.toString(), "</div></body></html>"_s));
        m_wrapper = m_harness.getElementById("w"_s);
        RELEASE_ASSERT(m_wrapper);
        for (unsigned i = 0; i < replacedBoxCount; ++i) {
            RefPtr element = m_harness.getElementById(makeString("r"_s, i));
            RELEASE_ASSERT(element);
            m_boxes.append(element.releaseNonNull());
        }
        relayout();
    }

    WebCore::Document& document() { return m_harness.document(); }
    WebCore::LocalFrameView& frameView()
    {
        auto* view = m_harness.frame().view();
        RELEASE_ASSERT(view);
        return *view;
    }

    void relayout() { document().updateLayout(); }
    void setWidth(unsigned width) { downcast<WebCore::StyledElement>(*m_wrapper).setInlineStyleProperty(WebCore::CSSPropertyID::Width, makeString(width, "px"_s)); }
    Vector<Ref<WebCore::Element>>& boxes() { return m_boxes; }

    unsigned rendererCount() const
    {
        unsigned count = 0;
        for (auto& box : m_boxes)
            count += !!box->renderer();
        return count;
    }

private:
    TestPageHarness m_harness;
    RefPtr<WebCore::Element> m_wrapper;
    Vector<Ref<WebCore::Element>> m_boxes;
};

// Keeps the optimizer from dropping repeated passes.
static volatile uint64_t benchmarkSink = 0;

template<typename Pass>
static void runInProcessShape(const Shape& shape, unsigned benchmarkPasses, Pass&& pass)
{
    MonotonicTime start = MonotonicTime::now();
    PassResult first = pass();
    uint64_t totalBytes = first.bytes;
    if (runsBenchmarks()) {
        for (unsigned i = 1; i < benchmarkPasses; ++i) {
            PassResult next = pass();
            benchmarkSink = next.checksum;
            totalBytes += next.bytes;
        }
    }
    Seconds elapsed = MonotonicTime::now() - start;
    EXPECT_GT(first.bytes, 0u);
#if ASSERT_ENABLED
    // A debug build lays out and paints canvases in place of the SVG boxes, so these digests are not comparable there.
    bool comparesChecksum = !runsBenchmarks() && shape.index != 2 && shape.index != 3;
#else
    bool comparesChecksum = !runsBenchmarks();
#endif
    if (comparesChecksum)
        EXPECT_EQ(first.checksum, shape.expectedChecksum);
    printResult(shape, elapsed.milliseconds(), static_cast<double>(totalBytes), makeString(hex(first.checksum, 16, Lowercase)));
}

} // namespace ModelElementBench

using namespace ModelElementBench;

// AttributeChurn: 2,800,000 setAttribute and removeAttribute operations on 16 <model> elements over loop, autoplay,
// stagemode, environmentmap and src (32 fixed URLs), on elements that are not connected, so that the attribute handlers and
// reflections are what runs (a src change may still start a request for one of the fixed URLs).
TEST(ModelElementBench, AttributeChurn)
{
    runPageShape({ "AttributeChurn"_s, 0, 0xeb706df7 });
}

// PromiseRoundTrip: 10,000 awaited play() and pause() calls, with currentTime writes, on one connected element. The
// camera members are not in the web API, so they are not part of the shape. Where the build's player never settles a
// call, the call times out and the digest records it.
TEST(ModelElementBench, PromiseRoundTrip)
{
    runPageShape({ "PromiseRoundTrip"_s, 1, 0xfc1cbc05 });
}

// ReplacedLayout: 1,000 replaced boxes with object-fit, object-position and aspect-ratio, laid out at three container
// widths per pass; the digest has every box's rect.
TEST(ModelElementBench, ReplacedLayout)
{
    Shape shape { "ReplacedLayout"_s, 2, 0xe57666eb33b3cc87 };
    ReplacedScene scene(shape);
    EXPECT_EQ(scene.rendererCount(), replacedBoxCount);
    runInProcessShape(shape, 220, [&] {
        BenchDigest digest;
        uint64_t bytes = 0;
        constexpr unsigned widths[] = { 520, 760, 640 };
        for (unsigned width : widths) {
            scene.setWidth(width);
            scene.relayout();
            for (auto& box : scene.boxes()) {
                digest.mixRect(box->boundingClientRect());
                digest.mix(static_cast<uint32_t>(box->offsetWidth()));
                digest.mix(static_cast<uint32_t>(box->offsetHeight()));
                bytes += 64;
            }
        }
        return PassResult { digest.value(), bytes };
    });
}

// ReplacedPaint: the same boxes painted into a display-list recorder in bands of the page, the digest being the
// display lists' text.
TEST(ModelElementBench, ReplacedPaint)
{
    Shape shape { "ReplacedPaint"_s, 3, 0x4e2ba2492b0ee756 };
    ReplacedScene scene(shape);
    EXPECT_EQ(scene.rendererCount(), replacedBoxCount);
    WebCore::IntRect documentRect = scene.document().renderView()->documentRect();
    runInProcessShape(shape, 300, [&] {
        BenchDigest digest;
        uint64_t bytes = 0;
        constexpr int bandHeight = 600;
        for (int top = 0; top < documentRect.height(); top += bandHeight) {
            WebCore::IntRect band { 0, top, 800, bandHeight };
            Ref recorder = WebCore::DisplayList::RecorderImpl::create(WebCore::FloatRect(band));
            scene.frameView().paintContents(recorder.get(), band);
            String text = recorder->takeDisplayList()->asText({ });
            digest.mixString(text);
            bytes += text.length();
        }
        return PassResult { digest.value(), bytes };
    });
}

// ImageLayoutResize: 300 images with object-fit and aspect-ratio in a container resized 2,200 times, in the web view.
TEST(ModelElementBench, ImageLayoutResize)
{
    runPageShape({ "ImageLayoutResize"_s, 4, 0x0d64c50f });
}

// ModelLoadCycle: 500 src changes among 4 fixed payloads on a connected element, each awaited to its load or error
// event.
TEST(ModelElementBench, ModelLoadCycle)
{
    runPageShape({ "ModelLoadCycle"_s, 5, 0xaf13dc35 });
}

// EnvironmentMapChurn: 2,000 environmentmap changes over 8 fixed payloads and one URL that fails.
TEST(ModelElementBench, EnvironmentMapChurn)
{
    runPageShape({ "EnvironmentMapChurn"_s, 6, 0xf9e96893 });
}

// ModelDocumentOpen: 2,700 frames navigated to a 64 KB model URL (they keep their initial document), the digest being the documents' trees.
TEST(ModelElementBench, ModelDocumentOpen)
{
    runPageShape({ "ModelDocumentOpen"_s, 7, 0xb9096469 });
}

} // namespace TestWebKitAPI
