// Copyright (C) 2014 Apple Inc. All rights reserved.
// Copyright (C) 2014-2019 Apple Inc. All rights reserved.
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
internal import WebCore_Private.Core.ResourceLoadInfo
internal import wtf

// @export(interface) keeps the bodies that read a JSON::Object out of clients' Swift. Object inherits its getters from
// ObjectBase, and Swift calls them through thunks it synthesizes; under Embedded Swift's cross-module optimization a client
// cannot deserialize such a thunk from this module ("broken by a context change"), as with the MSVC STL's std::optional on
// Windows (WebCore/CMakeLists.txt).

extension WTF.JSONImpl.Array {
    /// The array's values, in order.
    fileprivate var values: LazyMapCollection<Range<Int>, WTF.JSONImpl.Value> {
        let base: WTF.JSONImpl.ArrayBase = self
        return (0..<base.length()).lazy.map { base.get($0).ptr() }
    }
}

// MARK: Trigger flags

extension ContentRuleListTrigger {
    private typealias ResourceType = WebCore.ContentExtensions.ResourceType
    private typealias LoadType = WebCore.ContentExtensions.LoadType
    private typealias LoadContext = WebCore.ContentExtensions.LoadContext

    /// The flags of the resource types a `resource-type` name stands for, or nil for an unknown name.
    static func resourceTypeFlags(named name: WTF.String) -> UInt32? {
        switch name {
        case "document": ResourceType.TopDocument.rawValue | ResourceType.ChildDocument.rawValue
        case "top-document": ResourceType.TopDocument.rawValue
        case "child-document": ResourceType.ChildDocument.rawValue
        case "image": ResourceType.Image.rawValue
        case "style-sheet": ResourceType.StyleSheet.rawValue
        case "script": ResourceType.Script.rawValue
        case "font": ResourceType.Font.rawValue
        case "raw": ResourceType.Fetch.rawValue | ResourceType.WebSocket.rawValue | ResourceType.Other.rawValue | ResourceType.Ping.rawValue
        case "websocket": ResourceType.WebSocket.rawValue
        case "fetch": ResourceType.Fetch.rawValue
        case "other": ResourceType.Other.rawValue | ResourceType.Ping.rawValue | ResourceType.CSPReport.rawValue
        case "svg-document": ResourceType.SVGDocument.rawValue
        case "media": ResourceType.Media.rawValue
        case "popup": ResourceType.Popup.rawValue
        case "ping": ResourceType.Ping.rawValue
        case "csp-report": ResourceType.CSPReport.rawValue
        default: nil
        }
    }

    /// The flag of a `load-type` name, or nil for an unknown name.
    static func loadTypeFlags(named name: WTF.String) -> UInt32? {
        switch name {
        case "first-party": LoadType.FirstParty.rawValue
        case "third-party": LoadType.ThirdParty.rawValue
        default: nil
        }
    }

    /// The flag of a `load-context` name, or nil for an unknown name.
    static func loadContextFlags(named name: WTF.String) -> UInt32? {
        switch name {
        case "top-frame": LoadContext.TopFrame.rawValue
        case "child-frame": LoadContext.ChildFrame.rawValue
        default: nil
        }
    }
}

extension ContentRuleListString {
    /// Matches a string literal by its UTF-16 code units, as a WTF::String compares with one.
    fileprivate static func ~= (literal: Swift.String, string: ContentRuleListString) -> Bool {
        string.codeUnits.elementsEqual(literal.utf16)
    }
}

extension WTF.String {
    /// Matches an ASCII string literal by the string's code units, as a WTF::String compares with an ASCIILiteral,
    /// reading the string in place.
    fileprivate static func ~= (literal: Swift.String, string: WTF.String) -> Bool {
        string.equalsASCII(literal, ignoringASCIICase: false)
    }
}

// MARK: Triggers

extension ContentRuleListString {
    /// The code units of a JSON string value; a value of any other type has none, as JSON::Value::asString().
    init(stringValue value: WTF.JSONImpl.Value) {
        self.init(WTF.String(stringValue: value))
    }
}

extension WTF.String {
    /// A JSON string value; a null string for a value of any other type, as JSON::Value::asString().
    fileprivate init(stringValue value: WTF.JSONImpl.Value) {
        self.init()
        _ = value.asString(&self)
    }
}

/// A JSON key, an ASCII literal, as a WTF::String: its bytes copied once as Latin-1 characters, where
/// `WTF.String(_:)` of a Swift string goes through an NSString and a CFString.
private func jsonKey(_ literal: Swift.String) -> WTF.String {
    WTF.makeStringFromLatin1Characters(literal.utf8.span)
}

/// The JSON keys of a rule's trigger and action, made once per parse.
private struct ContentRuleListKeys {
    let trigger = jsonKey("trigger")
    let urlFilter = jsonKey("url-filter")
    let urlFilterIsCaseSensitive = jsonKey("url-filter-is-case-sensitive")
    let topURLFilterIsCaseSensitive = jsonKey("top-url-filter-is-case-sensitive")
    let frameURLFilterIsCaseSensitive = jsonKey("frame-url-filter-is-case-sensitive")
    let resourceType = jsonKey("resource-type")
    let loadType = jsonKey("load-type")
    let loadContext = jsonKey("load-context")
    let requestMethod = jsonKey("request-method")
    let ifDomain = jsonKey("if-domain")
    let unlessDomain = jsonKey("unless-domain")
    let ifTopURL = jsonKey("if-top-url")
    let unlessTopURL = jsonKey("unless-top-url")
    let ifFrameURL = jsonKey("if-frame-url")
    let unlessFrameURL = jsonKey("unless-frame-url")
    let action = jsonKey("action")
    let type = jsonKey("type")
    let selector = jsonKey("selector")
    let notification = jsonKey("notification")
    let identifier = jsonKey("_identifier")
    let rulesetIdentifier = jsonKey("_rulesetIdentifier")
}

extension ContentRuleListTrigger {
    private typealias ActionCondition = WebCore.ContentExtensions.ActionCondition

    /// Reads a rule's `trigger`, or the first error it has.
    @export(interface)
    fileprivate static func load(
        fromRule rule: WTF.JSONImpl.Object,
        keys: ContentRuleListKeys
    ) throws(ContentExtensionCompileError) -> ContentRuleListTrigger {
        guard let triggerObject = rule.getObject(keys.trigger).get() else {
            throw ContentExtensionCompileError(code: .JSONInvalidTrigger)
        }
        let urlFilter = triggerObject.getString(keys.urlFilter)
        guard !urlFilter.isEmpty() else {
            throw ContentExtensionCompileError(code: .JSONInvalidURLFilterInTrigger)
        }
        var trigger = ContentRuleListTrigger(urlFilter: urlFilter)
        if let value = triggerObject.getBoolean(keys.urlFilterIsCaseSensitive).value {
            trigger.urlFilterIsCaseSensitive = value
        }
        if let value = triggerObject.getBoolean(keys.topURLFilterIsCaseSensitive).value {
            trigger.topURLFilterIsCaseSensitive = value
        }
        if let value = triggerObject.getBoolean(keys.frameURLFilterIsCaseSensitive).value {
            trigger.frameURLFilterIsCaseSensitive = value
        }

        trigger.resourceFlags |= try flags(of: triggerObject.getValue(keys.resourceType).get(), resourceTypeFlags(named:))
        trigger.resourceFlags |= try flags(of: triggerObject.getValue(keys.loadType).get(), loadTypeFlags(named:))
        trigger.resourceFlags |= try flags(of: triggerObject.getValue(keys.loadContext).get(), loadContextFlags(named:))

        if let value = triggerObject.getValue(keys.requestMethod).get() {
            guard let method = WebCore.ContentExtensions.ResourceLoadInfo.requestMethod(named: WTF.String(stringValue: value)) else {
                throw ContentExtensionCompileError(code: .JSONInvalidRequestMethod)
            }
            trigger.resourceFlags |= method.rawValue
        }

        try trigger.addCondition(triggerObject.getValue(keys.ifDomain).get(), readsDomains: true, Condition.ifTopURL)
        try trigger.addCondition(triggerObject.getValue(keys.unlessDomain).get(), readsDomains: true, Condition.unlessTopURL)
        try trigger.addCondition(triggerObject.getValue(keys.ifTopURL).get(), readsDomains: false, Condition.ifTopURL)
        try trigger.addCondition(triggerObject.getValue(keys.unlessTopURL).get(), readsDomains: false, Condition.unlessTopURL)
        try trigger.addCondition(triggerObject.getValue(keys.ifFrameURL).get(), readsDomains: false, Condition.ifFrameURL)
        try trigger.addCondition(triggerObject.getValue(keys.unlessFrameURL).get(), readsDomains: false, Condition.unlessFrameURL)
        trigger.assertValid()
        return trigger
    }

    /// The flags a trigger's array of flag names gives, or 0 when the trigger has no such array.
    private static func flags(
        of value: WTF.JSONImpl.Value?,
        _ flagsNamed: (WTF.String) -> UInt32?
    ) throws(ContentExtensionCompileError) -> UInt32 {
        guard let value else {
            return 0
        }
        guard let array = value.asArray().get() else {
            throw ContentExtensionCompileError(code: .JSONInvalidTriggerFlagsArray)
        }
        var flags: UInt32 = 0
        for value in array.values {
            guard let flagsOfName = flagsNamed(WTF.String(stringValue: value)) else {
                throw ContentExtensionCompileError(code: .JSONInvalidStringInTriggerFlagsArray)
            }
            flags |= flagsOfName
        }
        return flags
    }

    /// Adds the condition a trigger's list of domains or URL filters gives, when it has the list.
    private mutating func addCondition(
        _ value: WTF.JSONImpl.Value?,
        readsDomains: Bool,
        _ condition: ([WTF.String]) -> Condition
    ) throws(ContentExtensionCompileError) {
        guard let value else {
            return
        }
        guard case .none = self.condition else {
            throw ContentExtensionCompileError(code: .JSONMultipleConditions)
        }
        guard let array = value.asArray().get() else {
            throw ContentExtensionCompileError(code: .JSONInvalidConditionList)
        }
        let conditions = try readsDomains ? Self.domainList(array) : Self.stringList(array)
        guard !conditions.isEmpty else {
            throw ContentExtensionCompileError(code: .JSONInvalidConditionList)
        }
        self.condition = condition(conditions)
    }

    /// Checks, in Debug builds, what every trigger the parser makes has.
    private func assertValid() {
        let condition = self.condition.flag
        if topURLFilterIsCaseSensitive {
            assert(condition == ActionCondition.IfTopURL.rawValue || condition == ActionCondition.UnlessTopURL.rawValue)
        }
        if frameURLFilterIsCaseSensitive {
            assert(condition == ActionCondition.IfFrameURL.rawValue || condition == ActionCondition.UnlessFrameURL.rawValue)
        }
    }

    private static func stringList(_ array: WTF.JSONImpl.Array) throws(ContentExtensionCompileError) -> [WTF.String] {
        var strings: [WTF.String] = []
        strings.reserveCapacity(array.values.count)
        for value in array.values {
            let string = WTF.String(stringValue: value)
            guard !string.isEmpty() else {
                throw ContentExtensionCompileError(code: .JSONInvalidConditionList)
            }
            strings.append(string)
        }
        return strings
    }

    /// Each domain as the regular expression of the URLs on it, or on its subdomains for a domain starting with `*`.
    ///
    /// Every domain is checked to be non-empty before any is checked to be lowercase ASCII.
    private static func domainList(_ array: WTF.JSONImpl.Array) throws(ContentExtensionCompileError) -> [WTF.String] {
        let domains = try stringList(array)
        var regexes: [WTF.String] = []
        regexes.reserveCapacity(domains.count)
        var regex: [UInt16] = []
        for domain in domains {
            if domain.is8Bit() {
                let latin1: Span<WTF.Latin1Character> = domain.span8()
                try makeRegex(ofDomain: latin1, { UInt16($0.value) }, into: &regex)
            } else {
                let utf16: Span<UInt16> = domain.checkedSpan16()
                try makeRegex(ofDomain: utf16, { $0 }, into: &regex)
            }
            regexes.append(WTF.String(regex.span))
        }
        return regexes
    }

    /// Writes the domain's regular expression, the domain with its special characters escaped, into
    /// `regex`; throws unless the domain is lowercase ASCII.
    private static func makeRegex<CodeUnit>(
        ofDomain domain: Span<CodeUnit>,
        _ utf16: (CodeUnit) -> UInt16,
        into regex: inout [UInt16]
    ) throws(ContentExtensionCompileError) {
        var escapedCount = 0
        for index in domain.indices {
            let codeUnit = utf16(domain[index])
            // Domains should be punycode encoded lower case.
            guard codeUnit < 0x80, !(0x41...0x5A).contains(codeUnit) else {
                throw ContentExtensionCompileError(code: .JSONDomainNotLowerCaseASCII)
            }
            escapedCount += 1 + escapeCount(codeUnit)
        }
        let protocolRegex = #"[a-z][a-z+.-]*:\/\/"#.utf8
        let allowSubdomainsRegex = #"([^/]*\.)*"#.utf8
        let endRegex = "[:/]".utf8
        // The domain is not empty: the string list's check comes first.
        let allowsSubdomains = utf16(domain[0]) == UInt16(UInt8(ascii: "*"))
        regex.removeAll(keepingCapacity: true)
        regex.reserveCapacity(
            protocolRegex.count + (allowsSubdomains ? allowSubdomainsRegex.count + escapedCount - 2 : escapedCount) + endRegex.count
        )
        regex.append(contentsOf: protocolRegex.lazy.map { UInt16($0) })
        if allowsSubdomains {
            regex.append(contentsOf: allowSubdomainsRegex.lazy.map { UInt16($0) })
        }
        for index in (allowsSubdomains ? 1 : 0)..<domain.count {
            let codeUnit = utf16(domain[index])
            for _ in 0..<escapeCount(codeUnit) {
                regex.append(UInt16(UInt8(ascii: "\\")))
            }
            regex.append(codeUnit)
        }
        regex.append(contentsOf: endRegex.lazy.map { UInt16($0) })
    }

    /// The backslashes escaping a domain's code unit in its regular expression; `[` gets two.
    private static func escapeCount(_ codeUnit: UInt16) -> Int {
        switch codeUnit {
        case UInt16(UInt8(ascii: "[")): 2
        case UInt16(UInt8(ascii: "\\")), UInt16(UInt8(ascii: "{")), UInt16(UInt8(ascii: "}")), UInt16(UInt8(ascii: ".")),
            UInt16(UInt8(ascii: "?")), UInt16(UInt8(ascii: "*")), UInt16(UInt8(ascii: "$")):
            1
        default: 0
        }
    }
}

// MARK: Rule lists

/// Reads a content rule list's JSON into its rules, or the first error it has.
enum ContentRuleListParser {
    private static let maxRuleCount = 150_000

    /// The rules of `json`, skipping css-display-none rules unless `selectorsAllowed`, and those whose selector
    /// `isValidSelector` rejects; `isValidSelector` is asked once per css-display-none rule, in rule order.
    @export(interface)
    static func parse(
        _ json: WTF.String,
        selectorsAllowed: Bool,
        isValidSelector: (WTF.String) -> Bool
    ) throws(ContentExtensionCompileError) -> ContentRuleListRules {
        guard let decodedRules = WTF.JSONImpl.Value.parseJSONString(json).get() else {
            throw ContentExtensionCompileError(code: .JSONInvalid)
        }
        guard let topLevelArray = decodedRules.asArray().get() else {
            throw ContentExtensionCompileError(code: .JSONTopLevelStructureNotAnArray)
        }
        let ruleValues = topLevelArray.values
        guard ruleValues.count <= maxRuleCount else {
            throw ContentExtensionCompileError(code: .JSONTooManyRules)
        }
        let keys = ContentRuleListKeys()
        var rules = ContentRuleListRules()
        rules.reserveCapacity(ruleValues.count)
        for ruleValue in ruleValues {
            guard let ruleObject = ruleValue.asObject().get() else {
                throw ContentExtensionCompileError(code: .JSONInvalidRule)
            }
            let trigger = try ContentRuleListTrigger.load(fromRule: ruleObject, keys: keys)
            guard
                let action = try ContentRuleListAction.load(
                    fromRule: ruleObject,
                    urlFilter: trigger.urlFilter,
                    keys: keys,
                    selectorsAllowed: selectorsAllowed,
                    isValidSelector: isValidSelector
                )
            else {
                continue
            }
            rules.append(trigger: trigger, action: action)

            guard let identifierValue = ruleObject.getValue(keys.identifier).get() else {
                continue
            }
            guard let identifier = identifierValue.asDouble().value else {
                throw ContentExtensionCompileError(code: .JSONInvalidRuleIdentifier)
            }
            let rulesetIdentifier = ruleObject.getString(keys.rulesetIdentifier)
            rules.append(trigger: trigger, action: .reportIdentifier(rulesetIdentifier: rulesetIdentifier, identifier: identifier))
        }
        guard !rules.isEmpty else {
            throw ContentExtensionCompileError(code: .JSONContainsNoRules)
        }
        return rules
    }
}

// MARK: Actions

extension ContentRuleListAction {
    /// Reads a rule's `action`; nil for a rule that is skipped, a css-display-none rule where selectors are not
    /// allowed or whose selector is invalid.
    @export(interface)
    fileprivate static func load(
        fromRule rule: WTF.JSONImpl.Object,
        urlFilter: WTF.String,
        keys: ContentRuleListKeys,
        selectorsAllowed: Bool,
        isValidSelector: (WTF.String) -> Bool
    ) throws(ContentExtensionCompileError) -> ContentRuleListParsedAction? {
        guard let actionObject = rule.getObject(keys.action).get() else {
            throw ContentExtensionCompileError(code: .JSONInvalidAction)
        }
        switch actionObject.getString(keys.type) {
        case "block":
            return .action(.blockLoad)
        case "ignore-previous-rules":
            return .action(.ignorePreviousRules)
        case "ignore-following-rules":
            return .action(.ignoreFollowingRules)
        case "block-cookies":
            return .action(.blockCookies)
        case "css-display-none":
            assert(selectorsAllowed)
            guard selectorsAllowed else {
                // Skip css-display-none rules if CSS selectors aren't allowed.
                return nil
            }
            let selector = actionObject.getString(keys.selector)
            guard !selector.isNull() else {
                throw ContentExtensionCompileError(code: .JSONInvalidCSSDisplayNoneActionType)
            }
            // Rules with invalid selectors are skipped, to be backwards-compatible.
            guard isValidSelector(selector) else {
                return nil
            }
            return .cssDisplayNoneSelector(selector)
        case "make-https":
            return .action(.makeHTTPS)
        case "notify":
            let notification = actionObject.getString(keys.notification)
            guard !notification.isNull() else {
                throw ContentExtensionCompileError(code: .JSONInvalidNotification)
            }
            return .notify(notification)
        case "redirect":
            return .action(.redirect(try Redirect.load(fromAction: actionObject, urlFilter: ContentRuleListString(urlFilter))))
        case "modify-headers":
            return .action(.modifyHeaders(try ModifyHeaders.load(fromAction: actionObject)))
        default:
            throw ContentExtensionCompileError(code: .JSONInvalidActionType)
        }
    }
}

extension ContentRuleListAction.ModifyHeaders {
    /// Reads a modify-headers action.
    @export(interface)
    fileprivate static func load(fromAction action: WTF.JSONImpl.Object) throws(ContentExtensionCompileError) -> Self {
        func headers(_ arrayName: Swift.String) throws(ContentExtensionCompileError) -> [Operation] {
            guard let value = action.getValue(jsonKey(arrayName)).get() else {
                return []
            }
            guard let array = value.asArray().get() else {
                throw ContentExtensionCompileError(code: .JSONModifyHeadersNotArray)
            }
            var operations: [Operation] = []
            operations.reserveCapacity(array.values.count)
            for value in array.values {
                operations.append(try Operation.load(value))
            }
            return operations
        }
        let requestHeaders = try headers("request-headers")
        let responseHeaders = try headers("response-headers")
        guard let priority = action.getInteger(jsonKey("priority")).value, priority >= 0 else {
            throw ContentExtensionCompileError(code: .JSONModifyHeadersInvalidPriority)
        }
        return Self(requestHeaders: requestHeaders, responseHeaders: responseHeaders, priority: UInt32(priority))
    }
}

extension ContentRuleListAction.ModifyHeaders.Operation {
    /// Reads one of a modify-headers action's header operations.
    @export(interface)
    fileprivate static func load(_ value: WTF.JSONImpl.Value) throws(ContentExtensionCompileError) -> Self {
        guard let object = value.asObject().get() else {
            throw ContentExtensionCompileError(code: .JSONModifyHeadersInfoNotADictionary)
        }
        let operation = object.getString(jsonKey("operation"))
        guard !operation.isNull() else {
            throw ContentExtensionCompileError(code: .JSONModifyHeadersMissingOperation)
        }
        let header = object.getString(jsonKey("header"))
        guard !header.isNull() else {
            throw ContentExtensionCompileError(code: .JSONModifyHeadersMissingHeader)
        }
        let value = object.getString(jsonKey("value"))
        switch operation {
        case "set":
            guard !value.isNull() else {
                throw ContentExtensionCompileError(code: .JSONModifyHeadersMissingValue)
            }
            return .set(header: ContentRuleListString(header), value: ContentRuleListString(value))
        case "append":
            guard !value.isNull() else {
                throw ContentExtensionCompileError(code: .JSONModifyHeadersMissingValue)
            }
            return .append(header: ContentRuleListString(header), value: ContentRuleListString(value))
        case "remove":
            return .remove(header: ContentRuleListString(header))
        default:
            throw ContentExtensionCompileError(code: .JSONModifyHeadersInvalidOperation)
        }
    }
}

extension ContentRuleListAction.Redirect {
    /// Reads a redirect action.
    @export(interface)
    fileprivate static func load(
        fromAction action: WTF.JSONImpl.Object,
        urlFilter: ContentRuleListString
    ) throws(ContentExtensionCompileError) -> Self {
        guard let redirect = action.getObject(jsonKey("redirect")).get() else {
            throw ContentExtensionCompileError(code: .JSONRedirectMissing)
        }
        let priority = UInt32(max(action.getInteger(jsonKey("priority")).value ?? 0, 0))

        if let extensionPath = ContentRuleListString(nonNull: redirect.getString(jsonKey("extension-path"))) {
            guard extensionPath.codeUnits.first == UInt16(UInt8(ascii: "/")) else {
                throw ContentExtensionCompileError(code: .JSONRedirectExtensionPathDoesNotStartWithSlash)
            }
            return Self(target: .extensionPath(extensionPath), priority: priority)
        }
        if let substitution = ContentRuleListString(nonNull: redirect.getString(jsonKey("regex-substitution"))) {
            return Self(target: .regexSubstitution(substitution: substitution, regexFilter: urlFilter), priority: priority)
        }
        if let transform = redirect.getObject(jsonKey("transform")).get() {
            return Self(target: .urlTransform(try URLTransform.load(transform)), priority: priority)
        }
        let urlString = redirect.getString(jsonKey("url"))
        if !urlString.isNull() {
            let url = WebCore.ContentExtensions.redirectURLFromString(urlString)
            guard url.isValid() else {
                throw ContentExtensionCompileError(code: .JSONRedirectURLInvalid)
            }
            guard !url.protocolIsJavaScript() else {
                throw ContentExtensionCompileError(code: .JSONRedirectToJavaScriptURL)
            }
            return Self(target: .url(ContentRuleListString(urlString)), priority: priority)
        }
        throw ContentExtensionCompileError(code: .JSONRedirectInvalidType)
    }
}

extension ContentRuleListAction.Redirect.URLTransform {
    /// Reads a redirect action's URL transform.
    @export(interface)
    fileprivate static func load(_ transform: WTF.JSONImpl.Object) throws(ContentExtensionCompileError) -> Self {
        func string(_ key: Swift.String) -> ContentRuleListString? {
            ContentRuleListString(nonNull: transform.getString(jsonKey(key)))
        }
        var action = Self()
        if let fragment = string("fragment") {
            guard fragment.isEmpty || fragment.codeUnits.first == UInt16(UInt8(ascii: "#")) else {
                throw ContentExtensionCompileError(code: .JSONRedirectInvalidFragment)
            }
            action.fragment = fragment
        }
        action.host = string("host")
        action.password = string("password")
        action.path = string("path")
        if let port = string("port") {
            if port.isEmpty {
                action.port = .remove
            } else {
                guard let parsedPort = port.parsedUInt16 else {
                    throw ContentExtensionCompileError(code: .JSONRedirectInvalidPort)
                }
                action.port = .set(parsedPort)
            }
        }
        if let uncanonicalizedScheme = string("scheme") {
            let schemeString = WTF.String(uncanonicalizedScheme.codeUnits.span)
            let canonicalizedScheme = Optional(fromCxx: WTF.URLParser.maybeCanonicalizeSchemeString(schemeString))
            guard let scheme = canonicalizedScheme.map({ ContentRuleListString($0) }) else {
                throw ContentExtensionCompileError(code: .JSONRedirectURLSchemeInvalid)
            }
            guard !("javascript" ~= scheme) else {
                throw ContentExtensionCompileError(code: .JSONRedirectToJavaScriptURL)
            }
            action.scheme = scheme
        }
        action.username = string("username")
        if let queryTransform = transform.getObject(jsonKey("query-transform")).get() {
            action.query = .transform(try ContentRuleListAction.Redirect.QueryTransform.load(queryTransform))
        } else {
            let query = string("query")
            if let query, !query.isEmpty, query.codeUnits.first != UInt16(UInt8(ascii: "?")) {
                throw ContentExtensionCompileError(code: .JSONRedirectInvalidQuery)
            }
            action.query = query.map { .string($0) }
        }
        return action
    }
}

extension ContentRuleListAction.Redirect.QueryTransform {
    /// Reads a URL transform's query transform.
    @export(interface)
    fileprivate static func load(_ queryTransform: WTF.JSONImpl.Object) throws(ContentExtensionCompileError) -> Self {
        var parsed = Self()
        if let value = queryTransform.getValue(jsonKey("remove-parameters")).get() {
            guard let array = value.asArray().get() else {
                throw ContentExtensionCompileError(code: .JSONRemoveParametersNotStringArray)
            }
            parsed.removeParameters.reserveCapacity(array.values.count)
            for parameter in array.values {
                guard parameter.type() == .String else {
                    throw ContentExtensionCompileError(code: .JSONRemoveParametersNotStringArray)
                }
                parsed.removeParameters.append(ContentRuleListString(stringValue: parameter))
            }
        }
        if let value = queryTransform.getValue(jsonKey("add-or-replace-parameters")).get() {
            guard let array = value.asArray().get() else {
                throw ContentExtensionCompileError(code: .JSONAddOrReplaceParametersNotArray)
            }
            parsed.addOrReplaceParameters.reserveCapacity(array.values.count)
            for value in array.values {
                parsed.addOrReplaceParameters.append(try KeyValue.load(value))
            }
        }
        return parsed
    }
}

extension ContentRuleListAction.Redirect.QueryTransform.KeyValue {
    /// Reads one of a query transform's key-value pairs.
    @export(interface)
    fileprivate static func load(_ value: WTF.JSONImpl.Value) throws(ContentExtensionCompileError) -> Self {
        guard let keyValue = value.asObject().get() else {
            throw ContentExtensionCompileError(code: .JSONAddOrReplaceParametersKeyValueNotADictionary)
        }
        guard let key = ContentRuleListString(nonNull: keyValue.getString(jsonKey("key"))) else {
            throw ContentExtensionCompileError(code: .JSONAddOrReplaceParametersKeyValueMissingKeyString)
        }
        guard let value = ContentRuleListString(nonNull: keyValue.getString(jsonKey("value"))) else {
            throw ContentExtensionCompileError(code: .JSONAddOrReplaceParametersKeyValueMissingValueString)
        }
        let replaceOnly = keyValue.getBoolean(jsonKey("replace-only")).value ?? false
        return Self(key: key, replaceOnly: replaceOnly, value: value)
    }
}

extension ContentRuleListString {
    /// The code units of a WTF string, or nil for a null one.
    fileprivate init?(nonNull string: WTF.String) {
        guard !string.isNull() else {
            return nil
        }
        self.init(string)
    }

    /// The string as WTF's parseInteger<uint16_t> reads it: Unicode-compatible ASCII whitespace around an optional
    /// `+` and decimal digits, nil on anything else or on overflow.
    fileprivate var parsedUInt16: UInt16? {
        func isWhitespace(_ codeUnit: UInt16) -> Bool {
            [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D].contains(codeUnit)
        }
        func isDigit(_ codeUnit: UInt16) -> Bool {
            (0x30...0x39).contains(codeUnit)
        }
        var remaining = codeUnits.drop(while: isWhitespace)
        if remaining.first == UInt16(UInt8(ascii: "+")) {
            remaining = remaining.dropFirst()
        }
        let digits = remaining.prefix(while: isDigit)
        guard !digits.isEmpty, remaining.dropFirst(digits.count).allSatisfy(isWhitespace) else {
            return nil
        }
        var value: UInt16 = 0
        var overflowed = false
        for digit in digits {
            let (multiplied, multiplyOverflow) = value.multipliedReportingOverflow(by: 10)
            let (added, addOverflow) = multiplied.addingReportingOverflow(digit - 0x30)
            overflowed = overflowed || multiplyOverflow || addOverflow
            value = added
        }
        return overflowed ? nil : value
    }
}
