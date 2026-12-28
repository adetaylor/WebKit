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

// WKFrameGetPage is in WKHandleGetters.cpp: it returns a Page handle at +0.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebFrameProxy.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameIsMainFrame(_ frameRef: WKFrameRef?) -> Bool {
    WebKit.toImplCheckedFrame(frameRef!).isMainFrame()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetFrameLoadState(_ frameRef: WKFrameRef?) -> WKFrameLoadState {
    switch WebKit.toImplCheckedFrame(frameRef!).frameLoadStateValueForSwift() {
    case .Provisional:
        return WKFrameLoadState(kWKFrameLoadStateProvisional)
    case .Committed:
        return WKFrameLoadState(kWKFrameLoadStateCommitted)
    case .Finished:
        return WKFrameLoadState(kWKFrameLoadStateFinished)
    @unknown default:
        return WKFrameLoadState(kWKFrameLoadStateFinished)
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCopyProvisionalURL(_ frameRef: WKFrameRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedFrame(frameRef!).provisionalURLForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCopyURL(_ frameRef: WKFrameRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedFrame(frameRef!).urlForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCopyUnreachableURL(_ frameRef: WKFrameRef?) -> WKURLRef? {
    WebKit.toCopiedURLAPI(WebKit.toImplCheckedFrame(frameRef!).unreachableURLForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameStopLoading(_ frameRef: WKFrameRef?) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCopyMIMEType(_ frameRef: WKFrameRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedFrame(frameRef!).mimeTypeForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCopyTitle(_ frameRef: WKFrameRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedFrame(frameRef!).titleForSwift())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetCertificateInfo(_ frameRef: WKFrameRef?) -> WKCertificateInfoRef? {
    nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCanProvideSource(_ frameRef: WKFrameRef?) -> Bool {
    WebKit.toImplCheckedFrame(frameRef!).canProvideSource()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCanShowMIMEType(_ frameRef: WKFrameRef?, _ mimeType: WKStringRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameIsDisplayingStandaloneImageDocument(_ frameRef: WKFrameRef?) -> Bool {
    WebKit.toImplCheckedFrame(frameRef!).isDisplayingStandaloneImageDocument()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameIsDisplayingMarkupDocument(_ frameRef: WKFrameRef?) -> Bool {
    WebKit.toImplCheckedFrame(frameRef!).isDisplayingMarkupDocument()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameIsFrameSet(_ frameRef: WKFrameRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCreateFrameHandle(_ frameRef: WKFrameRef?) -> WKFrameHandleRef? {
    WebKit.toLeakedAPIHandle(
        consuming: API.FrameHandle.create(WebKit.toImplCheckedFrame(frameRef!).frameIDForSwift())
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameCreateFrameInfo(_ frameRef: WKFrameRef?) -> WKFrameInfoRef? {
    nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetMainResourceData(
    _ frameRef: WKFrameRef?,
    _ callback: WKFrameGetResourceDataFunction?,
    _ context: UnsafeMutableRawPointer?
) {
    WebKit.toImplCheckedFrame(frameRef!)
        .getMainResourceData(
            consuming: WebKit.WebFrameProxy.ResourceDataCompletionHandler { data in
                let handle: WKDataRef? = if let data { WebKit.toAPIHandle(data) } else { nil }
                // C++: WKFrame.cpp:141
                unsafe callback!(handle, nil, context)
            }
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetResourceData(
    _ frameRef: WKFrameRef?,
    _ resourceURL: WKURLRef?,
    _ callback: WKFrameGetResourceDataFunction?,
    _ context: UnsafeMutableRawPointer?
) {
    WebKit.toImplCheckedFrame(frameRef!)
        .getResourceData(
            resourceURL.map { WebKit.toImplCheckedURL($0) },
            consuming: WebKit.WebFrameProxy.ResourceDataCompletionHandler { data in
                let handle: WKDataRef? = if let data { WebKit.toAPIHandle(data) } else { nil }
                // C++: WKFrame.cpp:148
                unsafe callback!(handle, nil, context)
            }
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKFrameGetWebArchive(
    _ frameRef: WKFrameRef?,
    _ callback: WKFrameGetWebArchiveFunction?,
    _ context: UnsafeMutableRawPointer?
) {
    WebKit.toImplCheckedFrame(frameRef!)
        .getWebArchive(
            consuming: WebKit.WebFrameProxy.ResourceDataCompletionHandler { data in
                let handle: WKDataRef? = if let data { WebKit.toAPIHandle(data) } else { nil }
                // C++: WKFrame.cpp:155
                unsafe callback!(handle, nil, context)
            }
        )
}
