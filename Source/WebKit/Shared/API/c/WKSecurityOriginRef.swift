// Copyright (C) 2010 Apple Inc. All rights reserved.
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

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginGetTypeID() -> WKTypeID {
    WebKit.toAPI(API.SecurityOrigin.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCreateFromString(_ string: WKStringRef?) -> WKSecurityOriginRef? {
    let origin = WebCore.SecurityOrigin.createFromString(WebKit.toImplCheckedString(string!).string())
    return WebKit.toLeakedAPIHandle(consuming: API.SecurityOrigin.create(origin.get()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCreateFromDatabaseIdentifier(_ identifier: WKStringRef?) -> WKSecurityOriginRef? {
    let origin = API.SecurityOrigin.originDataFromDatabaseIdentifierForSwift(WebKit.toImplCheckedString(identifier!).string())
    guard let data = Optional(fromCxx: origin) else {
        return nil
    }
    return WebKit.toLeakedAPIHandle(consuming: API.SecurityOrigin.create(data.securityOrigin().get()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCreate(_ protocolString: WKStringRef?, _ host: WKStringRef?, _ port: Int32) -> WKSecurityOriginRef? {
    // The port is a std::optional<uint16_t>, which Swift cannot spell: an origin with no port gives the empty value and its type.
    let noPort = WebCore.SecurityOriginData().port()
    var validPort = noPort
    if port != 0 && port <= Int32(UInt16.max) {
        validPort = type(of: noPort).init(UInt16(truncatingIfNeeded: port))
    }
    return WebKit.toLeakedAPIHandle(
        consuming: API.SecurityOrigin.create(
            WebKit.toImplCheckedString(protocolString!).string(),
            WebKit.toImplCheckedString(host!).string(),
            validPort
        )
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCopyDatabaseIdentifier(_ securityOrigin: WKSecurityOriginRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedSecurityOrigin(securityOrigin!).securityOriginForSwift().databaseIdentifier())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCopyToString(_ securityOrigin: WKSecurityOriginRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedSecurityOrigin(securityOrigin!).securityOriginForSwift().toString())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCopyProtocol(_ securityOrigin: WKSecurityOriginRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedSecurityOrigin(securityOrigin!).securityOriginForSwift()[.`Protocol`])
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginCopyHost(_ securityOrigin: WKSecurityOriginRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedSecurityOrigin(securityOrigin!).securityOriginForSwift()[.Host])
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKSecurityOriginGetPort(_ securityOrigin: WKSecurityOriginRef?) -> UInt16 {
    Optional(fromCxx: WebKit.toImplCheckedSecurityOrigin(securityOrigin!).securityOriginForSwift().port()) ?? 0
}
