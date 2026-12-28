// Copyright (C) 2010-2023 Apple Inc. All rights reserved.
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

#if WTF_PLATFORM_MAC

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebInspectorUIProxy.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsConnected(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isConnected()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsVisible(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isVisible()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsFront(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isFront()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorConnect(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).connect()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorShow(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).show()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorHide(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).hide()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorClose(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).close()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorShowConsole(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).showConsole()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorShowResources(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).showResources()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorShowMainResourceForFrame(_ inspector: WKInspectorRef?, _ frame: WKFrameRef?) {
    WebKit.toImplCheckedInspector(inspector!).showMainResourceForFrame(WebKit.toImplCheckedFrame(frame!).frameID())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsAttached(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isAttached()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorAttach(_ inspector: WKInspectorRef?) {
    let impl = WebKit.toImplCheckedInspector(inspector!)
    impl.attach(impl.attachmentSide())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorDetach(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).detach()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsProfilingPage(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isProfilingPage()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorTogglePageProfiling(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).togglePageProfiling()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorIsElementSelectionActive(_ inspector: WKInspectorRef?) -> Bool {
    WebKit.toImplCheckedInspector(inspector!).isElementSelectionActive()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKInspectorToggleElementSelection(_ inspector: WKInspectorRef?) {
    WebKit.toImplCheckedInspector(inspector!).toggleElementSelection()
}

#endif
