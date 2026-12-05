/*
 * Copyright (C) 2019 Apple Inc. All rights reserved.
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

#import "_WKContentRuleListAction.h"

#import "APIContentRuleListAction.h"
#import "WKObject.h"

namespace WebKit {

template<> struct WrapperTraits<API::ContentRuleListAction> {
    using WrapperClass = _WKContentRuleListAction;
};

// FIXME: Remove these when Swift can declare an Objective-C object's extra bytes and holds the API object itself.
// The API object held in the wrapper's storage (_WKContentRuleListAction.mm).
Ref<API::ContentRuleListAction> protectedContentRuleListAction(_WKContentRuleListAction *);

// The action's notifications, autoreleased, or nil when there are none. Swift imports `notifications()`, a reference,
// as a pointer, and `createNSArray()` is inline: Swift's Clang would compile its RetainPtr under ARC.
NSArray<NSString *> *contentRuleListActionNotifications(_WKContentRuleListAction *);

}

// _WKContentRuleListAction is implemented in Swift (_WKContentRuleListAction.swift). Swift keeps no Objective-C
// instance variable, so this category in _WKContentRuleListAction.mm allocates the API object's storage with the
// wrapper and keeps `dealloc` and `_apiObject`.
@interface _WKContentRuleListAction (WKObject) <WKObject>
@end
