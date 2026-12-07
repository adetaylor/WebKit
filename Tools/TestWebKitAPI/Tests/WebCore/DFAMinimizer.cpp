/*
 * Copyright (C) 2015 Apple Inc. All rights reserved.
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

#include <WebCore/ContentExtensionsTesting.h>
#include <wtf/MainThread.h>

namespace TestWebKitAPI {

class DFAMinimizerTest : public testing::Test {
public:
    virtual void SetUp()
    {
        WTF::initializeMainThread();
    }
};

TEST_F(DFAMinimizerTest, BasicSearch)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ ".*foo"_s, ".*bar"_s, ".*bang"_s });
    EXPECT_EQ(8ull, counts.beforeMinimization);
    EXPECT_EQ(7ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, MergeSuffixes)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ ".*aaa"_s, ".*aab"_s, ".*aba"_s, ".*abb"_s, ".*baa"_s, ".*bab"_s, ".*bba"_s, ".*bbb"_s });
    EXPECT_EQ(12ull, counts.beforeMinimization);
    EXPECT_EQ(4ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, MergeInfixes)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ ".*aaakit"_s, ".*aabkit"_s, ".*abakit"_s, ".*abbkit"_s, ".*baakit"_s, ".*babkit"_s, ".*bbakit"_s, ".*bbbkit"_s });
    EXPECT_EQ(15ull, counts.beforeMinimization);
    EXPECT_EQ(7ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, FallbackTransitionsWithDifferentiatorDoNotMerge1)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^a.a"_s, "^b.a"_s, "^bac"_s, "^bbc"_s, "^BCC"_s });
    EXPECT_EQ(6ull, counts.beforeMinimization);
    EXPECT_EQ(6ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, FallbackTransitionsWithDifferentiatorDoNotMerge2)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^bbc"_s, "^BCC"_s, "^a.a"_s, "^b.a"_s });
    EXPECT_EQ(6ull, counts.beforeMinimization);
    EXPECT_EQ(6ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, FallbackTransitionsWithDifferentiatorDoNotMerge3)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^a.c"_s, "^b.c"_s, "^baa"_s, "^bba"_s, "^BCA"_s });
    EXPECT_EQ(6ull, counts.beforeMinimization);
    EXPECT_EQ(6ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, FallbackTransitionsWithDifferentiatorDoNotMerge4)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^baa"_s, "^bba"_s, "^BCA"_s, "^a.c"_s, "^b.c"_s });
    EXPECT_EQ(6ull, counts.beforeMinimization);
    EXPECT_EQ(6ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, FallbackTransitionsToOtherNodeInSameGroupDoesNotDifferentiateGroup)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^aac"_s, "^a.c"_s, "^b.c"_s });
    EXPECT_EQ(5ull, counts.beforeMinimization);
    EXPECT_EQ(4ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, SimpleFallBackTransitionDifferentiator1)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^a.bc.de"_s, "^a.bd.ef"_s });
    EXPECT_EQ(11ull, counts.beforeMinimization);
    EXPECT_EQ(11ull, counts.afterMinimization);
}

TEST_F(DFAMinimizerTest, SimpleFallBackTransitionDifferentiator2)
{
    auto counts = WebCore::ContentExtensions::dfaLiveNodeCountsForTesting({ "^cb."_s, "^db.b"_s });
    EXPECT_EQ(7ull, counts.beforeMinimization);
    EXPECT_EQ(7ull, counts.afterMinimization);
}

} // namespace TestWebKitAPI

#endif // ENABLE(CONTENT_EXTENSIONS)
