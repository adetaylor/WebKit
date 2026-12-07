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
import WebKit_Internal
import WebKit_Private._WKWebExtensionDeclarativeNetRequestRule
import WebKit_Private._WKWebExtensionDeclarativeNetRequestTranslator

private let maximumNumberOfDeclarativeNetRequestErrorsToSurface = 50

@objc(WKSwiftMembers)
@implementation
extension _WKWebExtensionDeclarativeNetRequestTranslator {
    @objc(translatedRules:errors:)
    class func translatedRules(_ jsonObjects: Any, errors: NSMutableArray) -> NSMutableArray {
        let translatedRules = NSMutableArray()
        guard let jsonObjects = jsonObjects as? NSDictionary else {
            return translatedRules
        }

        var allValidatedRules: [_WKWebExtensionDeclarativeNetRequestRule] = []
        var rulesetIDsToRuleIDs: [String: Set<Int>] = [:]
        var totalErrorCount = 0

        // Callers pass string keys and array values, as jsonObjects(fromData:) makes them; other entries are skipped.
        for case let rulesetID as String in jsonObjects.allKeys {
            guard let rules = jsonObjects[rulesetID] as? NSArray else {
                continue
            }
            for ruleJSON in rules {
                let ruleErrors = NSMutableArray()
                let rule = _WKWebExtensionDeclarativeNetRequestRule(dictionary: ruleJSON, rulesetID: rulesetID, errors: ruleErrors)

                // An invalid rule counts as rule ID 0.
                let ruleID = rule?.ruleID ?? 0
                if rulesetIDsToRuleIDs[rulesetID, default: []].contains(ruleID) {
                    totalErrorCount += 1
                    errors.add(duplicateRuleIDError(withRulesetID: rulesetID, ruleID: ruleID))
                }

                rulesetIDsToRuleIDs[rulesetID, default: []].insert(ruleID)

                if let rule {
                    allValidatedRules.append(rule)
                } else if let errorString = ruleErrors.firstObject {
                    totalErrorCount += 1

                    if errors.count < maximumNumberOfDeclarativeNetRequestErrorsToSurface {
                        errors.add(errorString)
                    }
                }
            }
        }

        if totalErrorCount > maximumNumberOfDeclarativeNetRequestErrorsToSurface {
            errors.add("Error limit hit. No longer omitting errors.")
        }

        for (index, rule) in allValidatedRules.enumerated() {
            rule.declarationOrder = index
        }

        // NSArray's sort: rules that compare the same keep the order it leaves them in.
        let sortedRules = (allValidatedRules as NSArray)
            .sortedArray { a, b in
                guard let a = a as? _WKWebExtensionDeclarativeNetRequestRule, let b = b as? _WKWebExtensionDeclarativeNetRequestRule else {
                    return .orderedSame
                }
                return a.compare(b)
            }

        for case let rule as _WKWebExtensionDeclarativeNetRequestRule in sortedRules {
            for translatedRule in rule.webKitRules {
                translatedRules.add(translatedRule)
            }
        }

        return translatedRules
    }

    @objc(jsonObjectsFromData:errors:)
    class func jsonObjects(fromData jsonData: Any, errors: NSMutableArray) -> NSMutableDictionary {
        let allJSONObjects = NSMutableDictionary()
        guard let jsonData = jsonData as? NSDictionary else {
            return allJSONObjects
        }

        // Callers pass string keys; other entries are skipped.
        for case let rulesetID as String in jsonData.allKeys {
            // As parseJSON() with JSONOptions::FragmentsAllowed: no object for empty data, and mutable containers.
            var json: Any?
            do {
                if let data = jsonData[rulesetID] as? NSData, data.length != 0 {
                    json = try JSONSerialization.jsonObject(with: data as Data, options: [.mutableContainers, .fragmentsAllowed])
                }
            } catch {
                let error = error as NSError
                let errorReason = error.userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
                errors.add(invalidJSONError(withRulesetID: rulesetID, reason: errorReason))
                continue
            }

            if let rules = json as? NSArray {
                allJSONObjects[rulesetID] = rules
                continue
            }

            errors.add(notAnArrayError(withRulesetID: rulesetID))
        }

        return allJSONObjects
    }
}

#endif // ENABLE_WK_WEB_EXTENSIONS
