/*
 * Copyright (C) 2015-2019 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(APPLE_PAY)

#include "ActiveDOMObject.h"
#include "ApplePayPaymentAuthorizationResult.h"
#include "ApplePayPaymentRequest.h"
#include "EventTarget.h"
#include "EventTargetInterfaces.h"
#include "PaymentSession.h"
#include <wtf/Ref.h>
#include <wtf/RefCounted.h>

namespace JSC {
class CallFrame;
class JSGlobalObject;
class JSValue;
}

namespace WebCore {

class DeferredPromise;
class Document;
class Payment;
class PaymentContact;
class PaymentCoordinator;
class PaymentMethod;
struct ApplePayCouponCodeUpdate;
struct ApplePayLineItem;
struct ApplePayPaymentRequest;
struct ApplePayShippingMethod;
struct ApplePayPaymentMethodUpdate;
struct ApplePayShippingContactUpdate;
struct ApplePayShippingMethodUpdate;
template<typename> class ExceptionOr;

// FIXME: Nest these two in the class. A Debug (no optimization) Swift compile of a nested C++ enum emits a descriptor that
// refers to the class's own type descriptor, which nothing defines, and WebCore does not link.
enum class ApplePaySessionState {
    Idle,

    Active,
    ShippingMethodSelected,
    ShippingContactSelected,
    PaymentMethodSelected,
#if ENABLE(APPLE_PAY_COUPON_CODE)
    CouponCodeChanged,
#endif
    CancelRequested,
    Authorized,
    Completed,

    Aborted,
    Canceled,
};

enum class ApplePaySessionMerchantValidationState {
    Idle,
    ValidatingMerchant,
    ValidationComplete,
};

class ApplePaySession final : public PaymentSession, public ActiveDOMObject, public EventTarget {
    WTF_MAKE_TZONE_ALLOCATED(ApplePaySession);
public:
    WEBCORE_EXPORT static ExceptionOr<Ref<ApplePaySession>> create(Document&, unsigned version, ApplePayPaymentRequest&&);
    WEBCORE_EXPORT virtual ~ApplePaySession();

    // ContextDestructionObserver.
    SWIFT_UNSAFE void ref() const final { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { RefCounted::deref(); }
    USING_CAN_MAKE_WEAKPTR(EventTarget);

    static constexpr auto STATUS_SUCCESS = ApplePayPaymentAuthorizationResult::Success;
    static constexpr auto STATUS_FAILURE = ApplePayPaymentAuthorizationResult::Failure;
    static constexpr auto STATUS_INVALID_BILLING_POSTAL_ADDRESS = ApplePayPaymentAuthorizationResult::InvalidBillingPostalAddress;
    static constexpr auto STATUS_INVALID_SHIPPING_POSTAL_ADDRESS = ApplePayPaymentAuthorizationResult::InvalidShippingPostalAddress;
    static constexpr auto STATUS_INVALID_SHIPPING_CONTACT = ApplePayPaymentAuthorizationResult::InvalidShippingContact;
    static constexpr auto STATUS_PIN_REQUIRED = ApplePayPaymentAuthorizationResult::PINRequired;
    static constexpr auto STATUS_PIN_INCORRECT = ApplePayPaymentAuthorizationResult::PINIncorrect;
    static constexpr auto STATUS_PIN_LOCKOUT = ApplePayPaymentAuthorizationResult::PINLockout;

    static ExceptionOr<bool> supportsVersion(Document&, unsigned version);
    static ExceptionOr<bool> canMakePayments(Document&);
    static ExceptionOr<void> canMakePaymentsWithActiveCard(Document&, String merchantIdentifier, Ref<DeferredPromise>);
    static ExceptionOr<void> openPaymentSetup(Document&, String merchantIdentifier, Ref<DeferredPromise>);

    ExceptionOr<void> begin(Document&);
    ExceptionOr<void> abort();
    ExceptionOr<void> completeMerchantValidation(JSC::JSGlobalObject&, JSC::JSValue merchantSession);
    ExceptionOr<void> completeShippingMethodSelection(ApplePayShippingMethodUpdate);
    ExceptionOr<void> completeShippingContactSelection(ApplePayShippingContactUpdate);
    ExceptionOr<void> completePaymentMethodSelection(ApplePayPaymentMethodUpdate);
#if ENABLE(APPLE_PAY_COUPON_CODE)
    ExceptionOr<void> completeCouponCodeChange(ApplePayCouponCodeUpdate);
#endif
    ExceptionOr<void> completePayment(ApplePayPaymentAuthorizationResult);

    // Old functions.
    ExceptionOr<void> completeShippingMethodSelection(unsigned short status, ApplePayLineItem newTotal, Vector<ApplePayLineItem> newLineItems);
    ExceptionOr<void> completeShippingContactSelection(unsigned short status, Vector<ApplePayShippingMethod> newShippingMethods, ApplePayLineItem newTotal, Vector<ApplePayLineItem> newLineItems);
    ExceptionOr<void> completePaymentMethodSelection(ApplePayLineItem newTotal, Vector<ApplePayLineItem> newLineItems);
    ExceptionOr<void> completePayment(unsigned short status);

    const ApplePaySessionPaymentRequest& paymentRequest() const LIFETIME_BOUND { return m_paymentRequest; }

private:
    ApplePaySession(Document&, unsigned version, ApplePaySessionPaymentRequest&&);

    // ActiveDOMObject.
    void stop() override;
    void suspend(ReasonForSuspension) override;
    NODELETE bool virtualHasPendingActivity() const final;

    // EventTarget.
    enum EventTargetInterfaceType eventTargetInterface() const override { return EventTargetInterfaceType::ApplePaySession; }
    NODELETE ScriptExecutionContext* scriptExecutionContext() const override;
    SWIFT_UNSAFE void refEventTarget() override { ref(); }
    SWIFT_UNSAFE void derefEventTarget() override { deref(); }

    // PaymentSession
    unsigned version() const override { return m_version; }
    void validateMerchant(URL&&) override;
    void didAuthorizePayment(const Payment&) override;
    void didSelectShippingMethod(const ApplePayShippingMethod&) override;
    void didSelectShippingContact(const PaymentContact&) override;
    void didSelectPaymentMethod(const PaymentMethod&) override;
#if ENABLE(APPLE_PAY_COUPON_CODE)
    void didChangeCouponCode(String&& couponCode) override;
#endif
    void didCancelPaymentSession(PaymentSessionError&&) override;

    NODELETE PaymentCoordinator& paymentCoordinator() const;

    NODELETE bool canBegin() const;
    NODELETE bool canAbort() const;
    NODELETE bool canCancel() const;
    NODELETE bool canCompleteMerchantValidation() const;
    NODELETE bool canCompleteShippingMethodSelection() const;
    NODELETE bool canCompleteShippingContactSelection() const;
    NODELETE bool canCompletePaymentMethodSelection() const;
#if ENABLE(APPLE_PAY_COUPON_CODE)
    NODELETE bool canCompleteCouponCodeChange() const;
#endif
    NODELETE bool canCompletePayment() const;
    NODELETE bool canSuspendWithoutCanceling() const;

    NODELETE bool isFinalState() const;

    // FIXME: (rdar://175273123) Swift does not convert this session to the PaymentSession& that PaymentCoordinator takes, as
    // PaymentSession is a base of this class that has a virtual base of its own.
    bool beginPaymentSession(PaymentCoordinator&, Document&);

    using State = ApplePaySessionState;
    using MerchantValidationState = ApplePaySessionMerchantValidationState;

    State m_state { State::Idle };
    MerchantValidationState m_merchantValidationState { MerchantValidationState::Idle };

    // FIXME: Read and write the two states directly. Swift reads and writes them through these because its IRGen does not
    // finish laying out this class, which has a virtual base, once Swift reads a data member.
    NODELETE State state() const { return m_state; }
    NODELETE MerchantValidationState merchantValidationState() const { return m_merchantValidationState; }
    NODELETE void setState(State state) { m_state = state; }
    NODELETE void setMerchantValidationState(MerchantValidationState state) { m_merchantValidationState = state; }

    const ApplePaySessionPaymentRequest m_paymentRequest;
    unsigned m_version;
} SWIFT_PRIVATE_FILEID("WebCore/ApplePaySession.swift");

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_EVENTTARGET(ApplePaySession)

#endif
