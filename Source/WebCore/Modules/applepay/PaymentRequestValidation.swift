// Copyright (C) 2015-2017 Apple Inc. All rights reserved.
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

// The Apple Pay and Payment Request validation that takes and gives values only. Mac only: the C++ these replace
// builds on every Apple Pay platform.
#if WTF_PLATFORM_MAC

// FIXME: (rdar://192229293) Swift operators import every visible C++ operator of the same name; without these imports no
// operator in this file type-checks, as WebCore's C++ operators name types these modules define.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif
internal import Foundation
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.PaymentsSwiftTypes
internal import wtf.Core.Stopwatch
internal import wtf.Core.text.WTFString

// MARK: - Request validator

/// `PaymentRequestValidator::validate`: the first failing check of the request's `fields`, in the order country code,
/// currency code, supported networks, merchant capabilities, total, shipping methods, supported countries.
///
/// The arguments are the request's members, copied: `fields` is the `OptionSet`'s raw value, the networks are passed as
/// their count and the shipping methods as their amounts, which is all the checks read.
@_expose(Cxx)
func paymentRequestValidate(
    _ fields: UInt8,
    _ countryCode: consuming WTF.String,
    _ currencyCode: consuming WTF.String,
    _ supportedNetworkCount: UInt32,
    _ merchantCapabilities: consuming WebCore.PaymentsMerchantCapabilities,
    _ totalLabel: consuming WTF.String,
    _ totalAmount: consuming WTF.String,
    _ shippingAmounts: consuming WebCore.PaymentsStringVector,
    _ supportedCountries: consuming WebCore.PaymentsStringVector
) -> WebCore.PaymentsExceptionOrVoid {
    if has(fields, .CountryCode), let failure = countryCodeFailure(countryCode) {
        return failure
    }
    if has(fields, .CurrencyCode) {
        if currencyCode.isNull() {
            return typeError("Missing currency code.")
        }
        if !WebCore.paymentsIsISOCurrencyCode(currencyCode) {
            return typeError(quotedValueMessage(currencyCode, "\" is not a valid currency code."))
        }
    }
    if has(fields, .SupportedNetworks), supportedNetworkCount == 0 {
        return typeError("Missing supported networks.")
    }
    if has(fields, .MerchantCapabilities),
        !merchantCapabilities.supports3DS, !merchantCapabilities.supportsEMV,
        !merchantCapabilities.supportsCredit, !merchantCapabilities.supportsDebit
    {
        return typeError("Missing merchant capabilities.")
    }
    if has(fields, .Total), let failure = totalFailure(totalLabel, totalAmount) {
        return .init(consuming: failure)
    }
    if has(fields, .ShippingMethods) {
        let amounts: Span<WTF.String> = shippingAmounts.span()
        let locale = pointSeparatorLocale()
        for index in amounts.indices where decimalNumber(amounts[index], locale: locale).intValue < 0 {
            return typeError("Shipping method amount must be greater than or equal to zero.")
        }
    }
    if has(fields, .CountryCode) {
        let countries: Span<WTF.String> = supportedCountries.span()
        for index in countries.indices {
            if let failure = countryCodeFailure(countries[index]) {
                return failure
            }
        }
    }
    return WebCore.PaymentsExceptionOrVoid()
}

/// Whether the field is one to validate.
///
/// `validate` receives the fields as an `OptionSet`'s raw value.
private func has(_ fields: UInt8, _ field: WebCore.PaymentRequestValidator.Field) -> Bool {
    fields & field.rawValue != 0
}

/// The failure of a total whose label and amount are given, or `nil` for a valid total.
///
/// Not private: the Apple Pay session converts the totals of its updates with it.
func totalFailure(_ label: borrowing WTF.String, _ amount: borrowing WTF.String) -> WebCore.Exception? {
    if label.isNull() {
        return exception("Missing total label.")
    }
    if amount.isNull() {
        return exception("Missing total amount.")
    }
    // A text that is not a number scans as NaN, which is not negative, so such a total is accepted.
    if decimalNumber(amount, locale: pointSeparatorLocale()).doubleValue < 0 {
        return exception("Total amount must not be negative.")
    }
    // We can safely defer a maximum amount check to the underlying payment system, instead.
    // The downside is we lose an informative error mode and get an opaque payment sheet error for too large total amounts.
    // FIXME: <https://webkit.org/b/276088> PaymentRequestValidator should adopt per-currency checks for total amounts.
    return nil
}

private func countryCodeFailure(_ countryCode: borrowing WTF.String) -> WebCore.PaymentsExceptionOrVoid? {
    if countryCode.isNull() {
        return typeError("Missing country code.")
    }
    if !WebCore.paymentsIsISOCountryCode(countryCode) {
        return typeError(quotedValueMessage(countryCode, "\" is not a valid country code."))
    }
    return nil
}

/// `[NSDecimalNumber decimalNumberWithString:locale:]` with "." as the decimal separator.
///
/// A null string is the empty string, as `String::createNSString()` makes it.
private func decimalNumber(_ text: borrowing WTF.String, locale: NSDictionary) -> NSDecimalNumber {
    NSDecimalNumber(string: makeSwiftString(text), locale: locale)
}

/// A locale whose decimal separator is ".", for the amounts of one validation.
///
/// An NSDictionary and not a Swift Dictionary literal: the scanner asks the locale for its separator on each call, and a
/// Swift Dictionary would bridge every value and key that it is asked for.
private func pointSeparatorLocale() -> NSDictionary {
    NSDictionary(object: NSString(string: "."), forKey: NSString(string: NSLocale.Key.decimalSeparator.rawValue))
}

// MARK: - Contact fields and merchant capabilities

/// `convertAndValidate(unsigned, const Vector<ApplePayContactField>&)`: the contact fields as flags, or the exception
/// for a field the API version lacks.
@_expose(Cxx)
func paymentsConvertContactFields(
    _ version: UInt32,
    _ contactFields: consuming WebCore.PaymentsContactFieldVector
) -> WebCore.PaymentsExceptionOrContactFields {
    var result = WebCore.ApplePaySessionPaymentRequestContactFields()
    let fields: Span<WebCore.ApplePayContactField> = contactFields.span()
    for index in fields.indices {
        switch fields[index] {
        case .Email:
            result.email = true
        case .Name:
            result.name = true
        case .PhoneticName:
            if version < 3 {
                let failure = exception("\"phoneticName\" is not a valid contact field.")
                return WebCore.PaymentsExceptionOrContactFields(consuming: failure)
            }
            result.phoneticName = true
        case .Phone:
            result.phone = true
        case .PostalAddress:
            result.postalAddress = true
        @unknown default:
            break
        }
    }
    return WebCore.PaymentsExceptionOrContactFields(consuming: result)
}

/// `convertAndValidate(const Vector<ApplePayMerchantCapability>&)`: the capabilities as flags, or the exception for
/// none.
@_expose(Cxx)
func paymentsConvertMerchantCapabilities(
    _ merchantCapabilities: consuming WebCore.PaymentsMerchantCapabilityVector
) -> WebCore.PaymentsExceptionOrMerchantCapabilities {
    if merchantCapabilities.isEmpty() {
        let failure = exception("At least one merchant capability must be provided.")
        return WebCore.PaymentsExceptionOrMerchantCapabilities(consuming: failure)
    }
    var result = WebCore.PaymentsMerchantCapabilities()
    let capabilities: Span<WebCore.ApplePayMerchantCapability> = merchantCapabilities.span()
    for index in capabilities.indices {
        let capability = capabilities[index]
        if capability == .Supports3DS {
            result.supports3DS = true
        } else if capability == .SupportsEMV {
            result.supportsEMV = true
        } else if capability == .SupportsCredit {
            result.supportsCredit = true
        } else if capability == .SupportsDebit {
            result.supportsDebit = true
        } else if capability.rawValue == WebCore.paymentsInstantFundsOutCapability {
            WebCore.paymentsSetInstantFundsOut(&result)
        }
    }
    return WebCore.PaymentsExceptionOrMerchantCapabilities(consuming: result)
}

// MARK: - Decimal monetary values

// Implements the "valid decimal monetary value" validity checker
// https://www.w3.org/TR/payment-request/#dfn-valid-decimal-monetary-value
@_expose(Cxx)
func paymentsIsValidDecimalMonetaryValue(_ value: consuming WTF.String) -> Bool {
    isValidDecimalMonetaryValue(value)
}

/// Whether `value` is a valid decimal monetary value.
///
/// Not private: the Apple Pay session checks its amounts with it.
func isValidDecimalMonetaryValue(_ value: borrowing WTF.String) -> Bool {
    if value.is8Bit() {
        let characters: Span<UInt8> = WebCore.paymentsSpan8(value)
        return isValidDecimalMonetaryValue(characters)
    }
    let characters: Span<UInt16> = WebCore.paymentsSpan16(value)
    return isValidDecimalMonetaryValue(characters)
}

private enum DecimalState {
    case start, sign, digit, dot, dotDigit
}

private func isValidDecimalMonetaryValue<Character: FixedWidthInteger & UnsignedInteger>(
    _ characters: Span<Character>
) -> Bool {
    typealias State = DecimalState
    let minus: Character = 0x2D
    let dot: Character = 0x2E
    var state = State.start
    for index in characters.indices {
        let character = characters[index]
        let isDigit = character >= 0x30 && character <= 0x39
        switch state {
        case .start:
            if character == minus {
                state = .sign
            } else if isDigit {
                state = .digit
            } else {
                return false
            }
        case .sign:
            guard isDigit else { return false }
            state = .digit
        case .digit:
            if character == dot {
                state = .dot
            } else if !isDigit {
                return false
            }
        case .dot:
            guard isDigit else { return false }
            state = .dotDigit
        case .dotDigit:
            guard isDigit else { return false }
        }
    }
    return state == .digit || state == .dotDigit
}

// MARK: - Payment authorization results

/// `ApplePayPaymentAuthorizationResult::isFinalState`: whether a result with this status and this many errors ends the
/// payment session.
@_expose(Cxx)
func paymentsAuthorizationResultIsFinalState(_ status: UInt16, _ errorCount: UInt32) -> Bool {
    switch status {
    case WebCore.paymentsAuthorizationSuccess, WebCore.paymentsAuthorizationFailure:
        return errorCount == 0
    case WebCore.paymentsAuthorizationPINRequired,
        WebCore.paymentsAuthorizationPINIncorrect,
        WebCore.paymentsAuthorizationPINLockout:
        return false
    default:
        assertionFailure("not reached")
        return false
    }
}

// MARK: - Exceptions

private func wtfString(_ literal: StaticString) -> WTF.String {
    makeWTFString(literal.description)
}

private func exception(_ message: StaticString) -> WebCore.Exception {
    WebCore.Exception(WebCore.ExceptionCode.TypeError, wtfString(message))
}

private func typeError(_ message: StaticString) -> WebCore.PaymentsExceptionOrVoid {
    WebCore.PaymentsExceptionOrVoid(consuming: exception(message))
}

private func typeError(_ message: consuming WTF.String) -> WebCore.PaymentsExceptionOrVoid {
    WebCore.PaymentsExceptionOrVoid(consuming: WebCore.Exception(WebCore.ExceptionCode.TypeError, message))
}

/// The message that quotes a rejected value: a quote, the value, which keeps any unpaired surrogate, and the suffix.
///
/// Not private: the Apple Pay session quotes the values of its requests with it.
func quotedValueMessage(_ value: borrowing WTF.String, _ suffix: StaticString) -> WTF.String {
    var units: [UInt16] = [0x22]
    appendUTF16Units(of: value, to: &units)
    units.append(contentsOf: suffix.description.utf16)
    return WTF.String(units.span)
}

#endif // WTF_PLATFORM_MAC
