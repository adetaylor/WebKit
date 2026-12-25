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
internal import os
internal import pal.Core.cocoa.PassKitSoftLink
internal import wtf

private let log = Logger(subsystem: "com.apple.WebKit", category: "ApplePay")

// The PassKit forms of an Apple Pay shipping method, and the calls that ask PassKit about the user's cards and setup.
//
// FIXME: Rather than having these conversions here, Apple Pay data types should know how to convert themselves to and
// from their platform representations.

#if HAVE_PASSKIT_SHIPPING_METHOD_DATE_COMPONENTS_RANGE
private func dateComponents(_ components: WebCore.ApplePayDateComponents) -> DateComponents {
    var result = DateComponents()
    result.calendar = Calendar(identifier: .gregorian)
    if let years = Optional(fromCxx: components.years) {
        result.year = Int(years)
    }
    if let months = Optional(fromCxx: components.months) {
        result.month = Int(months)
    }
    if let days = Optional(fromCxx: components.days) {
        result.day = Int(days)
    }
    if let hours = Optional(fromCxx: components.hours) {
        result.hour = Int(hours)
    }
    return result
}
#endif

private func makeShippingMethod(_ shippingMethod: WebCore.ApplePayShippingMethod) -> PKShippingMethod {
    let result = PKShippingMethod(
        label: makeSwiftString(shippingMethod.label),
        amount: WebCore.toDecimalNumber(shippingMethod.amount)
    )
    result.identifier = makeSwiftString(shippingMethod.identifier)
    result.detail = makeSwiftString(shippingMethod.detail)
    #if HAVE_PASSKIT_SHIPPING_METHOD_DATE_COMPONENTS_RANGE
    if let range = Optional(fromCxx: shippingMethod.dateComponentsRange) {
        result.dateComponentsRange = PKDateComponentsRange(
            start: dateComponents(range.startDateComponents),
            end: dateComponents(range.endDateComponents)
        )
    }
    #endif
    return result
}

/// The PassKit shipping method of a web one.
@cxx
@implementation
public func applePayShippingMethod(_ shippingMethod: WebCore.ApplePayShippingMethod) -> WebKit.PaymentsShippingMethodPtr {
    WebKit.PaymentsShippingMethodPtr(makeShippingMethod(shippingMethod))
}

#if HAVE_PASSKIT_DEFAULT_SHIPPING_METHOD
private func makeShippingMethods(_ webShippingMethods: WebCore.PaymentsShippingMethodVector) -> PKShippingMethods {
    var defaultMethod: PKShippingMethod?
    var methods: [PKShippingMethod] = []
    let span: Span<WebCore.ApplePayShippingMethod> = webShippingMethods.span()
    for index in span.indices {
        let method = makeShippingMethod(span[index])
        if span[index].selected {
            defaultMethod = method
        }
        methods.append(method)
    }
    return PKShippingMethods(methods: methods, defaultMethod: defaultMethod)
}

/// The PassKit shipping methods of web ones, with the selected one as the default.
@cxx
@implementation
public func applePayShippingMethods(_ webShippingMethods: WebCore.PaymentsShippingMethodVector) -> WebKit.PaymentsShippingMethodsPtr {
    WebKit.PaymentsShippingMethodsPtr(makeShippingMethods(webShippingMethods))
}
#endif

// MARK: Availability

/// Whether the user has an active card for the merchant, which PassKit answers on another thread.
func passKitCanMakePaymentsWithActiveCard(
    merchantIdentifier: String,
    domainName: String,
    sourceApplicationSecondaryIdentifier: String
) async -> Bool {
    #if WTF_PLATFORM_MAC
    guard PAL.isPassKitCoreFrameworkAvailable() else {
        return false
    }
    #endif
    return await withCheckedContinuation { continuation in
        PAL.softLink_PassKitCore_PKCanMakePaymentsWithMerchantIdentifierDomainAndSourceApplication(
            merchantIdentifier,
            domainName,
            sourceApplicationSecondaryIdentifier
        ) { canMakePayments, error in
            if let error {
                log.error("PKCanMakePaymentsWithMerchantIdentifierAndDomain error \(error)")
            }
            continuation.resume(returning: canMakePayments)
        }
    }
}

/// Opens the payment setup for the merchant, and whether it did.
func passKitOpenPaymentSetup(merchantIdentifier: String, domainName: String) async -> Bool {
    #if WTF_PLATFORM_MAC
    guard PAL.isPassKitCoreFrameworkAvailable() else {
        return false
    }
    #endif
    return await PKPassLibrary().openPaymentSetup(forMerchantIdentifier: merchantIdentifier, domain: domainName)
}

#endif // ENABLE_APPLE_PAY
