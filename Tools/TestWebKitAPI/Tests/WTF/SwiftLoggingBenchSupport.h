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

#ifdef __cplusplus

#include <wtf/Logger.h>
#include <wtf/Noncopyable.h>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/WTFString.h>

namespace SwiftLoggingBenchSupport {

extern WTFLogChannel BenchSwiftLogging;

inline WTFLogChannel& benchChannel()
{
    return BenchSwiftLogging;
}

WTF::Logger& benchLogger() SWIFT_RETURNS_UNRETAINED;

inline ASCIILiteral benchClassName()
{
    return "BenchSite"_s;
}

inline uint64_t benchIdentifier()
{
    return 0x5EEDC0DE1234ull;
}

ALWAYS_INLINE void clobberMemory()
{
    asm volatile("" ::: "memory");
}

struct ConvertedSiteConfiguration {
    uint64_t logIdentifier { 0 };
};

class SWIFT_IMMORTAL_REFERENCE ConvertedSite final {
    WTF_MAKE_NONCOPYABLE(ConvertedSite);
public:
    explicit ConvertedSite(uint64_t logIdentifier);

    const WTF::Logger& loggerForSwift() const SWIFT_RETURNS_UNRETAINED { return m_logger; }
    // As RemoteMediaPlayerProxy::willLogFromSwift: the check that the Swift site makes before it builds a WTF.LogContext.
    bool willLogFromSwift(WTFLogLevel level) const { return WTF::Logger::hasMessageHandlerObservers() || m_logger->willLogIgnoringMessageHandlers(logChannel(), level); }
    uint64_t logIdentifier() { return m_configuration.logIdentifier; }
    ASCIILiteral logClassName() const { return "RemoteMediaPlayerProxy"_s; }
    WTFLogChannel& logChannel() const;

    bool willLogAlways() const;
    void logAlways(const String& message) const;

    ConvertedSiteConfiguration m_configuration;

private:
    const Ref<const WTF::Logger> m_logger;
};

ConvertedSite& convertedSite();

} // namespace SwiftLoggingBenchSupport

#endif // __cplusplus
