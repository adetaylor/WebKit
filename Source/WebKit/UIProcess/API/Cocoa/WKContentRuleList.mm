/*
 * Copyright (C) 2017 Apple Inc. All rights reserved.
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
#import "WKContentRuleListInternal.h"

#import "WebCompiledContentRuleList.h"
#import <WebCore/WebCoreObjCExtras.h>
#import <objc/runtime.h>

// FIXME: Move the API object's storage, `+allocWithZone:`, `dealloc` and `_apiObject` to WKContentRuleList.swift when Swift can
// declare an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.

static API::ContentRuleList& contentRuleListInStorage(WKContentRuleList *list)
{
    static_assert(alignof(API::ContentRuleList) <= alignof(void*));
    return *static_cast<API::ContentRuleList*>(object_getIndexedIvars(list));
}

namespace WebKit {

Ref<API::ContentRuleList> protectedContentRuleList(WKContentRuleList *list)
{
    return contentRuleListInStorage(list);
}

NSString *contentRuleListName(WKContentRuleList *list)
{
    return contentRuleListInStorage(list).name().createNSString().autorelease();
}

#if ENABLE(CONTENT_EXTENSIONS)
RefPtr<WebCompiledContentRuleList> createCompiledContentRuleList(WKContentRuleList *list)
{
    if (!list)
        return nullptr;

    auto data = contentRuleListInStorage(list).compiledRuleList().data();
    return WebCompiledContentRuleList::create(WTF::move(data));
}
#endif // ENABLE(CONTENT_EXTENSIONS)

} // namespace WebKit

@implementation WKContentRuleList (WKObject)

+ (instancetype)allocWithZone:(NSZone *)zone
{
    // This is an alloc function: API::Object::newObject builds the API object in the extra bytes, and the result
    // is adopted once it has been.
    SUPPRESS_RETAINPTR_CTOR_ADOPT return class_createInstance(self, sizeof(API::ContentRuleList));
}

- (void)dealloc
{
    if (WebCoreObjCScheduleDeallocateOnMainRunLoop(WKContentRuleList.class, self))
        return;

    Ref { contentRuleListInStorage(self) }->~ContentRuleList();

    [super dealloc];
}

- (API::Object&)_apiObject
{
    return contentRuleListInStorage(self);
}

@end
