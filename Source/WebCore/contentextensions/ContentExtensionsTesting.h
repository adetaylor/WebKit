/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include <WebCore/ContentExtensionsSwiftTypes.h>
#include <WebCore/ResourceLoadInfo.h>

// The compiler's stages, for TestWebKitAPI's tests of them, which cannot reach the Swift types that implement them.
// Each runs the stages it names the way compiling a rule list does and returns what the tests check, as values.

namespace WebCore::ContentExtensions {

class ContentRuleListCollection;

// Parses the patterns into one combined set of URL filters and divides it into NFAs of at most maxNFASize nodes each.
WEBCORE_EXPORT ParsedURLFiltersForTesting parseURLFiltersForTesting(URLFilterPatternVectorForTesting, uint64_t maxNFASize);

// Parses the patterns, which have to make one NFA, converts it to a DFA and minimizes the DFA.
WEBCORE_EXPORT DFALiveNodeCountsForTesting dfaLiveNodeCountsForTesting(StringVectorForTesting patterns);

// Makes one DFA of each set of patterns as dfaLiveNodeCountsForTesting does, unminimized, combines them as compiling a
// rule list combines small DFAs, and returns each combined DFA's live node count, in order.
WEBCORE_EXPORT Vector<SwiftUInt64> combinedDFALiveNodeCountsForTesting(PatternSetVectorForTesting, uint64_t minimumSize);

// Parses the patterns, converts each NFA of at most maxNFASize nodes they make to a DFA and compiles each DFA to
// bytecode, in order, concatenated.
WEBCORE_EXPORT DFABytecodeVector bytecodeForPatternsForTesting(URLFilterPatternVectorForTesting, uint64_t maxNFASize);

// The actions the bytecode matches for each URL and its resource flags, sorted, in the URLs' order. A test matching
// many URLs against one bytecode passes them in one call, since each call takes the bytecode by value.
WEBCORE_EXPORT ActionLocationsVectorForTesting interpretBytecodeForTesting(DFABytecodeVector, URLVectorForTesting);

// The action types the collection gives a load matched from the characters of its URL strings, as on another thread.
WEBCORE_EXPORT ContentRuleListActionTypes actionTypesForLoadFromURLCharactersForTesting(ContentRuleListCollection&, ResourceLoadInfo);

// Serializes the action as compiling a rule list does, without the byte naming its type, and reads it back.
WEBCORE_EXPORT ActionSerializationForTesting redirectActionSerializationForTesting(RedirectAction);
WEBCORE_EXPORT ActionSerializationForTesting modifyHeadersActionSerializationForTesting(ModifyHeadersAction);

} // namespace WebCore::ContentExtensions

#endif // ENABLE(CONTENT_EXTENSIONS)
