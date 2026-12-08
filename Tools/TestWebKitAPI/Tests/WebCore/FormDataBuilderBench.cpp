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

#include "FormDataBuilderBenchInputs.h"
#include <cstdio>
#include <cstdlib>
#include <wtf/MonotonicTime.h>

// One TEST per benchmark of WebCore's form data encoders (WebCore::FormDataBuilder): URL-encoded and text/plain
// pairs, one long URL-encoded value, multipart part headers, the multipart boundary, and a realistic mix. Each calls
// the production entry points the way FormData and FormSubmission do and checks a digest of the bytes they returned.
// With WEBKIT_RUN_BENCHMARKS set it then repeats the pass a fixed number of times and prints the time taken.
//
// Each expected checksum is the digest of one pass's outputs. A test given kUnrecorded prints
// "<Name>: UNRECORDED checksum=<digest>" instead, to record a new one.

namespace TestWebKitAPI {

namespace FormDataBuilderBenchmark {

using namespace FormDataBuilderBenchInputs;

// Stands for a checksum not yet recorded.
static constexpr uint64_t kUnrecorded = 0;

template<typename Pass>
static void run(ASCIILiteral name, size_t bytes, uint64_t expected, unsigned passes, Pass&& pass)
{
    uint64_t checksum = pass();
    if (expected == kUnrecorded)
        SAFE_PRINTF("%s: UNRECORDED checksum=%016llx\n", name, static_cast<unsigned long long>(checksum));
    EXPECT_EQ(expected, checksum);
    if (!getenv("WEBKIT_RUN_BENCHMARKS"))
        return;

    unsigned mismatches = 0;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < passes; ++i) {
        if (pass() != checksum)
            ++mismatches;
    }
    Seconds elapsed = MonotonicTime::now() - start;
    EXPECT_EQ(0u, mismatches);
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, elapsed.milliseconds(),
        static_cast<double>(bytes) * passes / elapsed.microseconds(), static_cast<unsigned long long>(checksum));
}

// An empty test, to measure the cost of starting the test process.
TEST(FormDataBuilderBench, StartUp)
{
}

TEST(FormDataBuilderBench, URLEncodedPairs)
{
    auto forms = shortForms();
    run("URLEncodedPairs"_s, formBytes(forms), 0x2198746c41a4b000ULL, 8500u, [&] {
        return urlEncodedPairsPass(forms, EncodingType::FormURLEncoded);
    });
}

TEST(FormDataBuilderBench, URLEncodedLong)
{
    auto value = longMixedValue();
    run("URLEncodedLong"_s, value.size(), 0x70dce501ad05d02aULL, 2600u, [&] {
        return urlEncodedLongPass(value);
    });
}

TEST(FormDataBuilderBench, TextPlainPairs)
{
    auto forms = shortForms();
    run("TextPlainPairs"_s, formBytes(forms), 0xafcceb1255f9fcc9ULL, 10000u, [&] {
        return urlEncodedPairsPass(forms, EncodingType::TextPlain);
    });
}

TEST(FormDataBuilderBench, MultipartHeaders)
{
    auto parts = multipartParts();
    size_t bytes = 0;
    for (auto& part : parts)
        bytes += 2 * (part.name.size() + part.filename.length() + part.contentType.length());
    run("MultipartHeaders"_s, bytes, 0x79ff7a81e3f8e75bULL, 19500u, [&] {
        return multipartHeadersPass(parts);
    });
}

TEST(FormDataBuilderBench, Boundary)
{
    // The boundary's characters are random, so the checksum covers its format only.
    constexpr unsigned count = 2000;
    run("Boundary"_s, count * 38, 0x8030690166294d45ULL, 10000u, [] {
        return boundaryPass(count);
    });
}

TEST(FormDataBuilderBench, RealisticForm)
{
    auto inputs = realisticInputs();
    run("RealisticForm"_s, realisticBytes(inputs), 0x8792502415f49a22ULL, 150000u, [&] {
        return realisticFormPass(inputs);
    });
}

} // namespace FormDataBuilderBenchmark

} // namespace TestWebKitAPI
