/*
 * Copyright (C) 2016-2019 Apple Inc. All rights reserved.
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

#include <WebCore/ApplePaySessionPaymentRequest.h>
#include <WebCore/ApplePayShippingMethod.h>
#include <pal/spi/cocoa/PassKitSPI.h>
#include <wtf/Forward.h>
#include <wtf/RetainPtr.h>
#include <wtf/Vector.h>

OBJC_CLASS PKShippingMethod;
OBJC_CLASS PKShippingMethods;

namespace WebCore {
struct ApplePayShippingMethod;
class ApplePaySessionPaymentRequest;
}

namespace WebKit {

using PaymentsShippingMethodPtr = RetainPtr<PKShippingMethod>;
#if HAVE(PASSKIT_DEFAULT_SHIPPING_METHOD)
using PaymentsShippingMethodsPtr = RetainPtr<PKShippingMethods>;
#endif

} // namespace WebKit

// Defined in WebPaymentCoordinatorProxyCocoa.swift. Swift matches only a global function, and takes the shipping
// methods by value, since a parameter taken by reference needs `@unsafe` there.
WebKit::PaymentsShippingMethodPtr applePayShippingMethod(WebCore::ApplePayShippingMethod);
#if HAVE(PASSKIT_DEFAULT_SHIPPING_METHOD)
WebKit::PaymentsShippingMethodsPtr applePayShippingMethods(Vector<WebCore::ApplePayShippingMethod>);
#endif

namespace WebKit {

// FIXME: Rather than having these free functions scattered about, Apple Pay data types should know
// how to convert themselves to and from their platform representations.
inline PaymentsShippingMethodPtr toPKShippingMethod(const WebCore::ApplePayShippingMethod& shippingMethod) { return applePayShippingMethod(shippingMethod); }
#if HAVE(PASSKIT_DEFAULT_SHIPPING_METHOD)
inline PaymentsShippingMethodsPtr toPKShippingMethods(const Vector<WebCore::ApplePayShippingMethod>& shippingMethods) { return applePayShippingMethods(shippingMethods); }
#endif
NODELETE PKMerchantCapability toPKMerchantCapabilities(const WebCore::ApplePaySessionPaymentRequest::MerchantCapabilities&);

} // namespace WebKit

#endif // ENABLE(APPLE_PAY)
