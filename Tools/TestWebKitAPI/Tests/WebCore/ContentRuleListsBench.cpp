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

#if ENABLE(CONTENT_EXTENSIONS)

#include "ContentRuleListsBenchInputs.h"
#include "Helpers/Test.h"
#include <JavaScriptCore/InitializeThreading.h>
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/CompiledContentExtension.h>
#include <WebCore/ContentExtensionActions.h>
#include <WebCore/ContentExtensionCompiler.h>
#include <WebCore/ContentExtensionError.h>
#include <WebCore/ContentExtensionsBackend.h>
#include <WebCore/ContentRuleListResults.h>
#include <WebCore/ResourceLoadInfo.h>
#include <WebCore/ResourceRequest.h>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <wtf/MainThread.h>
#include <wtf/MonotonicTime.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/StdLibExtras.h>
#include <wtf/URL.h>

// Content rule lists through the entry points WebKit calls: the compile function the rule list store runs on a
// list's JSON, the backend the web and network processes match each load against, and the actions they apply to the
// request. Each test runs one pass over its inputs and checks the checksum of what they returned. With
// WEBKIT_RUN_BENCHMARKS=1 in the environment, it then times a fixed number of passes and prints
// "<Test>: <ms> ms <MB/s> MB/s checksum=<checksum>".

namespace TestWebKitAPI {

namespace ContentRuleListsBench {

using namespace WebCore;
using namespace WebCore::ContentExtensions;

static bool shouldRunBenchmark()
{
    auto* value = std::getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && *value != '0';
}

static void initialize()
{
    JSC::initialize();
    WTF::initializeMainThread();
    WebCore::initializeCommonAtomStrings();
}

// FNV-1a over everything a pass observed, in order.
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
    void add(bool value) { add(static_cast<uint64_t>(value)); }

    void add(const String& string)
    {
        add(static_cast<uint64_t>(string.isNull() ? ~0ULL : string.length()));
        for (char16_t character : StringView { string }.codeUnits())
            add(static_cast<uint64_t>(character));
    }

    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0xcbf29ce484222325ULL };
};

// As API::ContentRuleListStore compiles a list an app gives it: the selectors checked (on the main thread, where the
// store checks them), then the list compiled from those results, the JSON in and the error or the sections of the
// list's file out.
static CompiledContentRuleListParts compile(const String& json)
{
    auto checked = contentExtensionsCheckRuleList(String { json });
    if (checked.error != ContentExtensionError::None) {
        CompiledContentRuleListParts parts;
        parts.error = checked.error;
        return parts;
    }
    return compileCheckedContentRuleList(String { json }, WTF::move(checked.selectorIsValid));
}

static void addCompileResult(Digest& digest, const CompiledContentRuleListParts& parts, const String& json)
{
    digest.add(static_cast<uint64_t>(parts.error));
    if (parts.error != ContentExtensionError::None) {
        digest.add(String::fromUTF8(make_error_code(parts.error).message().c_str()));
        return;
    }
    digest.add(parts.source == json);
    for (auto section : { parts.actions.span(), parts.urlFilters.span(), parts.topURLFilters.span(), parts.frameURLFilters.span() }) {
        digest.add(static_cast<uint64_t>(section.size()));
        digest.add(section);
    }
}

// The compiled sections held in memory, where the rule list store's WebCompiledContentRuleList maps them from the
// list's file.
class InMemoryCompiledRuleList final : public CompiledContentExtension {
public:
    static Ref<InMemoryCompiledRuleList> create(CompiledContentRuleListParts&& parts) { return adoptRef(*new InMemoryCompiledRuleList(WTF::move(parts))); }

private:
    explicit InMemoryCompiledRuleList(CompiledContentRuleListParts&& parts)
        : m_parts(WTF::move(parts))
    {
    }

    std::span<const uint8_t> urlFiltersBytecode() const final { return m_parts.urlFilters.span(); }
    std::span<const uint8_t> topURLFiltersBytecode() const final { return m_parts.topURLFilters.span(); }
    std::span<const uint8_t> frameURLFiltersBytecode() const final { return m_parts.frameURLFilters.span(); }
    std::span<const uint8_t> serializedActions() const final { return m_parts.actions.span(); }

    CompiledContentRuleListParts m_parts;
};

static Ref<InMemoryCompiledRuleList> compileOrFail(const String& json)
{
    auto parts = compile(json);
    EXPECT_EQ(static_cast<int>(parts.error), static_cast<int>(ContentExtensionError::None));
    return InMemoryCompiledRuleList::create(WTF::move(parts));
}

static const URL& extensionBaseURL()
{
    static NeverDestroyed<URL> url { URL { "safari-web-extension://4b8b3b5c-bench/"_s } };
    return url;
}

struct Load {
    ResourceLoadInfo info;
    String httpMethod;
};

static Vector<Load> makeLoads(const Vector<LoadInput>& inputs, uint64_t& bytes)
{
    bytes = 0;
    return inputs.map([&](auto& input) {
        bytes += input.url.length();
        auto method = ResourceLoadInfo::readRequestMethod(input.httpMethod);
        return Load { { URL { input.url }, URL { input.mainDocumentURL }, URL { input.frameURL }, OptionSet<ResourceType>::fromRaw(input.resourceType), input.mainFrameContext, method }, input.httpMethod };
    });
}

static void addRequest(Digest& digest, const ResourceRequest& request)
{
    digest.add(request.url().string());
    digest.add(request.allowCookies());
    for (auto& header : request.httpHeaderFields()) {
        digest.add(header.key);
        digest.add(header.value);
    }
}

// What the web process does with the actions of one load, observed: each action's identity and data, and the
// request after its redirects and header changes.
static void addActions(Digest& digest, const Vector<ContentExtensionsBackend::ActionsFromContentRuleList>& lists, const URL& url)
{
    digest.add(static_cast<uint64_t>(lists.size()));
    for (auto& list : lists) {
        digest.add(list.contentRuleListIdentifier);
        digest.add(list.sawIgnorePreviousRules);
        digest.add(static_cast<uint64_t>(list.actions.size()));
        for (auto& action : list.actions) {
            digest.add(static_cast<uint64_t>(action.actionID()));
            digest.add(static_cast<uint64_t>(action.data().index()));
            WTF::switchOn(action.data(), [&](const CSSDisplayNoneSelectorAction& selector) {
                digest.add(selector.string);
            }, [&](const NotifyAction& notify) {
                digest.add(notify.string);
            }, [&](const ReportIdentifierAction& report) {
                digest.add(report.string);
                digest.add(std::bit_cast<uint64_t>(report.identifier));
            }, [&](const RedirectAction& redirect) {
                ContentRuleListResults results;
                results.summary.redirected = true;
                results.summary.redirectActions.append({ redirect.isolatedCopy(), extensionBaseURL() });
                ResourceRequest request { URL { url } };
                applyResultsToRequest(WTF::move(results), nullptr, request);
                addRequest(digest, request);
            }, [&](const ModifyHeadersAction& modifyHeaders) {
                ResourceRequest request { URL { url } };
                request.setHTTPHeaderField(HTTPHeaderName::Referer, "https://referrer.example/"_s);
                request.setHTTPHeaderField(HTTPHeaderName::AcceptLanguage, "en"_s);
                ContentRuleListResults results;
                results.summary.modifyHeadersActions.append(modifyHeaders.isolatedCopy());
                applyResultsToRequest(WTF::move(results), nullptr, request);
                addRequest(digest, request);
            }, [](const auto&) { });
        }
    }
}

static void addResults(Digest& digest, const ContentRuleListResults& results)
{
    auto& summary = results.summary;
    for (bool flag : { summary.blockedLoad, summary.madeHTTPS, summary.blockedCookies, summary.hasNotifications, summary.redirected })
        digest.add(flag);
    digest.add(static_cast<uint64_t>(summary.modifyHeadersActions.size()));
    digest.add(static_cast<uint64_t>(summary.redirectActions.size()));
    digest.add(static_cast<uint64_t>(results.results.size()));
    for (auto& [identifier, result] : results.results) {
        digest.add(identifier);
        for (bool flag : { result.blockedLoad, result.madeHTTPS, result.blockedCookies, result.modifiedHeaders, result.redirected })
            digest.add(flag);
        for (auto& notification : result.notifications)
            digest.add(notification);
    }
}

// A digest is taken on the first pass only; later passes do the same work into a scratch one.
template<typename Pass>
static void runShape(ASCIILiteral shape, uint64_t bytesPerPass, unsigned benchmarkPasses, uint64_t expectedChecksum, const Pass& pass)
{
    Digest digest;
    pass(digest);
    uint64_t checksum = digest.value();

    if (shouldRunBenchmark()) {
        Digest scratch;
        auto start = WTF::MonotonicTime::now();
        for (unsigned i = 0; i < benchmarkPasses; ++i)
            pass(scratch);
        auto elapsed = WTF::MonotonicTime::now() - start;
        double megabytes = static_cast<double>(bytesPerPass) * benchmarkPasses / 1000000;
        SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=0x%016llx\n", shape, elapsed.milliseconds(), megabytes / elapsed.seconds(), static_cast<unsigned long long>(checksum));
        fflush(stdout);
    }

    EXPECT_EQ(checksum, expectedChecksum) << shape.characters() << " checksum=0x" << std::hex << checksum;
}

static uint64_t totalLength(const Vector<String>& strings)
{
    uint64_t length = 0;
    for (auto& string : strings)
        length += string.length();
    return length;
}

} // namespace ContentRuleListsBench

using namespace ContentRuleListsBench;

// The start-up cost of the test process alone, with no work, for subtracting from the other measurements.
TEST(ContentRuleListsBench, StartUp)
{
}

// A 50,000-rule blocker list compiled, as when an app or extension installs or updates its list.
TEST(ContentRuleListsBench, CompileLarge)
{
    ContentRuleListsBench::initialize();
    auto json = makeLargeBlockerList();
    runShape("CompileLarge"_s, json.length(), 1, 0x384b27e8b9a759abULL, [&](auto& digest) {
        addCompileResult(digest, compile(json), json);
    });
}

// A small list holding every action type and trigger field, compiled again and again.
TEST(ContentRuleListsBench, CompileSmall)
{
    ContentRuleListsBench::initialize();
    auto json = makeSmallRuleList();
    runShape("CompileSmall"_s, json.length(), 600, 0x6ae1a385c1639d19ULL, [&](auto& digest) {
        addCompileResult(digest, compile(json), json);
    });
}

// Each construct of the regex subset as a list of its own, the refused ones among them, then all of them in one list.
TEST(ContentRuleListsBench, CompileRegex)
{
    ContentRuleListsBench::initialize();
    auto lists = makeRegexRuleLists();
    runShape("CompileRegex"_s, totalLength(lists), 200, 0xb011e53d72f7fc6fULL, [&](auto& digest) {
        for (auto& json : lists)
            addCompileResult(digest, compile(json), json);
    });
}

// A list of conditions on the top and frame URLs: if-domain, unless-domain, if-top-url, unless-top-url, if-frame-url
// and unless-frame-url, which compile into machines of their own.
TEST(ContentRuleListsBench, CompileConditions)
{
    ContentRuleListsBench::initialize();
    auto json = makeConditionRuleList();
    runShape("CompileConditions"_s, json.length(), 50, 0x0301f3798227c364ULL, [&](auto& digest) {
        addCompileResult(digest, compile(json), json);
    });
}

// Lists refused for each error the parser and the regex compiler report, and one with more rules than a list may have.
TEST(ContentRuleListsBench, CompileErrors)
{
    ContentRuleListsBench::initialize();
    auto lists = makeInvalidRuleLists();
    runShape("CompileErrors"_s, totalLength(lists), 450, 0xa4af96e1afeb4fa4ULL, [&](auto& digest) {
        for (auto& json : lists)
            addCompileResult(digest, compile(json), json);
    });
}

// Compiled lists added to a backend, replaced and removed, as a page's user content controller does when its lists
// change: each addition builds the list's display-none style sheet.
TEST(ContentRuleListsBench, AddRuleLists)
{
    ContentRuleListsBench::initialize();
    auto small = compileOrFail(makeSmallRuleList());
    auto conditions = compileOrFail(makeConditionRuleList());
    auto large = compileOrFail(makeLargeBlockerList());
    uint64_t bytes = 0;
    for (auto& list : { small, conditions, large })
        bytes += static_cast<const CompiledContentExtension&>(list.get()).serializedActions().size();
    runShape("AddRuleLists"_s, bytes, 70000, 0xa09d945a1cd8d6e5ULL, [&](auto& digest) {
        ContentExtensionsBackend backend;
        backend.addContentExtension("small"_s, small.copyRef(), URL { extensionBaseURL() });
        backend.addContentExtension("conditions"_s, conditions.copyRef(), URL { extensionBaseURL() });
        backend.addContentExtension("large"_s, large.copyRef(), URL { extensionBaseURL() });
        backend.addContentExtension("small"_s, small.copyRef(), URL { extensionBaseURL() }, ContentExtension::ShouldCompileCSS::No);
        for (auto identifier : { "small"_s, "conditions"_s, "large"_s, "missing"_s })
            digest.add(!!backend.globalDisplayNoneStyleSheet(identifier));
        backend.removeContentExtension("conditions"_s);
        digest.add(!!backend.globalDisplayNoneStyleSheet("conditions"_s));
        backend.removeAllContentExtensions();
        digest.add(!!backend.globalDisplayNoneStyleSheet("large"_s));
    });
}

// A page load's 200 loads matched against the large list.
TEST(ContentRuleListsBench, MatchURLs)
{
    ContentRuleListsBench::initialize();
    ContentExtensionsBackend backend;
    backend.addContentExtension("large"_s, compileOrFail(makeLargeBlockerList()), URL { extensionBaseURL() });
    uint64_t bytes;
    auto loads = makeLoads(makePageLoad(), bytes);
    runShape("MatchURLs"_s, bytes, 45, 0x45640c3ebae94425ULL, [&](auto& digest) {
        for (auto& load : loads)
            addActions(digest, backend.actionsForResourceLoad(load.info), load.info.resourceURL);
    });
}

// Long URLs, from 512 to 8,704 characters, matched against the large list.
TEST(ContentRuleListsBench, MatchLongURLs)
{
    ContentRuleListsBench::initialize();
    ContentExtensionsBackend backend;
    backend.addContentExtension("large"_s, compileOrFail(makeLargeBlockerList()), URL { extensionBaseURL() });
    uint64_t bytes;
    auto loads = makeLoads(makeLongURLLoads(), bytes);
    runShape("MatchLongURLs"_s, bytes, 3, 0x7990ad2f9c664551ULL, [&](auto& digest) {
        for (auto& load : loads)
            addActions(digest, backend.actionsForResourceLoad(load.info), load.info.resourceURL);
    });
}

// Loads reaching every action type and condition across three lists: the small list, the condition list and a list
// that ignores the ones before it, with each redirect and header change applied to the request.
TEST(ContentRuleListsBench, MatchActions)
{
    ContentRuleListsBench::initialize();
    ContentExtensionsBackend backend;
    backend.addContentExtension("small"_s, compileOrFail(makeSmallRuleList()), URL { extensionBaseURL() });
    backend.addContentExtension("conditions"_s, compileOrFail(makeConditionRuleList()), URL { extensionBaseURL() });
    backend.addContentExtension("exceptions"_s, compileOrFail(R"J([{"trigger":{"url-filter":"cdn\\.example/"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"cdn\\.example/not-"},"action":{"type":"block"}}])J"_s), URL { extensionBaseURL() });
    uint64_t bytes;
    auto loads = makeLoads(makeActionLoads(), bytes);
    runShape("MatchActions"_s, bytes, 900, 0xf7a1f6d5e6b9956dULL, [&](auto& digest) {
        for (auto& load : loads) {
            addActions(digest, backend.actionsForResourceLoad(load.info), load.info.resourceURL);
            digest.add(backend.shouldBlockLoad(load.info));
            auto skipped = backend.actionsForResourceLoad(load.info, [](const String& identifier) {
                return identifier == "small"_s ? ContentExtensionsBackend::ShouldSkipRuleList::Yes : ContentExtensionsBackend::ShouldSkipRuleList::No;
            });
            addActions(digest, skipped, load.info.resourceURL);
        }
    });
}

// The network process's matching of loads it starts itself (pings, beacons, CORS preflights), with the results
// applied to the request.
TEST(ContentRuleListsBench, PingLoads)
{
    ContentRuleListsBench::initialize();
    ContentExtensionsBackend backend;
    backend.addContentExtension("large"_s, compileOrFail(makeLargeBlockerList()), URL { extensionBaseURL() });
    backend.addContentExtension("small"_s, compileOrFail(makeSmallRuleList()), URL { extensionBaseURL() });
    auto inputs = makePageLoad(0x9149);
    inputs.appendVector(makeActionLoads());
    uint64_t bytes;
    auto loads = makeLoads(inputs, bytes);
    runShape("PingLoads"_s, bytes, 32, 0x531f6624efe4c9e3ULL, [&](auto& digest) {
        for (auto& load : loads) {
            auto mainFrameContext = load.info.mainFrameContext ? ContentExtensionsBackend::MainFrameContext::Yes : ContentExtensionsBackend::MainFrameContext::No;
            auto results = backend.processContentRuleListsForPingLoad(load.info.resourceURL, load.info.mainDocumentURL, load.info.frameURL, load.httpMethod, mainFrameContext);
            addResults(digest, results);
            ResourceRequest request { URL { load.info.resourceURL } };
            applyResultsToRequest(WTF::move(results), nullptr, request);
            addRequest(digest, request);
            digest.add(ContentExtensionsBackend::shouldBeMadeSecure(load.info.resourceURL));
        }
    });
}

} // namespace TestWebKitAPI

#endif // ENABLE(CONTENT_EXTENSIONS)
