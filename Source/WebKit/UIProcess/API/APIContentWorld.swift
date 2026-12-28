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

// The registries hold weak references only. The destructor never reads them: a world that has died resolves to null.
@MainActor
private final class ContentWorldRegistry {
    static let shared = ContentWorldRegistry()
    var byName: [String: API.ContentWorldWeakPtr] = [:]
    var byIdentifier: [UInt64: API.ContentWorldWeakPtr] = [:]
}

extension API.ContentWorld {
    @MainActor
    @cxx
    @implementation
    static func registerWorldWithIdentifier(_ identifier: UInt64, _ world: API.ContentWorldWeakPtr) {
        ContentWorldRegistry.shared.byIdentifier[identifier] = world
    }

    @MainActor
    @cxx
    @implementation
    static func registerWorldWithName(_ name: WTF.String, _ world: API.ContentWorldWeakPtr) {
        ContentWorldRegistry.shared.byName[name.description] = world
    }

    @MainActor
    @cxx
    @implementation
    static func registeredWorldForIdentifier(_ identifier: UInt64) -> API.ContentWorldRefPtr {
        guard let weak = ContentWorldRegistry.shared.byIdentifier[identifier],
            let world = weak.get()
        else {
            return API.ContentWorldRefPtr()
        }
        return API.ContentWorldRefPtr(world)
    }

    @MainActor
    @cxx
    @implementation
    static func registeredWorldWithName(_ name: WTF.String) -> API.ContentWorldRefPtr {
        guard let weak = ContentWorldRegistry.shared.byName[name.description], let world = weak.get() else {
            return API.ContentWorldRefPtr()
        }
        return API.ContentWorldRefPtr(world)
    }

    @cxx
    @implementation
    static func defaultOptions() -> WebKit.ContentWorldOptionSet {
        WebKit.ContentWorldOptionSet(.Inspectable)
    }

    @cxx
    @implementation
    func name() -> WTF.String {
        m_name
    }

    @cxx
    @implementation
    func allowAccessToClosedShadowRoots() -> Bool {
        m_options.contains(.AllowAccessToClosedShadowRoots)
    }

    // This replicates the C++ original, which ignores its argument and always sets the option.
    @cxx
    @implementation
    func setAllowAccessToClosedShadowRoots(_ value: Bool) {
        m_options.add(WebKit.ContentWorldOptionSet(.AllowAccessToClosedShadowRoots))
    }

    @cxx
    @implementation
    func allowAutofill() -> Bool {
        m_options.contains(.AllowAutofill)
    }

    // This replicates the C++ original, which ignores its argument and always sets the option.
    @cxx
    @implementation
    func setAllowAutofill(_ value: Bool) {
        m_options.add(WebKit.ContentWorldOptionSet(.AllowAutofill))
    }

    @cxx
    @implementation
    func allowElementUserInfo() -> Bool {
        m_options.contains(.AllowElementUserInfo)
    }

    // This replicates the C++ original, which ignores its argument and always sets the option.
    @cxx
    @implementation
    func setAllowElementUserInfo(_ value: Bool) {
        m_options.add(WebKit.ContentWorldOptionSet(.AllowElementUserInfo))
    }

    @cxx
    @implementation
    func disableLegacyBuiltinOverrides() -> Bool {
        m_options.contains(.DisableLegacyBuiltinOverrides)
    }

    // This replicates the C++ original, which ignores its argument and always sets the option.
    @cxx
    @implementation
    func setDisableLegacyBuiltinOverrides(_ value: Bool) {
        m_options.add(WebKit.ContentWorldOptionSet(.DisableLegacyBuiltinOverrides))
    }

    @cxx
    @implementation
    func allowJSHandleCreation() -> Bool {
        m_options.contains(.AllowJSHandleCreation)
    }

    @cxx
    @implementation
    func setAllowJSHandleCreation() {
        m_options.add(WebKit.ContentWorldOptionSet(.AllowJSHandleCreation))
    }

    @cxx
    @implementation
    func allowNodeSnapshotCreation() -> Bool {
        m_options.contains(.AllowNodeSnapshotCreation)
    }

    @cxx
    @implementation
    func setAllowNodeSnapshotCreation() {
        m_options.add(WebKit.ContentWorldOptionSet(.AllowNodeSnapshotCreation))
    }
}
