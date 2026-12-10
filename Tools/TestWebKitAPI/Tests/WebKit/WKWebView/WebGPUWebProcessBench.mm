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
#import "WebGPUWebProcessBenchPage.h"
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <WebKit/_WKFeature.h>
#import <cstdio>
#import <cstdlib>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/text/MakeString.h>
#import <wtf/text/StringToIntegerConversion.h>

// Measures the web process's side of WebGPU (the GPU* DOM objects, their descriptor conversion and their messages to the
// GPU process) through the web platform API: a page served from a local HTTP server (a secure context) runs each
// shape's calls and returns a digest of what it read back from the GPU. Each test runs one pass and checks the digest
// against the value recorded from the C++ implementation (a shape whose value is 0 is not yet recorded and is not
// checked); with WEBKIT_RUN_BENCHMARKS=1 it runs the pass repeatedly and prints the time of the WebGPU calls (as the
// page measured them: setup, waiting for the GPU, readback and hashing are outside it) and the megabytes the pass
// moves per second, a nominal figure. Checksums are the machine's own, as the GPU's rounding and limits are.

namespace TestWebKitAPI {

using namespace WebGPUWebProcessBenchInputs;

namespace WebGPUWebProcessBench {

struct Shape {
    ASCIILiteral name;
    unsigned iterations; // passes in the timed run, chosen so that a shape runs for about a second
    uint64_t expectedChecksum;
};

static bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string(value) != "0";
}

static HTTPServer::ResponseMap pageResponses()
{
    HTTPServer::ResponseMap responses;
    responses.add("/"_s, HTTPResponse(makeString("<!DOCTYPE html><body><script>"_s, pageScript, "</script>"_s)));
    return responses;
}

// The page's web view, with WebGPU enabled. WebGPUEnabled defaults to on where ENABLE_WEBGPU_BY_DEFAULT, but the
// preference is set so that the benchmark does not depend on the platform's default.
class Fixture {
public:
    Fixture()
        : m_server(pageResponses())
    {
        RetainPtr configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
        auto preferences = [configuration preferences];
        for (_WKFeature *feature in [WKPreferences _features]) {
            if ([feature.key isEqualToString:@"WebGPUEnabled"])
                [preferences _setEnabled:YES forFeature:feature];
        }
        m_webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:configuration.get()]);
        [m_webView synchronouslyLoadRequest:m_server.request()];
    }

    // The page's reply to the script: { ms, bytes, checksum, note }, or nil with the error printed.
    NSDictionary *call(NSString *script, NSDictionary *arguments)
    {
        NSError *error = nil;
        id result = [m_webView objectByCallingAsyncFunction:script withArguments:arguments error:&error];
        EXPECT_NULL(error);
        if (error)
            SAFE_PRINTF("script failed: %s\n", makeUTF8CString(String { error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription }));
        return [result isKindOfClass:NSDictionary.class] ? (NSDictionary *)result : nil;
    }

private:
    HTTPServer m_server;
    RetainPtr<TestWKWebView> m_webView;
};

static void runPass(Fixture& fixture, const Shape& shape, unsigned pass, double* milliseconds, double* bytes, String* checksum, String* noteText)
{
    NSDictionary *reply = fixture.call(@"return await bench.run(name, pass)", @{ @"name": @(shape.name.characters()), @"pass": @(pass) });
    EXPECT_NOT_NULL(reply);
    if (!reply)
        return;
    *milliseconds += [reply[@"ms"] doubleValue];
    *bytes += [reply[@"bytes"] doubleValue];
    *checksum = String { (NSString *)reply[@"checksum"] };
    if (NSString *note = reply[@"note"])
        *noteText = String { note };
}

static void runShape(const Shape& shape)
{
    Fixture fixture;
    EXPECT_NOT_NULL(fixture.call(@"await bench.setup(name); return { ok: true }", @{ @"name": @(shape.name.characters()) }));

    double firstMilliseconds = 0;
    double firstBytes = 0;
    String checksum;
    String firstNote;
    runPass(fixture, shape, 0, &firstMilliseconds, &firstBytes, &checksum, &firstNote);
    if (firstNote.length())
        SAFE_PRINTF("%s note: %s\n", shape.name, makeUTF8CString(firstNote));
    uint64_t digest = parseInteger<uint64_t>(checksum, 16).value_or(0);
    if (shape.expectedChecksum)
        EXPECT_EQ(digest, shape.expectedChecksum);

    double milliseconds = firstMilliseconds;
    double bytes = firstBytes;
    if (runsBenchmarks()) {
        auto wallStart = MonotonicTime::now();
        milliseconds = 0;
        bytes = 0;
        for (unsigned i = 0; i < shape.iterations; ++i) {
            String passChecksum;
            String passNote;
            runPass(fixture, shape, i + 1, &milliseconds, &bytes, &passChecksum, &passNote);
            if (passChecksum != checksum)
                SAFE_PRINTF("%s pass %u differs from the first; its note: %s; the first pass's note: %s\n", shape.name, i + 1, makeUTF8CString(passNote), makeUTF8CString(firstNote));
            // Every pass ends in the same state, so every pass has the first one's digest.
            EXPECT_WK_STREQ(checksum, passChecksum);
        }
        SAFE_PRINTF("%s wall: %.0f ms over %u passes\n", shape.name, (MonotonicTime::now() - wallStart).milliseconds(), shape.iterations);
    }
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", shape.name, milliseconds, milliseconds ? bytes / (milliseconds * 1000) : 0.0, makeUTF8CString(checksum));
    fflush(stdout);
}

} // namespace WebGPUWebProcessBench

using namespace WebGPUWebProcessBench;

// The process start-up cost alone: the same process start and exit, no shape.
TEST(WebGPUWebProcessBench, StartUp)
{
}

// PREREG: one render pass of 10,000 x (setBindGroup with a dynamic offset over 4 values, setVertexBuffer, draw(3)) into 256x256 rgba8unorm.
TEST(WebGPUWebProcessBench, DrawCallEncoding)
{
    runShape({ "DrawCallEncoding"_s, 160, 0x8fc36065741657a4 });
}

// PREREG: one compute pass of 10,000 x (setBindGroup with a dynamic offset, dispatchWorkgroups(1)); a 4 KB storage buffer read back.
TEST(WebGPUWebProcessBench, ComputeDispatch)
{
    runShape({ "ComputeDispatch"_s, 70, 0x8a074fb584ab5a1c });
}

// PREREG: 10,000 queue.writeBuffer(buf, (i*64) % 65536, data64) from a Uint8Array into a 64 KB buffer.
TEST(WebGPUWebProcessBench, WriteBufferSmall)
{
    runShape({ "WriteBufferSmall"_s, 650, 0x31a1116cdef015ab });
}

// PREREG: 2,000 createBindGroup of 8 entries (4 buffers, 2 textures, 1 sampler, 1 storage texture).
TEST(WebGPUWebProcessBench, CreateBindGroups)
{
    runShape({ "CreateBindGroups"_s, 60, 0x0d977368938cd911 });
}

// PREREG: 200 createRenderPipeline of 4 vertex buffers x 4 attributes, 2 blended colour targets, depth and stencil.
TEST(WebGPUWebProcessBench, CreatePipelines)
{
    runShape({ "CreatePipelines"_s, 70, 0xf734592db4174bc4 });
}

// PREREG: copyExternalImageToTexture of a 1024x1024 ImageData and ImageBitmap into rgba8unorm and rgba16float, premultiplied and flipped: 4 copies.
TEST(WebGPUWebProcessBench, CopyExternalImage)
{
    runShape({ "CopyExternalImage"_s, 6, 0x88725c203a0fa0b1 });
}

// PREREG: 1,000 queue.submit of 4 command buffers, each with an empty pass; onSubmittedWorkDone counted.
TEST(WebGPUWebProcessBench, SubmitMany)
{
    runShape({ "SubmitMany"_s, 600, 0x91dc2c6f8d933fb4 });
}

// PREREG: 300 frames of 200 draws, 4 writeBuffers of 256 bytes, a compute pass of 16 dispatches and 1 submit.
TEST(WebGPUWebProcessBench, FrameLoop)
{
    runShape({ "FrameLoop"_s, 22, 0x4f946b69bbd3a6f8 });
}
// Buffers, textures, views, samplers, layouts, shader modules, automatic-layout and asynchronous pipelines, render bundles and an occlusion query.
TEST(WebGPUWebProcessBench, CreateResources)
{
    runShape({ "CreateResources"_s, 40, 0x04939c2f86f46172 });
}

// mapAsync (read and write, ranges), getMappedRange (2,048 ranges of one mapping: GPUBuffer::m_arrayBuffers), mappedAtCreation and unmap.
TEST(WebGPUWebProcessBench, BufferMapping)
{
    runShape({ "BufferMapping"_s, 20, 0xfd58c35775efa2bc });
}

// Invalid descriptors, commands, writes, mappings and device requests: the checksum is the text of every error.
TEST(WebGPUWebProcessBench, ValidationErrors)
{
    runShape({ "ValidationErrors"_s, 150, 0xc7bf19554812d0fc });
}

// Capacities: writeBuffer and writeTexture sizes round the 2 MB stream buffer and the 16 MB inline-or-shared-memory threshold.
TEST(WebGPUWebProcessBench, WriteBufferSizes)
{
    runShape({ "WriteBufferSizes"_s, 35, 0x58ca95255574c364 });
}

// importExternalTexture from a video element (second import: the cache hit) and from a VideoFrame, sampled and read back.
TEST(WebGPUWebProcessBench, ExternalTexture)
{
    runShape({ "ExternalTexture"_s, 60, 0x4d9c01788685334f });
}

// copyExternalImageToTexture from an image element, canvas, OffscreenCanvas, VideoFrame, ImageData, ImageBitmap and a video, into three formats.
TEST(WebGPUWebProcessBench, CopyExternalSources)
{
    runShape({ "CopyExternalSources"_s, 25, 0x30c1d96a8fccf0af });
}

} // namespace TestWebKitAPI
