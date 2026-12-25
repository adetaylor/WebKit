/*
 * Copyright (C) 2015-2017 Apple Inc. All rights reserved.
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

#include "config.h"
#include "PaymentRequestValidator.h"

#if ENABLE(APPLE_PAY)

#include "ApplePaySessionPaymentRequest.h"
#include "ApplePayShippingMethod.h"
#include "WebCore-Swift.h"
#include <unicode/ucurr.h>
#include <unicode/uloc.h>
#include <wtf/unicode/icu/ICUHelpers.h>

namespace WebCore {

// FIXME: Remove this forwarder when the Apple Pay session's C++ callers call the Swift validation directly.
ExceptionOr<void> PaymentRequestValidator::validate(const ApplePaySessionPaymentRequest& paymentRequest, OptionSet<Field> fieldsToValidate)
{
    Vector<String> shippingAmounts;
    if (fieldsToValidate.contains(Field::ShippingMethods)) {
        shippingAmounts = WTF::map(paymentRequest.shippingMethods(), [](auto& method) {
            return method.amount;
        });
    }
    Vector<String> supportedCountries;
    if (fieldsToValidate.contains(Field::CountryCode))
        supportedCountries = paymentRequest.supportedCountries();
    return paymentRequestValidate(fieldsToValidate.toRaw(), paymentRequest.countryCode(), paymentRequest.currencyCode(), paymentRequest.supportedNetworks().size(), paymentRequest.merchantCapabilities(), paymentRequest.total().label, paymentRequest.total().amount, shippingAmounts, supportedCountries);
}

// FIXME: Remove this walk when ICU's lists import into Swift as safe sequences.
bool paymentsIsISOCountryCode(const String& countryCode)
{
WTF_ALLOW_UNSAFE_BUFFER_USAGE_BEGIN
    for (auto* countryCodePtr = uloc_getISOCountries(); *countryCodePtr; ++countryCodePtr) {
        if (countryCode == StringView::fromLatin1(*countryCodePtr))
            return true;
    }
WTF_ALLOW_UNSAFE_BUFFER_USAGE_END
    return false;
}

// FIXME: Remove this walk when ICU's lists import into Swift as safe sequences.
bool paymentsIsISOCurrencyCode(const String& currencyCode)
{
    UErrorCode errorCode = U_ZERO_ERROR;
    auto currencyCodes = std::unique_ptr<UEnumeration, ICUDeleter<uenum_close>>(ucurr_openISOCurrencies(UCURR_ALL, &errorCode));

    int32_t length;
    while (auto *currencyCodePtr = uenum_next(currencyCodes.get(), &length, &errorCode)) {
        if (currencyCode == StringView::fromLatin1(currencyCodePtr))
            return true;
    }
    return false;
}

}

#endif // ENABLE(APPLE_PAY)
