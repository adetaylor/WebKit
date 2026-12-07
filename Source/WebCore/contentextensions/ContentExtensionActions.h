/*
 * Copyright (C) 2015-2021 Apple Inc. All rights reserved.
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

#include <wtf/Platform.h>

#if ENABLE(CONTENT_EXTENSIONS)

#include <wtf/Hasher.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

namespace WebCore::ContentExtensions {

using SerializedActionByte = uint8_t;

template<typename T> struct ActionWithoutMetadata {
    T isolatedCopy() const { return { }; }
    friend bool operator==(const ActionWithoutMetadata&, const ActionWithoutMetadata&) = default;
};

template<typename T> struct ActionWithStringMetadata {
    String string;
    T isolatedCopy() const & { return { { string.isolatedCopy() } }; }
    T isolatedCopy() && { return { { WTF::move(string).isolatedCopy() } }; }
    friend bool operator==(const ActionWithStringMetadata&, const ActionWithStringMetadata&) = default;
};

struct BlockLoadAction : public ActionWithoutMetadata<BlockLoadAction> { };
struct BlockCookiesAction : public ActionWithoutMetadata<BlockCookiesAction> { };
struct CSSDisplayNoneSelectorAction : public ActionWithStringMetadata<CSSDisplayNoneSelectorAction> { };
struct NotifyAction : public ActionWithStringMetadata<NotifyAction> { };
struct IgnorePreviousRulesAction : public ActionWithoutMetadata<IgnorePreviousRulesAction> { };
struct IgnoreFollowingRulesAction : public ActionWithoutMetadata<IgnoreFollowingRulesAction> { };
struct MakeHTTPSAction : public ActionWithoutMetadata<MakeHTTPSAction> { };

struct WEBCORE_EXPORT ModifyHeadersAction {
    enum class ModifyHeadersOperationType { Unknown, Append, Set, Remove };

    struct ModifyHeaderInfo {
        struct AppendOperation {
            String header;
            String value;

            AppendOperation isolatedCopy() const & { return { header.isolatedCopy(), value.isolatedCopy() }; }
            AppendOperation isolatedCopy() && { return { WTF::move(header).isolatedCopy(), WTF::move(value).isolatedCopy() }; }
            friend bool operator==(const AppendOperation&, const AppendOperation&) = default;
        };
        struct SetOperation {
            String header;
            String value;

            SetOperation isolatedCopy() const & { return { header.isolatedCopy(), value.isolatedCopy() }; }
            SetOperation isolatedCopy() && { return { WTF::move(header).isolatedCopy(), WTF::move(value).isolatedCopy() }; }
            friend bool operator==(const SetOperation&, const SetOperation&) = default;
        };
        struct RemoveOperation {
            String header;

            RemoveOperation isolatedCopy() const & { return { header.isolatedCopy() }; }
            RemoveOperation isolatedCopy() && { return { WTF::move(header).isolatedCopy() }; }
            friend bool operator==(const RemoveOperation&, const RemoveOperation&) = default;
        };
        using OperationVariant = Variant<AppendOperation, SetOperation, RemoveOperation>;
        OperationVariant operation;

        ModifyHeaderInfo isolatedCopy() const &;
        ModifyHeaderInfo isolatedCopy() &&;
        friend bool operator==(const ModifyHeaderInfo&, const ModifyHeaderInfo&) = default;

        // FIXME: (rdar://155050719) Read the operation's Variant in Swift when Swift can switch over a C++ sum type. The value is null for a RemoveOperation.
        ModifyHeadersOperationType operationType() const { return static_cast<ModifyHeadersOperationType>(operation.index() + 1); }
        String operationHeader() const { return WTF::switchOn(operation, [](const auto& operation) { return operation.header; }); }
        String operationValue() const { return WTF::switchOn(operation, [](const RemoveOperation&) { return String(); }, [](const auto& operation) { return operation.value; }); }

        // FIXME: (rdar://155050719) Build the operation's Variant in Swift when Swift can make a C++ sum type's alternative.
        static ModifyHeaderInfo makeAppend(String header, String value) { return { AppendOperation { WTF::move(header), WTF::move(value) } }; }
        static ModifyHeaderInfo makeSet(String header, String value) { return { SetOperation { WTF::move(header), WTF::move(value) } }; }
        static ModifyHeaderInfo makeRemove(String header) { return { RemoveOperation { WTF::move(header) } }; }
    };
    using ModifyHeaderInfos = Vector<ModifyHeaderInfo>;

    enum class HashTableType : uint8_t { Empty, Deleted, Full } hashTableType;
    Vector<ModifyHeaderInfo> requestHeaders;
    Vector<ModifyHeaderInfo> responseHeaders;
    uint32_t priority = 0;

    ModifyHeadersAction(Vector<ModifyHeaderInfo>&& requestHeaders, Vector<ModifyHeaderInfo>&& responseHeaders, uint32_t priority)
        : hashTableType(HashTableType::Full)
        , requestHeaders(WTF::move(requestHeaders))
        , responseHeaders(WTF::move(responseHeaders))
        , priority(priority) { }

    enum EmptyValueTag { EmptyValue };
    enum DeletedValueTag { DeletedValue };
    ModifyHeadersAction(EmptyValueTag) : hashTableType(HashTableType::Empty) { }
    ModifyHeadersAction(DeletedValueTag) : hashTableType(HashTableType::Deleted) { }
    bool isDeletedValue() const { return hashTableType == HashTableType::Deleted; }
    bool isEmptyValue() const { return hashTableType == HashTableType::Empty; }
    static constexpr bool safeToCompareToHashTableEmptyOrDeletedValue = true;

    ModifyHeadersAction isolatedCopy() const &;
    ModifyHeadersAction isolatedCopy() &&;
    friend bool operator==(const ModifyHeadersAction&, const ModifyHeadersAction&) = default;
};

struct WEBCORE_EXPORT RedirectAction {
    struct ExtensionPathAction {
        String extensionPath;

        ExtensionPathAction isolatedCopy() const & { return { extensionPath.isolatedCopy() }; }
        ExtensionPathAction isolatedCopy() && { return { WTF::move(extensionPath).isolatedCopy() }; }
        friend bool operator==(const ExtensionPathAction&, const ExtensionPathAction&) = default;
    };
    struct RegexSubstitutionAction {
        String regexSubstitution;
        String regexFilter;

        RegexSubstitutionAction isolatedCopy() const & { return { regexSubstitution.isolatedCopy(), regexFilter.isolatedCopy() }; }
        RegexSubstitutionAction isolatedCopy() && { return { WTF::move(regexSubstitution).isolatedCopy(), WTF::move(regexFilter).isolatedCopy() }; }
        friend bool operator==(const RegexSubstitutionAction&, const RegexSubstitutionAction&) = default;
    };
    struct URLTransformAction {
        struct QueryTransform {
            struct QueryKeyValue {
                String key;
                bool replaceOnly { false };
                String value;

                QueryKeyValue isolatedCopy() const & { return { key.isolatedCopy(), replaceOnly, value.isolatedCopy() }; }
                QueryKeyValue isolatedCopy() && { return { WTF::move(key).isolatedCopy(), replaceOnly, WTF::move(value).isolatedCopy() }; }
                friend bool operator==(const QueryKeyValue&, const QueryKeyValue&) = default;
            };

            Vector<QueryKeyValue> addOrReplaceParams;
            Vector<String> removeParams;

            QueryTransform isolatedCopy() const &;
            QueryTransform isolatedCopy() &&;
            friend bool operator==(const QueryTransform&, const QueryTransform&) = default;
        };

        String fragment;
        String host;
        String password;
        String path;
        std::optional<std::optional<uint16_t>> port;
        using QueryTransformVariant = Variant<String, QueryTransform>;
        QueryTransformVariant queryTransform;
        String scheme;
        String username;

        URLTransformAction isolatedCopy() const &;
        URLTransformAction isolatedCopy() &&;
        friend bool operator==(const URLTransformAction&, const URLTransformAction&) = default;

        // FIXME: (rdar://155050719) Read the query's Variant in Swift when Swift can switch over a C++ sum type. The
        // query string is null when the transform has none or has a query transform instead.
        bool hasQueryTransform() const { return WTF::holdsAlternative<QueryTransform>(queryTransform); }
        String replacementQuery() const { return WTF::switchOn(queryTransform, [](const String& query) { return query; }, [](const QueryTransform&) { return String(); }); }
        QueryTransform queryTransformValue() const { return WTF::switchOn(queryTransform, [](const QueryTransform& transform) { return transform; }, [](const String&) { return QueryTransform { }; }); }

        // FIXME: (rdar://155050719) Build the query's Variant in Swift when Swift can make a C++ sum type's alternative.
        void setQuery(String query) { queryTransform = WTF::move(query); }
        void setQueryTransform(QueryTransform transform) { queryTransform = WTF::move(transform); }
    };
    struct URLAction {
        String url;

        URLAction isolatedCopy() const & { return { url.isolatedCopy() }; }
        URLAction isolatedCopy() && { return { WTF::move(url).isolatedCopy() }; }
        friend bool operator==(const URLAction&, const URLAction&) = default;
    };

    enum class HashTableType : uint8_t { Empty, Deleted, Full } hashTableType;
    using ActionVariant = Variant<ExtensionPathAction, RegexSubstitutionAction, URLTransformAction, URLAction>;
    ActionVariant action;
    uint32_t priority { 0 };

    RedirectAction(ActionVariant&&, uint32_t priority = 0);

    // FIXME: (rdar://155050719) Build the action's Variant in Swift when Swift can make a C++ sum type's alternative.
    static RedirectAction makeExtensionPath(String extensionPath, uint32_t priority);
    static RedirectAction makeRegexSubstitution(String regexSubstitution, String regexFilter, uint32_t priority);
    static RedirectAction makeURLTransform(URLTransformAction, uint32_t priority);
    static RedirectAction makeURL(String url, uint32_t priority);

    enum EmptyValueTag { EmptyValue };
    enum DeletedValueTag { DeletedValue };
    RedirectAction(EmptyValueTag) : hashTableType(HashTableType::Empty) { }
    RedirectAction(DeletedValueTag) : hashTableType(HashTableType::Deleted) { }
    bool isDeletedValue() const { return hashTableType == HashTableType::Deleted; }
    bool isEmptyValue() const { return hashTableType == HashTableType::Empty; }
    static constexpr bool safeToCompareToHashTableEmptyOrDeletedValue = true;

    RedirectAction isolatedCopy() const &;
    RedirectAction isolatedCopy() &&;
    friend bool operator==(const RedirectAction&, const RedirectAction&) = default;

    // FIXME: (rdar://155050719) Read the action's Variant in Swift when Swift can switch over a C++ sum type.
    // For Swift, which cannot read a Variant's alternatives: the action's kind, and the alternative of each kind,
    // empty when the action is of another kind.
    enum class Kind : uint8_t { ExtensionPath, RegexSubstitution, URLTransform, URL };
    Kind kind() const;
    String extensionPathOrURL() const;
    RegexSubstitutionAction regexSubstitutionAction() const;
    URLTransformAction urlTransformAction() const;
};

struct ReportIdentifierAction : public ActionWithStringMetadata<ReportIdentifierAction> {
    double identifier;

    ReportIdentifierAction(String string)
    : ActionWithStringMetadata<ReportIdentifierAction> { { WTF::move(string) } }
    , identifier(0)
    {
    }

    ReportIdentifierAction(String string, double identifier)
    : ActionWithStringMetadata<ReportIdentifierAction> { { WTF::move(string) } }
    , identifier(identifier)
    {
    }

    ReportIdentifierAction isolatedCopy() const & { return { string.isolatedCopy(), identifier }; }
    ReportIdentifierAction isolatedCopy() && { return { WTF::move(string).isolatedCopy(), identifier }; }
    friend bool operator==(const ReportIdentifierAction&, const ReportIdentifierAction&) = default;
};

using ActionData = Variant<
    BlockLoadAction,
    BlockCookiesAction,
    CSSDisplayNoneSelectorAction,
    NotifyAction,
    IgnorePreviousRulesAction,
    IgnoreFollowingRulesAction,
    MakeHTTPSAction,
    ModifyHeadersAction,
    RedirectAction,
    ReportIdentifierAction
>;
// ContentExtensionsBackend.swift reads the index byte of each alternative after the first two.
static_assert(WTF::VariantSizeV<ActionData> == 10);

inline void add(Hasher& hasher, const ModifyHeadersAction::ModifyHeaderInfo::AppendOperation& operation)
{
    add(hasher, operation.header, operation.value);
}

inline void add(Hasher& hasher, const ModifyHeadersAction::ModifyHeaderInfo::SetOperation& operation)
{
    add(hasher, operation.header, operation.value);
}

inline void add(Hasher& hasher, const ModifyHeadersAction::ModifyHeaderInfo::RemoveOperation& operation)
{
    add(hasher, operation.header);
}

inline void add(Hasher& hasher, const ModifyHeadersAction::ModifyHeaderInfo& info)
{
    add(hasher, info.operation);
}

inline void add(Hasher& hasher, const RedirectAction::ExtensionPathAction& action)
{
    add(hasher, action.extensionPath);
}

inline void add(Hasher& hasher, const RedirectAction::RegexSubstitutionAction& action)
{
    add(hasher, action.regexSubstitution, action.regexFilter);
}

inline void add(Hasher& hasher, const RedirectAction::URLTransformAction::QueryTransform::QueryKeyValue& queryKeyValue)
{
    add(hasher, queryKeyValue.key, queryKeyValue.replaceOnly, queryKeyValue.value);
}

inline void add(Hasher& hasher, const RedirectAction::URLTransformAction::QueryTransform& transform)
{
    add(hasher, transform.addOrReplaceParams, transform.removeParams);
}

inline void add(Hasher& hasher, const RedirectAction::URLAction& action)
{
    add(hasher, action.url);
}

inline void add(Hasher& hasher, const RedirectAction::URLTransformAction& action)
{
    add(hasher, action.fragment, action.host, action.password, action.path, action.port, action.queryTransform, action.scheme, action.username);
}

inline void add(Hasher& hasher, const RedirectAction& action)
{
    add(hasher, action.action, action.priority);
}

inline void add(Hasher& hasher, const ModifyHeadersAction& action)
{
    add(hasher, action.requestHeaders, action.responseHeaders, action.priority);
}

} // namespace WebCore::ContentExtensions

namespace WTF {

template<> struct HashTraits<WebCore::ContentExtensions::RedirectAction> : public CustomHashTraits<WebCore::ContentExtensions::RedirectAction> { };
template<> struct HashTraits<WebCore::ContentExtensions::ModifyHeadersAction> : public CustomHashTraits<WebCore::ContentExtensions::ModifyHeadersAction> { };

} // namespace WTF

#endif // ENABLE(CONTENT_EXTENSIONS)
