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

#if WK_HAVE_C_SPI

#include "Helpers/PlatformUtilities.h"
#include "Helpers/PlatformWebView.h"
#include "Helpers/Test.h"
#include <WebKit/WKArray.h>
#include <WebKit/WKContext.h>
#include <WebKit/WKContextConfigurationRef.h>
#include <WebKit/WKFrameInfoRef.h>
#include <WebKit/WKFramePolicyListener.h>
#include <WebKit/WKHTTPCookieStoreRef.h>
#include <WebKit/WKNavigationActionRef.h>
#include <WebKit/WKNavigationResponseRef.h>
#include <WebKit/WKPage.h>
#include <WebKit/WKPageConfigurationRef.h>
#include <WebKit/WKPageNavigationClient.h>
#include <WebKit/WKPreferencesRef.h>
#include <WebKit/WKPreferencesRefPrivate.h>
#include <WebKit/WKRetainPtr.h>
#include <WebKit/WKSecurityOriginRef.h>
#include <WebKit/WKString.h>
#include <WebKit/WKURL.h>
#include <WebKit/WKURLRequest.h>
#include <WebKit/WKURLResponse.h>
#include <WebKit/WKUserContentControllerRef.h>
#include <WebKit/WKWebsiteDataStoreRef.h>
#include <WebKit/WKWebsitePolicies.h>
#include <array>
#include <bit>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <span>
#include <string_view>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/text/ASCIILiteral.h>

// In-tree speed and checksum benchmark for the UI process's C API (the WK*Ref functions of UIProcess/API/C and
// Shared/API/c), written against the public C headers only, so the same source builds against the C++ and the Swift
// implementations. Every shape is cold: it measures the cost of calls into the API objects, never a page or a network
// load. Each TEST runs one deterministic pass and checks its checksum against the value recorded below (0 means
// unpinned until the first baseline run, which prints it). With WEBKIT_RUN_BENCHMARKS=1 each shape repeats for at least
// one second and prints
//     <Shape>: <ms> ms <n> MB/s checksum=<hex>
// where a "byte" is one 8-byte word crossing per C call, so MB/s is the call rate. WEBKIT_BENCH_SETUP_ONLY=1 stops a
// shape after its setup, warm-up and checksum pass, with no timing line.
//
//   PreferencesSetGet          every kind of WKPreferences accessor (bool, uint32, double, string, enum), batching,
//                              WKPreferencesCreateCopy and the feature lists
//   PageConfigurationBuild     WKPageConfigurationCreate with its setters and getters, with a fresh preferences object,
//                              user content controller and website policies per configuration
//   ContextConfigurationBuild  WKContextConfigurationCreate with its setters and getters (strings, an array, bools)
//   NavigationObjectsGetters   the getters of a captured navigation action, its frame info, the navigation response and
//                              its URL response
//   CookieStoreRoundTrip       WKHTTPCookieStoreSetHTTPCookieAcceptPolicy and WKHTTPCookieStoreDeleteAllCookies, each
//                              completing through the network process on the main run loop
//   StartUp                    empty: the start-up process whose cost the comparison subtracts

namespace TestWebKitAPI {

namespace CAPIBench {

// Recorded per-shape checksums (the first baseline run prints them; 0 is unpinned).
static constexpr uint64_t expectedPreferencesSetGetChecksum = 0x785078b051027b72ULL;
static constexpr uint64_t expectedPageConfigurationBuildChecksum = 0x0838e55497e1ade3ULL;
static constexpr uint64_t expectedContextConfigurationBuildChecksum = 0xa82a441ea931b5adULL;
static constexpr uint64_t expectedNavigationObjectsGettersChecksum = 0x6607b161dc2beebeULL;
static constexpr uint64_t expectedCookieStoreRoundTripChecksum = 0xc1b38190cdf61562ULL;

static constexpr unsigned preferencesTableRepetitions = 20;
static constexpr unsigned pageConfigurationRepetitions = 200;
static constexpr unsigned contextConfigurationRepetitions = 500;
static constexpr unsigned navigationGetterRepetitions = 500;
static constexpr unsigned cookieRoundTrips = 40;

struct BenchResult {
    uint64_t checksum { 0 };
    uint64_t calls { 0 };
};

class Digest {
public:
    void add(uint64_t value)
    {
        m_hash ^= value;
        m_hash *= 0x100000001b3ull;
        m_hash ^= m_hash >> 29;
    }

    // The length and the first 64 UTF-8 bytes of a string the API returned, so that the digest covers the content
    // without making the string's conversion the thing measured.
    void addString(WKStringRef string)
    {
        if (!string) {
            add(0xdeadbeefull);
            return;
        }
        std::array<char, 64> buffer;
        size_t written = WKStringGetUTF8CString(string, buffer.data(), buffer.size());
        add(static_cast<uint64_t>(WKStringGetLength(string)));
        add(static_cast<uint64_t>(written));
        for (char character : std::span<const char> { buffer.data(), std::min(written, buffer.size()) })
            add(static_cast<uint64_t>(static_cast<unsigned char>(character)));
    }

    void addString(const WKRetainPtr<WKStringRef>& string) { addString(string.get()); }

    uint64_t value() const { return m_hash; }

private:
    uint64_t m_hash { 0xcbf29ce484222325ull };
};

static bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string_view { value } != "0";
}

static bool setupOnly()
{
    auto* value = getenv("WEBKIT_BENCH_SETUP_ONLY");
    return value && *value && std::string_view { value } != "0";
}

// One untimed pass (the objects' first-touch state is then the steady state), one pass whose checksum is compared with
// the recorded one, and, under WEBKIT_RUN_BENCHMARKS, passes until a second has gone by, each compared with the first.
template<typename Pass>
static void runShape(ASCIILiteral name, uint64_t expectedChecksum, Pass&& pass)
{
    pass();
    BenchResult first = pass();
    if (expectedChecksum)
        EXPECT_EQ(first.checksum, expectedChecksum);
    else {
        EXPECT_NE(first.checksum, 0ull);
        SAFE_PRINTF("%s: checksum=%016llx\n", name, static_cast<unsigned long long>(first.checksum));
        fflush(stdout);
    }

    if (!runsBenchmarks() || setupOnly())
        return;

    uint64_t totalCalls = 0;
    auto start = MonotonicTime::now();
    double elapsed = 0;
    do {
        BenchResult result = pass();
        EXPECT_EQ(result.checksum, first.checksum);
        totalCalls += result.calls;
        elapsed = (MonotonicTime::now() - start).seconds();
    } while (elapsed < 1.0);

    double megabytesPerSecond = static_cast<double>(totalCalls) * 8 / elapsed / 1e6;
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=%016llx\n", name, elapsed * 1000.0, megabytesPerSecond, static_cast<unsigned long long>(first.checksum));
}

// MARK: - PreferencesSetGet

#define FOR_EACH_PUBLIC_BOOL_PREFERENCE(macro) \
    macro(JavaScriptEnabled) \
    macro(JavaScriptMarkupEnabled) \
    macro(LoadsImagesAutomatically) \
    macro(LoadsSiteIconsIgnoringImageLoadingPreference) \
    macro(LocalStorageEnabled) \
    macro(DatabasesEnabled) \
    macro(JavaScriptCanOpenWindowsAutomatically) \
    macro(DeveloperExtrasEnabled) \
    macro(TextAreasAreResizable) \
    macro(TabsToLinks) \
    macro(AuthorAndUserStylesEnabled) \
    macro(ShouldPrintBackgrounds) \
    macro(JavaScriptCanAccessClipboard) \
    macro(FullScreenEnabled) \
    macro(AVFoundationEnabled) \
    macro(WebAudioEnabled) \
    macro(SuppressesIncrementalRendering) \
    macro(BackspaceKeyNavigationEnabled) \
    macro(CaretBrowsingEnabled) \
    macro(ShouldDisplaySubtitles) \
    macro(ShouldDisplayCaptions) \
    macro(ShouldDisplayTextDescriptions) \
    macro(NotificationsEnabled) \
    macro(ShouldRespectImageOrientation) \
    macro(EncodingDetectorEnabled) \
    macro(TextAutosizingEnabled) \
    macro(TextAutosizingUsesIdempotentMode) \
    macro(AsynchronousSpellCheckingEnabled) \
    macro(MediaDevicesEnabled) \
    macro(PeerConnectionEnabled) \
    macro(SpatialNavigationEnabled) \
    macro(IgnoreViewportScalingConstraints) \
    macro(AllowsAirPlayForMediaPlayback) \
    macro(ApplePayEnabled) \
    macro(CSSTransformStyleSeparatedEnabled) \
    macro(ApplePayCapabilityDisclosureAllowed) \
    macro(LegacyEncryptedMediaAPIEnabled) \
    macro(AllowMediaContentTypesRequiringHardwareSupportAsFallback) \
    macro(MediaCapabilitiesEnabled) \
    macro(ProcessSwapOnNavigationEnabled) \
    macro(WebSQLDisabled) \
    macro(VP9DecoderEnabled) \
    macro(RemotePlaybackEnabled) \
    macro(ShouldUseServiceWorkerShortTimeout) \
    macro(RequestVideoFrameCallbackEnabled)

#define FOR_EACH_PRIVATE_BOOL_PREFERENCE(macro) \
    macro(AcceleratedDrawingEnabled) \
    macro(CanvasUsesAcceleratedDrawing) \
    macro(AcceleratedCompositingEnabled) \
    macro(CompositingBordersVisible) \
    macro(WebGLEnabled) \
    macro(NeedsSiteSpecificQuirks) \
    macro(DOMTimersThrottlingEnabled) \
    macro(PageCacheEnabled) \
    macro(DOMPasteAllowed) \
    macro(WebSecurityEnabled) \
    macro(UniversalAccessFromFileURLsAllowed) \
    macro(FileAccessFromFileURLsAllowed) \
    macro(MediaPlaybackRequiresUserGesture) \
    macro(VideoPlaybackRequiresUserGesture) \
    macro(AudioPlaybackRequiresUserGesture) \
    macro(MediaPlaybackAllowsInline) \
    macro(BeaconAPIEnabled) \
    macro(MockScrollbarsEnabled) \
    macro(DiagnosticLoggingEnabled) \
    macro(InteractiveFormValidationEnabled) \
    macro(CookieEnabled) \
    macro(PDFPluginEnabled) \
    macro(SmartInsertDeleteEnabled) \
    macro(ThreadedScrollingEnabled) \
    macro(MediaSourceEnabled) \
    macro(TelephoneNumberParsingEnabled) \
    macro(GamepadsEnabled) \
    macro(MetaRefreshEnabled) \
    macro(HTTPEquivEnabled) \
    macro(MockCaptureDevicesEnabled) \
    macro(DownloadAttributeEnabled) \
    macro(AttachmentElementEnabled) \
    macro(DataTransferItemsEnabled) \
    macro(WebShareEnabled) \
    macro(LinkPreloadEnabled) \
    macro(MediaPreloadingEnabled) \
    macro(WebAuthenticationEnabled) \
    macro(ColorFilterEnabled) \
    macro(InvisibleMediaAutoplayPermitted) \
    macro(ShouldAllowUserInstalledFonts) \
    macro(LargeImageAsyncDecodingEnabled)

#define FOR_EACH_STRING_PREFERENCE(macro) \
    macro(StandardFontFamily) \
    macro(FixedFontFamily) \
    macro(SerifFontFamily) \
    macro(SansSerifFontFamily) \
    macro(CursiveFontFamily) \
    macro(FantasyFontFamily) \
    macro(PictographFontFamily) \
    macro(MathFontFamily) \
    macro(DefaultTextEncodingName) \
    macro(MediaContentTypesRequiringHardwareSupport)

#define FOR_EACH_UINT32_PREFERENCE(macro) \
    macro(DefaultFontSize) \
    macro(DefaultFixedFontSize) \
    macro(MinimumFontSize)

#define FOR_EACH_DOUBLE_PREFERENCE(macro) \
    macro(ManagedMediaSourceLowThreshold) \
    macro(ManagedMediaSourceHighThreshold) \
    macro(IncrementalRenderingSuppressionTimeout) \
    macro(MinimumZoomFontSize)

// Each accessor pair is driven false, true, false, reading back after every write.
#define EXERCISE_BOOL_PREFERENCE(name) \
    do { \
        WKPreferencesSet##name(preferences, false); \
        bits = (bits << 1) | (WKPreferencesGet##name(preferences) ? 1 : 0); \
        WKPreferencesSet##name(preferences, true); \
        bits = (bits << 1) | (WKPreferencesGet##name(preferences) ? 1 : 0); \
        WKPreferencesSet##name(preferences, false); \
        bits = (bits << 1) | (WKPreferencesGet##name(preferences) ? 1 : 0); \
        calls += 6; \
        digest.add(bits); \
    } while (0);

#define EXERCISE_UINT32_PREFERENCE(name) \
    do { \
        for (uint32_t value : { 9u, 16u, 24u }) { \
            WKPreferencesSet##name(preferences, value); \
            digest.add(WKPreferencesGet##name(preferences)); \
            calls += 2; \
        } \
    } while (0);

#define EXERCISE_DOUBLE_PREFERENCE(name) \
    do { \
        for (double value : { 0.25, 1.5, 30.0 }) { \
            WKPreferencesSet##name(preferences, value); \
            digest.add(std::bit_cast<uint64_t>(WKPreferencesGet##name(preferences))); \
            calls += 2; \
        } \
    } while (0);

#define EXERCISE_STRING_PREFERENCE(name) \
    do { \
        for (auto& value : strings) { \
            WKPreferencesSet##name(preferences, value.get()); \
            auto copy = adoptWK(WKPreferencesCopy##name(preferences)); \
            digest.addString(copy); \
            calls += 2; \
        } \
    } while (0);

struct PreferencesFixture {
    PreferencesFixture()
        : preferences(adoptWK(WKPreferencesCreate()))
        , strings { Util::toWK("Helvetica"), Util::toWK("Times New Roman"), Util::toWK("Menlo"), Util::toWK("UTF-8"), Util::toWK("Arial \xE6\x97\xA5\xE6\x9C\xAC \xC3\x85 and a name that is longer than sixty-four bytes in total, to cross the digest's prefix") }
    {
    }

    WKRetainPtr<WKPreferencesRef> preferences;
    std::array<WKRetainPtr<WKStringRef>, 5> strings;
};

static BenchResult runPreferencesSetGetPass(PreferencesFixture& fixture)
{
    WKPreferencesRef preferences = fixture.preferences.get();
    auto& strings = fixture.strings;
    Digest digest;
    uint64_t calls = 0;
    uint64_t bits = 0;

    for (unsigned repetition = 0; repetition < preferencesTableRepetitions; ++repetition) {
        FOR_EACH_PUBLIC_BOOL_PREFERENCE(EXERCISE_BOOL_PREFERENCE)
        FOR_EACH_PRIVATE_BOOL_PREFERENCE(EXERCISE_BOOL_PREFERENCE)
        FOR_EACH_UINT32_PREFERENCE(EXERCISE_UINT32_PREFERENCE)
        FOR_EACH_DOUBLE_PREFERENCE(EXERCISE_DOUBLE_PREFERENCE)
        FOR_EACH_STRING_PREFERENCE(EXERCISE_STRING_PREFERENCE)

        for (auto policy : { kWKAllowAllStorage, kWKBlockThirdPartyStorage, kWKBlockAllStorage }) {
            WKPreferencesSetStorageBlockingPolicy(preferences, policy);
            digest.add(static_cast<uint64_t>(WKPreferencesGetStorageBlockingPolicy(preferences)));
            calls += 2;
        }

        // One update at the end of the batch.
        WKPreferencesStartBatchingUpdates(preferences);
        WKPreferencesSetJavaScriptEnabled(preferences, false);
        WKPreferencesSetLoadsImagesAutomatically(preferences, false);
        WKPreferencesSetDefaultFontSize(preferences, 13);
        WKPreferencesEndBatchingUpdates(preferences);
        digest.add(WKPreferencesGetJavaScriptEnabled(preferences));
        digest.add(WKPreferencesGetLoadsImagesAutomatically(preferences));
        digest.add(WKPreferencesGetDefaultFontSize(preferences));
        calls += 8;
    }

    // Once per pass: the copy of the whole store and the feature lists.
    auto copy = adoptWK(WKPreferencesCreateCopy(preferences));
    digest.add(WKPreferencesGetJavaScriptEnabled(copy.get()));
    digest.add(WKPreferencesGetDefaultFontSize(copy.get()));
    // The number of features depends on the build configuration (Debug and Release differ), so only the lists' existence is digested.
    auto experimentalFeatures = adoptWK(WKPreferencesCopyExperimentalFeatures(preferences));
    digest.add(experimentalFeatures.get() != nullptr);
    auto internalDebugFeatures = adoptWK(WKPreferencesCopyInternalDebugFeatures(preferences));
    digest.add(internalDebugFeatures.get() != nullptr);
    calls += 7;

    return { digest.value(), calls };
}

// MARK: - PageConfigurationBuild

static BenchResult runPageConfigurationBuildPass(WKContextRef context, WKWebsiteDataStoreRef dataStore)
{
    Digest digest;
    uint64_t calls = 0;

    for (unsigned repetition = 0; repetition < pageConfigurationRepetitions; ++repetition) {
        auto configuration = adoptWK(WKPageConfigurationCreate());
        auto preferences = adoptWK(WKPreferencesCreate());
        auto userContentController = adoptWK(WKUserContentControllerCreate());
        auto policies = adoptWK(WKWebsitePoliciesCreate());

        WKPageConfigurationSetContext(configuration.get(), context);
        WKPageConfigurationSetUserContentController(configuration.get(), userContentController.get());
        WKPageConfigurationSetPreferences(configuration.get(), preferences.get());
        WKPageConfigurationSetWebsiteDataStore(configuration.get(), dataStore);
        WKPageConfigurationSetDefaultWebsitePolicies(configuration.get(), policies.get());
        WKPageConfigurationSetInitialCapitalizationEnabled(configuration.get(), repetition & 1);
        WKPageConfigurationSetBackgroundCPULimit(configuration.get(), 0.5);
        WKPageConfigurationSetAllowTestOnlyIPC(configuration.get(), true);
        WKPageConfigurationSetShouldSendConsoleLogsToUIProcessForTesting(configuration.get(), true);
        WKPageConfigurationSetPortsForUpgradingInsecureSchemeForTesting(configuration.get(), 80, 443);

        // The getters return the objects that were set, not copies.
        digest.add(WKPageConfigurationGetContext(configuration.get()) == context);
        digest.add(WKPageConfigurationGetUserContentController(configuration.get()) == userContentController.get());
        digest.add(WKPageConfigurationGetPreferences(configuration.get()) == preferences.get());
        digest.add(WKPageConfigurationGetWebsiteDataStore(configuration.get()) == dataStore);
        digest.add(WKPageConfigurationGetDefaultWebsitePolicies(configuration.get()) == policies.get());

        // A configuration that was never given preferences makes its own.
        auto bare = adoptWK(WKPageConfigurationCreate());
        digest.add(WKPageConfigurationGetPreferences(bare.get()) != nullptr);
        calls += 21;
    }

    return { digest.value(), calls };
}

// MARK: - ContextConfigurationBuild

static BenchResult runContextConfigurationBuildPass(std::array<WKTypeRef, 2>& languages, WKStringRef bundlePath, WKStringRef timeZone)
{
    Digest digest;
    uint64_t calls = 0;

    for (unsigned repetition = 0; repetition < contextConfigurationRepetitions; ++repetition) {
        auto configuration = adoptWK(WKContextConfigurationCreate());
        auto overrideLanguages = adoptWK(WKArrayCreate(languages.data(), languages.size()));

        WKContextConfigurationSetInjectedBundlePath(configuration.get(), bundlePath);
        WKContextConfigurationSetOverrideLanguages(configuration.get(), overrideLanguages.get());
        WKContextConfigurationSetTimeZoneOverride(configuration.get(), timeZone);
        WKContextConfigurationSetFullySynchronousModeIsAllowedForTesting(configuration.get(), repetition & 1);
        WKContextConfigurationSetIgnoreSynchronousMessagingTimeoutsForTesting(configuration.get(), !(repetition & 1));
        WKContextConfigurationSetProcessSwapsOnNavigation(configuration.get(), true);
        WKContextConfigurationSetPrewarmsProcessesAutomatically(configuration.get(), false);
        WKContextConfigurationSetUsesWebProcessCache(configuration.get(), repetition & 2);
        WKContextConfigurationSetAlwaysKeepAndReuseSwappedProcesses(configuration.get(), repetition & 4);
        WKContextConfigurationSetShouldCaptureAudioInUIProcess(configuration.get(), false);
        WKContextConfigurationSetShouldConfigureJSCForTesting(configuration.get(), false);
        WKContextConfigurationSetMemoryLimitForTesting(configuration.get(), 0);

        digest.addString(adoptWK(WKContextConfigurationCopyInjectedBundlePath(configuration.get())));
        auto copiedLanguages = adoptWK(WKContextConfigurationCopyOverrideLanguages(configuration.get()));
        digest.add(WKArrayGetSize(copiedLanguages.get()));
        if (WKArrayGetSize(copiedLanguages.get()))
            digest.addString(static_cast<WKStringRef>(WKArrayGetItemAtIndex(copiedLanguages.get(), 0)));
        digest.addString(adoptWK(WKContextConfigurationCopyTimeZoneOverride(configuration.get())));
        digest.add(WKContextConfigurationFullySynchronousModeIsAllowedForTesting(configuration.get()));
        digest.add(WKContextConfigurationIgnoreSynchronousMessagingTimeoutsForTesting(configuration.get()));
        digest.add(WKContextConfigurationProcessSwapsOnNavigation(configuration.get()));
        digest.add(WKContextConfigurationPrewarmsProcessesAutomatically(configuration.get()));
        digest.add(WKContextConfigurationUsesWebProcessCache(configuration.get()));
        digest.add(WKContextConfigurationAlwaysKeepAndReuseSwappedProcesses(configuration.get()));
        calls += 28;
    }

    return { digest.value(), calls };
}

// MARK: - NavigationObjectsGetters

struct CapturedNavigation {
    WKRetainPtr<WKNavigationActionRef> action;
    WKRetainPtr<WKNavigationResponseRef> response;
    bool didFinish { false };
};

static void decidePolicyForNavigationAction(WKPageRef, WKNavigationActionRef navigationAction, WKFramePolicyListenerRef listener, WKTypeRef, const void* clientInfo)
{
    auto* captured = static_cast<CapturedNavigation*>(const_cast<void*>(clientInfo));
    if (!captured->action)
        captured->action = navigationAction;
    WKFramePolicyListenerUse(listener);
}

static void decidePolicyForNavigationResponse(WKPageRef, WKNavigationResponseRef navigationResponse, WKFramePolicyListenerRef listener, WKTypeRef, const void* clientInfo)
{
    auto* captured = static_cast<CapturedNavigation*>(const_cast<void*>(clientInfo));
    if (!captured->response)
        captured->response = navigationResponse;
    WKFramePolicyListenerUse(listener);
}

static void didFinishNavigation(WKPageRef, WKNavigationRef, WKTypeRef, const void* clientInfo)
{
    static_cast<CapturedNavigation*>(const_cast<void*>(clientInfo))->didFinish = true;
}

// A URL's scheme and last path component only: the directory the test resources are in differs between trees.
static void addURL(Digest& digest, WKURLRef url)
{
    if (!url) {
        digest.add(0xdeadbeefull);
        return;
    }
    digest.addString(adoptWK(WKURLCopyScheme(url)));
    digest.addString(adoptWK(WKURLCopyLastPathComponent(url)));
}

static BenchResult runNavigationObjectsGettersPass(WKPageRef page, WKNavigationActionRef action, WKNavigationResponseRef response)
{
    uint64_t calls = 0;
    uint64_t firstDigest = 0;
    uint64_t mismatches = 0;

    for (unsigned repetition = 0; repetition < navigationGetterRepetitions; ++repetition) {
        Digest digest;

        digest.add(WKNavigationActionShouldPerformDownload(action));
        digest.add(WKNavigationActionGetShouldOpenExternalSchemes(action));
        digest.add(static_cast<uint64_t>(WKNavigationActionGetNavigationType(action)));
        digest.add(WKNavigationActionHasUnconsumedUserGesture(action));
        auto request = adoptWK(WKNavigationActionCopyRequest(action));
        addURL(digest, adoptWK(WKURLRequestCopyURL(request.get())).get());
        auto targetFrame = adoptWK(WKNavigationActionCopyTargetFrameInfo(action));
        digest.add(WKFrameInfoGetIsMainFrame(targetFrame.get()));
        digest.add(WKFrameInfoGetPage(targetFrame.get()) == page);
        auto frameHandle = adoptWK(WKFrameInfoCreateFrameHandleRef(targetFrame.get()));
        digest.add(frameHandle.get() != nullptr);
        auto origin = adoptWK(WKFrameInfoCopySecurityOrigin(targetFrame.get()));
        digest.addString(adoptWK(WKSecurityOriginCopyProtocol(origin.get())));
        digest.addString(adoptWK(WKSecurityOriginCopyHost(origin.get())));
        digest.add(WKSecurityOriginGetPort(origin.get()));

        digest.add(WKNavigationResponseCanShowMIMEType(response));
        auto urlResponse = adoptWK(WKNavigationResponseCopyResponse(response));
        addURL(digest, adoptWK(WKURLResponseCopyURL(urlResponse.get())).get());
        digest.addString(adoptWK(WKURLResponseCopyMIMEType(urlResponse.get())));
        digest.add(static_cast<uint64_t>(WKURLResponseHTTPStatusCode(urlResponse.get())));
        digest.add(WKURLResponseIsAttachment(urlResponse.get()));
        digest.add(WKURLResponseGetExpectedContentLength(urlResponse.get()));
        auto responseFrame = adoptWK(WKNavigationResponseCopyFrameInfo(response));
        digest.add(WKFrameInfoGetIsMainFrame(responseFrame.get()));
        calls += 40;

        if (!repetition)
            firstDigest = digest.value();
        else if (digest.value() != firstDigest)
            ++mismatches;
    }

    Digest result;
    result.add(firstDigest);
    result.add(mismatches);
    return { result.value(), calls };
}

// MARK: - CookieStoreRoundTrip

struct CookieCallbackState {
    unsigned acceptPolicyCallbacks { 0 };
    unsigned deleteCallbacks { 0 };
    bool done { false };
};

static void didSetAcceptPolicy(void* context)
{
    auto* state = static_cast<CookieCallbackState*>(context);
    ++state->acceptPolicyCallbacks;
    state->done = true;
}

static void didDeleteAllCookies(void* context)
{
    auto* state = static_cast<CookieCallbackState*>(context);
    ++state->deleteCallbacks;
    state->done = true;
}

static BenchResult runCookieStoreRoundTripPass(WKHTTPCookieStoreRef cookieStore, CookieCallbackState& state)
{
    Digest digest;
    uint64_t calls = 0;
    constexpr std::array policies { kWKHTTPCookieAcceptPolicyAlways, kWKHTTPCookieAcceptPolicyNever, kWKHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain, kWKHTTPCookieAcceptPolicyExclusivelyFromMainDocumentDomain };
    state = { };

    for (unsigned roundTrip = 0; roundTrip < cookieRoundTrips; ++roundTrip) {
        state.done = false;
        WKHTTPCookieStoreSetHTTPCookieAcceptPolicy(cookieStore, policies[roundTrip % policies.size()], &state, didSetAcceptPolicy);
        Util::run(&state.done);
        // Each callback has run exactly once, in the order the calls were made.
        digest.add((static_cast<uint64_t>(state.acceptPolicyCallbacks) << 32) | state.deleteCallbacks);

        state.done = false;
        WKHTTPCookieStoreDeleteAllCookies(cookieStore, &state, didDeleteAllCookies);
        Util::run(&state.done);
        digest.add((static_cast<uint64_t>(state.acceptPolicyCallbacks) << 32) | state.deleteCallbacks);
        calls += 2;
    }

    return { digest.value(), calls };
}

} // namespace CAPIBench

TEST(CAPIBench, PreferencesSetGet)
{
    CAPIBench::PreferencesFixture fixture;
    CAPIBench::runShape("PreferencesSetGet"_s, CAPIBench::expectedPreferencesSetGetChecksum, [&] {
        return CAPIBench::runPreferencesSetGetPass(fixture);
    });
}

TEST(CAPIBench, PageConfigurationBuild)
{
    auto context = adoptWK(WKContextCreateWithConfiguration(nullptr));
    auto dataStore = adoptWK(WKWebsiteDataStoreCreateNonPersistentDataStore());
    CAPIBench::runShape("PageConfigurationBuild"_s, CAPIBench::expectedPageConfigurationBuildChecksum, [&] {
        return CAPIBench::runPageConfigurationBuildPass(context.get(), dataStore.get());
    });
}

TEST(CAPIBench, ContextConfigurationBuild)
{
    auto english = Util::toWK("en-US");
    auto german = Util::toWK("de-DE");
    auto bundlePath = Util::toWK("/tmp/CAPIBench/InjectedBundle.bundle");
    auto timeZone = Util::toWK("Europe/Berlin");
    std::array<WKTypeRef, 2> languages { english.get(), german.get() };
    CAPIBench::runShape("ContextConfigurationBuild"_s, CAPIBench::expectedContextConfigurationBuildChecksum, [&] {
        return CAPIBench::runContextConfigurationBuildPass(languages, bundlePath.get(), timeZone.get());
    });
}

TEST(CAPIBench, NavigationObjectsGetters)
{
    CAPIBench::CapturedNavigation captured;

    auto context = adoptWK(WKContextCreateWithConfiguration(nullptr));
    PlatformWebView webView(context.get());

    WKPageNavigationClientV0 navigationClient;
    zeroBytes(navigationClient);
    navigationClient.base.version = 0;
    navigationClient.base.clientInfo = &captured;
    navigationClient.decidePolicyForNavigationAction = CAPIBench::decidePolicyForNavigationAction;
    navigationClient.decidePolicyForNavigationResponse = CAPIBench::decidePolicyForNavigationResponse;
    navigationClient.didFinishNavigation = CAPIBench::didFinishNavigation;
    WKPageSetPageNavigationClient(webView.page(), &navigationClient.base);

    auto url = adoptWK(Util::createURLForResource("simple", "html"));
    WKPageLoadURL(webView.page(), url.get());
    Util::run(&captured.didFinish);
    ASSERT_NOT_NULL(captured.action.get());
    ASSERT_NOT_NULL(captured.response.get());

    CAPIBench::runShape("NavigationObjectsGetters"_s, CAPIBench::expectedNavigationObjectsGettersChecksum, [&] {
        return CAPIBench::runNavigationObjectsGettersPass(webView.page(), captured.action.get(), captured.response.get());
    });

    // The captured objects hold the page: release them before the view goes.
    captured.action.clear();
    captured.response.clear();
}

TEST(CAPIBench, CookieStoreRoundTrip)
{
    auto dataStore = adoptWK(WKWebsiteDataStoreCreateNonPersistentDataStore());
    auto* cookieStore = WKWebsiteDataStoreGetHTTPCookieStore(dataStore.get());
    ASSERT_NOT_NULL(cookieStore);
    CAPIBench::CookieCallbackState state;
    CAPIBench::runShape("CookieStoreRoundTrip"_s, CAPIBench::expectedCookieStoreRoundTripChecksum, [&] {
        return CAPIBench::runCookieStoreRoundTripPass(cookieStore, state);
    });
}

// Not a shape: the comparison runs it as the start-up process whose cost it subtracts.
TEST(CAPIBench, StartUp) { }

} // namespace TestWebKitAPI

#endif // WK_HAVE_C_SPI
