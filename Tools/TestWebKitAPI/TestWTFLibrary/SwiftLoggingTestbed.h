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

#include <string>
#include <wtf/Logger.h>
#include <wtf/MediaTime.h>
#include <wtf/SwiftBridging.h>
#include <wtf/text/WTFString.h>

namespace SwiftLoggingTestbed {

enum class TestMode : uint8_t { Idle, Playing };

WTFLogChannel& testChannel();
void setTestChannel(WTFLogChannelState, WTFLogLevel);

WTF::Logger& testLogger() SWIFT_RETURNS_UNRETAINED;
void setTestLoggerEnabled(bool);

void startRecording(bool withMessageHandler);
std::string stopRecording();
void setMessageHandlerLockHeld(bool) WTF_IGNORES_THREAD_SAFETY_ANALYSIS;

WTF::String wtfStringArgument();
WTF::MediaTime mediaTimeArgument();
WTF::String nullStringArgument();
WTF::String emptyStringArgument();
WTF::String loneSurrogateArgument();
WTF::String embeddedNullArgument();
WTF::String hugeStringArgument();
WTF::String percentTextArgument();
void logAlwaysPercentText();
WTF::String modeName(TestMode);
ASCIILiteral renamedClassName();
ASCIILiteral nullClassName();

void logLifetime(uint64_t identifier);
void logLevels(uint64_t identifier);
void logKinds(uint64_t identifier);
void logNumbers(uint64_t identifier);
void logSeek(uint64_t identifier, double time);
void logLambda(uint64_t identifier);
void logStrings(uint64_t identifier);
void logHuge(uint64_t identifier);
void logModes(uint64_t identifier);
void logOperators(uint64_t identifier);
void logNamed(uint64_t identifier, ASCIILiteral className);

} // namespace SwiftLoggingTestbed

namespace WTF {

template<> struct LogArgument<SwiftLoggingTestbed::TestMode> {
    static String toString(SwiftLoggingTestbed::TestMode mode) { return SwiftLoggingTestbed::modeName(mode); }
};

} // namespace WTF

#endif // __cplusplus
