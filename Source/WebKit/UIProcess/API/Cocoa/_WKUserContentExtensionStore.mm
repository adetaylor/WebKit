/*
 * Copyright (C) 2015 Apple Inc. All rights reserved.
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
#import "_WKUserContentExtensionStoreInternal.h"

#import "WKContentRuleListStoreInternal.h"
#import "_WKUserContentFilterPrivate.h"

// The class is implemented in Swift (_WKUserContentExtensionStore.swift). Kept here: the exported constant, -_apiObject (it returns a C++ reference), and the functions that make a filter or a store, whose initializers Swift imports as methods.

ALLOW_DEPRECATED_DECLARATIONS_BEGIN

namespace WebKit {

_WKUserContentFilter *userContentFilter(WKContentRuleList *contentRuleList)
{
    return adoptNS([[_WKUserContentFilter alloc] _initWithWKContentRuleList:contentRuleList]).autorelease();
}

_WKUserContentExtensionStore *userContentExtensionStore(WKContentRuleListStore *contentRuleListStore)
{
    return adoptNS([[_WKUserContentExtensionStore alloc] _initWithWKContentRuleListStore:contentRuleListStore]).autorelease();
}

} // namespace WebKit

ALLOW_DEPRECATED_DECLARATIONS_END

NSString * const _WKUserContentExtensionsDomain = @"WKErrorDomain";

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
@implementation _WKUserContentExtensionStore (WKObject)
#pragma clang diagnostic pop

- (API::Object&)_apiObject
{
    return [self._contentRuleListStore _apiObject];
}

@end

// FIXME: Move these to _WKUserContentExtensionStore.swift when a Swift instancetype class method can return an instance
// of a superclass of the receiving class without a checked downcast.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
@implementation _WKUserContentExtensionStore (WKStoreWithURL)
#pragma clang diagnostic pop

// A new store over the default store, whatever class receives the message.
+ (instancetype)defaultStore
{
    return WebKit::userContentExtensionStore([WKContentRuleListStore defaultStoreWithLegacyFilename]);
}

+ (instancetype)storeWithURL:(NSURL *)url
{
    return [self _makeStoreWithURL:url];
}

@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
@implementation _WKUserContentExtensionStore (WKPrivateInitialization)
#pragma clang diagnostic pop

- (id)_initWithWKContentRuleListStore:(WKContentRuleListStore *)contentRuleListStore
{
    self = [super init];
    if (!self)
        return nil;

    [self _setBackingContentRuleListStore:contentRuleListStore];

    return self;
}

@end
