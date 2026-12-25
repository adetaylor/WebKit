// Copyright (C) 2017-2019 Apple Inc. All rights reserved.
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

// Whether a document may create an Apple Pay session. Mac only, as ApplePaySession.swift is: the C++ this replaces
// builds on every Apple Pay platform.
#if WTF_PLATFORM_MAC

// FIXME: (rdar://192229293) Swift operators import every visible C++ operator of the same name; these modules define reference
// types that some of those operators take, so they are imported for the operator lookup to resolve.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Frame
internal import WebCore_Private.Core.PaymentSession
internal import WebCore_Private.Core.PaymentsSwiftTypes
internal import WebCore_Private.Core.PermissionsPolicy
internal import wtf

extension WebCore.PaymentSession {
    @cxx
    @implementation
    static func canCreateSession(_ document: WebCore.Document) -> WebCore.PaymentsExceptionOrVoid {
        if !WebCore.PermissionsPolicy.isFeatureEnabled(.Payment, document, .Yes) {
            return sessionRefusal(
                .SecurityError,
                "Third-party iframes are not allowed to request payments "
                    + "unless explicitly allowed via Feature-Policy (payment)"
            )
        }

        guard let documentFrame = WebCore.paymentsDocumentFrame(document) else {
            return sessionRefusal(.InvalidAccessError, "Trying to start an Apple Pay session from an inactive document.")
        }
        var currentFrame: WebCore.Frame = documentFrame

        if !currentFrame.frameCanCreatePaymentSession() {
            return sessionRefusal(.InvalidAccessError, "Trying to start an Apple Pay session from an insecure document.")
        }

        if !document.isTopDocument() {
            while true {
                guard let parent = WebCore.paymentsParentFrame(currentFrame) else {
                    if !currentFrame.isMainFrame() {
                        return sessionRefusal(
                            .InvalidAccessError,
                            "Trying to start an Apple Pay session from a document "
                                + "in an unparented frame"
                        )
                    }
                    return .init()
                }

                if !parent.frameCanCreatePaymentSession() {
                    return sessionRefusal(
                        .InvalidAccessError,
                        "Trying to start an Apple Pay session from a document "
                            + "with an insecure parent frame."
                    )
                }

                if parent.isMainFrame() {
                    break
                }

                currentFrame = parent
            }
        }

        return .init()
    }
}

private func sessionRefusal(_ code: WebCore.ExceptionCode, _ message: Swift.String) -> WebCore.PaymentsExceptionOrVoid {
    .init(consuming: WebCore.Exception(code, makeWTFString(message)))
}

#endif // WTF_PLATFORM_MAC
