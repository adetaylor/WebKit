/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <wtf/Assertions.h>
#include <wtf/Forward.h>
#include <wtf/text/CString.h>
#include <wtf/text/StringView.h>

namespace WTF {

#ifndef LOG_CHANNEL_PREFIX
#define LOG_CHANNEL_PREFIX WTFLog
#endif

#define WTF_LOG_CHANNELS(M) \
    M(Language) \
    M(RefCountedLeaks) \
    M(Process) \
    M(Threading) \
    M(MemoryPressure) \
    M(SuspendableWorkQueue) \
    M(NativePromise) \

#if !LOG_DISABLED || !RELEASE_LOG_DISABLED

#undef DECLARE_LOG_CHANNEL
#define DECLARE_LOG_CHANNEL(name) \
    WTF_EXPORT_PRIVATE extern WTFLogChannel JOIN_LOG_CHANNEL_WITH_PREFIX(LOG_CHANNEL_PREFIX, name);

WTF_LOG_CHANNELS(DECLARE_LOG_CHANNEL)

#define DEFINE_LOG_CHANNEL_ACCESSOR(name) static WTFLogChannel& name() { return LOG_CHANNEL(name); }
#else
#define DEFINE_LOG_CHANNEL_ACCESSOR(name) static WTFLogChannel& name() { return disabledLogChannel(); }
#endif // !LOG_DISABLED || !RELEASE_LOG_DISABLED

// Lets Swift name a channel, e.g. WTF.LogChannel.Process(), since it cannot use LOG_CHANNEL.
struct LogChannel {
    WTF_LOG_CHANNELS(DEFINE_LOG_CHANNEL_ACCESSOR)
};

#undef DEFINE_LOG_CHANNEL_ACCESSOR

// The os_log type of a Swift release log line. Every configuration has it, since each spelling of the Swift
// releaseLog(ifEnabled:) takes one.
enum class ReleaseLogType : uint8_t { Default, Info, Debug, Error, Fault };

inline void reportErrorPreformatted(const String& file, unsigned line, const String& function, const String& message)
{
    auto fileUTF8 = makeUTF8CString(file);
    auto functionUTF8 = makeUTF8CString(function);
    auto messageUTF8 = makeUTF8CString(message);
    WTFReportError(safePrintfType(fileUTF8), static_cast<int>(line), safePrintfType(functionUTF8), "%s", safePrintfType(messageUTF8));
}

inline void logAlwaysPreformatted(const String& message)
{
    auto messageUTF8 = makeUTF8CString(makeStringByReplacingAll(message, '%', "%%"_s));
    IGNORE_WARNINGS_BEGIN("format-security")
    ALLOW_NONLITERAL_FORMAT_BEGIN
    WTFLogAlways(safePrintfType(messageUTF8)); // NOLINT
    ALLOW_NONLITERAL_FORMAT_END
    IGNORE_WARNINGS_END
}

inline void logAlwaysPrivatelyPreformatted(const String& message)
{
    WTFLogAlways("%s", safePrintfType(makeUTF8CString(message))); // NOLINT
}

#if !LOG_DISABLED || !RELEASE_LOG_DISABLED

// Entry points for Swift, which cannot use the LOG and RELEASE_LOG macros.
// See the WTFLogChannel extension in Swift for the idiomatic API.

// Behaves like LOG_WITH_STREAM(channel, stream << message).
WTF_EXPORT_PRIVATE void logPreformatted(WTFLogChannel&, const String& message);

#if USE(OS_LOG) && !RELEASE_LOG_DISABLED
// RELEASE_LOG is os_log on this handle, so Swift can use os.Logger(osLog(channel)) directly.
inline os_log_t osLog(const WTFLogChannel& channel) { return channel.osLogChannel; }

// The os_fault_with_payload half of RELEASE_LOG_FAULT_WITH_PAYLOAD(channel, "%s", message), whose payload is the
// message cut to 1023 bytes. Swift cannot expand the macro (it is variadic and takes the format as a literal), so
// Logging.swift calls this and writes the error log itself.
WTF_EXPORT_PRIVATE void releaseLogFaultPayload(const String& message);

// Whether os_log takes a line of this type on the channel's handle, which RELEASE_LOG_DEBUG and RELEASE_LOG_INFO
// check before they format. Swift checks it before it builds an os.Logger, in WTFLogChannel.releaseLog(ifEnabled:).
ALWAYS_INLINE bool releaseLogEnabled(const WTFLogChannel& channel, ReleaseLogType type)
{
    switch (type) {
    case ReleaseLogType::Default:
        return os_log_type_enabled(channel.osLogChannel, OS_LOG_TYPE_DEFAULT);
    case ReleaseLogType::Info:
        return os_log_type_enabled(channel.osLogChannel, OS_LOG_TYPE_INFO);
    case ReleaseLogType::Debug:
        return os_log_type_enabled(channel.osLogChannel, OS_LOG_TYPE_DEBUG);
    case ReleaseLogType::Error:
        return os_log_type_enabled(channel.osLogChannel, OS_LOG_TYPE_ERROR);
    case ReleaseLogType::Fault:
        return os_log_type_enabled(channel.osLogChannel, OS_LOG_TYPE_FAULT);
    }
    ASSERT_NOT_REACHED();
    return true;
}
#elif !USE(OS_LOG)
#if !RELEASE_LOG_DISABLED
// RELEASE_LOG(channel, "%s", message) through the same WTF_RELEASE_LOG_SEND backend, with the location of the Swift caller.
WTF_EXPORT_PRIVATE void releaseLogPreformatted(WTFLogChannel&, ReleaseLogType, const String& file, unsigned line, const String& function, const String& message);
#endif
#endif

#endif // !LOG_DISABLED || !RELEASE_LOG_DISABLED

} // namespace WTF
