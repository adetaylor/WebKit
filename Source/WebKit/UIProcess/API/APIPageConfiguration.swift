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

internal import WebKit_Internal

extension API.PageConfiguration {
    #if ENABLE_WK_WEB_EXTENSIONS
    @cxx
    @implementation
    func setWebExtensionController(_ controller: API.WebExtensionControllerRefPtr) {
        m_data.webExtensionController = controller
    }
    #endif

    #if ENABLE_APPLICATION_MANIFEST
    @cxx
    @implementation
    func setApplicationManifest(_ manifest: API.ApplicationManifestRefPtr) {
        m_data.applicationManifest = manifest
    }
    #endif

    @cxx
    @implementation
    func copyDataFrom(_ other: borrowing API.PageConfiguration) {
        m_data = other.m_data
    }

    @cxx
    @implementation
    func setProcessPool(_ processPool: API.ProcessPoolRefPtr) {
        m_data.processPool.set(processPool)
    }

    @cxx
    @implementation
    func setUserContentController(_ userContentController: API.UserContentControllerRefPtr) {
        m_data.userContentController.set(userContentController)
    }

    @cxx
    @implementation
    func setPageGroup(_ pageGroup: API.PageGroupRefPtr) {
        m_data.pageGroup = pageGroup
    }

    @cxx
    @implementation
    func setPreferences(_ preferences: API.PreferencesRefPtr) {
        m_data.preferences.set(preferences)
    }

    @cxx
    @implementation
    func setVisitedLinkStore(_ visitedLinkStore: API.VisitedLinkStoreRefPtr) {
        m_data.visitedLinkStore.set(visitedLinkStore)
    }

    @cxx
    @implementation
    func setWebsiteDataStore(_ websiteDataStore: API.WebsiteDataStoreRefPtr) {
        m_data.websiteDataStore = websiteDataStore
    }

    @cxx
    @implementation
    func setDefaultWebsitePolicies(_ policies: API.WebsitePoliciesRefPtr) {
        m_data.defaultWebsitePolicies.set(policies)
    }

    @cxx
    @implementation
    func setPageToCloneSessionStorageFrom(_ page: API.WebPageProxyWeakPtr) {
        m_data.pageToCloneSessionStorageFrom = page
    }

    @cxx
    @implementation
    func setAlternateWebViewForNavigationGestures(_ page: API.WebPageProxyWeakPtr) {
        m_data.alternateWebViewForNavigationGestures = page
    }

    @cxx
    @implementation
    func ensureLazyInitializedRefsAreInitialized() {
        _ = m_data.processPool.get()
        _ = m_data.userContentController.get()
        _ = m_data.preferences.get()
        _ = m_data.visitedLinkStore.get()
        _ = m_data.defaultWebsitePolicies.get()
    }

    @cxx
    @implementation
    func openedSite() -> WebCore.Site {
        m_data.openedSite
    }

    @cxx
    @implementation
    func setOpenedSite(_ site: WebCore.Site) {
        m_data.openedSite = site
    }

    @cxx
    @implementation
    func openedMainFrameName() -> WTF.String {
        m_data.openedMainFrameName
    }

    @cxx
    @implementation
    func setOpenedMainFrameName(_ name: WTF.String) {
        m_data.openedMainFrameName = name
    }

    @cxx
    @implementation
    func openedByScriptDomain() -> WebCore.RegistrableDomain {
        m_data.openedByScriptDomain
    }

    @cxx
    @implementation
    func setOpenedByScriptDomain(_ domain: WebCore.RegistrableDomain) {
        m_data.openedByScriptDomain = domain
    }

    @cxx
    @implementation
    func setInitialSandboxFlags(_ sandboxFlags: WebCore.SandboxFlags) {
        m_data.initialSandboxFlags = sandboxFlags
    }

    @cxx
    @implementation
    func setInitialReferrerPolicy(_ referrerPolicy: WebCore.ReferrerPolicy) {
        m_data.initialReferrerPolicy = referrerPolicy
    }

    @cxx
    @implementation
    func setWindowFeatures(_ windowFeatures: WebCore.WindowFeatures) {
        m_data.windowFeatures = .init(windowFeatures)
    }

    @cxx
    @implementation
    func setRequiredWebExtensionBaseURL(_ baseURL: WTF.URL) {
        m_data.requiredWebExtensionBaseURL = baseURL
    }

    @cxx
    @implementation
    func crossOriginMode() -> WebCore.CrossOriginMode {
        if let group = preferredBrowsingContextGroup() {
            return group.crossOriginMode()
        }
        return .Shared
    }

    @cxx
    @implementation
    func lockdownModeEnabled() -> Bool {
        if let policies = m_data.defaultWebsitePolicies.getIfExists() {
            return policies.lockdownModeEnabled()
        }
        return WebKit.lockdownModeEnabledBySystem()
    }

    @cxx
    @implementation
    func isEnhancedSecurityEnabled() -> Bool {
        if let policies = m_data.defaultWebsitePolicies.getIfExists() {
            return policies.isEnhancedSecurityEnabled()
        }
        return false
    }

    @cxx
    @implementation
    func setAllowPostingLegacySynchronousMessages(_ allow: Bool) {
        m_data.allowPostingLegacySynchronousMessages = allow
    }

    @cxx
    @implementation
    func allowPostingLegacySynchronousMessages() -> Bool {
        m_data.allowPostingLegacySynchronousMessages
    }

    @cxx
    @implementation
    func isLockdownModeExplicitlySet() -> Bool {
        if let policies = m_data.defaultWebsitePolicies.getIfExists() {
            return policies.isLockdownModeExplicitlySet()
        }
        return false
    }

    @cxx
    @implementation
    func setApplePayEnabled(_ enabled: Bool) {
        m_data.applePayEnabledOverride = .init(enabled)
    }

    @cxx
    @implementation
    func isEnhancedSecurityEnabledByDefault(_ isLockdownModeActive: Bool) -> Bool {
        !isLockdownModeActive && m_data.processPool.get().shouldEnableEnhancedSecurityByDefault(m_data.preferences.get())
    }

    #if ENABLE_APPLE_PAY
    @cxx
    @implementation
    func applePayEnabled() -> Bool {
        if let applePayEnabledOverride = Optional(fromCxx: m_data.applePayEnabledOverride) {
            return applePayEnabledOverride
        }
        return m_data.preferences.get().applePayEnabled()
    }
    #endif

    @cxx
    @implementation
    func copy() -> API.PageConfigurationRef {
        let copy = API.PageConfiguration.create()
        copy.ptr().m_data = m_data
        return copy
    }

    #if ENABLE_WK_WEB_EXTENSIONS
    @cxx
    @implementation
    func setWeakWebExtensionController(_ controller: WebKit.WebExtensionController?) {
        m_data.weakWebExtensionController = controller.map { API.WebExtensionControllerWeakPtr($0) } ?? .init()
    }
    #endif

    @cxx
    @implementation
    func defaultDelaysWebProcessLaunchUntilFirstLoad() -> Bool {
        #if WTF_PLATFORM_IOS_FAMILY
        // Delayed process launch is currently disabled without Site Isolation for performance reasons (rdar://problem/49074131).
        return m_data.preferences.get().siteIsolationEnabled()
        #else
        return true
        #endif
    }
}
