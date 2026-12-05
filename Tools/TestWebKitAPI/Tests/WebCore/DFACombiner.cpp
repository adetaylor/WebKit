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

using namespace WebCore;
using namespace ContentExtensions;

namespace TestWebKitAPI {

class DFACombinerTest : public testing::Test {
public:
    virtual void SetUp()
    {
        WTF::initializeMainThread();
    }
};

TEST_F(DFACombinerTest, Basic)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ { "foo"_s }, { "bar"_s } }, 10000);
    EXPECT_EQ(static_cast<size_t>(1), combinedCounts.size());

    auto reference = dfaLiveNodeCountsForTesting({ "foo"_s, "bar"_s });
    EXPECT_EQ(reference.afterMinimization, combinedCounts.first());
}

TEST_F(DFACombinerTest, IdenticalDFAs)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ { "foo"_s }, { "foo"_s } }, 10000);
    EXPECT_EQ(static_cast<size_t>(1), combinedCounts.size());

    // The result should have the exact same size as the minimized input.
    auto reference = dfaLiveNodeCountsForTesting({ "foo"_s });
    EXPECT_EQ(reference.afterMinimization, combinedCounts.first());
}

TEST_F(DFACombinerTest, NoInput)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ }, 100000);
    EXPECT_EQ(static_cast<size_t>(0), combinedCounts.size());
}

TEST_F(DFACombinerTest, SingleInput)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ { "WebKit"_s } }, 10000);
    EXPECT_EQ(static_cast<size_t>(1), combinedCounts.size());

    auto reference = dfaLiveNodeCountsForTesting({ "WebKit"_s });
    EXPECT_EQ(reference.afterMinimization, combinedCounts.first());
}

TEST_F(DFACombinerTest, InputTooLargeForMinimumSize)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ { "foo"_s }, { "bar"_s } }, 2);
    EXPECT_EQ(static_cast<size_t>(2), combinedCounts.size());
    EXPECT_EQ(4ull, combinedCounts[0]);
    EXPECT_EQ(4ull, combinedCounts[1]);
}

TEST_F(DFACombinerTest, CombinedInputReachesMinimumSize)
{
    auto combinedCounts = combinedDFALiveNodeCountsForTesting({ { "foo"_s }, { "bar"_s }, { "WebKit"_s } }, 5);
    EXPECT_EQ(static_cast<size_t>(2), combinedCounts.size());
    EXPECT_EQ(7ull, combinedCounts[0]);
    EXPECT_EQ(6ull, combinedCounts[1]);
}

} // namespace TestWebKitAPI

#endif // ENABLE(CONTENT_EXTENSIONS)
