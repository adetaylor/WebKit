/*
 * Copyright (C) 2020 Apple Inc. All rights reserved.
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

#include <CoreFoundation/CoreFoundation.h>
#include <pal/spi/cf/CFUtilitiesSPI.h>
#include <wtf/spi/darwin/XPCSPI.h>

namespace WebKit {

void handleXPCEndpointMessage(xpc_object_t message, const String& messageName);

// FIXME: Move XPCServiceKind and xpcServiceInitializerFunction() to Swift when the build passes the service initializer names to Swift.
enum class XPCServiceKind : uint8_t { WebContent, Network, GPU, Model };

using XPCServiceInitializerFunction = void (*)(xpc_connection_t, xpc_object_t);
// Returns null, and logs a fault, if the bundle has no initializer for the service. Crashes if the kind is none of the
// four.
XPCServiceInitializerFunction xpcServiceInitializerFunction(CFBundleRef, XPCServiceKind);

#if PLATFORM(MAC) || PLATFORM(MACCATALYST)
// FIXME: Move checkFrameworkVersion() to Swift when the build passes WEBKIT_BUNDLE_VERSION to Swift.
void checkFrameworkVersion(xpc_object_t);
#endif

#if ENABLE(LOGD_BLOCKING_IN_WEBCONTENT)
// FIXME: Move disableLogdAndInitializeLaunchLogHook() to Swift when LaunchLogHook is visible to Swift.
void disableLogdAndInitializeLaunchLogHook(xpc_connection_t);
#endif

}
