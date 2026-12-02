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
#import <WebKit/WKRetainPtr.h>
#import <WebKit/WKString.h>
#import <WebKit/WKWebsiteDataStorePrivate.h>
#import <WebKit/WKWebsiteDataStoreRef.h>
#import <WebKit/_WKWebsiteDataStoreConfiguration.h>
#import <cstdio>
#import <cstdlib>
#import <dlfcn.h>
#import <limits>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/cocoa/SpanCocoa.h>
#import <wtf/text/StringCommon.h>

// One TEST per shape of the stores that sit on the SQLite wrapper in the network and UI processes: the localStorage
// storage area (setItem, getItem, allItems, removeItem, clear, UTF-16 values, a corrupt file), the Private Click
// Measurement database's open and migration, the three Web Extensions stores (storage, registered scripts, declarative
// net request rules), the storage area's step-and-read loop and its cached-statement lookup, and the statistics store's
// statement mix. The service worker and wrapper shapes are in Tests/WebCore/SQLiteSwiftBench.cpp.
//
// The first 20 shapes call WebKit's stores in this process, with no page and no network process, through a table of plain
// C functions that a WebKit build may export under the name looked up below. Each function takes the shape's directory,
// its input size and a pass count and returns a 64-bit digest of what the pass observed. A function `prepare` writes the
// shape's inputs once, outside the passes, and `finish` removes them. A WebKit that does not export the table (the
// arm that is not built with it) prints "not run" for each of these shapes, and that is a pass; under
// WEBKIT_RUN_BENCHMARKS it is a failure, so a measurement never records a shape that did not run.
//
// The statistics shape goes through the data store's C API, as the network process's statistics store is reached.
//
// Each test runs one pass and checks the digest. With WEBKIT_RUN_BENCHMARKS set it repeats the pass until the measured
// number of times the shape's table entry gives and prints the time, with the bytes the pass moved in the MB/s slot. Each
// expected checksum is the digest of one pass's outputs. A test given kUnrecorded prints
// "<Name>: UNRECORDED checksum=<digest>" instead, to record a new one.

extern "C" {

typedef uint64_t (*SQLiteBenchStoreShapeFunction)(const char* directory, uint64_t inputSize, uint64_t passCount);

// The table of entry points. `run` and `shapeNames` have `shapeCount` entries each, in the order of kShapes below.
struct SQLiteBenchStoreEntries {
    uint32_t version;
    uint32_t shapeCount;
    const char* const* shapeNames;
    const SQLiteBenchStoreShapeFunction* run;
    void (*prepare)(unsigned shape, const char* directory, uint64_t inputSize);
    void (*finish)(unsigned shape, const char* directory);
};

typedef const SQLiteBenchStoreEntries* (*SQLiteBenchStoreEntriesFunction)(void);

}

namespace TestWebKitAPI::SQLiteSwiftBenchmark {

static constexpr uint64_t kUnrecorded = 0;
static constexpr unsigned kUncalibrated = 0;
static constexpr unsigned kTimeBounded = std::numeric_limits<unsigned>::max();
static constexpr uint32_t kEntriesVersion = 1;

class Hash {
public:
    void add(uint64_t word)
    {
        for (unsigned i = 0; i < 8; ++i)
            addByte(word >> (8 * i));
    }
    void add(NSString *string)
    {
        auto *data = [string dataUsingEncoding:NSUTF8StringEncoding];
        add(data.length);
        for (uint8_t byte : WTF::span(data))
            addByte(byte);
    }
    uint64_t value() const { return m_value; }

private:
    void addByte(uint8_t byte)
    {
        m_value ^= byte;
        m_value *= 1099511628211ull;
    }
    uint64_t m_value { 1469598103934665603ull };
};

// The time a pass spends in the sections it measures.
class Stopwatch {
public:
    void start() { m_start = MonotonicTime::now(); }
    void stop() { m_total += MonotonicTime::now() - m_start; }
    Seconds total() const { return m_total; }

private:
    MonotonicTime m_start;
    Seconds m_total;
};

class Measured {
public:
    explicit Measured(Stopwatch& stopwatch)
        : m_stopwatch(stopwatch)
    {
        m_stopwatch.start();
    }
    ~Measured() { m_stopwatch.stop(); }

private:
    Stopwatch& m_stopwatch;
};

static bool runningBenchmarks()
{
    return !!getenv("WEBKIT_RUN_BENCHMARKS");
}

template<typename Pass>
static void run(ASCIILiteral name, size_t bytes, uint64_t expected, unsigned passCount, Pass&& pass)
{
    Stopwatch firstPass;
    uint64_t checksum = pass(firstPass);
    if (expected == kUnrecorded)
        SAFE_PRINTF("%s: UNRECORDED checksum=%016llx\n", name, static_cast<unsigned long long>(checksum));
    EXPECT_EQ(expected, checksum);
    SAFE_PRINTF("%s: first pass %.1f ms\n", name, firstPass.total().milliseconds());
    if (!runningBenchmarks())
        return;
    if (passCount == kUncalibrated) {
        ADD_FAILURE() << name.characters() << ": no pass count";
        return;
    }

    Stopwatch stopwatch;
    unsigned passes = 0;
    unsigned mismatches = 0;
    do {
        if (pass(stopwatch) != checksum)
            ++mismatches;
        ++passes;
    } while (passCount == kTimeBounded ? stopwatch.total().seconds() < 1 : passes < passCount);
    EXPECT_EQ(0u, mismatches);
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, stopwatch.total().milliseconds(),
        static_cast<double>(bytes) * passes / stopwatch.total().microseconds(), static_cast<unsigned long long>(checksum));
}

static RetainPtr<NSURL> createTemporaryDirectory()
{
    RetainPtr directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString] isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory.get() withIntermediateDirectories:YES attributes:nil error:nil];
    return directory;
}

// ---- Stores in this process ----

// The shapes of the table, in the order the entry points use. `inputSize` is the shape's scale (items, keys, rules or calls),
// `bytes` what one pass moves, for the MB/s slot, and `passes` how many passes a benchmark run makes.
struct Shape {
    ASCIILiteral name;
    uint64_t inputSize;
    size_t bytes;
    unsigned passes;
};

static constexpr Shape kShapes[] = {
    { "LocalStorageSetItem1KB"_s, 1000, 1000 * 1024 * 2, 31 },
    { "LocalStorageSetItem1MB"_s, 4, 4 * (1 << 20) * 2, 26 },
    { "LocalStorageGetItem1KB"_s, 1000, 1000 * 1024 * 2, 33 },
    { "LocalStorageGetItem1MB"_s, 2, 2 * (1 << 20) * 2, 29 },
    { "LocalStorageAllItems1000"_s, 1000, 1000 * 100, 334 },
    { "LocalStorageRemoveItem"_s, 1000, 1000 * 100, 141 },
    { "LocalStorageClear"_s, 1000, 1000 * 100, 667 },
    { "LocalStorageUTF16Values"_s, 1000, 1000 * 200, 67 },
    { "LocalStorageOpenCorrupt"_s, 1, 64 * 1024, 40 },
    { "DatabaseUtilitiesOpenAndMigrate"_s, 2300, 2300 * 60, 117 },
    { "WebExtensionStorageSet1MB"_s, 8, 8 * (1 << 20), 13 },
    { "WebExtensionStorageGet1MB"_s, 8, 8 * (1 << 20), 14 },
    { "WebExtensionStorageGetKeys40000"_s, 40000, 40000 * 16, 228 },
    { "WebExtensionStorageBytesInUse"_s, 2000, 2000 * 1024, 244 },
    { "RegisteredScriptsUpdate100"_s, 100, 100 * 400, 87 },
    { "DeclarativeNetRequestLoad10000Rules"_s, 10000, 10000 * 120, 45 },
    { "DeclarativeNetRequestRollback"_s, 1000, 1000 * 120, 33 },
    { "StepAndRead10000Rows"_s, 10000, 10000 * 100, 67 },
    { "CachedStatementLookup"_s, 10000, 10000 * 16, 228 },
    { "LocalStorageAllItems1MB"_s, 8, 8 * (1 << 20), 81 },
};
static constexpr size_t kShapeCount = std::size(kShapes);

// The entry the WebKit build under test exports, if it does.
static const SQLiteBenchStoreEntries* storeEntries()
{
    static const SQLiteBenchStoreEntries* entries = [] -> const SQLiteBenchStoreEntries* {
        auto function = reinterpret_cast<SQLiteBenchStoreEntriesFunction>(dlsym(RTLD_DEFAULT, "SQLiteStoreHookBenchEntries"));
        if (!function)
            return nullptr;
        auto* table = function();
        if (!table || table->version != kEntriesVersion || table->shapeCount != kShapeCount)
            return nullptr;
        for (size_t i = 0; i < kShapeCount; ++i) {
            if (!equalSpans(unsafeSpan(table->shapeNames[i]), kShapes[i].name.span()))
                return nullptr;
        }
        return table;
    }();
    return entries;
}

static void storeShape(size_t index, uint64_t expected)
{
    auto& shape = kShapes[index];
    auto* entries = storeEntries();
    if (!entries || !entries->run[index]) {
        // The arm has no table: nothing ran, and the benchmark says so rather than record a time.
        SAFE_PRINTF("%s: no store entry in this WebKit; not run\n", shape.name);
        if (runningBenchmarks())
            ADD_FAILURE() << shape.name.characters() << ": no store entry in this WebKit, so the shape did not run";
        return;
    }

    RetainPtr directory = createTemporaryDirectory();
    const char* path = directory.get().path.fileSystemRepresentation;
    entries->prepare(index, path, shape.inputSize);
    run(shape.name, shape.bytes, expected, shape.passes, [&](Stopwatch& stopwatch) {
        Measured measured(stopwatch);
        return entries->run[index](path, shape.inputSize, 1);
    });
    entries->finish(index, path);
    [[NSFileManager defaultManager] removeItemAtURL:directory.get() error:nil];
}

// ---- Statistics store ----

// A persistent data store whose directories are all under one temporary directory, removed with it.
class Store {
public:
    Store()
        : m_directory(createTemporaryDirectory())
    {
        RetainPtr configuration = adoptNS([[_WKWebsiteDataStoreConfiguration alloc] initWithDirectory:m_directory.get()]);
        [configuration _setResourceLoadStatisticsDirectory:m_directory.get()];
        m_store = adoptNS([[WKWebsiteDataStore alloc] _initWithConfiguration:configuration.get()]);
    }

    ~Store()
    {
        [[NSFileManager defaultManager] removeItemAtURL:m_directory.get() error:nil];
    }

    WKWebsiteDataStore *store() { return m_store.get(); }

private:
    RetainPtr<NSURL> m_directory;
    RetainPtr<WKWebsiteDataStore> m_store;
};

static WKRetainPtr<WKStringRef> wkString(NSString *string)
{
    return adoptWK(WKStringCreateWithUTF8CString(string.UTF8String));
}

// The statistics store's statements over 300 domains: prevalence, subframe and top frame relations, the classification
// pass and the dump of everything.
static uint64_t statementMixPass(Stopwatch& stopwatch)
{
    Store store;
    [store.store() _setResourceLoadStatisticsEnabled:YES];
    auto ref = (WKWebsiteDataStoreRef)store.store();

    Hash hash;
    {
        Measured measured(stopwatch);
        for (unsigned i = 0; i < 300; ++i) {
            bool done = false;
            auto host = wkString([NSString stringWithFormat:@"https://site%u.example/", i]);
            WKWebsiteDataStoreSetStatisticsPrevalentResource(ref, host.get(), !!(i % 3), &done, [](void* context) {
                *static_cast<bool*>(context) = true;
            });
            Util::run(&done);
            WKWebsiteDataStoreSetStatisticsSubframeUnderTopFrameOrigin(ref, host.get(), wkString([NSString stringWithFormat:@"https://top%u.example/", i % 17]).get());
        }
        bool processed = false;
        WKWebsiteDataStoreStatisticsProcessStatisticsAndDataRecords(ref, &processed, [](void* context) {
            *static_cast<bool*>(context) = true;
        });
        Util::run(&processed);

        __block RetainPtr<NSString> dump;
        WKWebsiteDataStoreDumpResourceLoadStatistics(ref, (__bridge void*)^(NSString *string) { dump = string; }, [](WKStringRef string, void* context) {
            void (^block)(NSString *) = (__bridge void (^)(NSString *))context;
            auto size = WKStringGetMaximumUTF8CStringSize(string);
            Vector<char> buffer(size);
            WKStringGetUTF8CString(string, buffer.mutableSpan().data(), size);
            block([NSString stringWithUTF8String:buffer.span().data()]);
        });
        while (!dump)
            Util::spinRunLoop();
        hash.add(dump.get());
    }
    return hash.value();
}

} // namespace TestWebKitAPI::SQLiteSwiftBenchmark

namespace TestWebKitAPI {

using namespace SQLiteSwiftBenchmark;

TEST(SQLiteSwiftBench, LocalStorageSetItem1KB) { storeShape(0, 0x1a1da1eaa7038cd4ull); }
TEST(SQLiteSwiftBench, LocalStorageSetItem1MB) { storeShape(1, 0xff5c9f141f648833ull); }
TEST(SQLiteSwiftBench, LocalStorageGetItem1KB) { storeShape(2, 0x1795a84a6ad33a83ull); }
TEST(SQLiteSwiftBench, LocalStorageGetItem1MB) { storeShape(3, 0xa31e272015f12c43ull); }
TEST(SQLiteSwiftBench, LocalStorageAllItems1000) { storeShape(4, 0x2ec9761917cbe066ull); }
TEST(SQLiteSwiftBench, LocalStorageRemoveItem) { storeShape(5, 0x1795a84a6ad33a83ull); }
TEST(SQLiteSwiftBench, LocalStorageClear) { storeShape(6, 0x8954c6f06859fa62ull); }
TEST(SQLiteSwiftBench, LocalStorageUTF16Values) { storeShape(7, 0xefeac7b644316a28ull); }
TEST(SQLiteSwiftBench, LocalStorageOpenCorrupt) { storeShape(8, 0x2cc139288c2c869bull); }
TEST(SQLiteSwiftBench, DatabaseUtilitiesOpenAndMigrate) { storeShape(9, 0x51867ff4e8b0b618ull); }
TEST(SQLiteSwiftBench, WebExtensionStorageSet1MB) { storeShape(10, 0xc8ef5b917a1228a5ull); }
TEST(SQLiteSwiftBench, WebExtensionStorageGet1MB) { storeShape(11, 0x53363a160e9a6f82ull); }
TEST(SQLiteSwiftBench, WebExtensionStorageGetKeys40000) { storeShape(12, 0x6390a75e5bca1d1eull); }
TEST(SQLiteSwiftBench, WebExtensionStorageBytesInUse) { storeShape(13, 0x090fd465a552a0eeull); }
TEST(SQLiteSwiftBench, RegisteredScriptsUpdate100) { storeShape(14, 0xcc606b1a7a840e74ull); }
TEST(SQLiteSwiftBench, DeclarativeNetRequestLoad10000Rules) { storeShape(15, 0x1f4637f8bdb59993ull); }
TEST(SQLiteSwiftBench, DeclarativeNetRequestRollback) { storeShape(16, 0x08494f69abd259e4ull); }
TEST(SQLiteSwiftBench, StepAndRead10000Rows) { storeShape(17, 0x073ce47280b60fbdull); }
TEST(SQLiteSwiftBench, CachedStatementLookup) { storeShape(18, 0xab53b3092104a783ull); }
TEST(SQLiteSwiftBench, LocalStorageAllItems1MB) { storeShape(19, 0x1d69b34914a19403ull); }

TEST(SQLiteSwiftBench, ITPStatementMix)
{
    run("ITPStatementMix"_s, 300 * 200, 0x3fe297420a0fe528ull, kTimeBounded, statementMixPass);
}

} // namespace TestWebKitAPI
