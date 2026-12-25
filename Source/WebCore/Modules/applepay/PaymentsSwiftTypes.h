/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#if ENABLE(APPLE_PAY) && ENABLE(PAYMENT_REQUEST)

#include <WebCore/ActiveDOMObject.h>
#include <WebCore/ApplePayContactField.h>
#include <WebCore/ApplePayCouponCodeUpdate.h>
#include <WebCore/ApplePayError.h>
#include <WebCore/ApplePayLineItem.h>
#include <WebCore/ApplePayMerchantCapability.h>
#include <WebCore/ApplePayPaymentAuthorizationResult.h>
#include <WebCore/ApplePayPaymentMethodUpdate.h>
#include <WebCore/ApplePayPaymentOrderDetails.h>
#include <WebCore/ApplePayPaymentRequest.h>
#include <WebCore/ApplePaySession.h>
#include <WebCore/ApplePaySessionPaymentRequest.h>
#include <WebCore/ApplePayShippingContactUpdate.h>
#include <WebCore/ApplePayShippingMethod.h>
#include <WebCore/ApplePayShippingMethodUpdate.h>
#include <WebCore/ExceptionOr.h>
#include <WebCore/PaymentRequestValidator.h>
#include <wtf/Function.h>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>
#include <wtf/URL.h>
#include <wtf/Vector.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/WTFString.h>

// The types that the Swift Apple Pay and Payment Request validation exchanges with its C++ callers.

namespace WebCore {

class DeferredPromise;
class Document;
class Frame;

using PaymentsExceptionOrVoid = ExceptionOr<void>;
using PaymentsExceptionOrContactFields = ExceptionOr<ApplePaySessionPaymentRequestContactFields>;
using PaymentsMerchantCapabilities = ApplePaySessionPaymentRequest::MerchantCapabilities;
using PaymentsExceptionOrMerchantCapabilities = ExceptionOr<PaymentsMerchantCapabilities>;
using PaymentsStringVector = Vector<String>;
using PaymentsContactFieldVector = Vector<ApplePayContactField>;
using PaymentsMerchantCapabilityVector = Vector<ApplePayMerchantCapability>;

// The Apple Pay session's statics' results and parameters, which Swift does not spell: it imports a Ref and a Function with
// every default template argument written out.
using PaymentsExceptionOrBool = ExceptionOr<bool>;
using PaymentsPromiseRef = Ref<DeferredPromise>;
using PaymentsBoolHandler = Function<void(bool)>;

// The Apple Pay session's updates and errors, spelled for the same reason.
using PaymentsLineItemVector = Vector<ApplePayLineItem>;
using PaymentsShippingMethodVector = Vector<ApplePayShippingMethod>;
using PaymentsErrorRef = Ref<ApplePayError>;
using PaymentsErrorVector = Vector<Ref<ApplePayError>>;
using PaymentsTokenContextVector = Vector<ApplePayPaymentTokenContext>;
using PaymentsExceptionOrSessionRequest = ExceptionOr<ApplePaySessionPaymentRequest>;
#if ENABLE(APPLE_PAY_PAYMENT_ORDER_DETAILS)
using PaymentsExceptionOrOrderDetails = ExceptionOr<ApplePayPaymentOrderDetails>;
#endif

// FIXME: Remove this when Swift calls DeferredPromise::resolve<IDLBoolean>, a template it cannot instantiate.
void paymentsResolveBoolean(DeferredPromise&, bool);

// FIXME: Remove this when Swift calls UserGestureIndicator::processingUserGesture, as the class does not import.
bool paymentsProcessingUserGesture();

// The request validator's check of the members of a session's request that its conversion leaves to it.
// FIXME: Remove this when Swift spells an OptionSet of the validator's fields.
inline PaymentsExceptionOrVoid paymentsValidateSessionRequest(const ApplePaySessionPaymentRequest& request)
{
    constexpr OptionSet fieldsToValidate = {
        PaymentRequestValidator::Field::MerchantCapabilities,
        PaymentRequestValidator::Field::SupportedNetworks,
        PaymentRequestValidator::Field::CountryCode,
        PaymentRequestValidator::Field::CurrencyCode,
        PaymentRequestValidator::Field::Total,
        PaymentRequestValidator::Field::ShippingMethods,
    };
    return PaymentRequestValidator::validate(request, fieldsToValidate);
}

// ApplePaySession::create's conversion of the request a script gave, implemented in Swift.
PaymentsExceptionOrSessionRequest paymentsConvertSessionRequest(ApplePaySessionPaymentRequest, ApplePayPaymentRequest);

// ApplePayPaymentAuthorizationResult's statuses, which are static constants of a struct that Swift does not import.
// FIXME: (rdar://186743273) Remove these when Swift imports static constexpr members.
constexpr uint16_t paymentsAuthorizationSuccess = ApplePayPaymentAuthorizationResult::Success;
constexpr uint16_t paymentsAuthorizationFailure = ApplePayPaymentAuthorizationResult::Failure;
constexpr uint16_t paymentsAuthorizationInvalidBillingPostalAddress = ApplePayPaymentAuthorizationResult::InvalidBillingPostalAddress;
constexpr uint16_t paymentsAuthorizationInvalidShippingPostalAddress = ApplePayPaymentAuthorizationResult::InvalidShippingPostalAddress;
constexpr uint16_t paymentsAuthorizationInvalidShippingContact = ApplePayPaymentAuthorizationResult::InvalidShippingContact;
constexpr uint16_t paymentsAuthorizationPINRequired = ApplePayPaymentAuthorizationResult::PINRequired;
constexpr uint16_t paymentsAuthorizationPINIncorrect = ApplePayPaymentAuthorizationResult::PINIncorrect;
constexpr uint16_t paymentsAuthorizationPINLockout = ApplePayPaymentAuthorizationResult::PINLockout;

// The frame of a document and the parent of a frame, which Swift does not import.
// FIXME: Remove these when Swift imports Document::frame() and FrameTree::parent().
Frame* paymentsDocumentFrame(const Document&) SWIFT_RETURNS_UNRETAINED;
Frame* paymentsParentFrame(const Frame&) SWIFT_RETURNS_UNRETAINED;

// The pending activity that keeps a session's script wrapper alive, and the event that reports its cancellation.
// FIXME: Remove these when Swift imports ActiveDOMObject::makePendingActivity and queueTaskToDispatchEvent.
using PaymentsPendingActivity = Ref<ActiveDOMObject::PendingActivity<ApplePaySession>>;
PaymentsPendingActivity paymentsMakePendingActivity(ApplePaySession&);
void paymentsQueueCancelEvent(ApplePaySession&);

// The instant funds out capability exists only with ENABLE(APPLE_PAY_DISBURSEMENTS): -1 is no capability.
// FIXME: Remove this when the platform's feature flags are visible to Swift.
#if ENABLE(APPLE_PAY_DISBURSEMENTS)
constexpr int paymentsInstantFundsOutCapability = static_cast<int>(ApplePayMerchantCapability::SupportsInstantFundsOut);
inline void paymentsSetInstantFundsOut(PaymentsMerchantCapabilities& capabilities) { capabilities.supportsInstantFundsOut = true; }
#else
constexpr int paymentsInstantFundsOutCapability = -1;
inline void paymentsSetInstantFundsOut(PaymentsMerchantCapabilities&) { }
#endif

// ICU's lists are walked through a null-terminated array of C strings and an enumeration, which Swift cannot read safely.
// FIXME: Remove these when a Swift file imports ICU's lists.
bool paymentsIsISOCountryCode(const String&);
bool paymentsIsISOCurrencyCode(const String&);

// A String's characters as bytes if it is 8-bit, as UTF-16 code units if it is not, and none in the other width, so Swift reads
// them in one call.
// FIXME: Remove these when String's span8() and span16() import into Swift as lifetime-checked Spans.
inline std::span<const uint8_t> paymentsSpan8(const String& string LIFETIME_BOUND) { return string.is8Bit() ? byteCast<uint8_t>(string.span8()) : std::span<const uint8_t> { }; }
inline std::span<const char16_t> paymentsSpan16(const String& string LIFETIME_BOUND) { return string.is8Bit() ? std::span<const char16_t> { } : string.span16(); }

} // namespace WebCore

#endif // ENABLE(APPLE_PAY) && ENABLE(PAYMENT_REQUEST)
