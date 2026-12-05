/*
 * Copyright (C) 2014, 2015 Apple Inc. All rights reserved.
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

#if ENABLE(CONTENT_EXTENSIONS)

#include <WebCore/ContentExtensionActions.h>
#include <WebCore/ResourceLoadInfo.h>

namespace WebCore::ContentExtensions {

// An action of a content rule list, and one read back from a compiled rule list's serialized actions.
struct Action {
    Action(ActionData&& data)
        : m_data(WTF::move(data)) { }

    friend bool operator==(const Action&, const Action&) = default;

    const ActionData& data() const LIFETIME_BOUND { return m_data; }

    WEBCORE_EXPORT Action isolatedCopy() const &;
    WEBCORE_EXPORT Action isolatedCopy() &&;

private:
    ActionData m_data;
};

struct DeserializedAction : public Action {
    uint32_t actionID() const { return m_actionID; }

    // FIXME: (rdar://155050719) Build the action's Variant in Swift when Swift can make a C++ sum type's alternative.
    static DeserializedAction makeBlockLoad(uint32_t actionID) { return { actionID, BlockLoadAction { } }; }
    static DeserializedAction makeBlockCookies(uint32_t actionID) { return { actionID, BlockCookiesAction { } }; }
    static DeserializedAction makeCSSDisplayNoneSelector(uint32_t actionID, String selector) { return { actionID, CSSDisplayNoneSelectorAction { { WTF::move(selector) } } }; }
    static DeserializedAction makeNotify(uint32_t actionID, String notification) { return { actionID, NotifyAction { { WTF::move(notification) } } }; }
    static DeserializedAction makeIgnorePreviousRules(uint32_t actionID) { return { actionID, IgnorePreviousRulesAction { } }; }
    static DeserializedAction makeIgnoreFollowingRules(uint32_t actionID) { return { actionID, IgnoreFollowingRulesAction { } }; }
    static DeserializedAction makeMakeHTTPS(uint32_t actionID) { return { actionID, MakeHTTPSAction { } }; }
    static DeserializedAction makeModifyHeaders(uint32_t actionID, ModifyHeadersAction action) { return { actionID, WTF::move(action) }; }
    static DeserializedAction makeRedirect(uint32_t actionID, RedirectAction action) { return { actionID, WTF::move(action) }; }
    static DeserializedAction makeReportIdentifier(uint32_t actionID, String rulesetIdentifier, double identifier) { return { actionID, ReportIdentifierAction { WTF::move(rulesetIdentifier), identifier } }; }

private:
    DeserializedAction(uint32_t actionID, ActionData&& data)
        : Action(WTF::move(data))
        , m_actionID(actionID) { }

    const uint32_t m_actionID;
};

using DeserializedActions = Vector<DeserializedAction>;

} // namespace WebCore::ContentExtensions

#endif // ENABLE(CONTENT_EXTENSIONS)
