/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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

#include "config.h"
#include "ContentExtensionActions.h"

#if ENABLE(CONTENT_EXTENSIONS)

#include <wtf/CrossThreadCopier.h>
#include <wtf/StdLibExtras.h>

namespace WebCore::ContentExtensions {

ModifyHeadersAction ModifyHeadersAction::isolatedCopy() const &
{
    return { crossThreadCopy(requestHeaders), crossThreadCopy(responseHeaders), crossThreadCopy(priority) };
}

ModifyHeadersAction ModifyHeadersAction::isolatedCopy() &&
{
    return { crossThreadCopy(WTF::move(requestHeaders)), crossThreadCopy(WTF::move(responseHeaders)), crossThreadCopy(priority) };
}

auto ModifyHeadersAction::ModifyHeaderInfo::isolatedCopy() const & -> ModifyHeaderInfo
{
    return { crossThreadCopy(operation) };
}

auto ModifyHeadersAction::ModifyHeaderInfo::isolatedCopy() && -> ModifyHeaderInfo
{
    return { crossThreadCopy(WTF::move(operation)) };
}

RedirectAction::RedirectAction(ActionVariant&& action, uint32_t priority)
    : hashTableType(HashTableType::Full)
    , action(WTF::move(action))
    , priority(priority)
{
}

RedirectAction RedirectAction::makeExtensionPath(String extensionPath, uint32_t priority)
{
    return { ExtensionPathAction { WTF::move(extensionPath) }, priority };
}

RedirectAction RedirectAction::makeRegexSubstitution(String regexSubstitution, String regexFilter, uint32_t priority)
{
    return { RegexSubstitutionAction { WTF::move(regexSubstitution), WTF::move(regexFilter) }, priority };
}

RedirectAction RedirectAction::makeURLTransform(URLTransformAction transform, uint32_t priority)
{
    return { WTF::move(transform), priority };
}

RedirectAction RedirectAction::makeURL(String url, uint32_t priority)
{
    return { URLAction { WTF::move(url) }, priority };
}

RedirectAction RedirectAction::isolatedCopy() const &
{
    return { crossThreadCopy(action), priority };
}

RedirectAction RedirectAction::isolatedCopy() &&
{
    return { crossThreadCopy(WTF::move(action)), priority };
}

auto RedirectAction::kind() const -> Kind
{
    return static_cast<Kind>(action.index());
}

String RedirectAction::extensionPathOrURL() const
{
    return WTF::switchOn(action, [](const ExtensionPathAction& action) {
        return action.extensionPath;
    }, [](const URLAction& action) {
        return action.url;
    }, [](const auto&) {
        return String();
    });
}

auto RedirectAction::regexSubstitutionAction() const -> RegexSubstitutionAction
{
    return WTF::switchOn(action, [](const RegexSubstitutionAction& action) {
        return action;
    }, [](const auto&) {
        return RegexSubstitutionAction { };
    });
}

auto RedirectAction::urlTransformAction() const -> URLTransformAction
{
    return WTF::switchOn(action, [](const URLTransformAction& action) {
        return action;
    }, [](const auto&) {
        return URLTransformAction { };
    });
}

auto RedirectAction::URLTransformAction::isolatedCopy() const & -> URLTransformAction
{
    return { crossThreadCopy(fragment), crossThreadCopy(host), crossThreadCopy(password), crossThreadCopy(path), crossThreadCopy(port), crossThreadCopy(queryTransform),
        crossThreadCopy(scheme), crossThreadCopy(username) };
}

auto RedirectAction::URLTransformAction::isolatedCopy() && -> URLTransformAction
{
    return { crossThreadCopy(WTF::move(fragment)), crossThreadCopy(WTF::move(host)), crossThreadCopy(WTF::move(password)), crossThreadCopy(WTF::move(path)), crossThreadCopy(WTF::move(port)),
        crossThreadCopy(WTF::move(queryTransform)), crossThreadCopy(WTF::move(scheme)), crossThreadCopy(WTF::move(username)) };
}

auto RedirectAction::URLTransformAction::QueryTransform::isolatedCopy() const & -> QueryTransform
{
    return { crossThreadCopy(addOrReplaceParams), crossThreadCopy(removeParams) };
}

auto RedirectAction::URLTransformAction::QueryTransform::isolatedCopy() && -> QueryTransform
{
    return { crossThreadCopy(WTF::move(addOrReplaceParams)), crossThreadCopy(WTF::move(removeParams)) };
}

} // namespace WebCore::ContentExtensions

#endif // ENABLE(CONTENT_EXTENSIONS)
