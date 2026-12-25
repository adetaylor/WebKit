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
internal import PassKit
internal import WebCore
internal import WebCore_Private
internal import WebKit_Internal
internal import pal.spi.cocoa.PassKitSPI
internal import wtf

// The results of the web process's Apple Pay updates, given to PassKit's authorization delegate.
//
// FIXME: Rather than having these conversions here, Apple Pay data types should know how to convert themselves to and
// from their platform representations.

private func paymentErrorCode(_ code: WebCore.ApplePayErrorCode) -> PKPaymentError.Code {
    switch code {
    case .Unknown:
        return .unknownError
    case .ShippingContactInvalid:
        return .shippingContactInvalidError
    case .BillingContactInvalid:
        return .billingContactInvalidError
    case .AddressUnserviceable:
        return .shippingAddressUnserviceableError
    #if HAVE_PASSKIT_COUPON_CODE
    case .CouponCodeInvalid:
        return .couponCodeInvalidError
    case .CouponCodeExpired:
        return .couponCodeExpiredError
    #endif
    default:
        assertionFailure("Unexpected Apple Pay error code")
        return .unknownError
    }
}

private func contactField(_ field: WebCore.ApplePayErrorContactField) -> PKContactField {
    switch field {
    case .PhoneNumber:
        return .phoneNumber
    case .EmailAddress:
        return .emailAddress
    case .Name:
        return .name
    case .PhoneticName:
        return .phoneticName
    default:
        // The address lines and the parts of an address are all the postal address.
        return .postalAddress
    }
}

/// The key of the part of a contact's postal address an error names, if it names one.
///
/// Each is the value of the Contacts constant `CNPostalAddress<Part>Key`, which is the name of the `CNPostalAddress`
/// property. They are spelled here and not linked, as Contacts is soft linked in WebKit.
// FIXME: Link Contacts once the dependency cycle is removed on macOS (<rdar://problem/70887934>),
// or when Contacts can be upward linked (<rdar://problem/36135137>).
private func postalAddressKey(_ field: WebCore.ApplePayErrorContactField) -> String? {
    switch field {
    case .AddressLines:
        return "street"
    case .SubLocality:
        return "subLocality"
    case .Locality:
        return "city"
    case .PostalCode:
        return "postalCode"
    case .SubAdministrativeArea:
        return "subAdministrativeArea"
    case .AdministrativeArea:
        return "state"
    case .Country:
        return "country"
    case .CountryCode:
        return "ISOCountryCode"
    default:
        return nil
    }
}

private func nsError(_ ref: WebCore.PaymentsErrorRef) -> NSError {
    let error = ref.ptr()
    let message = makeSwiftString(error.message())
    var userInfo: [String: Any] = [NSLocalizedDescriptionKey: message]

    #if HAVE_PASSKIT_DISBURSEMENTS
    if Optional(fromCxx: error.domain()) == .Disbursement {
        switch error.code() {
        case .UnsupportedCard:
            return PKDisbursementRequest.disbursementCardUnsupportedError() as NSError
        case .RecipientContactInvalid:
            if let field = Optional(fromCxx: error.contactField()) {
                return PKDisbursementRequest.disbursementContactInvalidError(
                    withContactField: contactField(field),
                    localizedDescription: message
                ) as NSError
            }
        default:
            return NSError(domain: PKDisbursementErrorDomain, code: PKDisbursementError.Code.unknownError.rawValue, userInfo: userInfo)
        }
    }
    #endif

    if let field = Optional(fromCxx: error.contactField()) {
        userInfo[PKPaymentErrorKey.contactFieldUserInfoKey.rawValue] = contactField(field).rawValue
        if let key = postalAddressKey(field) {
            userInfo[PKPaymentErrorKey.postalAddressUserInfoKey.rawValue] = key
        }
    }

    return NSError(domain: PKPaymentErrorDomain, code: paymentErrorCode(error.code()).rawValue, userInfo: userInfo)
}

private func errors(_ errors: borrowing WebCore.PaymentsErrorVector) -> [NSError] {
    var result: [NSError] = []
    for index in 0..<Int(errors.size()) {
        result.append(nsError(errors[index]))
    }
    return result
}

private func paymentSummaryItems(_ items: WebCore.PaymentsArrayPtr) -> [PKPaymentSummaryItem] {
    guard let result = items.get() as? [PKPaymentSummaryItem] else {
        assertionFailure("Apple Pay summary items are not all PKPaymentSummaryItem")
        return []
    }
    return result
}

extension PKPaymentRequestUpdate {
    /// Sets the shipping methods and the recurring, automatic reload, multi-token and deferred requests that every
    /// kind of update carries.
    fileprivate func setRequests(
        shippingMethods: WebCore.PaymentsShippingMethodVector,
        recurring: WebCore.ApplePayRecurringPaymentRequest?,
        automaticReload: WebCore.ApplePayAutomaticReloadPaymentRequest?,
        tokenContexts: WebCore.PaymentsTokenContextVector?,
        deferred: WebCore.ApplePayDeferredPaymentRequest?
    ) {
        #if HAVE_PASSKIT_DEFAULT_SHIPPING_METHOD
        availableShippingMethods = applePayShippingMethods(shippingMethods).get()
        #endif
        if let recurring {
            recurringPaymentRequest = WebKit.platformRecurringPaymentRequest(recurring).get()
        }
        if let automaticReload {
            automaticReloadPaymentRequest = WebKit.platformAutomaticReloadPaymentRequest(automaticReload).get()
        }
        if let tokenContexts {
            multiTokenContexts = WebKit.platformPaymentTokenContexts(tokenContexts).get()
        }
        if let deferred {
            deferredPaymentRequest = WebKit.platformDeferredPaymentRequest(deferred).get()
        }
    }
}

extension WKPaymentAuthorizationDelegate {
    func complete(merchantValidation session: WebCore.PaymentMerchantSession) {
        completeMerchantValidation(session.pkPaymentMerchantSession().get(), error: nil)
    }

    func complete(paymentMethodSelection update: WebCore.OptionalApplePayPaymentMethodUpdate) {
        guard var update = Optional(fromCxx: update) else {
            completePaymentMethodSelection(nil)
            return
        }

        let items: WebCore.PaymentsArrayPtr
        #if HAVE_PASSKIT_DISBURSEMENTS
        let lineItems: Span<WebCore.ApplePayLineItem> = update.newLineItems.span()
        if let last = lineItems.indices.last, Optional(fromCxx: lineItems[last].disbursementLineItemType) == .Disbursement {
            items = applePayDisbursementSummaryItems(update.newLineItems)
        } else {
            items = applePaySummaryItems(update.newTotal, update.newLineItems)
        }
        #else
        items = applePaySummaryItems(update.newTotal, update.newLineItems)
        #endif
        let result = PKPaymentRequestPaymentMethodUpdate(paymentSummaryItems: paymentSummaryItems(items))
        result.errors = errors(update.errors)
        result.setRequests(
            shippingMethods: update.newShippingMethods,
            recurring: Optional(fromCxx: update.newRecurringPaymentRequest),
            automaticReload: Optional(fromCxx: update.newAutomaticReloadPaymentRequest),
            tokenContexts: Optional(fromCxx: update.newMultiTokenContexts),
            deferred: Optional(fromCxx: update.newDeferredPaymentRequest)
        )
        #if HAVE_PASSKIT_INSTALLMENTS && ENABLE_APPLE_PAY_INSTALLMENTS
        result.installmentGroupIdentifier = makeSwiftString(update.installmentGroupIdentifier)
        #endif
        completePaymentMethodSelection(result)
    }

    func complete(paymentSession result: WebCore.ApplePayPaymentAuthorizationResult) {
        assert(result.isFinalState())

        let status = authorizationStatus(result.status)
        let errors = errors(result.errors)

        #if HAVE_PASSKIT_PAYMENT_ORDER_DETAILS
        if let details = Optional(fromCxx: result.orderDetails),
            let url = NSURL(string: makeSwiftString(details.webServiceURL))
        {
            let orderDetails = PKPaymentOrderDetails(
                orderTypeIdentifier: makeSwiftString(details.orderTypeIdentifier),
                orderIdentifier: makeSwiftString(details.orderIdentifier),
                webServiceURL: url as URL,
                authenticationToken: makeSwiftString(details.authenticationToken)
            )
            completePaymentSession(status, errors: errors, orderDetails: orderDetails)
            return
        }
        #endif

        completePaymentSession(status, errors: errors)
    }

    func complete(shippingContactSelection update: WebCore.OptionalApplePayShippingContactUpdate) {
        guard let update = Optional(fromCxx: update) else {
            completeShippingContactSelection(nil)
            return
        }

        let items: WebCore.PaymentsArrayPtr
        #if HAVE_PASSKIT_DISBURSEMENTS
        if Optional(fromCxx: update.newDisbursementRequest) != nil {
            items = applePayDisbursementSummaryItems(update.newLineItems)
        } else {
            items = applePaySummaryItems(update.newTotal, update.newLineItems)
        }
        #else
        items = applePaySummaryItems(update.newTotal, update.newLineItems)
        #endif
        let result = PKPaymentRequestShippingContactUpdate(paymentSummaryItems: paymentSummaryItems(items))
        result.errors = errors(update.errors)
        result.setRequests(
            shippingMethods: update.newShippingMethods,
            recurring: Optional(fromCxx: update.newRecurringPaymentRequest),
            automaticReload: Optional(fromCxx: update.newAutomaticReloadPaymentRequest),
            tokenContexts: Optional(fromCxx: update.newMultiTokenContexts),
            deferred: Optional(fromCxx: update.newDeferredPaymentRequest)
        )
        completeShippingContactSelection(result)
    }

    func complete(shippingMethodSelection update: WebCore.OptionalApplePayShippingMethodUpdate) {
        guard let update = Optional(fromCxx: update) else {
            completeShippingMethodSelection(nil)
            return
        }

        let items = applePaySummaryItems(update.newTotal, update.newLineItems)
        let result = PKPaymentRequestShippingMethodUpdate(paymentSummaryItems: paymentSummaryItems(items))
        result.setRequests(
            shippingMethods: update.newShippingMethods,
            recurring: Optional(fromCxx: update.newRecurringPaymentRequest),
            automaticReload: Optional(fromCxx: update.newAutomaticReloadPaymentRequest),
            tokenContexts: Optional(fromCxx: update.newMultiTokenContexts),
            deferred: Optional(fromCxx: update.newDeferredPaymentRequest)
        )
        completeShippingMethodSelection(result)
    }

    #if HAVE_PASSKIT_COUPON_CODE
    func complete(couponCodeChange update: WebCore.OptionalApplePayCouponCodeUpdate) {
        guard let update = Optional(fromCxx: update) else {
            completeCouponCodeChange(nil)
            return
        }

        let items = applePaySummaryItems(update.newTotal, update.newLineItems)
        let result = PKPaymentRequestCouponCodeUpdate(paymentSummaryItems: paymentSummaryItems(items))
        result.errors = errors(update.errors)
        result.setRequests(
            shippingMethods: update.newShippingMethods,
            recurring: Optional(fromCxx: update.newRecurringPaymentRequest),
            automaticReload: Optional(fromCxx: update.newAutomaticReloadPaymentRequest),
            tokenContexts: Optional(fromCxx: update.newMultiTokenContexts),
            deferred: Optional(fromCxx: update.newDeferredPaymentRequest)
        )
        completeCouponCodeChange(result)
    }
    #endif
}

private func authorizationStatus(_ status: WebCore.ApplePayPaymentAuthorizationResult.Status) -> PKPaymentAuthorizationStatus {
    switch status {
    case WebCore.paymentsAuthorizationSuccess:
        return .success
    case WebCore.paymentsAuthorizationFailure:
        return .failure
    case WebCore.paymentsAuthorizationPINRequired:
        return .pinRequired
    case WebCore.paymentsAuthorizationPINIncorrect:
        return .pinIncorrect
    case WebCore.paymentsAuthorizationPINLockout:
        return .pinLockout
    default:
        assertionFailure("Unexpected Apple Pay authorization status")
        return .failure
    }
}

#endif // ENABLE_APPLE_PAY
