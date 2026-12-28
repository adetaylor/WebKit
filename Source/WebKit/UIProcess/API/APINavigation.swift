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

extension API.Navigation {
    @cxx
    @implementation
    func clearAgentClusterKeyingReservation() {
        m_agentClusterKeyingReservation = .init()
        m_canHoldAgentClusterKeyingReservation = false
    }

    @cxx
    @implementation
    func resetRequestStart() {
        m_requestStart = WTF.MonotonicTime.now()
    }

    @cxx
    @implementation
    func setCurrentRequest(_ request: WebCore.ResourceRequest) {
        m_currentRequest = request
        m_hasStorageForCurrentSite = false
        m_isEnhancedSecurityLinkForCurrentSite = false
        m_unpartitionedStorageSite = .init()
        m_agentClusterOrigin = WebCore.SecurityOriginData()
        m_agentClusterAssignment = .init()
    }

    @cxx
    @implementation
    func isRequestFromClientOrUserInput() -> Bool {
        if m_requestIsFromClientInput {
            return true
        }
        if let action = Optional(fromCxx: m_lastNavigationAction) {
            return action.isRequestFromClientOrUserInput
        }
        return false
    }

    @cxx
    @implementation
    func markRequestAsFromClientInput() {
        m_requestIsFromClientInput = true
        if var action = Optional(fromCxx: m_lastNavigationAction) {
            action.isRequestFromClientOrUserInput = true
            m_lastNavigationAction = .init(action)
        }
    }

    @cxx
    @implementation
    func redirectChainIndex(_ url: WTF.URL) -> Int {
        var index = m_redirectChain.find(url)
        // WTF.notFound, size_t's maximum, which Swift's Int holds as -1.
        if UInt(bitPattern: index) == UInt.max {
            index = m_redirectChain.size()
        }
        return index
    }

    @cxx
    @implementation
    func setHasStorageForCurrentSite(_ hasStorageForCurrentSite: Bool) {
        m_hasStorageForCurrentSite = hasStorageForCurrentSite
    }

    @cxx
    @implementation
    func setAgentClusterAssignment(
        _ origin: WebCore.SecurityOriginData,
        _ assignment: WebCore.AgentClusterAssignment,
        _ reservation: API.AgentClusterKeyingReservationRefPtr
    ) {
        m_agentClusterOrigin = origin
        m_agentClusterAssignment = .init(assignment)
        // Once its page no longer tracks it, a navigation can't commit, so it must not keep the keying reserved.
        if m_canHoldAgentClusterKeyingReservation {
            m_agentClusterKeyingReservation = reservation
        }
    }

    @cxx
    @implementation
    func originatingFrameSecurityOrigin() -> WebCore.SecurityOriginData {
        if let originatingFrameInfo = Optional(fromCxx: m_originatingFrameInfo) {
            if let originatingFrame = WebKit.WebFrameProxy.webFrame(.init(originatingFrameInfo.frameID)) {
                return originatingFrame.documentSecurityOriginData()
            }
        }
        return WebCore.SecurityOriginData.createOpaque()
    }

    @cxx
    @implementation
    func safeBrowsingWarning() -> API.BrowsingWarningRefPtr {
        m_safeBrowsingWarning
    }

    @cxx
    @implementation
    func setSafeBrowsingWarning(_ safeBrowsingWarning: API.BrowsingWarningRefPtr) {
        if safeBrowsingWarning.get() != nil {
            m_hadSafeBrowsingWarning = true
        }
        m_safeBrowsingWarning = safeBrowsingWarning
    }

    @cxx
    @implementation
    func whenSafeBrowsingCheckCompletes(_ callback: API.SafeBrowsingCheckCallback) {
        let function = callback.take()
        if !safeBrowsingCheckOngoing() {
            function()
            return
        }
        m_safeBrowsingCheckCompletionCallbacks.append(consuming: function)
    }

    @cxx
    @implementation
    func fireSafeBrowsingCheckCompletionCallbacks() {
        var callbacks = API.SafeBrowsingCheckCallbacks()
        swap(&callbacks, &m_safeBrowsingCheckCompletionCallbacks)
        for index in 0..<callbacks.size() {
            callbacks[index]()
        }
    }
}
