/*
 * Copyright (C) 2010-2020 Apple Inc. All rights reserved.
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
#import "Connection.h"

#import "Encoder.h"
#import "IPCUtilities.h"
#import "ImportanceAssertion.h"
#import "Logging.h"
#import "MachMessage.h"
#import "MachPort.h"
#import "MachUtilities.h"
#import "WKCrashReporter.h"
#import "XPCUtilities.h"
#import <WebCore/AXObjectCache.h>
#import <WebCore/SharedMemory.h>
#import <mach/mach_error.h>
#import <mach/mach_init.h>
#import <mach/mach_traps.h>
#import <mach/vm_map.h>
#import <sys/mman.h>
#import <wtf/CheckedArithmetic.h>
#import <wtf/HexNumber.h>
#import <wtf/MachSendRight.h>
#import <wtf/RunLoop.h>
#import <wtf/spi/darwin/XPCSPI.h>
#import <wtf/text/MakeString.h>
#import <wtf/text/ParsingUtilities.h>

#if PLATFORM(IOS_FAMILY)
#import "ProcessAssertion.h"
#endif

namespace IPC {

void Connection::platformInitialize(Identifier&& identifier)
{
    if (m_isServer) {
        RELEASE_ASSERT(MACH_PORT_VALID(identifier.port)); // Caller error. MACH_DEAD_NAME does not make sense, as we do not transfer receive rights.
        m_receivePort = identifier.port;
        setReceivePort(m_receivePort);
#if !PLATFORM(WATCHOS)
        mach_port_guard(mach_task_self(), m_receivePort, m_uniqueID.toUInt64(), true);
#endif
    } else {
        RELEASE_ASSERT(identifier.port != MACH_PORT_NULL);
        // MACH_DEAD_NAME means that the send port got closed while in transit through another connection.
        // Treat it similar to as if we got a valid port but the port got closed immediately after setting up the
        // connection.
        setSendPort(identifier.port);
    }
    m_xpcConnection = identifier.xpcConnection;
}

void Connection::platformOpen()
{
    if (m_isServer) {
        // Client passed m_receivePort. Call Client::didClose() when there are no senders to that port.
        requestNoSenderNotifications(m_receivePort);
    } else {
        ASSERT(!m_receivePort);
        auto kr = allocateImmovableConnectionPort(&m_receivePort);
        if (kr != KERN_SUCCESS) {
            RELEASE_LOG_ERROR(IPC, "Could not allocate mach port, error: %{private}s (%x)", mach_error_string(kr), kr);
            CRASH();
        }
#if !PLATFORM(WATCHOS)
        mach_port_guard(mach_task_self(), m_receivePort, m_uniqueID.toUInt64(), true);
#endif

#if PLATFORM(MAC)
        mach_port_set_attributes(mach_task_self(), m_receivePort, MACH_PORT_DENAP_RECEIVER, (mach_port_info_t)0, 0);
#endif

        m_isConnected = true;

        // Send the initialize message, which contains a send right for the server to use.
        auto serverSendRight = MachSendRight::createFromReceiveRight(m_receivePort);

        // Call Client::didClose() when the serverSendRight gets destroyed.
        requestNoSenderNotifications(m_receivePort);

        initializeSendSource();
        // Send the message unconditionally. If the receiver is gone, the message is dropped, which
        // releases serverSendRight and triggers MACH_NOTIFY_NO_SENDERS, so that connectionDidClose()
        // runs.
        auto encoder = makeUniqueRef<Encoder>(MessageName::InitializeConnection, 0);
        encoder.get() << WTF::move(serverSendRight);
        sendMessage(WTF::move(encoder), { });
    }

    // Change the message queue length for the receive port.
    setMachPortQueueLength(m_receivePort, largeOutgoingMessageQueueCountThreshold);

    openReceiveSource();

    // Cache the audit token in case the XPC connection will be closed.
    getAuditToken();
}

auto Connection::platformCreateOutgoingMessage(UniqueRef<Encoder>&& encoder) -> std::optional<OutgoingMessage>
{
    auto messageName = encoder->messageName();
    auto message = MachMessage::create(WTF::move(encoder));
    if (!message) {
        RELEASE_LOG_ERROR(IPC, "platformCreateOutgoingMessage: Dropping message '%" PUBLIC_LOG_STRING "' with more attachments than a mach message can carry", description(messageName).characters());
        return std::nullopt;
    }
    return OutgoingMachMessage { WTF::move(message) };
}

static bool shouldLogIncomingMessageHandling()
{
    static bool shouldLog = !!getenv("WEBKIT_LOG_INCOMING_MESSAGES");
    return shouldLog;
}

void Connection::receiveSourceEventHandler(ReceivedDecoder&& decoder, MachMessageReceiveResult result)
{
    ASSERT(MACH_PORT_VALID(m_receivePort));
    if (!decoder) {
        if (result == MachMessage::ReceiveResult::NoSenders)
            connectionDidClose();
        return;
    }

    if (decoder->messageName() == MessageName::InitializeConnection) {
        ASSERT(m_isServer);
        if (m_isConnected) {
            // The sender sent an invalid message deliberately, close immediately.
            ASSERT_IS_TESTING_IPC();
            connectionDidClose();
            return;
        }
        auto sendRight = decoder->decode<MachSendRight>();
        if (!sendRight) {
            // The sender sent an invalid message deliberately, close immediately.
            ASSERT_IS_TESTING_IPC();
            connectionDidClose();
            return;
        }

        m_isConnected = true;

        // If the client went away before this message was received, the send right is dead.
        // The connection stays open until it has received the messages that the client sent.
        // Then it closes on the no-senders notification.
        setSendPort(sendRight->leakSendRight());
        initializeSendSource();
        return;
    }

    if (shouldLogIncomingMessageHandling()) [[unlikely]]
        RELEASE_LOG(IPCMessages, "Connection::processIncomingMessage(%p) received %" PUBLIC_LOG_STRING " from port 0x%08x", this, description(decoder->messageName()).characters(), m_receivePort);

    processIncomingMessage(WTF::move(decoder));
}

std::optional<audit_token_t> Connection::getAuditToken()
{
    if (m_auditToken)
        return m_auditToken;

    if (!m_xpcConnection)
        return std::nullopt;

    audit_token_t auditToken;
    xpc_connection_get_audit_token(protect(m_xpcConnection), &auditToken);
    m_auditToken = auditToken;
    return WTF::move(auditToken);
}

#if !USE(EXTENSIONKIT_PROCESS_TERMINATION)
bool Connection::kill(std::optional<MessageName> invalidMessageName)
{
    if (OSObjectPtr xpcConnection = m_xpcConnection) {
        auto reasonCode = invalidMessageName ? WebKitReasonCode::MessageCheckKilled : WebKitReasonCode::ConnectionKilled;
        WebKit::terminateWithReason(xpcConnection, reasonCode, "Connection::kill", invalidMessageName);
        m_didRequestProcessTermination = true;
        return true;
    }
    return false;
}
#endif

dispatch_queue_t Connection::retainedConnectionDispatchQueue() const
{
    return OSObjectPtr { m_connectionQueue->dispatchQueue() }.leakRef();
}

xpc_connection_t Connection::retainedXPCConnection() const
{
    return OSObjectPtr { m_xpcConnection.get() }.leakRef();
}

std::optional<Connection::ConnectionIdentifierPair> Connection::createConnectionIdentifierPair()
{
    // Create the listening port.
    mach_port_t listeningPort = MACH_PORT_NULL;
    auto kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &listeningPort);
    if (kr != KERN_SUCCESS) {
        RELEASE_LOG_ERROR(Process, "Connection::createConnectionIdentifierPair: Could not allocate mach port, error %x", kr);
        return std::nullopt;
    }
    if (!MACH_PORT_VALID(listeningPort)) {
        RELEASE_LOG_ERROR(Process, "Connection::createConnectionIdentifierPair: Could not allocate mach port, returned port was invalid");
        return std::nullopt;
    }
    return ConnectionIdentifierPair { Identifier { listeningPort, nullptr }, MachSendRight::createFromReceiveRight(listeningPort) };
}

} // namespace IPC
