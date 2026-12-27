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

#include "config.h"
#include "SwiftLoggingTestbed.h"

#include <array>
#include <limits>
#include <mutex>
#include <optional>
#include <wtf/BlockPtr.h>
#include <wtf/HexNumber.h>
#include <wtf/Lock.h>
#include <wtf/LoggerHelper.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/spi/cocoa/OSLogSPI.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>

namespace SwiftLoggingTestbed {

static WTFLogChannel testLogChannel = { WTFLogChannelState::On, "SwiftLoggingTest", WTFLogLevel::Debug, nullptr };

WTFLogChannel& testChannel()
{
    static std::once_flag once;
    std::call_once(once, [] {
        testLogChannel.osLogChannel = os_log_create(LOG_CHANNEL_WEBKIT_SUBSYSTEM, testLogChannel.name);
    });
    return testLogChannel;
}

void setTestChannel(WTFLogChannelState state, WTFLogLevel level)
{
    testChannel().state = state;
    testChannel().level = level;
}

static const void* testLoggerOwner()
{
    static int owner;
    return &owner;
}

WTF::Logger& testLogger()
{
    static NeverDestroyed<Ref<WTF::Logger>> logger = WTF::Logger::create(testLoggerOwner());
    return logger->get();
}

void setTestLoggerEnabled(bool enabled)
{
    testLogger().setEnabled(testLoggerOwner(), enabled);
}

static Lock transcriptLock;
static bool isRecording WTF_GUARDED_BY_LOCK(transcriptLock);

static Vector<String>& transcript() WTF_REQUIRES_LOCK(transcriptLock)
{
    static NeverDestroyed<Vector<String>> lines;
    return lines;
}

static void appendEscaped(StringBuilder& line, const String& value)
{
    for (unsigned index = 0; index < value.length(); ++index) {
        char16_t character = value[index];
        if (character >= ' ' && character < 0x7F && character != '\\')
            line.append(character);
        else
            line.append("\\u"_s, hex(character, 4));
    }
}

static void record(ASCIILiteral kind, const WTFLogChannel& channel, WTFLogLevel level, const Vector<JSONLogValue>& values)
{
    if (&channel != &testLogChannel)
        return;

    StringBuilder line;
    line.append(kind, ' ', static_cast<unsigned>(level));
    for (auto& value : values) {
        line.append(" ["_s, value.type == JSONLogValue::Type::JSON ? "json"_s : "string"_s, value.value.isNull() ? " null"_s : ""_s, ':');
        appendEscaped(line, value.value);
        line.append(']');
    }

    Locker locker { transcriptLock };
    if (isRecording)
        transcript().append(line.toString());
}

class Recorder final : public WTF::Logger::Observer, public WTF::Logger::MessageHandlerObserver {
public:
    void didLogMessage(const WTFLogChannel& channel, WTFLogLevel level, std::optional<WTFLogLocation>, Vector<JSONLogValue>&& values) final
    {
        record("observer"_s, channel, level, values);
    }

    void handleLogMessage(const WTFLogChannel& channel, WTFLogLevel level, std::optional<WTFLogLocation>, const Vector<JSONLogValue>& values) final
    {
        record("handler"_s, channel, level, values);
    }
};

static Recorder& recorder()
{
    static NeverDestroyed<Recorder> recorder;
    return recorder;
}

static bool recordsMessageHandler;
static os_log_hook_t previousHook;

static void installRecordingHook()
{
    static std::once_flag once;
    std::call_once(once, [] {
        previousHook = os_log_set_hook(OS_LOG_TYPE_DEFAULT, makeBlockPtr([](os_log_type_t type, os_log_message_t message) {
            if (previousHook)
                previousHook(type, message);

            if (!message->subsystem || !message->category)
                return;
            if (!equalSpans(unsafeSpan(message->subsystem), unsafeSpan(LOG_CHANNEL_WEBKIT_SUBSYSTEM)))
                return;
            bool isGenericLine = equalSpans(unsafeSpan(message->category), unsafeSpan("Generic"));
            if (!isGenericLine && !equalSpans(unsafeSpan(message->category), unsafeSpan(testLogChannel.name)))
                return;

            auto* text = os_log_copy_message_string(message);
            if (!text)
                return;
            auto line = makeString("oslog "_s, static_cast<unsigned>(type), ' ', String::fromUTF8(text));
            free(text);
            if (isGenericLine && !line.startsWith("oslog 0 SwiftLoggingTests "_s))
                return;

            Locker locker { transcriptLock };
            if (isRecording)
                transcript().append(WTF::move(line));
        }).get());
    });
}

void startRecording(bool withMessageHandler)
{
    installRecordingHook();
    {
        Locker locker { transcriptLock };
        transcript().clear();
        isRecording = true;
    }

    WTF::Logger::addObserver(recorder());
    recordsMessageHandler = withMessageHandler;
    if (withMessageHandler)
        WTF::Logger::addMessageHandlerObserver(recorder());
}

std::string stopRecording()
{
    if (recordsMessageHandler)
        WTF::Logger::removeMessageHandlerObserver(recorder());
    recordsMessageHandler = false;
    WTF::Logger::removeObserver(recorder());

    StringBuilder result;
    {
        Locker locker { transcriptLock };
        isRecording = false;
        for (auto& line : transcript())
            result.append(line, '\n');
        transcript().clear();
    }
    return makeUTF8CString(result.toString()).toStdString();
}

void setMessageHandlerLockHeld(bool held)
{
    if (held)
        WTF::messageHandlerLoggerObserverLock.lock();
    else
        WTF::messageHandlerLoggerObserverLock.unlock();
}

WTF::String wtfStringArgument()
{
    return String::fromUTF8("WTF string caf\xC3\xA9");
}

WTF::MediaTime mediaTimeArgument()
{
    return WTF::MediaTime { 1, 3 };
}

WTF::String nullStringArgument()
{
    return { };
}

WTF::String emptyStringArgument()
{
    return emptyString();
}

WTF::String loneSurrogateArgument()
{
    static constexpr std::array<char16_t, 5> characters { 'a', 0xD800, 'b', 0xDC00, 'c' };
    return String { std::span { characters } };
}

WTF::String embeddedNullArgument()
{
    static constexpr std::array<Latin1Character, 3> characters { 'a', 0, 'b' };
    return String { std::span { characters } };
}

WTF::String hugeStringArgument()
{
    StringBuilder builder;
    for (unsigned index = 0; index < 1000; ++index)
        builder.append("0123456789"_s);
    return builder.toString();
}

WTF::String percentTextArgument()
{
    return "SwiftLoggingTests %s%d%% 100%"_s;
}

void logAlwaysPercentText()
{
    WTFLogAlways("SwiftLoggingTests %%s%%d%%%% 100%%"); // NOLINT
}

WTF::String modeName(TestMode mode)
{
    switch (mode) {
    case TestMode::Idle:
        return "idle"_s;
    case TestMode::Playing:
        return "playing"_s;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

ASCIILiteral renamedClassName()
{
    return "Renamed"_s;
}

ASCIILiteral nullClassName()
{
    return { };
}

class LogSite final : public WTF::LoggerHelper {
public:
    explicit LogSite(uint64_t identifier)
        : m_identifier(identifier)
    {
        ALWAYS_LOG(LOGIDENTIFIER, "created");
    }

    ~LogSite()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "destroyed");
    }

    void logLevels()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "always ", 0);
        ERROR_LOG(LOGIDENTIFIER, "error ", 1);
        WARNING_LOG(LOGIDENTIFIER, "warning ", 2);
        INFO_LOG(LOGIDENTIFIER, "info ", 3);
        DEBUG_LOG(LOGIDENTIFIER, "debug ", 4);
    }

    void logKinds()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "bool ", true, " ", false);
        ALWAYS_LOG(LOGIDENTIFIER, "int ", -42, " unsigned ", 42u, " short ", static_cast<short>(-7), " unsigned short ", static_cast<unsigned short>(65535));
        ALWAYS_LOG(LOGIDENTIFIER, "long ", std::numeric_limits<long>::min(), " unsigned long ", std::numeric_limits<unsigned long>::max());
        ALWAYS_LOG(LOGIDENTIFIER, "long long ", std::numeric_limits<long long>::min(), " unsigned long long ", std::numeric_limits<unsigned long long>::max());
        ALWAYS_LOG(LOGIDENTIFIER, "enum ", WTFLogLevel::Info);
        ALWAYS_LOG(LOGIDENTIFIER, "string ", wtfStringArgument(), " literal ", "ascii"_s);
        ALWAYS_LOG(LOGIDENTIFIER, "media time ", mediaTimeArgument());
        ALWAYS_LOG(LOGIDENTIFIER, "optional ", std::optional<int> { 5 }, " ", std::optional<int> { }, " ", std::optional<bool> { true }, " ", std::optional<double> { 2.5 });
        ALWAYS_LOG(LOGIDENTIFIER, "optional string ", std::optional<String> { wtfStringArgument() }, " ", std::optional<String> { });
        ALWAYS_LOG(LOGIDENTIFIER, "optional media time ", std::optional<MediaTime> { mediaTimeArgument() }, " ", std::optional<MediaTime> { });
        ALWAYS_LOG(LOGIDENTIFIER, mediaTimeArgument());
    }

    void logNumbers()
    {
        static constexpr std::array doubles {
            0.0, -0.0, 1.0, -1.0, 0.5, 100.0, 123456.789, 0.1, 1.0 / 3.0, 9007199254740992.0, 1e20, 1e21, 1.5e21, -1e21,
            123e25, 1e-6, 1.5e-6, 1e-7, 1.5e-7, -1e-7, 0.000123, std::numeric_limits<double>::max(),
            std::numeric_limits<double>::min(), std::numeric_limits<double>::denorm_min(),
            std::numeric_limits<double>::quiet_NaN(), std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
        };
        for ([[maybe_unused]] double value : doubles)
            ALWAYS_LOG(LOGIDENTIFIER, "double ", value);

        static constexpr std::array floats {
            0.0f, -0.0f, 1.0f, 0.1f, 1.5f, 16777216.0f, 1e21f, 1e-7f, 3.4028235e38f, std::numeric_limits<float>::denorm_min(),
            std::numeric_limits<float>::quiet_NaN(), -std::numeric_limits<float>::infinity(),
        };
        for ([[maybe_unused]] float value : floats)
            ALWAYS_LOG(LOGIDENTIFIER, "float ", value);
    }

    void seek(double time)
    {
        ALWAYS_LOG(LOGIDENTIFIER, "to ", time);
    }

    void runLambda()
    {
        auto lambda = [&] {
            ALWAYS_LOG(LOGIDENTIFIER, "in lambda");
        };
        lambda();
    }

    void logStrings()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "null ", nullStringArgument(), " empty ", emptyStringArgument());
        ALWAYS_LOG(LOGIDENTIFIER, "optional null ", std::optional<String> { nullStringArgument() });
        ALWAYS_LOG(LOGIDENTIFIER, "surrogates ", loneSurrogateArgument());
        ALWAYS_LOG(LOGIDENTIFIER, "embedded null ", embeddedNullArgument(), " after");
    }

    void logHuge()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "huge ", hugeStringArgument(), " end");
    }

    void logModes()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "mode ", TestMode::Idle, " ", TestMode::Playing, " ", std::optional<TestMode> { TestMode::Playing });
    }

    void operator[](int index) { ALWAYS_LOG(LOGIDENTIFIER, "subscript ", index); }

    LogSite& operator+=(int value)
    {
        ALWAYS_LOG(LOGIDENTIFIER, "plus ", value);
        return *this;
    }

private:
    const WTF::Logger& logger() const final { return testLogger(); }
    ASCIILiteral logClassName() const final { return "LogSite"_s; }
    WTFLogChannel& logChannel() const final { return testChannel(); }
    uint64_t logIdentifier() const final { return m_identifier; }

    uint64_t m_identifier;
};

void logLifetime(uint64_t identifier)
{
    LogSite site { identifier };
}

void logLevels(uint64_t identifier)
{
    LogSite { identifier }.logLevels();
}

void logKinds(uint64_t identifier)
{
    LogSite { identifier }.logKinds();
}

void logNumbers(uint64_t identifier)
{
    LogSite { identifier }.logNumbers();
}

void logSeek(uint64_t identifier, double time)
{
    LogSite { identifier }.seek(time);
}

void logLambda(uint64_t identifier)
{
    LogSite { identifier }.runLambda();
}

void logStrings(uint64_t identifier)
{
    LogSite { identifier }.logStrings();
}

void logHuge(uint64_t identifier)
{
    LogSite { identifier }.logHuge();
}

void logModes(uint64_t identifier)
{
    LogSite { identifier }.logModes();
}

void logOperators(uint64_t identifier)
{
    LogSite site { identifier };
    site[2];
    site += 3;
}

class NamedSite final : public WTF::LoggerHelper {
public:
    NamedSite(uint64_t identifier, ASCIILiteral className)
        : m_identifier(identifier)
        , m_className(className)
    {
        ALWAYS_LOG(LOGIDENTIFIER, "created");
    }

    ~NamedSite()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "destroyed");
    }

    void rename()
    {
        ALWAYS_LOG(LOGIDENTIFIER, "renamed");
    }

private:
    const WTF::Logger& logger() const final { return testLogger(); }
    ASCIILiteral logClassName() const final { return m_className; }
    WTFLogChannel& logChannel() const final { return testChannel(); }
    uint64_t logIdentifier() const final { return m_identifier; }

    uint64_t m_identifier;
    ASCIILiteral m_className;
};

void logNamed(uint64_t identifier, ASCIILiteral className)
{
    NamedSite { identifier, className }.rename();
}

} // namespace SwiftLoggingTestbed
