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

#pragma once

// The inputs of ContentRuleListsBench: rule lists in the content blocker JSON format and the loads matched against
// them, all generated from fixed seeds.

#include <wtf/Vector.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>
#include <wtf/text/WTFString.h>

namespace TestWebKitAPI::ContentRuleListsBench {

// Rules per list in CompileLarge and MatchURLs.
static constexpr unsigned largeRuleCount = 50000;
// Loads in MatchURLs: about what one news article page makes.
static constexpr unsigned pageLoadCount = 200;

// xorshift64*, so every platform generates the same inputs.
class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed ? seed : 0x9e3779b97f4a7c15ULL)
    {
    }

    uint64_t next()
    {
        m_state ^= m_state >> 12;
        m_state ^= m_state << 25;
        m_state ^= m_state >> 27;
        return m_state * 0x2545f4914f6cdd1dULL;
    }

    unsigned below(unsigned bound) { return static_cast<unsigned>(next() % bound); }

private:
    uint64_t m_state;
};

class RuleListBuilder {
public:
    RuleListBuilder() { m_builder.append('['); }

    // `trigger` and `action` are the members of each object, without braces.
    void add(StringView trigger, StringView action)
    {
        if (m_ruleCount++)
            m_builder.append(',');
        m_builder.append("{\"trigger\":{"_s, trigger, "},\"action\":{"_s, action, "}}"_s);
    }

    // A rule with members beyond "trigger" and "action" (Declarative Net Request's "_identifier").
    void addRaw(StringView rule)
    {
        if (m_ruleCount++)
            m_builder.append(',');
        m_builder.append(rule);
    }

    String take()
    {
        m_builder.append(']');
        return m_builder.toString();
    }

private:
    StringBuilder m_builder;
    unsigned m_ruleCount { 0 };
};

// The rule JSON is written in raw string literals, R"J(...)J", so a regex's \. is spelled \\. as in the JSON.

// A blocker list in the shape of the large filter lists people install: mostly host and path blocks, then
// third-party and resource-type restrictions, element hiding for some sites, exceptions and cookie blocks.
inline String makeLargeBlockerList(unsigned ruleCount = largeRuleCount)
{
    Random random { 0xc0ffee };
    RuleListBuilder list;
    for (unsigned i = 0; i < ruleCount; ++i) {
        unsigned variant = random.below(1000);
        switch (i % 20) {
        case 0: case 1: case 2: case 3: case 4: case 5: case 6:
            list.add(makeString(R"J("url-filter":"^[^:]+://+([^:/]+\\.)?ad)J"_s, i, R"J(\\.example\\.com[:/]")J"_s), R"J("type":"block")J"_s);
            break;
        case 7: case 8: case 9:
            list.add(makeString(R"J("url-filter":"^[^:]+://+([^:/]+\\.)?tracker)J"_s, i, R"J(\\.net[:/]","load-type":["third-party"])J"_s), R"J("type":"block")J"_s);
            break;
        case 10: case 11:
            list.add(makeString(R"J("url-filter":"/ads/banner)J"_s, i, R"J([_-]?[0-9]*\\.gif")J"_s), R"J("type":"block")J"_s);
            break;
        case 12:
            list.add(makeString(R"J("url-filter":"[?&]trk)J"_s, i, R"J(=","resource-type":["image","script"])J"_s), R"J("type":"block")J"_s);
            break;
        case 13:
            list.add(makeString(R"J("url-filter":"Beacon)J"_s, i, R"J(","url-filter-is-case-sensitive":true,"resource-type":["fetch","ping"])J"_s), R"J("type":"block")J"_s);
            break;
        case 14:
            list.add(makeString(R"J("url-filter":"/pixel/p)J"_s, variant, '/', i, R"J(\\.png$")J"_s), R"J("type":"block")J"_s);
            break;
        case 15:
            list.add(makeString(R"J("url-filter":".*","if-domain":["*site)J"_s, i % 500, R"J(.com"])J"_s),
                makeString(R"J("type":"css-display-none","selector":".ad-slot-)J"_s, i, ", #banner-"_s, i, '"'));
            break;
        case 16:
            list.add(makeString(R"J("url-filter":"adnet)J"_s, i, R"J(\\.net/","unless-domain":["partner)J"_s, i % 300, R"J(.org"])J"_s), R"J("type":"block")J"_s);
            break;
        case 17:
            list.add(makeString(R"J("url-filter":"^https?://([^/]+\\.)?allowed)J"_s, i, R"J(\\.org/")J"_s), R"J("type":"ignore-previous-rules")J"_s);
            break;
        case 18:
            list.add(makeString(R"J("url-filter":"^https?://([^/]+\\.)?cookie)J"_s, i, R"J(\\.io/","load-type":["third-party"])J"_s), R"J("type":"block-cookies")J"_s);
            break;
        case 19:
            list.add(makeString(R"J("url-filter":"/widget)J"_s, i, R"J(/[a-z]+\\.js","resource-type":["script"],"load-context":["child-frame"])J"_s), R"J("type":"block")J"_s);
            break;
        }
    }
    return list.take();
}

// One small list holding every action type and every trigger field, with rules that match everything.
inline String makeSmallRuleList()
{
    RuleListBuilder list;
    list.add(R"J("url-filter":"^https?://([^/]+\\.)?ads\\.example\\.com/")J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"tracker\\.js","resource-type":["script"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"\\.gif","resource-type":["image"],"load-type":["third-party"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"font","resource-type":["font","style-sheet"],"load-type":["first-party"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"media","resource-type":["media","svg-document","raw","other"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"frame","resource-type":["document","child-document"],"load-context":["child-frame"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"popup","resource-type":["popup","top-document"],"load-context":["top-frame"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"socket","resource-type":["websocket","fetch","ping","csp-report"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"/api/submit","request-method":"post")J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"/api/probe","request-method":"head")J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"CaseSensitive","url-filter-is-case-sensitive":true)J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"cookies\\.example\\.org")J"_s, R"J("type":"block-cookies")J"_s);
    list.add(R"J("url-filter":".*","if-domain":["*news.example"])J"_s, R"J("type":"css-display-none","selector":".ad, #sponsored > div")J"_s);
    list.add(R"J("url-filter":".*")J"_s, R"J("type":"css-display-none","selector":"[data-ad-slot]")J"_s);
    list.add(R"J("url-filter":".*")J"_s, R"J("type":"css-display-none","selector":"::-not-a-selector(")J"_s);
    list.add(R"J("url-filter":"^http://")J"_s, R"J("type":"make-https")J"_s);
    list.add(R"J("url-filter":"notify-me")J"_s, R"J("type":"notify","notification":"matched notify-me")J"_s);
    list.add(R"J("url-filter":"redirect-url")J"_s, R"J("type":"redirect","redirect":{"url":"https://redirected.example/landing"})J"_s);
    list.add(R"J("url-filter":"redirect-path")J"_s, R"J("type":"redirect","redirect":{"extension-path":"/blocked.html"})J"_s);
    list.add(R"J("url-filter":"^https://regex\\.example/([a-z]+)/(.*)")J"_s, R"J("type":"redirect","redirect":{"regex-substitution":"https://\\1.example/\\2"})J"_s);
    list.add(R"J("url-filter":"redirect-transform")J"_s,
        R"J("type":"redirect","priority":5,"redirect":{"transform":{"scheme":"https","host":"transformed.example","port":"8443","path":"/new","fragment":"#top","username":"user","password":"pass","query-transform":{"remove-parameters":["utm_source","utm_medium"],"add-or-replace-parameters":[{"key":"ref","value":"bench"},{"key":"keep","value":"x","replace-only":true}]}}})J"_s);
    list.add(R"J("url-filter":"redirect-query")J"_s, R"J("type":"redirect","redirect":{"transform":{"query":"?replaced=1","port":""}})J"_s);
    list.add(R"J("url-filter":"headers")J"_s,
        R"J("type":"modify-headers","priority":3,"request-headers":[{"operation":"set","header":"X-Bench","value":"1"},{"operation":"append","header":"Accept-Language","value":"fr"},{"operation":"remove","header":"Referer"}],"response-headers":[{"operation":"set","header":"X-Frame-Options","value":"DENY"}])J"_s);
    list.add(R"J("url-filter":"headers")J"_s,
        R"J("type":"modify-headers","priority":1,"request-headers":[{"operation":"set","header":"X-Bench","value":"2"}])J"_s);
    list.add(R"J("url-filter":"^https?://([^/]+\\.)?allowed\\.example/")J"_s, R"J("type":"ignore-previous-rules")J"_s);
    list.add(R"J("url-filter":"stop-here")J"_s, R"J("type":"ignore-following-rules")J"_s);
    list.add(R"J("url-filter":"stop-here")J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"top-only","if-top-url":["^https://top\\.example/"],"top-url-filter-is-case-sensitive":true)J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"not-top","unless-top-url":["^https://trusted\\.example/"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"in-frame","if-frame-url":["embed\\.example"],"frame-url-filter-is-case-sensitive":true)J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"not-frame","unless-frame-url":["safe-frame\\.example"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"domain-only","if-domain":["shop.example","*mall.example"])J"_s, R"J("type":"block")J"_s);
    list.add(R"J("url-filter":"domain-unless","unless-domain":["*trusted.example"])J"_s, R"J("type":"block-cookies")J"_s);
    list.addRaw(R"J({"_identifier":42,"_rulesetIdentifier":"bench-ruleset","trigger":{"url-filter":"report-me"},"action":{"type":"block"}})J"_s);
    list.add(R"J("url-filter":".*","resource-type":["image"],"load-type":["third-party"])J"_s, R"J("type":"block-cookies")J"_s);
    list.add(R"J("url-filter":".*")J"_s, R"J("type":"notify","notification":"matched everything")J"_s);
    return list.take();
}

// Url filters using each construct of the regex subset the rule syntax accepts, and spellings Yarr reads differently
// than they look.
inline constexpr ASCIILiteral regexFilters[] = {
    "a"_s,
    "abc"_s,
    "^https://"_s,
    "\\\\.js$"_s,
    "^https?://[^/]+/"_s,
    "[a-z]+\\\\.example"_s,
    "[^a-z0-9]track"_s,
    "[A-Z_-]{0,1}id="_s,
    "a*b?.*.?[a-z]?[a-z]+"_s,
    ".*?suffix"_s,
    "(ab)+c"_s,
    "(?:x|y)"_s, // Disjunction: refused.
    "(?:path)/(sub)?/end"_s,
    "((nested)+group)*z"_s,
    "x(y)?$"_s,
    "\\\\x\\\\r\\\\n"_s,
    "[.]dot"_s,
    "a]"_s,
    "{"_s,
    "{0,1"_s,
    "a{a,b}"_s,
    "a{0,1}b"_s,
    "(a)\\\\1"_s,
    "\\\\8(a)"_s,
    "\\\\k<A>(<A>a)"_s,
    "[\\\\-\\\\]]"_s,
    "%2Fencoded%3F"_s,
    "^[^:]+://+([^:/]+\\\\.)?host\\\\.example[:/]"_s,
};

// Each regex filter as a block rule in a list of its own, so a refused one fails only its list.
inline Vector<String> makeRegexRuleLists()
{
    Vector<String> lists;
    for (auto filter : regexFilters) {
        RuleListBuilder list;
        list.add(makeString("\"url-filter\":\""_s, filter, '"'), R"J("type":"block")J"_s);
        list.add(makeString("\"url-filter\":\""_s, filter, "\",\"url-filter-is-case-sensitive\":true"_s), R"J("type":"block-cookies")J"_s);
        lists.append(list.take());
    }
    // And all of the accepted ones in one list, combined into one set of machines.
    RuleListBuilder combined;
    for (auto filter : regexFilters) {
        if (StringView { filter }.contains('|'))
            continue;
        combined.add(makeString("\"url-filter\":\""_s, filter, '"'), R"J("type":"block")J"_s);
    }
    lists.append(combined.take());
    return lists;
}

// A list made mostly of conditions on the top and frame URLs: each kind of condition, many domains, sharing filters.
inline String makeConditionRuleList(unsigned ruleCount = 2000)
{
    Random random { 0xd0a1 };
    RuleListBuilder list;
    for (unsigned i = 0; i < ruleCount; ++i) {
        unsigned site = random.below(400);
        auto filter = makeString(R"J("url-filter":"/cond)J"_s, i % 50, R"J(/")J"_s);
        switch (i % 6) {
        case 0:
            list.add(makeString(filter, R"J(,"if-domain":["site)J"_s, site, R"J(.com","*sub)J"_s, site, R"J(.net"])J"_s), R"J("type":"block")J"_s);
            break;
        case 1:
            list.add(makeString(filter, R"J(,"unless-domain":["*site)J"_s, site, R"J(.com"])J"_s), R"J("type":"block-cookies")J"_s);
            break;
        case 2:
            list.add(makeString(filter, R"J(,"if-top-url":["^https://top)J"_s, site, R"J(\\.example/"])J"_s), R"J("type":"block")J"_s);
            break;
        case 3:
            list.add(makeString(filter, R"J(,"unless-top-url":["top)J"_s, site, R"J(\\.example/safe"])J"_s), makeString(R"J("type":"css-display-none","selector":".c)J"_s, i, '"'));
            break;
        case 4:
            list.add(makeString(filter, R"J(,"if-frame-url":["frame)J"_s, site, R"J(\\.example"])J"_s), R"J("type":"block")J"_s);
            break;
        case 5:
            list.add(makeString(filter, R"J(,"unless-frame-url":["^https://frame)J"_s, site, R"J(\\.example/"])J"_s), R"J("type":"make-https")J"_s);
            break;
        }
    }
    return list.take();
}

// Lists the parser or the compiler refuses: one for each error the rule JSON can produce.
inline Vector<String> makeInvalidRuleLists()
{
    Vector<String> lists {
        "["_s,
        "123"_s,
        "{}"_s,
        "[5]"_s,
        "[]"_s,
        R"J([{"action":{"type":"block"},"trigger":5}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":""}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":{}}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","load-type":5}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","load-type":["invalid"]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","resource-type":[5]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","load-context":["third-frame"]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","request-method":"fetch"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-domain":5}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-domain":[]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-domain":["UPPER.example"]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-domain":[5]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-domain":["a.example"],"unless-domain":["b.example"]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-top-url":["a"],"if-frame-url":["b"]}}])J"_s,
        R"J([{"action":5,"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"unknown"},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"css-display-none"},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"notify"},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect"},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"extension-path":"relative.html"}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"url":"not a url"}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"url":"javascript:alert(1)"}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"scheme":"java script"}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"scheme":"javascript"}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"port":"70000"}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query":"no-question-mark"}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"fragment":"no-hash"}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"unknown":"x"}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"remove-parameters":"x"}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"remove-parameters":[5]}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"add-or-replace-parameters":"x"}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"add-or-replace-parameters":[5]}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"add-or-replace-parameters":[{"value":"v"}]}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"redirect","redirect":{"transform":{"query-transform":{"add-or-replace-parameters":[{"key":"k"}]}}}},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":5},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":[5]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":[{"header":"h","value":"v"}]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":[{"operation":"replace","header":"h","value":"v"}]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":[{"operation":"set","value":"v"}]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"request-headers":[{"operation":"set","header":"h"}]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":1,"response-headers":[{"operation":"append","header":"h"}]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","request-headers":[]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"action":{"type":"modify-headers","priority":-1,"request-headers":[]},"trigger":{"url-filter":"a"}}])J"_s,
        R"J([{"_identifier":"one","trigger":{"url-filter":"a"},"action":{"type":"block"}}])J"_s,
        // Regex errors, found by the compiler after the list parses.
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"this|that"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a{0,2}b"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"$$"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a^"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"(?!a)"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"(regex"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a++"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"\\b"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"[\\d]"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"\\d"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"\\xff"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"(?<A>a)\\k<A>"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"\u00e9"}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","if-top-url":["(b"]}}])J"_s,
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a","unless-frame-url":["x|y"]}}])J"_s,
        // An error after valid rules, so the parser has done work before it refuses the list.
        R"J([{"action":{"type":"block"},"trigger":{"url-filter":"a"}},{"action":{"type":"block"},"trigger":{"url-filter":"b"}},{"action":{"type":"block"},"trigger":{"url-filter":"c","load-type":["x"]}}])J"_s,
    };

    // More rules than a list may have.
    StringBuilder tooMany;
    tooMany.append('[');
    for (unsigned i = 0; i < 150001; ++i)
        tooMany.append(i ? ","_s : ""_s, "5"_s);
    tooMany.append(']');
    lists.append(tooMany.toString());
    return lists;
}

// What one load asks the matcher: the WebCore side of a resource request.
struct LoadInput {
    String url;
    String mainDocumentURL;
    String frameURL;
    uint32_t resourceType; // A WebCore::ContentExtensions::ResourceType.
    bool mainFrameContext;
    ASCIILiteral httpMethod;
};

static constexpr uint32_t topDocumentType = 0x0001;
static constexpr uint32_t childDocumentType = 0x0002;
static constexpr uint32_t imageType = 0x0004;
static constexpr uint32_t styleSheetType = 0x0008;
static constexpr uint32_t scriptType = 0x0010;
static constexpr uint32_t fontType = 0x0020;
static constexpr uint32_t mediaType = 0x0080;
static constexpr uint32_t pingType = 0x0200;
static constexpr uint32_t fetchType = 0x0400;
static constexpr uint32_t webSocketType = 0x0800;
static constexpr uint32_t otherType = 0x2000;

// A news article's page load against the large list: its document, first-party assets, third-party ads and trackers
// (about a quarter of them in the list), a few frames with their own loads, beacons and a socket.
inline Vector<LoadInput> makePageLoad(uint64_t seed = 0x9a6e, unsigned count = pageLoadCount, unsigned ruleCount = largeRuleCount)
{
    Random random { seed };
    Vector<LoadInput> loads;
    unsigned siteNumber = random.below(500);
    String page = makeString("https://www.site"_s, siteNumber, ".com/news/2026/11/28/story-"_s, random.below(100000), ".html?utm_source=feed&id="_s, random.below(1000000));
    loads.append({ page, page, page, topDocumentType, true, "GET"_s });

    // A rule number of the large list with the given remainder modulo 20.
    auto ruleWith = [&](unsigned remainder) {
        return (random.below(ruleCount / 20) * 20 + remainder) % ruleCount;
    };

    String frame;
    while (loads.size() < count) {
        unsigned kind = random.below(100);
        unsigned n = random.below(100000);
        bool inFrame = !frame.isNull() && !random.below(4);
        String frameURL = inFrame ? frame : page;
        bool mainFrame = !inFrame;
        if (kind < 20)
            loads.append({ makeString("https://static.site"_s, siteNumber, ".com/assets/img/photo-"_s, n, ".jpg"_s), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 30)
            loads.append({ makeString("https://static.site"_s, siteNumber, ".com/assets/js/bundle-"_s, n, ".js"_s), page, frameURL, scriptType, mainFrame, "GET"_s });
        else if (kind < 35)
            loads.append({ makeString("https://static.site"_s, siteNumber, ".com/assets/css/main-"_s, n, ".css"_s), page, frameURL, styleSheetType, mainFrame, "GET"_s });
        else if (kind < 38)
            loads.append({ makeString("https://fonts.cdn.example/s/font"_s, n % 40, ".woff2"_s), page, frameURL, fontType, mainFrame, "GET"_s });
        else if (kind < 50)
            loads.append({ makeString("https://cdn"_s, n % 7, ".content.example/lib/"_s, n, "/module.js"_s), page, frameURL, scriptType, mainFrame, "GET"_s });
        else if (kind < 60)
            loads.append({ makeString("https://s"_s, n % 9, ".ad"_s, ruleWith(random.below(7)), ".example.com/serve?slot="_s, n), page, frameURL, scriptType, mainFrame, "GET"_s });
        else if (kind < 66)
            loads.append({ makeString("https://px.tracker"_s, ruleWith(7 + random.below(3)), ".net/collect?v=2&cid="_s, n), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 70)
            loads.append({ makeString("https://img.adserver.example/ads/banner"_s, ruleWith(10 + random.below(2)), '-', n % 100, ".gif"_s), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 73)
            loads.append({ makeString("https://metrics.example/i.png?trk"_s, ruleWith(12), "=1&u="_s, n), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 76)
            loads.append({ makeString("https://api.site"_s, siteNumber, ".com/v1/Beacon"_s, ruleWith(13), "?t="_s, n), page, frameURL, random.below(2) ? fetchType : pingType, mainFrame, "POST"_s });
        else if (kind < 80)
            loads.append({ makeString("https://api.site"_s, siteNumber, ".com/v1/comments?story="_s, n), page, frameURL, fetchType, mainFrame, "GET"_s });
        else if (kind < 83)
            loads.append({ makeString("https://cookie"_s, ruleWith(18), ".io/sync?partner="_s, n), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 86)
            loads.append({ makeString("https://www.allowed"_s, ruleWith(17), ".org/ads/banner"_s, ruleWith(10), ".gif"_s), page, frameURL, imageType, mainFrame, "GET"_s });
        else if (kind < 90) {
            String url = makeString("https://embed.video"_s, n % 13, ".example/player/"_s, n, "?autoplay=0"_s);
            loads.append({ url, page, url, childDocumentType, false, "GET"_s });
            frame = url;
        } else if (kind < 93)
            loads.append({ makeString("https://widgets.example/widget"_s, ruleWith(19), "/loader.js"_s), page, frameURL, scriptType, false, "GET"_s });
        else if (kind < 95)
            loads.append({ makeString("https://video.cdn.example/v/"_s, n, "/segment-"_s, n % 300, ".mp4"_s), page, frameURL, mediaType, mainFrame, "GET"_s });
        else if (kind < 96)
            loads.append({ makeString("wss://live.site"_s, siteNumber, ".com/socket?room="_s, n), page, frameURL, webSocketType, mainFrame, "GET"_s });
        else if (kind < 98)
            loads.append({ makeString("https://ads.adnet"_s, ruleWith(16), ".net/pixel/p"_s, n % 1000, '/', ruleWith(14), ".png"_s), page, frameURL, imageType, mainFrame, "GET"_s });
        else
            loads.append({ makeString("http://legacy.example/other/"_s, n), page, frameURL, otherType, mainFrame, "GET"_s });
    }
    return loads;
}

// Loads that reach each rule of makeSmallRuleList, and the conditions on top and frame URLs.
inline Vector<LoadInput> makeActionLoads()
{
    auto top = "https://top.example/page.html"_s;
    Vector<LoadInput> loads {
        { "https://ads.example.com/a.js"_s, top, top, scriptType, true, "GET"_s },
        { "https://cdn.example/tracker.js"_s, top, top, scriptType, true, "GET"_s },
        { "https://third.example/x.gif"_s, top, top, imageType, true, "GET"_s },
        { "https://top.example/font.woff"_s, top, top, fontType, true, "GET"_s },
        { "https://top.example/media.mp4"_s, top, top, mediaType, true, "GET"_s },
        { "https://embed.example/frame.html"_s, top, "https://embed.example/frame.html"_s, childDocumentType, false, "GET"_s },
        { "https://pop.example/popup"_s, "https://pop.example/popup"_s, "https://pop.example/popup"_s, 0x0100 | topDocumentType, true, "GET"_s },
        { "wss://chat.example/socket"_s, top, top, webSocketType, true, "GET"_s },
        { "https://top.example/api/submit"_s, top, top, fetchType, true, "POST"_s },
        { "https://top.example/api/submit"_s, top, top, fetchType, true, "GET"_s },
        { "https://top.example/api/probe"_s, top, top, fetchType, true, "HEAD"_s },
        { "https://top.example/CaseSensitive"_s, top, top, otherType, true, "GET"_s },
        { "https://top.example/casesensitive"_s, top, top, otherType, true, "GET"_s },
        { "https://cookies.example.org/c"_s, top, top, imageType, true, "GET"_s },
        { "https://www.news.example/"_s, "https://www.news.example/"_s, "https://www.news.example/"_s, topDocumentType, true, "GET"_s },
        { "http://plain.example/page"_s, top, top, scriptType, true, "GET"_s },
        { "http://plain.example:8080/page"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/notify-me"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/redirect-url?x=1"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/redirect-path"_s, top, top, scriptType, true, "GET"_s },
        { "https://regex.example/alpha/rest/of/path?q=1"_s, top, top, scriptType, true, "GET"_s },
        { "http://top.example/redirect-transform?utm_source=a&keep=1&utm_medium=b&other=2#frag"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/redirect-query?old=1"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/headers"_s, top, top, fetchType, true, "GET"_s },
        { "https://www.allowed.example/headers/notify-me"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/stop-here"_s, top, top, scriptType, true, "GET"_s },
        { "https://cdn.example/top-only"_s, top, top, scriptType, true, "GET"_s },
        { "https://cdn.example/top-only"_s, "https://TOP.example/"_s, "https://TOP.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/not-top"_s, top, top, scriptType, true, "GET"_s },
        { "https://cdn.example/not-top"_s, "https://trusted.example/"_s, "https://trusted.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/in-frame"_s, top, "https://embed.example/f"_s, scriptType, false, "GET"_s },
        { "https://cdn.example/not-frame"_s, top, "https://safe-frame.example/f"_s, scriptType, false, "GET"_s },
        { "https://cdn.example/not-frame"_s, top, top, scriptType, true, "GET"_s },
        { "https://cdn.example/domain-only"_s, "https://shop.example/"_s, "https://shop.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/domain-only"_s, "https://www.mall.example/"_s, "https://www.mall.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/domain-only"_s, "https://www.shop.example/"_s, "https://www.shop.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/domain-unless"_s, "https://a.trusted.example/"_s, "https://a.trusted.example/"_s, scriptType, true, "GET"_s },
        { "https://cdn.example/domain-unless"_s, top, top, scriptType, true, "GET"_s },
        { "https://top.example/report-me"_s, top, top, scriptType, true, "GET"_s },
        { "https://other.example/pixel.png"_s, top, top, imageType, true, "GET"_s },
        { "https://top.example/beacon"_s, top, top, pingType, true, "POST"_s },
    };
    // Loads under the condition list's top and frame URLs.
    Random random { 0xc04d };
    for (unsigned i = 0; i < 120; ++i) {
        unsigned site = random.below(400);
        auto path = makeString("/cond"_s, random.below(50), "/x"_s);
        String mainDocument;
        switch (i % 4) {
        case 0: mainDocument = makeString("https://site"_s, site, ".com/"_s); break;
        case 1: mainDocument = makeString("https://a.sub"_s, site, ".net/"_s); break;
        case 2: mainDocument = makeString("https://top"_s, site, ".example/"_s); break;
        case 3: mainDocument = makeString("https://top"_s, site, ".example/safe/"_s); break;
        }
        String frameURL = random.below(2) ? makeString("https://frame"_s, random.below(400), ".example/"_s) : mainDocument;
        loads.append({ makeString("http://res.example"_s, path), mainDocument, frameURL, scriptType, frameURL == mainDocument, "GET"_s });
    }
    return loads;
}

// Long URLs, as tracking redirects and data-heavy query strings make them: each is matched against the large list.
inline Vector<LoadInput> makeLongURLLoads()
{
    Random random { 0x1046 };
    Vector<LoadInput> loads;
    auto page = "https://www.site7.com/"_s;
    for (unsigned i = 0; i < 40; ++i) {
        StringBuilder url;
        if (i % 3)
            url.append("https://static.site7.com/path"_s);
        else
            url.append("https://s1.ad"_s, (random.below(2500) * 20) % largeRuleCount, ".example.com/path"_s);
        unsigned length = 512 + random.below(8192);
        url.append("?q="_s);
        while (url.length() < length) {
            static constexpr char alphabet[] = "abcdefghijklmnopqrstuvwxyz0123456789%-_.~=&/";
            url.append(static_cast<char>(alphabet[random.below(sizeof(alphabet) - 1)]));
        }
        loads.append({ url.toString(), page, page, i % 2 ? scriptType : imageType, true, "GET"_s });
    }
    return loads;
}

} // namespace TestWebKitAPI::ContentRuleListsBench
