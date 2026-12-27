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

#if PLATFORM(MAC)

#import "Helpers/PlatformUtilities.h"
#import "Helpers/Test.h"
#import "Helpers/cocoa/TestNavigationDelegate.h"
#import "Helpers/cocoa/TestWKWebView.h"
#import <WebKit/NSAttributedString.h>
#import <WebKit/WKBackForwardListItemPrivate.h>
#import <WebKit/WKBackForwardListPrivate.h>
#import <WebKit/WKFindConfiguration.h>
#import <WebKit/WKFindResult.h>
#import <WebKit/WKNavigationActionPrivate.h>
#import <WebKit/WKPDFConfiguration.h>
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKWebViewConfigurationPrivate.h>
#import <WebKit/WKWebViewPrivate.h>
#import <WebKit/WKWebpagePreferencesPrivate.h>
#import <WebKit/_WKApplicationManifest.h>
#import <WebKit/_WKArchiveConfiguration.h>
#import <WebKit/_WKArchiveExclusionRule.h>
#import <WebKit/_WKAutomationSessionConfiguration.h>
#import <WebKit/_WKExperimentalFeature.h>
#import <WebKit/_WKFeature.h>
#import <WebKit/_WKIconLoadingDelegate.h>
#import <WebKit/_WKInternalDebugFeature.h>
#import <WebKit/_WKLinkIconParameters.h>
#import <WebKit/_WKModalContainerInfo.h>
#import <WebKit/_WKTextExtraction.h>
#import <WebKit/_WKTextManipulationToken.h>
#import <WebKit/_WKTextPreview.h>
#import <WebKit/_WKUserInitiatedAction.h>
#import <array>
#import <bit>
#import <cstdio>
#import <cstdlib>
#import <objc/message.h>
#import <objc/runtime.h>
#import <optional>
#import <wtf/MonotonicTime.h>
#import <wtf/RetainPtr.h>
#import <wtf/StdLibExtras.h>
#import <wtf/Vector.h>

// Measures the Objective-C API classes of the UI process through the selectors a client sends.
//
// The property shapes call each property's getter and setter by selector through objc_msgSend, over tables of the
// selectors the headers declare; the kind of each value (BOOL, integer, floating point, object) is
// read from the method's type encoding at setup, so a selector the class lacks is left out, and the number of selectors
// that remain is part of the checksum. The timed loops add each value to a running hash and nothing else.
//
// By default each test runs its pass once and EXPECT_EQs the checksum of what the pass observed against a recorded value.
// With WEBKIT_RUN_BENCHMARKS set it then repeats the pass for a second or more and prints
// "<Shape>: <ms> ms <n> MB/s checksum=<digest>", where the bytes are eight for each call or step the shape stands for. With
// WEBKIT_BENCH_SETUP_ONLY set as well it does the setup and the checksum pass and nothing else. Nothing asserts on time.

// WKScrollGeometry's header is not installed for clients of the framework, so the scroll geometry shapes
// declare the getters they read as a protocol and find the class by name.
@protocol CocoaAPIBenchScrollGeometry <NSObject>
@property (nonatomic, readonly) CGSize containerSize;
@property (nonatomic, readonly) NSEdgeInsets contentInsets;
@property (nonatomic, readonly) CGPoint contentOffset;
@property (nonatomic, readonly) CGSize contentSize;
@end

static bool benchIconParametersReceived;

@interface CocoaAPIBenchIconDelegate : NSObject <_WKIconLoadingDelegate>
@property (nonatomic, readonly) _WKLinkIconParameters *touchIcon;
@end

@implementation CocoaAPIBenchIconDelegate {
    RetainPtr<_WKLinkIconParameters> _touchIcon;
}

- (_WKLinkIconParameters *)touchIcon
{
    return _touchIcon.get();
}

- (void)webView:(WKWebView *)webView shouldLoadIconWithParameters:(_WKLinkIconParameters *)parameters completionHandler:(void (^)(void (^)(NSData *)))completionHandler
{
    if (parameters.iconType == WKLinkIconTypeTouchIcon && !_touchIcon) {
        _touchIcon = parameters;
        benchIconParametersReceived = true;
    }
    completionHandler(nil);
}

@end

namespace TestWebKitAPI {

namespace CocoaAPIBench {

// The checksum of one pass of each shape, which pins the values the pass reads back from the API.
static constexpr uint64_t expectedPreferencesReads = 0xff899cdd4f6d3c99;
static constexpr uint64_t expectedPreferencesWrites = 0xa28a4b0ba957952a;
static constexpr uint64_t expectedConfigurationCopy = 0x32110688475e051a;
static constexpr uint64_t expectedWebpagePreferencesRoundTrip = 0x706fca4e6243af39;
static constexpr uint64_t expectedNavigationActionProperties = 0xd002747b01ebc4a7;
static constexpr uint64_t expectedUserScriptCreate = 0x8dd4b6585ca0341d;
static constexpr uint64_t expectedArchiveRoundTrip = 0x14a441a16fa820ca;
static constexpr uint64_t expectedTextExtractionResult = 0x81572d26c967da57;
static constexpr uint64_t expectedAttributedStringFromHTML = 0xd7462846b52c9477;
static constexpr uint64_t expectedBackForwardListItemProperties = 0x77addec8c39ef0e1;
static constexpr uint64_t expectedBackForwardListProperties = 0xbead4f3f0add70c0;
static constexpr uint64_t expectedUserInitiatedActionLifecycle = 0x9badebe649f912e5;
static constexpr uint64_t expectedScrollGeometryProperties = 0x0c535fb980453d25;
static constexpr uint64_t expectedArchiveConfigurationProperties = 0x18ff416c2cd6f965;
static constexpr uint64_t expectedArchiveConfigurationExclusionRules = 0xbf45473dfb388225;
static constexpr uint64_t expectedLinkIconParametersProperties = 0xad68fdd65218b3f5;
static constexpr uint64_t expectedTextManipulationTokenProperties = 0x1021d599ff51bd65;
static constexpr uint64_t expectedTextManipulationTokenCreate = 0xe91e6dd9e403d025;
static constexpr uint64_t expectedPreferencesJavaScriptEnabledRead = 0xd0e0dd0b4a6237ec;
static constexpr uint64_t expectedAutomationSessionConfigurationProperties = 0x39fabad6e951c606;
static constexpr uint64_t expectedAutomationSessionConfigurationCopy = 0x122cfa8424f646d0;
static constexpr uint64_t expectedAutomationSessionConfigurationCreate = 0xc5ac924eec2b420c;
static constexpr uint64_t expectedModalContainerInfoProperties = 0x6334dfb980453d25;
static constexpr uint64_t expectedModalContainerInfoCreate = 0xed0fae7324e709a5;
static constexpr uint64_t expectedFindConfigurationProperties = 0x8115442438eaf0d2;
static constexpr uint64_t expectedFindConfigurationCopy = 0x440990100e271146;
static constexpr uint64_t expectedFindResultProperties = 0xb4597de71e16fd25;
static constexpr uint64_t expectedFindResultCreate = 0xa27e906af9eed865;
static constexpr uint64_t expectedInspectorWindowProperties = 0x899b4bde94e4672c;
static constexpr uint64_t expectedPDFConfigurationProperties = 0xbcf845a428fb200f;
static constexpr uint64_t expectedPDFConfigurationCopy = 0xf64e03fe0fe59c25;
static constexpr uint64_t expectedPDFConfigurationCreate = 0x0b47c744d87f23a5;
static constexpr uint64_t expectedTextPreviewProperties = 0x27b1d0199b0b9a25;
static constexpr uint64_t expectedTextPreviewCreate = 0x68d139721db3b925;
static constexpr uint64_t expectedFeatureKindChecks = 0x082f1a07b4e87f2c;
static constexpr uint64_t expectedScrollGeometryCreate = 0xcfefc7f783edc725;

static constexpr unsigned preferencesRounds = 10000;
static constexpr unsigned configurationCopyRounds = 2000;
static constexpr unsigned webpagePreferencesRounds = 5000;
static constexpr unsigned navigationActionRounds = 20000;
static constexpr unsigned userScriptRounds = 1000;
static constexpr unsigned archiveRounds = 500;
static constexpr unsigned textExtractionRepetitions = 2;
static constexpr unsigned attributedStringLoads = 3;
static constexpr unsigned backForwardListRounds = 20000;
static constexpr unsigned userInitiatedActionRounds = 50000;
static constexpr unsigned scrollGeometryRounds = 200000;
static constexpr unsigned scrollGeometryReads = 4; // The getters of a geometry, each read once in a round.
static constexpr unsigned scrollGeometryCreateRounds = 200000;
static constexpr unsigned archiveConfigurationRounds = 100000;
static constexpr unsigned linkIconParametersRounds = 50000;
static constexpr unsigned textManipulationTokenRounds = 50000;
static constexpr unsigned textManipulationTokenCreateRounds = 20000;
static constexpr unsigned javaScriptEnabledRounds = 1000000;
static constexpr unsigned automationSessionConfigurationRounds = 100000;
static constexpr unsigned automationSessionConfigurationCopyRounds = 100000;
static constexpr unsigned automationSessionConfigurationCreateRounds = 300000;
static constexpr unsigned modalContainerInfoRounds = 2000000;
static constexpr unsigned modalContainerInfoCreateRounds = 500000;
static constexpr unsigned findConfigurationRounds = 300000;
static constexpr unsigned findConfigurationCopyRounds = 200000;
static constexpr unsigned findResultRounds = 2000000;
static constexpr unsigned findResultCreateRounds = 300000;
static constexpr unsigned inspectorWindowRounds = 1000000;
static constexpr unsigned pdfConfigurationRounds = 500000;
static constexpr unsigned pdfConfigurationCopyRounds = 200000;
static constexpr unsigned pdfConfigurationCreateRounds = 500000;
static constexpr unsigned textPreviewRounds = 500000;
static constexpr unsigned textPreviewCreateRounds = 200000;
static constexpr unsigned featureKindCheckRounds = 2000;

static constexpr uint64_t hashBasis = 0xcbf29ce484222325ULL;
static constexpr uint64_t hashPrime = 0x100000001b3ULL;

static inline uint64_t mix(uint64_t accumulator, uint64_t value)
{
    return (accumulator ^ value) * hashPrime;
}

static bool benchmarksRequested()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && *value != '0';
}

static bool setupOnly()
{
    return getenv("WEBKIT_BENCH_SETUP_ONLY");
}

// A shape: setup builds the state untimed, body runs on it timed and leaves what it produced in the state, observe turns that
// into the checksum, untimed. A body can run again on the state it left: it ends where it began.
template<typename Setup, typename Body, typename Observe>
static void runShape(ASCIILiteral name, uint64_t expectedChecksum, size_t steps, Setup&& setup, Body&& body, Observe&& observe)
{
    auto state = setup();
    uint64_t checksum = 0;
    @autoreleasepool {
        body(state);
        checksum = observe(state);
    }
    EXPECT_EQ(expectedChecksum, checksum);
    if (expectedChecksum != checksum)
        SAFE_PRINTF("%s: checksum=%016llx (expected %016llx)\n", name, static_cast<unsigned long long>(checksum), static_cast<unsigned long long>(expectedChecksum));
    if (!benchmarksRequested() || setupOnly())
        return;

    uint64_t passes = 0;
    double elapsedMicroseconds = 0;
    bool differed = false;
    do {
        auto start = MonotonicTime::now();
        @autoreleasepool {
            body(state);
        }
        elapsedMicroseconds += (MonotonicTime::now() - start).microseconds();
        ++passes;
        if (observe(state) != checksum)
            differed = true;
    } while (elapsedMicroseconds < 1000000.0);
    EXPECT_FALSE(differed);
    SAFE_PRINTF("%s: %.1f ms %.2f MB/s checksum=%016llx\n", name, elapsedMicroseconds / 1000.0,
        static_cast<double>(steps) * 8 * passes / elapsedMicroseconds, static_cast<unsigned long long>(checksum));
}

// The shapes whose body leaves its checksum in the state's accumulator.
template<typename Setup, typename Body>
static void runShape(ASCIILiteral name, uint64_t expectedChecksum, size_t steps, Setup&& setup, Body&& body)
{
    runShape(name, expectedChecksum, steps, std::forward<Setup>(setup), std::forward<Body>(body), [](const auto& state) {
        return state.accumulator;
    });
}

// ---- Property tables. ----

struct PropertySpec {
    const char* getter;
    const char* setter; // Null for a read-only property.
};

static const PropertySpec preferencesProperties[] = {
    { "_acceleratedCompositingEnabled", "_setAcceleratedCompositingEnabled:" },
    { "_acceleratedDrawingEnabled", "_setAcceleratedDrawingEnabled:" },
    { "_accessHandleEnabled", "_setAccessHandleEnabled:" },
    { "_accessibilityIsolatedTreeEnabled", "_setAccessibilityIsolatedTreeEnabled:" },
    { "_aggressiveTileRetentionEnabled", "_setAggressiveTileRetentionEnabled:" },
    { "_allowFileAccessFromFileURLs", "_setAllowFileAccessFromFileURLs:" },
    { "_allowPrivacySensitiveOperationsInNonPersistentDataStores", "_setAllowPrivacySensitiveOperationsInNonPersistentDataStores:" },
    { "_allowsInlineMediaPlayback", "_setAllowsInlineMediaPlayback:" },
    { "_allowsPictureInPictureMediaPlayback", "_setAllowsPictureInPictureMediaPlayback:" },
    { "_animatedImageAsyncDecodingEnabled", "_setAnimatedImageAsyncDecodingEnabled:" },
    { "_appBadgeEnabled", "_setAppBadgeEnabled:" },
    { "_appNapEnabled", "_setAppNapEnabled:" },
    { "_applePayCapabilityDisclosureAllowed", "_setApplePayCapabilityDisclosureAllowed:" },
    { "_applePayEnabled", "_setApplePayEnabled:" },
    { "_artificialPluginInitializationDelayEnabled", "_setArtificialPluginInitializationDelayEnabled:" },
    { "_asynchronousPluginInitializationEnabled", "_setAsynchronousPluginInitializationEnabled:" },
    { "_authorAndUserStylesEnabled", "_setAuthorAndUserStylesEnabled:" },
    { "_avFoundationEnabled", "_setAVFoundationEnabled:" },
    { "_axCustomColorModeEnabled", "_setAXCustomColorModeEnabled:" },
    { "_backspaceKeyNavigationEnabled", "_setBackspaceKeyNavigationEnabled:" },
    { "_canvasUsesAcceleratedDrawing", "_setCanvasUsesAcceleratedDrawing:" },
    { "_clientBadgeEnabled", "_setClientBadgeEnabled:" },
    { "_colorFilterEnabled", "_setColorFilterEnabled:" },
    { "_compositingBordersVisible", "_setCompositingBordersVisible:" },
    { "_compositingRepaintCountersVisible", "_setCompositingRepaintCountersVisible:" },
    { "_contentChangeObserverEnabled", "_setContentChangeObserverEnabled:" },
    { "_contentSizeCategoryTextScaleEnabled", "_setContentSizeCategoryTextScaleEnabled:" },
    { "_cookieEnabled", "_setCookieEnabled:" },
    { "_cssTransformStyleSeparatedEnabled", "_setCSSTransformStyleSeparatedEnabled:" },
    { "_defaultFixedPitchFontSize", "_setDefaultFixedPitchFontSize:" },
    { "_defaultFontSize", "_setDefaultFontSize:" },
    { "_defaultTextEncodingName", "_setDefaultTextEncodingName:" },
    { "_developerExtrasEnabled", "_setDeveloperExtrasEnabled:" },
    { "_deviceOrientationEventEnabled", "_setDeviceOrientationEventEnabled:" },
    { "_diagnosticLoggingEnabled", "_setDiagnosticLoggingEnabled:" },
    { "_displayListDrawingEnabled", "_setDisplayListDrawingEnabled:" },
    { "_dnsPrefetchingEnabled", "_setDNSPrefetchingEnabled:" },
    { "_domPasteAllowed", "_setDOMPasteAllowed:" },
    { "_domTimersThrottlingEnabled", "_setDOMTimersThrottlingEnabled:" },
    { "_editableLinkBehavior", "_setEditableLinkBehavior:" },
    { "_enumeratingAllNetworkInterfacesEnabled", "_setEnumeratingAllNetworkInterfacesEnabled:" },
    { "_experimentalPlugInSandboxProfilesEnabled", "_setExperimentalPlugInSandboxProfilesEnabled:" },
    { "_fileSystemAccessEnabled", "_setFileSystemAccessEnabled:" },
    { "_fixedPitchFontFamily", "_setFixedPitchFontFamily:" },
    { "_fullScreenEnabled", "_setFullScreenEnabled:" },
    { "_getUserMediaRequiresFocus", "_setGetUserMediaRequiresFocus:" },
    { "_hiddenPageDOMTimerThrottlingAutoIncreases", "_setHiddenPageDOMTimerThrottlingAutoIncreases:" },
    { "_hiddenPageDOMTimerThrottlingEnabled", "_setHiddenPageDOMTimerThrottlingEnabled:" },
    { "_iceCandidateFilteringEnabled", "_setICECandidateFilteringEnabled:" },
    { "_inactiveMediaCaptureStreamRepromptIntervalInMinutes", "_setInactiveMediaCaptureStreamRepromptIntervalInMinutes:" },
    { "_inactiveMediaCaptureStreamRepromptWithoutUserGestureIntervalInMinutes", "_setInactiveMediaCaptureStreamRepromptWithoutUserGestureIntervalInMinutes:" },
    { "_inlineMediaPlaybackRequiresPlaysInlineAttribute", "_setInlineMediaPlaybackRequiresPlaysInlineAttribute:" },
    { "_interactionRegionInlinePadding", "_setInteractionRegionInlinePadding:" },
    { "_interactionRegionMinimumCornerRadius", "_setInteractionRegionMinimumCornerRadius:" },
    { "_interruptAudioOnPageVisibilityChangeEnabled", "_setInterruptAudioOnPageVisibilityChangeEnabled:" },
    { "_invisibleMediaAutoplayNotPermitted", "_setInvisibleMediaAutoplayNotPermitted:" },
    { "_isExtensibleSSOEnabled", "_setExtensibleSSOEnabled:" },
    { "_isSafeBrowsingEnabled", "_setSafeBrowsingEnabled:" },
    { "_isStandalone", "_setStandalone:" },
    { "_itpDebugModeEnabled", "_setItpDebugModeEnabled:" },
    { "_javaScriptCanAccessClipboard", "_setJavaScriptCanAccessClipboard:" },
    { "_javaScriptRuntimeFlags", "_setJavaScriptRuntimeFlags:" },
    { "_largeImageAsyncDecodingEnabled", "_setLargeImageAsyncDecodingEnabled:" },
    { "_legacyEncryptedMediaAPIEnabled", "_setLegacyEncryptedMediaAPIEnabled:" },
    { "_legacyLineLayoutVisualCoverageEnabled", "_setLegacyLineLayoutVisualCoverageEnabled:" },
    { "_loadsImagesAutomatically", "_setLoadsImagesAutomatically:" },
    { "_localFileContentSniffingEnabled", "_setLocalFileContentSniffingEnabled:" },
    { "_logsPageMessagesToSystemConsoleEnabled", "_setLogsPageMessagesToSystemConsoleEnabled:" },
    { "_lowPowerVideoAudioBufferSizeEnabled", "_setLowPowerVideoAudioBufferSizeEnabled:" },
    { "_mainContentUserGestureOverrideEnabled", "_setMainContentUserGestureOverrideEnabled:" },
    { "_managedMediaSourceEnabled", "_setManagedMediaSourceEnabled:" },
    { "_managedMediaSourceHighThreshold", "_setManagedMediaSourceHighThreshold:" },
    { "_managedMediaSourceLowThreshold", "_setManagedMediaSourceLowThreshold:" },
    { "_mediaCapabilityGrantsEnabled", "_setMediaCapabilityGrantsEnabled:" },
    { "_mediaCaptureRequiresSecureConnection", "_setMediaCaptureRequiresSecureConnection:" },
    { "_mediaDevicesEnabled", "_setMediaDevicesEnabled:" },
    { "_mediaPreferredFullscreenWidth", "_setMediaPreferredFullscreenWidth:" },
    { "_mediaSessionEnabled", "_setMediaSessionEnabled:" },
    { "_mediaSourceEnabled", "_setMediaSourceEnabled:" },
    { "_mediaStreamEnabled", "_setMediaStreamEnabled:" },
    { "_mockCaptureDevicesEnabled", "_setMockCaptureDevicesEnabled:" },
    { "_mockCaptureDevicesPromptEnabled", "_setMockCaptureDevicesPromptEnabled:" },
    { "_modelDocumentEnabled", "_setModelDocumentEnabled:" },
    { "_modelElementEnabled", "_setModelElementEnabled:" },
    { "_modelNoPortalAttributeEnabled", "_setModelNoPortalAttributeEnabled:" },
    { "_modelProcessEnabled", "_setModelProcessEnabled:" },
    { "_navigatorWebDriverActivePolicy", "_setNavigatorWebDriverActivePolicy:" },
    { "_needsInAppBrowserPrivacyQuirks", "_setNeedsInAppBrowserPrivacyQuirks:" },
    { "_needsSiteSpecificQuirks", "_setNeedsSiteSpecificQuirks:" },
    { "_needsStorageAccessFromFileURLsQuirk", "_setNeedsStorageAccessFromFileURLsQuirk:" },
    { "_notificationEventEnabled", "_setNotificationEventEnabled:" },
    { "_notificationsEnabled", "_setNotificationsEnabled:" },
    { "_offlineApplicationCacheIsEnabled", "_setOfflineApplicationCacheIsEnabled:" },
    { "_overlayRegionsEnabled", "_setOverlayRegionsEnabled:" },
    { "_pageCacheSupportsPlugins", "_setPageCacheSupportsPlugins:" },
    { "_pageVisibilityBasedProcessSuppressionEnabled", "_setPageVisibilityBasedProcessSuppressionEnabled:" },
    { "_pdfPluginEnabled", "_setPDFPluginEnabled:" },
    { "_peerConnectionEnabled", "_setPeerConnectionEnabled:" },
    { "_pitchCorrectionAlgorithm", "_setPitchCorrectionAlgorithm:" },
    { "_plugInSnapshottingEnabled", "_setPlugInSnapshottingEnabled:" },
    { "_privateClickMeasurementDebugModeEnabled", "_setPrivateClickMeasurementDebugModeEnabled:" },
    { "_privateClickMeasurementEnabled", "_setPrivateClickMeasurementEnabled:" },
    { "_punchOutWhiteBackgroundsInDarkMode", "_setPunchOutWhiteBackgroundsInDarkMode:" },
    { "_pushAPIEnabled", "_setPushAPIEnabled:" },
    { "_remotePlaybackEnabled", "_setRemotePlaybackEnabled:" },
    { "_requestAnimationFrameEnabled", "_setRequestAnimationFrameEnabled:" },
    { "_requiresFullscreenToLockScreenOrientation", "_setRequiresFullscreenToLockScreenOrientation:" },
    { "_requiresPageVisibilityForVideoToBeNowPlayingForTesting", "_setRequiresPageVisibilityForVideoToBeNowPlayingForTesting:" },
    { "_requiresPageVisibilityToPlayAudio", "_setRequiresPageVisibilityToPlayAudio:" },
    { "_requiresUserGestureForAudioPlayback", "_setRequiresUserGestureForAudioPlayback:" },
    { "_requiresUserGestureForVideoPlayback", "_setRequiresUserGestureForVideoPlayback:" },
    { "_resourceUsageOverlayVisible", "_setResourceUsageOverlayVisible:" },
    { "_screenCaptureEnabled", "_setScreenCaptureEnabled:" },
    { "_secureContextChecksEnabled", "_setSecureContextChecksEnabled:" },
    { "_serviceControlsEnabled", "_setServiceControlsEnabled:" },
    { "_serviceWorkerEntitlementDisabledForTesting", "_setServiceWorkerEntitlementDisabledForTesting:" },
    { "_shouldAllowDesignSystemUIFonts", "_setShouldAllowDesignSystemUIFonts:" },
    { "_shouldAllowUserInstalledFonts", "_setShouldAllowUserInstalledFonts:" },
    { "_shouldEnableTextAutosizingBoost", "_setShouldEnableTextAutosizingBoost:" },
    { "_shouldIgnoreMetaViewport", "_setShouldIgnoreMetaViewport:" },
    { "_shouldPrintBackgrounds", "_setShouldPrintBackgrounds:" },
    { "_shouldSuppressKeyboardInputDuringProvisionalNavigation", "_setShouldSuppressKeyboardInputDuringProvisionalNavigation:" },
    { "_showAXCustomColorModeControls", "_setShowAXCustomColorModeControls:" },
    { "_showsToolTipOverTruncatedText", "_setShowsToolTipOverTruncatedText:" },
    { "_siteIsolationEnabled", "_setSiteIsolationEnabled:" },
    { "_speechRecognitionEnabled", "_setSpeechRecognitionEnabled:" },
    { "_standardFontFamily", "_setStandardFontFamily:" },
    { "_storageAPIEnabled", "_setStorageAPIEnabled:" },
    { "_storageBlockingPolicy", "_setStorageBlockingPolicy:" },
    { "_subpixelAntialiasedLayerTextEnabled", "_setSubpixelAntialiasedLayerTextEnabled:" },
    { "_subpixelCSSOMElementMetricsEnabled", "_setSubpixelCSSOMElementMetricsEnabled:" },
    { "_suppressesIncrementalRendering", "_setSuppressesIncrementalRendering:" },
    { "_telephoneNumberDetectionIsEnabled", "_setTelephoneNumberDetectionIsEnabled:" },
    { "_textAreasAreResizable", "_setTextAreasAreResizable:" },
    { "_textAutosizingEnabled", "_setTextAutosizingEnabled:" },
    { "_textExtractionEnabled", "_setTextExtractionEnabled:" },
    { "_tiledScrollingIndicatorVisible", "_setTiledScrollingIndicatorVisible:" },
    { "_topNavigationToDataURLsAllowed", "_setTopNavigationToDataURLsAllowed:" },
    { "_universalAccessFromFileURLsAllowed", "_setUniversalAccessFromFileURLsAllowed:" },
    { "_updateSceneGeometryEnabled", "_setUpdateSceneGeometryEnabled:" },
    { "_useGiantTiles", "_setUseGiantTiles:" },
    { "_useUIProcessForBackForwardItemLoading", "_setUseUIProcessForBackForwardItemLoading:" },
    { "_usesPageCache", "_setUsesPageCache:" },
    { "_verifyWindowOpenUserGestureFromUIProcess", "_setVerifyWindowOpenUserGestureFromUIProcess:" },
    { "_videoFullscreenRequiresElementFullscreen", "_setVideoFullscreenRequiresElementFullscreen:" },
    { "_videoQualityIncludesDisplayCompositingEnabled", "_setVideoQualityIncludesDisplayCompositingEnabled:" },
    { "_viewGestureDebuggingEnabled", "_setViewGestureDebuggingEnabled:" },
    { "_visibleDebugOverlayRegions", "_setVisibleDebugOverlayRegions:" },
    { "_wantsBalancedSetDefersLoadingBehavior", "_setWantsBalancedSetDefersLoadingBehavior:" },
    { "_webArchiveDebugModeEnabled", "_setWebArchiveDebugModeEnabled:" },
    { "_webAudioEnabled", "_setWebAudioEnabled:" },
    { "_webGLEnabled", "_setWebGLEnabled:" },
    { "_webSecurityEnabled", "_setWebSecurityEnabled:" },
    { "inactiveSchedulingPolicy", "setInactiveSchedulingPolicy:" },
    { "isElementFullscreenEnabled", "setElementFullscreenEnabled:" },
    { "isFraudulentWebsiteWarningEnabled", "setFraudulentWebsiteWarningEnabled:" },
    { "isLookToScrollEnabled", "setIsLookToScrollEnabled:" },
    { "isSiteSpecificQuirksModeEnabled", "setSiteSpecificQuirksModeEnabled:" },
    { "isTextInteractionEnabled", "setTextInteractionEnabled:" },
    { "javaEnabled", "setJavaEnabled:" },
    { "javaScriptCanOpenWindowsAutomatically", "setJavaScriptCanOpenWindowsAutomatically:" },
    { "javaScriptEnabled", "setJavaScriptEnabled:" },
    { "minimumFontSize", "setMinimumFontSize:" },
    { "plugInsEnabled", "setPlugInsEnabled:" },
    { "shouldPrintBackgrounds", "setShouldPrintBackgrounds:" },
    { "tabFocusesLinks", "setTabFocusesLinks:" },
};

static const PropertySpec webpagePreferencesProperties[] = {
    { "_activeContentRuleListActionPatterns", "_setActiveContentRuleListActionPatterns:" },
    { "_allowPrivacyProxy", "_setAllowPrivacyProxy:" },
    { "_allowSiteSpecificQuirksToOverrideCompatibilityMode", "_setAllowSiteSpecificQuirksToOverrideCompatibilityMode:" },
    { "_allowedAutoplayQuirks", "_setAllowedAutoplayQuirks:" },
    { "_allowsJSHandleCreationInPageWorld", "_setAllowsJSHandleCreationInPageWorld:" },
    { "_alternateRequest", "setAlternateRequest:" },
    { "_applicationNameForUserAgentWithModernCompatibility", "_setApplicationNameForUserAgentWithModernCompatibility:" },
    { "_autoplayPolicy", "_setAutoplayPolicy:" },
    { "_captivePortalModeEnabled", "_setCaptivePortalModeEnabled:" },
    { "_colorSchemePreference", "_setColorSchemePreference:" },
    { "_contentBlockersEnabled", "_setContentBlockersEnabled:" },
    { "_customHeaderFields", "_setCustomHeaderFields:" },
    { "_customNavigatorPlatform", "_setCustomNavigatorPlatform:" },
    { "_customUserAgent", "_setCustomUserAgent:" },
    { "_customUserAgentAsSiteSpecificQuirks", "_setCustomUserAgentAsSiteSpecificQuirks:" },
    { "_deviceOrientationAndMotionAccessPolicy", "_setDeviceOrientationAndMotionAccessPolicy:" },
    { "_enhancedSecurityEnabled", "_setEnhancedSecurityEnabled:" },
    { "_forceDisableAXCustomColorMode", "_setForceDisableAXCustomColorMode:" },
    { "_modalContainerObservationPolicy", "_setModalContainerObservationPolicy:" },
    { "_mouseEventPolicy", "_setMouseEventPolicy:" },
    { "_networkConnectionIntegrityEnabled", "_setNetworkConnectionIntegrityEnabled:" },
    { "_networkConnectionIntegrityPolicy", "_setNetworkConnectionIntegrityPolicy:" },
    { "_overrideReferrerForAllRequests", "setOverrideReferrer:" },
    { "_popUpPolicy", "_setPopUpPolicy:" },
    { "_prefersIsolatedProcess", "_setPrefersIsolatedProcess:" },
    { "_pushAndNotificationAPIEnabled", "_setPushAndNotificationAPIEnabled:" },
    { "_userContentController", "_setUserContentController:" },
    { "_visibilityAdjustmentSelectors", "_setVisibilityAdjustmentSelectors:" },
    { "_visibilityAdjustmentSelectorsIncludingShadowHosts", "_setVisibilityAdjustmentSelectorsIncludingShadowHosts:" },
    { "_websiteDataStore", "_setWebsiteDataStore:" },
    { "allowsContentJavaScript", "setAllowsContentJavaScript:" },
    { "allowsJSHandleCreationInPageWorld", "setAllowsJSHandleCreationInPageWorld:" },
    { "alternateRequest", "setAlternateRequest:" },
    { "globalPrivacyControlEnabled", "setGlobalPrivacyControlEnabled:" },
    { "isLockdownModeEnabled", "setLockdownModeEnabled:" },
    { "overrideReferrer", "setOverrideReferrer:" },
    { "preferredContentMode", "setPreferredContentMode:" },
    { "preferredHTTPSNavigationPolicy", "setPreferredHTTPSNavigationPolicy:" },
    { "securityRestrictionMode", "setSecurityRestrictionMode:" },
};

static const PropertySpec navigationActionProperties[] = {
    { "_canHandleRequest", nullptr },
    { "_clickLocationInRootViewCoordinates", nullptr },
    { "_hasOpener", nullptr },
    { "_hitTestResult", nullptr },
    { "_isContentExtensionRedirect", nullptr },
    { "_isRedirect", nullptr },
    { "_isUserInitiated", nullptr },
    { "_mainFrameNavigation", nullptr },
    { "_originalURL", nullptr },
    { "_shouldOpenAppLinks", nullptr },
    { "_shouldOpenExternalSchemes", nullptr },
    { "_shouldOpenExternalURLs", nullptr },
    { "_shouldPerformDownload", nullptr },
    { "_syntheticClickType", nullptr },
    { "_targetFrameName", nullptr },
    { "_userInitiatedAction", nullptr },
    { "buttonNumber", nullptr },
    { "hitTestResult", nullptr },
    { "isContentRuleListRedirect", nullptr },
    { "mainFrameNavigation", nullptr },
    { "modifierFlags", nullptr },
    { "navigationType", nullptr },
    { "request", nullptr },
    { "shouldPerformDownload", nullptr },
    { "sourceFrame", nullptr },
    { "targetFrame", nullptr },
};

// Without the process pool getters: reading one creates a process pool, which the copy shape must not do.
static const PropertySpec configurationProperties[] = {
    { "_additionalSupportedImageTypes", "_setAdditionalSupportedImageTypes:" },
    { "_allowMediaContentTypesRequiringHardwareSupportAsFallback", "_setAllowMediaContentTypesRequiringHardwareSupportAsFallback:" },
    { "_allowPostingLegacySynchronousMessages", "_setAllowPostingLegacySynchronousMessages:" },
    { "_allowTestOnlyIPC", "_setAllowTestOnlyIPC:" },
    { "_allowTopNavigationToDataURLs", "_setAllowTopNavigationToDataURLs:" },
    { "_allowUniversalAccessFromFileURLs", "_setAllowUniversalAccessFromFileURLs:" },
    { "_allowedNetworkHosts", "_setAllowedNetworkHosts:" },
    { "_allowsInlineMediaPlaybackAfterFullscreen", "_setAllowsInlineMediaPlaybackAfterFullscreen:" },
    { "_allowsJavaScriptMarkup", "_setAllowsJavaScriptMarkup:" },
    { "_allowsMetaRefresh", "_setAllowsMetaRefresh:" },
    { "_alternateWebViewForNavigationGestures", "_setAlternateWebViewForNavigationGestures:" },
    { "_alwaysRunsAtForegroundPriority", "_setAlwaysRunsAtForegroundPriority:" },
    { "_appHighlightsEnabled", "_setAppHighlightsEnabled:" },
    { "_appInitiatedOverrideValueForTesting", "_setAppInitiatedOverrideValueForTesting:" },
    { "_applePayEnabled", "_setApplePayEnabled:" },
    { "_applicationManifest", "_setApplicationManifest:" },
    { "_attachmentElementEnabled", "_setAttachmentElementEnabled:" },
    { "_attachmentFileWrapperClass", "_setAttachmentFileWrapperClass:" },
    { "_attachmentWideLayoutEnabled", "_setAttachmentWideLayoutEnabled:" },
    { "_attributedBundleIdentifier", "_setAttributedBundleIdentifier:" },
    { "_backgroundTextExtractionEnabled", "_setBackgroundTextExtractionEnabled:" },
    { "_canShowWhileLocked", "_setCanShowWhileLocked:" },
    { "_clickInteractionDriverForTesting", "_setClickInteractionDriverForTesting:" },
    { "_clientNavigationsRunAtForegroundPriority", "_setClientNavigationsRunAtForegroundPriority:" },
    { "_colorFilterEnabled", "_setColorFilterEnabled:" },
    { "_contentSecurityPolicyModeForExtension", "_setContentSecurityPolicyModeForExtension:" },
    { "_contextMenuQRCodeDetectionEnabled", "_setContextMenuQRCodeDetectionEnabled:" },
    { "_convertsPositionStyleOnCopy", "_setConvertsPositionStyleOnCopy:" },
    { "_corsDisablingPatterns", "_setCORSDisablingPatterns:" },
    { "_cpuLimit", "_setCPULimit:" },
    { "_crossOriginAccessControlCheckEnabled", "_setCrossOriginAccessControlCheckEnabled:" },
    { "_cssTransformStyleSeparatedEnabled", "_setCSSTransformStyleSeparatedEnabled:" },
    { "_delaysWebProcessLaunchUntilFirstLoad", "_setDelaysWebProcessLaunchUntilFirstLoad:" },
    { "_dragLiftDelay", "_setDragLiftDelay:" },
    { "_drawsBackground", "_setDrawsBackground:" },
    { "_gamepadAccessRequiresExplicitConsent", "_setGamepadAccessRequiresExplicitConsent:" },
    { "_groupIdentifier", "_setGroupIdentifier:" },
    { "_ignoresAppBoundDomains", "_setIgnoresAppBoundDomains:" },
    { "_imageControlsEnabled", "_setImageControlsEnabled:" },
    { "_incompleteImageBorderEnabled", "_setIncompleteImageBorderEnabled:" },
    { "_incrementalRenderingSuppressionTimeout", "_setIncrementalRenderingSuppressionTimeout:" },
    { "_initialCapitalizationEnabled", "_setInitialCapitalizationEnabled:" },
    { "_inlineMediaPlaybackRequiresPlaysInlineAttribute", "_setInlineMediaPlaybackRequiresPlaysInlineAttribute:" },
    { "_invisibleAutoplayNotPermitted", "_setInvisibleAutoplayNotPermitted:" },
    { "_isControlledByAutomation", "_setControlledByAutomation:" },
    { "_legacyEncryptedMediaAPIEnabled", "_setLegacyEncryptedMediaAPIEnabled:" },
    { "_loadsFromNetwork", "_setLoadsFromNetwork:" },
    { "_loadsSubresources", "_setLoadsSubresources:" },
    { "_longPressActionsEnabled", "_setLongPressActionsEnabled:" },
    { "_mainContentUserGestureOverrideEnabled", "_setMainContentUserGestureOverrideEnabled:" },
    { "_markedTextInputEnabled", "_setMarkedTextInputEnabled:" },
    { "_maskedURLSchemes", "_setMaskedURLSchemes:" },
    { "_mediaCaptureEnabled", "_setMediaCaptureEnabled:" },
    { "_mediaContentTypesRequiringHardwareSupport", "_setMediaContentTypesRequiringHardwareSupport:" },
    { "_mediaDataLoadsAutomatically", "_setMediaDataLoadsAutomatically:" },
    { "_multiRepresentationHEICInsertionEnabled", "_setMultiRepresentationHEICInsertionEnabled:" },
    { "_needsStorageAccessFromFileURLsQuirk", "_setNeedsStorageAccessFromFileURLsQuirk:" },
    { "_overrideContentSecurityPolicy", "_setOverrideContentSecurityPolicy:" },
    { "_pageGroup", "_setPageGroup:" },
    { "_portsForUpgradingInsecureSchemeForTesting", "_setPortsForUpgradingInsecureSchemeForTesting:" },
    { "_printsBackgrounds", "_setPrintsBackgrounds:" },
    { "_processDisplayName", "_setProcessDisplayName:" },
    { "_relatedWebView", "_setRelatedWebView:" },
    { "_requiredWebExtensionBaseURL", "_setRequiredWebExtensionBaseURL:" },
    { "_requiresUserActionForAudioPlayback", "_setRequiresUserActionForAudioPlayback:" },
    { "_requiresUserActionForEditingControlsManager", "_setRequiresUserActionForEditingControlsManager:" },
    { "_requiresUserActionForVideoPlayback", "_setRequiresUserActionForVideoPlayback:" },
    { "_respectsImageOrientation", "_setRespectsImageOrientation:" },
    { "_sampledPageTopColorMaxDifference", "_setSampledPageTopColorMaxDifference:" },
    { "_sampledPageTopColorMinHeight", "_setSampledPageTopColorMinHeight:" },
    { "_scrollToTextFragmentIndicatorEnabled", "_setScrollToTextFragmentIndicatorEnabled:" },
    { "_scrollToTextFragmentMarkingEnabled", "_setScrollToTextFragmentMarkingEnabled:" },
    { "_serviceControlsEnabled", "_setServiceControlsEnabled:" },
    { "_shouldDecidePolicyBeforeLoadingQuickLookPreview", "_setShouldDecidePolicyBeforeLoadingQuickLookPreview:" },
    { "_shouldDeferAsynchronousScriptsUntilAfterDocumentLoad", "_setShouldDeferAsynchronousScriptsUntilAfterDocumentLoad:" },
    { "_shouldRelaxThirdPartyCookieBlocking", "_setShouldRelaxThirdPartyCookieBlocking:" },
    { "_shouldSendConsoleLogsToUIProcessForTesting", "_setShouldSendConsoleLogsToUIProcessForTesting:" },
    { "_showsSystemScreenTimeBlockingView", "_setShowsSystemScreenTimeBlockingView:" },
    { "_showsURLsInToolTips", "_setShowsURLsInToolTips:" },
    { "_strongWebExtensionController", nullptr },
    { "_systemPreviewEnabled", "_setSystemPreviewEnabled:" },
    { "_systemTextExtractionEnabled", "_setSystemTextExtractionEnabled:" },
    { "_textInteractionGesturesEnabled", "_setTextInteractionGesturesEnabled:" },
    { "_undoManagerAPIEnabled", "_setUndoManagerAPIEnabled:" },
    { "_visitedLinkStore", "_setVisitedLinkStore:" },
    { "_waitsForPaintAfterViewDidMoveToWindow", "_setWaitsForPaintAfterViewDidMoveToWindow:" },
    { "_weakWebExtensionController", "_setWeakWebExtensionController:" },
    { "_webExtensionController", "_setWebExtensionController:" },
    { "_webViewToCloneSessionStorageFrom", "_setWebViewToCloneSessionStorageFrom:" },
    { "_websiteDataStoreIfExists", nullptr },
    { "allowsAirPlayForMediaPlayback", "setAllowsAirPlayForMediaPlayback:" },
    { "allowsImmersiveEnvironments", "setAllowsImmersiveEnvironments:" },
    { "allowsInlineMediaPlayback", "setAllowsInlineMediaPlayback:" },
    { "allowsInlinePredictions", "setAllowsInlinePredictions:" },
    { "allowsPictureInPictureMediaPlayback", "setAllowsPictureInPictureMediaPlayback:" },
    { "applicationNameForUserAgent", "setApplicationNameForUserAgent:" },
    { "dataDetectorTypes", "setDataDetectorTypes:" },
    { "defaultWebpagePreferences", "setDefaultWebpagePreferences:" },
    { "ignoresViewportScaleLimits", "setIgnoresViewportScaleLimits:" },
    { "limitsNavigationsToAppBoundDomains", "setLimitsNavigationsToAppBoundDomains:" },
    { "mediaPlaybackAllowsAirPlay", "setMediaPlaybackAllowsAirPlay:" },
    { "mediaPlaybackRequiresUserAction", "setMediaPlaybackRequiresUserAction:" },
    { "mediaTypesRequiringUserActionForPlayback", "setMediaTypesRequiringUserActionForPlayback:" },
    { "preferences", "setPreferences:" },
    { "requiresUserActionForMediaPlayback", "setRequiresUserActionForMediaPlayback:" },
    { "selectionGranularity", "setSelectionGranularity:" },
    { "showsSystemScreenTimeBlockingView", "setShowsSystemScreenTimeBlockingView:" },
    { "supportsAdaptiveImageGlyph", "setSupportsAdaptiveImageGlyph:" },
    { "suppressesIncrementalRendering", "setSuppressesIncrementalRendering:" },
    { "upgradeKnownHostsToHTTPS", "setUpgradeKnownHostsToHTTPS:" },
    { "userContentController", "setUserContentController:" },
    { "userInterfaceDirectionPolicy", "setUserInterfaceDirectionPolicy:" },
    { "webExtensionController", "setWebExtensionController:" },
    { "websiteDataStore", "setWebsiteDataStore:" },
    { "writingToolsBehavior", "setWritingToolsBehavior:" },
};

enum class Kind : uint8_t { Bool, Int, UInt, Long, ULong, Float, Double, Object };

struct Accessor {
    SEL getter { nullptr };
    SEL setter { nullptr };
    Kind kind { Kind::Bool };
    uint64_t initialBits { 0 }; // The value read at setup, as bits, for a setter to write back.
    RetainPtr<NSString> initialString;
};

template<typename Result>
static Result sendGetter(id object, SEL selector)
{
    return reinterpret_cast<Result (*)(id, SEL)>(objc_msgSend)(object, selector);
}

template<typename Value>
static void sendSetter(id object, SEL selector, Value value)
{
    reinterpret_cast<void (*)(id, SEL, Value)>(objc_msgSend)(object, selector, value);
}

static std::optional<Kind> kindOfEncoding(const std::array<char, 16>& encoding)
{
    for (size_t i = 0; i < encoding.size(); ++i) {
        switch (encoding[i]) {
        case 'r': case 'n': case 'N': case 'o': case 'O': case 'R': case 'V':
            continue;
        case 'B': case 'c':
            return Kind::Bool;
        case 'i':
            return Kind::Int;
        case 'I':
            return Kind::UInt;
        case 'q': case 'l':
            return Kind::Long;
        case 'Q': case 'L':
            return Kind::ULong;
        case 'f':
            return Kind::Float;
        case 'd':
            return Kind::Double;
        case '@':
            // "@?" is a block.
            if (i + 1 < encoding.size() && encoding[i + 1] == '?')
                return std::nullopt;
            return Kind::Object;
        default:
            return std::nullopt;
        }
    }
    return std::nullopt;
}

// What an object value contributes: whether it is there, and its length or count where it has one.
static uint64_t summarize(id object)
{
    if (!object)
        return 0;
    if ([object isKindOfClass:NSString.class])
        return 1 + [(NSString *)object length];
    if ([object isKindOfClass:NSArray.class])
        return 1 + [(NSArray *)object count];
    if ([object isKindOfClass:NSDictionary.class])
        return 1 + [(NSDictionary *)object count];
    return 1;
}

static uint64_t readProperty(const Accessor& accessor, id object)
{
    switch (accessor.kind) {
    case Kind::Bool:
        return sendGetter<BOOL>(object, accessor.getter) ? 1 : 0;
    case Kind::Int:
        return static_cast<uint64_t>(sendGetter<int>(object, accessor.getter));
    case Kind::UInt:
        return sendGetter<unsigned>(object, accessor.getter);
    case Kind::Long:
        return static_cast<uint64_t>(sendGetter<long long>(object, accessor.getter));
    case Kind::ULong:
        return sendGetter<unsigned long long>(object, accessor.getter);
    case Kind::Float:
        return std::bit_cast<uint32_t>(sendGetter<float>(object, accessor.getter));
    case Kind::Double:
        return std::bit_cast<uint64_t>(sendGetter<double>(object, accessor.getter));
    case Kind::Object:
        return summarize(sendGetter<id>(object, accessor.getter));
    }
    return 0;
}

// Writes the value read at setup back, but a BOOL's opposite when toggled, so that two writes with and without it leave the
// object where it began.
static void writeProperty(const Accessor& accessor, id object, bool toggled)
{
    if (!accessor.setter)
        return;
    switch (accessor.kind) {
    case Kind::Bool:
        sendSetter<BOOL>(object, accessor.setter, static_cast<bool>(accessor.initialBits) != toggled);
        return;
    case Kind::Int:
        sendSetter<int>(object, accessor.setter, static_cast<int>(accessor.initialBits));
        return;
    case Kind::UInt:
        sendSetter<unsigned>(object, accessor.setter, static_cast<unsigned>(accessor.initialBits));
        return;
    case Kind::Long:
        sendSetter<long long>(object, accessor.setter, static_cast<long long>(accessor.initialBits));
        return;
    case Kind::ULong:
        sendSetter<unsigned long long>(object, accessor.setter, accessor.initialBits);
        return;
    case Kind::Float:
        sendSetter<float>(object, accessor.setter, std::bit_cast<float>(static_cast<uint32_t>(accessor.initialBits)));
        return;
    case Kind::Double:
        sendSetter<double>(object, accessor.setter, std::bit_cast<double>(accessor.initialBits));
        return;
    case Kind::Object:
        sendSetter<id>(object, accessor.setter, accessor.initialString.get());
        return;
    }
}

// The accessors of the table's properties that the object's class has, with the values they read now.
static Vector<Accessor> makeAccessors(id object, std::span<const PropertySpec> specs)
{
    Vector<Accessor> accessors;
    Class objectClass = object_getClass(object);
    for (auto& spec : specs) {
        SEL getter = sel_registerName(spec.getter);
        Method getterMethod = class_getInstanceMethod(objectClass, getter);
        if (!getterMethod)
            continue;
        std::array<char, 16> encoding { };
        method_getReturnType(getterMethod, encoding.data(), encoding.size());
        auto kind = kindOfEncoding(encoding);
        if (!kind)
            continue;

        Accessor accessor;
        accessor.getter = getter;
        accessor.kind = *kind;
        if (*kind == Kind::Object) {
            id value = sendGetter<id>(object, getter);
            if ([value isKindOfClass:NSString.class])
                accessor.initialString = (NSString *)value;
        } else
            accessor.initialBits = readProperty(accessor, object);

        if (spec.setter) {
            SEL setter = sel_registerName(spec.setter);
            Method setterMethod = class_getInstanceMethod(objectClass, setter);
            std::array<char, 16> argumentEncoding { };
            if (setterMethod && method_getNumberOfArguments(setterMethod) == 3) {
                method_getArgumentType(setterMethod, 2, argumentEncoding.data(), argumentEncoding.size());
                bool writable = kindOfEncoding(argumentEncoding) == kind;
                if (*kind == Kind::Object)
                    writable = writable && accessor.initialString;
                if (writable)
                    accessor.setter = setter;
            }
        }
        accessors.append(WTF::move(accessor));
    }
    return accessors;
}

static uint64_t readAll(const Vector<Accessor>& accessors, id object, uint64_t accumulator)
{
    for (auto& accessor : accessors)
        accumulator = mix(accumulator, readProperty(accessor, object));
    return accumulator;
}

// Strings no table writes back (the objects start with none), set by their private setters where the class has them.
static void setExplicitStrings(id object, std::initializer_list<std::pair<const char*, NSString *>> strings)
{
    for (auto& [setterName, value] : strings) {
        SEL setter = sel_registerName(setterName);
        if ([object respondsToSelector:setter])
            sendSetter<id>(object, setter, value);
    }
}

static NSString *makeSource(unsigned size, unsigned seed)
{
    NSMutableString *source = [NSMutableString stringWithCapacity:size + 40];
    unsigned i = seed;
    while (source.length < size) {
        [source appendFormat:@"var value%u = (%u * 31 + 7) %% 1000; // bench\n", i, i];
        i += 17;
    }
    return source;
}

// A document of the kinds of content the text extraction and the attributed string conversion both walk: headings,
// paragraphs with links and emphasis, lists, a table and a form.
static NSString *makeDocument()
{
    NSMutableString *document = [NSMutableString stringWithString:@"<!DOCTYPE html><html><head><title>CocoaAPIBench</title></head><body>"];
    for (unsigned section = 0; section < 6; ++section) {
        [document appendFormat:@"<h2>Section %u</h2>", section];
        [document appendFormat:@"<p>Paragraph %u has <b>bold</b>, <i>italic</i> and a <a href=\"https://example.com/page/%u?ref=bench\">link %u</a>. The quick brown fox jumps over the lazy dog.</p>", section, section, section];
        [document appendString:@"<ul>"];
        for (unsigned item = 0; item < 3; ++item)
            [document appendFormat:@"<li>Item %u.%u</li>", section, item];
        [document appendString:@"</ul>"];
    }
    [document appendString:@"<table><tr><th>Name</th><th>Value</th></tr><tr><td>one</td><td>1</td></tr><tr><td>two</td><td>2</td></tr></table>"];
    [document appendString:@"<form><label>Name <input type=\"text\" value=\"bench\"></label><button>Send</button></form>"];
    [document appendString:@"</body></html>"];
    return document;
}

static RetainPtr<WKWebViewConfiguration> makeConfiguration()
{
    RetainPtr<WKWebViewConfiguration> configuration = adoptNS([[WKWebViewConfiguration alloc] init]);
    [configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
    [configuration setApplicationNameForUserAgent:@"CocoaAPIBench"];
    [configuration setSuppressesIncrementalRendering:YES];
    [configuration setAllowsAirPlayForMediaPlayback:NO];
    [configuration preferences].minimumFontSize = 9;
    [configuration preferences].tabFocusesLinks = YES;
    RetainPtr<WKUserScript> script = adoptNS([[WKUserScript alloc] initWithSource:makeSource(256, 1) injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]);
    [[configuration userContentController] addUserScript:script.get()];
    return configuration;
}

// ---- PreferencesReads and PreferencesWrites. ----

struct PropertyState {
    RetainPtr<id> object;
    Vector<Accessor> accessors;
    uint64_t accumulator { 0 };
};

static PropertyState makePreferencesState()
{
    PropertyState state;
    state.object = adoptNS([[WKPreferences alloc] init]);
    state.accessors = makeAccessors(state.object.get(), preferencesProperties);
    return state;
}

static void readPreferences(PropertyState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.object.get();
    for (unsigned round = 0; round < preferencesRounds; ++round) {
        @autoreleasepool {
            accumulator = readAll(state.accessors, object, accumulator);
        }
    }
    state.accumulator = accumulator;
}

// Every settable property is written in every round, the BOOLs alternating; the values are read after the first round and
// after the last.
static void writePreferences(PropertyState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.object.get();
    for (unsigned round = 0; round < preferencesRounds; ++round) {
        @autoreleasepool {
            bool toggled = !(round % 2);
            for (auto& accessor : state.accessors)
                writeProperty(accessor, object, toggled);
            if (!round) {
                setExplicitStrings(object, { { "_setFixedPitchFontFamily:", @"Menlo" }, { "_setStandardFontFamily:", @"Helvetica" }, { "_setDefaultTextEncodingName:", @"utf-8" } });
                accumulator = readAll(state.accessors, object, accumulator);
            }
        }
    }
    @autoreleasepool {
        accumulator = readAll(state.accessors, object, accumulator);
    }
    state.accumulator = accumulator;
}

// ---- PreferencesJavaScriptEnabledRead. ----

static const PropertySpec javaScriptEnabledProperties[] = {
    { "javaScriptEnabled", "setJavaScriptEnabled:" },
};

static PropertyState makeJavaScriptEnabledState()
{
    PropertyState state;
    state.object = adoptNS([[WKPreferences alloc] init]);
    state.accessors = makeAccessors(state.object.get(), javaScriptEnabledProperties);
    return state;
}

static void readJavaScriptEnabled(PropertyState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.object.get();
    for (unsigned round = 0; round < javaScriptEnabledRounds; ++round)
        accumulator = readAll(state.accessors, object, accumulator);
    state.accumulator = accumulator;
}

// ---- ConfigurationCopy. ----

struct ConfigurationState {
    RetainPtr<WKWebViewConfiguration> configuration;
    Vector<Accessor> accessors;
    uint64_t accumulator { 0 };
};

static ConfigurationState makeConfigurationState()
{
    ConfigurationState state;
    state.configuration = makeConfiguration();
    state.accessors = makeAccessors(state.configuration.get(), configurationProperties);
    return state;
}

static void copyConfiguration(ConfigurationState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    for (unsigned round = 0; round < configurationCopyRounds; ++round) {
        @autoreleasepool {
            RetainPtr<WKWebViewConfiguration> copy = adoptNS([state.configuration.get() copy]);
            accumulator = readAll(state.accessors, copy.get(), accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- WebpagePreferencesRoundTrip. ----

static PropertyState makeWebpagePreferencesState()
{
    PropertyState state;
    RetainPtr<WKWebpagePreferences> exemplar = adoptNS([[WKWebpagePreferences alloc] init]);
    state.accessors = makeAccessors(exemplar.get(), webpagePreferencesProperties);
    return state;
}

static void roundTripWebpagePreferences(PropertyState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    for (unsigned round = 0; round < webpagePreferencesRounds; ++round) {
        @autoreleasepool {
            RetainPtr<WKWebpagePreferences> preferences = adoptNS([[WKWebpagePreferences alloc] init]);
            for (auto& accessor : state.accessors)
                writeProperty(accessor, preferences.get(), true);
            setExplicitStrings(preferences.get(), { { "_setCustomUserAgent:", @"CocoaAPIBench/1.0" }, { "_setCustomNavigatorPlatform:", @"CocoaAPIBench" } });
            accumulator = readAll(state.accessors, preferences.get(), accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- NavigationActionProperties. ----

struct NavigationActionState {
    RetainPtr<TestWKWebView> webView;
    RetainPtr<TestNavigationDelegate> delegate;
    RetainPtr<WKNavigationAction> action;
    Vector<Accessor> accessors;
    uint64_t accumulator { 0 };
};

static NavigationActionState makeNavigationActionState()
{
    NavigationActionState state;
    state.webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]);
    state.delegate = adoptNS([[TestNavigationDelegate alloc] init]);
    __block RetainPtr<WKNavigationAction> captured;
    state.delegate.get().decidePolicyForNavigationAction = ^(WKNavigationAction *action, void (^decisionHandler)(WKNavigationActionPolicy)) {
        if (!captured)
            captured = action;
        decisionHandler(WKNavigationActionPolicyAllow);
    };
    [state.webView setNavigationDelegate:state.delegate.get()];
    [state.webView loadHTMLString:@"<p>CocoaAPIBench</p>" baseURL:[NSURL URLWithString:@"https://example.com/bench"]];
    [state.delegate waitForDidFinishNavigation];
    state.action = captured;
    EXPECT_TRUE(!!state.action);
    if (state.action)
        state.accessors = makeAccessors(state.action.get(), navigationActionProperties);
    return state;
}

static void readNavigationAction(NavigationActionState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.action.get();
    for (unsigned round = 0; round < navigationActionRounds; ++round) {
        @autoreleasepool {
            accumulator = readAll(state.accessors, object, accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- UserScriptCreate. ----

struct UserScriptState {
    RetainPtr<WKUserContentController> controller;
    RetainPtr<WKContentWorld> world;
    std::array<RetainPtr<NSString>, 3> sources;
    uint64_t accumulator { 0 };
};

static UserScriptState makeUserScriptState()
{
    UserScriptState state;
    state.controller = adoptNS([[WKUserContentController alloc] init]);
    state.world = [WKContentWorld worldWithName:@"CocoaAPIBench"];
    state.sources = { makeSource(64, 3), makeSource(1024, 5), makeSource(65536, 7) };
    return state;
}

// Four scripts a round: short, main frame only; 1 KiB, all frames, at document end; 64 KiB; short, in a named world. Each is
// read back, copied and added to a controller, which is emptied at the end of the round.
static void createUserScripts(UserScriptState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < userScriptRounds; ++round) {
        @autoreleasepool {
            for (unsigned variant = 0; variant < 4; ++variant) {
                NSString *source = state.sources[variant == 3 ? 0 : variant == 2 ? 2 : variant].get();
                auto injectionTime = (variant & 1) ? WKUserScriptInjectionTimeAtDocumentEnd : WKUserScriptInjectionTimeAtDocumentStart;
                BOOL forMainFrameOnly = variant != 1;
                RetainPtr<WKUserScript> script;
                if (variant == 3)
                    script = adoptNS([[WKUserScript alloc] initWithSource:source injectionTime:injectionTime forMainFrameOnly:forMainFrameOnly inContentWorld:state.world.get()]);
                else
                    script = adoptNS([[WKUserScript alloc] initWithSource:source injectionTime:injectionTime forMainFrameOnly:forMainFrameOnly]);
                RetainPtr<WKUserScript> copy = adoptNS([script copy]);
                accumulator = mix(accumulator, [script source].length);
                accumulator = mix(accumulator, [script injectionTime]);
                accumulator = mix(accumulator, [script isForMainFrameOnly]);
                accumulator = mix(accumulator, [copy source].length);
                [state.controller addUserScript:script.get()];
            }
            accumulator = mix(accumulator, [state.controller userScripts].count);
            [state.controller removeAllUserScripts];
        }
    }
    state.accumulator = accumulator;
}

// ---- ArchiveRoundTrip. ----

struct ArchiveState {
    RetainPtr<WKPreferences> preferences;
    RetainPtr<WKWebViewConfiguration> configuration;
    RetainPtr<WKUserContentController> controller;
    RetainPtr<_WKApplicationManifest> manifest;
    Vector<Accessor> preferencesAccessors;
    Vector<Accessor> configurationAccessors;
    uint64_t accumulator { 0 };
};

static ArchiveState makeArchiveState()
{
    ArchiveState state;
    state.preferences = adoptNS([[WKPreferences alloc] init]);
    state.preferences.get().minimumFontSize = 10;
    state.preferences.get().tabFocusesLinks = YES;
    state.preferences.get().shouldPrintBackgrounds = YES;
    state.preferencesAccessors = makeAccessors(state.preferences.get(), preferencesProperties);
    state.configuration = makeConfiguration();
    state.configurationAccessors = makeAccessors(state.configuration.get(), configurationProperties);
    state.controller = adoptNS([[WKUserContentController alloc] init]);
    state.manifest = [_WKApplicationManifest applicationManifestFromJSON:@"{\"name\":\"CocoaAPIBench\",\"short_name\":\"Bench\",\"start_url\":\"/start\",\"scope\":\"/\",\"display\":\"standalone\",\"lang\":\"en\",\"description\":\"A manifest\",\"icons\":[{\"src\":\"/icon.png\",\"sizes\":\"48x48 96x96\",\"type\":\"image/png\"}]}" manifestURL:[NSURL URLWithString:@"https://example.com/manifest.json"] documentURL:[NSURL URLWithString:@"https://example.com/"]];
    return state;
}

// The archive and its decoding, or the error either reported, goes into the hash with what the decoded object reads.
template<typename Class>
static RetainPtr<Class> archiveAndDecode(Class *object, uint64_t& accumulator)
{
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
    accumulator = mix(accumulator, error ? 1 : 0);
    accumulator = mix(accumulator, data.length);
    if (!data)
        return nil;
    error = nil;
    id decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:[Class class] fromData:data error:&error];
    accumulator = mix(accumulator, error ? 1 : 0);
    return decoded;
}

static void archiveObjects(ArchiveState& state)
{
    uint64_t accumulator = mix(mix(hashBasis, state.preferencesAccessors.size()), state.configurationAccessors.size());
    for (unsigned round = 0; round < archiveRounds; ++round) {
        @autoreleasepool {
            if (auto preferences = archiveAndDecode(state.preferences.get(), accumulator))
                accumulator = readAll(state.preferencesAccessors, preferences.get(), accumulator);
            if (auto configuration = archiveAndDecode(state.configuration.get(), accumulator))
                accumulator = readAll(state.configurationAccessors, configuration.get(), accumulator);
            if (auto controller = archiveAndDecode(state.controller.get(), accumulator))
                accumulator = mix(accumulator, [controller userScripts].count);
            if (auto manifest = archiveAndDecode(state.manifest.get(), accumulator)) {
                accumulator = mix(accumulator, summarize([manifest name]));
                accumulator = mix(accumulator, summarize([manifest shortName]));
                accumulator = mix(accumulator, summarize([manifest startURL].absoluteString));
                accumulator = mix(accumulator, [manifest displayMode]);
                accumulator = mix(accumulator, [manifest icons].count);
            }
        }
    }
    state.accumulator = accumulator;
}

// ---- TextExtractionResult. ----

struct TextExtractionState {
    RetainPtr<TestWKWebView> webView;
    Vector<RetainPtr<_WKTextExtractionResult>> results;
};

static TextExtractionState makeTextExtractionState()
{
    TextExtractionState state;
    state.webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)]);
    [state.webView synchronouslyLoadHTMLString:makeDocument()];
    return state;
}

// Each output format, plain and with URLs shortened, extracted from the loaded page; the results are read afterwards.
static void extractText(TextExtractionState& state)
{
    state.results.clear();
    for (unsigned repetition = 0; repetition < textExtractionRepetitions; ++repetition) {
        for (auto format : { _WKTextExtractionOutputFormatTextTree, _WKTextExtractionOutputFormatHTML, _WKTextExtractionOutputFormatMarkdown, _WKTextExtractionOutputFormatJSON }) {
            RetainPtr<_WKTextExtractionConfiguration> configuration = adoptNS([[_WKTextExtractionConfiguration alloc] init]);
            [configuration configureForMinimalOutput];
            [configuration setOutputFormat:format];
            if (repetition) {
                [configuration setIncludeURLs:YES];
                [configuration setShortenURLs:YES];
            }
            __block RetainPtr<_WKTextExtractionResult> result;
            __block bool done = false;
            [state.webView _extractDebugTextWithConfiguration:configuration.get() completionHandler:^(_WKTextExtractionResult *extracted) {
                result = extracted;
                done = true;
            }];
            Util::run(&done);
            state.results.append(WTF::move(result));
        }
    }
}

static uint64_t observeTextExtraction(const TextExtractionState& state)
{
    uint64_t accumulator = mix(hashBasis, state.results.size());
    for (auto& result : state.results) {
        accumulator = mix(accumulator, result ? 1 : 0);
        if (!result)
            continue;
        NSString *text = [result textContent];
        accumulator = mix(accumulator, text.length);
        for (NSUInteger i = 0; i < text.length; ++i)
            accumulator = mix(accumulator, [text characterAtIndex:i]);
        accumulator = mix(accumulator, [result filteredOutAnyText]);
        accumulator = mix(accumulator, [result shortenedURLs].count);
        accumulator = mix(accumulator, [result origin] ? 1 : 0);
    }
    return accumulator;
}

// ---- AttributedStringFromHTML. ----

struct AttributedStringState {
    RetainPtr<NSString> html;
    Vector<RetainPtr<NSAttributedString>> results;
    Vector<bool> failures;
};

static void loadAttributedStrings(AttributedStringState& state)
{
    state.results.clear();
    state.failures.clear();
    for (unsigned load = 0; load < attributedStringLoads; ++load) {
        __block RetainPtr<NSAttributedString> result;
        __block bool failed = false;
        __block bool done = false;
        [NSAttributedString loadFromHTMLWithString:state.html.get() options:@{ } completionHandler:^(NSAttributedString *string, NSDictionary<NSAttributedStringDocumentAttributeKey, id> *, NSError *error) {
            result = string;
            failed = !!error;
            done = true;
        }];
        Util::run(&done);
        state.results.append(WTF::move(result));
        state.failures.append(failed);
    }
}

static uint64_t observeAttributedStrings(const AttributedStringState& state)
{
    uint64_t accumulator = mix(hashBasis, state.results.size());
    for (size_t i = 0; i < state.results.size(); ++i) {
        accumulator = mix(accumulator, state.failures[i]);
        NSAttributedString *string = state.results[i].get();
        if (!string)
            continue;
        accumulator = mix(accumulator, string.length);
        __block uint64_t runs = 0;
        [string enumerateAttributesInRange:NSMakeRange(0, string.length) options:0 usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attributes, NSRange, BOOL *) {
            runs = mix(runs, attributes.count);
        }];
        accumulator = mix(accumulator, runs);
        NSString *text = string.string;
        for (NSUInteger j = 0; j < text.length; ++j)
            accumulator = mix(accumulator, [text characterAtIndex:j]);
    }
    return accumulator;
}

// ---- BackForwardListItemProperties and BackForwardListProperties. ----

static const PropertySpec backForwardListItemProperties[] = {
    { "_wasCreatedByJSWithoutUserInteraction", nullptr },
    { "URL", nullptr },
    { "initialURL", nullptr },
    { "title", nullptr },
};

static const PropertySpec backForwardListProperties[] = {
    { "backItem", nullptr },
    { "backList", nullptr },
    { "currentItem", nullptr },
    { "forwardItem", nullptr },
    { "forwardList", nullptr },
};

struct BackForwardListState {
    RetainPtr<TestWKWebView> webView;
    RetainPtr<WKBackForwardList> list;
    RetainPtr<WKBackForwardListItem> item;
    Vector<Accessor> listAccessors;
    Vector<Accessor> itemAccessors;
    uint64_t accumulator { 0 };
};

// Three pages loaded and one back, so the list has a back item, a current item and a forward item.
static BackForwardListState makeBackForwardListState(bool readsList, bool readsItem)
{
    BackForwardListState state;
    state.webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]);
    [state.webView synchronouslyLoadTestPageNamed:@"simple"];
    [state.webView synchronouslyLoadTestPageNamed:@"simple2"];
    [state.webView synchronouslyLoadTestPageNamed:@"simple3"];
    [state.webView synchronouslyGoBack];
    state.list = [state.webView backForwardList];
    state.item = [state.list currentItem];
    EXPECT_TRUE(!!state.item);
    if (state.item && readsItem)
        state.itemAccessors = makeAccessors(state.item.get(), backForwardListItemProperties);
    if (readsList)
        state.listAccessors = makeAccessors(state.list.get(), backForwardListProperties);
    return state;
}

static void readBackForwardList(BackForwardListState& state)
{
    uint64_t accumulator = mix(mix(hashBasis, state.listAccessors.size()), state.itemAccessors.size());
    id list = state.list.get();
    id item = state.item.get();
    for (unsigned round = 0; round < backForwardListRounds; ++round) {
        @autoreleasepool {
            accumulator = readAll(state.listAccessors, list, accumulator);
            accumulator = readAll(state.itemAccessors, item, accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- UserInitiatedActionLifecycle. ----

struct UserInitiatedActionState {
    uint64_t accumulator { 0 };
};

static void exerciseUserInitiatedActions(UserInitiatedActionState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < userInitiatedActionRounds; ++round) {
        @autoreleasepool {
            RetainPtr action = adoptNS([[_WKUserInitiatedAction alloc] init]);
            accumulator = mix(accumulator, [action isConsumed]);
            [action consume];
            accumulator = mix(accumulator, [action isConsumed]);
        }
    }
    state.accumulator = accumulator;
}

// ---- ScrollGeometryProperties and ScrollGeometryCreate. ----

struct ScrollGeometryState {
    RetainPtr<id<CocoaAPIBenchScrollGeometry>> geometry;
    uint64_t accumulator { 0 };
};

static ScrollGeometryState makeScrollGeometryState()
{
    ScrollGeometryState state;
    NSEdgeInsets insets = { 1, 2, 3, 4 };
    Class geometryClass = NSClassFromString(@"WKScrollGeometry");
    auto initialize = reinterpret_cast<id (*)(id, SEL, CGSize, NSEdgeInsets, CGPoint, CGSize)>(objc_msgSend);
    id geometry = initialize([geometryClass alloc], sel_registerName("initWithContainerSize:contentInsets:contentOffset:contentSize:"), CGSizeMake(800, 600), insets, CGPointMake(10, 20), CGSizeMake(1600, 4800));
    state.geometry = adoptNS(static_cast<id<CocoaAPIBenchScrollGeometry>>(geometry));
    return state;
}

static void readScrollGeometry(ScrollGeometryState& state)
{
    uint64_t accumulator = hashBasis;
    id<CocoaAPIBenchScrollGeometry> geometry = state.geometry.get();
    for (unsigned round = 0; round < scrollGeometryRounds; ++round) {
        auto containerSize = [geometry containerSize];
        auto insets = [geometry contentInsets];
        auto offset = [geometry contentOffset];
        auto contentSize = [geometry contentSize];
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(containerSize.width)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(containerSize.height)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(insets.top)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(insets.left)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(insets.bottom)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(insets.right)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(offset.x)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(offset.y)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(contentSize.width)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(contentSize.height)));
    }
    state.accumulator = accumulator;
}

// The way the scroll view adapter meets a geometry: made from four values at each scroll and read back.
static void createScrollGeometries(ScrollGeometryState& state)
{
    uint64_t accumulator = hashBasis;
    Class geometryClass = NSClassFromString(@"WKScrollGeometry");
    auto initialize = reinterpret_cast<id (*)(id, SEL, CGSize, NSEdgeInsets, CGPoint, CGSize)>(objc_msgSend);
    SEL initializer = sel_registerName("initWithContainerSize:contentInsets:contentOffset:contentSize:");
    for (unsigned round = 0; round < scrollGeometryCreateRounds; ++round) {
        NSEdgeInsets insets = { 1, 2, 3, static_cast<CGFloat>(round % 8) };
        RetainPtr<id<CocoaAPIBenchScrollGeometry>> geometry = adoptNS(static_cast<id<CocoaAPIBenchScrollGeometry>>(initialize([geometryClass alloc], initializer, CGSizeMake(800, 600), insets, CGPointMake(round % 100, 20), CGSizeMake(1600, 4800 + round % 16))));
        auto containerSize = [geometry containerSize];
        auto contentOffset = [geometry contentOffset];
        auto contentSize = [geometry contentSize];
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(containerSize.width)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>([geometry contentInsets].right)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(contentOffset.x)));
        accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(contentSize.height)));
    }
    state.accumulator = accumulator;
}

// ---- ArchiveConfigurationProperties and ArchiveConfigurationExclusionRules. ----

struct ArchiveConfigurationState {
    RetainPtr<_WKArchiveConfiguration> configuration;
    uint64_t accumulator { 0 };
};

static ArchiveConfigurationState makeArchiveConfigurationState()
{
    ArchiveConfigurationState state;
    state.configuration = adoptNS([[_WKArchiveConfiguration alloc] init]);
    [state.configuration setDirectory:[NSURL fileURLWithPath:@"/tmp/CocoaAPIBench" isDirectory:YES]];
    [state.configuration setSuggestedFileName:@"CocoaAPIBench.webarchive"];
    [state.configuration setOriginalURLsFileName:@"original-urls.txt"];
    RetainPtr<_WKArchiveExclusionRule> first = adoptNS([[_WKArchiveExclusionRule alloc] initWithElementLocalName:@"script" attributeLocalNames:@[ ] attributeValues:@[ ]]);
    RetainPtr<_WKArchiveExclusionRule> second = adoptNS([[_WKArchiveExclusionRule alloc] initWithElementLocalName:@"link" attributeLocalNames:@[ @"rel" ] attributeValues:@[ @"stylesheet" ]]);
    RetainPtr<_WKArchiveExclusionRule> third = adoptNS([[_WKArchiveExclusionRule alloc] initWithElementLocalName:@"img" attributeLocalNames:@[ @"class", @"alt" ] attributeValues:@[ @"ad", @"banner" ]]);
    [state.configuration setExclusionRules:@[ first.get(), second.get(), third.get() ]];
    return state;
}

static void readArchiveConfiguration(ArchiveConfigurationState& state)
{
    uint64_t accumulator = hashBasis;
    _WKArchiveConfiguration *configuration = state.configuration.get();
    for (unsigned round = 0; round < archiveConfigurationRounds; ++round) {
        @autoreleasepool {
            accumulator = mix(accumulator, summarize([configuration directory]));
            accumulator = mix(accumulator, summarize([configuration suggestedFileName]));
        }
    }
    state.accumulator = accumulator;
}

static void readArchiveConfigurationExclusionRules(ArchiveConfigurationState& state)
{
    uint64_t accumulator = hashBasis;
    _WKArchiveConfiguration *configuration = state.configuration.get();
    for (unsigned round = 0; round < archiveConfigurationRounds; ++round) {
        @autoreleasepool {
            accumulator = mix(accumulator, summarize([configuration exclusionRules]));
        }
    }
    state.accumulator = accumulator;
}

// ---- LinkIconParametersProperties. ----

struct LinkIconParametersState {
    RetainPtr<_WKLinkIconParameters> parameters;
    uint64_t accumulator { 0 };
};

static LinkIconParametersState makeLinkIconParametersState()
{
    LinkIconParametersState state;
    // A client is handed its _WKLinkIconParameters by the icon loading delegate, so the shape loads a page that links a
    // touch icon and keeps the parameters the delegate receives.
    RetainPtr<CocoaAPIBenchIconDelegate> delegate = adoptNS([[CocoaAPIBenchIconDelegate alloc] init]);
    RetainPtr<TestWKWebView> webView = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]);
    [webView _setIconLoadingDelegate:delegate.get()];
    [webView loadHTMLString:@"<head><link rel=\"apple-touch-icon\" sizes=\"57x57\" non-standard-attribute href=\"http://example.com/my-apple-touch-icon.png\"></head>" baseURL:[NSURL URLWithString:@"http://example.com/"]];
    Util::run(&benchIconParametersReceived);
    state.parameters = [delegate touchIcon];
    EXPECT_TRUE(!!state.parameters);
    return state;
}

static void readLinkIconParameters(LinkIconParametersState& state)
{
    uint64_t accumulator = hashBasis;
    _WKLinkIconParameters *parameters = state.parameters.get();
    for (unsigned round = 0; round < linkIconParametersRounds; ++round) {
        @autoreleasepool {
            accumulator = mix(accumulator, summarize([parameters url]));
            accumulator = mix(accumulator, [parameters iconType]);
            accumulator = mix(accumulator, summarize([parameters mimeType]));
            accumulator = mix(accumulator, summarize([parameters size]));
            accumulator = mix(accumulator, summarize([parameters attributes]));
        }
    }
    state.accumulator = accumulator;
}

// ---- TextManipulationTokenProperties and TextManipulationTokenCreate. ----

struct TextManipulationTokenState {
    RetainPtr<_WKTextManipulationToken> token;
    RetainPtr<NSDictionary> userInfo;
    uint64_t accumulator { 0 };
};

static TextManipulationTokenState makeTextManipulationTokenState()
{
    TextManipulationTokenState state;
    state.userInfo = @{
        _WKTextManipulationTokenUserInfoDocumentURLKey: [NSURL URLWithString:@"https://example.com/page"],
        _WKTextManipulationTokenUserInfoTagNameKey: @"P",
        _WKTextManipulationTokenUserInfoRoleAttributeKey: @"paragraph",
        _WKTextManipulationTokenUserInfoVisibilityKey: @YES
    };
    state.token = adoptNS([[_WKTextManipulationToken alloc] init]);
    [state.token setIdentifier:@"token-42"];
    [state.token setContent:@"The quick brown fox jumps over the lazy dog."];
    [state.token setExcluded:YES];
    [state.token setUserInfo:state.userInfo.get()];
    return state;
}

static uint64_t readTextManipulationToken(_WKTextManipulationToken *token, uint64_t accumulator)
{
    accumulator = mix(accumulator, summarize([token identifier]));
    accumulator = mix(accumulator, summarize([token content]));
    accumulator = mix(accumulator, [token isExcluded]);
    return mix(accumulator, summarize([token userInfo]));
}

static void readTextManipulationTokens(TextManipulationTokenState& state)
{
    uint64_t accumulator = hashBasis;
    _WKTextManipulationToken *token = state.token.get();
    for (unsigned round = 0; round < textManipulationTokenRounds; ++round) {
        @autoreleasepool {
            accumulator = readTextManipulationToken(token, accumulator);
        }
    }
    state.accumulator = accumulator;
}

// The way a client of the text manipulation interface meets a token: made, filled in and read back.
static void createTextManipulationTokens(TextManipulationTokenState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < textManipulationTokenCreateRounds; ++round) {
        @autoreleasepool {
            RetainPtr<_WKTextManipulationToken> token = adoptNS([[_WKTextManipulationToken alloc] init]);
            [token setIdentifier:@"token-42"];
            [token setContent:@"The quick brown fox jumps over the lazy dog."];
            [token setExcluded:!!(round & 1)];
            [token setUserInfo:state.userInfo.get()];
            accumulator = readTextManipulationToken(token.get(), accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- AutomationSessionConfigurationProperties, AutomationSessionConfigurationCopy and AutomationSessionConfigurationCreate. ----

static const PropertySpec automationSessionConfigurationProperties[] = {
    { "acceptInsecureCertificates", "setAcceptInsecureCertificates:" },
    { "allowsInsecureMediaCapture", "setAllowsInsecureMediaCapture:" },
    { "suppressesICECandidateFiltering", "setSuppressesICECandidateFiltering:" },
    { "alwaysAllowAutoplay", "setAlwaysAllowAutoplay:" },
    { "siteIsolationEnabled", "setSiteIsolationEnabled:" },
    { "controlledByExternalAgent", "setControlledByExternalAgent:" },
    { "navigatorWebDriverEnabled", "setNavigatorWebDriverEnabled:" },
};

static PropertyState makeAutomationSessionConfigurationState()
{
    PropertyState state;
    state.object = adoptNS([[_WKAutomationSessionConfiguration alloc] init]);
    state.accessors = makeAccessors(state.object.get(), automationSessionConfigurationProperties);
    return state;
}

// Every property is written and read in every round, the BOOLs alternating.
static void exerciseProperties(PropertyState& state, unsigned rounds)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.object.get();
    for (unsigned round = 0; round < rounds; ++round) {
        bool toggled = !(round % 2);
        for (auto& accessor : state.accessors)
            writeProperty(accessor, object, toggled);
        accumulator = readAll(state.accessors, object, accumulator);
    }
    state.accumulator = accumulator;
}

// The way a client meets a configuration: copied, and the copy read.
static void copyProperties(PropertyState& state, unsigned rounds)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id object = state.object.get();
    for (unsigned round = 0; round < rounds; ++round) {
        @autoreleasepool {
            writeProperty(state.accessors[round % state.accessors.size()], object, !!(round & 1));
            RetainPtr<id> copy = adoptNS([object copy]);
            accumulator = mix(accumulator, [copy class] == [object class]);
            accumulator = readAll(state.accessors, copy.get(), accumulator);
        }
    }
    for (auto& accessor : state.accessors)
        writeProperty(accessor, object, false);
    state.accumulator = accumulator;
}

// The way a client makes one: created, one property set, and all read.
static void createAutomationSessionConfigurations(PropertyState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    for (unsigned round = 0; round < automationSessionConfigurationCreateRounds; ++round) {
        RetainPtr<_WKAutomationSessionConfiguration> configuration = adoptNS([[_WKAutomationSessionConfiguration alloc] init]);
        writeProperty(state.accessors[round % state.accessors.size()], configuration.get(), !!(round & 1));
        accumulator = readAll(state.accessors, configuration.get(), accumulator);
    }
    state.accumulator = accumulator;
}

static void exerciseAutomationSessionConfiguration(PropertyState& state)
{
    exerciseProperties(state, automationSessionConfigurationRounds);
}

static void copyAutomationSessionConfiguration(PropertyState& state)
{
    copyProperties(state, automationSessionConfigurationCopyRounds);
}

// ---- FindConfigurationProperties and FindConfigurationCopy. ----

static const PropertySpec findConfigurationProperties[] = {
    { "backwards", "setBackwards:" },
    { "caseSensitive", "setCaseSensitive:" },
    { "wraps", "setWraps:" },
};

static PropertyState makeFindConfigurationState()
{
    PropertyState state;
    state.object = adoptNS([[WKFindConfiguration alloc] init]);
    state.accessors = makeAccessors(state.object.get(), findConfigurationProperties);
    return state;
}

// ---- FindResultProperties and FindResultCreate. ----

// WKFindResult is made by the web view and has no public initializer, so the shapes use the one the class declares:
// initWithMatchFound:, or _initWithMatchFound: where that is the spelling it declares.
static id makeFindResult(bool matchFound)
{
    static SEL initializer = [] {
        SEL current = sel_registerName("initWithMatchFound:");
        return class_getInstanceMethod(WKFindResult.class, current) ? current : sel_registerName("_initWithMatchFound:");
    }();
    id allocated = [WKFindResult alloc];
    return reinterpret_cast<id (*)(id, SEL, BOOL)>(objc_msgSend)(allocated, initializer, matchFound);
}

struct FindResultState {
    RetainPtr<WKFindResult> found;
    RetainPtr<WKFindResult> missing;
    uint64_t accumulator { 0 };
};

static FindResultState makeFindResultState()
{
    FindResultState state;
    state.found = adoptNS(makeFindResult(true));
    state.missing = adoptNS(makeFindResult(false));
    return state;
}

static void readFindResults(FindResultState& state)
{
    uint64_t accumulator = hashBasis;
    WKFindResult *found = state.found.get();
    WKFindResult *missing = state.missing.get();
    for (unsigned round = 0; round < findResultRounds; ++round) {
        accumulator = mix(accumulator, [found matchFound]);
        accumulator = mix(accumulator, [missing matchFound]);
    }
    state.accumulator = accumulator;
}

// The way a client meets a result: made, read, copied, and the copy read.
static void createFindResults(FindResultState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < findResultCreateRounds; ++round) {
        @autoreleasepool {
            RetainPtr<WKFindResult> result = adoptNS(makeFindResult(!!(round & 1)));
            RetainPtr<WKFindResult> copy = adoptNS([result copy]);
            accumulator = mix(accumulator, [result matchFound]);
            accumulator = mix(accumulator, [copy matchFound]);
            accumulator = mix(accumulator, [copy class] == [result class]);
        }
    }
    state.accumulator = accumulator;
}

// ---- InspectorWindowProperties. ----

// _WKInspectorWindow's two properties are declared in an internal header, so the shape sends them by name: the remote target
// flag written and read, and the inspected web view, which the window holds weakly, set and read back.
static const PropertySpec inspectorWindowProperties[] = {
    { "isForRemoteTarget", "setForRemoteTarget:" },
};

struct InspectorWindowState {
    RetainPtr<NSWindow> window;
    RetainPtr<TestWKWebView> first;
    RetainPtr<TestWKWebView> second;
    Vector<Accessor> accessors;
    uint64_t accumulator { 0 };
};

static InspectorWindowState makeInspectorWindowState()
{
    InspectorWindowState state;
    Class windowClass = NSClassFromString(@"_WKInspectorWindow");
    state.window = adoptNS([(NSWindow *)[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]);
    [state.window setReleasedWhenClosed:NO];
    state.first = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]);
    state.second = adoptNS([[TestWKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)]);
    state.accessors = makeAccessors(state.window.get(), inspectorWindowProperties);
    return state;
}

// The body ends with the flag back where it began and no web view set, which an even number of rounds does for the flag.
static void exerciseInspectorWindow(InspectorWindowState& state)
{
    uint64_t accumulator = mix(hashBasis, state.accessors.size());
    id window = state.window.get();
    SEL getter = sel_registerName("inspectedWebView");
    SEL setter = sel_registerName("setInspectedWebView:");
    for (unsigned round = 0; round < inspectorWindowRounds; ++round) {
        id webView = (round & 1) ? state.first.get() : state.second.get();
        for (auto& accessor : state.accessors)
            writeProperty(accessor, window, !(round % 2));
        sendSetter<id>(window, setter, webView);
        accumulator = readAll(state.accessors, window, accumulator);
        accumulator = mix(accumulator, sendGetter<id>(window, getter) == webView);
    }
    sendSetter<id>(window, setter, nil);
    state.accumulator = accumulator;
}

// ---- PDFConfigurationProperties, PDFConfigurationCopy and PDFConfigurationCreate. ----

struct PDFConfigurationState {
    RetainPtr<WKPDFConfiguration> configuration;
    uint64_t accumulator { 0 };
};

static PDFConfigurationState makePDFConfigurationState()
{
    PDFConfigurationState state;
    state.configuration = adoptNS([[WKPDFConfiguration alloc] init]);
    return state;
}

static uint64_t readPDFConfiguration(WKPDFConfiguration *configuration, uint64_t accumulator)
{
    CGRect rect = [configuration rect];
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(rect.origin.x)));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(rect.origin.y)));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(rect.size.width)));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(rect.size.height)));
    return mix(accumulator, [configuration allowTransparentBackground]);
}

static void exercisePDFConfiguration(PDFConfigurationState& state)
{
    uint64_t accumulator = readPDFConfiguration(state.configuration.get(), hashBasis);
    WKPDFConfiguration *configuration = state.configuration.get();
    for (unsigned round = 0; round < pdfConfigurationRounds; ++round) {
        [configuration setRect:CGRectMake(round, round + 1, 612 + (round % 7), 792)];
        [configuration setAllowTransparentBackground:!!(round & 1)];
        accumulator = readPDFConfiguration(configuration, accumulator);
    }
    [configuration setRect:CGRectNull];
    [configuration setAllowTransparentBackground:NO];
    state.accumulator = accumulator;
}

static void copyPDFConfiguration(PDFConfigurationState& state)
{
    uint64_t accumulator = hashBasis;
    WKPDFConfiguration *configuration = state.configuration.get();
    for (unsigned round = 0; round < pdfConfigurationCopyRounds; ++round) {
        @autoreleasepool {
            [configuration setRect:CGRectMake(round, 2 * round, 612, 792 + (round % 5))];
            [configuration setAllowTransparentBackground:!!(round & 1)];
            RetainPtr<WKPDFConfiguration> copy = adoptNS([configuration copy]);
            accumulator = mix(accumulator, [copy class] == [configuration class]);
            accumulator = readPDFConfiguration(copy.get(), accumulator);
        }
    }
    [configuration setRect:CGRectNull];
    [configuration setAllowTransparentBackground:NO];
    state.accumulator = accumulator;
}

static void createPDFConfigurations(PDFConfigurationState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < pdfConfigurationCreateRounds; ++round) {
        @autoreleasepool {
            RetainPtr<WKPDFConfiguration> configuration = adoptNS([[WKPDFConfiguration alloc] init]);
            accumulator = readPDFConfiguration(configuration.get(), accumulator);
        }
    }
    state.accumulator = accumulator;
}

// ---- ModalContainerInfoProperties and ModalContainerInfoCreate. ----

struct ModalContainerInfoState {
    RetainPtr<_WKModalContainerInfo> info;
    uint64_t accumulator { 0 };
};

static ModalContainerInfoState makeModalContainerInfoState()
{
    ModalContainerInfoState state;
    state.info = adoptNS([[_WKModalContainerInfo alloc] init]);
    return state;
}

static void readModalContainerInfo(ModalContainerInfoState& state)
{
    uint64_t accumulator = hashBasis;
    _WKModalContainerInfo *info = state.info.get();
    for (unsigned round = 0; round < modalContainerInfoRounds; ++round)
        accumulator = mix(accumulator, static_cast<uint64_t>([info availableTypes]));
    state.accumulator = accumulator;
}

static void createModalContainerInfos(ModalContainerInfoState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < modalContainerInfoCreateRounds; ++round) {
        RetainPtr<_WKModalContainerInfo> info = adoptNS([[_WKModalContainerInfo alloc] init]);
        accumulator = mix(accumulator, static_cast<uint64_t>([info availableTypes]));
    }
    state.accumulator = accumulator;
}

// ---- TextPreviewProperties and TextPreviewCreate. ----

struct TextPreviewState {
    RetainPtr<CGImageRef> image;
    RetainPtr<_WKTextPreview> preview;
    uint64_t accumulator { 0 };
};

static TextPreviewState makeTextPreviewState()
{
    TextPreviewState state;
    RetainPtr<CGColorSpaceRef> colorSpace = adoptCF(CGColorSpaceCreateDeviceRGB());
    RetainPtr<CGContextRef> context = adoptCF(CGBitmapContextCreate(nullptr, 32, 16, 8, 0, colorSpace.get(), kCGImageAlphaPremultipliedLast));
    CGContextSetRGBFillColor(context.get(), 0.25, 0.5, 0.75, 1);
    CGContextFillRect(context.get(), CGRectMake(0, 0, 32, 16));
    state.image = adoptCF(CGBitmapContextCreateImage(context.get()));
    state.preview = adoptNS([[_WKTextPreview alloc] initWithSnapshotImage:state.image.get() presentationFrame:CGRectMake(10, 20, 320, 160)]);
    return state;
}

static uint64_t readTextPreview(_WKTextPreview *preview, uint64_t accumulator)
{
    CGImageRef image = [preview previewImage];
    CGRect frame = [preview presentationFrame];
    accumulator = mix(accumulator, CGImageGetWidth(image));
    accumulator = mix(accumulator, CGImageGetHeight(image));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(frame.origin.x)));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(frame.origin.y)));
    accumulator = mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(frame.size.width)));
    return mix(accumulator, std::bit_cast<uint64_t>(static_cast<double>(frame.size.height)));
}

static void readTextPreviews(TextPreviewState& state)
{
    uint64_t accumulator = hashBasis;
    _WKTextPreview *preview = state.preview.get();
    for (unsigned round = 0; round < textPreviewRounds; ++round)
        accumulator = readTextPreview(preview, accumulator);
    state.accumulator = accumulator;
}

// The way the web view makes a preview for the text effects: made from a snapshot and a frame, and read back.
static void createTextPreviews(TextPreviewState& state)
{
    uint64_t accumulator = hashBasis;
    for (unsigned round = 0; round < textPreviewCreateRounds; ++round) {
        RetainPtr<_WKTextPreview> preview = adoptNS([[_WKTextPreview alloc] initWithSnapshotImage:state.image.get() presentationFrame:CGRectMake(round % 64, round % 32, 320, 160)]);
        accumulator = readTextPreview(preview.get(), accumulator);
    }
    state.accumulator = accumulator;
}

// ---- FeatureKindChecks. ----

// _WKExperimentalFeature and _WKInternalDebugFeature have no members: the features a client gets are _WKFeatures that say
// they are of either class, so the shape asks every feature about both.
struct FeatureKindState {
    RetainPtr<NSArray> features;
    uint64_t accumulator { 0 };
};

static FeatureKindState makeFeatureKindState()
{
    FeatureKindState state;
    state.features = [WKPreferences _features];
    return state;
}

// The checksum is the set of kinds the features are of, which neither the number of features (it differs between builds)
// nor their order changes.
static void checkFeatureKinds(FeatureKindState& state)
{
    uint64_t observed = 0;
    for (unsigned round = 0; round < featureKindCheckRounds; ++round) {
        for (_WKFeature *feature in state.features.get()) {
            bool experimental = [feature isKindOfClass:_WKExperimentalFeature.class];
            bool internalDebug = [feature isKindOfClass:_WKInternalDebugFeature.class];
            observed |= 1ULL << ((experimental ? 2 : 0) | (internalDebug ? 1 : 0));
        }
    }
    state.accumulator = mix(mix(hashBasis, !![state.features count]), observed);
}

} // namespace CocoaAPIBench

using namespace CocoaAPIBench;

TEST(CocoaAPIBench, StartUp) { }

TEST(CocoaAPIBench, PreferencesReads)
{
    runShape("PreferencesReads"_s, expectedPreferencesReads, preferencesRounds * makePreferencesState().accessors.size(),
        [] { return makePreferencesState(); },
        [](PropertyState& state) {
            readPreferences(state);
        });
}

TEST(CocoaAPIBench, PreferencesWrites)
{
    runShape("PreferencesWrites"_s, expectedPreferencesWrites, preferencesRounds * makePreferencesState().accessors.size(),
        [] { return makePreferencesState(); },
        [](PropertyState& state) {
            writePreferences(state);
        });
}

TEST(CocoaAPIBench, ConfigurationCopy)
{
    runShape("ConfigurationCopy"_s, expectedConfigurationCopy, configurationCopyRounds * makeConfigurationState().accessors.size(),
        [] { return makeConfigurationState(); },
        [](ConfigurationState& state) {
            copyConfiguration(state);
        });
}

TEST(CocoaAPIBench, WebpagePreferencesRoundTrip)
{
    runShape("WebpagePreferencesRoundTrip"_s, expectedWebpagePreferencesRoundTrip, webpagePreferencesRounds * makeWebpagePreferencesState().accessors.size() * 2,
        [] { return makeWebpagePreferencesState(); },
        [](PropertyState& state) {
            roundTripWebpagePreferences(state);
        });
}

TEST(CocoaAPIBench, NavigationActionProperties)
{
    runShape("NavigationActionProperties"_s, expectedNavigationActionProperties, navigationActionRounds * 28,
        [] { return makeNavigationActionState(); },
        [](NavigationActionState& state) {
            readNavigationAction(state);
        });
}

TEST(CocoaAPIBench, UserScriptCreate)
{
    runShape("UserScriptCreate"_s, expectedUserScriptCreate, userScriptRounds * 4 * 7,
        [] { return makeUserScriptState(); },
        [](UserScriptState& state) {
            createUserScripts(state);
        });
}

TEST(CocoaAPIBench, ArchiveRoundTrip)
{
    runShape("ArchiveRoundTrip"_s, expectedArchiveRoundTrip, archiveRounds * 4 * 2,
        [] { return makeArchiveState(); },
        [](ArchiveState& state) {
            archiveObjects(state);
        });
}

TEST(CocoaAPIBench, TextExtractionResult)
{
    runShape("TextExtractionResult"_s, expectedTextExtractionResult, textExtractionRepetitions * 4 * 4,
        [] { return makeTextExtractionState(); },
        [](TextExtractionState& state) { extractText(state); },
        [](const TextExtractionState& state) {
            return observeTextExtraction(state);
        });
}

TEST(CocoaAPIBench, AttributedStringFromHTML)
{
    runShape("AttributedStringFromHTML"_s, expectedAttributedStringFromHTML, attributedStringLoads * 4,
        [] {
            AttributedStringState state;
            state.html = makeDocument();
            return state;
        },
        [](AttributedStringState& state) { loadAttributedStrings(state); },
        [](const AttributedStringState& state) {
            return observeAttributedStrings(state);
        });
}

TEST(CocoaAPIBench, BackForwardListItemProperties)
{
    runShape("BackForwardListItemProperties"_s, expectedBackForwardListItemProperties, backForwardListRounds * 4,
        [] { return makeBackForwardListState(false, true); },
        [](BackForwardListState& state) {
            readBackForwardList(state);
        });
}

TEST(CocoaAPIBench, BackForwardListProperties)
{
    runShape("BackForwardListProperties"_s, expectedBackForwardListProperties, backForwardListRounds * 5,
        [] { return makeBackForwardListState(true, false); },
        [](BackForwardListState& state) {
            readBackForwardList(state);
        });
}

TEST(CocoaAPIBench, UserInitiatedActionLifecycle)
{
    runShape("UserInitiatedActionLifecycle"_s, expectedUserInitiatedActionLifecycle, userInitiatedActionRounds * 5,
        [] { return UserInitiatedActionState { }; },
        [](UserInitiatedActionState& state) {
            exerciseUserInitiatedActions(state);
        });
}

TEST(CocoaAPIBench, ScrollGeometryProperties)
{
    runShape("ScrollGeometryProperties"_s, expectedScrollGeometryProperties, scrollGeometryRounds * scrollGeometryReads,
        [] { return makeScrollGeometryState(); },
        [](ScrollGeometryState& state) {
            readScrollGeometry(state);
        });
}

TEST(CocoaAPIBench, ScrollGeometryCreate)
{
    runShape("ScrollGeometryCreate"_s, expectedScrollGeometryCreate, scrollGeometryCreateRounds * (scrollGeometryReads + 1),
        [] { return makeScrollGeometryState(); },
        [](ScrollGeometryState& state) {
            createScrollGeometries(state);
        });
}

TEST(CocoaAPIBench, ArchiveConfigurationProperties)
{
    runShape("ArchiveConfigurationProperties"_s, expectedArchiveConfigurationProperties, archiveConfigurationRounds * 2,
        [] { return makeArchiveConfigurationState(); },
        [](ArchiveConfigurationState& state) {
            readArchiveConfiguration(state);
        });
}

TEST(CocoaAPIBench, ArchiveConfigurationExclusionRules)
{
    runShape("ArchiveConfigurationExclusionRules"_s, expectedArchiveConfigurationExclusionRules, archiveConfigurationRounds,
        [] { return makeArchiveConfigurationState(); },
        [](ArchiveConfigurationState& state) {
            readArchiveConfigurationExclusionRules(state);
        });
}

TEST(CocoaAPIBench, LinkIconParametersProperties)
{
    runShape("LinkIconParametersProperties"_s, expectedLinkIconParametersProperties, linkIconParametersRounds * 5,
        [] { return makeLinkIconParametersState(); },
        [](LinkIconParametersState& state) {
            readLinkIconParameters(state);
        });
}

TEST(CocoaAPIBench, TextManipulationTokenProperties)
{
    runShape("TextManipulationTokenProperties"_s, expectedTextManipulationTokenProperties, textManipulationTokenRounds * 4,
        [] { return makeTextManipulationTokenState(); },
        [](TextManipulationTokenState& state) {
            readTextManipulationTokens(state);
        });
}

TEST(CocoaAPIBench, TextManipulationTokenCreate)
{
    runShape("TextManipulationTokenCreate"_s, expectedTextManipulationTokenCreate, textManipulationTokenCreateRounds * 9,
        [] { return makeTextManipulationTokenState(); },
        [](TextManipulationTokenState& state) {
            createTextManipulationTokens(state);
        });
}

TEST(CocoaAPIBench, PreferencesJavaScriptEnabledRead)
{
    runShape("PreferencesJavaScriptEnabledRead"_s, expectedPreferencesJavaScriptEnabledRead, javaScriptEnabledRounds,
        [] { return makeJavaScriptEnabledState(); },
        [](PropertyState& state) {
            readJavaScriptEnabled(state);
        });
}

TEST(CocoaAPIBench, AutomationSessionConfigurationProperties)
{
    runShape("AutomationSessionConfigurationProperties"_s, expectedAutomationSessionConfigurationProperties, automationSessionConfigurationRounds * makeAutomationSessionConfigurationState().accessors.size() * 2,
        [] { return makeAutomationSessionConfigurationState(); },
        [](PropertyState& state) {
            exerciseAutomationSessionConfiguration(state);
        });
}

TEST(CocoaAPIBench, AutomationSessionConfigurationCopy)
{
    runShape("AutomationSessionConfigurationCopy"_s, expectedAutomationSessionConfigurationCopy, automationSessionConfigurationCopyRounds * (makeAutomationSessionConfigurationState().accessors.size() + 2),
        [] { return makeAutomationSessionConfigurationState(); },
        [](PropertyState& state) {
            copyAutomationSessionConfiguration(state);
        });
}

TEST(CocoaAPIBench, AutomationSessionConfigurationCreate)
{
    runShape("AutomationSessionConfigurationCreate"_s, expectedAutomationSessionConfigurationCreate, automationSessionConfigurationCreateRounds * (makeAutomationSessionConfigurationState().accessors.size() + 1),
        [] { return makeAutomationSessionConfigurationState(); },
        [](PropertyState& state) {
            createAutomationSessionConfigurations(state);
        });
}

TEST(CocoaAPIBench, ModalContainerInfoProperties)
{
    runShape("ModalContainerInfoProperties"_s, expectedModalContainerInfoProperties, modalContainerInfoRounds,
        [] { return makeModalContainerInfoState(); },
        [](ModalContainerInfoState& state) {
            readModalContainerInfo(state);
        });
}

TEST(CocoaAPIBench, ModalContainerInfoCreate)
{
    runShape("ModalContainerInfoCreate"_s, expectedModalContainerInfoCreate, modalContainerInfoCreateRounds * 2,
        [] { return makeModalContainerInfoState(); },
        [](ModalContainerInfoState& state) {
            createModalContainerInfos(state);
        });
}

TEST(CocoaAPIBench, FindConfigurationProperties)
{
    runShape("FindConfigurationProperties"_s, expectedFindConfigurationProperties, findConfigurationRounds * makeFindConfigurationState().accessors.size() * 2,
        [] { return makeFindConfigurationState(); },
        [](PropertyState& state) {
            exerciseProperties(state, findConfigurationRounds);
        });
}

TEST(CocoaAPIBench, FindConfigurationCopy)
{
    runShape("FindConfigurationCopy"_s, expectedFindConfigurationCopy, findConfigurationCopyRounds * (makeFindConfigurationState().accessors.size() + 2),
        [] { return makeFindConfigurationState(); },
        [](PropertyState& state) {
            copyProperties(state, findConfigurationCopyRounds);
        });
}

TEST(CocoaAPIBench, FindResultProperties)
{
    runShape("FindResultProperties"_s, expectedFindResultProperties, findResultRounds * 2,
        [] { return makeFindResultState(); },
        [](FindResultState& state) {
            readFindResults(state);
        });
}

TEST(CocoaAPIBench, FindResultCreate)
{
    runShape("FindResultCreate"_s, expectedFindResultCreate, findResultCreateRounds * 4,
        [] { return makeFindResultState(); },
        [](FindResultState& state) {
            createFindResults(state);
        });
}

TEST(CocoaAPIBench, InspectorWindowProperties)
{
    runShape("InspectorWindowProperties"_s, expectedInspectorWindowProperties, inspectorWindowRounds * 4,
        [] { return makeInspectorWindowState(); },
        [](InspectorWindowState& state) {
            exerciseInspectorWindow(state);
        });
}

TEST(CocoaAPIBench, PDFConfigurationProperties)
{
    runShape("PDFConfigurationProperties"_s, expectedPDFConfigurationProperties, pdfConfigurationRounds * 7,
        [] { return makePDFConfigurationState(); },
        [](PDFConfigurationState& state) {
            exercisePDFConfiguration(state);
        });
}

TEST(CocoaAPIBench, PDFConfigurationCopy)
{
    runShape("PDFConfigurationCopy"_s, expectedPDFConfigurationCopy, pdfConfigurationCopyRounds * 8,
        [] { return makePDFConfigurationState(); },
        [](PDFConfigurationState& state) {
            copyPDFConfiguration(state);
        });
}

TEST(CocoaAPIBench, PDFConfigurationCreate)
{
    runShape("PDFConfigurationCreate"_s, expectedPDFConfigurationCreate, pdfConfigurationCreateRounds * 6,
        [] { return makePDFConfigurationState(); },
        [](PDFConfigurationState& state) {
            createPDFConfigurations(state);
        });
}

TEST(CocoaAPIBench, TextPreviewProperties)
{
    runShape("TextPreviewProperties"_s, expectedTextPreviewProperties, textPreviewRounds * 6,
        [] { return makeTextPreviewState(); },
        [](TextPreviewState& state) {
            readTextPreviews(state);
        });
}

TEST(CocoaAPIBench, TextPreviewCreate)
{
    runShape("TextPreviewCreate"_s, expectedTextPreviewCreate, textPreviewCreateRounds * 7,
        [] { return makeTextPreviewState(); },
        [](TextPreviewState& state) {
            createTextPreviews(state);
        });
}

TEST(CocoaAPIBench, FeatureKindChecks)
{
    runShape("FeatureKindChecks"_s, expectedFeatureKindChecks, featureKindCheckRounds * 2,
        [] { return makeFeatureKindState(); },
        [](FeatureKindState& state) {
            checkFeatureKinds(state);
        });
}

} // namespace TestWebKitAPI

#endif // PLATFORM(MAC)
