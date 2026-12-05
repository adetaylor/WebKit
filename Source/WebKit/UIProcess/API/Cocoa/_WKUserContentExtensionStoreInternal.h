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

#import "_WKUserContentExtensionStorePrivate.h"

#import "APIContentRuleListStore.h"
#import "WKObject.h"

@class WKContentRuleList;
@class WKContentRuleListStore;
@class _WKUserContentFilter;

ALLOW_DEPRECATED_DECLARATIONS_BEGIN

namespace WebKit {

// FIXME: Remove these when Swift can send an Objective-C init-family method to a fresh allocation.
// A filter wrapping the rule list, autoreleased, for Swift: `-_initWithWKContentRuleList:` imports as a method,
// not an initializer, so Swift cannot send it to a fresh allocation.
_WKUserContentFilter *userContentFilter(WKContentRuleList *);

// A store backed by the rule list store, autoreleased, for Swift, for the same reason (`-_initWithWKContentRuleListStore:`).
_WKUserContentExtensionStore *userContentExtensionStore(WKContentRuleListStore *);

}

ALLOW_DEPRECATED_DECLARATIONS_END

@interface _WKUserContentExtensionStore (WKObject) <WKObject>
@end

// Implemented in Swift; `+storeWithURL:` and `-_initWithWKContentRuleListStore:` in _WKUserContentExtensionStore.mm
// call them. FIXME: Remove these when Swift can implement an Objective-C class factory and init-family method.
@interface _WKUserContentExtensionStore (WKSwift)
+ (_WKUserContentExtensionStore *)_makeStoreWithURL:(NSURL *)url;
- (void)_setBackingContentRuleListStore:(WKContentRuleListStore *)contentRuleListStore;
@end
