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

#import "config.h"
#import "_WKContentRuleListActionInternal.h"

#import <WebCore/WebCoreObjCExtras.h>
#import <objc/runtime.h>
#import <wtf/cocoa/VectorCocoa.h>

// FIXME: Move the API object's storage, `+allocWithZone:`, `dealloc` and `_apiObject` to _WKContentRuleListAction.swift when Swift can
// declare an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.

static API::ContentRuleListAction& contentRuleListActionInStorage(_WKContentRuleListAction *action)
{
    static_assert(alignof(API::ContentRuleListAction) <= alignof(void*));
    return *static_cast<API::ContentRuleListAction*>(object_getIndexedIvars(action));
}

namespace WebKit {

Ref<API::ContentRuleListAction> protectedContentRuleListAction(_WKContentRuleListAction *action)
{
    return contentRuleListActionInStorage(action);
}

NSArray<NSString *> *contentRuleListActionNotifications(_WKContentRuleListAction *action)
{
    auto& notifications = contentRuleListActionInStorage(action).notifications();
    if (notifications.isEmpty())
        return nil;
    return createNSArray(notifications).autorelease();
}

} // namespace WebKit

@implementation _WKContentRuleListAction (WKObject)

+ (instancetype)allocWithZone:(NSZone *)zone
{
    // This is an alloc function: API::Object::newObject builds the API object in the extra bytes, and the result
    // is adopted once it has been.
    SUPPRESS_RETAINPTR_CTOR_ADOPT return class_createInstance(self, sizeof(API::ContentRuleListAction));
}

- (void)dealloc
{
    if (WebCoreObjCScheduleDeallocateOnMainRunLoop(_WKContentRuleListAction.class, self))
        return;

    SUPPRESS_UNRETAINED_ARG contentRuleListActionInStorage(self).~ContentRuleListAction();

    [super dealloc];
}

- (API::Object&)_apiObject
{
    return contentRuleListActionInStorage(self);
}

@end
