/*
 * Copyright (C) 2020 Apple Inc. All rights reserved.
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

#pragma once

#include "APIObject.h"
#include "ContentWorldData.h"
#include <wtf/WeakHashSet.h>
#include <wtf/WeakPtr.h>
#include <wtf/text/WTFString.h>

namespace WebKit {
class WebProcessProxy;
class WebUserContentControllerProxy;
}

namespace API {

class ContentWorld;
// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so it names these aliases.
using ContentWorldWeakPtr = WeakPtr<ContentWorld>;
using ContentWorldRefPtr = RefPtr<ContentWorld>;

class SWIFT_PRIVATE_FILEID("WebKit/APIContentWorld.swift") ContentWorld final : public API::ObjectImpl<API::Object::Type::ContentWorld>, public CanMakeWeakPtr<ContentWorld> {
public:
    NODELETE static WebKit::ContentWorldOptionSet defaultOptions();
    static ContentWorld* worldForIdentifier(WebKit::ContentWorldIdentifier);
    static Ref<ContentWorld> sharedWorldWithName(const WTF::String&, OptionSet<WebKit::ContentWorldOption> = defaultOptions() );
    static Ref<ContentWorld> createNamelessWorld(OptionSet<WebKit::ContentWorldOption>);
    static ContentWorld& pageContentWorldSingleton();
    static ContentWorld& defaultClientWorldSingleton();

    virtual ~ContentWorld();

    WebKit::ContentWorldIdentifier identifier() const { return m_identifier; }
    // FIXME: Swift cannot implement a member that returns a reference, so this returns the string by value.
    WTF::String name() const;
    // FIXME: Move this to Swift when WeakHashSet::add imports as safe.
    WebKit::ContentWorldData worldDataForProcess(WebKit::WebProcessProxy&) const;

    bool allowAccessToClosedShadowRoots() const;
    void setAllowAccessToClosedShadowRoots(bool value);

    bool allowAutofill() const;
    void setAllowAutofill(bool value);

    bool allowElementUserInfo() const;
    void setAllowElementUserInfo(bool value);

    bool disableLegacyBuiltinOverrides() const;
    void setDisableLegacyBuiltinOverrides(bool value);

    bool allowJSHandleCreation() const;
    void setAllowJSHandleCreation();

    bool allowNodeSnapshotCreation() const;
    void setAllowNodeSnapshotCreation();

    void addAssociatedUserContentControllerProxy(WebKit::WebUserContentControllerProxy&);

private:
    // The identifier and name registries live in Swift (APIContentWorld.swift). They hold weak references only,
    // and the destructor never touches them: a stale entry resolves to null.
    static void registerWorldWithIdentifier(uint64_t, ContentWorldWeakPtr);
    static void registerWorldWithName(WTF::String, ContentWorldWeakPtr);
    static ContentWorldRefPtr registeredWorldForIdentifier(uint64_t);
    static ContentWorldRefPtr registeredWorldWithName(WTF::String);

    explicit ContentWorld(const WTF::String&, OptionSet<WebKit::ContentWorldOption>);
    explicit ContentWorld(WebKit::ContentWorldIdentifier);

    const WebKit::ContentWorldIdentifier m_identifier;
    const WTF::String m_name;
    WebKit::ContentWorldOptionSet m_options;
    mutable WeakHashSet<WebKit::WebProcessProxy> m_processes;
};

} // namespace API

SPECIALIZE_TYPE_TRAITS_API_OBJECT(ContentWorld);
