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

#if OS(WINDOWS) || OS(DARWIN)

#include "Helpers/Test.h"
#include "NetworkCacheTestSupport.h"
#include <string>
#include <vector>
#include <wtf/FileSystem.h>
#include <wtf/text/CString.h>
#include <wtf/text/WTFString.h>

// Proves the test-support layer exported by WebKit2.dll reaches the network cache's own entry points.

namespace TestWebKitAPI {

static constexpr uint64_t testSessionID = 4242;
static constexpr uint8_t testSalt[8] = { 1, 2, 3, 4, 5, 6, 7, 8 };

static String makeTemporaryDirectory()
{
    auto path = FileSystem::createTemporaryFile("NetworkCacheReach"_s);
    FileSystem::deleteFile(path);
    return path;
}

TEST(NetworkCacheReach, StoreAndRetrieve)
{
    auto directory = makeTemporaryDirectory();
    ASSERT_TRUE(NCTSInstallSession(testSessionID, 0));
    auto cache = NCTSCacheOpen(reinterpret_cast<const char*>(makeUTF8CString(directory).span().data()), 1, testSessionID);
    ASSERT_NE(cache, 0u);

    NCTSRequest request { "http://example.com/a.js", nullptr, nullptr, nullptr, 2 /* ReturnCacheDataElseLoad */, -1, 0, 1 };
    NCTSResponse response { "http://example.com/a.js", "text/javascript", 200, "Cache-Control: max-age=3600\nContent-Type: text/javascript\n" };
    const uint8_t body[] = { 'h', 'e', 'l', 'l', 'o', ' ', 'c', 'a', 'c', 'h', 'e' };
    EXPECT_EQ(NCTSCacheStore(cache, &request, &response, body, sizeof(body)), 1);

    NCTSRetrieveResult result;
    char text[4096];
    size_t textLength = 0;
    uint8_t out[64];
    EXPECT_EQ(NCTSCacheRetrieve(cache, &request, &result, text, sizeof(text), &textLength, out, sizeof(out)), 0);
    EXPECT_EQ(result.found, 1);
    ASSERT_EQ(result.bodyLength, sizeof(body));
    EXPECT_TRUE(equalSpans(std::span { out }.first(sizeof(body)), std::span { body }));
    EXPECT_GT(textLength, 0u);

    // The write finishes on the IO queue; a traverse sees the record on disk once it has.
    NCTSCacheFlush(cache);
    size_t count = 0;
    for (unsigned attempt = 0; attempt < 100000 && !count; ++attempt)
        count = NCTSCacheTraverse(cache, [](void*, const char*, const uint8_t*, size_t, size_t) { }, nullptr);
    EXPECT_EQ(count, 1u);

    NCTSCacheClear(cache);
    EXPECT_EQ(NCTSCacheRetrieve(cache, &request, &result, text, sizeof(text), &textLength, out, sizeof(out)), 0);
    EXPECT_EQ(result.found, 0);

    NCTSCacheClose(cache);
    FileSystem::deleteNonEmptyDirectory(directory);
}

TEST(NetworkCacheReach, KeyHashAndEntryRoundTrip)
{
    const char16_t identifier[] = u"http://example.com/";
    const char16_t empty[] = u"";
    const char16_t type[] = u"Resource";
    uint8_t hash[20], partitionHash[20];
    char hashString[40];
    EXPECT_EQ(NCTSKeyHash(empty, 0, type, 8, empty, 0, identifier, 19, testSalt, 1, hash, partitionHash, hashString), 40u);
    uint8_t parsed[20];
    EXPECT_EQ(NCTSKeyStringToHash(u"0123456789ABCDEF0123456789ABCDEF01234567", 40, parsed), 1);
    EXPECT_EQ(NCTSKeyStringToHash(u"0123", 4, parsed), 0);

    NCTSResponse response { "http://example.com/", "text/html", 200, "Cache-Control: max-age=60\n" };
    const uint8_t body[] = { 1, 2, 3, 4, 5 };
    uint8_t record[1024];
    size_t headerLength = 0;
    uint8_t bodyHash[20];
    int hasBodyHash = 0;
    auto total = NCTSEntryEncode("", "Resource", "", "http://example.com/", testSalt, &response, "Accept: */*\n", body, sizeof(body), record, sizeof(record), &headerLength, bodyHash, &hasBodyHash);
    ASSERT_GT(total, 0);
    ASSERT_LE(static_cast<size_t>(total), sizeof(record));
    char text[4096];
    size_t textLength = 0, bodyLength = 0;
    uint8_t out[16];
    EXPECT_EQ(NCTSEntryDecode("", "Resource", "", "http://example.com/", testSalt, 1000.0, record, headerLength, record + headerLength, total - headerLength, hasBodyHash ? bodyHash : nullptr, text, sizeof(text), &textLength, out, sizeof(out), &bodyLength), 0);
    EXPECT_EQ(bodyLength, sizeof(body));
    EXPECT_TRUE(equalSpans(std::span { out }.first(sizeof(body)), std::span { body }));
    // A flipped header byte fails the decode, except a padding byte, which the persistence checksum does not cover: where the
    // padding falls depends on the platform's encoding of the response, so flip each byte and count.
    unsigned refused = 0;
    for (size_t i = 0; i < headerLength; ++i) {
        record[i] ^= 0xFF;
        if (NCTSEntryDecode("", "Resource", "", "http://example.com/", testSalt, 1000.0, record, headerLength, record + headerLength, total - headerLength, hasBodyHash ? bodyHash : nullptr, text, sizeof(text), &textLength, out, sizeof(out), &bodyLength) == -1)
            ++refused;
        record[i] ^= 0xFF;
    }
    EXPECT_GT(refused, headerLength * 3 / 4);
}

struct TraverseExState {
    unsigned count { 0 };
    size_t bodyLength { 0 };
};

TEST(NetworkCacheReach, DiskStateKeysRecordsAndCoders)
{
    auto directory = makeTemporaryDirectory();
    ASSERT_TRUE(NCTSInstallSession(testSessionID, 0));
    auto utf8Directory = makeUTF8CString(directory);
    auto path = reinterpret_cast<const char*>(utf8Directory.span().data());
    // RegisterNotify is refused: the notification handler would keep the cache's raw pointer past its life.
    EXPECT_EQ(NCTSCacheOpen(path, 2, testSessionID), 0u);
    auto cache = NCTSCacheOpen(path, 1, testSessionID);
    ASSERT_NE(cache, 0u);

    char text[4096];
    EXPECT_GT(NCTSCacheRecordsPath(cache, text, sizeof(text)), 0);

    // A body over the inline limit is stored as a blob; the barrier makes the files observable.
    std::vector<uint8_t> big(40000, 7);
    NCTSRequest request { "http://example.com/big.bin", nullptr, nullptr, nullptr, 2, -1, 0, 1 };
    NCTSResponse response { "http://example.com/big.bin", "application/octet-stream", 200, "Cache-Control: max-age=3600\n" };
    EXPECT_EQ(NCTSCacheStore(cache, &request, &response, big.data(), big.size()), 1);
    EXPECT_EQ(NCTSCacheSync(cache), 0);
    TraverseExState state;
    auto count = NCTSCacheTraverseEx(cache, 3, [](void* context, const char* type, const char*, const char* identifier, const uint8_t*, double, size_t, size_t bodyLength, const char*, unsigned, double, double) {
        auto& state = *static_cast<TraverseExState*>(context);
        ++state.count;
        state.bodyLength = bodyLength;
        EXPECT_STREQ(type, "Resource");
        EXPECT_STREQ(identifier, "http://example.com/big.bin");
    }, &state);
    EXPECT_EQ(count, 1u);
    EXPECT_EQ(state.count, 1u);

    // A record encoded and read back with the cache's salt; a flipped byte is refused.
    const uint8_t header[] = { 9, 8, 7, 6 };
    const uint8_t body[] = { 1, 2, 3 };
    uint8_t file[1024];
    auto length = NCTSRecordEncode(cache, "", "Resource", "", "http://example.com/r", 1000.0, header, sizeof(header), body, sizeof(body), nullptr, file, sizeof(file));
    ASSERT_GT(length, 0);
    ASSERT_LE(static_cast<size_t>(length), sizeof(file));
    EXPECT_GT(NCTSRecordRead(cache, file, length, text, sizeof(text)), 0);
    EXPECT_TRUE(String::fromLatin1(text).contains("timestampMs=1000\n"_s));
    EXPECT_TRUE(String::fromLatin1(text).contains("header=09080706\n"_s));
    file[length - 1] ^= 0xFF;
    EXPECT_EQ(NCTSRecordRead(cache, file, length, text, sizeof(text)), -1);

    // Key and coder round trips.
    uint8_t keyBytes[512];
    auto keyLength = NCTSKeyEncode("", "Resource", "", "http://example.com/", testSalt, 1, keyBytes, sizeof(keyBytes));
    ASSERT_GT(keyLength, 0);
    EXPECT_GT(NCTSKeyDecode(keyBytes, keyLength, text, sizeof(text)), 0);
    uint8_t again[512];
    EXPECT_EQ(NCTSCoderRoundTrip(0, keyBytes, keyLength, again, sizeof(again)), keyLength);
    EXPECT_TRUE(equalSpans(std::span { again }.first(keyLength), std::span { keyBytes }.first(keyLength)));
    EXPECT_EQ(NCTSCoderRoundTrip(0, keyBytes, keyLength - 1, again, sizeof(again)), -1);

    // A subresources entry whose infos are non-transient, and a compression dictionary record.
    uint8_t record[4096];
    size_t headerLength = 0;
    auto subresources = NCTSSubresourcesEncodeEx("", "SubResources", "", "http://example.com/", testSalt, "http://example.com/a.js|http://example.com/|2|Accept: */*", 2, record, sizeof(record), &headerLength);
    ASSERT_GT(subresources, 0);
    auto described = NCTSSubresourcesDecode("", "SubResources", "", "http://example.com/", testSalt, 1000.0, record, headerLength, text, sizeof(text));
    ASSERT_GT(described, 0);
    EXPECT_TRUE(String::fromLatin1(text).contains("transient=0"_s));
    auto dictionary = NCTSCompressionDictionaryEncode("", "CompressionDictionary", "", "http://example.com/d", testSalt, "/app/*", "id1", 1u << 1, 4102444800000.0, body, sizeof(body), record, sizeof(record), &headerLength);
    ASSERT_GT(dictionary, 0);
    EXPECT_GT(NCTSCompressionDictionaryDecode("", "CompressionDictionary", "", "http://example.com/d", testSalt, 1000.0, record, headerLength, record + headerLength, dictionary - headerLength, text, sizeof(text)), 0);
    EXPECT_TRUE(String::fromLatin1(text).contains("match=/app/*"_s));

    // The prefetch cache keeps a response until taken.
    NCTSRequest prefetch { "http://example.com/p", nullptr, nullptr, nullptr, 0, -1, 0, 1 };
    NCTSResponse prefetchResponse { "http://example.com/p", "text/plain", 200, nullptr };
    EXPECT_EQ(NCTSPrefetchStore(&prefetch, &prefetchResponse, body, sizeof(body)), 1);
    size_t textLength = 0, bodyLength = 0;
    uint8_t out[8];
    EXPECT_EQ(NCTSPrefetchTake("http://example.com/p", text, sizeof(text), &textLength, out, sizeof(out), &bodyLength), 1);
    EXPECT_EQ(bodyLength, sizeof(body));
    EXPECT_EQ(NCTSPrefetchTake("http://example.com/p", text, sizeof(text), &textLength, out, sizeof(out), &bodyLength), 0);

    NCTSCacheClose(cache);
    FileSystem::deleteNonEmptyDirectory(directory);
}

TEST(NetworkCacheReach, UseDecisionAge)
{
    // A host process cannot create a NetworkSession where web push is on (it reads the parent process connection).
    // (TestsController prints a skipped test as a failure, so this returns instead.)
    if (!NCTSInstallSession(4343, 1))
        return;
    NCTSRequest request { "http://example.com/a.js", nullptr, nullptr, nullptr, 0, -1, 0, 1 };
    NCTSResponse response { "http://example.com/a.js", "text/javascript", 200, "Cache-Control: max-age=3600\n" };
    // The same decision at the same age whatever the clock: nowMs - timestampMs is the age, 100 s then 7200 s against max-age 3600.
    int fresh = NCTSUseDecision(4343, &request, &response, nullptr, 1000000.0, 1100500.0, 0);
    int fresh2 = NCTSUseDecision(4343, &request, &response, nullptr, 5000000.0, 5100500.0, 0);
    EXPECT_GE(fresh, 0);
    EXPECT_EQ(fresh, fresh2);
    // Fresh at 100 s, validated or refused at 7200 s: the age moves the decision.
    EXPECT_NE(fresh, NCTSUseDecision(4343, &request, &response, nullptr, 1000000.0, 1000000.0 + 7200500.0, 0));
    EXPECT_EQ(NCTSUseDecision(4343, &request, &response, nullptr, 1000000.0, 1000000.0 + 7200500.0, 0), NCTSUseDecision(4343, &request, &response, nullptr, 9000000.0, 9000000.0 + 7200500.0, 0));
    EXPECT_EQ(NCTSUseDecision(4343, &request, &response, nullptr, 1000.0, __builtin_nan(""), 0), -1);
}

// Every export survives nil pointers (safe Swift can pass nil without `unsafe`): the guards return 0/-1 where an unguarded export reads or writes at address 0.
TEST(NetworkCacheReach, NilPointersAreRefused)
{
    char entryText[64];
    size_t entryTextLength = 0, entryBodyLength = 0;
    EXPECT_EQ(NCTSKeyHash(nullptr, 0, nullptr, 0, nullptr, 0, nullptr, 0, nullptr, 0, nullptr, nullptr, nullptr), 0u);
    EXPECT_EQ(NCTSKeyStringToHash(nullptr, 40, nullptr), 0);
    EXPECT_EQ(NCTSEntryDecode(nullptr, nullptr, nullptr, nullptr, nullptr, 0, nullptr, 0, nullptr, 0, nullptr, nullptr, 0, nullptr, nullptr, 0, nullptr), -1);
    EXPECT_EQ(NCTSSubresourcesDecode(nullptr, nullptr, nullptr, nullptr, nullptr, 0, nullptr, 0, nullptr, 0), -1);
    // A null pointer with a length above 0 is refused by the decode functions.
    EXPECT_EQ(NCTSEntryDecode("", "Resource", "", "http://example.com/", testSalt, 0, nullptr, 8, nullptr, 0, nullptr, entryText, sizeof(entryText), &entryTextLength, nullptr, 0, &entryBodyLength), -1);
    EXPECT_EQ(NCTSEntryDecode("", "Resource", "", "http://example.com/", testSalt, 0, testSalt, 8, nullptr, 8, nullptr, entryText, sizeof(entryText), &entryTextLength, nullptr, 0, &entryBodyLength), -1);
    EXPECT_EQ(NCTSSubresourcesDecode("", "SubResources", "", "http://example.com/", testSalt, 0, nullptr, 8, entryText, sizeof(entryText)), -1);
    // The three exports that build records, and the blob export, refuse all-nil arguments.
    EXPECT_EQ(NCTSEntryEncode(nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, 0, nullptr, 0, nullptr, nullptr, nullptr), -1);
    EXPECT_EQ(NCTSSubresourcesEncode(nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, 0, nullptr), -1);
    EXPECT_EQ(NCTSBlobAddGet(nullptr, nullptr, nullptr, 0, nullptr, nullptr, 0, nullptr), -1);
    // A null pointer with length 0 is an empty range, as before.
    const char16_t type[] = u"Resource";
    uint8_t hash[20], partitionHash[20];
    char hashString[40];
    EXPECT_EQ(NCTSKeyHash(nullptr, 0, type, 8, nullptr, 0, nullptr, 0, testSalt, 0, hash, partitionHash, hashString), 40u);
    // One nil among valid arguments.
    EXPECT_EQ(NCTSKeyHash(nullptr, 0, type, 8, nullptr, 0, nullptr, 0, testSalt, 0, hash, nullptr, hashString), 0u);
    EXPECT_EQ(NCTSKeyHash(nullptr, 3, type, 8, nullptr, 0, nullptr, 0, testSalt, 0, hash, partitionHash, hashString), 0u);
}

// The facade prints a time as whole milliseconds with a defined conversion: NaN prints 0 and infinities clamp to the long long range.
TEST(NetworkCacheReach, TimestampPrintingIsDefined)
{
    NCTSResponse response { "http://example.com/", "text/html", 200, "Cache-Control: max-age=60\n" };
    const uint8_t body[] = { 1, 2, 3 };
    uint8_t record[1024];
    size_t headerLength = 0;
    uint8_t bodyHash[20];
    int hasBodyHash = 0;
    auto total = NCTSEntryEncode("", "Resource", "", "http://example.com/", testSalt, &response, nullptr, body, sizeof(body), record, sizeof(record), &headerLength, bodyHash, &hasBodyHash);
    ASSERT_GT(total, 0);
    // The decode takes the record's timestamp from the caller (the record's own timestamp is not in the entry's header).
    auto timestampLine = [&](double timestampMs) {
        char text[4096];
        size_t textLength = 0, bodyLength = 0;
        uint8_t out[16];
        EXPECT_EQ(NCTSEntryDecode("", "Resource", "", "http://example.com/", testSalt, timestampMs, record, headerLength, record + headerLength, total - headerLength, hasBodyHash ? bodyHash : nullptr, text, sizeof(text), &textLength, out, sizeof(out), &bodyLength), 0);
        std::string all(text, std::min(textLength, sizeof(text)));
        auto start = all.find("timestampMs=");
        EXPECT_NE(start, std::string::npos);
        return all.substr(start, all.find('\n', start) - start);
    };
    EXPECT_EQ(timestampLine(1000.0), std::string("timestampMs=1000"));
    EXPECT_EQ(timestampLine(__builtin_nan("")), std::string("timestampMs=0"));
    EXPECT_EQ(timestampLine(__builtin_inf()), std::string("timestampMs=9223372036854775807"));
    EXPECT_EQ(timestampLine(-__builtin_inf()), std::string("timestampMs=-9223372036854775808"));
    EXPECT_EQ(timestampLine(1e300), std::string("timestampMs=9223372036854775807"));
}

} // namespace TestWebKitAPI

#endif // OS(WINDOWS) || OS(DARWIN)
