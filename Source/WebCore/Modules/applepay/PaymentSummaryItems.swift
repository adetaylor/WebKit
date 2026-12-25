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

// The PassKit summary items of an Apple Pay request's line items. Mac only, as the other Apple Pay Swift is.
#if WTF_PLATFORM_MAC && ENABLE_APPLE_PAY

internal import Foundation
internal import PassKit
internal import WebCore_Private.Core.ApplePayLineItem
internal import WebCore_Private.Core.PaymentSummaryItems
internal import WebCore_Private.Core.PaymentsSwiftTypes
internal import wtf

/// A line item's label: a null one is the empty string, as `String::createNSString` makes it.
private func label(_ lineItem: WebCore.ApplePayLineItem) -> Swift.String {
    makeSwiftString(lineItem.label)
}

/// A locale whose decimal separator is ".", made once for the amounts of a request's items.
///
/// An NSDictionary and not a Swift Dictionary or `Locale`: the scanner asks the locale for its separator on each call.
private func pointSeparatorLocale() -> NSDictionary {
    NSDictionary(object: NSString(string: "."), forKey: CFLocaleKey.decimalSeparator.rawValue as NSString)
}

/// An amount, which is zero for a null one.
private func amount(_ amount: borrowing WTF.String, _ locale: NSDictionary) -> NSDecimalNumber {
    if amount.isNull() {
        return NSDecimalNumber.zero
    }
    return NSDecimalNumber(string: makeSwiftString(amount), locale: locale)
}

/// The PassKit type of a line item.
private func summaryItemType(_ lineItem: WebCore.ApplePayLineItem) -> PKPaymentSummaryItemType {
    switch lineItem.type {
    case .Final:
        return .final
    case .Pending:
        return .pending
    #if ENABLE_APPLE_PAY_ESTIMATED_LINE_ITEM
    case .Estimated:
        return .estimated
    #endif
    @unknown default:
        // A value outside the enumeration has no type of its own, so it is final.
        return .final
    }
}

private func date(_ time: WTF.WallTime) -> Date {
    Date(timeIntervalSince1970: time.secondsSinceEpoch().value())
}

#if HAVE_PASSKIT_RECURRING_SUMMARY_ITEM
private func recurringSummaryItem(_ lineItem: WebCore.ApplePayLineItem, _ locale: NSDictionary) -> PKRecurringPaymentSummaryItem {
    let item = PKRecurringPaymentSummaryItem(
        label: label(lineItem),
        amount: amount(lineItem.amount, locale),
        type: summaryItemType(lineItem)
    )
    if !lineItem.recurringPaymentStartDate.isNaN() {
        item.startDate = date(lineItem.recurringPaymentStartDate)
    }
    switch lineItem.recurringPaymentIntervalUnit {
    case .Year:
        item.intervalUnit = NSCalendar.Unit.year
    case .Month:
        item.intervalUnit = NSCalendar.Unit.month
    case .Day:
        item.intervalUnit = NSCalendar.Unit.day
    case .Hour:
        item.intervalUnit = NSCalendar.Unit.hour
    case .Minute:
        item.intervalUnit = NSCalendar.Unit.minute
    @unknown default:
        break
    }
    item.intervalCount = Int(lineItem.recurringPaymentIntervalCount)
    if !lineItem.recurringPaymentEndDate.isNaN() {
        item.endDate = date(lineItem.recurringPaymentEndDate)
    }
    return item
}

/// The recurring summary item of a line item.
@cxx
@implementation
public func applePayRecurringSummaryItem(_ lineItem: WebCore.ApplePayLineItem) -> WebCore.PaymentsRecurringSummaryItemPtr {
    WebCore.PaymentsRecurringSummaryItemPtr(recurringSummaryItem(lineItem, pointSeparatorLocale()))
}
#endif

#if HAVE_PASSKIT_DEFERRED_SUMMARY_ITEM
private func deferredSummaryItem(_ lineItem: WebCore.ApplePayLineItem, _ locale: NSDictionary) -> PKDeferredPaymentSummaryItem {
    let item = PKDeferredPaymentSummaryItem(
        label: label(lineItem),
        amount: amount(lineItem.amount, locale),
        type: summaryItemType(lineItem)
    )
    if !lineItem.deferredPaymentDate.isNaN() {
        item.deferredDate = date(lineItem.deferredPaymentDate)
    }
    return item
}

/// The deferred summary item of a line item.
@cxx
@implementation
public func applePayDeferredSummaryItem(_ lineItem: WebCore.ApplePayLineItem) -> WebCore.PaymentsDeferredSummaryItemPtr {
    WebCore.PaymentsDeferredSummaryItemPtr(deferredSummaryItem(lineItem, pointSeparatorLocale()))
}
#endif

#if HAVE_PASSKIT_AUTOMATIC_RELOAD_SUMMARY_ITEM
private func automaticReloadSummaryItem(
    _ lineItem: WebCore.ApplePayLineItem,
    _ locale: NSDictionary
) -> PKAutomaticReloadPaymentSummaryItem {
    let item = PKAutomaticReloadPaymentSummaryItem(
        label: label(lineItem),
        amount: amount(lineItem.amount, locale),
        type: summaryItemType(lineItem)
    )
    item.thresholdAmount = amount(lineItem.automaticReloadPaymentThresholdAmount, locale)
    return item
}

/// The automatic reload summary item of a line item.
@cxx
@implementation
public func applePayAutomaticReloadSummaryItem(_ lineItem: WebCore.ApplePayLineItem) -> WebCore.PaymentsAutomaticReloadSummaryItemPtr {
    WebCore.PaymentsAutomaticReloadSummaryItemPtr(automaticReloadSummaryItem(lineItem, pointSeparatorLocale()))
}
#endif

private func summaryItem(_ lineItem: WebCore.ApplePayLineItem, _ locale: NSDictionary) -> PKPaymentSummaryItem {
    #if HAVE_PASSKIT_DISBURSEMENTS
    if let disbursementType = Optional(fromCxx: lineItem.disbursementLineItemType) {
        switch disbursementType {
        case .Disbursement:
            return PKDisbursementSummaryItem(label: label(lineItem), amount: amount(lineItem.amount, locale))
        case .InstantFundsOutFee:
            return PKInstantFundsOutFeeSummaryItem(label: label(lineItem), amount: amount(lineItem.amount, locale))
        @unknown default:
            break
        }
    }
    #endif

    switch lineItem.paymentTiming {
    case .Immediate:
        break
    #if HAVE_PASSKIT_RECURRING_SUMMARY_ITEM
    case .Recurring:
        return recurringSummaryItem(lineItem, locale)
    #endif
    #if HAVE_PASSKIT_DEFERRED_SUMMARY_ITEM
    case .Deferred:
        return deferredSummaryItem(lineItem, locale)
    #endif
    #if HAVE_PASSKIT_AUTOMATIC_RELOAD_SUMMARY_ITEM
    case .AutomaticReload:
        return automaticReloadSummaryItem(lineItem, locale)
    #endif
    @unknown default:
        break
    }

    return PKPaymentSummaryItem(label: label(lineItem), amount: amount(lineItem.amount, locale), type: summaryItemType(lineItem))
}

/// The PassKit summary item of one line item, of the class its timing and disbursement type give.
@cxx
@implementation
public func applePaySummaryItem(_ lineItem: WebCore.ApplePayLineItem) -> WebCore.PaymentsSummaryItemPtr {
    WebCore.PaymentsSummaryItemPtr(summaryItem(lineItem, pointSeparatorLocale()))
}

/// The summary items of the line items and then the total, in a mutable array of the capacity they need, so that no Swift
/// array is made and bridged.
private func summaryItems(_ lineItems: WebCore.PaymentsLineItemVector, total: WebCore.ApplePayLineItem?) -> [Any] {
    let locale = pointSeparatorLocale()
    let span: Span<WebCore.ApplePayLineItem> = lineItems.span()
    let items = NSMutableArray(capacity: span.count + 1)
    for index in span.indices {
        items.add(summaryItem(span[index], locale))
    }
    if let total {
        items.add(summaryItem(total, locale))
    }
    return (items as AnyObject as? [Any]) ?? []
}

#if HAVE_PASSKIT_DISBURSEMENTS
/// A disbursement request's summary items.
///
/// Disbursement requests disregard any total, so they have a function of their own rather than an optional total in
/// `applePaySummaryItems`.
@cxx
@implementation
public func applePayDisbursementSummaryItems(_ lineItems: WebCore.PaymentsLineItemVector) -> WebCore.PaymentsArrayPtr {
    WebCore.PaymentsArrayPtr(summaryItems(lineItems, total: nil))
}
#endif

/// The PassKit summary items of a request's line items, with its total last.
@cxx
@implementation
public func applePaySummaryItems(
    _ total: WebCore.ApplePayLineItem,
    _ lineItems: WebCore.PaymentsLineItemVector
) -> WebCore.PaymentsArrayPtr {
    WebCore.PaymentsArrayPtr(summaryItems(lineItems, total: total))
}

#endif // WTF_PLATFORM_MAC && ENABLE_APPLE_PAY
