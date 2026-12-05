/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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

#import "config.h"
#import "_WKWebExtensionDeclarativeNetRequestRule.h"

NSString * const sessionRulesetID = @"_session";
NSString * const dynamicRulesetID = @"_dynamic";

#if ENABLE(WK_WEB_EXTENSIONS)

#if !__has_feature(objc_arc)
#error This file requires ARC. Add the "-fobjc-arc" compiler flag for this file.
#endif

#import "CocoaHelpers.h"
#import "WebExtensionUtilities.h"
#import "_WKWebExtensionDeclarativeNetRequestInternal.h"

@implementation _WKWebExtensionDeclarativeNetRequestRule

- (instancetype)initWithDictionary:(NSDictionary *)ruleDictionary rulesetID:(NSString *)rulesetID errorString:(NSString **)outErrorString
{
    if (!(self = [super init]))
        return nil;

    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    if ([self setUpWithDictionary:ruleDictionary rulesetID:rulesetID errors:errors])
        return self;

    if (outErrorString && errors.count)
        *outErrorString = errors.firstObject;

    return nil;
}

- (instancetype)initWithDictionary:(id)ruleDictionary rulesetID:(NSString *)rulesetID errors:(NSMutableArray<NSString *> *)errors
{
    if (!(self = [super init]))
        return nil;

    return [self setUpWithDictionary:ruleDictionary rulesetID:rulesetID errors:errors] ? self : nil;
}

- (NSDictionary *)action
{
    return _actionDictionary;
}

- (NSDictionary *)condition
{
    return _conditionDictionary;
}

- (NSArray<NSDictionary<NSString *, id> *> *)ruleInWebKitFormat
{
    return self.webKitRules;
}

- (NSComparisonResult)compare:(_WKWebExtensionDeclarativeNetRequestRule *)rule
{
    return [self sortOrderComparedToRule:rule];
}

- (NSString *)description
{
    return self.ruleDescription;
}

@end

@implementation _WKWebExtensionDeclarativeNetRequestRule (WKValidation)

+ (NSString *)validationErrorForDictionary:(id)dictionary requiredKeys:(id)requiredKeys keyTypes:(id)keyTypes
{
    NSString *exceptionString;
    return WebKit::validateDictionary(dictionary, nil, requiredKeys, keyTypes, &exceptionString) ? nil : exceptionString;
}

@end

#else

@implementation _WKWebExtensionDeclarativeNetRequestRule

- (instancetype)initWithDictionary:(NSDictionary *)ruleDictionary rulesetID:(NSString *)rulesetID errorString:(NSString **)outErrorString
{
    return nil;
}

- (NSComparisonResult)compare:(_WKWebExtensionDeclarativeNetRequestRule *)rule
{
    return NSOrderedSame;
}

@end

#endif // ENABLE(WK_WEB_EXTENSIONS)
