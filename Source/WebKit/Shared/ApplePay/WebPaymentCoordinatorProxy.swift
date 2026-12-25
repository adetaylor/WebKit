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

#if ENABLE_APPLE_PAY

import Foundation
internal import WebCore
import WebCore_Private
import WebKit_Internal
import wtf

@_expose(Cxx)
final class WebPaymentCoordinatorProxySwift {
    private let proxy: WebKit.WebPaymentCoordinatorProxyHandle
    private lazy var messageForwarder = WebKit.WebPaymentCoordinatorProxyMessageForwarder.create(target: self)

    @used
    init(proxy: consuming WebKit.WebPaymentCoordinatorProxyHandle) {
        self.proxy = proxy
    }

    @used
    func getMessageReceiver() -> RefWebPaymentCoordinatorProxyMessageForwarder {
        messageForwarder
    }

    @used
    func sharedPreferencesForWebProcess() -> WebKit.OptionalSharedPreferencesForWebProcess {
        proxy.sharedPreferencesForWebProcess()
    }

    // MARK: Availability

    @MainActor
    func canMakePayments(connection: IPC.Connection) async -> Bool {
        await passKitCanMakePaymentsOffMainThread()
    }

    @MainActor
    func canMakePaymentsWithActiveCard(
        connection: IPC.Connection,
        merchantIdentifier: WTF.String,
        domainName: WTF.String
    ) async throws(InvalidMessage) -> Bool {
        try messageCheck(orReply: false) { !merchantIdentifier.isNull() }
        try messageCheck(orReply: false) { !domainName.isNull() }
        return await passKitCanMakePaymentsWithActiveCard(
            merchantIdentifier: makeSwiftString(merchantIdentifier),
            domainName: makeSwiftString(domainName),
            sourceApplicationSecondaryIdentifier: makeSwiftString(proxy.sourceApplicationSecondaryIdentifier())
        )
    }

    @MainActor
    func openPaymentSetup(
        connection: IPC.Connection,
        merchantIdentifier: WTF.String,
        domainName: WTF.String
    ) async throws(InvalidMessage) -> Bool {
        try messageCheck(orReply: false) { !merchantIdentifier.isNull() }
        try messageCheck(orReply: false) { !domainName.isNull() }
        return await passKitOpenPaymentSetup(
            merchantIdentifier: makeSwiftString(merchantIdentifier),
            domainName: makeSwiftString(domainName)
        )
    }

    // MARK: Session

    @MainActor
    func showPaymentUI(
        connection: IPC.Connection,
        destinationID: WebCore.PageIdentifier,
        webPageProxyIdentifier: WebKit.WebPageProxyIdentifier,
        originatingURL: WTF.URL,
        linkIconURLs: WTF.VectorURL,
        paymentRequest: WebCore.ApplePaySessionPaymentRequest
    ) throws(InvalidMessage) -> Bool {
        // Makes this the active coordinator, then declines unless it can begin: not already showing, and with no
        // presenter.
        let didShow = proxy.showPaymentUI(destinationID, webPageProxyIdentifier, originatingURL, linkIconURLs, paymentRequest)
        try messageCheck(orReply: false) { didShow }
        return true
    }

    @MainActor
    func completeMerchantValidation(
        connection: IPC.Connection,
        paymentMerchantSession: WebCore.PaymentMerchantSession
    ) throws(InvalidMessage) {
        // It's possible that the payment has been canceled already.
        if proxy.state() == .Idle {
            return
        }

        try messageCheck { proxy.merchantValidationState() == .Validating }

        proxy.authorizationDelegate()?.complete(merchantValidation: paymentMerchantSession)
        proxy.setMerchantValidationState(.ValidationComplete)
    }

    @MainActor
    func completeShippingMethodSelection(
        connection: IPC.Connection,
        update: WebCore.OptionalApplePayShippingMethodUpdate
    ) throws(InvalidMessage) {
        try completeSelection(of: .ShippingMethodSelected) {
            proxy.authorizationDelegate()?.complete(shippingMethodSelection: update)
        }
    }

    @MainActor
    func completeShippingContactSelection(
        connection: IPC.Connection,
        update: WebCore.OptionalApplePayShippingContactUpdate
    ) throws(InvalidMessage) {
        try completeSelection(of: .ShippingContactSelected) {
            proxy.authorizationDelegate()?.complete(shippingContactSelection: update)
        }
    }

    @MainActor
    func completePaymentMethodSelection(
        connection: IPC.Connection,
        update: WebCore.OptionalApplePayPaymentMethodUpdate
    ) throws(InvalidMessage) {
        try completeSelection(of: .PaymentMethodSelected) {
            proxy.authorizationDelegate()?.complete(paymentMethodSelection: update)
        }
    }

    #if ENABLE_APPLE_PAY_COUPON_CODE
    @MainActor
    func completeCouponCodeChange(
        connection: IPC.Connection,
        update: WebCore.OptionalApplePayCouponCodeUpdate
    ) throws(InvalidMessage) {
        try completeSelection(of: .CouponCodeChanged) {
            proxy.authorizationDelegate()?.complete(couponCodeChange: update)
        }
    }
    #endif

    @MainActor
    func completePaymentSession(connection: IPC.Connection, result: WebCore.ApplePayPaymentAuthorizationResult) {
        // It's possible that the payment has been canceled already.
        if proxy.state() != .Authorized {
            return
        }

        let isFinalState = result.isFinalState()

        proxy.authorizationDelegate()?.complete(paymentSession: result)

        proxy.setState(isFinalState ? .Completing : .Active)
    }

    @MainActor
    func abortPaymentSession(connection: IPC.Connection) {
        // It's possible that the payment has been canceled already.
        if proxy.canCancel() {
            proxy.didReachFinalState()
        }
    }

    @MainActor
    func cancelPaymentSession(connection: IPC.Connection) {
        if proxy.canCancel() {
            proxy.didReachFinalState()
        }
    }

    // MARK: Setup

    @MainActor
    func getSetupFeatures(
        connection: IPC.Connection,
        configuration: WebKit.PaymentSetupConfiguration,
        completionHandler: WebPaymentCoordinatorProxyGetSetupFeaturesReply
    ) {
        proxy.getSetupFeatures(configuration, consuming: .init { completionHandler($0) })
    }

    @MainActor
    func beginApplePaySetup(
        connection: IPC.Connection,
        configuration: WebKit.PaymentSetupConfiguration,
        features: WebKit.PaymentSetupFeatures
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            proxy.beginApplePaySetup(configuration, features, consuming: .init(continuation))
        }
    }

    @MainActor
    func endApplePaySetup(connection: IPC.Connection) {
        proxy.endApplePaySetup()
    }

    // MARK: Helpers

    @MainActor
    private func completeSelection(
        of expected: WebKit.WebPaymentCoordinatorProxyState,
        function: StaticString = #function,
        _ complete: () -> Void
    ) throws(InvalidMessage) {
        // It's possible that the payment has been canceled already.
        if proxy.state() == .Idle {
            return
        }

        try messageCheck(function: function) { proxy.state() == expected }

        complete()
        proxy.setState(.Active)
    }
}

@concurrent
private func passKitCanMakePaymentsOffMainThread() async -> Bool {
    WebKit.passKitCanMakePayments()
}

#endif // ENABLE_APPLE_PAY
