// Copyright (C) 2015-2025 Apple Inc. All rights reserved.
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

// FIXME: (rdar://TBD) Move WKPageConfigurationSetApplicationManifest here once WTF::URL's String constructor imports
// without unsafe.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.PageConfiguration.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationCreate() -> WKPageConfigurationRef? {
    WebKit.toLeakedAPIHandle(consuming: API.PageConfiguration.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetContext(_ configuration: WKPageConfigurationRef?, _ context: WKContextRef?) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setProcessPool(
            context.map { API.ProcessPoolRefPtr(WebKit.toImplCheckedContext($0)) } ?? API.ProcessPoolRefPtr()
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationGetPageGroup(_: WKPageConfigurationRef?) -> WKPageGroupRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetPageGroup(_: WKPageConfigurationRef?, _: WKPageGroupRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetUserContentController(
    _ configuration: WKPageConfigurationRef?,
    _ userContentController: WKUserContentControllerRef?
) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setUserContentController(
            userContentController.map { API.UserContentControllerRefPtr(WebKit.toImplCheckedUserContentController($0)) }
                ?? API.UserContentControllerRefPtr()
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetPreferences(_ configuration: WKPageConfigurationRef?, _ preferences: WKPreferencesRef?) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setPreferences(
            preferences.map { API.PreferencesRefPtr(WebKit.toImplCheckedPreferences($0)) } ?? API.PreferencesRefPtr()
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetWebsiteDataStore(_ configuration: WKPageConfigurationRef?, _ websiteDataStore: WKWebsiteDataStoreRef?) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setWebsiteDataStore(
            websiteDataStore.map { API.WebsiteDataStoreRefPtr(WebKit.toWebsiteDataStore($0)) } ?? API.WebsiteDataStoreRefPtr()
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetDefaultWebsitePolicies(_ configuration: WKPageConfigurationRef?, _ policies: WKWebsitePoliciesRef?) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setDefaultWebsitePolicies(
            policies.map { API.WebsitePoliciesRefPtr(WebKit.toImplCheckedWebsitePolicies($0)) } ?? API.WebsitePoliciesRefPtr()
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetInitialCapitalizationEnabled(_ configuration: WKPageConfigurationRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPageConfiguration(configuration!).setInitialCapitalizationEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetBackgroundCPULimit(_ configuration: WKPageConfigurationRef?, _ cpuLimit: Double) {
    WebKit.toImplCheckedPageConfiguration(configuration!).setCPULimit(cpuLimit)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetAllowTestOnlyIPC(_ configuration: WKPageConfigurationRef?, _ allowTestOnlyIPC: Bool) {
    WebKit.toImplCheckedPageConfiguration(configuration!).setAllowTestOnlyIPC(allowTestOnlyIPC)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetShouldSendConsoleLogsToUIProcessForTesting(_ configuration: WKPageConfigurationRef?, _ should: Bool) {
    WebKit.toImplCheckedPageConfiguration(configuration!).setShouldSendConsoleLogsToUIProcessForTesting(should)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPageConfigurationSetPortsForUpgradingInsecureSchemeForTesting(
    _ configuration: WKPageConfigurationRef?,
    _ upgradeFromInsecurePort: UInt16,
    _ upgradeToSecurePort: UInt16
) {
    WebKit.toImplCheckedPageConfiguration(configuration!)
        .setPortsForUpgradingInsecureSchemeForTesting(
            upgradeFromInsecurePort,
            upgradeToSecurePort
        )
}
