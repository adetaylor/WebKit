// Copyright (C) 2025 Apple Inc. All rights reserved.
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

extension API.ContentWorldConfiguration {
    @cxx
    @implementation
    func optionSet() -> WebKit.ContentWorldOptionSet {
        var result = WebKit.ContentWorldOptionSet()

        if allowAccessToClosedShadowRoots() {
            result.add(WebKit.ContentWorldOptionSet(.AllowAccessToClosedShadowRoots))
        }
        if allowAutofill() {
            result.add(WebKit.ContentWorldOptionSet(.AllowAutofill))
        }
        if allowElementUserInfo() {
            result.add(WebKit.ContentWorldOptionSet(.AllowElementUserInfo))
        }
        if disableLegacyBuiltinOverrides() {
            result.add(WebKit.ContentWorldOptionSet(.DisableLegacyBuiltinOverrides))
        }
        if allowJSHandleCreation() {
            result.add(WebKit.ContentWorldOptionSet(.AllowJSHandleCreation))
        }
        if allowNodeSnapshotCreation() {
            result.add(WebKit.ContentWorldOptionSet(.AllowNodeSnapshotCreation))
        }
        if isInspectable() {
            result.add(WebKit.ContentWorldOptionSet(.Inspectable))
        }

        return result
    }

    @cxx
    @implementation
    func name() -> WTF.String {
        m_data.name
    }

    @cxx
    @implementation
    func setName(_ name: WTF.String) {
        m_data.name = name
    }

    @cxx
    @implementation
    func allowAccessToClosedShadowRoots() -> Bool {
        m_data.allowAccessToClosedShadowRoots
    }

    @cxx
    @implementation
    func setAllowAccessToClosedShadowRoots(_ allow: Bool) {
        m_data.allowAccessToClosedShadowRoots = allow
    }

    @cxx
    @implementation
    func allowAutofill() -> Bool {
        m_data.allowAutofill
    }

    @cxx
    @implementation
    func setAllowAutofill(_ allow: Bool) {
        m_data.allowAutofill = allow
    }

    @cxx
    @implementation
    func allowElementUserInfo() -> Bool {
        m_data.allowElementUserInfo
    }

    @cxx
    @implementation
    func setAllowElementUserInfo(_ allow: Bool) {
        m_data.allowElementUserInfo = allow
    }

    @cxx
    @implementation
    func disableLegacyBuiltinOverrides() -> Bool {
        m_data.disableLegacyBuiltinOverrides
    }

    @cxx
    @implementation
    func setDisableLegacyBuiltinOverrides(_ disable: Bool) {
        m_data.disableLegacyBuiltinOverrides = disable
    }

    @cxx
    @implementation
    func allowJSHandleCreation() -> Bool {
        m_data.allowJSHandleCreation
    }

    @cxx
    @implementation
    func setAllowJSHandleCreation(_ allow: Bool) {
        m_data.allowJSHandleCreation = allow
    }

    @cxx
    @implementation
    func allowNodeSnapshotCreation() -> Bool {
        m_data.allowNodeSnapshotCreation
    }

    @cxx
    @implementation
    func setAllowNodeSnapshotCreation(_ allow: Bool) {
        m_data.allowNodeSnapshotCreation = allow
    }

    @cxx
    @implementation
    func isInspectable() -> Bool {
        m_data.inspectable
    }

    @cxx
    @implementation
    func setInspectable(_ inspectable: Bool) {
        m_data.inspectable = inspectable
    }

    @cxx
    @implementation
    func copy() -> API.ContentWorldConfigurationRef {
        let other = API.ContentWorldConfiguration.create()
        other.ptr().m_data = m_data
        return other
    }
}
