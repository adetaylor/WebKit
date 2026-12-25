// Copyright (C) 2016-2018 Apple Inc. All rights reserved.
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

// The Apple Pay session's state machine. Mac only, as PaymentRequestValidation.swift is: the C++ these replace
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
internal import WebCore_Private.Core.ApplePaySession
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Page
internal import WebCore_Private.Core.PaymentCoordinator
internal import WebCore_Private.Core.PaymentSession
internal import WebCore_Private.Core.PaymentsSwiftTypes
internal import WebCore_Private.Core.ScriptTrackingPrivacyCategory
internal import wtf

extension WebCore.ApplePaySession {
    // The states are read through state() and merchantValidationState(), not m_state: a read of a data member of this
    // class makes the optimizing compile's IRGen lay the class out, and that does not finish.

    /// Whether the session has begun and has not reached a final state: the states `abort` and a cancellation act in,
    /// and the states `suspend` cancels the session from.
    private var isInProgress: Bool {
        switch state() {
        case .Idle, .Aborted, .Completed, .Canceled:
            false
        case .Active, .Authorized, .ShippingMethodSelected, .ShippingContactSelected, .PaymentMethodSelected, .CancelRequested:
            true
        #if ENABLE_APPLE_PAY_COUPON_CODE
        case .CouponCodeChanged:
            true
        #endif
        @unknown default:
            fatalError("A session state that is not in the enumeration")
        }
    }

    @cxx
    @implementation
    func canBegin() -> Bool {
        state() == .Idle
    }

    @cxx
    @implementation
    func canAbort() -> Bool {
        isInProgress
    }

    @cxx
    @implementation
    func canCancel() -> Bool {
        isInProgress
    }

    @cxx
    @implementation
    func canCompleteMerchantValidation() -> Bool {
        state() == .Active && merchantValidationState() == .ValidatingMerchant
    }

    @cxx
    @implementation
    func canCompleteShippingMethodSelection() -> Bool {
        state() == .ShippingMethodSelected
    }

    @cxx
    @implementation
    func canCompleteShippingContactSelection() -> Bool {
        state() == .ShippingContactSelected
    }

    @cxx
    @implementation
    func canCompletePaymentMethodSelection() -> Bool {
        state() == .PaymentMethodSelected
    }

    #if ENABLE_APPLE_PAY_COUPON_CODE
    @cxx
    @implementation
    func canCompleteCouponCodeChange() -> Bool {
        state() == .CouponCodeChanged
    }
    #endif

    @cxx
    @implementation
    func canCompletePayment() -> Bool {
        state() == .Authorized
    }

    @cxx
    @implementation
    func canSuspendWithoutCanceling() -> Bool {
        !isInProgress
    }

    // MARK: - Session

    @cxx
    @implementation
    func begin(_ document: WebCore.Document) -> WebCore.PaymentsExceptionOrVoid {
        if !canBegin() {
            return .init(consuming: accessError("Payment session is already active."))
        }

        let coordinator = paymentCoordinator()
        if coordinator.hasActiveSession() {
            return .init(consuming: accessError("Page already has an active payment session."))
        }
        if !beginPaymentSession(coordinator, document) {
            return .init(consuming: accessError("There is already has an active payment session."))
        }

        setState(.Active)
        return .init()
    }

    @cxx
    @implementation
    func abort() -> WebCore.PaymentsExceptionOrVoid {
        if !canAbort() {
            return .init(consuming: accessError())
        }

        setState(.Aborted)
        paymentCoordinator().abortPaymentSession()

        return .init()
    }

    @cxx
    @implementation
    func stop() {
        if !canAbort() {
            return
        }

        setState(.Aborted)
        paymentCoordinator().abortPaymentSession()
    }

    @cxx
    @implementation
    func suspend(_ reason: WebCore.ReasonForSuspension) {
        if reason != .BackForwardCache {
            return
        }

        if canSuspendWithoutCanceling() {
            return
        }

        // The wrapper must stay alive until the cancel event is queued, and the pending activity
        // ends once the state is final.
        let jsWrapperProtector = WebCore.paymentsMakePendingActivity(self)

        setState(.Canceled)
        paymentCoordinator().abortPaymentSession()
        WebCore.paymentsQueueCancelEvent(self)
        withExtendedLifetime(jsWrapperProtector) {}
    }

    // MARK: - Capability statics

    @cxx
    @implementation
    static func supportsVersion(_ document: WebCore.Document, _ version: UInt32) -> WebCore.PaymentsExceptionOrBool {
        if version == 0 {
            return .init(consuming: accessError())
        }

        if let failure = sessionCreationFailure(document) {
            return .init(consuming: failure)
        }

        guard let coordinator = pageCoordinator(of: document) else {
            return .init(consuming: accessError())
        }

        return .init(consuming: coordinator.supportsVersion(document, version))
    }

    @cxx
    @implementation
    static func canMakePayments(_ document: WebCore.Document) -> WebCore.PaymentsExceptionOrBool {
        if let failure = sessionCreationFailure(document) {
            return .init(consuming: failure)
        }

        guard let coordinator = pageCoordinator(of: document) else {
            return .init(consuming: accessError())
        }

        return .init(consuming: coordinator.canMakePayments())
    }

    @cxx
    @implementation
    @MainActor
    static func canMakePaymentsWithActiveCard(
        _ document: WebCore.Document,
        _ merchantIdentifier: WTF.String,
        _ promise: WebCore.PaymentsPromiseRef
    ) -> WebCore.PaymentsExceptionOrVoid {
        if let failure = sessionCreationFailure(document) {
            return .init(consuming: failure)
        }

        // The promise is held by a main-actor closure, which is Sendable: the Function blocks below may be passed
        // between threads, and each runs this closure under assumeIsolated, on the main thread, where script runs and
        // where the promise is resolved.
        let resolve: @MainActor (Bool) -> Void = { canMakePayments in
            WebCore.paymentsResolveBoolean(promise.get(), canMakePayments)
        }

        if !shouldDiscloseApplePayCapability(document) {
            guard let coordinator = pageCoordinator(of: document) else {
                return .init(consuming: accessError())
            }

            let canMakePayments = coordinator.canMakePayments()

            // The promise settles on a later turn of the main run loop, after the script that asked has returned.
            WTF.callOnMainRunLoop(
                consuming: WTF.VoidFunction({
                    MainActor.assumeIsolated { resolve(canMakePayments) }
                })
            )
            return .init()
        }

        guard let coordinator = pageCoordinator(of: document) else {
            return .init(consuming: accessError())
        }

        coordinator.canMakePaymentsWithActiveCard(
            document,
            merchantIdentifier,
            consuming: WebCore.PaymentsBoolHandler({ (canMakePayments: Bool) in
                MainActor.assumeIsolated { resolve(canMakePayments) }
            })
        )
        return .init()
    }

    @cxx
    @implementation
    @MainActor
    static func openPaymentSetup(
        _ document: WebCore.Document,
        _ merchantIdentifier: WTF.String,
        _ promise: WebCore.PaymentsPromiseRef
    ) -> WebCore.PaymentsExceptionOrVoid {
        if let failure = sessionCreationFailure(document) {
            return .init(consuming: failure)
        }

        if !WebCore.paymentsProcessingUserGesture() {
            return .init(consuming: accessError("Must call ApplePaySession.openPaymentSetup from a user gesture handler."))
        }

        guard let coordinator = pageCoordinator(of: document) else {
            return .init(consuming: accessError())
        }

        // As in canMakePaymentsWithActiveCard, the promise is held by a main-actor closure.
        let resolve: @MainActor (Bool) -> Void = { result in
            WebCore.paymentsResolveBoolean(promise.get(), result)
        }

        coordinator.openPaymentSetup(
            document,
            merchantIdentifier,
            consuming: WebCore.PaymentsBoolHandler({ (result: Bool) in
                MainActor.assumeIsolated { resolve(result) }
            })
        )

        return .init()
    }

    // MARK: - Completion

    @cxx
    @implementation
    func completeShippingMethodSelection(
        _ update: WebCore.ApplePayShippingMethodUpdate
    )
        -> WebCore.PaymentsExceptionOrVoid
    {
        if !canCompleteShippingMethodSelection() {
            return .init(consuming: accessError())
        }
        var update = update
        if let failure = conversionFailure(&update) {
            return .init(consuming: failure)
        }

        setState(.Active)
        paymentCoordinator().completeShippingMethodSelection(consuming: .init(update))

        return .init()
    }

    @cxx
    @implementation
    func completeShippingContactSelection(
        _ update: WebCore.ApplePayShippingContactUpdate
    )
        -> WebCore.PaymentsExceptionOrVoid
    {
        if !canCompleteShippingContactSelection() {
            return .init(consuming: accessError())
        }
        var update = update
        if let failure = conversionFailure(&update) {
            return .init(consuming: failure)
        }

        setState(.Active)
        paymentCoordinator().completeShippingContactSelection(consuming: .init(update))

        return .init()
    }

    @cxx
    @implementation
    func completePaymentMethodSelection(
        _ update: WebCore.ApplePayPaymentMethodUpdate
    )
        -> WebCore.PaymentsExceptionOrVoid
    {
        if !canCompletePaymentMethodSelection() {
            return .init(consuming: accessError())
        }
        var update = update
        if let failure = conversionFailure(&update) {
            return .init(consuming: failure)
        }

        setState(.Active)
        paymentCoordinator().completePaymentMethodSelection(consuming: .init(update))

        return .init()
    }

    #if ENABLE_APPLE_PAY_COUPON_CODE
    @cxx
    @implementation
    func completeCouponCodeChange(_ update: WebCore.ApplePayCouponCodeUpdate) -> WebCore.PaymentsExceptionOrVoid {
        if !canCompleteCouponCodeChange() {
            return .init(consuming: accessError())
        }
        var update = update
        if let failure = conversionFailure(&update) {
            return .init(consuming: failure)
        }

        setState(.Active)
        paymentCoordinator().completeCouponCodeChange(consuming: .init(update))

        return .init()
    }
    #endif

    @cxx
    @implementation
    func completePayment(_ result: WebCore.ApplePayPaymentAuthorizationResult) -> WebCore.PaymentsExceptionOrVoid {
        if !canCompletePayment() {
            return .init(consuming: accessError())
        }
        var result = result
        if let failure = conversionFailure(&result) {
            return .init(consuming: failure)
        }

        let isFinalState = result.isFinalState()

        paymentCoordinator().completePaymentSession(consuming: result)

        setState(isFinalState ? .Completed : .Active)

        return .init()
    }

    // MARK: - Completion with a status

    @cxx
    @implementation
    func completeShippingMethodSelection(
        _ status: UInt16,
        _ newTotal: WebCore.ApplePayLineItem,
        _ newLineItems: WebCore.PaymentsLineItemVector
    ) -> WebCore.PaymentsExceptionOrVoid {
        switch status {
        case WebCore.paymentsAuthorizationSuccess:
            break

        case WebCore.paymentsAuthorizationFailure,
            WebCore.paymentsAuthorizationInvalidBillingPostalAddress,
            WebCore.paymentsAuthorizationInvalidShippingPostalAddress,
            WebCore.paymentsAuthorizationInvalidShippingContact,
            WebCore.paymentsAuthorizationPINRequired,
            WebCore.paymentsAuthorizationPINIncorrect,
            WebCore.paymentsAuthorizationPINLockout:
            // This is a fatal error. Cancel the request.
            setState(.CancelRequested)
            paymentCoordinator().cancelPaymentSession()
            return .init()

        default:
            return .init(consuming: accessError())
        }

        var update = WebCore.ApplePayShippingMethodUpdate()
        update.newTotal = newTotal
        update.newLineItems = newLineItems

        return completeShippingMethodSelection(update)
    }

    @cxx
    @implementation
    func completeShippingContactSelection(
        _ status: UInt16,
        _ newShippingMethods: WebCore.PaymentsShippingMethodVector,
        _ newTotal: WebCore.ApplePayLineItem,
        _ newLineItems: WebCore.PaymentsLineItemVector
    ) -> WebCore.PaymentsExceptionOrVoid {
        var update = WebCore.ApplePayShippingContactUpdate()

        switch status {
        case WebCore.paymentsAuthorizationSuccess:
            break

        case WebCore.paymentsAuthorizationFailure,
            WebCore.paymentsAuthorizationPINRequired,
            WebCore.paymentsAuthorizationPINIncorrect,
            WebCore.paymentsAuthorizationPINLockout:
            update.errors.append(consuming: contactError(.Unknown))

        case WebCore.paymentsAuthorizationInvalidBillingPostalAddress:
            update.errors.append(consuming: contactError(.BillingContactInvalid))

        case WebCore.paymentsAuthorizationInvalidShippingPostalAddress:
            update.errors.append(consuming: contactError(.ShippingContactInvalid, postalAddress: true))

        case WebCore.paymentsAuthorizationInvalidShippingContact:
            update.errors.append(consuming: contactError(.ShippingContactInvalid))

        default:
            return .init(consuming: accessError())
        }

        update.newShippingMethods = newShippingMethods
        update.newTotal = newTotal
        update.newLineItems = newLineItems

        return completeShippingContactSelection(update)
    }

    @cxx
    @implementation
    func completePaymentMethodSelection(
        _ newTotal: WebCore.ApplePayLineItem,
        _ newLineItems: WebCore.PaymentsLineItemVector
    ) -> WebCore.PaymentsExceptionOrVoid {
        var update = WebCore.ApplePayPaymentMethodUpdate()
        update.newTotal = newTotal
        update.newLineItems = newLineItems

        return completePaymentMethodSelection(update)
    }

    @cxx
    @implementation
    func completePayment(_ status: UInt16) -> WebCore.PaymentsExceptionOrVoid {
        var result = WebCore.ApplePayPaymentAuthorizationResult()
        result.status = status

        return completePayment(result)
    }
}

// MARK: - Conversion

/// `ApplePaySession::create`'s conversion of the request a script gave, on top of `base`, the request the members that
/// every Apple Pay request has were converted into: the exception for the first member that is not valid, or the
/// session's request.
extension WebCore {
    @cxx
    @implementation
    static func paymentsConvertSessionRequest(
        _ base: WebCore.ApplePaySessionPaymentRequest,
        _ paymentRequest: WebCore.ApplePayPaymentRequest
    ) -> WebCore.PaymentsExceptionOrSessionRequest {
        var base = base
        base.setRequester(.ApplePayJS)
        base.setCurrencyCode(paymentRequest.currencyCode)

        let total = paymentRequest.total
        if let failure = totalConversionFailure(total) {
            return .init(consuming: failure)
        }
        base.setTotal(total)

        var lineItems = Optional(fromCxx: paymentRequest.lineItems) ?? WebCore.PaymentsLineItemVector()
        if let failure = lineItemsFailure(&lineItems) {
            return .init(consuming: failure)
        }
        base.setLineItems(lineItems)

        base.setShippingType(paymentRequest.shippingType)

        if let shippingMethods = Optional(fromCxx: paymentRequest.shippingMethods) {
            if let failure = shippingMethodsFailure(shippingMethods) {
                return .init(consuming: failure)
            }
            base.setShippingMethods(shippingMethods)
        }

        #if ENABLE_APPLE_PAY_RECURRING_PAYMENTS
        if let recurringPaymentRequest = Optional(fromCxx: paymentRequest.recurringPaymentRequest) {
            if let failure = recurringFailure(recurringPaymentRequest) {
                return .init(consuming: failure)
            }
            base.setRecurringPaymentRequest(consuming: .init(recurringPaymentRequest))
        }
        #endif

        #if ENABLE_APPLE_PAY_AUTOMATIC_RELOAD_PAYMENTS
        if let automaticReloadPaymentRequest = Optional(fromCxx: paymentRequest.automaticReloadPaymentRequest) {
            if let failure = automaticReloadFailure(automaticReloadPaymentRequest) {
                return .init(consuming: failure)
            }
            base.setAutomaticReloadPaymentRequest(consuming: .init(automaticReloadPaymentRequest))
        }
        #endif

        #if ENABLE_APPLE_PAY_MULTI_MERCHANT_PAYMENTS
        if let multiTokenContexts = Optional(fromCxx: paymentRequest.multiTokenContexts) {
            let contexts: Span<WebCore.ApplePayPaymentTokenContext> = multiTokenContexts.span()
            for index in contexts.indices {
                if let failure = amountFailure(contexts[index].amount) {
                    return .init(consuming: failure)
                }
            }
            base.setMultiTokenContexts(consuming: .init(multiTokenContexts))
        }
        #endif

        #if ENABLE_APPLE_PAY_DEFERRED_PAYMENTS
        if let deferredPaymentRequest = Optional(fromCxx: paymentRequest.deferredPaymentRequest) {
            if let failure = exceptionOf(deferredPaymentRequest.validate()) {
                return .init(consuming: failure)
            }
            base.setDeferredPaymentRequest(consuming: .init(deferredPaymentRequest))
        }
        #endif

        #if ENABLE_APPLE_PAY_DISBURSEMENTS
        if let disbursementRequest = Optional(fromCxx: paymentRequest.disbursementRequest) {
            base.setDisbursementRequest(consuming: .init(disbursementRequest))
        }
        #endif

        // FIXME: Merge this validation into the validation we are doing above.
        if let failure = exceptionOf(WebCore.paymentsValidateSessionRequest(base)) {
            return .init(consuming: failure)
        }

        return .init(consuming: base)
    }
}

#if ENABLE_APPLE_PAY_RECURRING_PAYMENTS
private func recurringFailure(_ request: WebCore.ApplePayRecurringPaymentRequest) -> WebCore.Exception? {
    if let failure = billingFailure(
        request.regularBilling,
        name: "regularBilling",
        timing: .Recurring,
        timingMessage: "a 'recurring'"
    ) {
        return failure
    }
    if let trialBilling = Optional(fromCxx: request.trialBilling),
        let failure = billingFailure(trialBilling, name: "trialBilling", timing: .Recurring, timingMessage: "a 'recurring'")
    {
        return failure
    }
    return urlFailures(request.managementURL, request.tokenNotificationURL)
}
#endif

#if ENABLE_APPLE_PAY_AUTOMATIC_RELOAD_PAYMENTS
private func automaticReloadFailure(_ request: WebCore.ApplePayAutomaticReloadPaymentRequest) -> WebCore.Exception? {
    let billing = request.automaticReloadBilling
    if let failure = billingFailure(
        billing,
        name: "automaticReloadBilling",
        timing: .AutomaticReload,
        timingMessage: "an 'automaticReload'"
    ) {
        return failure
    }
    if !isValidDecimalMonetaryValue(billing.automaticReloadPaymentThresholdAmount) {
        return WebCore.Exception(
            .TypeError,
            quotedValueMessage(
                billing.automaticReloadPaymentThresholdAmount,
                "\" is not a valid automaticReloadPaymentThresholdAmount."
            )
        )
    }
    return urlFailures(request.managementURL, request.tokenNotificationURL)
}
#endif

#if ENABLE_APPLE_PAY_RECURRING_PAYMENTS || ENABLE_APPLE_PAY_AUTOMATIC_RELOAD_PAYMENTS
/// The failure of a billing line item of a recurring-style request: its timing, its label and its amount, which a pending
/// one need not have.
private func billingFailure(
    _ billing: WebCore.ApplePayLineItem,
    name: Swift.String,
    timing: WebCore.ApplePayPaymentTiming,
    timingMessage: Swift.String
) -> WebCore.Exception? {
    if billing.paymentTiming != timing {
        return typeFailure("'\(name)' must be \(timingMessage) line item.")
    }
    if billing.label.isNull() {
        return typeFailure("Missing label for '\(name)'.")
    }
    if billing.type != .Pending, let failure = amountFailure(billing.amount) {
        return failure
    }
    return nil
}

/// The failure of a request's management URL, which it must have, and of its token notification URL, which it may lack.
private func urlFailures(_ managementURL: WTF.String, _ tokenNotificationURL: WTF.String) -> WebCore.Exception? {
    if let failure = urlFailure(managementURL) {
        return failure
    }
    if !tokenNotificationURL.isNull(), let failure = urlFailure(tokenNotificationURL) {
        return failure
    }
    return nil
}

private func urlFailure(_ url: WTF.String) -> WebCore.Exception? {
    // 'nil' works around rdar://162310543
    // Safety: it's OK to pass a null pointer for the base URL; in fact it's the default
    if unsafe WTF.URL(url, nil).isValid() {
        return nil
    }
    return WebCore.Exception(.TypeError, quotedValueMessage(url, "\" is not a valid URL."))
}
#endif

/// A `TypeError` with `message`.
private func typeFailure(_ message: Swift.String) -> WebCore.Exception {
    WebCore.Exception(.TypeError, makeWTFString(message))
}

/// The `TypeError` for an amount that is not a valid decimal monetary value, if `amount` is not one.
private func amountFailure(_ amount: WTF.String) -> WebCore.Exception? {
    if isValidDecimalMonetaryValue(amount) {
        return nil
    }
    return WebCore.Exception(.TypeError, quotedValueMessage(amount, "\" is not a valid amount."))
}

/// The failure of a total: an amount that is not valid, or a label or amount that the validator rejects.
private func totalConversionFailure(_ total: WebCore.ApplePayLineItem) -> WebCore.Exception? {
    if let failure = amountFailure(total.amount) {
        return failure
    }
    return totalFailure(total.label, total.amount)
}

/// The failure of a line item, which a pending one cannot have: it is given no amount.
private func lineItemFailure(_ lineItem: inout WebCore.ApplePayLineItem) -> WebCore.Exception? {
    if lineItem.type == .Pending {
        // It is OK for pending types to not have an amount.
        lineItem.amount = WTF.String()
        return nil
    }
    return amountFailure(lineItem.amount)
}

private func lineItemsFailure(_ lineItems: inout WebCore.PaymentsLineItemVector) -> WebCore.Exception? {
    var span: MutableSpan<WebCore.ApplePayLineItem> = lineItems.mutableSpan()
    for index in span.indices {
        if let failure = lineItemFailure(&span[index]) {
            return failure
        }
    }
    return nil
}

private func shippingMethodsFailure(_ shippingMethods: WebCore.PaymentsShippingMethodVector) -> WebCore.Exception? {
    let span: Span<WebCore.ApplePayShippingMethod> = shippingMethods.span()
    for index in span.indices {
        if let failure = amountFailure(span[index].amount) {
            return failure
        }
    }
    return nil
}

private func conversionFailure(_ update: inout WebCore.ApplePayPaymentMethodUpdate) -> WebCore.Exception? {
    if let failure = totalConversionFailure(update.newTotal) {
        return failure
    }
    return lineItemsFailure(&update.newLineItems)
}

private func conversionFailure(_ update: inout WebCore.ApplePayShippingMethodUpdate) -> WebCore.Exception? {
    if let failure = totalConversionFailure(update.newTotal) {
        return failure
    }
    return lineItemsFailure(&update.newLineItems)
}

private func conversionFailure(_ update: inout WebCore.ApplePayShippingContactUpdate) -> WebCore.Exception? {
    if let failure = shippingMethodsFailure(update.newShippingMethods) {
        return failure
    }
    if let failure = totalConversionFailure(update.newTotal) {
        return failure
    }
    return lineItemsFailure(&update.newLineItems)
}

#if ENABLE_APPLE_PAY_COUPON_CODE
private func conversionFailure(_ update: inout WebCore.ApplePayCouponCodeUpdate) -> WebCore.Exception? {
    if let failure = shippingMethodsFailure(update.newShippingMethods) {
        return failure
    }
    if let failure = totalConversionFailure(update.newTotal) {
        return failure
    }
    return lineItemsFailure(&update.newLineItems)
}
#endif

/// The failure of an authorization result, whose status the session maps to the ones it passes on.
private func conversionFailure(_ result: inout WebCore.ApplePayPaymentAuthorizationResult) -> WebCore.Exception? {
    switch result.status {
    case WebCore.paymentsAuthorizationSuccess,
        WebCore.paymentsAuthorizationFailure,
        WebCore.paymentsAuthorizationPINRequired,
        WebCore.paymentsAuthorizationPINIncorrect,
        WebCore.paymentsAuthorizationPINLockout:
        break

    case WebCore.paymentsAuthorizationInvalidBillingPostalAddress:
        result.status = WebCore.paymentsAuthorizationFailure
        result.errors.insert(0, consuming: contactError(.BillingContactInvalid))

    case WebCore.paymentsAuthorizationInvalidShippingPostalAddress:
        result.status = WebCore.paymentsAuthorizationFailure
        result.errors.insert(0, consuming: contactError(.ShippingContactInvalid, postalAddress: true))

    case WebCore.paymentsAuthorizationInvalidShippingContact:
        result.status = WebCore.paymentsAuthorizationFailure
        result.errors.insert(0, consuming: contactError(.ShippingContactInvalid))

    default:
        return accessError()
    }

    #if ENABLE_APPLE_PAY_PAYMENT_ORDER_DETAILS
    if var orderDetails = Optional(fromCxx: result.orderDetails) {
        if let failure = orderDetailsFailure(&orderDetails) {
            return failure
        }
        result.orderDetails = .init(orderDetails)
    }
    #endif

    return nil
}

#if ENABLE_APPLE_PAY_PAYMENT_ORDER_DETAILS
/// The failure of order details, which are replaced by the converted ones when they are valid.
private func orderDetailsFailure(_ orderDetails: inout WebCore.ApplePayPaymentOrderDetails) -> WebCore.Exception? {
    var converted = WebCore.convertAndValidate(consuming: orderDetails)
    if converted.hasException() {
        // Safety: converted holds an exception, which is released once.
        return unsafe converted.releaseException()
    }
    // Safety: converted holds a value, which is released once.
    orderDetails = unsafe converted.releaseReturnValue()
    return nil
}
#endif

/// An error for the contact of the user's payment: the code, and the postal address as the field when it is the one at fault.
private func contactError(_ code: WebCore.ApplePayErrorCode, postalAddress: Bool = false) -> WebCore.PaymentsErrorRef {
    if postalAddress {
        return WebCore.ApplePayError.create(code, .init(.PostalAddress), WTF.String(), .init())
    }
    return WebCore.ApplePayError.create(code, .init(), WTF.String(), .init())
}

// MARK: - Helpers

/// The payment coordinator of the page `document` is in, or nil when it is in none.
private func pageCoordinator(of document: WebCore.Document) -> WebCore.PaymentCoordinator? {
    guard let page = document.page() else {
        return nil
    }

    // Safety: the coordinator is a reference-counted object that the page owns; Swift retains it for as long as the caller
    // holds it, so the lifetime-bound reference does not outlive the page's coordinator.
    return unsafe page.paymentCoordinator()
}

/// The exception that stops a script from creating or asking about a session in `document`, if there is one.
private func sessionCreationFailure(_ document: WebCore.Document) -> WebCore.Exception? {
    exceptionOf(WebCore.PaymentSession.canCreateSession(document))
}

/// The exception `result` holds, or nil when it holds none.
private func exceptionOf(_ result: consuming WebCore.PaymentsExceptionOrVoid) -> WebCore.Exception? {
    if !result.hasException() {
        return nil
    }
    // Safety: result holds an exception, which is released once.
    return unsafe result.releaseException()
}

/// Whether a script may learn if the user has an active card: not in an ephemeral session, not when the page is protected
/// from script tracking, and only where the settings allow it.
private func shouldDiscloseApplePayCapability(_ document: WebCore.Document) -> Bool {
    guard let page = document.page(), !page.usesEphemeralSession(),
        !document.requiresScriptTrackingPrivacyProtection(.Payments)
    else {
        return false
    }

    return document.settings().applePayCapabilityDisclosureAllowed()
}

/// An `InvalidAccessError` with no message.
private func accessError() -> WebCore.Exception {
    WebCore.Exception(.InvalidAccessError, WTF.String())
}

/// An `InvalidAccessError` with `message`.
private func accessError(_ message: StaticString) -> WebCore.Exception {
    WebCore.Exception(.InvalidAccessError, makeWTFString(message.description))
}

#endif // WTF_PLATFORM_MAC
