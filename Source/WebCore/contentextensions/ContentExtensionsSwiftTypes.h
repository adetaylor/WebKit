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

#include <WebCore/ContentExtensionActions.h>
#include <WebCore/ContentExtensionRule.h>
#include <WebCore/DFABytecode.h>
#include <WebCore/HTTPHeaderMap.h>
#include <cstdlib>
#include <span>
#include <wtf/FileHandle.h>
#include <wtf/MappedFileData.h>
#include <wtf/RefCountable.h>
#include <wtf/URL.h>
#include <wtf/Vector.h>
#include <wtf/text/ParsingUtilities.h>
#include <wtf/text/WTFString.h>

// Types the content rule list compiler and matcher, which are in Swift, share with their C++ callers: names Swift can
// spell for the C++ templates they pass, and the values the testing interface returns.

namespace WebCore::ContentExtensions {

using DFABytecodeSpan = std::span<const DFABytecode>;
using DFABytecodeVector = Vector<DFABytecode>;
// uint64_t as the Swift sees it on every platform, for the templates the Swift and C++ pass each other: Swift imports
// uint64_t itself as UInt64, but a template's argument as the type uint64_t names, which on LP64 Linux is unsigned
// long, imported as UInt. On the Apple platforms uint64_t is this type.
using SwiftUInt64 = unsigned long long;
static_assert(sizeof(SwiftUInt64) == sizeof(uint64_t));
using ActionLocations = Vector<SwiftUInt64>;
// The indices of a load's actions in a list's serialized actions: its action locations without their flags.
using ActionIndices = Vector<uint32_t>;

// The actions a rule list applies to a load, in the order they apply, once IgnoreFollowingRules and
// IgnorePreviousRules have applied, and whether an IgnorePreviousRules action did.
struct OrderedActions {
    DeserializedActions actions;
    bool sawIgnorePreviousRules { false };
};

// What the actions every rule list applies to a load decide when only their types are read.
struct ContentRuleListActionTypes {
    bool blocksLoad { false };
    bool blocksCookies { false };
    bool makesHTTPS { false };
};

// A rule list a load is matched against: its index in the collection's order, whether the loader allows its
// modify-headers and redirect actions for the load's URL, and the index of the first list with the same extension
// base URL.
struct ContentRuleListLoadInput {
    size_t index { 0 };
    bool allowsActiveActions { false };
    uint32_t extensionBaseURLGroup { 0 };
};

using ContentRuleListLoadInputs = Vector<ContentRuleListLoadInput>;

// What the actions of a load's rule lists decide. Each effect is an action the caller applies, in order: a
// display-none selector or a matched-rule report, a list's notification, or a modify-headers or redirect action
// the load takes. Noncopyable in Swift, which never copies it: newer compilers otherwise emit its copy assignment
// without the standard library functions that copy assignment calls.
struct ContentRuleListLoadDecision {
    struct Result {
        bool blockedLoad { false };
        bool madeHTTPS { false };
        bool blockedCookies { false };
        bool modifiedHeaders { false };
        bool redirected { false };
        bool sawIgnorePreviousRules { false };
    };

    enum class EffectType : uint8_t { DisplayNoneSelector, ReportIdentifier, Notification, ModifyHeaders, Redirect };
    struct Effect {
        EffectType type;
        uint32_t result;
        DeserializedAction action;
    };

    Vector<Result> results;
    Vector<Effect> effects;
    bool blockedLoad { false };
    bool madeHTTPS { false };
    bool blockedCookies { false };
    bool hasNotifications { false };
    bool redirected { false };
} SWIFT_NONCOPYABLE;

// A load's modify-headers actions, highest priority first, and its redirect actions with their lists' extension
// base URLs, in the order they apply.
using ModifyHeadersActions = Vector<ModifyHeadersAction>;
using RedirectActionsWithBaseURLs = Vector<std::pair<RedirectAction, URL>>;

// What a load's modify-headers and redirect actions do to its request, for the caller to apply in order: each header
// set to its value or removed, then the request's URL after each redirect action.
struct ContentRuleListRequestRewrite {
    struct HeaderEdit {
        String name;
        String value;
        bool remove { false };
    };

    Vector<HeaderEdit> headerEdits;
    Vector<URL> redirectedURLs;
};

// A rule list's global display-none style sheet's selectors, joined with commas, and the universal actions left once
// the style sheet applies the rest.
struct GlobalDisplayNoneSelectors {
    String selectors;
    Vector<SwiftUInt64> remainingUniversalActions;
};

// A bytecode vector built by one bulk copy. Swift gets a Span overload of add (noescape) only on a function whose
// signature has no Vector, so the vector is a member. Swift callers pass no empty Span (an empty Span() traps at a
// std::span).
// FIXME: Append a Span to the Vector from Swift when a function whose signature has a Vector gets a Span overload.
struct DFABytecodeSink {
    void add([[clang::noescape]] std::span<const DFABytecode> span) { bytecode.append(span); }
    DFABytecodeVector take() { return std::exchange(bytecode, { }); }
    DFABytecodeVector bytecode;
};

// What parsing a URL filter finds.
enum class URLFilterParseStatus : uint8_t {
    Ok,
    MatchesEverything,
    NonASCII,
    UnsupportedCharacterClass,
    BackReference,
    ForwardReference,
    MisplacedStartOfLine,
    WordBoundary,
    AtomCharacter,
    Group,
    Disjunction,
    MisplacedEndOfLine,
    EmptyPattern,
    YarrError,
    InvalidQuantifier,
};

// The URL a redirect action's "url" names, as the C++ parser reads it. Swift cannot pass URL's default text encoding
// pointer, so it calls this instead.
inline URL redirectURLFromString(const String& string) { return URL { string }; }

// Whether TMPDIR names the folder. Swift reads getenv's C string only with unsafe.
// FIXME: Read TMPDIR in Swift when Swift can read a C string without unsafe.
inline bool temporaryDirectoryEnvironmentVariableEquals(const String& folder)
{
    auto* value = getenv("TMPDIR");
    return value && String::fromUTF8(value) == folder;
}

// Writes one of a serialized NFA's arrays to its file; false when a write fails. Swift callers pass no empty Span (an
// empty Span() traps at a std::span).
// FIXME: Pass a Span to FileHandle::write from Swift when a std::span parameter that is not noescape takes one.
template<typename T> bool writeAllToSerializedNFAFile(FileSystem::FileHandle& handle, std::span<const T> array)
{
    for (auto bytes = asBytes(array); !bytes.empty();) {
        auto written = handle.write(bytes);
        if (!written)
            return false;
        skip(bytes, *written);
    }
    return true;
}

inline bool writeSerializedNFAWords(FileSystem::FileHandle& handle, [[clang::noescape]] std::span<const uint32_t> words)
{
    return writeAllToSerializedNFAFile(handle, words);
}

inline bool writeSerializedNFAActions(FileSystem::FileHandle& handle, [[clang::noescape]] std::span<const SwiftUInt64> actions)
{
    return writeAllToSerializedNFAFile(handle, actions);
}

// A serialized NFA's file, mapped through the descriptor it was written through. Swift cannot take the optional
// FileHandle::map returns, nor the mapping itself, so it holds the mapping through this value and reads it as a span.
// FIXME: Map the file from Swift when Swift can take a std::optional of a move-only C++ type.
class SerializedNFAMapping {
public:
    // Maps the open file privately; null where FileHandle::map fails.
    explicit SerializedNFAMapping(FileSystem::FileHandle& handle)
    {
        if (auto mapping = handle.map(FileSystem::MappedFileMode::Private))
            m_mapping = WTF::RefCountable<FileSystem::MappedFileData>::create(WTF::move(*mapping));
    }

    bool isNull() const { return !m_mapping; }
    std::span<const uint8_t> span() const LIFETIME_BOUND { return m_mapping ? (**m_mapping).span() : std::span<const uint8_t> { }; }

private:
    RefPtr<WTF::RefCountable<FileSystem::MappedFileData>> m_mapping;
};

// One URL filter for the testing interface, as the compiler adds a rule's URL filter.
struct URLFilterPatternForTesting {
    String pattern;
    bool isCaseSensitive { false };
    uint64_t patternID { 0 };
};
using URLFilterPatternVectorForTesting = Vector<URLFilterPatternForTesting>;
using StringVectorForTesting = Vector<String>;
using PatternSetVectorForTesting = Vector<StringVectorForTesting>;

// FIXME: (rdar://170854276) Swift cannot name a class template specialization, so this alias names the one the
// rule list's string column needs.
using RuleListStringVector = Vector<String>;

// One URL the testing interface's interpreter matches, with its resource flags (ResourceLoadInfo.h's ResourceFlags).
struct URLForTesting {
    String url;
    uint32_t resourceFlags { 0 };
};
using URLVectorForTesting = Vector<URLForTesting>;
using ActionLocationsVectorForTesting = Vector<ActionLocations>;

// The filters parsed into one combined set: each pattern's parse status, in order, and the node count of each NFA the
// set divides into, in the order the compiler makes them.
struct ParsedURLFiltersForTesting {
    Vector<URLFilterParseStatus> statuses;
    Vector<SwiftUInt64> nfaNodeCounts;
};

// A DFA's live node count before and after minimization.
struct DFALiveNodeCountsForTesting {
    uint64_t beforeMinimization { 0 };
    uint64_t afterMinimization { 0 };
};

// The length of an action's serialized form, and whether reading that form back gives the same action.
struct ActionSerializationForTesting {
    uint64_t serializedLength { 0 };
    bool roundTrips { false };
};

} // namespace WebCore::ContentExtensions

#endif // ENABLE(CONTENT_EXTENSIONS)
