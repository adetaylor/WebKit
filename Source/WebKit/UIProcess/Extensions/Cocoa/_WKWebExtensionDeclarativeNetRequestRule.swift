// Copyright (C) 2023 Apple Inc. All rights reserved.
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

#if ENABLE_WK_WEB_EXTENSIONS

import Foundation
import WebCore_Private
import WebKit_Internal
import WebKit_Private._WKWebExtensionDeclarativeNetRequestRule
internal import WebCore_Private.Core.HTTPParsers
internal import wtf

// If any changes are made to the rule translation logic here, make sure to increment currentDeclarativeNetRequestRuleTranslatorVersion in WebExtensionContextCocoa.

// Keys in the top level rule dictionary.
private let declarativeNetRequestRuleIDKey: NSString = "id"
private let declarativeNetRequestRulePriorityKey: NSString = "priority"
private let declarativeNetRequestRuleActionKey: NSString = "action"
private let declarativeNetRequestRuleConditionKey: NSString = "condition"

// Key and values in the `action` dictionary.
private let declarativeNetRequestRuleActionTypeKey: NSString = "type"
private let declarativeNetRequestRuleActionRedirect: NSString = "redirect"
private let declarativeNetRequestRuleRedirectURL: NSString = "url"
private let declarativeNetRequestRuleRedirectRegexSubstitution: NSString = "regexSubstitution"
private let declarativeNetRequestRuleRedirectExtensionPath: NSString = "extensionPath"
private let declarativeNetRequestRuleRedirectTransform: NSString = "transform"
private let declarativeNetRequestRuleURLTransformFragment: NSString = "fragment"
private let declarativeNetRequestRuleURLTransformHost: NSString = "host"
private let declarativeNetRequestRuleURLTransformPassword: NSString = "password"
private let declarativeNetRequestRuleURLTransformPath: NSString = "path"
private let declarativeNetRequestRuleURLTransformPort: NSString = "port"
private let declarativeNetRequestRuleURLTransformQuery: NSString = "query"
private let declarativeNetRequestRuleURLTransformQueryTransform: NSString = "queryTransform"
private let declarativeNetRequestRuleURLTransformScheme: NSString = "scheme"
private let declarativeNetRequestRuleURLTransformUsername: NSString = "username"
private let declarativeNetRequestRuleQueryTransformAddOrReplaceParams: NSString = "addOrReplaceParams"
private let declarativeNetRequestRuleQueryTransformRemoveParams: NSString = "removeParams"
private let declarativeNetRequestRuleAddOrReplaceParamsKey: NSString = "key"
private let declarativeNetRequestRuleAddOrReplaceParamsReplaceOnly: NSString = "replaceOnly"
private let declarativeNetRequestRuleAddOrReplaceParamsValue: NSString = "value"

private let declarativeNetRequestRuleResponseHeadersKey: NSString = "responseHeaders"
private let declarativeNetRequestRuleRequestHeadersKey: NSString = "requestHeaders"
private let declarativeNetRequestRuleHeaderKey: NSString = "header"
private let declarativeNetRequestRuleHeaderOperationKey: NSString = "operation"
private let declarativeNetRequestRuleHeaderValueKey: NSString = "value"

// Keys in the `condition` dictionary.
private let declarativeNetRequestRuleConditionDomainTypeKey: NSString = "domainType"
private let declarativeNetRequestRuleConditionDomainsKey: NSString = "domains"
private let ruleConditionRequestDomainsKey: NSString = "requestDomains"
private let declarativeNetRequestRuleConditionExcludedDomainsKey: NSString = "excludedDomains"
private let ruleConditionExcludedRequestDomainsKey: NSString = "excludedRequestDomains"
private let ruleConditionInitiatorDomainsKey: NSString = "initiatorDomains"
private let ruleConditionExcludedInitiatorDomainsKey: NSString = "excludedInitiatorDomains"
private let declarativeNetRequestRuleConditionExcludedResourceTypesKey: NSString = "excludedResourceTypes"
private let declarativeNetRequestRuleConditionCaseSensitiveKey: NSString = "isUrlFilterCaseSensitive"
private let declarativeNetRequestRuleConditionRegexFilterKey: NSString = "regexFilter"
private let declarativeNetRequestRuleConditionResourceTypeKey: NSString = "resourceTypes"
private let declarativeNetRequestRuleConditionURLFilterKey: NSString = "urlFilter"
private let declarativeNetRequestRuleConditionRequestMethodsKey: NSString = "requestMethods"
private let declarativeNetRequestRuleConditionExcludedRequestMethodsKey: NSString = "excludedRequestMethods"

private let chromeDomainTypeToWebKitDomainType = [
    "firstParty": "first-party",
    "thirdParty": "third-party",
]

// The order matters: the default resource types are enumerated in it.
private let chromeResourceTypes = [
    "font", "image", "main_frame", "media", "other", "ping", "script", "stylesheet", "sub_frame", "websocket", "xmlhttprequest",
]
private let webKitResourceTypes = [
    "font", "image", "top-document", "media", "other", "ping", "script", "style-sheet", "child-document", "websocket", "fetch",
]
private let chromeResourceTypeToWebKitResourceType = Dictionary(uniqueKeysWithValues: zip(chromeResourceTypes, webKitResourceTypes))

private let resourcesToTargetWhenNoneAreSpecifiedInRule = resourceTypes(excluding: ["main_frame"])

private let validRequestMethods = ["get", "head", "options", "trace", "put", "delete", "post", "patch", "connect"]

// What validateDictionary() checks of each dictionary.
private let ruleRequiredKeys: NSArray = ["id", "action", "condition"]
private let ruleKeyTypes: NSDictionary = [
    declarativeNetRequestRuleIDKey: NSNumber.self,
    declarativeNetRequestRulePriorityKey: NSNumber.self,
    declarativeNetRequestRuleActionKey: NSDictionary.self,
    declarativeNetRequestRuleConditionKey: NSDictionary.self,
]

private let actionRequiredKeys: NSArray = [declarativeNetRequestRuleActionTypeKey]
private let actionKeyTypes: NSDictionary = [
    declarativeNetRequestRuleActionTypeKey: NSString.self,
    declarativeNetRequestRuleActionRedirect: NSDictionary.self,
    declarativeNetRequestRuleRequestHeadersKey: [NSDictionary.self],
    declarativeNetRequestRuleResponseHeadersKey: [NSDictionary.self],
]

private let conditionRequiredKeys: NSArray = []
private let conditionKeyTypes: NSDictionary = [
    declarativeNetRequestRuleConditionDomainTypeKey: NSString.self,
    declarativeNetRequestRuleConditionDomainsKey: [NSString.self],
    ruleConditionRequestDomainsKey: [NSString.self],
    declarativeNetRequestRuleConditionExcludedDomainsKey: [NSString.self],
    ruleConditionExcludedRequestDomainsKey: [NSString.self],
    declarativeNetRequestRuleConditionCaseSensitiveKey: type(of: NSNumber(value: true)),
    declarativeNetRequestRuleConditionRegexFilterKey: NSString.self,
    declarativeNetRequestRuleConditionResourceTypeKey: [NSString.self],
    declarativeNetRequestRuleConditionURLFilterKey: NSString.self,
    ruleConditionInitiatorDomainsKey: [NSString.self],
    ruleConditionExcludedInitiatorDomainsKey: [NSString.self],
    declarativeNetRequestRuleConditionRequestMethodsKey: [NSString.self],
    declarativeNetRequestRuleConditionExcludedRequestMethodsKey: [NSString.self],
]

private let transformRequiredKeys: NSArray = []
private let transformKeyTypes: NSDictionary = [
    declarativeNetRequestRuleURLTransformFragment: NSString.self,
    declarativeNetRequestRuleURLTransformHost: NSString.self,
    declarativeNetRequestRuleURLTransformPassword: NSString.self,
    declarativeNetRequestRuleURLTransformPath: NSString.self,
    declarativeNetRequestRuleURLTransformPort: NSString.self,
    declarativeNetRequestRuleURLTransformQuery: NSString.self,
    declarativeNetRequestRuleURLTransformQueryTransform: NSDictionary.self,
    declarativeNetRequestRuleURLTransformScheme: NSString.self,
    declarativeNetRequestRuleURLTransformUsername: NSString.self,
]

private let queryTransformRequiredKeys: NSArray = []
private let queryTransformKeyTypes: NSDictionary = [
    declarativeNetRequestRuleQueryTransformAddOrReplaceParams: [NSDictionary.self],
    declarativeNetRequestRuleQueryTransformRemoveParams: [NSString.self],
]

private let addOrReplaceParamsRequiredKeys: NSArray = [
    declarativeNetRequestRuleAddOrReplaceParamsKey,
    declarativeNetRequestRuleAddOrReplaceParamsValue,
]
private let addOrReplaceParamsKeyTypes: NSDictionary = [
    declarativeNetRequestRuleAddOrReplaceParamsKey: NSString.self,
    declarativeNetRequestRuleAddOrReplaceParamsValue: NSString.self,
    declarativeNetRequestRuleAddOrReplaceParamsReplaceOnly: type(of: NSNumber(value: true)),
]

private let headerInfoRequiredKeys: NSArray = [
    declarativeNetRequestRuleHeaderKey,
    declarativeNetRequestRuleHeaderOperationKey,
]
private let headerInfoKeyTypes: NSDictionary = [
    declarativeNetRequestRuleHeaderKey: NSString.self,
    declarativeNetRequestRuleHeaderOperationKey: NSString.self,
    declarativeNetRequestRuleHeaderValueKey: NSString.self,
]

// The ordering of these values is important because it's used in sorting the content blocking rules.
private enum DeclarativeNetRequestRuleActionType: Int {
    case modifyHeaders
    case redirect
    case upgradeScheme
    case block
    case allowAllRequests
    case allow

    init?(chromeName: String) {
        switch chromeName {
        case "modifyHeaders": self = .modifyHeaders
        case "redirect": self = .redirect
        case "upgradeScheme": self = .upgradeScheme
        case "block": self = .block
        case "allowAllRequests": self = .allowAllRequests
        case "allow": self = .allow
        default: return nil
        }
    }

    var webKitName: String {
        switch self {
        case .allow, .allowAllRequests: "ignore-following-rules"
        case .block: "block"
        case .modifyHeaders: "modify-headers"
        case .redirect: "redirect"
        case .upgradeScheme: "make-https"
        }
    }
}

private struct InvalidRule: Error {
    let message: String

    static let missingRuleID = InvalidRule(message: "Missing rule id.")

    init(message: String) {
        self.message = message
    }

    init(ruleID: Int, reason: String) {
        message = "Rule with id \(ruleID) is invalid. \(reason)"
    }
}

@objc(WKSwiftMembers)
@implementation
extension _WKWebExtensionDeclarativeNetRequestRule {
    @objc(setUpWithDictionary:rulesetID:errors:)
    func setUp(with ruleDictionary: Any, rulesetID: String, errors: NSMutableArray) -> Bool {
        do throws(InvalidRule) {
            try setUp(from: ruleDictionary as? NSDictionary, rulesetID: rulesetID)
            return true
        } catch {
            errors.add(error.message)
            return false
        }
    }

    @objc
    var webKitRules: NSMutableArray {
        let convertedRules = NSMutableArray()

        let action = actionDictionary as? NSDictionary
        let condition = conditionDictionary as? NSDictionary
        guard let chromeActionType = action?[declarativeNetRequestRuleActionTypeKey] as? String,
            let actionType = DeclarativeNetRequestRuleActionType(chromeName: chromeActionType)
        else {
            return convertedRules
        }

        let isRuleForAllowAllRequests = actionType == .allowAllRequests
        let requestDomains = condition?[ruleConditionRequestDomainsKey] as? NSArray
        let excludedRequestDomains = condition?[ruleConditionExcludedRequestDomainsKey] as? NSArray
        let requestMethods = condition?[declarativeNetRequestRuleConditionRequestMethodsKey] as? NSArray
        let excludedRequestMethods = condition?[declarativeNetRequestRuleConditionExcludedRequestMethodsKey] as? NSArray

        // We also have to create one ignore-following-rules rule per excluded request domain and excluded request method...
        if let excludedRequestDomains, let condition {
            for case let excludedRequestDomain as String in excludedRequestDomains {
                let modifiedConditionsForURLFilter = modifiedCondition(condition, urlFilter: excludedRequestDomain)

                if let excludedRequestMethods, !isRuleForAllowAllRequests {
                    for case let excludedRequestMethod as String in excludedRequestMethods {
                        let modifiedConditions = modifiedCondition(modifiedConditionsForURLFilter, requestMethod: excludedRequestMethod)
                        convertedRules.addObjects(
                            from: convertRules(
                                condition: modifiedConditions,
                                webKitActionType: "ignore-following-rules",
                                actionType: actionType,
                                includeIdentifier: false
                            )
                        )
                    }
                } else {
                    convertedRules.addObjects(
                        from: convertRules(
                            condition: modifiedConditionsForURLFilter,
                            webKitActionType: "ignore-following-rules",
                            actionType: actionType,
                            includeIdentifier: false
                        )
                    )
                }
            }
        } else if let excludedRequestMethods, let condition, !isRuleForAllowAllRequests {
            for case let excludedRequestMethod as String in excludedRequestMethods {
                let modifiedConditions = modifiedCondition(condition, requestMethod: excludedRequestMethod)
                convertedRules.addObjects(
                    from: convertRules(
                        condition: modifiedConditions,
                        webKitActionType: "ignore-following-rules",
                        actionType: actionType,
                        includeIdentifier: false
                    )
                )
            }
        }

        // ... and we also have to create one rule per request domain (unless we have a regex filter) and request method.
        let webKitActionType = actionType.webKitName
        if let requestDomains, let condition, condition[declarativeNetRequestRuleConditionRegexFilterKey] == nil {
            for case let requestDomain as NSString in requestDomains {
                let combinedRequestDomainAndURLFilter = combine(
                    requestDomain: requestDomain,
                    urlFilter: condition[declarativeNetRequestRuleConditionURLFilterKey] as? NSString
                )
                let modifiedConditionsForURLFilter = modifiedCondition(condition, urlFilter: combinedRequestDomainAndURLFilter)

                if let requestMethods, !isRuleForAllowAllRequests {
                    for case let requestMethod as String in requestMethods {
                        let modifiedConditions = modifiedCondition(modifiedConditionsForURLFilter, requestMethod: requestMethod)
                        convertedRules.addObjects(
                            from: convertRules(
                                condition: modifiedConditions,
                                webKitActionType: webKitActionType,
                                actionType: actionType,
                                includeIdentifier: true
                            )
                        )
                    }
                } else {
                    convertedRules.addObjects(
                        from: convertRules(
                            condition: modifiedConditionsForURLFilter,
                            webKitActionType: webKitActionType,
                            actionType: actionType,
                            includeIdentifier: true
                        )
                    )
                }
            }
        } else if let requestMethods, let condition, !isRuleForAllowAllRequests {
            for case let requestMethod as String in requestMethods {
                let modifiedConditions = modifiedCondition(condition, requestMethod: requestMethod)
                convertedRules.addObjects(
                    from: convertRules(
                        condition: modifiedConditions,
                        webKitActionType: webKitActionType,
                        actionType: actionType,
                        includeIdentifier: true
                    )
                )
            }
        } else {
            convertedRules.addObjects(
                from: convertRules(
                    condition: condition,
                    webKitActionType: webKitActionType,
                    actionType: actionType,
                    includeIdentifier: true
                )
            )
        }

        return convertedRules
    }

    @objc(sortOrderComparedToRule:)
    func sortOrderCompared(to rule: _WKWebExtensionDeclarativeNetRequestRule) -> ComparisonResult {
        if priority < rule.priority {
            return .orderedDescending
        }
        if priority > rule.priority {
            return .orderedAscending
        }

        let actionTypePriority = self.actionTypePriority
        let otherActionTypePriority = rule.actionTypePriority
        if actionTypePriority < otherActionTypePriority {
            return .orderedDescending
        }
        if actionTypePriority > otherActionTypePriority {
            return .orderedAscending
        }

        if actionTypePriority == DeclarativeNetRequestRuleActionType.redirect.rawValue {
            if declarationOrder > rule.declarationOrder {
                return .orderedAscending
            }
            if declarationOrder < rule.declarationOrder {
                return .orderedDescending
            }
        }

        return .orderedSame
    }

    @objc
    var ruleDescription: String {
        let properties = NSMutableDictionary()
        properties["id"] = NSNumber(value: ruleID)
        properties["priority"] = NSNumber(value: priority)
        properties["action"] = actionDictionary
        properties["condition"] = conditionDictionary

        let address = String(UInt(bitPattern: ObjectIdentifier(self)), radix: 16)
        return "<\(NSStringFromClass(type(of: self))):0x\(address) \(properties)>"
    }
}

// MARK: Validation

extension _WKWebExtensionDeclarativeNetRequestRule {
    private func setUp(from ruleDictionary: NSDictionary?, rulesetID: String) throws(InvalidRule) {
        guard let ruleDictionary, let ruleID = (ruleDictionary[declarativeNetRequestRuleIDKey] as? NSNumber)?.intValue, ruleID != 0 else {
            throw .missingRuleID
        }

        try validate(
            ruleDictionary,
            ruleID: ruleID,
            requiredKeys: ruleRequiredKeys,
            keyTypes: ruleKeyTypes
        )

        let priority = (ruleDictionary[declarativeNetRequestRulePriorityKey] as? NSNumber)?.intValue ?? 1

        if ruleID < 1 {
            throw InvalidRule(ruleID: ruleID, reason: "Rule id must be non-negative.")
        }

        if priority < 1 {
            throw InvalidRule(ruleID: ruleID, reason: "Rule priority must be non-negative.")
        }

        let action = nonEmptyDictionary(ruleDictionary[declarativeNetRequestRuleActionKey])
        try validate(
            action,
            ruleID: ruleID,
            requiredKeys: actionRequiredKeys,
            keyTypes: actionKeyTypes
        )

        let actionTypeValue = action?[declarativeNetRequestRuleActionTypeKey]
        guard let action, let chromeActionType = actionTypeValue as? String,
            let actionType = DeclarativeNetRequestRuleActionType(chromeName: chromeActionType)
        else {
            throw InvalidRule(ruleID: ruleID, reason: "`\(formatted(actionTypeValue))` is not a supported action type.")
        }

        var condition = nonEmptyDictionary(ruleDictionary[declarativeNetRequestRuleConditionKey])
        try validate(
            condition,
            ruleID: ruleID,
            requiredKeys: conditionRequiredKeys,
            keyTypes: conditionKeyTypes
        )

        if let validCondition = condition {
            condition = try validateCondition(validCondition, ruleID: ruleID, actionType: actionType)
        } else if actionType == .allowAllRequests {
            throw InvalidRule(ruleID: ruleID, reason: "A rule with the `allowAllRequests` action type must have the `resourceTypes` key.")
        }

        if actionType == .redirect {
            try validateRedirect(action, condition: condition, ruleID: ruleID)
        }

        if actionType == .modifyHeaders {
            try validateModifyHeaders(action, ruleID: ruleID)
        }

        self.ruleID = ruleID
        self.rulesetID = rulesetID
        self.priority = priority
        actionDictionary = action
        actionTypePriority = actionType.rawValue
        conditionDictionary = condition
    }

    // Returns the condition with the resource types WebKit does not support removed.
    private func validateCondition(
        _ condition: NSDictionary,
        ruleID: Int,
        actionType: DeclarativeNetRequestRuleActionType
    ) throws(InvalidRule) -> NSDictionary {
        if condition[declarativeNetRequestRuleConditionRegexFilterKey] != nil
            && condition[declarativeNetRequestRuleConditionURLFilterKey] != nil
        {
            throw InvalidRule(ruleID: ruleID, reason: "Define only one of the `regexFilter` or `urlFilter` keys.")
        }

        if let regexFilter = condition[declarativeNetRequestRuleConditionRegexFilterKey] as? String {
            if !regexFilter.canBeConverted(to: .ascii) {
                throw InvalidRule(ruleID: ruleID, reason: "`regexFilter` cannot contain non-ASCII characters.")
            }

            if !API.ContentRuleList.supportsRegularExpression(WTF.String(regexFilter as NSString)) {
                throw InvalidRule(ruleID: ruleID, reason: "`regexFilter` is not a supported regular expression.")
            }
        }

        if let urlFilter = condition[declarativeNetRequestRuleConditionURLFilterKey] as? String, !urlFilter.canBeConverted(to: .ascii) {
            throw InvalidRule(ruleID: ruleID, reason: "`urlFilter` cannot contain non-ASCII characters.")
        }

        if condition[declarativeNetRequestRuleConditionResourceTypeKey] != nil
            && condition[declarativeNetRequestRuleConditionExcludedResourceTypesKey] != nil
        {
            throw InvalidRule(ruleID: ruleID, reason: "Define only one of the `resourceTypes` or `excludedResourceTypes` keys.")
        }

        var condition = condition
        var resourceTypes = condition[declarativeNetRequestRuleConditionResourceTypeKey] as? NSArray
        if let givenResourceTypes = resourceTypes {
            if givenResourceTypes.count == 0 {
                throw InvalidRule(ruleID: ruleID, reason: "`resourceTypes` cannot be an empty array.")
            }

            // The array of the supported types is in WebKit's names.
            let supportedResourceTypes = convertedResourceTypes(forChromeResourceTypes: Array(givenResourceTypes))
            if supportedResourceTypes.count != givenResourceTypes.count {
                let modifiedCondition = condition.mutableDictionaryCopy
                modifiedCondition[declarativeNetRequestRuleConditionResourceTypeKey] = supportedResourceTypes
                condition = modifiedCondition
                resourceTypes = supportedResourceTypes as NSArray
            }

            if supportedResourceTypes.isEmpty {
                throw InvalidRule(ruleID: ruleID, reason: "The value in the `resourceTypes` array is invalid.")
            }
        }

        if actionType == .allowAllRequests {
            guard let resourceTypes else {
                throw InvalidRule(
                    ruleID: ruleID,
                    reason: "A rule with the `allowAllRequests` action type must have the `resourceTypes` key."
                )
            }

            for resourceType in resourceTypes {
                let resourceType = formatted(resourceType)
                if resourceType != "main_frame" && resourceType != "sub_frame" {
                    throw InvalidRule(
                        ruleID: ruleID,
                        reason: "`\(resourceType)` is not a valid resource type for the `allowAllRequests` action type."
                    )
                }
            }
        }

        if let domainType = condition[declarativeNetRequestRuleConditionDomainTypeKey] as? String,
            chromeDomainTypeToWebKitDomainType[domainType] == nil
        {
            throw InvalidRule(ruleID: ruleID, reason: "`\(domainType)` is not a valid domain type.")
        }

        for key in [declarativeNetRequestRuleConditionDomainsKey, ruleConditionRequestDomainsKey] {
            if let domains = condition[key] as? NSArray, !isArrayOfDomainsValid(domains) {
                throw InvalidRule(ruleID: ruleID, reason: "`\(key)` must be non-empty and cannot contain non-ASCII characters.")
            }
        }

        for key in [declarativeNetRequestRuleConditionExcludedDomainsKey, ruleConditionExcludedRequestDomainsKey] {
            if let excludedDomains = condition[key] as? NSArray, !isArrayOfExcludedDomainsValid(excludedDomains) {
                throw InvalidRule(ruleID: ruleID, reason: "`\(key)` cannot contain non-ASCII characters.")
            }
        }

        if let initiatorDomains = condition[ruleConditionInitiatorDomainsKey] as? NSArray, !isArrayOfDomainsValid(initiatorDomains) {
            throw InvalidRule(ruleID: ruleID, reason: "`initiatorDomains` must be non-empty and cannot contain non-ASCII characters.")
        }

        if let excludedInitiatorDomains = condition[ruleConditionExcludedInitiatorDomainsKey] as? NSArray,
            !isArrayOfExcludedDomainsValid(excludedInitiatorDomains)
        {
            throw InvalidRule(ruleID: ruleID, reason: "`excludedInitiatorDomains` cannot contain non-ASCII characters.")
        }

        for key in [declarativeNetRequestRuleConditionRequestMethodsKey, declarativeNetRequestRuleConditionExcludedRequestMethodsKey] {
            if let requestMethods = condition[key] as? NSArray, !isArrayOfRequestMethodsValid(requestMethods) {
                throw InvalidRule(ruleID: ruleID, reason: "`\(key)` must be non-empty and can only contain \(validRequestMethodsString).")
            }
        }

        return condition
    }

    private func validateRedirect(_ action: NSDictionary, condition: NSDictionary?, ruleID: Int) throws(InvalidRule) {
        let redirectDictionary = action[declarativeNetRequestRuleActionRedirect] as? NSDictionary
        let urlString = nonEmptyString(redirectDictionary?[declarativeNetRequestRuleRedirectURL])
        let extensionPathString = nonEmptyString(redirectDictionary?[declarativeNetRequestRuleRedirectExtensionPath])
        let regexSubstitutionString = nonEmptyString(redirectDictionary?[declarativeNetRequestRuleRedirectRegexSubstitution])
        let transformDictionary = redirectDictionary?[declarativeNetRequestRuleRedirectTransform] as? NSDictionary

        if urlString == nil && extensionPathString == nil && transformDictionary == nil && regexSubstitutionString == nil {
            throw InvalidRule(
                ruleID: ruleID,
                reason: "`redirect` is missing either a `url`, `extensionPath`, `regexSubstitution`, or `transform` key."
            )
        }

        // FIXME: rdar://105890168 (declarativeNetRequest: Only allow one of transform, url, extensionPath or regexSubstitution in redirect actions)

        if let urlString {
            guard let url = NSURL(string: urlString as String) else {
                throw InvalidRule(ruleID: ruleID, reason: "`redirect` specified an invalid or empty `url`.")
            }

            if !WTF.URL(url).protocolIsInHTTPFamily() {
                throw InvalidRule(ruleID: ruleID, reason: "`redirect` specified a non-HTTP `url`.")
            }
        }

        if regexSubstitutionString != nil && condition?[declarativeNetRequestRuleConditionRegexFilterKey] == nil {
            throw InvalidRule(ruleID: ruleID, reason: "`redirect` specified a `regexSubstitution` without a `regexFilter` condition.")
        }

        if let extensionPathString, !extensionPathString.hasPrefix("/") {
            throw InvalidRule(ruleID: ruleID, reason: "`redirect` specified an `extensionPath` without a '/' prefix.")
        }

        guard let transformDictionary else {
            return
        }

        if transformDictionary.count == 0 {
            throw InvalidRule(ruleID: ruleID, reason: "`redirect` specified an invalid or empty `transform`.")
        }

        try validate(
            transformDictionary,
            ruleID: ruleID,
            reasonPrefix: "`redirect` specified an invalid `transform`. ",
            requiredKeys: transformRequiredKeys,
            keyTypes: transformKeyTypes
        )

        guard let queryTransformDictionary = transformDictionary[declarativeNetRequestRuleURLTransformQueryTransform] as? NSDictionary
        else {
            return
        }

        if queryTransformDictionary.count == 0 {
            throw InvalidRule(ruleID: ruleID, reason: "`transform` specified an invalid or empty `queryTransform`.")
        }

        try validate(
            queryTransformDictionary,
            ruleID: ruleID,
            reasonPrefix: "`transform` specified an invalid `queryTransform`. ",
            requiredKeys: queryTransformRequiredKeys,
            keyTypes: queryTransformKeyTypes
        )

        if let removeParamsArray = queryTransformDictionary[declarativeNetRequestRuleQueryTransformRemoveParams] as? NSArray,
            removeParamsArray.count == 0
        {
            throw InvalidRule(ruleID: ruleID, reason: "`queryTransform` specified an invalid or empty `removeParams`.")
        }

        guard let addOrReplaceParamsArray = queryTransformDictionary[declarativeNetRequestRuleQueryTransformAddOrReplaceParams] as? NSArray
        else {
            return
        }

        if addOrReplaceParamsArray.count == 0 {
            throw InvalidRule(ruleID: ruleID, reason: "`queryTransform` specified an invalid or empty `addOrReplaceParams`.")
        }

        for addOrReplaceParamsDictionary in addOrReplaceParamsArray {
            try validate(
                addOrReplaceParamsDictionary,
                ruleID: ruleID,
                reasonPrefix: "`queryTransform` specified an invalid `addOrReplaceParams`. ",
                requiredKeys: addOrReplaceParamsRequiredKeys,
                keyTypes: addOrReplaceParamsKeyTypes
            )
        }
    }

    private func validateModifyHeaders(_ action: NSDictionary, ruleID: Int) throws(InvalidRule) {
        let requestHeadersInfo = action[declarativeNetRequestRuleRequestHeadersKey] as? NSArray
        let responseHeadersInfo = action[declarativeNetRequestRuleResponseHeadersKey] as? NSArray

        if requestHeadersInfo == nil && responseHeadersInfo == nil {
            throw InvalidRule(ruleID: ruleID, reason: "A modifyHeaders rule must have `requestHeaders` or `responseHeaders` set.")
        }

        if requestHeadersInfo?.count == 0 || responseHeadersInfo?.count == 0 {
            throw InvalidRule(ruleID: ruleID, reason: "The arrays specified by `requestHeaders` or `responseHeaders` must be non-empty.")
        }

        for headerInfo in requestHeadersInfo ?? NSArray() {
            try validateHeaderInfo(headerInfo, ruleID: ruleID, isRequestHeader: true)
        }

        for headerInfo in responseHeadersInfo ?? NSArray() {
            try validateHeaderInfo(headerInfo, ruleID: ruleID, isRequestHeader: false)
        }
    }

    private func validateHeaderInfo(_ headerInfo: Any, ruleID: Int, isRequestHeader: Bool) throws(InvalidRule) {
        try validate(
            headerInfo,
            ruleID: ruleID,
            reasonPrefix: "One of the headers dictionaries is not formatted correctly. ",
            requiredKeys: headerInfoRequiredKeys,
            keyTypes: headerInfoKeyTypes
        )

        let headerInfo = headerInfo as? NSDictionary
        let operationType = headerInfo?[declarativeNetRequestRuleHeaderOperationKey] as? String
        let isSetOperation = operationType == "set"
        let isAppendOperation = operationType == "append"
        let isRemoveOperation = operationType == "remove"

        if !isSetOperation && !isAppendOperation && !isRemoveOperation {
            throw InvalidRule(ruleID: ruleID, reason: "`\(formatted(operationType))` is not a recognized header operation.")
        }

        guard let headerName = headerInfo?[declarativeNetRequestRuleHeaderKey] as? String,
            WebCore.isValidHTTPToken(WTF.String(headerName as NSString))
        else {
            throw InvalidRule(
                ruleID: ruleID,
                reason: "The header `\(formatted(headerInfo?[declarativeNetRequestRuleHeaderKey]))` is not recognized."
            )
        }

        let headerValue = headerInfo?[declarativeNetRequestRuleHeaderValueKey] as? String
        if isRemoveOperation && headerValue != nil {
            throw InvalidRule(ruleID: ruleID, reason: "Do not provide a value when removing a header.")
        }

        if (isSetOperation || isAppendOperation) && headerValue == nil {
            throw InvalidRule(ruleID: ruleID, reason: "You must provide a value when modifying a header.")
        }

        if let headerValue, !isHeaderValueValid(headerValue) {
            throw InvalidRule(ruleID: ruleID, reason: "The value for the header `\(headerName)` is not valid.")
        }

        if isRequestHeader && (isSetOperation || isAppendOperation)
            && WebCore.isRequestHeaderUnsafeToModifyForString(
                WTF.String(headerName as NSString),
                headerValue.map { WTF.String($0 as NSString) } ?? WTF.String()
            )
        {
            throw InvalidRule(ruleID: ruleID, reason: "The request header `\(headerName)` cannot be modified.")
        }

        if isRequestHeader && isAppendOperation && !WebCore.canAppendToRequestHeader(WTF.String(headerName as NSString)) {
            throw InvalidRule(ruleID: ruleID, reason: "The request header `\(headerName)` does not support the `append` operation.")
        }
    }

    private func validate(
        _ dictionary: Any?,
        ruleID: Int,
        reasonPrefix: String = "",
        requiredKeys: NSArray,
        keyTypes: NSDictionary
    ) throws(InvalidRule) {
        if let reason = Self.validationError(forDictionary: dictionary, requiredKeys: requiredKeys, keyTypes: keyTypes) {
            throw InvalidRule(ruleID: ruleID, reason: reasonPrefix + reason)
        }
    }
}

// MARK: Translation

extension _WKWebExtensionDeclarativeNetRequestRule {
    private func convertRules(
        condition: NSDictionary?,
        webKitActionType: String,
        actionType: DeclarativeNetRequestRuleActionType,
        includeIdentifier: Bool
    ) -> [NSDictionary] {
        var convertedRules: [NSDictionary] = []

        if let condition,
            condition[ruleConditionInitiatorDomainsKey] != nil && condition[ruleConditionExcludedInitiatorDomainsKey] != nil
                && actionType != .allowAllRequests
        {
            // If a rule specifies both initiatorDomains and excludedInitiatorDomains, we need to turn that into two rules.
            // We create the first rule as an ignore-following-rules rule using if-frame-url instead of unless-frame-url.
            // The second rule will have the initiatorDomains implemented as normal (using if-frame-url).
            let modifiedCondition = condition.mutableDictionaryCopy
            modifiedCondition[ruleConditionInitiatorDomainsKey] = modifiedCondition[ruleConditionExcludedInitiatorDomainsKey]
            modifiedCondition[ruleConditionExcludedInitiatorDomainsKey] = nil
            convertedRules.append(
                webKitRule(
                    webKitActionType: "ignore-following-rules",
                    actionType: actionType,
                    condition: modifiedCondition,
                    includeIdentifier: false
                )
            )
        }

        convertedRules.append(
            webKitRule(
                webKitActionType: webKitActionType,
                actionType: actionType,
                condition: condition,
                includeIdentifier: includeIdentifier
            )
        )

        if webKitActionType == "make-https" {
            convertedRules.append(
                webKitRule(
                    webKitActionType: "ignore-following-rules",
                    actionType: actionType,
                    condition: condition,
                    includeIdentifier: false
                )
            )
        }

        return convertedRules
    }

    private func webKitRule(
        webKitActionType: String,
        actionType: DeclarativeNetRequestRuleActionType,
        condition: NSDictionary?,
        includeIdentifier: Bool
    ) -> NSDictionary {
        let actionDictionary = NSMutableDictionary(object: webKitActionType, forKey: webKitKeyType)
        let triggerDictionary = NSMutableDictionary()
        let isCaseSensitive = condition?[declarativeNetRequestRuleConditionCaseSensitiveKey] as? NSNumber ?? NSNumber(value: false)
        let convertedRule = NSMutableDictionary(
            objects: [actionDictionary, triggerDictionary],
            forKeys: [webKitKeyAction, webKitKeyTrigger]
        )

        #if ENABLE_DNR_ON_RULE_MATCHED_DEBUG
        if includeIdentifier {
            convertedRule["_identifier"] = NSNumber(value: ruleID)
            convertedRule["_rulesetIdentifier"] = rulesetID
        }
        #endif

        if actionType == .allowAllRequests {
            triggerDictionary[webKitKeyUrlFilter] = ".*"

            if (condition?[declarativeNetRequestRuleConditionResourceTypeKey] as? NSArray)?.contains("main_frame") == true {
                triggerDictionary[webKitKeyIfTopUrl] = [urlFilterRegex(for: condition)]
            } else {
                // FIXME: rdar://154124673 (dNR: fix sub_frame resourceType allowAllRequests rules)
                triggerDictionary[webKitKeyIfFrameUrl] = [urlFilterRegex(for: condition)]
                triggerDictionary[webKitKeyLoadContext] = ["child-frame"]
            }

            return convertedRule.copy() as? NSDictionary ?? convertedRule
        }

        triggerDictionary[webKitKeyUrlFilter] = urlFilterRegex(for: condition)

        // WebKit defaults `url-filter-is-case-sensitive` to `NO`, so we only need to include for `YES`.
        if isCaseSensitive.boolValue {
            triggerDictionary[webKitKeyUrlFilterIsCaseSensitive] = isCaseSensitive
        }

        let action = self.actionDictionary as? NSDictionary
        if actionType == .modifyHeaders {
            actionDictionary[webKitKeyRequestHeaders] = action?[declarativeNetRequestRuleRequestHeadersKey]
            actionDictionary[webKitKeyResponseHeaders] = action?[declarativeNetRequestRuleResponseHeadersKey]
            actionDictionary[webKitKeyPriority] = NSNumber(value: priority)
        }

        if actionType == .redirect {
            actionDictionary[webKitKeyPriority] = NSNumber(value: priority)
            actionDictionary[webKitKeyRedirect] = webKitRedirect(for: action?[declarativeNetRequestRuleActionRedirect] as? NSDictionary)
        }

        triggerDictionary[webKitKeyResourceType] = convertedResourceTypes(forChromeResourceTypes: allChromeResourceTypes(for: condition))

        if let domainType = condition?[declarativeNetRequestRuleConditionDomainTypeKey] as? String,
            let webKitDomainType = chromeDomainTypeToWebKitDomainType[domainType]
        {
            triggerDictionary[webKitKeyLoadType] = [webKitDomainType]
        }

        if let domains = condition?[declarativeNetRequestRuleConditionDomainsKey] as? NSArray {
            triggerDictionary[webKitKeyIfDomain] = domains.map(includingSubdomains)
        } else if let excludedDomains = condition?[declarativeNetRequestRuleConditionExcludedDomainsKey] as? NSArray {
            triggerDictionary[webKitKeyUnlessDomain] = excludedDomains.map(includingSubdomains)
        }

        if let domains = condition?[ruleConditionInitiatorDomainsKey] as? NSArray {
            triggerDictionary[webKitKeyIfFrameUrl] = domains.map(urlRegex)
        } else if let excludedDomains = condition?[ruleConditionExcludedInitiatorDomainsKey] as? NSArray {
            triggerDictionary[webKitKeyUnlessFrameUrl] = excludedDomains.map(urlRegex)
        }

        if let requestMethod = condition?[declarativeNetRequestRuleConditionRequestMethodsKey] {
            triggerDictionary[webKitKeyRequestMethod] = requestMethod
        }

        return convertedRule.copy() as? NSDictionary ?? convertedRule
    }

    private func webKitRedirect(for inputRedirectDictonary: NSDictionary?) -> NSMutableDictionary {
        let outputRedirectDictonary = NSMutableDictionary()

        outputRedirectDictonary["url"] = inputRedirectDictonary?[declarativeNetRequestRuleRedirectURL]
        outputRedirectDictonary["regex-substitution"] = inputRedirectDictonary?[declarativeNetRequestRuleRedirectRegexSubstitution]
        outputRedirectDictonary["extension-path"] = inputRedirectDictonary?[declarativeNetRequestRuleRedirectExtensionPath]

        let transformDictonary = (inputRedirectDictonary?[declarativeNetRequestRuleRedirectTransform] as? NSDictionary)?
            .mutableDictionaryCopy
        let queryTransformDictonary = (transformDictonary?[declarativeNetRequestRuleURLTransformQueryTransform] as? NSDictionary)?
            .mutableDictionaryCopy
        let addOrReplaceParamsArray = queryTransformDictonary?[declarativeNetRequestRuleQueryTransformAddOrReplaceParams] as? NSArray
        let removeParamsArray = queryTransformDictonary?[declarativeNetRequestRuleQueryTransformRemoveParams]

        transformDictonary?[webKitKeyQueryTransform] = queryTransformDictonary
        transformDictonary?[declarativeNetRequestRuleURLTransformQueryTransform] = nil

        queryTransformDictonary?[webKitKeyAddOrReplaceParameters] = addOrReplaceParamsArray?.map(webKitAddOrReplaceParameters)
        queryTransformDictonary?[declarativeNetRequestRuleQueryTransformAddOrReplaceParams] = nil

        queryTransformDictonary?[webKitKeyRemoveParameters] = removeParamsArray
        queryTransformDictonary?[declarativeNetRequestRuleQueryTransformRemoveParams] = nil

        outputRedirectDictonary["transform"] = transformDictonary

        return outputRedirectDictonary
    }

    private func allChromeResourceTypes(for condition: NSDictionary?) -> [Any] {
        let includedResourceTypes = condition?[declarativeNetRequestRuleConditionResourceTypeKey] as? NSArray
        let excludedResourceTypes = condition?[declarativeNetRequestRuleConditionExcludedResourceTypesKey] as? NSArray
        if let includedResourceTypes {
            return NSSet(array: Array(includedResourceTypes)).allObjects
        }

        guard let excludedResourceTypes else {
            return resourcesToTargetWhenNoneAreSpecifiedInRule
        }

        return resourceTypes(excluding: Array(excludedResourceTypes))
    }

    private func convertedResourceTypes(forChromeResourceTypes chromeResourceTypes: [Any]) -> [String] {
        // FIXME: Handle all the other resource types:
        //   <rdar://71868297> Adopt WebKit's version of csp_report.
        //   <rdar://75042795> Adopt WebKit's version of object.
        chromeResourceTypes.compactMap { resourceType in
            (resourceType as? String).flatMap { chromeResourceTypeToWebKitResourceType[$0] }
        }
    }
}

// MARK: Helpers

// The keys of WebKit's rule format, as NSStrings made once: a String literal used as an NSDictionary key is bridged
// on each use.
private let webKitKeyAction: NSString = "action"
private let webKitKeyAddOrReplaceParameters: NSString = "add-or-replace-parameters"
private let webKitKeyIfDomain: NSString = "if-domain"
private let webKitKeyIfFrameUrl: NSString = "if-frame-url"
private let webKitKeyIfTopUrl: NSString = "if-top-url"
private let webKitKeyLoadContext: NSString = "load-context"
private let webKitKeyLoadType: NSString = "load-type"
private let webKitKeyPriority: NSString = "priority"
private let webKitKeyQueryTransform: NSString = "query-transform"
private let webKitKeyRedirect: NSString = "redirect"
private let webKitKeyRemoveParameters: NSString = "remove-parameters"
private let webKitKeyReplaceOnly: NSString = "replace-only"
private let webKitKeyRequestHeaders: NSString = "request-headers"
private let webKitKeyRequestMethod: NSString = "request-method"
private let webKitKeyResourceType: NSString = "resource-type"
private let webKitKeyResponseHeaders: NSString = "response-headers"
private let webKitKeyTrigger: NSString = "trigger"
private let webKitKeyType: NSString = "type"
private let webKitKeyUnlessDomain: NSString = "unless-domain"
private let webKitKeyUnlessFrameUrl: NSString = "unless-frame-url"
private let webKitKeyUrlFilter: NSString = "url-filter"
private let webKitKeyUrlFilterIsCaseSensitive: NSString = "url-filter-is-case-sensitive"

extension NSDictionary {
    fileprivate var mutableDictionaryCopy: NSMutableDictionary {
        mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary(dictionary: self)
    }
}

// What `%@` prints for the value: its description, or (null).
private func formatted(_ value: Any?) -> String {
    guard let value else {
        return "(null)"
    }
    return String(describing: value as AnyObject)
}

private func nonEmptyDictionary(_ value: Any?) -> NSDictionary? {
    guard let dictionary = value as? NSDictionary, dictionary.count != 0 else {
        return nil
    }
    return dictionary
}

private func nonEmptyString(_ value: Any?) -> NSString? {
    guard let string = value as? NSString, string.length != 0 else {
        return nil
    }
    return string
}

// The Chrome resource types but `excludedResourceTypes`, in the order a mutable copy of an NSDictionary of them
// enumerates its keys.
private func resourceTypes(excluding excludedResourceTypes: [Any]) -> [String] {
    let allResourceTypes = NSDictionary(objects: webKitResourceTypes, forKeys: chromeResourceTypes.map { $0 as NSString })
        .mutableDictionaryCopy
    for resourceType in excludedResourceTypes {
        allResourceTypes.removeObject(forKey: resourceType)
    }
    return allResourceTypes.allKeys.compactMap { $0 as? String }
}

private func modifiedCondition(_ condition: NSDictionary, urlFilter: String) -> NSDictionary {
    let modifiedCondition = condition.mutableDictionaryCopy
    modifiedCondition[declarativeNetRequestRuleConditionURLFilterKey] = urlFilter
    modifiedCondition[declarativeNetRequestRuleConditionRegexFilterKey] = nil
    modifiedCondition[ruleConditionRequestDomainsKey] = nil
    modifiedCondition[ruleConditionExcludedRequestDomainsKey] = nil
    return modifiedCondition
}

private func modifiedCondition(_ condition: NSDictionary, requestMethod: String) -> NSDictionary {
    let modifiedCondition = condition.mutableDictionaryCopy
    modifiedCondition[declarativeNetRequestRuleConditionRequestMethodsKey] = requestMethod
    modifiedCondition[declarativeNetRequestRuleConditionExcludedRequestMethodsKey] = nil
    return modifiedCondition
}

private func urlFilterRegex(for condition: NSDictionary?) -> Any {
    regexURLFilter(forChromeURLFilter: condition?[declarativeNetRequestRuleConditionURLFilterKey] as? NSString)
        ?? condition?[declarativeNetRequestRuleConditionRegexFilterKey]
        ?? ".*"
}

private func includingSubdomains(_ domain: Any) -> Any {
    guard let domain = domain as? NSString, !domain.hasPrefix("*") else {
        return domain
    }
    return "*" + (domain as String)
}

private func urlRegex(_ domain: Any) -> Any {
    "^[^:]+://+([^:/]+\\.)?" + WebKit.escapeCharactersInString(formatted(domain), "*?+[(){}^$|\\.") + "/.*"
}

private func webKitAddOrReplaceParameters(_ addOrReplaceParams: Any) -> Any {
    guard let addOrReplaceParamsDictionary = addOrReplaceParams as? NSDictionary,
        let replaceOnly = addOrReplaceParamsDictionary[declarativeNetRequestRuleAddOrReplaceParamsReplaceOnly]
    else {
        return addOrReplaceParams
    }

    let modifiedCopy = addOrReplaceParamsDictionary.mutableDictionaryCopy

    modifiedCopy[webKitKeyReplaceOnly] = replaceOnly
    modifiedCopy[declarativeNetRequestRuleAddOrReplaceParamsReplaceOnly] = nil

    return modifiedCopy
}

private func isHeaderValueValid(_ headerValue: String) -> Bool {
    // A header value can't contain NUL, CR or LF.
    !headerValue.utf16.contains { $0 == 0 || $0 == 0x0D || $0 == 0x0A }
}

private func isArrayOfDomainsValid(_ domains: NSArray) -> Bool {
    domains.count != 0 && isArrayOfExcludedDomainsValid(domains)
}

private func isArrayOfExcludedDomainsValid(_ excludedDomains: NSArray) -> Bool {
    excludedDomains.allSatisfy { ($0 as? String)?.canBeConverted(to: .ascii) == true }
}

// The valid request methods, in the order an NSSet of them enumerates them in.
private var validRequestMethodsString: String {
    let validRequestMethodsArray = NSSet(array: validRequestMethods).allObjects.map(formatted)
    return "\(validRequestMethodsArray.dropLast().joined(separator: ", ")), and \(validRequestMethodsArray.last ?? "(null)")"
}

private func isArrayOfRequestMethodsValid(_ requestMethods: NSArray) -> Bool {
    requestMethods.count != 0
        && requestMethods.allSatisfy { requestMethod in
            guard let requestMethod = requestMethod as? String else {
                return false
            }
            return validRequestMethods.contains(requestMethod)
        }
}

private func findLongestCommonSubstring(_ string1: NSString, _ string2: NSString) -> NSString? {
    let characters1 = Array((string1 as String).utf16)
    let characters2 = Array((string2 as String).utf16)
    guard !characters1.isEmpty && !characters2.isEmpty else {
        return nil
    }

    var longestCommonSubstring = (location: 0, length: 0)
    for i in characters1.indices {
        for j in characters2.indices where characters1[i] == characters2[j] {
            var k = 1
            while i + k < characters1.count && j + k < characters2.count && characters1[i + k] == characters2[j + k] {
                k += 1
            }

            if k > longestCommonSubstring.length {
                longestCommonSubstring = (i, k)
            }
        }
    }

    guard longestCommonSubstring.length != 0 else {
        return nil
    }
    return string1.substring(with: NSRange(location: longestCommonSubstring.location, length: longestCommonSubstring.length)) as NSString
}

private func combine(requestDomain: NSString, urlFilter: NSString?) -> String {
    // If we don't have a URL filter, just return the request domain; there's nothing to combine here.
    // Also add the domain name anchor to make sure that the request domain only matches domains though.
    guard let urlFilter else {
        return "||" + (requestDomain as String)
    }

    // If the URL filter contains the request domain, we can just use the URL filter.
    //
    // E.g.
    // requestDomain = com, urlFilter = .com/foo/bar, result = \\.com/foo/bar
    var trimmedFilter = urlFilter
    while trimmedFilter.hasPrefix(".") {
        trimmedFilter = trimmedFilter.substring(from: 1) as NSString
    }

    let anchoredURLFilter = urlFilter.hasPrefix("||") ? urlFilter as String : "||" + (urlFilter as String)
    if trimmedFilter.hasPrefix(requestDomain as String) {
        return anchoredURLFilter
    }

    // If part of the request domain is in the URL filter, insert the entire request domain into the URL filter at that place.
    //
    // E.g.
    // requestDomain = foo.com, urlFilter = foo.*/bar/baz, result = foo.com*/bar/baz
    // requestDomain = foo.com, urlFilter = bar-*.com^, result = bar-*foo.com^
    if let longestCommonSubstring = findLongestCommonSubstring(requestDomain, urlFilter), longestCommonSubstring.length > 1 {
        let modifiedURLFilter = anchoredURLFilter as NSString
        return modifiedURLFilter.replacingCharacters(
            in: modifiedURLFilter.range(of: longestCommonSubstring as String),
            with: requestDomain as String
        )
    }

    // If the URL filter is prefixed with the domain name anchor or ://, we need to append/insert the request domain into the URL filter.
    //
    // E.g.
    // requestDomain = com, urlFilter = ||foo, result = ||foo*com
    // requestDomain = com, urlFilter = ://www., result = ://www.*com
    // requestDomain = com, urlFilter = ://www.*/foo/bar, result = ://www.*com/foo/bar
    if urlFilter.hasPrefix("||") || urlFilter.hasPrefix("://") {
        if (urlFilter.replacingOccurrences(of: "://", with: "") as NSString).contains("/") {
            var urlFilterParts = (urlFilter.substring(from: 3) as NSString).components(separatedBy: "/")
            let firstPart = urlFilterParts[0] as NSString
            urlFilterParts[0] =
                firstPart.hasSuffix("*")
                ? (firstPart as String) + (requestDomain as String) : (firstPart as String) + "*" + (requestDomain as String)

            return "://" + urlFilterParts.joined(separator: "/")
        }

        return urlFilter.hasSuffix("*")
            ? (urlFilter as String) + (requestDomain as String) : (urlFilter as String) + "*" + (requestDomain as String)
    }

    // Otherwise, we can just combine the request domain and URL filter with a wildcard character sandwiched in between.
    //
    // E.g.
    // requestDomain = com, urlFilter = /foo/bar, result = com*/foo/bar
    // requestDomain = com, urlFilter = &foo=bar|, result = com*&foo=bar|
    return "||" + (requestDomain as String) + "*" + (urlFilter as String)
}

private func regexURLFilter(forChromeURLFilter chromeURLFilter: NSString?) -> String? {
    guard var chromeURLFilter, chromeURLFilter.length != 0 else {
        return nil
    }

    // Documentation: https://developer.chrome.com/docs/extensions/reference/declarativeNetRequest/

    // Supported special characters:
    // '*' : Wildcard: Matches any number of characters.
    // '|' : Left/right anchor: If used at either end of the pattern, specifies the beginning/end of the url respectively.
    // '||' : Domain name anchor: If used at the beginning of the pattern, specifies the start of a (sub-)domain of the URL.
    // '^' : Separator character: This matches anything except a letter, a digit or one of the following: _ - . %.

    // Therefore urlFilter is composed of the following parts: (optional Left/Domain name anchor) + pattern + (optional Right anchor).
    // All other regex special characters are escaped in the pattern.

    let hasDomainNameAnchor = chromeURLFilter.hasPrefix("||")
    if hasDomainNameAnchor {
        chromeURLFilter = chromeURLFilter.substring(from: 2) as NSString
    }

    let hasStartAnchor = !hasDomainNameAnchor && chromeURLFilter.hasPrefix("|")
    if hasStartAnchor {
        chromeURLFilter = chromeURLFilter.substring(from: 1) as NSString
    }

    let hasEndAnchor = chromeURLFilter.hasSuffix("|")
    if hasEndAnchor {
        chromeURLFilter = chromeURLFilter.substring(to: chromeURLFilter.length - 1) as NSString
    }

    var regexFilter: String = WebKit.escapeCharactersInString(chromeURLFilter as String, "?+[(){}$|\\.")

    regexFilter = regexFilter.replacingOccurrences(of: "*", with: ".*")
    regexFilter = regexFilter.replacingOccurrences(of: "^", with: "[^a-zA-Z0-9_.%-]")

    if hasDomainNameAnchor {
        regexFilter = "^[^:]+://+([^:/]+\\.)?" + regexFilter
    }

    if hasStartAnchor {
        regexFilter = "^" + regexFilter
    }

    if hasEndAnchor {
        regexFilter += "$"
    }

    return regexFilter
}

#endif // ENABLE_WK_WEB_EXTENSIONS
