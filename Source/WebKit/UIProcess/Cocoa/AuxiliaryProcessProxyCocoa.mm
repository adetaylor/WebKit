/*
 * Copyright (C) 2022 Apple Inc. All rights reserved.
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

#import "config.h"
#import "AuxiliaryProcessProxy.h"

#import "AuxiliaryProcessMessages.h"
#import "ProcessAssertion.h"
#import "XPCUtilities.h"
#import <WebCore/SharedBuffer.h>
#import <WebCore/WebMAudioUtilitiesCocoa.h>
#import <wtf/RunLoop.h>
#import <wtf/cocoa/VectorCocoa.h>

#if ENABLE(LOGD_BLOCKING_IN_WEBCONTENT)
#import "LaunchLogMessages.h"
#import "LogStreamMessages.h"
#import "Logging.h"
#import "XPCEndpoint.h"
#import <wtf/OSObjectPtr.h>
#import <wtf/darwin/DarwinExtras.h>
#import <wtf/darwin/XPCExtras.h>
#import <wtf/darwin/XPCObjectPtr.h>
#import <wtf/spi/cocoa/OSLogSPI.h>
#endif

#import <pal/cf/AudioToolboxSoftLink.h>

namespace WebKit {

#if HAVE(AUDIO_COMPONENT_SERVER_REGISTRATIONS)
static RetainPtr<CFDataRef> safeAudioComponentFetchServerRegistrations()
{
    SUPPRESS_UNRETAINED_LOCAL CFDataRef registrations { nullptr };
    if (PAL::AudioComponentFetchServerRegistrations(&registrations) != noErr || !registrations)
        return nullptr;
    return adoptCF(registrations);
}

RefPtr<WebCore::SharedBuffer> AuxiliaryProcessProxy::fetchAudioComponentServerRegistrations()
{
    using namespace PAL;

    if (!PAL::isAudioToolboxCoreFrameworkAvailable() || !PAL::canLoad_AudioToolboxCore_AudioComponentFetchServerRegistrations())
        return nullptr;
    
    WebCore::registerOpusDecoderIfNeeded();
    WebCore::registerVorbisDecoderIfNeeded();

    auto registrations = safeAudioComponentFetchServerRegistrations();
    if (!registrations)
        return nullptr;

    return WebCore::SharedBuffer::create(registrations.get());
}
#endif

Vector<String> AuxiliaryProcessProxy::platformOverrideLanguages() const
{
    static const NeverDestroyed<Vector<String>> overrideLanguages = makeVector<String>(retainPtr([[NSUserDefaults standardUserDefaults] stringArrayForKey:@"AppleLanguages"]).get());
    return overrideLanguages;
}

// This may be called from the AuxiliaryProcessProxy destructor, so do not pass the `this` pointer
// to other functions, or call any virtual functions.
void AuxiliaryProcessProxy::platformStartConnectionTerminationWatchdog()
{
#if USE(RUNNINGBOARD)
    if (m_startedTerminationWatchdog)
        return;

    m_startedTerminationWatchdog = true;

    // Deploy a watchdog in the UI process, since the child process may be suspended.
    // If 30s is insufficient for any outstanding activity to complete cleanly, then it will be killed.
    static constexpr ASCIILiteral reason = "XPCConnectionTerminationWatchdog"_s;

#if USE(EXTENSIONKIT_PROCESS_TERMINATION)
    auto maybeExtensionProcess = extensionProcess();
    if (!maybeExtensionProcess)
        return;

    Ref assertion = ProcessAndUIAssertion::create(processID(), reason, ProcessAssertionType::Background, environmentIdentifier(), extensionProcess());
    auto terminationHandler = [assertion = WTF::move(assertion), extensionProcess = WTF::move(*maybeExtensionProcess)] {
        extensionProcess.invalidate();
    };
#else
    if (!m_connection)
        return;

    OSObjectPtr<xpc_connection_t> xpcConnection = m_connection->xpcConnection();
    if (!xpcConnection)
        return;

    Ref assertion = ProcessAndUIAssertion::create(processID(), reason, ProcessAssertionType::Background, environmentIdentifier());
    auto terminationHandler = [assertion = WTF::move(assertion), xpcConnection = WTF::move(xpcConnection)]() {
        terminateWithReason(xpcConnection.get(), WebKitReasonCode::WatchdogTimerFired, reason);
    };
#endif

    RunLoop::mainSingleton().dispatchAfter(30_s, WTF::move(terminationHandler));
#endif // USE(RUNNINGBOARD)
}

#if USE(EXTENSIONKIT)
std::optional<ExtensionProcess> AuxiliaryProcessProxy::extensionProcess() const
{
    if (!m_processLauncher)
        return std::nullopt;
    return m_processLauncher->extensionProcess();
}

LaunchGrant* AuxiliaryProcessProxy::launchGrant() const
{
    return m_processLauncher ? m_processLauncher->launchGrant() : nullptr;
}
#endif

#if ENABLE(CFPREFS_DIRECT_MODE)
void AuxiliaryProcessProxy::notifyPreferencesChanged(const String& domain, const String& key, const std::optional<String>& encodedValue)
{
    send(Messages::AuxiliaryProcess::PreferenceDidUpdate(domain, key, encodedValue), 0);
}
#endif

#if ENABLE(LOGD_BLOCKING_IN_WEBCONTENT)
AuxiliaryProcessProxy::LogXPCEventHandler::LogXPCEventHandler(const AuxiliaryProcessProxy& process)
    : m_process(process)
{
}

bool AuxiliaryProcessProxy::LogXPCEventHandler::handleXPCEvent(xpc_object_t event)
{
    auto messageName = xpcDictionaryGetString(event, XPCEndpoint::xpcMessageNameKey);
    if (messageName == logMessageName) {
        RefPtr process = m_process.get();
        if (!process)
            return true;

        MESSAGE_CHECK_WITH_RETURN_VALUE_BASE(m_logEndpointEnabled, process->connection(), false);

        auto subsystem = xpcDictionaryGetString(event, subsystemKey);
        auto category = xpcDictionaryGetString(event, categoryKey);
        auto messageString = xpcDictionaryGetString(event, messageStringKey);
        auto logType = xpc_dictionary_get_uint64(event, logTypeKey);
        auto pid = xpc_connection_get_pid(protect(xpc_dictionary_get_remote_connection(event)));

        OSObjectPtr<os_log_t> osLog;
        if (!subsystem.isEmpty() && !category.isEmpty())
            osLog = adoptOSObject(osLogCreate(makeUTF8CString(subsystem), makeUTF8CString(category)));

        process->didReceiveLogsDuringLaunchForTesting();
        auto message = makeUTF8CString(messageString);
        logWithProcessNamePrefix(osLog ? osLog.get() : OS_LOG_DEFAULT, static_cast<os_log_type_t>(logType), process->processName(), static_cast<int>(pid), UTF8CStringView::fromUTF8(message.spanIncludingNullTerminator()));
    } else if (messageName == disableLogMessageName) {
        RefPtr process = m_process.get();
        if (!process)
            return true;
        m_logEndpointEnabled = false;
        RELEASE_LOG(Process, "Log endpoint is disabled");
    }
    return false;
}

#if ENABLE(STREAMING_IPC_IN_LOG_FORWARDING)
void AuxiliaryProcessProxy::createLogStream(IPC::StreamServerConnectionHandle&& serverConnection, LogStreamIdentifier identifier, CompletionHandler<void()>&& completionHandler)
{
    MESSAGE_CHECK_COMPLETION_BASE(!m_logStream.get(), connection(), completionHandler());
    m_logStream = LogStream::create(*this, processName(), WTF::move(serverConnection), identifier);
    // The child starts forwarding log messages only after this reply: nothing drains the stream before.
    completionHandler();
}
#else
void AuxiliaryProcessProxy::createLogStream(LogStreamIdentifier identifier, CompletionHandler<void()>&& completionHandler)
{
    MESSAGE_CHECK_BASE(!m_logStream.get(), connection());
    Ref logStream = LogStream::create(*this, processName(), protect(connection()), identifier);
    addMessageReceiver(Messages::LogStream::messageReceiverName(), logStream->identifier(), logStream);
    m_logStream = WTF::move(logStream);
    completionHandler();
}
#endif

void AuxiliaryProcessProxy::stopLogStream()
{
    if (!m_logStream.get())
        return;
#if !ENABLE(STREAMING_IPC_IN_LOG_FORWARDING)
    removeMessageReceiver(Messages::LogStream::messageReceiverName(), m_logStream->identifier());
#endif
    m_logStream.reset();
}
#endif // ENABLE(LOGD_BLOCKING_IN_WEBCONTENT)

} // namespace WebKit
