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
internal import WebCore_Private.Core.ApplePayShippingMethod
internal import WebCore_Private.Core.Payment
internal import WebCore_Private.Core.PaymentContact
internal import WebCore_Private.Core.PaymentCoordinator
internal import WebCore_Private.Core.PaymentMethod
internal import WebCore_Private.Core.PaymentSessionError
import WebKit_Internal
import wtf

// The receiver of the messages in WebPaymentCoordinator.messages.in. The C++ WebPaymentCoordinator, the client of the
// page's PaymentCoordinator, owns it and its forwarder, and keeps the senders and the client virtuals. The handlers run on
// the main thread, as the generated dispatch runs them.
@_expose(Cxx)
final class WebPaymentCoordinatorSwift {
    // Reached only through paymentCoordinator, which ends the process once the page is gone.
    private let page: WebKit.WebPaymentCoordinatorPageHandle
    private lazy var messageForwarder = WebKit.WebPaymentCoordinatorMessageForwarder.create(target: self)

    @used
    init(page: consuming WebKit.WebPaymentCoordinatorPageHandle) {
        self.page = page
    }

    @used
    func getMessageReceiver() -> RefWebPaymentCoordinatorMessageForwarder {
        messageForwarder
    }

    private var paymentCoordinator: WebCore.PaymentCoordinator {
        page.paymentCoordinator()
    }

    @MainActor
    func validateMerchant(connection: IPC.Connection, validationURLString: WTF.String) {
        paymentCoordinator.validateMerchant(consuming: url(validationURLString))
    }

    private func url(_ string: borrowing WTF.String) -> WTF.URL {
        // 'nil' works around rdar://162310543
        // Safety: it's OK to pass a null pointer for the base URL; in fact it's the default
        unsafe WTF.URL(string, nil)
    }

    @MainActor
    func didAuthorizePayment(connection: IPC.Connection, payment: WebCore.Payment) {
        paymentCoordinator.didAuthorizePayment(payment)
    }

    @MainActor
    func didSelectShippingMethod(connection: IPC.Connection, shippingMethod: WebCore.ApplePayShippingMethod) {
        paymentCoordinator.didSelectShippingMethod(shippingMethod)
    }

    @MainActor
    func didSelectShippingContact(connection: IPC.Connection, shippingContact: WebCore.PaymentContact) {
        paymentCoordinator.didSelectShippingContact(shippingContact)
    }

    @MainActor
    func didSelectPaymentMethod(connection: IPC.Connection, paymentMethod: WebCore.PaymentMethod) {
        paymentCoordinator.didSelectPaymentMethod(paymentMethod)
    }

    #if ENABLE_APPLE_PAY_COUPON_CODE
    @MainActor
    func didChangeCouponCode(connection: IPC.Connection, couponCode: WTF.String) {
        paymentCoordinator.didChangeCouponCode(consuming: couponCode)
    }
    #endif

    @MainActor
    func didCancelPaymentSession(connection: IPC.Connection, sessionError: WebCore.PaymentSessionError) {
        paymentCoordinator.didCancelPaymentSession(consuming: sessionError)
    }
}

#endif // ENABLE_APPLE_PAY
