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

internal import CoreFoundation
internal import WebKit_Internal

extension API.ProcessPoolConfiguration {
    private static let usesWebBackForwardCacheByDefault =
        !CFPreferencesGetAppBooleanValue("DebugDisableWebBackForwardCache" as CFString, kCFPreferencesCurrentApplication, nil)

    @cxx
    @implementation
    static func defaultUsesWebBackForwardCache() -> Bool {
        usesWebBackForwardCacheByDefault
    }

    @cxx
    @implementation
    func copy() -> API.ProcessPoolConfigurationRef {
        let copy = API.ProcessPoolConfiguration.create()
        copy.ptr().m_injectedBundlePath = m_injectedBundlePath
        copy.ptr().m_cachePartitionedURLSchemes = m_cachePartitionedURLSchemes
        copy.ptr().m_alwaysRevalidatedURLSchemes = m_alwaysRevalidatedURLSchemes
        copy.ptr().m_additionalReadAccessAllowedPaths = m_additionalReadAccessAllowedPaths
        copy.ptr().m_fullySynchronousModeIsAllowedForTesting = m_fullySynchronousModeIsAllowedForTesting
        copy.ptr().m_ignoreSynchronousMessagingTimeoutsForTesting = m_ignoreSynchronousMessagingTimeoutsForTesting
        copy.ptr().m_attrStyleEnabled = m_attrStyleEnabled
        copy.ptr().m_shouldThrowExceptionForGlobalConstantRedeclaration = m_shouldThrowExceptionForGlobalConstantRedeclaration
        copy.ptr().m_alwaysRunsAtBackgroundPriority = m_alwaysRunsAtBackgroundPriority
        copy.ptr().m_shouldTakeUIBackgroundAssertion = m_shouldTakeUIBackgroundAssertion
        copy.ptr().m_shouldCaptureDisplayInUIProcess = m_shouldCaptureDisplayInUIProcess
        copy.ptr().m_shouldConfigureJSCForTesting = m_shouldConfigureJSCForTesting
        copy.ptr().m_isJITEnabled = m_isJITEnabled
        copy.ptr().m_presentingApplicationPID = m_presentingApplicationPID
        copy.ptr().m_processSwapsOnNavigationFromClient = m_processSwapsOnNavigationFromClient
        copy.ptr().m_processSwapsOnNavigationFromExperimentalFeatures = m_processSwapsOnNavigationFromExperimentalFeatures
        copy.ptr().m_alwaysKeepAndReuseSwappedProcesses = m_alwaysKeepAndReuseSwappedProcesses
        copy.ptr().m_processSwapsOnNavigationWithinSameNonHTTPFamilyProtocol =
            m_processSwapsOnNavigationWithinSameNonHTTPFamilyProtocol
        copy.ptr().m_isAutomaticProcessWarmingEnabledByClient = m_isAutomaticProcessWarmingEnabledByClient
        copy.ptr().m_usesWebProcessCache = m_usesWebProcessCache
        copy.ptr().m_usesBackForwardCache = m_usesBackForwardCache
        copy.ptr().m_usesSingleWebProcess = m_usesSingleWebProcess
        #if WTF_PLATFORM_PLAYSTATION
        copy.ptr().m_webProcessPath = m_webProcessPath
        copy.ptr().m_networkProcessPath = m_networkProcessPath
        copy.ptr().m_userId = m_userId
        #endif
        #if WTF_PLATFORM_GTK || WTF_PLATFORM_WPE
        copy.ptr().m_memoryPressureHandlerConfiguration = m_memoryPressureHandlerConfiguration
        copy.ptr().m_disableFontHintingForTesting = m_disableFontHintingForTesting
        #endif
        #if HAVE_AUDIT_TOKEN
        copy.ptr().m_presentingApplicationProcessToken = m_presentingApplicationProcessToken
        #endif
        copy.ptr().m_timeZoneOverride = m_timeZoneOverride
        copy.ptr().m_memoryFootprintPollIntervalForTesting = m_memoryFootprintPollIntervalForTesting
        copy.ptr().m_memoryLimitForTesting = m_memoryLimitForTesting
        copy.ptr().m_memoryFootprintNotificationThresholds = m_memoryFootprintNotificationThresholds
        #if ENABLE_WEB_PROCESS_SUSPENSION_DELAY
        copy.ptr().m_suspendsWebProcessesAggressivelyOnMemoryPressure = m_suspendsWebProcessesAggressivelyOnMemoryPressure
        #endif
        copy.ptr().m_prewarmedProcessCountLimitForTesting = m_prewarmedProcessCountLimitForTesting
        return copy
    }
}
