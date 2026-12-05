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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import WebCore_Private.Core.ContentExtensionsTesting
internal import WebCore_Private.Core.ContentRuleListCollection
internal import WebCore_Private.Core.ResourceLoadInfo
internal import wtf

// The compiler's stages for TestWebKitAPI, each run as compiling a rule list runs it (ContentExtensionsTesting.h).

extension WebCore.ContentExtensions {
    /// Parses the patterns into one combined set of URL filters and divides it into NFAs of at most `maxNFASize` nodes.
    @cxx
    @implementation
    public static func parseURLFiltersForTesting(
        _ patterns: WebCore.ContentExtensions.URLFilterPatternVectorForTesting,
        _ maxNFASize: UInt64
    ) -> WebCore.ContentExtensions.ParsedURLFiltersForTesting {
        var parsed = WebCore.ContentExtensions.ParsedURLFiltersForTesting()
        var filters = ContentRuleListTestingStages.combinedURLFilters(patterns) { status in
            parsed.statuses.append(consuming: status)
        }
        _ = filters.processNFAs(maxNFASize: Int(clamping: maxNFASize)) { nfa, _ in
            parsed.nfaNodeCounts.append(consuming: UInt64(nfa.nodeCount))
            return true
        }
        return parsed
    }

    /// Parses the patterns, which have to make one NFA, converts it to a DFA and minimizes the DFA.
    @cxx
    @implementation
    public static func dfaLiveNodeCountsForTesting(
        _ patterns: WebCore.ContentExtensions.StringVectorForTesting
    ) -> WebCore.ContentExtensions.DFALiveNodeCountsForTesting {
        var dfa = ContentRuleListTestingStages.singleDFA(patterns)
        var counts = WebCore.ContentExtensions.DFALiveNodeCountsForTesting()
        counts.beforeMinimization = UInt64(dfa.graphSize)
        dfa.minimize()
        counts.afterMinimization = UInt64(dfa.graphSize)
        return counts
    }

    /// Makes one DFA of each set of patterns as dfaLiveNodeCountsForTesting does, unminimized, combines them as the
    /// compiler combines small DFAs, and gives each combined DFA's live node count, in order (a `Vector<uint64_t>`,
    /// which Swift names by the one alias it has).
    @cxx
    @implementation
    public static func combinedDFALiveNodeCountsForTesting(
        _ patternSets: WebCore.ContentExtensions.PatternSetVectorForTesting,
        _ minimumSize: UInt64
    ) -> WebCore.ContentExtensions.ActionLocations {
        var counts = WebCore.ContentExtensions.ActionLocations()
        for count in ContentRuleListTestingStages.combinedDFALiveNodeCounts(patternSets, minimumSize: Int(clamping: minimumSize)) {
            counts.append(consuming: count)
        }
        return counts
    }

    /// Parses the patterns, converts each NFA of at most `maxNFASize` nodes they make to a DFA and compiles each DFA to
    /// bytecode, in order, concatenated.
    @cxx
    @implementation
    public static func bytecodeForPatternsForTesting(
        _ patterns: WebCore.ContentExtensions.URLFilterPatternVectorForTesting,
        _ maxNFASize: UInt64
    ) -> WebCore.ContentExtensions.DFABytecodeVector {
        ContentRuleListTestingStages.bytecode(patterns, maxNFASize: Int(clamping: maxNFASize))
    }

    /// The actions the bytecode matches for each URL and its resource flags, sorted, in the URLs' order.
    @cxx
    @implementation
    public static func interpretBytecodeForTesting(
        _ bytecode: WebCore.ContentExtensions.DFABytecodeVector,
        _ urls: WebCore.ContentExtensions.URLVectorForTesting
    ) -> WebCore.ContentExtensions.ActionLocationsVectorForTesting {
        ContentRuleListTestingStages.matchedActions(bytecode, urls)
    }

    /// The action types `collection` gives the load `info` describes, matched from the characters of its URL strings
    /// and its resource flags as a load description sent to another thread carries them.
    @cxx
    @implementation
    public static func actionTypesForLoadFromURLCharactersForTesting(
        _ collection: WebCore.ContentExtensions.ContentRuleListCollection,
        _ info: WebCore.ContentExtensions.ResourceLoadInfo
    ) -> WebCore.ContentExtensions.ContentRuleListActionTypes {
        let load = ContentRuleListLoadInfo(
            info,
            resourceURL: info.resourceURL.stringValue(),
            mainDocumentURL: info.mainDocumentURL.stringValue(),
            frameURL: info.frameURL.stringValue()
        )
        let matchesURL = info.resourceURL.isValid() && !info.resourceURL.protocolIsData()
        return collection.actionTypesForLoad(
            url: matchesURL ? load.resourceURL : nil,
            mainDocumentURL: load.mainDocumentURL,
            frameURL: load.frameURL,
            resourceFlags: load.resourceFlags
        )
    }

    /// The length of the redirect action's serialized form, as compiling a rule list writes it after the byte naming
    /// the action's type, and whether reading that form back gives the same action.
    @cxx
    @implementation
    public static func redirectActionSerializationForTesting(
        _ action: WebCore.ContentExtensions.RedirectAction
    ) -> WebCore.ContentExtensions.ActionSerializationForTesting {
        let redirect = ContentRuleListAction.Redirect(action)
        var serialized = ByteVector()
        redirect.serialize(into: &serialized)
        return ContentRuleListTestingStages.serialization(
            serialized,
            roundTrips: ContentRuleListAction.Redirect(serialized.span) == redirect
        )
    }

    /// The length of the modify-headers action's serialized form, as compiling a rule list writes it after the byte
    /// naming the action's type, and whether reading that form back gives the same action.
    @cxx
    @implementation
    public static func modifyHeadersActionSerializationForTesting(
        _ action: WebCore.ContentExtensions.ModifyHeadersAction
    ) -> WebCore.ContentExtensions.ActionSerializationForTesting {
        let modifyHeaders = ContentRuleListAction.ModifyHeaders(action)
        var serialized = ByteVector()
        modifyHeaders.serialize(into: &serialized)
        return ContentRuleListTestingStages.serialization(
            serialized,
            roundTrips: ContentRuleListAction.ModifyHeaders(serialized.span) == modifyHeaders
        )
    }
}

/// The stages the testing interface runs, outside the C++ namespace's extension so their names are the Swift types'.
private enum ContentRuleListTestingStages {
    /// What a serialization test checks of `serialized`, the form of one action without its type byte.
    static func serialization(
        _ serialized: borrowing ByteVector,
        roundTrips: Bool
    ) -> WebCore.ContentExtensions.ActionSerializationForTesting {
        var result = WebCore.ContentExtensions.ActionSerializationForTesting()
        result.serializedLength = UInt64(serialized.count)
        result.roundTrips = roundTrips
        return result
    }
    /// One DFA of each set of patterns, unminimized, combined as the compiler combines small DFAs: each combined DFA's
    /// live node count, in order.
    static func combinedDFALiveNodeCounts(
        _ patternSets: borrowing WebCore.ContentExtensions.PatternSetVectorForTesting,
        minimumSize: Int
    ) -> [UInt64] {
        var combiner = DFACombiner()
        for index in 0..<patternSets.size() {
            combiner.addDFA(singleDFA(patternSets[index]))
        }
        var counts: [UInt64] = []
        combiner.combineDFAs(minimumSize: minimumSize) { dfa in
            counts.append(UInt64(dfa.graphSize))
        }
        return counts
    }

    /// The bytecode of each DFA the patterns make, in order, concatenated.
    static func bytecode(
        _ patterns: borrowing WebCore.ContentExtensions.URLFilterPatternVectorForTesting,
        maxNFASize: Int
    ) -> WebCore.ContentExtensions.DFABytecodeVector {
        var filters = combinedURLFilters(patterns) { _ in }
        var bytecode = ByteVector()
        var nodeBytecode: [UInt8] = []
        forEachDFA(&filters, maxNFASize: maxNFASize) { dfa in
            DFABytecodeCompiler.compile(dfa, into: &bytecode, nodeBytecode: &nodeBytecode)
        }
        return bytecode.take()
    }

    /// The actions the bytecode matches for each URL and its resource flags, sorted, in the URLs' order.
    ///
    /// The bytecode is read in place: a vector's span is a view of its buffer only where the vector is borrowed.
    static func matchedActions(
        _ bytecode: borrowing WebCore.ContentExtensions.DFABytecodeVector,
        _ urls: borrowing WebCore.ContentExtensions.URLVectorForTesting
    ) -> WebCore.ContentExtensions.ActionLocationsVectorForTesting {
        let bytes: Span<UInt8> = bytecode.span()
        var matched = WebCore.ContentExtensions.ActionLocationsVectorForTesting()
        for index in 0..<urls.size() {
            let url = urls[index]
            var interpreter = DFABytecodeInterpreter()
            var locations = WebCore.ContentExtensions.ActionLocations()
            for action in interpreter.interpret(bytes, url: url.url.urlCharacters ?? .latin1([]), flags: url.resourceFlags).sorted() {
                locations.append(consuming: action)
            }
            matched.append(consuming: locations)
        }
        return matched
    }

    /// The patterns added to one combined set as the compiler adds a rule's URL filter, passing each one's status.
    ///
    /// A pattern that fails to parse adds nothing, except the terms sunk before a last term that failed to sink.
    static func combinedURLFilters(
        _ patterns: borrowing WebCore.ContentExtensions.URLFilterPatternVectorForTesting,
        status: (WebCore.ContentExtensions.URLFilterParseStatus) -> Void
    ) -> CombinedURLFilters {
        var filters = CombinedURLFilters()
        var parsed = URLFilterPattern()
        for index in 0..<patterns.size() {
            let pattern = patterns[index]
            let codeUnits = ContentRuleListString(pattern.pattern).codeUnits
            do throws(URLFilterParseError) {
                switch try parsed.parse(codeUnits, isCaseSensitive: pattern.isCaseSensitive) {
                case .terms:
                    filters.addPattern(actionID: pattern.patternID, pattern: parsed)
                    status(.Ok)
                case .everyURL:
                    status(.MatchesEverything)
                }
            } catch {
                if error.keepsSunkTerms {
                    filters.addPattern(actionID: pattern.patternID, pattern: parsed)
                }
                status(error.status)
            }
        }
        return filters
    }

    /// The DFA of the one NFA the patterns make, case-insensitive with action 0, unminimized.
    ///
    /// A pattern that fails to parse adds nothing, except the terms sunk before a last term that failed to sink.
    static func singleDFA(_ patterns: borrowing WebCore.ContentExtensions.StringVectorForTesting) -> DFA {
        var filters = CombinedURLFilters()
        var parsed = URLFilterPattern()
        for index in 0..<patterns.size() {
            let pattern = ContentRuleListString(patterns[index])
            let addsTerms: Bool
            do throws(URLFilterParseError) {
                addsTerms = try parsed.parse(pattern.codeUnits, isCaseSensitive: false) == .terms
            } catch {
                addsTerms = error.keepsSunkTerms
            }
            if addsTerms {
                filters.addPattern(actionID: 0, pattern: parsed)
            }
        }
        var converted: DFA?
        var count = 0
        forEachDFA(&filters, maxNFASize: .max) { dfa in
            count += 1
            converted = consume dfa
        }
        precondition(count == 1, "The patterns have to make one NFA.")
        guard let dfa = converted.take() else {
            preconditionFailure("The patterns have to make one NFA.")
        }
        return dfa
    }

    /// Passes the DFA of each NFA the combined set divides into, unminimized, in order.
    static func forEachDFA(_ filters: inout CombinedURLFilters, maxNFASize: Int, body: (consuming DFA) -> Void) {
        var folder = TemporaryNFAFolder()
        var conversionScratch = NFAToDFA.Scratch()
        let converted = filters.processNFAs(maxNFASize: maxNFASize) { nfa, spareTables in
            guard let dfa = NFAToDFA.convert(consume nfa, folder: &folder, scratch: &conversionScratch, spareTables: &spareTables) else {
                return false
            }
            body(dfa)
            return true
        }
        precondition(converted, "A testing NFA could not be serialized.")
    }
}

// MARK: The actions a serialization test builds in C++

extension ContentRuleListAction.Redirect {
    /// The redirect action `action` is.
    fileprivate init(_ action: WebCore.ContentExtensions.RedirectAction) {
        let target: Target
        switch action.kind() {
        case .ExtensionPath:
            target = .extensionPath(ContentRuleListString(action.extensionPathOrURL()))
        case .RegexSubstitution:
            let substitution = action.regexSubstitutionAction()
            target = .regexSubstitution(
                substitution: ContentRuleListString(substitution.regexSubstitution),
                regexFilter: ContentRuleListString(substitution.regexFilter)
            )
        case .URLTransform:
            target = .urlTransform(URLTransform(action.urlTransformAction()))
        case .URL:
            target = .url(ContentRuleListString(action.extensionPathOrURL()))
        @unknown default:
            preconditionFailure()
        }
        self.init(target: target, priority: action.priority)
    }
}

extension ContentRuleListAction.Redirect.URLTransform {
    /// The URL transform `transform` is; a null part is one it leaves as it is.
    fileprivate init(_ transform: WebCore.ContentExtensions.RedirectAction.URLTransformAction) {
        func part(_ string: WTF.String) -> ContentRuleListString? {
            string.isNull() ? nil : ContentRuleListString(string)
        }
        self.init()
        fragment = part(transform.fragment)
        host = part(transform.host)
        password = part(transform.password)
        path = part(transform.path)
        port = Optional(fromCxx: transform.port).map { Optional(fromCxx: $0).map(PortChange.set) ?? PortChange.remove }
        if transform.hasQueryTransform() {
            query = .transform(ContentRuleListAction.Redirect.QueryTransform(transform.queryTransformValue()))
        } else {
            query = part(transform.replacementQuery()).map { .string($0) }
        }
        scheme = part(transform.scheme)
        username = part(transform.username)
    }
}

extension ContentRuleListAction.Redirect.QueryTransform {
    /// The query transform `transform` is.
    fileprivate init(_ transform: WebCore.ContentExtensions.RedirectAction.URLTransformAction.QueryTransform) {
        self.init()
        let addOrReplaceParams = transform.addOrReplaceParams
        for index in 0..<Int(addOrReplaceParams.size()) {
            let parameter = addOrReplaceParams[index]
            addOrReplaceParameters.append(
                KeyValue(
                    key: ContentRuleListString(parameter.key),
                    replaceOnly: parameter.replaceOnly,
                    value: ContentRuleListString(parameter.value)
                )
            )
        }
        let removeParams = transform.removeParams
        for index in 0..<Int(removeParams.size()) {
            removeParameters.append(ContentRuleListString(removeParams[index]))
        }
    }
}

extension ContentRuleListAction.ModifyHeaders {
    /// The modify-headers action `action` is.
    fileprivate init(_ action: WebCore.ContentExtensions.ModifyHeadersAction) {
        var requestOperations: [Operation] = []
        let requestHeaders = action.requestHeaders
        for index in 0..<Int(requestHeaders.size()) {
            requestOperations.append(Operation(requestHeaders[index]))
        }
        var responseOperations: [Operation] = []
        let responseHeaders = action.responseHeaders
        for index in 0..<Int(responseHeaders.size()) {
            responseOperations.append(Operation(responseHeaders[index]))
        }
        self.init(requestHeaders: requestOperations, responseHeaders: responseOperations, priority: action.priority)
    }
}

extension ContentRuleListAction.ModifyHeaders.Operation {
    /// The header operation `info` is.
    fileprivate init(_ info: WebCore.ContentExtensions.ModifyHeadersAction.ModifyHeaderInfo) {
        let header = ContentRuleListString(info.operationHeader())
        switch info.operationType() {
        case .Append:
            self = .append(header: header, value: ContentRuleListString(info.operationValue()))
        case .Set:
            self = .set(header: header, value: ContentRuleListString(info.operationValue()))
        case .Remove:
            self = .remove(header: header)
        case .Unknown:
            preconditionFailure()
        @unknown default:
            preconditionFailure()
        }
    }
}
