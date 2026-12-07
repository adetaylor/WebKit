/*
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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

#if ENABLE(CONTENT_EXTENSIONS)

#include "Helpers/Utilities.h"
#include <WebCore/ResourceMonitorChecker.h>
#include <WebCore/ResourceMonitorThrottlerHolder.h>
#include <wtf/FileSystem.h>
#include <wtf/MainThread.h>
#include <wtf/text/StringBuilder.h>

namespace TestWebKitAPI {

using namespace WebCore;

class ResourceMonitorTest : public testing::Test {
public:
    void SetUp() override
    {
        WTF::initializeMainThread();
        m_reference = ContinuousApproximateTime::now();
    }

protected:
    ContinuousApproximateTime m_reference;
    RefPtr<ResourceMonitorThrottlerHolder> m_throttler;
    String m_persistenceDirectory;

    void prepareThrottler(size_t count, Seconds duration, size_t maxHosts, bool withPersistence = false)
    {
        if (withPersistence)
            m_throttler = ResourceMonitorThrottlerHolder::create(temporaryDatabasePath(), count, duration, maxHosts);
        else
            m_throttler = ResourceMonitorThrottlerHolder::create(count, duration, maxHosts);
    }

    void prepareThrottler(bool withPersistence = false)
    {
        if (withPersistence)
            m_throttler = ResourceMonitorThrottlerHolder::create(temporaryDatabasePath());
        else
            m_throttler = ResourceMonitorThrottlerHolder::create();
    }

    void disposeThrottler()
    {
        m_throttler = nullptr;
    }

    ResourceMonitorThrottlerHolder* throttler()
    {
        return m_throttler.get();
    }

    ContinuousApproximateTime now()
    {
        auto t = m_reference;
        m_reference += 1_ms;
        return t;
    }

    ContinuousApproximateTime later(Seconds delta)
    {
        m_reference += delta;
        return m_reference;
    }

    bool tryAccess(const String& host, ContinuousApproximateTime time)
    {
        bool result;
        bool completed = false;
        m_throttler->tryAccess(host, time, [&] (bool wasGranted) {
            result = wasGranted;
            completed = true;
        });

        Util::run(&completed);

        return result;
    }

    String& temporaryDatabasePath()
    {
        if (m_persistenceDirectory.isEmpty())
            m_persistenceDirectory = FileSystem::createTemporaryDirectory(@"ResourceMonitor");
        return m_persistenceDirectory;
    }
};

TEST_F(ResourceMonitorTest, ThrottlerBasic)
{
    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 1);

    auto host = "example.com"_s;

    // first access must be okay.
    EXPECT_TRUE(tryAccess(host, now()));
    // second one is alse okay.
    EXPECT_TRUE(tryAccess(host, now()));
    // but third one is not okay because size is 2.
    EXPECT_FALSE(tryAccess(host, now()));

    // after duration, it should be okay.
    EXPECT_TRUE(tryAccess(host, later(1_s)));
}

TEST_F(ResourceMonitorTest, ThrottlerMaxHosts)
{
    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2);

    auto host1 = "h1.example.com"_s;
    auto host2 = "h2.example.com"_s;
    auto host3 = "h3.example.com"_s;

    // make host1 inaccessible.
    EXPECT_TRUE(tryAccess(host1, now()));
    EXPECT_TRUE(tryAccess(host1, now()));
    EXPECT_FALSE(tryAccess(host1, now()));

    // host2 is accessible and still host1 is not.
    EXPECT_TRUE(tryAccess(host2, now()));
    EXPECT_FALSE(tryAccess(host1, now()));

    // host3 is accessible and host1 is now also accessible because of the max host.
    EXPECT_TRUE(tryAccess(host3, now()));
    EXPECT_TRUE(tryAccess(host1, now()));
}

TEST_F(ResourceMonitorTest, ThrottlerHostsAccessedAtTheSameTime)
{
    prepareThrottler(/* size */ 1, /* duration */ 1_s, /* maxHosts */ 2);

    auto hostA = "a.example"_s;
    auto hostB = "b.example"_s;
    auto hostC = "c.example"_s;
    auto time = now();

    EXPECT_TRUE(tryAccess(hostA, time));
    EXPECT_TRUE(tryAccess(hostB, time + 1_ms));
    // A third host makes the throttler forget the host with the oldest newest access, hostA.
    EXPECT_TRUE(tryAccess(hostC, time + 2_ms));
    EXPECT_TRUE(tryAccess(hostA, time + 3_ms));
    EXPECT_FALSE(tryAccess(hostC, time + 3_ms));
}

TEST_F(ResourceMonitorTest, ThrottlerLeastRecentAccessedHostWillBeRemoved)
{
    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2);

    auto host1 = "h1.example.com"_s;
    auto host2 = "h2.example.com"_s;
    auto host3 = "h3.example.com"_s;

    // host1 is the oldest access.
    EXPECT_TRUE(tryAccess(host1, now()));

    // make host2 inaccessible
    EXPECT_TRUE(tryAccess(host2, now()));
    EXPECT_TRUE(tryAccess(host2, now()));
    EXPECT_FALSE(tryAccess(host2, now()));

    // make host1 inaccessible and this is the most recent access.
    EXPECT_TRUE(tryAccess(host1, now()));
    EXPECT_FALSE(tryAccess(host1, now()));

    // host3 is accessible. In this access, lest recent host is removed.
    EXPECT_TRUE(tryAccess(host3, now()));
    // host1 is the oldest, but recent than host2. Still it is blocked.
    EXPECT_FALSE(tryAccess(host1, now()));
    // host2 is the least recent access and removed in host3 access. So it is accessible.
    EXPECT_TRUE(tryAccess(host2, now()));
}

TEST_F(ResourceMonitorTest, ThrottlerEmptyHostname)
{
    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2);

    auto emptyHost = ""_s;

    // Accessing with an empty hostname should not crash.
    EXPECT_FALSE(tryAccess(emptyHost, now()));
}

TEST_F(ResourceMonitorTest, ThrottlerPersistence)
{
    auto host = "example.com"_s;

    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2, /* withPersistence */ true);

    // first access must be okay.
    EXPECT_TRUE(tryAccess(host, now()));
    // second one is alse okay.
    EXPECT_TRUE(tryAccess(host, now()));
    // but third one is not okay because size is 2.
    EXPECT_FALSE(tryAccess(host, now()));

    disposeThrottler();

    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2, /* withPersistence */ true);

    // recover all history from database so still third one is not okay because size is 2.
    EXPECT_FALSE(tryAccess(host, now()));
}

TEST_F(ResourceMonitorTest, ThrottlerCreateAndDelete)
{
    // Shouldn't crash with immediate disposal.
    prepareThrottler(true);
    disposeThrottler();

    EXPECT_FALSE(throttler());
}

// Defined in ContentExtensions.cpp.
ContentExtensions::ContentExtensionsBackend makeBackend(String&&);

static ContentExtensions::ResourceLoadInfo scriptLoad(const URL& url)
{
    return { url, url, url, ContentExtensions::ResourceType::Script };
}

static ResourceMonitorEligibility checkerEligibility(ASCIILiteral urlString)
{
    auto result = ResourceMonitorEligibility::Unsure;
    bool completed = false;
    ResourceMonitorChecker::checkEligibility(scriptLoad(URL { urlString }), [&](ResourceMonitorEligibility eligibility) {
        result = eligibility;
        completed = true;
    });
    Util::run(&completed);
    return result;
}

TEST_F(ResourceMonitorTest, CheckerTakesRuleListsInOrder)
{
    // The checker lives for the process, and its rule list timeout starts at its first use, so this test needs a
    // process of its own, as run-api-tests gives each test. It leaves the second list set.
    auto firstList = makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"first-list\"}}]"_s);
    auto secondList = makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"second-list\"}}]"_s);

    bool pendingCompleted = false;
    auto pendingEligibility = ResourceMonitorEligibility::Unsure;
    ResourceMonitorChecker::checkEligibility(scriptLoad(URL { "https://example.com/first-list"_s }), [&](ResourceMonitorEligibility eligibility) {
        pendingEligibility = eligibility;
        pendingCompleted = true;
    });

    // Set two rule lists back to back. The waiting query is answered by the first, and later queries by the second.
    ResourceMonitorChecker::setContentRuleList(WTF::move(firstList));
    ResourceMonitorChecker::setContentRuleList(WTF::move(secondList));

    Util::run(&pendingCompleted);
    EXPECT_EQ(pendingEligibility, ResourceMonitorEligibility::Eligible);

    EXPECT_EQ(checkerEligibility("https://example.com/first-list"_s), ResourceMonitorEligibility::NotEligible);
    EXPECT_EQ(checkerEligibility("https://example.com/second-list"_s), ResourceMonitorEligibility::Eligible);
}

TEST_F(ResourceMonitorTest, CheckerJobTakesTheRuleListOfItsCall)
{
    // The checker lives for the process, so this test needs a process of its own, as run-api-tests gives each test.
    // A first list is taken before the test starts timing anything, so no query below waits for a list or a timeout.
    ResourceMonitorChecker::setContentRuleList(makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"busy\"}}]"_s));
    EXPECT_EQ(checkerEligibility("https://example.com/busy"_s), ResourceMonitorEligibility::Eligible);

    auto firstList = makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"first-list\"}}]"_s);
    auto secondList = makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"second-list\"}}]"_s);

    // Keep the checker's work queue busy: each of these queries matches a long URL there, which takes far longer than
    // the main thread takes to post it, so the queue is still answering them when both lists below have been set.
    StringBuilder longPath;
    longPath.append("https://example.com/"_s);
    for (unsigned i = 0; i < 64 * 1024; ++i)
        longPath.append('a');
    longPath.append("/busy"_s);
    URL longURL { longPath.toString() };
    URL shortURL { "https://example.com/"_s };
    constexpr unsigned busyQueryCount = 100;
    unsigned busyEligibleCount = 0;
    for (unsigned i = 0; i < busyQueryCount; ++i) {
        ResourceMonitorChecker::checkEligibility({ longURL, shortURL, shortURL, ContentExtensions::ResourceType::Script }, [&](ResourceMonitorEligibility eligibility) {
            if (eligibility == ResourceMonitorEligibility::Eligible)
                ++busyEligibleCount;
        });
    }

    // Each list's job is queued behind the busy queries, and the query between the two calls behind the first list's
    // job, so it is answered by the first list even though the second has arrived before that job runs.
    ResourceMonitorChecker::setContentRuleList(WTF::move(firstList));
    bool firstCompleted = false;
    auto firstEligibility = ResourceMonitorEligibility::Unsure;
    ResourceMonitorChecker::checkEligibility(scriptLoad(URL { "https://example.com/first-list"_s }), [&](ResourceMonitorEligibility eligibility) {
        firstEligibility = eligibility;
        firstCompleted = true;
    });
    ResourceMonitorChecker::setContentRuleList(WTF::move(secondList));

    EXPECT_EQ(checkerEligibility("https://example.com/first-list"_s), ResourceMonitorEligibility::NotEligible);
    EXPECT_TRUE(firstCompleted);
    EXPECT_EQ(firstEligibility, ResourceMonitorEligibility::Eligible);
    EXPECT_EQ(busyEligibleCount, busyQueryCount);
    EXPECT_EQ(checkerEligibility("https://example.com/second-list"_s), ResourceMonitorEligibility::Eligible);
}

TEST_F(ResourceMonitorTest, CheckerAnswersWithDefaultAfterTimeoutThenTakesRuleList)
{
    // The checker lives for the process, and its rule list timeout starts at its first use, so this test needs a
    // process of its own, as run-api-tests gives each test. The timeout starts with the query below, and the test
    // waits it out, 10 seconds.
    bool pendingCompleted = false;
    auto pendingEligibility = ResourceMonitorEligibility::Unsure;
    ResourceMonitorChecker::checkEligibility(scriptLoad(URL { "https://example.com/blocked"_s }), [&](ResourceMonitorEligibility eligibility) {
        pendingEligibility = eligibility;
        pendingCompleted = true;
    });

    // No rule list comes, so only the timeout answers the waiting query, with the default eligibility.
    Util::run(&pendingCompleted);
    EXPECT_EQ(pendingEligibility, ResourceMonitorEligibility::NotEligible);

    // After the timeout and before any rule list, a query is answered at once with the default, not kept waiting.
    bool completed = false;
    auto eligibility = ResourceMonitorEligibility::Unsure;
    ResourceMonitorChecker::checkEligibility(scriptLoad(URL { "https://example.com/blocked"_s }), [&](ResourceMonitorEligibility result) {
        eligibility = result;
        completed = true;
    });
    EXPECT_TRUE(Util::runFor(&completed, 1_s));
    EXPECT_EQ(eligibility, ResourceMonitorEligibility::NotEligible);

    // A rule list set after the timeout is still taken.
    ResourceMonitorChecker::setContentRuleList(makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"blocked\"}}]"_s));
    EXPECT_EQ(checkerEligibility("https://example.com/blocked"_s), ResourceMonitorEligibility::Eligible);
}

TEST_F(ResourceMonitorTest, CheckerKeepsRuleListPastTimeout)
{
    // The checker lives for the process, and its rule list timeout starts at its first use, so this test needs a
    // process of its own, as run-api-tests gives each test. The timeout starts with the rule list set below.
    ResourceMonitorChecker::setContentRuleList(makeBackend("[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"blocked\"}}]"_s));
    EXPECT_EQ(checkerEligibility("https://example.com/blocked"_s), ResourceMonitorEligibility::Eligible);

    // The timeout passes with a rule list set, which it leaves in place.
    Util::runFor(11_s);
    EXPECT_EQ(checkerEligibility("https://example.com/blocked"_s), ResourceMonitorEligibility::Eligible);
    EXPECT_EQ(checkerEligibility("https://example.com/other"_s), ResourceMonitorEligibility::NotEligible);
}

TEST_F(ResourceMonitorTest, ThrottlerClearAllData)
{
    auto host = "example.com"_s;

    prepareThrottler(/* size */ 1, /* duration */ 1_s, /* maxHosts */ 2, /* withPersistence */ true);

    EXPECT_TRUE(tryAccess(host, now()));
    EXPECT_FALSE(tryAccess(host, now()));

    bool cleared = false;
    throttler()->clearAllData([&] {
        cleared = true;
    });
    Util::run(&cleared);

    // The hosts and the records are gone, so the host is granted again; reopened, the database holds only that access.
    EXPECT_TRUE(tryAccess(host, now()));
    disposeThrottler();
    prepareThrottler(/* size */ 1, /* duration */ 1_s, /* maxHosts */ 2, /* withPersistence */ true);
    EXPECT_FALSE(tryAccess(host, now()));
}

TEST_F(ResourceMonitorTest, ThrottlerDestroyBeforeReply)
{
    prepareThrottler(/* size */ 2, /* duration */ 1_s, /* maxHosts */ 2);

    // A holder destroyed with its calls queued still calls each handler, whether or not they ran before.
    bool accessCompleted = false;
    throttler()->tryAccess("example.com"_s, now(), [&](bool) {
        accessCompleted = true;
    });
    bool clearCompleted = false;
    throttler()->clearAllData([&] {
        clearCompleted = true;
    });
    disposeThrottler();

    Util::run(&accessCompleted);
    Util::run(&clearCompleted);
    EXPECT_FALSE(throttler());
}

TEST_F(ResourceMonitorTest, ThrottlerKeepsItsWorkQueueThroughManyCalls)
{
    prepareThrottler(/* size */ 1, /* duration */ 1_s, /* maxHosts */ 2);

    // Each clear and access goes through the holders' shared work queue, and thousands of them must leave that queue
    // alive and in order: every clear makes the host accessible once more.
    auto host = "example.com"_s;
    for (unsigned i = 0; i < 3000; ++i) {
        @autoreleasepool {
            bool cleared = false;
            throttler()->clearAllData([&] {
                cleared = true;
            });
            Util::run(&cleared);
            EXPECT_TRUE(tryAccess(host, now()));
        }
    }

    // A new holder's jobs, which the C++ dispatches onto the same queue, still run, in order with the accesses.
    disposeThrottler();
    prepareThrottler(/* size */ 1, /* duration */ 1_s, /* maxHosts */ 2);
    throttler()->setCountPerDuration(2, 1_s);
    EXPECT_TRUE(tryAccess(host, now()));
    EXPECT_TRUE(tryAccess(host, now()));
    EXPECT_FALSE(tryAccess(host, now()));
}

} // namespace TestWebKitAPI

#endif // ENABLE(CONTENT_EXTENSIONS)
