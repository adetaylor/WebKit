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

#if ENABLE(WK_WEB_EXTENSIONS)

#import "Helpers/Test.h"
#import <WebKit/_WKWebExtensionDeclarativeNetRequestTranslator.h>
#import <cstdio>
#import <cstdlib>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/cocoa/SpanCocoa.h>

// The Declarative Net Request shape of ContentRuleListsBench (ContentRuleListsBench.cpp has the rest): extension
// rulesets, as their JSON files, read and translated into content rule list JSON as a web extension context does
// when it loads its rules. It runs one pass and checks its checksum; with WEBKIT_RUN_BENCHMARKS=1 it then times a
// fixed number of passes and prints "<Test>: <ms> ms <MB/s> MB/s checksum=<checksum>".

namespace TestWebKitAPI {

namespace ContentRuleListsBenchDeclarativeNetRequest {

static bool shouldRunBenchmark()
{
    auto* value = std::getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && *value != '0';
}

class Digest {
public:
    void add(std::span<const uint8_t> bytes)
    {
        for (auto byte : bytes) {
            m_value ^= byte;
            m_value *= 0x100000001b3ULL;
        }
    }

    void add(uint64_t value) { add(asByteSpan(value)); }
    void add(NSData *data) { add(span(data)); }
    void add(NSString *string) { add([string dataUsingEncoding:NSUTF8StringEncoding]); }

    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ULL };
};

// xorshift64*, as ContentRuleListsBenchInputs.h.
class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }

    unsigned below(unsigned bound)
    {
        m_state ^= m_state >> 12;
        m_state ^= m_state << 25;
        m_state ^= m_state >> 27;
        return static_cast<unsigned>((m_state * 0x2545f4914f6cdd1dULL) % bound);
    }

private:
    uint64_t m_state;
};

// One rule of each kind the translator handles in turn, every sixteenth one invalid in one of the ways it refuses.
static NSDictionary *makeRule(NSInteger ruleID, Random& random)
{
    NSNumber *identifier = @(ruleID);
    NSNumber *priority = @(1 + random.below(5));
    unsigned n = random.below(100000);
    switch (ruleID % 16) {
    case 0:
        return @{ @"id": identifier, @"priority": priority, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"||ads%ld.example^", (long)ruleID], @"resourceTypes": @[ @"script", @"image" ] } };
    case 1:
        return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"|https://cdn%u.example/ad*.js|", n] } };
    case 2:
        return @{ @"id": identifier, @"priority": priority, @"action": @{ @"type": @"block" }, @"condition": @{ @"regexFilter": [NSString stringWithFormat:@"^https?://[^/]*track%ld\\.net/[a-z]+", (long)ruleID], @"resourceTypes": @[ @"xmlhttprequest", @"ping" ] } };
    case 3:
        return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"requestDomains": @[ [NSString stringWithFormat:@"pixel%u.example", n], @"metrics.example" ], @"excludedRequestDomains": @[ @"ok.metrics.example" ] } };
    case 4:
        return @{ @"id": identifier, @"priority": priority, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"/beacon/", @"initiatorDomains": @[ [NSString stringWithFormat:@"site%u.example", n % 500] ], @"excludedInitiatorDomains": @[ @"partner.example" ], @"domainType": @"thirdParty" } };
    case 5:
        return @{ @"id": identifier, @"priority": @2, @"action": @{ @"type": @"allow" }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"||ads%ld.example/allowed", (long)(ruleID - 5)], @"domainType": @"firstParty" } };
    case 6:
        return @{ @"id": identifier, @"priority": @3, @"action": @{ @"type": @"allowAllRequests" }, @"condition": @{ @"requestDomains": @[ [NSString stringWithFormat:@"trusted%u.example", n % 200] ], @"resourceTypes": @[ @"main_frame" ] } };
    case 7:
        return @{ @"id": identifier, @"action": @{ @"type": @"upgradeScheme" }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"|http://legacy%u.example", n], @"resourceTypes": @[ @"main_frame", @"sub_frame", @"stylesheet" ] } };
    case 8:
        return @{ @"id": identifier, @"priority": priority, @"action": @{ @"type": @"redirect", @"redirect": @{ @"url": [NSString stringWithFormat:@"https://redirect.example/%u", n] } }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"||old%u.example/", n], @"resourceTypes": @[ @"script" ] } };
    case 9:
        return @{ @"id": identifier, @"action": @{ @"type": @"redirect", @"redirect": @{ @"extensionPath": @"/replacement.js" } }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"widget%u.js", n], @"resourceTypes": @[ @"script" ] } };
    case 10:
        return @{ @"id": identifier, @"action": @{ @"type": @"redirect", @"redirect": @{ @"regexSubstitution": @"https://mirror.example/\\1" } }, @"condition": @{ @"regexFilter": [NSString stringWithFormat:@"^https://r%u\\.example/(.*)", n], @"resourceTypes": @[ @"image" ] } };
    case 11:
        return @{ @"id": identifier, @"action": @{ @"type": @"redirect", @"redirect": @{ @"transform": @{ @"scheme": @"https", @"host": @"clean.example", @"queryTransform": @{ @"removeParams": @[ @"utm_source", @"fbclid" ], @"addOrReplaceParams": @[ @{ @"key": @"ref", @"value": @"ext" } ] } } } }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"||links%u.example", n % 1000], @"resourceTypes": @[ @"main_frame" ] } };
    case 12:
        return @{ @"id": identifier, @"priority": priority, @"action": @{ @"type": @"modifyHeaders", @"requestHeaders": @[ @{ @"header": @"X-Requested-By", @"operation": @"set", @"value": @"ext" }, @{ @"header": @"Referer", @"operation": @"remove" } ], @"responseHeaders": @[ @{ @"header": @"X-Note", @"operation": @"append", @"value": @"seen" } ] }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"api%u.example", n % 300], @"resourceTypes": @[ @"xmlhttprequest" ] } };
    case 13:
        return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": [NSString stringWithFormat:@"/Upload%u", n], @"isUrlFilterCaseSensitive": @YES, @"excludedResourceTypes": @[ @"main_frame", @"media" ], @"requestMethods": @[ @"post", @"put" ] } };
    case 14:
        return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"*/telemetry*", @"excludedRequestMethods": @[ @"get" ], @"domains": @[ [NSString stringWithFormat:@"app%u.example", n % 100] ], @"excludedDomains": @[ @"debug.example" ] } };
    default:
        switch ((ruleID / 16) % 8) {
        case 0:
            return @{ @"priority": priority, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"no-id" } };
        case 1:
            return @{ @"id": identifier, @"action": @{ @"type": @"explode" }, @"condition": @{ @"urlFilter": @"bad-type" } };
        case 2:
            return @{ @"id": identifier, @"action": @{ @"type": @"allowAllRequests" }, @"condition": @{ @"urlFilter": @"frames-only", @"resourceTypes": @[ @"script" ] } };
        case 3:
            return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"bad-domain-type", @"domainType": @"secondParty" } };
        case 4:
            return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"regexFilter": @"(unclosed" } };
        case 5:
            return @{ @"id": identifier, @"priority": @0, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"zero-priority" } };
        case 6:
            return @{ @"id": identifier, @"action": @{ @"type": @"redirect", @"redirect": @{ } }, @"condition": @{ @"urlFilter": @"empty-redirect" } };
        default:
            return @{ @"id": identifier, @"action": @{ @"type": @"block" }, @"condition": @{ @"urlFilter": @"both", @"regexFilter": @"both" } };
        }
    }
}

static NSDictionary<NSString *, NSData *> *makeRulesets(uint64_t& bytes)
{
    Random random { 0xd17 };
    NSMutableDictionary<NSString *, NSData *> *rulesets = [NSMutableDictionary dictionary];
    for (NSString *name in @[ @"static-ads", @"static-privacy", @"_dynamic", @"_session" ]) {
        NSUInteger count = [name hasPrefix:@"static"] ? 2000 : 250;
        NSMutableArray *rules = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 1; i <= count; ++i)
            [rules addObject:makeRule(i, random)];
        rulesets[name] = [NSJSONSerialization dataWithJSONObject:rules options:NSJSONWritingSortedKeys error:nil];
    }
    rulesets[@"broken"] = [@"[{\"id\": 1, \"action\": " dataUsingEncoding:NSUTF8StringEncoding];
    rulesets[@"not-an-array"] = [@"{\"id\": 1}" dataUsingEncoding:NSUTF8StringEncoding];

    bytes = 0;
    for (NSData *data in rulesets.allValues)
        bytes += data.length;
    return rulesets;
}

static void runPass(NSDictionary<NSString *, NSData *> *rulesets, Digest& digest)
{
    @autoreleasepool {
        NSArray *readErrors;
        auto *jsonObjects = [_WKWebExtensionDeclarativeNetRequestTranslator jsonObjectsFromData:rulesets errorStrings:&readErrors];
        NSArray *translateErrors;
        auto *rules = [_WKWebExtensionDeclarativeNetRequestTranslator translateRules:jsonObjects errorStrings:&translateErrors];

        digest.add(static_cast<uint64_t>(rules.count));
        digest.add([NSJSONSerialization dataWithJSONObject:rules options:NSJSONWritingSortedKeys error:nil]);
        for (NSArray *errors in @[ readErrors ?: @[ ], translateErrors ?: @[ ] ]) {
            digest.add(static_cast<uint64_t>(errors.count));
            // The order of rulesets in a dictionary is not fixed, so neither is the order of their errors.
            for (NSString *error in [errors sortedArrayUsingSelector:@selector(compare:)])
                digest.add(error);
        }
    }
}

} // namespace ContentRuleListsBenchDeclarativeNetRequest

TEST(ContentRuleListsBench, DNRTranslate)
{
    using namespace ContentRuleListsBenchDeclarativeNetRequest;
    uint64_t bytes;
    RetainPtr rulesets = makeRulesets(bytes);

    Digest digest;
    runPass(rulesets.get(), digest);
    uint64_t checksum = digest.value();

    if (shouldRunBenchmark()) {
        constexpr unsigned benchmarkPasses = 15;
        Digest scratch;
        auto start = WTF::MonotonicTime::now();
        for (unsigned i = 0; i < benchmarkPasses; ++i)
            runPass(rulesets.get(), scratch);
        auto elapsed = WTF::MonotonicTime::now() - start;
        double megabytes = static_cast<double>(bytes) * benchmarkPasses / 1000000;
        SAFE_PRINTF("DNRTranslate: %.1f ms %.3f MB/s checksum=0x%016llx\n", elapsed.milliseconds(), megabytes / elapsed.seconds(), static_cast<unsigned long long>(checksum));
        fflush(stdout);
    }

    EXPECT_EQ(checksum, 0x3c1fc0ba1197b839ULL) << "DNRTranslate checksum=0x" << std::hex << checksum;
}

} // namespace TestWebKitAPI

#endif // ENABLE(WK_WEB_EXTENSIONS)
