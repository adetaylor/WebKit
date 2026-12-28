// Copyright (C) 2014-2025 Apple Inc. All rights reserved.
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

import WebKit_Internal
import wtf

// FIXME: (rdar://191135319) The handle-taking getters and setters stay in WKContextConfigurationRef.cpp: a Swift entry
// costs extra retain and release calls on the handle.
// FIXME: (rdar://TBD) WKContextConfigurationSetOverrideLanguages stays there too: it reads an array of strings through
// toStringVector, which Swift does not reach without a new accessor.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCreate() -> WKContextConfigurationRef? {
    WebKit.toLeakedAPIHandle(consuming: API.ProcessPoolConfiguration.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCreateWithLegacyOptions() -> WKContextConfigurationRef? {
    WebKit.toLeakedAPIHandle(consuming: API.ProcessPoolConfiguration.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyDiskCacheDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetDiskCacheDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyIndexedDBDatabaseDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetIndexedDBDatabaseDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyCustomClassesForParameterCoder(_: WKContextConfigurationRef?) -> WKArrayRef? {
    WebKit.toLeakedAPIHandle(consuming: API.Array.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetCustomClassesForParameterCoder(_: WKContextConfigurationRef?, _: WKArrayRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyLocalStorageDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetLocalStorageDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyWebSQLDatabaseDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetWebSQLDatabaseDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyMediaKeysStorageDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetMediaKeysStorageDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyResourceLoadStatisticsDirectory(_: WKContextConfigurationRef?) -> WKStringRef? { nil }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetResourceLoadStatisticsDirectory(_: WKContextConfigurationRef?, _: WKStringRef?) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationCopyOverrideLanguages(_: WKContextConfigurationRef?) -> WKArrayRef? {
    WebKit.toLeakedAPIHandle(consuming: API.Array.create())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetShouldCaptureAudioInUIProcess(_: WKContextConfigurationRef?, _: Bool) {}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationDiskCacheSizeOverride(_: WKContextConfigurationRef?) -> Int64 { 0 }

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextConfigurationSetDiskCacheSizeOverride(_: WKContextConfigurationRef?, _: Int64) {}
