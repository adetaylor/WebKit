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

#if ENABLE(APPLE_PAY)

// The Swift receiver's own types: the generated WebPaymentCoordinatorProxyMessages.h (the forwarder and the argument
// aliases) and what its handlers take and return. WebPaymentCoordinatorProxy is not visible to Swift, so Swift holds
// it through the handle.

#include "ApplePayPaymentSetupFeaturesWebKit.h"
#include "AutomaticReloadPaymentRequest.h"
#include "DeferredPaymentRequest.h"
#include "PaymentAuthorizationPresenter.h"
#include "PaymentSetupConfigurationWebKit.h"
#include "RecurringPaymentRequest.h"
#include "SharedPreferencesForWebProcess.h"
#include "WebPaymentCoordinatorProxy.h"
#include "WebPaymentCoordinatorProxyMessages.h"
#include <WebCore/ApplePayPaymentAuthorizationResult.h>
#include <wtf/CompletionHandler.h>
#include <wtf/SwiftBridging.h>
#include <wtf/URL.h>
#include <wtf/Vector.h>
#include <wtf/WeakRef.h>
#include <wtf/text/WTFString.h>

// What the presenter's Swift completions use: Objective-C declarations, which C++ clients of this header cannot parse.
#ifdef __OBJC__
#include "PaymentTokenContext.h"
#include "WKPaymentAuthorizationDelegate.h"
#include "WebPaymentCoordinatorProxyCocoa.h"
#endif

namespace WebKit {

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so each reply type has an alias.
using WebPaymentCoordinatorProxyBoolReply = CompletionHandler<void(bool)>;
using WebPaymentCoordinatorProxyFeaturesReply = CompletionHandler<void(PaymentSetupFeatures&&)>;

class WebPaymentCoordinatorProxyHandle {
public:
    explicit WebPaymentCoordinatorProxyHandle(WebPaymentCoordinatorProxy& proxy)
        : m_proxy(proxy)
    {
    }

    OptionalSharedPreferencesForWebProcess sharedPreferencesForWebProcess() const { return m_proxy->sharedPreferencesForWebProcess(); }

    WebPaymentCoordinatorProxyState state() const { return m_proxy->m_state; }
    void setState(WebPaymentCoordinatorProxyState state) const { m_proxy->m_state = state; }
    WebPaymentCoordinatorProxyMerchantValidationState merchantValidationState() const { return m_proxy->m_merchantValidationState; }
    void setMerchantValidationState(WebPaymentCoordinatorProxyMerchantValidationState state) const { m_proxy->m_merchantValidationState = state; }

    bool canCancel() const { return m_proxy->canCancel(); }

    bool showPaymentUI(WebCore::PageIdentifier destinationID, WebPageProxyIdentifier webPageProxyID, const URL& originatingURL, const Vector<URL>& linkIconURLs, const WebCore::ApplePaySessionPaymentRequest& paymentRequest) const { return m_proxy->showPaymentUI(destinationID, webPageProxyID, originatingURL, linkIconURLs, paymentRequest); }
    void didReachFinalState() const { m_proxy->didReachFinalState(); }

    String sourceApplicationSecondaryIdentifier() const { return protect(m_proxy->m_client)->paymentCoordinatorSourceApplicationSecondaryIdentifier(m_proxy.get()); }

#ifdef __OBJC__
    // FIXME: (rdar://191370661) Under thin LTO, Swift over-releases an Objective-C object returned from an inline C++ function, so this is out of line and returns it retained.
    WKPaymentAuthorizationDelegate *authorizationDelegate() const NS_RETURNS_RETAINED;
#endif

    void getSetupFeatures(const PaymentSetupConfiguration& configuration, WebPaymentCoordinatorProxyFeaturesReply&& reply) const { m_proxy->getSetupFeatures(configuration, WTF::move(reply)); }
    void beginApplePaySetup(const PaymentSetupConfiguration& configuration, const PaymentSetupFeatures& features, WebPaymentCoordinatorProxyBoolReply&& reply) const { m_proxy->platformBeginApplePaySetup(configuration, features, WTF::move(reply)); }
    void endApplePaySetup() const { m_proxy->platformEndApplePaySetup(); }

private:
    WeakRef<WebPaymentCoordinatorProxy> m_proxy;
};

} // namespace WebKit

#endif // ENABLE(APPLE_PAY)
