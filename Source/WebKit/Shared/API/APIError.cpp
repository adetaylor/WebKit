/*
 * Copyright (C) 2010-2017 Apple Inc. All rights reserved.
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
#include "APIError.h"

#include "WKErrorRef.h"
#include <wtf/NeverDestroyed.h>
#include <wtf/text/WTFString.h>

// WKErrorGetErrorCode returns the API::Error code unchanged: each kWKErrorCode constant has the value of its API::Error code.
static_assert(static_cast<int>(API::Error::Policy::CannotShowMIMEType) == static_cast<int>(kWKErrorCodeCannotShowMIMEType));
static_assert(static_cast<int>(API::Error::Policy::CannotShowURL) == static_cast<int>(kWKErrorCodeCannotShowURL));
static_assert(static_cast<int>(API::Error::Policy::FrameLoadInterruptedByPolicyChange) == static_cast<int>(kWKErrorCodeFrameLoadInterruptedByPolicyChange));
static_assert(static_cast<int>(API::Error::Policy::CannotUseRestrictedPort) == static_cast<int>(kWKErrorCodeCannotUseRestrictedPort));
static_assert(static_cast<int>(API::Error::Policy::FrameLoadBlockedByContentBlocker) == static_cast<int>(kWKErrorCodeFrameLoadBlockedByContentBlocker));
static_assert(static_cast<int>(API::Error::Policy::FrameLoadBlockedByContentFilter) == static_cast<int>(kWKErrorCodeFrameLoadBlockedByContentFilter));
static_assert(static_cast<int>(API::Error::Policy::FrameLoadBlockedByRestrictions) == static_cast<int>(kWKErrorCodeFrameLoadBlockedByRestrictions));
static_assert(static_cast<int>(API::Error::Plugin::CannotFindPlugIn) == static_cast<int>(kWKErrorCodeCannotFindPlugIn));
static_assert(static_cast<int>(API::Error::Plugin::CannotLoadPlugIn) == static_cast<int>(kWKErrorCodeCannotLoadPlugIn));
static_assert(static_cast<int>(API::Error::Plugin::JavaUnavailable) == static_cast<int>(kWKErrorCodeJavaUnavailable));
static_assert(static_cast<int>(API::Error::Plugin::PlugInCancelledConnection) == static_cast<int>(kWKErrorCodePlugInCancelledConnection));
static_assert(static_cast<int>(API::Error::Plugin::PlugInWillHandleLoad) == static_cast<int>(kWKErrorCodePlugInWillHandleLoad));
static_assert(static_cast<int>(API::Error::Plugin::InsecurePlugInVersion) == static_cast<int>(kWKErrorCodeInsecurePlugInVersion));
static_assert(static_cast<int>(API::Error::General::Internal) == static_cast<int>(kWKErrorInternal));
static_assert(static_cast<int>(API::Error::Network::Cancelled) == static_cast<int>(kWKErrorCodeCancelled));
static_assert(static_cast<int>(API::Error::Network::FileDoesNotExist) == static_cast<int>(kWKErrorCodeFileDoesNotExist));

namespace API {

const WTF::String& Error::webKitErrorDomain()
{
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitErrorDomain"));
    return webKitErrorDomainString;
}

const WTF::String& Error::webKitNetworkErrorDomain()
{
    static StaticStringImpl impl(WebCore::errorDomainWebKitNetwork);
    static NeverDestroyed<WTF::String> webKitNetworkErrorDomainString(&static_cast<StringImpl&>(impl));
    return webKitNetworkErrorDomainString;
}

const WTF::String& Error::webKitPolicyErrorDomain()
{
#if USE(GLIB)
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitPolicyError"));
    return webKitErrorDomainString;
#else
    return webKitErrorDomain();
#endif
}

const WTF::String& Error::webKitPluginErrorDomain()
{
#if USE(GLIB)
#if ENABLE(2022_GLIB_API)
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitMediaError"));
#else
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitPluginError"));
#endif
    return webKitErrorDomainString;
#else
    return webKitErrorDomain();
#endif
}

#if USE(SOUP)
const WTF::String& Error::webKitDownloadErrorDomain()
{
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitDownloadError"));
    return webKitErrorDomainString;
}
#endif

#if PLATFORM(GTK)
const WTF::String& Error::webKitPrintErrorDomain()
{
    static NeverDestroyed<WTF::String> webKitErrorDomainString(MAKE_STATIC_STRING_IMPL("WebKitPrintError"));
    return webKitErrorDomainString;
}
#endif

} // namespace WebKit
