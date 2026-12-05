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
#import "_WKWebExtensionDeclarativeNetRequestTranslator.h"

#if ENABLE(WK_WEB_EXTENSIONS)

#import "_WKWebExtensionDeclarativeNetRequestInternal.h"
#import <WebCore/LocalizedStrings.h>

// FIXME: Move these to Swift when Swift can write an NSArray ** out-parameter without unsafe.

@implementation _WKWebExtensionDeclarativeNetRequestTranslator

+ (NSArray<NSDictionary<NSString *, id> *> *)translateRules:(NSDictionary<NSString *, NSArray<NSDictionary *> *> *)jsonObjects errorStrings:(NSArray **)outErrorStrings
{
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    NSArray<NSDictionary<NSString *, id> *> *translatedRules = [self translatedRules:jsonObjects errors:errors];
    if (outErrorStrings)
        *outErrorStrings = [errors copy];
    return translatedRules;
}

+ (NSDictionary<NSString *, NSArray<NSDictionary *> *> *)jsonObjectsFromData:(NSDictionary<NSString *, NSData *> *)jsonData errorStrings:(NSArray **)outErrorStrings
{
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    NSDictionary<NSString *, NSArray<NSDictionary *> *> *jsonObjects = [self jsonObjectsFromData:jsonData errors:errors];
    if (outErrorStrings)
        *outErrorStrings = [errors copy];
    return jsonObjects;
}

// FIXME: Move these to Swift when extract-localizable-strings reads Swift sources.
+ (NSString *)duplicateRuleIDErrorWithRulesetID:(NSString *)rulesetID ruleID:(NSInteger)ruleID
{
    ALLOW_NONLITERAL_FORMAT_BEGIN
    return [NSString stringWithFormat:WEB_UI_STRING("`declarative_net_request` ruleset with id `%@` duplicates the rule id `%@`.", "WKWebExtensionErrorInvalidDeclarativeNetRequestEntry description for a duplicated rule id").createNSString().get(), rulesetID, @(ruleID)];
    ALLOW_NONLITERAL_FORMAT_END
}

+ (NSString *)invalidJSONErrorWithRulesetID:(NSString *)rulesetID reason:(NSString *)reason
{
    ALLOW_NONLITERAL_FORMAT_BEGIN
    return [NSString stringWithFormat:WEB_UI_STRING("`declarative_net_request` ruleset with id `%@` is invalid. Unable to parse JSON: %@", "WKWebExtensionErrorInvalidDeclarativeNetRequestEntry description for a ruleset that is not valid JSON").createNSString().get(), rulesetID, reason];
    ALLOW_NONLITERAL_FORMAT_END
}

+ (NSString *)notAnArrayErrorWithRulesetID:(NSString *)rulesetID
{
    ALLOW_NONLITERAL_FORMAT_BEGIN
    return [NSString stringWithFormat:WEB_UI_STRING("`declarative_net_request` ruleset with id `%@` is invalid. The top level of the ruleset must be an array.", "WKWebExtensionErrorInvalidDeclarativeNetRequestEntry description for a ruleset that is not an array").createNSString().get(), rulesetID];
    ALLOW_NONLITERAL_FORMAT_END
}

@end

#else

@implementation _WKWebExtensionDeclarativeNetRequestTranslator

+ (NSArray<NSDictionary<NSString *, id> *> *)translateRules:(NSArray<NSArray<NSDictionary *> *> *)jsonObjects errorStrings:(NSArray **)outErrorStrings
{
    return nil;
}

+ (NSArray<NSArray<NSDictionary *> *> *)jsonObjectsFromData:(NSDictionary<NSString *, NSData *> *)jsonData errorStrings:(NSArray **)outErrorStrings
{
    return nil;
}

@end

#endif // ENABLE(WK_WEB_EXTENSIONS)
