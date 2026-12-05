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

#import <WebKit/_WKWebExtensionDeclarativeNetRequestRule.h>
#import <WebKit/_WKWebExtensionDeclarativeNetRequestTranslator.h>

#if ENABLE(WK_WEB_EXTENSIONS)

NS_HEADER_AUDIT_BEGIN(nullability, sendability)

// The collections Swift takes and returns here are typed `id` or mutable so that Swift does not bridge them: a bridged
// dictionary loses its key order, which orders the errors and the translated rules, and every rule dictionary would be
// converted on the way in and out.

@interface _WKWebExtensionDeclarativeNetRequestRule ()
// For the Swift translator, which cannot pass the out-parameter safely. `ruleDictionary` is an NSDictionary; the error
// is added to `errors` when the rule is invalid.
- (nullable instancetype)initWithDictionary:(id)ruleDictionary rulesetID:(NSString *)rulesetID errors:(NSMutableArray<NSString *> *)errors NS_DESIGNATED_INITIALIZER;

@property (nonatomic, readwrite) NSInteger ruleID;
@property (nonatomic, readwrite) NSInteger priority;
@property (nonatomic, readwrite, copy) NSString *rulesetID;

// The storage of `action` (an NSDictionary) and `condition` (an NSDictionary, or nil for an empty one).
@property (nonatomic, strong) id actionDictionary;
@property (nonatomic, strong, nullable) id conditionDictionary;
// The rank of the action type in the sort (the raw value of the Swift DeclarativeNetRequestRuleActionType), set with
// actionDictionary, so compare: reads no dictionary.
@property (nonatomic) NSInteger actionTypePriority;
@end

// Implemented in _WKWebExtensionDeclarativeNetRequestRule.swift; the class's methods forward here.
@interface _WKWebExtensionDeclarativeNetRequestRule (WKSwiftMembers)
// Validates `ruleDictionary` (any object) and sets the rule's properties from it; NO, with the error added to
// `errors`, when it is invalid.
- (BOOL)setUpWithDictionary:(id)ruleDictionary rulesetID:(NSString *)rulesetID errors:(NSMutableArray<NSString *> *)errors NS_SWIFT_NAME(setUp(with:rulesetID:errors:));
@property (nonatomic, readonly) NSMutableArray<NSDictionary<NSString *, id> *> *webKitRules;
- (NSComparisonResult)sortOrderComparedToRule:(_WKWebExtensionDeclarativeNetRequestRule *)rule;
@property (nonatomic, readonly) NSString *ruleDescription;
@end

// Implemented in Objective-C over WebKit's validateDictionary(), which returns its message through an out-parameter.
@interface _WKWebExtensionDeclarativeNetRequestRule (WKValidation)
// The reason `dictionary` (an NSDictionary or nil) fails validateDictionary(), or nil when it passes. `keyTypes` is an
// NSDictionary of key to the expected class, or an array holding the expected class of the elements.
+ (nullable NSString *)validationErrorForDictionary:(nullable id)dictionary requiredKeys:(id)requiredKeys keyTypes:(id)keyTypes;
@end

// Implemented in _WKWebExtensionDeclarativeNetRequestTranslator.swift; the class's methods forward here.
@interface _WKWebExtensionDeclarativeNetRequestTranslator (WKSwiftMembers)
// `jsonObjects` is an NSDictionary of ruleset ID to an NSArray of rule NSDictionary.
+ (NSMutableArray<NSDictionary<NSString *, id> *> *)translatedRules:(id)jsonObjects errors:(NSMutableArray<NSString *> *)errors;
// `jsonData` is an NSDictionary of ruleset ID to NSData.
+ (NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *)jsonObjectsFromData:(id)jsonData errors:(NSMutableArray<NSString *> *)errors;
@end

// Implemented in Objective-C, where the localizable strings extractor finds WEB_UI_STRING.
@interface _WKWebExtensionDeclarativeNetRequestTranslator (WKLocalizedErrors)
+ (NSString *)duplicateRuleIDErrorWithRulesetID:(NSString *)rulesetID ruleID:(NSInteger)ruleID;
+ (NSString *)invalidJSONErrorWithRulesetID:(NSString *)rulesetID reason:(NSString *)reason;
+ (NSString *)notAnArrayErrorWithRulesetID:(NSString *)rulesetID;
@end

NS_HEADER_AUDIT_END(nullability, sendability)

#endif // ENABLE(WK_WEB_EXTENSIONS)
