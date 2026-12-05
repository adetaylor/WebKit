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
#import "WKContentRuleListStoreInternal.h"

#import "WKContentRuleListInternal.h"
#import "WebPrivacyHelpers.h"
#import <WebCore/WebCoreObjCExtras.h>
#import <objc/runtime.h>

// FIXME: Move the API object's storage, `+allocWithZone:`, `dealloc` and `_apiObject` to WKContentRuleListStore.swift when Swift can
// declare an Objective-C object's extra bytes; API::Object::newObject builds the API object in the wrapper's allocation.

static API::ContentRuleListStore& contentRuleListStoreInStorage(WKContentRuleListStore *store)
{
    static_assert(alignof(API::ContentRuleListStore) <= alignof(void*));
    return *static_cast<API::ContentRuleListStore*>(object_getIndexedIvars(store));
}

namespace WebKit {

Ref<API::ContentRuleListStore> protectedContentRuleListStore(WKContentRuleListStore *store)
{
    return contentRuleListStoreInStorage(store);
}

WKContentRuleListStore *contentRuleListStoreWrapper(API::ContentRuleListStore& store)
{
    return wrapper(store);
}

WKContentRuleList *contentRuleListStoreRuleListWrapper(API::ContentRuleList& ruleList)
{
    return wrapper(ruleList);
}

NSString *contentRuleListStoreNSString(const String& string)
{
    return string.createNSString().autorelease();
}

void setContentRuleListStoreForResourceMonitorURLsController(WKContentRuleListStore *store)
{
#if ENABLE(ADVANCED_PRIVACY_PROTECTIONS)
    RetainPtr protectedStore = store;
    Ref apiStore = contentRuleListStoreInStorage(protectedStore.get());
    WebKit::ResourceMonitorURLsController::singleton().setContentRuleListStore(apiStore.get());
#else
    UNUSED_PARAM(store);
#endif
}

} // namespace WebKit

@implementation WKContentRuleListStore (WKObject)

WK_OBJECT_DISABLE_DISABLE_KVC_IVAR_ACCESS;

+ (instancetype)allocWithZone:(NSZone *)zone
{
    // This is an alloc function: API::Object::newObject builds the API object in the extra bytes, and the result
    // is adopted once it has been.
    SUPPRESS_RETAINPTR_CTOR_ADOPT return class_createInstance(self, sizeof(API::ContentRuleListStore));
}

- (void)dealloc
{
    if (WebCoreObjCScheduleDeallocateOnMainRunLoop(WKContentRuleListStore.class, self))
        return;

    protect(contentRuleListStoreInStorage(self))->~ContentRuleListStore();

    [super dealloc];
}

- (API::Object&)_apiObject
{
    return contentRuleListStoreInStorage(self);
}

@end

// FIXME: Move these to WKContentRuleListStore.swift when a Swift instancetype class method can return an instance of a
// superclass of the receiving class without a checked downcast.
@implementation WKContentRuleListStore (WKStoreWithURL)

// The default store, whatever class receives the message.
+ (instancetype)defaultStore
{
#if ENABLE(CONTENT_EXTENSIONS)
    return wrapper(API::ContentRuleListStore::defaultStoreSingleton());
#else
    return nil;
#endif
}

+ (instancetype)storeWithURL:(NSURL *)url
{
    return [self _makeStoreWithURL:url];
}

@end

@implementation WKContentRuleListStore (WKPrivateStoreWithURL)

+ (instancetype)defaultStoreWithLegacyFilename
{
#if ENABLE(CONTENT_EXTENSIONS)
    return wrapper(API::ContentRuleListStore::defaultStoreSingleton());
#else
    return nil;
#endif
}

+ (instancetype)storeWithURLAndLegacyFilename:(NSURL *)url
{
    return [self _makeStoreWithURL:url];
}

@end
