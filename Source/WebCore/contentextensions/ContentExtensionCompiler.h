/*
 * Copyright (C) 2015 Apple Inc. All rights reserved.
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

#include <WebCore/CompiledContentExtension.h>
#include <WebCore/ContentExtensionError.h>
#include <system_error>
#include <wtf/Forward.h>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>

namespace WebCore::ContentExtensions {

class ContentExtensionCompilationClient {
public:
    virtual ~ContentExtensionCompilationClient() = default;
    
    // Functions should be called in this order. All except writeActions and finalize can be called multiple times, though.
    virtual void writeSource(String&&) = 0;
    virtual void writeActions(Vector<SerializedActionByte>&&) = 0;
    virtual void writeURLFiltersBytecode(Vector<DFABytecode>&&) = 0;
    virtual void writeTopURLFiltersBytecode(Vector<DFABytecode>&&) = 0;
    virtual void writeFrameURLFiltersBytecode(Vector<DFABytecode>&&) = 0;
    virtual void finalize() = 0;
};

WEBCORE_EXPORT std::error_code compileRuleList(ContentExtensionCompilationClient&, String&& ruleJSON, Vector<ContentExtensionRule>&&);

// The sections of a compiled rule list, in the order a client is given them. When error is not None, the sections are empty.
struct CompiledContentRuleListParts {
    ContentExtensionError error { ContentExtensionError::None };
    String source;
    Vector<SerializedActionByte> actions;
    Vector<DFABytecode> urlFilters;
    Vector<DFABytecode> topURLFilters;
    Vector<DFABytecode> frameURLFilters;
};

// What checking a rule list on the main thread finds: the parse error, if any, and, when there is none, one byte per
// css-display-none selector, 1 if it is valid, in the order the parser meets them.
struct CheckedContentRuleList {
    ContentExtensionError error { ContentExtensionError::None };
    Vector<uint8_t> selectorIsValid;
};

// Compiles a rule list that contentExtensionsCheckRuleList found no error in, from the selector results it gave. Any thread.
WEBCORE_EXPORT CompiledContentRuleListParts compileCheckedContentRuleList(String ruleJSON, Vector<uint8_t> selectorIsValid);

// Parses and compiles a rule list that does not allow CSS selectors, so its css-display-none rules are skipped. Any thread.
WEBCORE_EXPORT CompiledContentRuleListParts compileContentRuleListWithoutSelectors(String ruleJSON);

} // namespace WebCore::ContentExtensions

// Parses a rule list that allows CSS selectors, checking each selector with the CSS parser. Main thread only.
// Declared outside any namespace: Swift imports a namespaced C++ function as a static member, and an unapplied
// reference to a main-actor static member can be passed to another thread as a sending argument.
WEBCORE_EXPORT SWIFT_MAIN_ACTOR WebCore::ContentExtensions::CheckedContentRuleList contentExtensionsCheckRuleList(String ruleJSON);

#endif // ENABLE(CONTENT_EXTENSIONS)
