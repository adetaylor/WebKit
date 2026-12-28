// Copyright (C) 2012-2025 Apple Inc. All rights reserved.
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

// Despite its name, this file is used on all Cocoa platforms, not just macOS.

import WebKit_Internal
import wtf

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextIsPlugInUpdateAvailable(_ context: WKContextRef?, _ plugInBundleIdentifier: WKStringRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextSetPluginLoadClientPolicy(
    _ context: WKContextRef?,
    _ policy: WKPluginLoadClientPolicy,
    _ host: WKStringRef?,
    _ bundleIdentifier: WKStringRef?,
    _ versionString: WKStringRef?
) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextClearPluginClientPolicies(_ context: WKContextRef?) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextCopyPlugInInfoForBundleIdentifier(
    _ context: WKContextRef?,
    _ plugInBundleIdentifier: WKStringRef?
) -> WKDictionaryRef? {
    nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextResetHSTSHosts(_ context: WKContextRef?) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextResetHSTSHostsAddedAfterDate(_ context: WKContextRef?, _ startDateIntervalSince1970: Double) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextRegisterSchemeForCustomProtocol(_ context: WKContextRef?, _ scheme: WKStringRef?) {
    WebKit.WebProcessPool.registerGlobalURLSchemeAsHavingCustomProtocolHandlers(WebKit.toWTFString(scheme))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextUnregisterSchemeForCustomProtocol(_ context: WKContextRef?, _ scheme: WKStringRef?) {
    WebKit.WebProcessPool.unregisterGlobalURLSchemeAsHavingCustomProtocolHandlers(WebKit.toWTFString(scheme))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKContextHandlesSafeBrowsing() -> Bool {
    true
}
