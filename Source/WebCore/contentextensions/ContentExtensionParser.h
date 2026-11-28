/*
 * Copyright (C) 2014 Apple Inc. All rights reserved.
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

#include <span>
#include <system_error>
#include <wtf/Forward.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>

namespace WebCore {

struct CSSParserContext;

namespace ContentExtensions {

class ContentExtensionRule;

enum class CSSSelectorsAllowed : bool {
    No,
    Yes
};

// With CSSSelectorsAllowed::Yes this checks selectors with the CSS parser, so it runs on the main thread.
WEBCORE_EXPORT SWIFT_UNSAFE std::expected<Vector<ContentExtensionRule>, std::error_code> parseRuleList(const String&, CSSSelectorsAllowed);

// Both parse as parseRuleList(ruleJSON, CSSSelectorsAllowed::Yes) does. The first checks each css-display-none selector
// with the CSS parser, so it runs on the main thread, and appends one byte per selector, 1 if it is valid, in the order
// the parser meets them. The second reads each selector's validity from those bytes instead, so it runs on any thread.
SWIFT_UNSAFE std::expected<Vector<ContentExtensionRule>, std::error_code> parseRuleListCheckingSelectors(const String& ruleJSON, Vector<uint8_t>& selectorIsValid);
std::expected<Vector<ContentExtensionRule>, std::error_code> parseRuleListWithCheckedSelectors(const String& ruleJSON, std::span<const uint8_t> selectorIsValid);

CSSParserContext contentExtensionCSSParserContext();

} // namespace ContentExtensions
} // namespace WebCore

// Declared outside any namespace: Swift imports a namespaced C++ function as a static member, and an unapplied
// reference to a main-actor static member can be passed to another thread as a sending argument.
WEBCORE_EXPORT SWIFT_MAIN_ACTOR bool contentExtensionsIsValidCSSSelector(const String&);

#endif // ENABLE(CONTENT_EXTENSIONS)
