/*
 * Copyright (C) 2019 Apple Inc. All rights reserved.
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

#include <WebCore/ApplePayLineItem.h>
#include <wtf/RetainPtr.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

OBJC_CLASS NSArray;
OBJC_CLASS NSDecimalNumber;
OBJC_CLASS PKAutomaticReloadPaymentSummaryItem;
OBJC_CLASS PKDeferredPaymentSummaryItem;
OBJC_CLASS PKPaymentSummaryItem;
OBJC_CLASS PKRecurringPaymentSummaryItem;

namespace WebCore {

// The results spelled once, as Swift imports a RetainPtr of each class as its own type.
using PaymentsSummaryItemPtr = RetainPtr<PKPaymentSummaryItem>;
using PaymentsArrayPtr = RetainPtr<NSArray>;

#if HAVE(PASSKIT_RECURRING_SUMMARY_ITEM)
using PaymentsRecurringSummaryItemPtr = RetainPtr<PKRecurringPaymentSummaryItem>;
#endif
#if HAVE(PASSKIT_DEFERRED_SUMMARY_ITEM)
using PaymentsDeferredSummaryItemPtr = RetainPtr<PKDeferredPaymentSummaryItem>;
#endif
#if HAVE(PASSKIT_AUTOMATIC_RELOAD_SUMMARY_ITEM)
using PaymentsAutomaticReloadSummaryItemPtr = RetainPtr<PKAutomaticReloadPaymentSummaryItem>;
#endif

WEBCORE_EXPORT NSDecimalNumber *toDecimalNumber(const String& amount);

} // namespace WebCore

// Defined in PaymentSummaryItems.swift. Swift matches only a global function, and takes the line items by value, since
// a parameter taken by reference needs `@unsafe` there.
#if HAVE(PASSKIT_RECURRING_SUMMARY_ITEM)
WEBCORE_EXPORT WebCore::PaymentsRecurringSummaryItemPtr applePayRecurringSummaryItem(WebCore::ApplePayLineItem);
#endif
#if HAVE(PASSKIT_DEFERRED_SUMMARY_ITEM)
WEBCORE_EXPORT WebCore::PaymentsDeferredSummaryItemPtr applePayDeferredSummaryItem(WebCore::ApplePayLineItem);
#endif
#if HAVE(PASSKIT_AUTOMATIC_RELOAD_SUMMARY_ITEM)
WEBCORE_EXPORT WebCore::PaymentsAutomaticReloadSummaryItemPtr applePayAutomaticReloadSummaryItem(WebCore::ApplePayLineItem);
#endif
WEBCORE_EXPORT WebCore::PaymentsSummaryItemPtr applePaySummaryItem(WebCore::ApplePayLineItem);
#if HAVE(PASSKIT_DISBURSEMENTS)
WEBCORE_EXPORT WebCore::PaymentsArrayPtr applePayDisbursementSummaryItems(Vector<WebCore::ApplePayLineItem>);
#endif
WEBCORE_EXPORT WebCore::PaymentsArrayPtr applePaySummaryItems(WebCore::ApplePayLineItem total, Vector<WebCore::ApplePayLineItem>);

namespace WebCore {

// The entries C++ calls, which keep their names. They take their arguments by value, so a caller's `WTF::move` reaches
// Swift without a copy.
#if HAVE(PASSKIT_RECURRING_SUMMARY_ITEM)
inline PaymentsRecurringSummaryItemPtr platformRecurringSummaryItem(ApplePayLineItem lineItem) { return applePayRecurringSummaryItem(WTF::move(lineItem)); }
#endif
#if HAVE(PASSKIT_DEFERRED_SUMMARY_ITEM)
inline PaymentsDeferredSummaryItemPtr platformDeferredSummaryItem(ApplePayLineItem lineItem) { return applePayDeferredSummaryItem(WTF::move(lineItem)); }
#endif
#if HAVE(PASSKIT_AUTOMATIC_RELOAD_SUMMARY_ITEM)
inline PaymentsAutomaticReloadSummaryItemPtr platformAutomaticReloadSummaryItem(ApplePayLineItem lineItem) { return applePayAutomaticReloadSummaryItem(WTF::move(lineItem)); }
#endif
inline PaymentsSummaryItemPtr platformSummaryItem(ApplePayLineItem lineItem) { return applePaySummaryItem(WTF::move(lineItem)); }
#if HAVE(PASSKIT_DISBURSEMENTS)
inline PaymentsArrayPtr platformDisbursementSummaryItems(Vector<ApplePayLineItem> lineItems) { return applePayDisbursementSummaryItems(WTF::move(lineItems)); }
#endif
inline PaymentsArrayPtr platformSummaryItems(ApplePayLineItem total, Vector<ApplePayLineItem> lineItems) { return applePaySummaryItems(WTF::move(total), WTF::move(lineItems)); }

} // namespace WebCore

#endif // ENABLE(APPLE_PAY)
