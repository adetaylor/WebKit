// Copyright (C) 2015 Apple Inc. All rights reserved.
// Copyright (C) 2015-2017 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ContentExtensionCompiler
internal import WebCore_Private.Core.ContentExtensionError
internal import WebCore_Private.Core.ContentExtensionParser
internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import wtf

/// The sections of a compiled rule list but its source.
struct CompiledContentRuleListSections: ~Copyable {
    var actions = ByteVector()
    var urlFilters = WebCore.ContentExtensions.DFABytecodeVector()
    var topURLFilters = WebCore.ContentExtensions.DFABytecodeVector()
    var frameURLFilters = WebCore.ContentExtensions.DFABytecodeVector()
}

// FIXME: Use Result when Swift specializes a generic type's metadata at compile time rather than making it at run time on first use.
/// What compiling a rule list gives: its sections, or the error that stopped it.
enum ContentRuleListCompileOutcome: ~Copyable {
    case compiled(CompiledContentRuleListSections)
    case failed(ContentExtensionError)
}

enum ContentExtensionCompiler {
    private typealias ActionCondition = WebCore.ContentExtensions.ActionCondition

    /// Compiles parsed rules into their serialized actions and the bytecode of their three groups of URL filters.
    static func compile(_ rules: consuming ContentRuleListRules) -> ContentRuleListCompileOutcome {
        var sections = CompiledContentRuleListSections()
        let actionLocations = ContentRuleListActionSerializer.serialize(rules, into: &sections.actions)

        // FIXME: These don't all need to be in memory at the same time.
        var urlFilters = URLFilterGroup()
        var topURLFilters = URLFilterGroup()
        var frameURLFilters = URLFilterGroup()
        for index in actionLocations.indices {
            let actionLocation = actionLocations[index]
            let flags = rules.flags(at: index)
            // High bits are used for flags. This should match how they are used in DFABytecodeCompiler.compile.
            let actionLocationAndFlags = UInt64(flags) << 32 | UInt64(actionLocation)
            guard
                urlFilters.add(
                    rules.urlFilter(at: index),
                    isCaseSensitive: rules.urlFilterIsCaseSensitive(at: index),
                    action: actionLocationAndFlags
                )
            else {
                return .failed(.JSONInvalidRegex)
            }
            for conditionIndex in rules.conditionIndices(at: index) {
                let condition = rules.condition(at: conditionIndex)
                let added =
                    switch flags & WebCore.ContentExtensions.ActionConditionMask {
                    case ActionCondition.IfTopURL.rawValue, ActionCondition.UnlessTopURL.rawValue:
                        topURLFilters.add(
                            condition,
                            isCaseSensitive: rules.topURLFilterIsCaseSensitive(at: index),
                            action: actionLocationAndFlags
                        )
                    case ActionCondition.IfFrameURL.rawValue, ActionCondition.UnlessFrameURL.rawValue:
                        frameURLFilters.add(
                            condition,
                            isCaseSensitive: rules.frameURLFilterIsCaseSensitive(at: index),
                            action: actionLocationAndFlags
                        )
                    default:
                        preconditionFailure("A rule with conditions has no action condition.")
                    }
                guard added else {
                    return .failed(.JSONInvalidRegex)
                }
            }
        }
        // The rules are not read again; free them before the NFAs are built, which is when the compile peaks.
        _ = consume rules
        _ = consume actionLocations

        // One lookup of the temporary folder serves the whole compile (TemporaryNFAFolder).
        var folder = TemporaryNFAFolder()
        var urlFiltersBytecode = ByteVector()
        var topURLFiltersBytecode = ByteVector()
        var frameURLFiltersBytecode = ByteVector()
        guard urlFilters.compileToBytecode(into: &urlFiltersBytecode, folder: &folder),
            topURLFilters.compileToBytecode(into: &topURLFiltersBytecode, folder: &folder),
            frameURLFilters.compileToBytecode(into: &frameURLFiltersBytecode, folder: &folder)
        else {
            return .failed(.ErrorWritingSerializedNFA)
        }
        sections.urlFilters = urlFiltersBytecode.take()
        sections.topURLFilters = topURLFiltersBytecode.take()
        sections.frameURLFilters = frameURLFiltersBytecode.take()
        return .compiled(sections)
    }
}

// MARK: Entry points

extension WebCore.ContentExtensions {
    /// Compiles a rule list that contentExtensionsCheckRuleList found no error in, reading each css-display-none
    /// selector's validity from the bytes it recorded, in the order the parser meets the selectors.
    @cxx
    @implementation
    public static func compileCheckedContentRuleList(
        _ ruleJSON: WTF.String,
        _ selectorIsValid: WebCore.ContentExtensions.DFABytecodeVector
    ) -> WebCore.ContentExtensions.CompiledContentRuleListParts {
        var nextSelector = 0
        return compiledParts(ruleJSON) { () throws(ContentExtensionCompileError) -> ContentRuleListRules in
            try ContentRuleListParser.parse(ruleJSON, selectorsAllowed: true) { _ in
                precondition(nextSelector < selectorIsValid.size())
                defer { nextSelector += 1 }
                return selectorIsValid[nextSelector] != 0
            }
        }
    }

    /// Parses and compiles a rule list that does not allow CSS selectors, so its css-display-none rules are skipped.
    @cxx
    @implementation
    public static func compileContentRuleListWithoutSelectors(
        _ ruleJSON: WTF.String
    ) -> WebCore.ContentExtensions.CompiledContentRuleListParts {
        // The parser skips a css-display-none rule before it asks about its selector.
        compiledParts(ruleJSON) { () throws(ContentExtensionCompileError) -> ContentRuleListRules in
            try ContentRuleListParser.parse(ruleJSON, selectorsAllowed: false) { _ in false }
        }
    }

    /// Whether the compiler takes the pattern as a rule's URL filter, case-insensitive, including a pattern that
    /// matches every URL.
    @cxx
    @implementation
    public static func isSupportedURLFilterPattern(_ pattern: WTF.String) -> Bool {
        isSupportedURLFilter(ContentRuleListString(pattern).codeUnits)
    }

    private static func compiledParts(
        _ ruleJSON: WTF.String,
        _ parse: () throws(ContentExtensionCompileError) -> ContentRuleListRules
    ) -> WebCore.ContentExtensions.CompiledContentRuleListParts {
        var parts = WebCore.ContentExtensions.CompiledContentRuleListParts()
        let compiled: ContentRuleListCompileOutcome
        do throws(ContentExtensionCompileError) {
            compiled = ContentExtensionCompiler.compile(try parse())
        } catch {
            compiled = .failed(error.code)
        }
        switch consume compiled {
        case .compiled(var sections):
            parts.source = ruleJSON
            // Swapped, not assigned: assigning a Vector copies it.
            swap(&parts.urlFilters, &sections.urlFilters)
            swap(&parts.topURLFilters, &sections.topURLFilters)
            swap(&parts.frameURLFilters, &sections.frameURLFilters)
            parts.actions = sections.actions.take()
        case .failed(let error):
            parts.error = error
        }
        return parts
    }
}

/// Whether the URL filter parses to terms or matches every URL.
private func isSupportedURLFilter(_ pattern: [UInt16]) -> Bool {
    var parsed = URLFilterPattern()
    do throws(URLFilterParseError) {
        _ = try parsed.parse(pattern, isCaseSensitive: false)
        return true
    } catch {
        return false
    }
}

/// Parses a rule list that allows CSS selectors, checking each selector with the CSS parser.
///
/// When it finds no error, it gives one byte per css-display-none selector, 1 if it is valid, in the order the parser
/// meets them.
@cxx
@implementation
@MainActor
public func contentExtensionsCheckRuleList(_ ruleJSON: WTF.String) -> WebCore.ContentExtensions.CheckedContentRuleList {
    var checked = WebCore.ContentExtensions.CheckedContentRuleList()
    do throws(ContentExtensionCompileError) {
        _ = try ContentRuleListParser.parse(ruleJSON, selectorsAllowed: true) { selector in
            let isValid = contentExtensionsIsValidCSSSelector(selector)
            checked.selectorIsValid.append(consuming: isValid ? 1 : 0)
            return isValid
        }
    } catch {
        checked.error = error.code
        checked.selectorIsValid = WebCore.ContentExtensions.DFABytecodeVector()
    }
    return checked
}

// MARK: URL filters to bytecode

/// One group of URL filters: those of the loads' URLs, of their top URLs or of their frame URLs.
private struct URLFilterGroup: ~Copyable {
    // Smaller maxNFASizes risk high compiling and interpreting times from having too many DFAs,
    // larger maxNFASizes use too much memory when compiling.
    private static let maxNFASize = 75000
    private static let smallDFASize = 100

    private var filters = CombinedURLFilters()
    private var universalActions = NoncopyableOrderedUInt64Set()
    // The terms of the pattern being added, kept for the next.
    private var parsedPattern = URLFilterPattern()

    /// Adds a pattern for an action, returning false if it is not a valid URL filter.
    mutating func add(_ string: WTF.String, isCaseSensitive: Bool, action: UInt64) -> Bool {
        do throws(URLFilterParseError) {
            let match = try parsedPattern.parse(isCaseSensitive: isCaseSensitive) { scalars in
                ContentRuleListString.appendASCII(of: string, to: &scalars)
            }
            switch match {
            case .terms:
                filters.addPattern(actionID: action, pattern: parsedPattern)
            case .everyURL:
                _ = universalActions.insert(action)
            }
            return true
        } catch {
            let pattern = ContentRuleListString(string)
            let line = Array("Error while parsing ".utf16) + pattern.codeUnits + Array(": \(error.status.message)".utf16)
            WTF.dataLogLnString(WTF.String(line.span))
            return false
        }
    }

    /// Appends the bytecode of the group's DFAs, returning false if an NFA cannot be serialized.
    consuming func compileToBytecode(into bytecode: inout ByteVector, folder: inout TemporaryNFAFolder) -> Bool {
        var writer = BytecodeWriter(universalActions: consume universalActions)
        // One conversion scratch serves every NFA of the group.
        var conversionScratch = NFAToDFA.Scratch()

        var smallDFACombiner = DFACombiner()
        let processedSuccessfully = filters.processNFAs(maxNFASize: Self.maxNFASize) { nfa, spareTables in
            guard var dfa = NFAToDFA.convert(consume nfa, folder: &folder, scratch: &conversionScratch, spareTables: &spareTables) else {
                return false
            }
            if dfa.graphSize < Self.smallDFASize {
                smallDFACombiner.addDFA(dfa)
            } else {
                dfa.minimize()
                writer.lower(dfa, into: &bytecode)
            }
            return true
        }
        guard processedSuccessfully else {
            return false
        }

        smallDFACombiner.combineDFAs(minimumSize: Self.smallDFASize) { writer.lower($0, into: &bytecode) }

        writer.finish(into: &bytecode)
        return true
    }

    /// Lowers a group's DFAs to bytecode, putting the universal actions on the first one.
    private struct BytecodeWriter: ~Copyable {
        var universalActions: NoncopyableOrderedUInt64Set?
        // One node bytecode buffer serves every DFA of the group.
        var nodeBytecode: [UInt8] = []

        mutating func lower(_ dfa: consuming DFA, into bytecode: inout ByteVector) {
            assert(
                !dfa.node(at: Int(dfa.root)).hasActions,
                "All actions on the DFA root should come from regular expressions that match everything."
            )
            if let universalActions = universalActions.take() {
                // Put all the universal actions on the first DFA.
                URLFilterGroup.addUniversalActions(universalActions, to: &dfa)
            }
            DFABytecodeCompiler.compile(dfa, into: &bytecode, nodeBytecode: &nodeBytecode)
        }

        mutating func finish(into bytecode: inout ByteVector) {
            guard let universalActions = universalActions.take() else {
                return
            }
            // Our bytecode interpreter expects to have at least one DFA, so if we haven't seen any
            // create a dummy one and add any universal actions.
            var dummyDFA = DFA.empty
            URLFilterGroup.addUniversalActions(universalActions, to: &dummyDFA)
            DFABytecodeCompiler.compile(dummyDFA, into: &bytecode, nodeBytecode: &nodeBytecode)
        }
    }

    private static func addUniversalActions(_ universalActions: borrowing NoncopyableOrderedUInt64Set, to dfa: inout DFA) {
        if universalActions.isEmpty {
            return
        }
        let root = Int(dfa.root)
        let actionsStart = dfa.actions.count
        dfa.appendActions(of: universalActions)
        let actionsLength = dfa.actions.count - actionsStart
        precondition(actionsLength < UInt16.max, "Too many uncombined actions that match everything")
        dfa.updateNode(at: root) { $0.setActions(start: UInt32(actionsStart), length: UInt16(actionsLength)) }
    }
}

// MARK: Actions

/// Serializes the rules' actions, sharing one serialized action between rules that can share it.
private struct ContentRuleListActionSerializer: ~Copyable {
    // css-display-none combining is special because we combine the string arguments with commas because we know they are css selectors.
    private struct PendingDisplayNoneActions {
        let trigger: ContentRuleListTrigger
        var combinedSelectors = ContentRuleListString(codeUnits: [])
        var clientLocations: [Int] = []
    }

    private struct SharedActionKey: Equatable {
        let index: UInt8
        let flags: UInt32
        let notification: ContentRuleListString

        var hash: UInt32 {
            var hasher = Swift.Hasher()
            hasher.combine(index)
            hasher.combine(flags)
            hasher.combine(notification)
            return UInt32(truncatingIfNeeded: hasher.finalize())
        }
    }

    private var actions = ByteVector()
    private var actionLocations = UInt32Vector()

    // The keys and locations of the shared actions, by entry, and the table that finds a key's entry. Lookups only, so
    // the table's order is not observed.
    private var sharedActionSlots = HashTableSlots()
    private var sharedActions: [(key: SharedActionKey, location: UInt32)] = []
    private var ignorePreviousRulesActions: [UInt32: UInt32] = [:]
    // The modify-headers and redirect actions serialized so far, by entry: the first rule with the action and the
    // flags, and the action's location; and the table that finds a rule's entry, keyed by rule index.
    // FIXME: Key these by a Hashable struct when Swift specializes a conformance at compile time rather than making it at run time on first use.
    private var otherActionSlots = HashTableSlots()
    private var otherActions: [(rule: Int, location: UInt32)] = []
    private var displayNoneActionSlots = HashTableSlots()
    private var displayNoneActions: [PendingDisplayNoneActions] = []

    /// Appends the serialized actions to `actions` and returns each rule's action location in it.
    static func serialize(_ rules: borrowing ContentRuleListRules, into actions: inout ByteVector) -> UInt32Vector {
        var serializer = ContentRuleListActionSerializer()
        // Each rule appends one location.
        serializer.actionLocations.reserveCapacity(rules.count)
        for index in 0..<rules.count {
            serializer.add(rules, at: index)
        }
        serializer.resolvePendingDisplayNoneActions()
        swap(&actions, &serializer.actions)
        var actionLocations = UInt32Vector()
        swap(&actionLocations, &serializer.actionLocations)
        return actionLocations
    }

    private var nextActionLocation: UInt32 {
        UInt32(actions.count)
    }

    private mutating func add(_ rules: borrowing ContentRuleListRules, at index: Int) {
        let action = rules.action(at: index)
        switch action {
        case .ignorePreviousRules, .ignoreFollowingRules:
            resolvePendingDisplayNoneActions()
            sharedActionSlots = HashTableSlots()
            sharedActions.removeAll(keepingCapacity: true)
        default:
            break
        }
        if action.kind != .ignorePreviousRules, !ignorePreviousRulesActions.isEmpty {
            ignorePreviousRulesActions.removeAll()
        }

        // Anything with condition is just pushed.
        // We could try to merge conditions but that case is not common in practice.
        //
        // FIXME: <rdar://157880650> We can actually combine ignore-following-rules actions, order would still be maintained.
        // If the rule is an ignore-following-rules rule, we shouldn't try to combine them so that we maintain the position
        // of the rule when we process them later.
        //
        // If we're tracking rule identifiers, we also cannot combine actions since the identifiers are unique.
        let flags = rules.flags(at: index)
        switch action {
        case _ where !rules.conditionIndices(at: index).isEmpty, .ignoreFollowingRules, .reportIdentifier:
            actionLocations.append(append(action))
        case .cssDisplayNoneSelector(let selector):
            addPendingDisplayNoneAction(selector, trigger: rules.trigger(at: index))
        case .ignorePreviousRules:
            if let location = ignorePreviousRulesActions[flags] {
                actionLocations.append(location)
            } else {
                let location = append(action)
                ignorePreviousRulesActions[flags] = location
                actionLocations.append(location)
            }
        case .blockLoad, .blockCookies, .makeHTTPS:
            appendSharedLocation(
                of: action,
                key: SharedActionKey(index: action.serializedIndex, flags: flags, notification: ContentRuleListString(codeUnits: []))
            )
        case .notify(let notification):
            appendSharedLocation(
                of: action,
                key: SharedActionKey(index: action.serializedIndex, flags: flags, notification: notification)
            )
        case .modifyHeaders(let modifyHeaders):
            var hasher = Swift.Hasher()
            hasher.combine(modifyHeaders)
            hasher.combine(flags)
            appendOtherActionLocation(of: action, rules, at: index, hash: hasher.finalize()) {
                if case .modifyHeaders(let otherModifyHeaders) = $0 { otherModifyHeaders == modifyHeaders } else { false }
            }
        case .redirect(let redirect):
            var hasher = Swift.Hasher()
            hasher.combine(redirect)
            hasher.combine(flags)
            appendOtherActionLocation(of: action, rules, at: index, hash: hasher.finalize()) {
                if case .redirect(let otherRedirect) = $0 { otherRedirect == redirect } else { false }
            }
        }
    }

    /// Appends the location of the rule's modify-headers or redirect action, shared with an earlier rule whose action
    /// `isEqualToAction` matches and whose flags are the rule's.
    private mutating func appendOtherActionLocation(
        of action: ContentRuleListAction,
        _ rules: borrowing ContentRuleListRules,
        at index: Int,
        hash: Int,
        isEqualToAction: (ContentRuleListAction) -> Bool
    ) {
        let flags = rules.flags(at: index)
        let (entry, isNewEntry) = otherActionSlots.findOrInsert(hash: UInt32(truncatingIfNeeded: hash)) {
            let otherRule = otherActions[$0].rule
            return rules.flags(at: otherRule) == flags && isEqualToAction(rules.action(at: otherRule))
        }
        if !isNewEntry {
            actionLocations.append(otherActions[entry].location)
            return
        }
        let location = append(action)
        otherActions.append((rule: index, location: location))
        actionLocations.append(location)
    }

    private mutating func append(_ action: ContentRuleListAction) -> UInt32 {
        let location = nextActionLocation
        actions.append(action.serializedIndex)
        action.serializeMetadata(into: &actions)
        return location
    }

    private mutating func appendSharedLocation(of action: ContentRuleListAction, key: SharedActionKey) {
        let (entry, isNewEntry) = sharedActionSlots.findOrInsert(hash: key.hash) { sharedActions[$0].key == key }
        if !isNewEntry {
            actionLocations.append(sharedActions[entry].location)
            return
        }
        let location = append(action)
        sharedActions.append((key: key, location: location))
        actionLocations.append(location)
    }

    private mutating func addPendingDisplayNoneAction(_ selector: ContentRuleListString, trigger: ContentRuleListTrigger) {
        let (entry, isNewEntry) = displayNoneActionSlots.findOrInsert(hash: trigger.wtfHash) { displayNoneActions[$0].trigger == trigger }
        if isNewEntry {
            displayNoneActions.append(PendingDisplayNoneActions(trigger: trigger))
        }
        if !displayNoneActions[entry].combinedSelectors.isEmpty {
            displayNoneActions[entry].combinedSelectors.codeUnits.append(UInt16(UInt8(ascii: ",")))
        }
        displayNoneActions[entry].combinedSelectors.codeUnits += selector.codeUnits
        displayNoneActions[entry].clientLocations.append(actionLocations.count)
        // resolvePendingDisplayNoneActions will fill this in later.
        actionLocations.append(.max)
    }

    private mutating func resolvePendingDisplayNoneActions() {
        var slots = HashTableSlots()
        swap(&slots, &displayNoneActionSlots)
        slots.forEachEntryInIterationOrder { entry in
            let pending = displayNoneActions[entry]
            let location = append(.cssDisplayNoneSelector(pending.combinedSelectors))
            for clientLocation in pending.clientLocations {
                actionLocations[clientLocation] = location
            }
        }
        displayNoneActions.removeAll()
    }
}
