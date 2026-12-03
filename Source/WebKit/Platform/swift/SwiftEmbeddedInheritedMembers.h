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

#include <wtf/Platform.h>

#if USE(SWIFT_EMBEDDED)

#include <WebCore/ResourceResponse.h>
#include <wtf/MonotonicTime.h>

namespace WebKit {

// FIXME: Swift calls a member a C++ class inherits through a thunk the importer synthesizes in each module. Embedded
// Swift serializes every function, and when WebKit's Swift calls an inherited member WebCore's Swift also calls, it
// links WebCore's serialized thunk, which fails to deserialize ("reference to declaration
// '...__synthesizedBaseCall_...' broken by a context change"). WebKit's Swift calls these instead.

inline double monotonicTimeSecondsSinceEpochForSwiftEmbedded(MonotonicTime time)
{
    return time.secondsSinceEpoch().value();
}

inline int httpStatusCodeForSwiftEmbedded(const WebCore::ResourceResponse& response)
{
    return response.httpStatusCode();
}

} // namespace WebKit

#endif // USE(SWIFT_EMBEDDED)
