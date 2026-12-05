// Copyright (C) 2015-2025 Apple Inc. All rights reserved.
// Copyright (C) 2015-2021 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ContentExtension
internal import WebCore_Private.Core.ResourceLoadInfo

/// A content rule list's matching state.
///
/// It holds the URL filters' interpreter with its resume cache, the universal actions, and the actions of the last top
/// and frame URLs. The bytecode stays the compiled list's and is passed to each call.
struct ContentExtensionMatcher {
    /// The actions every URL matches, in the order of a WTF `HashSet<uint64_t>` filled one action at a time in
    /// bytecode order.
    ///
    /// The display-none style sheet joins its selectors in this order.
    private(set) var universalActions: [UInt64]

    private var urlFiltersInterpreter = DFABytecodeInterpreter(enableResumeCache: true)

    // nil stands for a null string, a default-constructed `URL`'s, which equals no other string, the empty one
    // included: so the first call interprets whatever URL it gets, unless that URL is null too.
    private var cachedTopURL: URLCharacters?
    private var cachedTopURLActions = DFABytecodeInterpreter.Actions()
    private var cachedFrameURL: URLCharacters?
    private var cachedFrameURLActions = DFABytecodeInterpreter.Actions()

    /// The top and frame URL filters' actions without flags on their first DFA's root, which every URL matches: read once
    /// per list rather than at every new top or frame URL, as the bytecode does not change.
    private var topURLActionsMatchingEverything: DFABytecodeInterpreter.Actions?
    private var frameURLActionsMatchingEverything: DFABytecodeInterpreter.Actions?

    init(urlFiltersBytecode: Span<UInt8>) {
        universalActions = Self.universalActions(urlFiltersBytecode: urlFiltersBytecode)
    }

    /// The actions every URL matches, in the order of `universalActions`.
    static func universalActions(urlFiltersBytecode: Span<UInt8>) -> [UInt64] {
        var actions = OrderedUInt64Set()
        for action in DFABytecodeInterpreter.actionsMatchingEverythingInBytecodeOrder(in: urlFiltersBytecode) {
            actions.insert(action)
        }
        return Array(actions)
    }

    /// Drops the universal actions the global display-none style sheet now applies.
    mutating func removeUniversalActions(where shouldBeRemoved: (UInt64) -> Bool) {
        universalActions.removeAll(where: shouldBeRemoved)
    }

    mutating func interpretURLFilters(
        _ urlFiltersBytecode: Span<UInt8>,
        url: URLCharacters,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        urlFiltersInterpreter.interpret(urlFiltersBytecode, url: url, flags: flags)
    }

    /// `interpretURLFilters(_:url:flags:)` for an 8-bit URL's characters, read in place.
    mutating func interpretURLFilters(
        _ urlFiltersBytecode: Span<UInt8>,
        latin1 url: Span<WTF.Latin1Character>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        urlFiltersInterpreter.interpret(urlFiltersBytecode, latin1: url, flags: flags)
    }

    /// The actions of a load's top URL string.
    ///
    /// The string is borrowed and compared in place with the cached URL, and matched only when it differs; an 8-bit one
    /// is read in place. The cache is a copy of the characters, not the `WTF.String`, whose
    /// reference count is not atomic: the matcher is shared by the threads that match loads, under its slots' lock.
    mutating func topURLActions(
        _ topURLFiltersBytecode: Span<UInt8>,
        topURLString topURL: borrowing some ContentRuleListURLString
    ) -> DFABytecodeInterpreter.Actions {
        if !topURL.isEqual(to: cachedTopURL) {
            cachedTopURLActions = Self.actionsForWholeURL(
                topURLFiltersBytecode,
                url: topURL,
                matchingEverything: &topURLActionsMatchingEverything
            )
            topURL.storeCharacters(in: &cachedTopURL)
        }
        return cachedTopURLActions
    }

    /// The actions of a load's frame URL string, borrowed as in `topURLActions(_:topURLString:)`.
    mutating func frameURLActions(
        _ frameURLFiltersBytecode: Span<UInt8>,
        frameURLString frameURL: borrowing some ContentRuleListURLString
    ) -> DFABytecodeInterpreter.Actions {
        if !frameURL.isEqual(to: cachedFrameURL) {
            cachedFrameURLActions = Self.actionsForWholeURL(
                frameURLFiltersBytecode,
                url: frameURL,
                matchingEverything: &frameURLActionsMatchingEverything
            )
            frameURL.storeCharacters(in: &cachedFrameURL)
        }
        return cachedFrameURLActions
    }

    private static func actionsForWholeURL(
        _ bytecode: Span<UInt8>,
        url: borrowing some ContentRuleListURLString,
        matchingEverything: inout DFABytecodeInterpreter.Actions?
    ) -> DFABytecodeInterpreter.Actions {
        var interpreter = DFABytecodeInterpreter()
        var actions = url.wholeURLActions(&interpreter, bytecode, flags: WebCore.ContentExtensions.AllResourceFlags)
        let universal = matchingEverything ?? DFABytecodeInterpreter.actionsMatchingEverything(in: bytecode)
        matchingEverything = universal
        if !universal.isEmpty {
            actions.formUnion(universal)
        }
        return actions
    }
}

/// A URL string as a rule list matches it: a WTF string, or a WTF string's characters, which can be sent to another
/// thread.
protocol ContentRuleListURLString {
    /// Whether the string equals `characters` as WTF strings compare: by their characters whatever their widths, a
    /// null string equal only to nil.
    func isEqual(to characters: URLCharacters?) -> Bool

    /// The string's characters, nil for a null string.
    var urlCharacters: URLCharacters? { get }

    /// Makes `cache` the string's characters, as `urlCharacters` would be.
    func storeCharacters(in cache: inout URLCharacters?)

    /// The actions `interpreter` matches in `bytecode` for this whole URL.
    func wholeURLActions(
        _ interpreter: inout DFABytecodeInterpreter,
        _ bytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions

    /// The actions of `matcher`'s URL filters for a load of this URL.
    func urlFilterActions(
        _ matcher: inout ContentExtensionMatcher,
        _ urlFiltersBytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions
}

extension URLCharacters: ContentRuleListURLString {
    func isEqual(to characters: URLCharacters?) -> Bool {
        self == characters
    }

    var urlCharacters: URLCharacters? {
        self
    }

    func storeCharacters(in cache: inout URLCharacters?) {
        cache = self
    }

    func wholeURLActions(
        _ interpreter: inout DFABytecodeInterpreter,
        _ bytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        interpreter.interpret(bytecode, url: self, flags: flags)
    }

    func urlFilterActions(
        _ matcher: inout ContentExtensionMatcher,
        _ urlFiltersBytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        matcher.interpretURLFilters(urlFiltersBytecode, url: self, flags: flags)
    }
}

extension WTF.String: ContentRuleListURLString {
    func isEqual(to characters: URLCharacters?) -> Bool {
        if isNull() {
            return characters == nil
        }
        guard let characters else {
            return false
        }
        if is8Bit() {
            let latin1: Span<WTF.Latin1Character> = span8()
            guard latin1.count == characters.count else {
                return false
            }
            if case .latin1(let bytes) = characters {
                // Both 8-bit, nearly every URL: one span each, not the enum per character.
                let cached = bytes.span
                for index in latin1.indices where latin1[index].value != cached[index] {
                    return false
                }
                return true
            }
            for index in latin1.indices where UInt16(latin1[index].value) != characters[index] {
                return false
            }
            return true
        }
        let units: Span<UInt16> = checkedSpan16()
        guard units.count == characters.count else {
            return false
        }
        for index in units.indices where units[index] != characters[index] {
            return false
        }
        return true
    }

    var urlCharacters: URLCharacters? {
        URLCharacters(string: self)
    }

    /// An 8-bit string refills the cache's own array, taken out of the cache so that it is not shared and keeps its
    /// storage.
    func storeCharacters(in cache: inout URLCharacters?) {
        guard !isNull(), is8Bit() else {
            cache = urlCharacters
            return
        }
        let latin1: Span<WTF.Latin1Character> = span8()
        var bytes: [UInt8] = []
        if case .latin1(let cachedBytes)? = cache.take() {
            bytes = cachedBytes
            bytes.removeAll(keepingCapacity: true)
        }
        bytes.reserveCapacity(latin1.count)
        for index in latin1.indices {
            bytes.append(latin1[index].value)
        }
        cache = .latin1(bytes)
    }

    /// An 8-bit URL is matched in place, a 16-bit one converted, and a null string as an empty 8-bit one.
    func wholeURLActions(
        _ interpreter: inout DFABytecodeInterpreter,
        _ bytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        if is8Bit() {
            let latin1: Span<WTF.Latin1Character> = span8()
            return interpreter.interpret(bytecode, latin1: latin1, flags: flags)
        }
        return interpreter.interpret(bytecode, url: urlCharacters ?? .latin1([]), flags: flags)
    }

    /// An 8-bit URL, nearly every one, is matched in place; a 16-bit one is converted.
    func urlFilterActions(
        _ matcher: inout ContentExtensionMatcher,
        _ urlFiltersBytecode: Span<UInt8>,
        flags: UInt32
    ) -> DFABytecodeInterpreter.Actions {
        if is8Bit() {
            let latin1: Span<WTF.Latin1Character> = span8()
            return matcher.interpretURLFilters(urlFiltersBytecode, latin1: latin1, flags: flags)
        }
        return matcher.interpretURLFilters(urlFiltersBytecode, url: urlCharacters ?? .latin1([]), flags: flags)
    }
}

extension URLCharacters {
    /// A WTF string's characters, nil for a null string.
    init?(string: borrowing WTF.String) {
        if string.isNull() {
            return nil
        }
        if string.is8Bit() {
            let characters: Span<WTF.Latin1Character> = string.span8()
            self = .latin1((0..<characters.count).map { characters[$0].value })
        } else {
            let units: Span<UInt16> = string.checkedSpan16()
            self = .utf16((0..<units.count).map { units[$0] })
        }
    }
}

/// The global display-none style sheet of a rule list: the display-none selectors of its universal actions before its
/// first ignore rule.
enum ContentRuleListGlobalDisplayNoneStyleSheet {
    /// The selectors joined with commas in the universal actions' order, and the universal actions left once the style
    /// sheet applies the rest; nil when there are no selectors.
    static func selectors(
        serializedActions: Span<UInt8>,
        universalActions: Span<UInt64>
    ) -> (selectors: [UInt16], remainingUniversalActions: [UInt64])? {
        let firstIgnoreRule = firstIgnoreRule(serializedActions)
        func isInGlobalDisplayNoneStyleSheet(_ location: UInt32) -> Bool {
            precondition(Int(location) < serializedActions.count)
            return location < firstIgnoreRule
                && serializedActions[Int(location)] == ContentRuleListActionKind.cssDisplayNoneSelector.rawValue
        }

        var css: [UInt16] = []
        var remainingUniversalActions: [UInt64] = []
        for index in universalActions.indices {
            let universalActionLocation = universalActions[index]
            let location = UInt32(truncatingIfNeeded: universalActionLocation)
            guard isInGlobalDisplayNoneStyleSheet(location) else {
                remainingUniversalActions.append(universalActionLocation)
                continue
            }
            if !css.isEmpty {
                css.append(UInt16(UInt8(ascii: ",")))
            }
            let action = DeserializedContentRuleListAction(serializedActions, location: location).action
            if case .cssDisplayNoneSelector(let selector) = action {
                css.append(contentsOf: selector.codeUnits)
            }
        }
        if css.isEmpty {
            return nil
        }
        return (css, remainingUniversalActions)
    }

    /// The location of the first `IgnorePreviousRules` or `IgnoreFollowingRules` action, or `UInt32.max`.
    private static func firstIgnoreRule(_ serializedActions: Span<UInt8>) -> UInt32 {
        let ignorePreviousRules = ContentRuleListActionKind.ignorePreviousRules.rawValue
        let ignoreFollowingRules = ContentRuleListActionKind.ignoreFollowingRules.rawValue
        var currentActionIndex: UInt32 = 0
        while currentActionIndex < serializedActions.count {
            let actionIndex = serializedActions[Int(currentActionIndex)]
            if actionIndex == ignorePreviousRules || actionIndex == ignoreFollowingRules {
                return currentActionIndex
            }
            // A corrupt length wraps the location, as a uint32_t does.
            currentActionIndex &+= UInt32(
                truncatingIfNeeded: DeserializedContentRuleListAction.serializedLength(serializedActions, location: currentActionIndex)
            )
        }
        return .max
    }
}

extension WebCore.ContentExtensions.ContentExtension {
    /// The list's universal actions before the global display-none style sheet takes its own, in the order of a WTF
    /// `HashSet<uint64_t>` filled in bytecode order, which the style sheet's selectors keep.
    @cxx
    @implementation
    func actionsMatchingEverything() -> WebCore.ContentExtensions.ActionLocations {
        let list = matchingData()
        var actions = WebCore.ContentExtensions.ActionLocations()
        for action in ContentExtensionMatcher.universalActions(urlFiltersBytecode: list.urlFiltersBytecode()) {
            actions.append(consuming: action)
        }
        return actions
    }

    @cxx
    @implementation
    func globalDisplayNoneSelectors() -> WebCore.ContentExtensions.GlobalDisplayNoneSelectors {
        let list = matchingData()
        var result = WebCore.ContentExtensions.GlobalDisplayNoneSelectors()
        guard
            let styleSheet = ContentRuleListGlobalDisplayNoneStyleSheet.selectors(
                serializedActions: list.serializedActions(),
                universalActions: list.universalActions()
            )
        else {
            return result
        }
        result.selectors = WTF.String(styleSheet.selectors.span)
        for location in styleSheet.remainingUniversalActions {
            result.remainingUniversalActions.append(consuming: location)
        }
        return result
    }
}

extension WebCore.ContentExtensions {
    /// The actions every URL matches in a rule list's URL filters bytecode, as a rule list's file is checked before
    /// it is used.
    @cxx
    @implementation
    public static func actionsMatchingEverythingForURLFilters(
        _ urlFiltersBytecode: WebCore.ContentExtensions.DFABytecodeVector
    ) -> WebCore.ContentExtensions.ActionLocations {
        // FIXME: Read the span of the by-value parameter itself when Swift does not reject it, in an @implementation
        // function, as escaping the parameter's scope.
        let bytecodeVector = urlFiltersBytecode
        let bytecode: Span<UInt8> = bytecodeVector.span()
        var actions = WebCore.ContentExtensions.ActionLocations()
        for action in ContentExtensionMatcher.universalActions(urlFiltersBytecode: bytecode) {
            actions.append(consuming: action)
        }
        return actions
    }
}
