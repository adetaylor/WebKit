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

#include "SwiftLoggingBenchSupport.h"
#include "Test.h"
#include <WebCore/IDBCursorInfo.h>
#include <WebCore/IDBDatabaseIdentifier.h>
#include <WebCore/IDBDatabaseInfo.h>
#include <WebCore/IDBError.h>
#include <WebCore/IDBGetAllRecordsData.h>
#include <WebCore/IDBGetAllResult.h>
#include <WebCore/IDBGetRecordData.h>
#include <WebCore/IDBGetResult.h>
#include <WebCore/IDBIndexInfo.h>
#include <WebCore/IDBIterateCursorData.h>
#include <WebCore/IDBKeyData.h>
#include <WebCore/IDBKeyPath.h>
#include <WebCore/IDBKeyRangeData.h>
#include <WebCore/IDBObjectStoreInfo.h>
#include <WebCore/IDBResourceIdentifier.h>
#include <WebCore/IDBResultData.h>
#include <WebCore/IDBTransactionInfo.h>
#include <WebCore/IDBValue.h>
#include <WebCore/IndexKey.h>
#include <WebCore/IndexedDB.h>
#include <WebCore/ThreadSafeDataBuffer.h>
#include <cstdlib>
#include <mach/mach.h>
#include <wtf/LoggerHelper.h>
#include <wtf/MonotonicTime.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/Seconds.h>
#include <wtf/StdLibExtras.h>
#include "TestWebKitAPILibrary-Swift.h" // NOLINT(build/include_order)

#undef LOG_CHANNEL_PREFIX
#define LOG_CHANNEL_PREFIX Bench

namespace SwiftLoggingBenchSupport {

WTFLogChannel BenchSwiftLogging = { WTFLogChannelState::On, "SwiftLoggingBench", WTFLogLevel::Debug, OS_LOG_DEFAULT };

static const void* loggerOwner()
{
    static char owner;
    return &owner;
}

WTF::Logger& benchLogger()
{
    static NeverDestroyed<Ref<WTF::Logger>> logger = WTF::Logger::create(loggerOwner());
    return logger.get().get();
}

ConvertedSite::ConvertedSite(uint64_t logIdentifier)
    : m_configuration { logIdentifier }
    , m_logger { benchLogger() }
{
}

WTFLogChannel& ConvertedSite::logChannel() const
{
    return BenchSwiftLogging;
}

bool ConvertedSite::willLogAlways() const
{
    return m_logger->enabled();
}

void ConvertedSite::logAlways(const String& message) const
{
    m_logger->logAlways(logChannel(), message);
}

ConvertedSite& convertedSite()
{
    static NeverDestroyed<ConvertedSite> site { benchIdentifier() };
    return site.get();
}

} // namespace SwiftLoggingBenchSupport

namespace TestWebKitAPI {

using namespace SwiftLoggingBenchSupport;
using TestWebKitAPILibrary::SwiftLoggingBench;

namespace SwiftLoggingBenchmark {

namespace Recorded {

constexpr uint64_t disabled = 0xda0edbc335abaf71ull;
constexpr uint64_t noObserver = 0x1d05a58b85bb17a1ull;
constexpr uint64_t alwaysWithObserver = 0x97156ae3dd1166e3ull;
constexpr uint64_t convertedSiteWithObserver = 0xe7bf80de312ce6f4ull;

} // namespace Recorded

constexpr uint64_t disabledCalls = 1000000;
constexpr uint64_t emittingCalls = 10000;
constexpr unsigned memoryPasses = 3;
constexpr double bytesPerCall = 4;

class Digest {
public:
    void add(uint64_t value)
    {
        for (unsigned byte = 0; byte < 8; ++byte)
            addByte(static_cast<uint8_t>(value >> (8 * byte)));
    }

    void addCodeUnit(char16_t codeUnit)
    {
        addByte(static_cast<uint8_t>(codeUnit));
        addByte(static_cast<uint8_t>(codeUnit >> 8));
    }

    uint64_t value() const { return m_value; }

private:
    void addByte(uint8_t byte)
    {
        m_value ^= byte;
        m_value *= 0x100000001b3ull;
    }

    uint64_t m_value { 0xcbf29ce484222325ull };
};

class BenchObserver final : public WTF::Logger::Observer {
public:
    void didLogMessage(const WTFLogChannel& channel, WTFLogLevel, std::optional<WTFLogLocation>, Vector<JSONLogValue>&& values) final
    {
        if (&channel != &BenchSwiftLogging)
            return;
        for (auto& value : values) {
            for (unsigned index = 0; index < value.value.length(); ++index)
                m_digest.addCodeUnit(value.value[index]);
        }
        m_digest.addCodeUnit(0xFFFF);
    }

    uint64_t take() { return std::exchange(m_digest, { }).value(); }

private:
    Digest m_digest;
};

static BenchObserver& benchObserver()
{
    static NeverDestroyed<BenchObserver> observer;
    return observer.get();
}

static os_log_t benchOSLog()
{
    static os_log_t log = os_log_create(LOG_CHANNEL_WEBKIT_SUBSYSTEM, "SwiftLoggingBench");
    return log;
}

struct ShapeState {
    WTFLogChannelState state { WTFLogChannelState::On };
    WTFLogLevel level { WTFLogLevel::Debug };
    bool loggerEnabled { true };
    bool quietHandle { false };
    bool observer { false };
};

class ScopedShapeState {
    WTF_MAKE_NONCOPYABLE(ScopedShapeState);
public:
    explicit ScopedShapeState(const ShapeState& shape)
        : m_observer { shape.observer }
    {
        apply(shape);
        if (m_observer)
            WTF::Logger::addObserver(benchObserver());
    }

    ~ScopedShapeState()
    {
        if (m_observer)
            WTF::Logger::removeObserver(benchObserver());
        apply({ });
    }

private:
    static void apply(const ShapeState& shape)
    {
        BenchSwiftLogging.state = shape.state;
        BenchSwiftLogging.level = shape.level;
        BenchSwiftLogging.osLogChannel = shape.quietHandle ? OS_LOG_DISABLED : benchOSLog();
        benchLogger().setEnabled(loggerOwner(), shape.loggerEnabled);
    }

    bool m_observer;
};

class BenchSite final : public LoggerHelper {
public:
    const WTF::Logger& logger() const final { return benchLogger(); }
    ASCIILiteral logClassName() const final { return benchClassName(); }
    WTFLogChannel& logChannel() const final { return BenchSwiftLogging; }
    uint64_t logIdentifier() const final { return benchIdentifier(); }

    NEVER_INLINE uint64_t releaseLogNotRecorded(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            RELEASE_LOG_DEBUG(SwiftLogging, "value %llu", static_cast<unsigned long long>(index));
            clobberMemory();
        }
        return count;
    }

    NEVER_INLINE uint64_t debugLogChannelOff(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            LOG(SwiftLogging, "value %llu", static_cast<unsigned long long>(index));
            clobberMemory();
        }
        return count;
    }

    NEVER_INLINE uint64_t alwaysLoggerDisabled(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            ALWAYS_LOG(LOGIDENTIFIER, "value ", index);
            clobberMemory();
        }
        return count;
    }

    NEVER_INLINE uint64_t infoBelowChannelLevel(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            INFO_LOG(LOGIDENTIFIER, "value ", index);
            clobberMemory();
        }
        return count;
    }

    NEVER_INLINE uint64_t alwaysNoObserver(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            ALWAYS_LOG(LOGIDENTIFIER, "value ", index);
            clobberMemory();
        }
        return count;
    }

    NEVER_INLINE uint64_t alwaysWithObserver(uint64_t count)
    {
        for (uint64_t index = 0; index < count; ++index) {
            ALWAYS_LOG(LOGIDENTIFIER, "value ", index);
            clobberMemory();
        }
        return count;
    }
};

static BenchSite& benchSite()
{
    static NeverDestroyed<BenchSite> site;
    return site.get();
}

template<uint64_t (BenchSite::*pass)(uint64_t)>
static uint64_t onBenchSite(uint64_t calls)
{
    return (benchSite().*pass)(calls);
}

using Pass = uint64_t (*)(uint64_t);

struct Arm {
    ASCIILiteral name;
    Pass pass;
};

static uint64_t runPass(const Arm& arm, uint64_t calls)
{
    benchObserver().take();
    Digest digest;
    digest.add(arm.pass(calls));
    digest.add(benchObserver().take());
    return digest.value();
}

struct Footprint {
    uint64_t now { 0 };
    uint64_t peak { 0 };
};

static Footprint footprint()
{
    task_vm_info_data_t info { };
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS)
        return { };
    return { info.phys_footprint, static_cast<uint64_t>(info.ledger_phys_footprint_peak) };
}

static long long added(uint64_t value, uint64_t baseline)
{
    return static_cast<long long>(value) - static_cast<long long>(baseline);
}

static void measureMemory(ASCIILiteral shape, const Arm& arm, uint64_t calls)
{
    auto baseline = footprint();
    for (unsigned pass = 0; pass < memoryPasses; ++pass)
        arm.pass(calls);
    auto after = footprint();
    benchObserver().take();
    SAFE_PRINTF("MEM %s.%s passes %u baseline %llu peak-added %lld retained %lld\n", shape, arm.name, memoryPasses,
        static_cast<unsigned long long>(baseline.now), added(after.peak, baseline.now), added(after.now, baseline.now));
}

static void report(ASCIILiteral shape, const Arm& arm, Seconds timed, size_t passes, uint64_t calls, uint64_t checksum)
{
    SAFE_PRINTF("%s.%s: %.1f ms %.3f MB/s checksum=%016llx\n", shape, arm.name, timed.milliseconds(),
        static_cast<double>(passes * calls) * bytesPerCall / timed.microseconds(), static_cast<unsigned long long>(checksum));
}

static void runShape(ASCIILiteral shape, uint64_t recorded, uint64_t calls, const ShapeState& state, const Arm& reference, const Arm& swift)
{
    ScopedShapeState scope { state };

    auto checksum = runPass(reference, calls);
    auto swiftChecksum = runPass(swift, calls);
    EXPECT_EQ(recorded, checksum);
    EXPECT_EQ(checksum, swiftChecksum);
    if (recorded != checksum || checksum != swiftChecksum) {
        SAFE_PRINTF("%s: checksum=%016llx %s=%016llx (recorded %016llx)\n", shape, static_cast<unsigned long long>(checksum),
            swift.name, static_cast<unsigned long long>(swiftChecksum), static_cast<unsigned long long>(recorded));
    }

    measureMemory(shape, reference, calls);
    measureMemory(shape, swift, calls);

    if (!getenv("WEBKIT_RUN_BENCHMARKS") || getenv("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    Seconds referenceTimed;
    Seconds swiftTimed;
    size_t passes = 0;
    size_t mismatches = 0;
    do {
        bool referenceFirst = !(passes % 2);
        for (unsigned turn = 0; turn < 2; ++turn) {
            bool isReference = referenceFirst == !turn;
            auto start = MonotonicTime::now();
            auto passChecksum = runPass(isReference ? reference : swift, calls);
            (isReference ? referenceTimed : swiftTimed) += MonotonicTime::now() - start;
            mismatches += passChecksum != checksum;
        }
        ++passes;
    } while (passes < 3 || referenceTimed < 1_s || swiftTimed < 1_s);
    EXPECT_EQ(0u, mismatches);

    report(shape, reference, referenceTimed, passes, calls, checksum);
    report(shape, swift, swiftTimed, passes, calls, checksum);
}

} // namespace SwiftLoggingBenchmark

using namespace SwiftLoggingBenchmark;

TEST(SwiftLoggingBench, ReleaseLogNotRecorded)
{
    runShape("ReleaseLogNotRecorded"_s, Recorded::disabled, disabledCalls, { },
        { "Cxx"_s, onBenchSite<&BenchSite::releaseLogNotRecorded> },
        { "Swift"_s, SwiftLoggingBench::releaseLogNotRecorded });
}

TEST(SwiftLoggingBench, DebugLogChannelOff)
{
    runShape("DebugLogChannelOff"_s, Recorded::disabled, disabledCalls, { .state = WTFLogChannelState::Off },
        { "Cxx"_s, onBenchSite<&BenchSite::debugLogChannelOff> },
        { "Swift"_s, SwiftLoggingBench::debugLogChannelOff });
}

TEST(SwiftLoggingBench, AlwaysLoggerDisabled)
{
    runShape("AlwaysLoggerDisabled"_s, Recorded::disabled, disabledCalls, { .loggerEnabled = false },
        { "Cxx"_s, onBenchSite<&BenchSite::alwaysLoggerDisabled> },
        { "Swift"_s, SwiftLoggingBench::alwaysLoggerDisabled });
}

TEST(SwiftLoggingBench, InfoBelowChannelLevel)
{
    runShape("InfoBelowChannelLevel"_s, Recorded::disabled, disabledCalls, { .level = WTFLogLevel::Error },
        { "Cxx"_s, onBenchSite<&BenchSite::infoBelowChannelLevel> },
        { "Swift"_s, SwiftLoggingBench::infoBelowChannelLevel });
}

TEST(SwiftLoggingBench, AlwaysNoObserver)
{
    runShape("AlwaysNoObserver"_s, Recorded::noObserver, emittingCalls, { .quietHandle = true },
        { "Cxx"_s, onBenchSite<&BenchSite::alwaysNoObserver> },
        { "Swift"_s, SwiftLoggingBench::alwaysNoObserver });
}

TEST(SwiftLoggingBench, AlwaysWithObserver)
{
    runShape("AlwaysWithObserver"_s, Recorded::alwaysWithObserver, emittingCalls, { .quietHandle = true, .observer = true },
        { "Cxx"_s, onBenchSite<&BenchSite::alwaysWithObserver> },
        { "Swift"_s, SwiftLoggingBench::alwaysWithObserver });
}

TEST(SwiftLoggingBench, ConvertedSiteDisabled)
{
    runShape("ConvertedSiteDisabled"_s, Recorded::disabled, disabledCalls, { .loggerEnabled = false },
        { "Shim"_s, SwiftLoggingBench::convertedSiteThroughShim },
        { "Swift"_s, SwiftLoggingBench::convertedSiteThroughLogContext });
}

TEST(SwiftLoggingBench, ConvertedSiteNoObserver)
{
    runShape("ConvertedSiteNoObserver"_s, Recorded::noObserver, emittingCalls, { .quietHandle = true },
        { "Shim"_s, SwiftLoggingBench::convertedSiteThroughShim },
        { "Swift"_s, SwiftLoggingBench::convertedSiteThroughLogContext });
}

TEST(SwiftLoggingBench, ConvertedSiteWithObserver)
{
    runShape("ConvertedSiteWithObserver"_s, Recorded::convertedSiteWithObserver, emittingCalls, { .quietHandle = true, .observer = true },
        { "Shim"_s, SwiftLoggingBench::convertedSiteThroughShim },
        { "Swift"_s, SwiftLoggingBench::convertedSiteThroughLogContext });
}

} // namespace TestWebKitAPI
