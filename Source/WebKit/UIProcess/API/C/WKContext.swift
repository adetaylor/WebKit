// Copyright (C) 2010-2012 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

import WebKit_Internal
import wtf

// FIXME: (rdar://TBD) Move the entries of WKContext.cpp here once Swift can express them without unsafe: the visited-link,
// cache-model, configuration() and gamepad entries (their accessors import as unsafe pointers or references), the client
// setters and statistics entries (they take pointers or callbacks), the untyped WKTypeRef entries, and the localhost and
// font list entries (they read or build string arrays).

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextGetTypeID() -> WKTypeID { WebKit.toAPI(WebKit.WebProcessPool.APIType) }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextCreate() -> WKContextRef? {
    let configuration = API.ProcessPoolConfiguration.create()
    return WebKit.toLeakedAPIHandle(consuming: WebKit.WebProcessPool.create(configuration.get()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextCreateWithInjectedBundlePath(_ path: WKStringRef?) -> WKContextRef? {
    let configuration = API.ProcessPoolConfiguration.create()
    configuration.get().setInjectedBundlePath(WebKit.toWTFString(path))
    return WebKit.toLeakedAPIHandle(consuming: WebKit.WebProcessPool.create(configuration.get()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextCreateWithConfiguration(_ configuration: WKContextConfigurationRef?) -> WKContextRef? {
    guard let configuration else {
        let defaultConfiguration = API.ProcessPoolConfiguration.create()
        return WebKit.toLeakedAPIHandle(consuming: WebKit.WebProcessPool.create(defaultConfiguration.get()))
    }
    return WebKit.toLeakedAPIHandle(
        consuming: WebKit.WebProcessPool.create(WebKit.toImplCheckedContextConfiguration(configuration))
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetMaximumNumberOfProcesses(_: WKContextRef?, _: UInt32) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextGetMaximumNumberOfProcesses(_: WKContextRef?) -> UInt32 { UInt32.max }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetAlwaysUsesComplexTextCodePath(_ context: WKContextRef?, _ alwaysUseComplexTextCodePath: Bool) {
    WebKit.toImplCheckedContext(context!).setAlwaysUsesComplexTextCodePath(alwaysUseComplexTextCodePath)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetDisableFontSubpixelAntialiasingForTesting(_ context: WKContextRef?, _ disable: Bool) {
    WebKit.toImplCheckedContext(context!).setDisableFontSubpixelAntialiasingForTesting(disable)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetAdditionalPluginsDirectory(_: WKContextRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRefreshPlugIns(_: WKContextRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterURLSchemeAsEmptyDocument(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).registerURLSchemeAsEmptyDocument(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterURLSchemeAsSecure(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).registerURLSchemeAsSecure(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterURLSchemeAsBypassingContentSecurityPolicy(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).registerURLSchemeAsBypassingContentSecurityPolicy(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterURLSchemeAsCachePartitioned(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).registerURLSchemeAsCachePartitioned(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterURLSchemeAsCanDisplayOnlyIfCanRequest(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).registerURLSchemeAsCanDisplayOnlyIfCanRequest(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetDomainRelaxationForbiddenForURLScheme(_ context: WKContextRef?, _ urlScheme: WKStringRef?) {
    WebKit.toImplCheckedContext(context!).setDomainRelaxationForbiddenForURLScheme(WebKit.toWTFString(urlScheme!))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetCanHandleHTTPSServerTrustEvaluation(_: WKContextRef?, _: Bool) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetCustomWebContentServiceBundleIdentifier(_: WKContextRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetDiskCacheSpeculativeValidationEnabled(_: WKContextRef?, _: Bool) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextPreconnectToServer(_: WKContextRef?, _: WKURLRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextGetIconDatabase(_: WKContextRef?) -> WKIconDatabaseRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextStartMemorySampler(_ context: WKContextRef?, _ interval: WKDoubleRef?) {
    WebKit.toImplCheckedContext(context!).startMemorySampler(WebKit.toImplCheckedDouble(interval!).value())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextStopMemorySampler(_ context: WKContextRef?) { WebKit.toImplCheckedContext(context!).stopMemorySampler() }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetIconDatabasePath(_: WKContextRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextAllowSpecificHTTPSCertificateForHost(_: WKContextRef?, _: WKCertificateInfoRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextDisableProcessTermination(_ context: WKContextRef?) {
    WebKit.toImplCheckedContext(context!).disableProcessTermination()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextEnableProcessTermination(_ context: WKContextRef?) { WebKit.toImplCheckedContext(context!).enableProcessTermination() }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetHTTPPipeliningEnabled(_ context: WKContextRef?, _ enabled: Bool) {
    WebKit.toImplCheckedContext(context!).setHTTPPipeliningEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextWarmInitialProcess(_ context: WKContextRef?) { WebKit.toImplCheckedContext(context!).prewarmProcess(nil) }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextJavaScriptConfigurationFileEnabled(_ context: WKContextRef?) -> Bool {
    WebKit.toImplCheckedContext(context!).javaScriptConfigurationFileEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetJavaScriptConfigurationFileEnabled(_ context: WKContextRef?, _ enable: Bool) {
    WebKit.toImplCheckedContext(context!).setJavaScriptConfigurationFileEnabled(enable)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextGarbageCollectJavaScriptObjects(_ context: WKContextRef?) {
    WebKit.toImplCheckedContext(context!).garbageCollectJavaScriptObjects()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetJavaScriptGarbageCollectorTimerEnabled(_ context: WKContextRef?, _ enable: Bool) {
    WebKit.toImplCheckedContext(context!).setJavaScriptGarbageCollectorTimerEnabled(enable)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextCopyPlugInAutoStartOriginHashes(_: WKContextRef?) -> WKDictionaryRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetPlugInAutoStartOriginHashes(_: WKContextRef?, _: WKDictionaryRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetPlugInAutoStartOriginsFilteringOutEntriesAddedAfterTime(_: WKContextRef?, _: WKDictionaryRef?, _: Double) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetPlugInAutoStartOrigins(_: WKContextRef?, _: WKArrayRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetInvalidMessageFunction(_ invalidMessageFunction: WKContextInvalidMessageFunction?) {
    WebKit.WebProcessPool.setInvalidMessageCallback(invalidMessageFunction)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetMemoryCacheDisabled(_ context: WKContextRef?, _ disabled: Bool) {
    WebKit.toImplCheckedContext(context!).setMemoryCacheDisabled(disabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextTerminateGPUProcess(_: WKContextRef?) {
    #if ENABLE_GPU_PROCESS
    if let gpuProcess = WebKit.GPUProcessProxy.singletonIfCreated() {
        gpuProcess.terminateForTesting()
    }
    #endif
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextTerminateServiceWorkers(_ context: WKContextRef?) { WebKit.toImplCheckedContext(context!).terminateServiceWorkers() }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextAddSupportedPlugin(_: WKContextRef?, _: WKStringRef?, _: WKStringRef?, _: WKArrayRef?, _: WKArrayRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextClearSupportedPlugins(_: WKContextRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextClearCurrentModifierStateForTesting(_ context: WKContextRef?) {
    WebKit.toImplCheckedContext(context!).clearCurrentModifierStateForTesting()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextResetAccessibilityModeForTesting(_: WKContextRef?) { WebKit.WebProcessProxy.resetAccessibilityModeForTesting() }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetUseSeparateServiceWorkerProcess(_: WKContextRef?, _ useSeparateServiceWorkerProcess: Bool) {
    WebKit.WebProcessPool.setUseSeparateServiceWorkerProcess(useSeparateServiceWorkerProcess)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetPrimaryWebsiteDataStore(_: WKContextRef?, _: WKWebsiteDataStoreRef?) {}
