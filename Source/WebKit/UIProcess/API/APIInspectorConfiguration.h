/*
 * Copyright (C) 2020-2021 Apple Inc. All rights reserved.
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
#include <wtf/RefPtr.h>
#include <wtf/text/WTFString.h>

namespace WebKit {
class WebProcessPool;
class WebURLSchemeHandler;
}

namespace API {

using URLSchemeHandlerPair = std::pair<Ref<WebKit::WebURLSchemeHandler>, WTF::String>;

// FIXME: (rdar://170854276) Swift cannot spell a Ref or RefPtr of a class, so it names these aliases.
using URLSchemeHandlerRef = Ref<WebKit::WebURLSchemeHandler>;
using ProcessPoolRefPtr = RefPtr<WebKit::WebProcessPool>;

class SWIFT_PRIVATE_FILEID("WebKit/APIInspectorConfiguration.swift") InspectorConfiguration final : public API::ObjectImpl<Object::Type::InspectorConfiguration> {
public:
    static Ref<InspectorConfiguration> create();

    InspectorConfiguration() = default;
    virtual ~InspectorConfiguration();

    // FIXME: (rdar://192229333) Swift cannot implement a member that takes an rvalue or a const reference, so these take their arguments by value.
    void addURLSchemeHandler(URLSchemeHandlerRef, WTF::String urlScheme);
    const Vector<URLSchemeHandlerPair>& urlSchemeHandlers() LIFETIME_BOUND { return m_customURLSchemes; }
    
    NODELETE WebKit::WebProcessPool* processPool();
    void setProcessPool(ProcessPoolRefPtr);

private:
    Vector<URLSchemeHandlerPair> m_customURLSchemes;
    RefPtr<WebKit::WebProcessPool> m_processPool;
};

} // namespace API

SPECIALIZE_TYPE_TRAITS_API_OBJECT(InspectorConfiguration);
