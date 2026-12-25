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

#if ENABLE(APPLE_PAY)

#import "Helpers/Test.h"
#import <WebCore/ApplePayLineItem.h>
#import <WebCore/PaymentSummaryItems.h>
#import <pal/spi/cocoa/PassKitSPI.h>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/text/MakeString.h>

namespace TestWebKitAPI {

static WebCore::ApplePayLineItem makeLineItem(WebCore::ApplePayLineItem::Type type)
{
    WebCore::ApplePayLineItem lineItem;
    lineItem.type = type;
    lineItem.label = "Shipping"_s;
    lineItem.amount = "4.99"_s;
    return lineItem;
}

// WebCore and PassKit order Pending and Final differently, so the mapping must not be a cast.
TEST(PaymentSummaryItems, LineItemType)
{
    using enum WebCore::ApplePayLineItem::Type;

    EXPECT_EQ([WebCore::platformSummaryItem(makeLineItem(Pending)) type], PKPaymentSummaryItemTypePending);
    EXPECT_EQ([WebCore::platformSummaryItem(makeLineItem(Final)) type], PKPaymentSummaryItemTypeFinal);
#if ENABLE(APPLE_PAY_ESTIMATED_LINE_ITEM)
    EXPECT_EQ([WebCore::platformSummaryItem(makeLineItem(Estimated)) type], PKPaymentSummaryItemTypeEstimated);
#endif
}

// A digest over the label, amount and type of each summary item of an array, the same for every implementation.
static uint64_t digest(NSArray *items)
{
    uint64_t state = 0xcbf29ce484222325ULL;
    auto add = [&](uint64_t value) {
        for (unsigned shift = 0; shift < 64; shift += 8) {
            state ^= (value >> shift) & 0xff;
            state *= 0x100000001b3ULL;
        }
    };
    add(items.count);
    for (PKPaymentSummaryItem *item in items) {
        add(static_cast<uint64_t>(item.type));
        for (NSString *string in @[ item.label, item.amount.stringValue ]) {
            add(string.length);
            for (NSUInteger i = 0; i < string.length; ++i)
                add([string characterAtIndex:i]);
        }
    }
    return state;
}

// The summary items of a request with a total and 16 line items. Run with WEBKIT_RUN_BENCHMARKS set, it times the passes.
TEST(PaymentsBench, SummaryItems16)
{
    WebCore::ApplePayLineItem total;
    total.label = "Total"_s;
    total.amount = "1234.56"_s;
    Vector<WebCore::ApplePayLineItem> lineItems;
    for (unsigned i = 0; i < 16; ++i) {
        WebCore::ApplePayLineItem item;
        item.label = makeString("Item "_s, i + 1);
        item.amount = makeString(i * 37 % 500, '.', pad('0', 2, i * 13 % 100));
        lineItems.append(WTF::move(item));
    }
    constexpr uint64_t expected = 0xc87cb183dd7c5550ULL;
    uint64_t checksum = 0;
    @autoreleasepool {
        checksum = digest(WebCore::platformSummaryItems(total, lineItems).get());
    }
    SAFE_PRINTF("SummaryItems16: checksum=%016llx\n", static_cast<unsigned long long>(checksum));
    EXPECT_EQ(expected, checksum);
    if (!getenv("WEBKIT_RUN_BENCHMARKS") || getenv("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    constexpr unsigned passes = 20000;
    size_t bytes = total.label.length() + total.amount.length();
    for (auto& item : lineItems)
        bytes += item.label.length() + item.amount.length();
    // The passes build the array and release it, as a request's conversion does: the digest of one is checked above.
    unsigned mismatches = 0;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < passes; ++i) {
        @autoreleasepool {
            if (WebCore::platformSummaryItems(total, lineItems).get().count != 17)
                ++mismatches;
        }
    }
    Seconds elapsed = MonotonicTime::now() - start;
    EXPECT_EQ(0u, mismatches);
    SAFE_PRINTF("SummaryItems16: %.1f ms %.1f MB/s checksum=%016llx\n", elapsed.milliseconds(), static_cast<double>(bytes) * passes / elapsed.microseconds(), static_cast<unsigned long long>(checksum));
}

} // namespace TestWebKitAPI

#endif // ENABLE(APPLE_PAY)
