/*
 * Copyright (C) 2010-2016 Apple Inc. All rights reserved.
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
#include "Connection.h"

#include "Encoder.h"
#include "GeneratedSerializers.h"
#include "Logging.h"
#include "MessageFlags.h"
#include "MessageLog.h"
#include "MessageReceiveQueues.h"
#include "WebKitPlatform-Swift.h"
#include "WorkQueueMessageReceiver.h"
#include <memory>
#include <wtf/ArgumentCoder.h>
#include <wtf/Borrow.h>
#include <wtf/HashCountedSet.h>
#include <wtf/HashSet.h>
#include <wtf/Lock.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/ObjectIdentifier.h>
#include <wtf/RunLoop.h>
#include <wtf/RuntimeApplicationChecks.h>
#include <wtf/Scope.h>
#include <wtf/SetForScope.h>
#include <wtf/SystemTracing.h>
#include <wtf/Threading.h>
#include <wtf/WTFProcess.h>
#include <wtf/text/WTFString.h>

#if PLATFORM(COCOA)
#include "MachMessage.h"
#include <CoreFoundation/CoreFoundation.h>
#endif

#if USE(UNIX_DOMAIN_SOCKETS)
#include "ArgumentCodersUnix.h"
#include "UnixMessage.h"
#endif

namespace IPC {

std::atomic<unsigned> UnboundedSynchronousIPCScope::unboundedSynchronousIPCCount = 0;

thread_local Connection::MessageDispatchScope* Connection::MessageDispatchScope::s_current { nullptr };

#if ENABLE(UNFAIR_LOCK)
static UnfairLock s_connectionMapLock;
#else
static Lock s_connectionMapLock;
#endif

static WebKitPlatform::ConnectionState& connectionState(SwiftInlineState& swiftState)
{
    return swiftState.get<WebKitPlatform::ConnectionState>();
}

static uint64_t deadlineUptimeNanoseconds(Timeout timeout)
{
    if (timeout.isInfinity())
        return std::numeric_limits<uint64_t>::max();
    return std::min(timeout.deadline().secondsSinceEpoch().nanosecondsAs<uint64_t>(), std::numeric_limits<uint64_t>::max() - 1);
}

// Points to takeAsyncReplyHandler()'s local while it calls Swift; adoptTakenAsyncReplyHandler() fills it.
static thread_local CompletionHandler<void(Connection*, Decoder*)>* takenAsyncReplyHandlerSlot;

// FIXME: (rdar://191135319) Pass the connection to ConnectionState.swift once Swift can borrow it for a call without retaining it.
static thread_local Connection* connectionCallingSwift;

Ref<Connection> Connection::createServerConnection(Identifier&& identifier, Thread::QOS receiveQueueQOS)
{
    return adoptRef(*new Connection(WTF::move(identifier), true, receiveQueueQOS));
}

Ref<Connection> Connection::createClientConnection(Identifier&& identifier, Thread::QOS receiveQueueQOS)
{
    return adoptRef(*new Connection(WTF::move(identifier), false, receiveQueueQOS));
}

NODELETE static HashMap<IPC::Connection::UniqueID, ThreadSafeWeakPtr<Connection>>& connectionMap() WTF_REQUIRES_LOCK(s_connectionMapLock)
{
    static NeverDestroyed<HashMap<IPC::Connection::UniqueID, ThreadSafeWeakPtr<Connection>>> map;
    return map;
}

Connection::Connection(Identifier&& identifier, bool isServer, Thread::QOS receiveQueueQOS)
    : m_uniqueID(UniqueID::generate())
    , m_isServer(isServer)
    , m_connectionQueue(WorkQueue::create("com.apple.IPC.ReceiveQueue"_s, receiveQueueQOS))
    , m_connectionQueueQOS(receiveQueueQOS)
{
    m_swiftState.set(WebKitPlatform::makeConnectionState(ConnectionStateKey { }));
    m_asyncReplyHandlersOwnerKey = connectionState(m_swiftState).asyncReplyHandlersOwnerKey(ConnectionStateKey { });
    {
        Locker locker { s_connectionMapLock };
        connectionMap().add(m_uniqueID, this);
    }

    platformInitialize(WTF::move(identifier));
}

Connection::~Connection()
{
    ASSERT(!isValid());

    {
        Locker locker { s_connectionMapLock };
        connectionMap().remove(m_uniqueID);
    }

    cancelAsyncReplyHandlers();
    connectionState(m_swiftState).removeAllReceiveQueues(ConnectionStateKey { });
}

RefPtr<Connection> Connection::connection(UniqueID uniqueID)
{
    // FIXME(https://bugs.webkit.org/show_bug.cgi?id=238493): Removing with lock in destructor is not thread-safe.
    Locker locker { s_connectionMapLock };
    return connectionMap().get(uniqueID).get();
}

void Connection::setOnlySendMessagesAsDispatchWhenWaitingForSyncReplyWhenProcessingSuchAMessage(bool flag)
{
    ASSERT(!m_isConnected);

    m_onlySendMessagesAsDispatchWhenWaitingForSyncReplyWhenProcessingSuchAMessage = flag;
}

void Connection::setShouldExitOnSyncMessageSendFailure(bool shouldExitOnSyncMessageSendFailure)
{
    ASSERT(!m_isConnected);

    m_shouldExitOnSyncMessageSendFailure = shouldExitOnSyncMessageSendFailure;
}

void Connection::addMessageReceiveQueue(MessageReceiveQueue& receiveQueue, const ReceiverMatcher& receiverMatcher)
{
    addReceiveQueue(MessageReceiveQueueForwarder::create(receiveQueue), receiverMatcher);
}

void Connection::addReceiveQueue(Ref<RefCountedMessageReceiveQueue>&& receiveQueue, const ReceiverMatcher& receiverMatcher)
{
    SetForScope callingSwift { connectionCallingSwift, this };
    connectionState(m_swiftState).addReceiveQueue(ConnectionStateKey { }, this, receiveQueue.ptr(), receiverMatcher);
}

void Connection::removeMessageReceiveQueue(const ReceiverMatcher& receiverMatcher)
{
    connectionState(m_swiftState).removeReceiveQueue(ConnectionStateKey { }, receiverMatcher);
}

void Connection::addWorkQueueMessageReceiver(ReceiverName receiverName, WorkQueue& workQueue, WorkQueueMessageReceiverBase& receiver, uint64_t destinationID)
{
    auto receiverMatcher = ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID);

    addReceiveQueue(WorkQueueMessageReceiverQueue::create(workQueue, receiver), receiverMatcher);
}

void Connection::removeWorkQueueMessageReceiver(ReceiverName receiverName, uint64_t destinationID)
{
    removeMessageReceiveQueue(ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID));
}

void Connection::addMessageReceiver(FunctionDispatcher& dispatcher, MessageReceiver& receiver, ReceiverName receiverName, uint64_t destinationID)
{
    auto receiverMatcher = ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID);
    addReceiveQueue(FunctionDispatcherQueue::create(dispatcher, receiver), receiverMatcher);
}

void Connection::removeMessageReceiver(ReceiverName receiverName, uint64_t destinationID)
{
    removeMessageReceiveQueue(ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID));
}

void Connection::addScriptExecutionContextMessageReceiver(ReceiverName receiverName, WebCore::ScriptExecutionContextIdentifier contextIdentifier, ThreadSafeMessageReceiver& receiver, uint64_t destinationID)
{
    auto receiverMatcher = ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID);
    addReceiveQueue(ScriptExecutionContextQueue::create(contextIdentifier, receiver), receiverMatcher);
}

void Connection::removeScriptExecutionContextMessageReceiver(ReceiverName receiverName, uint64_t destinationID)
{
    removeMessageReceiveQueue(ReceiverMatcher::createWithZeroAsAnyDestination(receiverName, destinationID));
}

template<typename MessageReceiverType>
void Connection::dispatchMessageReceiverMessage(MessageReceiverType& messageReceiver, Ref<Decoder>&& decoder)
{
    bool didReceiveInvalidMessage = false;
    {
        MessageDispatchScope dispatchScope { *this };

        messageLog().add(decoder->messageName());

        if (decoder->isSyncMessage()) {
            auto replyEncoder = makeUniqueRef<Encoder>(MessageName::SyncMessageReply, decoder->syncRequestID().toUInt64());
            messageReceiver.didReceiveSyncMessage(*this, decoder.get(), replyEncoder);
            // If the message was not handled or handler tried to decode and marked it invalid, reply with
            // cancel message. For more info, see Connection:dispatchSyncMessage.
            std::unique_ptr remainingReplyEncoder = replyEncoder.moveToUniquePtr();
            if (remainingReplyEncoder)
                sendMessageImpl(makeUniqueRef<Encoder>(MessageName::CancelSyncMessageReply, decoder->syncRequestID().toUInt64()), { });
        } else {
            messageReceiver.didReceiveMessage(*this, decoder.get());
            if (decoder->isAsyncWithReplyMessage() && !decoder->wasHandled())
                sendAsyncReplyCancel(decoder->asyncReplyID());
        }

        didReceiveInvalidMessage = dispatchScope.didReceiveInvalidMessage() || !decoder->isValid();
    }

#if ENABLE(IPC_TESTING_API)
    if (decoder->hasErrorString())
        setErrorString(decoder->takeErrorString());

    if (m_ignoreInvalidMessageForTesting)
        return;
#endif
    // A failing message check is a legitimate runtime condition, but a decode failure here means
    // the encoder and decoder disagree, which is our own bug.
    ASSERT(decoder->isValid());
    if (didReceiveInvalidMessage && isValid())
        dispatchDidReceiveInvalidMessage(decoder->messageName(), decoder->indicesOfObjectsFailingDecoding());
}

template void Connection::dispatchMessageReceiverMessage<MessageReceiver>(MessageReceiver&, Ref<Decoder>&&);
template void Connection::dispatchMessageReceiverMessage<WorkQueueMessageReceiverBase>(WorkQueueMessageReceiverBase&, Ref<Decoder>&&);
template void Connection::dispatchMessageReceiverMessage<ThreadSafeMessageReceiver>(ThreadSafeMessageReceiver&, Ref<Decoder>&&);

void Connection::setDidCloseOnConnectionWorkQueueCallback(DidCloseOnConnectionWorkQueueCallback callback)
{
    ASSERT(!m_isConnected);

    m_didCloseOnConnectionWorkQueueCallback = callback;
}

void Connection::setOutgoingMessageQueueIsGrowingLargeCallback(OutgoingMessageQueueIsGrowingLargeCallback&& callback)
{
#if PLATFORM(COCOA)
    connectionState(m_swiftState).setOutgoingMessageQueueIsGrowingLargeCallback(ConnectionStateKey { }, OutgoingMessageQueueIsGrowingLargeCallbackBox::create(WTF::move(callback)));
#else
    Locker locker { m_sendLock };
    m_outgoingMessageQueueIsGrowingLargeCallback = Box<OutgoingMessageQueueIsGrowingLargeCallback>::create(WTF::move(callback));
#endif
}

bool Connection::open(Client& client, SerialFunctionDispatcher& dispatcher)
{
    ASSERT(!m_client);
    if (!platformPrepareForOpen())
        return false;
    m_client = &client;
    m_dispatcher = dispatcher;
    m_isOpen = true;
    connectionState(m_swiftState).open(ConnectionStateKey { }, SyncMessageStateDispatcher { Ref { dispatcher } });
    m_dispatcherIsMainRunLoop = &dispatcher == &RunLoop::mainSingleton();
    platformOpen();

    return true;
}

#if !USE(UNIX_DOMAIN_SOCKETS)
bool Connection::platformPrepareForOpen()
{
    return true;
}
#endif

Error Connection::flushSentMessages(Timeout timeout)
{
#if PLATFORM(COCOA)
    return connectionState(m_swiftState).flushSentMessages(ConnectionStateKey { }, this, deadlineUptimeNanoseconds(timeout));
#else
    Locker locker { m_sendLock };
    do {
        if (!isValid())
            return Error::InvalidConnection;
        if (!hasUnsentMessages())
            return Error::NoError;
        m_outgoingMessagesEmptyCondition.waitUntil(m_sendLock, timeout.deadline());
    } while (!timeout.didTimeOut());
    return Error::Timeout;
#endif
}

void Connection::invalidate()
{
    m_isValid = false;
    if (!m_client)
        return;
    assertIsOnDispatcher();
    m_client = nullptr;
#if PLATFORM(COCOA)
    connectionState(m_swiftState).setOutgoingMessageQueueIsGrowingLargeCallback(ConnectionStateKey { }, OutgoingMessageQueueIsGrowingLargeCallbackBox { });
#else
    {
        Locker locker { m_sendLock };
        m_outgoingMessageQueueIsGrowingLargeCallback = nullptr;
    }
#endif
    m_isOpen = false;
    connectionState(m_swiftState).invalidate(ConnectionStateKey { });

    cancelAsyncReplyHandlers();

    m_connectionQueue->dispatch([protectedThis = Ref { *this }]() mutable {
        protectedThis->platformInvalidate();
        protectedThis->clearOutgoingMessages();
    });
}

auto Connection::createSyncMessageEncoder(MessageName messageName, uint64_t destinationID) -> std::pair<UniqueRef<Encoder>, SyncRequestID>
{
    auto encoder = makeUniqueRef<Encoder>(messageName, destinationID);

    // Encode the sync request ID.
    auto syncRequestID = makeSyncRequestID();
    encoder.get() << syncRequestID;

    return { WTF::move(encoder), syncRequestID };
}

static std::atomic<bool> s_sendOnCallingThreadEnabled { false };

void Connection::enableSendOnCallingThread()
{
    s_sendOnCallingThreadEnabled.store(true, std::memory_order_relaxed);
}

bool Connection::sendOnCallingThreadEnabled()
{
    return s_sendOnCallingThreadEnabled.load(std::memory_order_relaxed);
}

void Connection::setSendOnCallingThreadEnabledForTesting(bool enabled)
{
    s_sendOnCallingThreadEnabled.store(enabled, std::memory_order_relaxed);
}

#if ENABLE(CORE_IPC_SIGNPOSTS)

static bool ipcSignpostsEnabled = false;

void Connection::forceEnableSignposts()
{
    ipcSignpostsEnabled = true;
}

bool Connection::signpostsEnabled()
{
    static bool hasReadPreferences = false;
    if (!hasReadPreferences) [[unlikely]] {
        if (!isInAuxiliaryProcess() && CFPreferencesGetAppBooleanValue(CFSTR("WebKitDebugIPCSignposts"), kCFPreferencesCurrentApplication, nullptr))
            ipcSignpostsEnabled = true;
        hasReadPreferences = true;
    }

    return ipcSignpostsEnabled;
}

static uintptr_t generateSignpostIdentifier()
{
    static std::atomic<uintptr_t> identifier;
    return ++identifier;
}

#endif

Error Connection::sendMessage(UniqueRef<Encoder>&& encoder, OptionSet<SendOption> sendOptions, std::optional<Thread::QOS> qos)
{
#if ENABLE(CORE_IPC_SIGNPOSTS)
    // Signposts can turn in to log message IPCs when emitted from WebContent. Don't emit a signpost
    // for log messages to avoid an infinite number of signposts.
    if (signpostsEnabled() && receiverName(encoder->messageName()) != IPC::ReceiverName::LogStream) [[unlikely]]
        WTFEmitSignpost(generateSignpostIdentifier(), IPCConnection, "sendMessage: %" PUBLIC_LOG_STRING, description(encoder->messageName()).characters());
#endif

    return sendMessageImpl(WTF::move(encoder), sendOptions, qos);
}

Error Connection::sendMessageImpl(UniqueRef<Encoder>&& encoder, OptionSet<SendOption> sendOptions, std::optional<Thread::QOS> qos)
{
    if (!isValid())
        return Error::InvalidConnection;

#if ENABLE(IPC_TESTING_API)
    if (isMainRunLoop()) {
        bool hasDeadObservers = false;
        for (WeakPtr observerWeakPtr : borrow(m_messageObservers)) {
            if (RefPtr observer = observerWeakPtr.get())
                observer->willSendMessage(encoder.get(), sendOptions);
            else
                hasDeadObservers = true;
        }
        if (hasDeadObservers)
            m_messageObservers.removeAllMatching([](auto& observer) { return !observer; });
    }
#endif

    if (isMainRunLoop() && m_inDispatchMessageMarkedToUseFullySynchronousModeForTesting && !encoder->isSyncMessage() && !(encoder->messageReceiverName() == ReceiverName::IPC)) {
        auto [wrappedMessage, syncRequestID] = createSyncMessageEncoder(MessageName::WrappedAsyncMessageForTesting, encoder->destinationID());
        wrappedMessage->setFullySynchronousModeForTesting();
        wrappedMessage->wrapForTesting(WTF::move(encoder));
        DecoderOrError result = sendSyncMessage(syncRequestID, WTF::move(wrappedMessage), Timeout::infinity(), { });
        return result.has_value() ? Error::NoError : result.error();
    }

#if ENABLE(IPC_TESTING_API)
    if (!sendOptions.contains(SendOption::IPCTestingMessage)) {
#endif
        if (sendOptions.contains(SendOption::DispatchMessageEvenWhenWaitingForSyncReply))
            ASSERT(encoder->isAllowedWhenWaitingForSyncReply());
        else if (sendOptions.contains(SendOption::DispatchMessageEvenWhenWaitingForUnboundedSyncReply))
            ASSERT(encoder->isAllowedWhenWaitingForUnboundedSyncReply());
        else if (encoder->messageName() != IPC::MessageName::WebPageProxy_HandleMessage) // HandleMessage is sent with and without DispatchMessageEvenWhenWaitingForSyncReply.
            ASSERT(!encoder->isAllowedWhenWaitingForSyncReply() && !encoder->isAllowedWhenWaitingForUnboundedSyncReply());
#if ENABLE(IPC_TESTING_API)
    }
#endif

    if (sendOptions.contains(SendOption::DispatchMessageEvenWhenWaitingForSyncReply)
        && (!m_onlySendMessagesAsDispatchWhenWaitingForSyncReplyWhenProcessingSuchAMessage
            || m_inDispatchMessageMarkedDispatchWhenWaitingForSyncReplyCount))
        encoder->setShouldDispatchMessageWhenWaitingForSyncReply(ShouldDispatchWhenWaitingForSyncReply::Yes);
    else if (sendOptions.contains(SendOption::DispatchMessageEvenWhenWaitingForUnboundedSyncReply))
        encoder->setShouldDispatchMessageWhenWaitingForSyncReply(ShouldDispatchWhenWaitingForSyncReply::YesDuringUnboundedIPC);

    auto message = platformCreateOutgoingMessage(WTF::move(encoder));
    if (!message)
        return Error::FailedToEncodeMessageArguments;

#if PLATFORM(COCOA)
    OutgoingMessageQueueGrowingLargeReport growingLargeReport;
    auto result = connectionState(m_swiftState).sendMessage(ConnectionStateKey { }, *message, canSendOnCallingThread(qos), growingLargeReport);
    if (result == OutgoingMessageQueueResult::Sent)
        return Error::NoError;
    if (result == OutgoingMessageQueueResult::InvalidConnection)
        return Error::InvalidConnection;
    if (growingLargeReport.callback)
        outgoingMessageQueueIsGrowingLarge(growingLargeReport.outgoingMessagesCount, growingLargeReport.mostCommonName, growingLargeReport.mostCommonCount, growingLargeReport.callback);
    bool shouldDispatchMessageSend = result == OutgoingMessageQueueResult::QueuedFirst;
#else
    bool shouldDispatchMessageSend;
    size_t outgoingMessagesCount;
    bool shouldNotifyOfQueueGrowingLarge;
    Box<OutgoingMessageQueueIsGrowingLargeCallback> outgoingMessageQueueIsGrowingLargeCallback;
    unsigned maxOutgoingMessageNameCount = 0;
    ASCIILiteral maxOutgoingMessageName;
    {
        Locker locker { m_sendLock };
        if (m_receiverIsGone)
            return Error::InvalidConnection;
        shouldDispatchMessageSend = m_outgoingMessages.isEmpty();
        m_outgoingMessages.append(WTF::move(*message));
        outgoingMessagesCount = m_outgoingMessages.size();
        shouldNotifyOfQueueGrowingLarge = m_outgoingMessageQueueIsGrowingLargeCallback && outgoingMessagesCount > largeOutgoingMessageQueueCountThreshold && (MonotonicTime::now() - m_lastOutgoingMessageQueueIsGrowingLargeCallbackCallTime) >= largeOutgoingMessageQueueTimeThreshold;
        if (shouldNotifyOfQueueGrowingLarge) {
            outgoingMessageQueueIsGrowingLargeCallback = m_outgoingMessageQueueIsGrowingLargeCallback;
            HashCountedSet<ASCIILiteral> outgoingMessageNameCounts;
            for (auto& message : m_outgoingMessages) {
                auto name = description(message->messageName());
                auto result = outgoingMessageNameCounts.add(name);
                auto count = result.iterator->value;
                if (count > maxOutgoingMessageNameCount) {
                    maxOutgoingMessageNameCount = count;
                    maxOutgoingMessageName = name;
                }
            }
            m_lastOutgoingMessageQueueIsGrowingLargeCallbackCallTime = MonotonicTime::now();
        }
    }

    if (shouldNotifyOfQueueGrowingLarge) {
#if OS(DARWIN)
        RELEASE_LOG_ERROR(IPC, "Connection::sendMessage(): Too many messages (%zu) in the queue to remote PID: %d (most common: %u %" PUBLIC_LOG_STRING " messages), notifying client", outgoingMessagesCount, remoteProcessID(), maxOutgoingMessageNameCount, maxOutgoingMessageName.characters());
#else
        RELEASE_LOG_ERROR(IPC, "Connection::sendMessage(): Too many messages (%zu) in the queue, notifying client (most common: %u %" PUBLIC_LOG_STRING " messages)", outgoingMessagesCount, maxOutgoingMessageNameCount, maxOutgoingMessageName.characters());
#endif
        (*outgoingMessageQueueIsGrowingLargeCallback)();
    }
#endif

    // It's not clear if calling dispatchWithQOS() will do anything if Connection::sendOutgoingMessages() is already running.
    if (shouldDispatchMessageSend || qos) {
        auto sendOutgoingMessages = [protectedThis = Ref { *this }]() mutable {
            protectedThis->sendOutgoingMessages();
        };

        if (qos)
            m_connectionQueue->dispatchWithQOS(WTF::move(sendOutgoingMessages), *qos);
        else
            m_connectionQueue->dispatch(WTF::move(sendOutgoingMessages));
    }

    return Error::NoError;
}

Error Connection::sendMessageWithAsyncReply(UniqueRef<Encoder>&& encoder, AsyncReplyHandler replyHandler, OptionSet<SendOption> sendOptions, std::optional<Thread::QOS> qos)
{
    ASSERT(messageIsAsyncWithReply(encoder->messageName()));
    ASSERT(replyHandler.replyID);
    ASSERT(replyHandler.completionHandler);
    auto replyID = *replyHandler.replyID;

#if ENABLE(CORE_IPC_SIGNPOSTS)
    if (signpostsEnabled()) [[unlikely]] {
        auto signpostIdentifier = generateSignpostIdentifier();
        WTFBeginSignpost(signpostIdentifier, IPCConnection, "sendMessageWithAsyncReply: %" PUBLIC_LOG_STRING, description(encoder->messageName()).characters());

        replyHandler.completionHandler = CompletionHandler<void(Connection*, Decoder*)>([signpostIdentifier, handler = WTF::move(replyHandler.completionHandler)](Connection* connection, Decoder *decoder) mutable {
            WTFEndSignpost(signpostIdentifier, IPCConnection);
            handler(connection, decoder);
        });
    }
#endif

    addAsyncReplyHandler(WTF::move(replyHandler));

    auto error = sendMessageImpl(WTF::move(encoder), sendOptions, qos);
    if (error == Error::NoError)
        return Error::NoError;

    // replyHandlerToCancel might be already cancelled if invalidate() happened in-between.
    if (auto replyHandlerToCancel = takeAsyncReplyHandler(replyID)) {
        // FIXME: Current contract is that completionHandler is called on the connection run loop.
        // This does not make sense. However, this needs a change that is done later.
        RunLoop::mainSingleton().dispatch([completionHandler = WTF::move(replyHandlerToCancel)]() mutable {
            completionHandler(nullptr, nullptr);
        });
    }
    return error;
}

Error Connection::sendMessageWithAsyncReplyWithDispatcher(UniqueRef<Encoder>&& encoder, AsyncReplyHandlerWithDispatcher&& replyHandler, OptionSet<SendOption> sendOptions, std::optional<Thread::QOS> qos)
{
    ASSERT(messageIsAsyncWithReply(encoder->messageName()));
    ASSERT(replyHandler.replyID);
    ASSERT(replyHandler.completionHandler);
    auto replyID = *replyHandler.replyID;
    addAsyncReplyHandlerWithDispatcher(WTF::move(replyHandler));
    auto error = sendMessage(WTF::move(encoder), sendOptions, qos);
    if (error == Error::NoError)
        return Error::NoError;

    if (auto replyHandlerToCancel = takeAsyncReplyHandlerWithDispatcher(replyID))
        replyHandlerToCancel(nullptr, nullptr);
    return error;
}

Error Connection::sendSyncReply(UniqueRef<Encoder>&& encoder)
{
    return sendMessageImpl(WTF::move(encoder), { });
}

void Connection::sendAsyncReplyCancel(AsyncReplyID replyID)
{
    sendMessageImpl(makeUniqueRef<Encoder>(MessageName::CancelAsyncReply, replyID.toUInt64()), { });
}

Timeout Connection::timeoutRespectingIgnoreTimeoutsForTesting(Timeout timeout) const
{
    return m_ignoreTimeoutsForTesting ? Timeout::infinity() : timeout;
}

// Without a message name, a wait is for any async reply that can dispatch out of order.
static ASCIILiteral waitedForMessageDescription(std::optional<MessageName> messageName)
{
    if (!messageName)
        return "<any async reply that can dispatch out of order>"_s;
    return description(*messageName);
}

auto Connection::waitForAnyAsyncReplyThatCanDispatchOutOfOrder(Timeout timeout) -> DecoderOrError
{
    return waitForMessage(std::nullopt, 0, timeout, { });
}

Error Connection::waitForAnyAsyncReplyAndDispatchImmediately(Timeout timeout)
{
    auto decoderOrError = waitForAnyAsyncReplyThatCanDispatchOutOfOrder(timeout);
    if (!decoderOrError.has_value())
        return decoderOrError.error();

    auto& decoder = decoderOrError.value().get();
    bool isCancel = decoder.messageName() == MessageName::CancelAsyncReply;
    ASSERT(decoder.isAsyncReplyMessage() || isCancel);
    if (!callAsyncReplyHandler(AtomicObjectIdentifier<AsyncReplyIDType>(decoder.destinationID()), this, isCancel ? nullptr : &decoder)) {
        ASSERT_NOT_REACHED();
        return Error::FailedToFindReplyHandler;
    }
    return Error::NoError;
}

auto Connection::waitForMessage(std::optional<MessageName> messageName, uint64_t destinationID, Timeout timeout, OptionSet<WaitForOption> waitForOptions) -> DecoderOrError
{
    if (!isValid())
        return makeUnexpected(Error::InvalidConnection);

#if ENABLE(CORE_IPC_SIGNPOSTS)
    uintptr_t signpostIdentifier = 0;
    if (signpostsEnabled()) [[unlikely]] {
        signpostIdentifier = generateSignpostIdentifier();
        WTFBeginSignpost(signpostIdentifier, IPCConnection, "waitForMessage: %" PUBLIC_LOG_STRING, waitedForMessageDescription(messageName).characters());
    }

    auto endSignpost = makeScopeExit([signpostIdentifier] {
        if (signpostIdentifier) [[unlikely]]
            WTFEndSignpost(signpostIdentifier, IPCConnection);
    });
#endif

    assertIsOnDispatcher();
    Ref protectedThis { *this };

    timeout = timeoutRespectingIgnoreTimeoutsForTesting(timeout);

    Error error = Error::NoError;
    RefPtr message = connectionState(m_swiftState).waitForMessage(ConnectionStateKey { }, this, messageName.value_or(MessageName::Invalid), !messageName, destinationID, deadlineUptimeNanoseconds(timeout), waitForOptions.contains(WaitForOption::InterruptWaitingIfSyncMessageArrives), waitForOptions.contains(WaitForOption::DispatchIncomingSyncMessagesWhileWaiting), error);
    if (message)
        return message.releaseNonNull();

    // We don't support having multiple clients waiting for messages.
    ASSERT(error != Error::MultipleWaitingClients);
    if (error == Error::AttemptingToWaitInsideSyncMessageHandling) [[unlikely]]
        RELEASE_LOG_ERROR(IPC, "Connection::waitForMessage(%" PUBLIC_LOG_STRING "): Exiting immediately, since we're handling a sync message already", waitedForMessageDescription(messageName).characters());
    return makeUnexpected(error);
}

bool Connection::pushPendingSyncRequestID(SyncRequestID syncRequestID)
{
    if (!connectionState(m_swiftState).pushPendingSyncRequestID(ConnectionStateKey { }, syncRequestID.toUInt64()))
        return false;
    ++m_inSendSyncCount;
    return true;
}

void Connection::popPendingSyncRequestID(SyncRequestID syncRequestID)
{
    --m_inSendSyncCount;
    connectionState(m_swiftState).popPendingSyncRequestID(ConnectionStateKey { }, syncRequestID.toUInt64());
}

auto Connection::sendSyncMessage(SyncRequestID syncRequestID, UniqueRef<Encoder>&& encoder, Timeout timeout, OptionSet<SendSyncOption> sendSyncOptions) -> DecoderOrError
{
    if (!isValid()) {
        didFailToSendSyncMessage(Error::InvalidConnection);
        return makeUnexpected(Error::InvalidConnection);
    }
    assertIsOnDispatcher();
    if (!pushPendingSyncRequestID(syncRequestID)) {
        didFailToSendSyncMessage(Error::CantWaitForSyncReplies);
        return makeUnexpected(Error::CantWaitForSyncReplies);
    }

    // First send the message.
    OptionSet<SendOption> sendOptions = IPC::SendOption::DispatchMessageEvenWhenWaitingForSyncReply;
    if (sendSyncOptions.contains(SendSyncOption::ForceDispatchWhenDestinationIsWaitingForUnboundedSyncReply))
        sendOptions = sendOptions | IPC::SendOption::DispatchMessageEvenWhenWaitingForUnboundedSyncReply;

    if (sendSyncOptions.contains(IPC::SendSyncOption::MaintainOrderingWithAsyncMessages))
        encoder->setShouldMaintainOrderingWithAsyncMessages();

    auto messageName = encoder->messageName();

#if ENABLE(CORE_IPC_SIGNPOSTS)
    uintptr_t signpostIdentifier = 0;
    if (signpostsEnabled()) [[unlikely]] {
        signpostIdentifier = generateSignpostIdentifier();
        WTFBeginSignpost(signpostIdentifier, IPCConnection, "sendSyncMessage: %" PUBLIC_LOG_STRING, description(messageName).characters());
    }
#endif

    auto cleanup = makeScopeExit([&] {
#if ENABLE(CORE_IPC_SIGNPOSTS)
        if (signpostIdentifier) [[unlikely]]
            WTFEndSignpost(signpostIdentifier, IPCConnection);
#endif
        popPendingSyncRequestID(syncRequestID);
    });

    // Since sync IPC is blocking the current thread, make sure we use the same priority for the IPC sending thread
    // as the current thread.
    auto sendError = sendMessageImpl(WTF::move(encoder), sendOptions, Thread::currentThreadQOS().value_or(Thread::QOS::Default));
    if (sendError != Error::NoError) {
        didFailToSendSyncMessage(sendError);
        return makeUnexpected(sendError);
    }

    // Then wait for a reply. Waiting for a reply could involve dispatching incoming sync messages, so
    // keep an extra reference to the connection here in case it's invalidated.
    Ref<Connection> protect(*this);
    auto replyOrError = waitForSyncReply(syncRequestID, messageName, timeout, sendSyncOptions);

    if (!replyOrError.has_value()) {
        if (replyOrError.error() == Error::NoError)
            replyOrError = makeUnexpected(Error::Unspecified);
        didFailToSendSyncMessage(replyOrError.error());
    }

    return replyOrError;
}

auto Connection::waitForSyncReply(SyncRequestID syncRequestID, MessageName messageName, Timeout timeout, OptionSet<SendSyncOption>) -> DecoderOrError
{
    timeout = timeoutRespectingIgnoreTimeoutsForTesting(timeout);

    DecoderRefPtr reply;
    switch (connectionState(m_swiftState).waitForSyncReply(ConnectionStateKey { }, this, syncRequestID.toUInt64(), deadlineUptimeNanoseconds(timeout), reply)) {
    case SyncReplyWaitResult::Reply:
        RELEASE_ASSERT(reply);
        return reply.releaseNonNull();
    // The connection was closed.
    case SyncReplyWaitResult::ConnectionClosed:
        return makeUnexpected(Error::InvalidConnection);
    case SyncReplyWaitResult::InvalidConnection:
        RELEASE_LOG_ERROR(IPC, "Connection::waitForSyncReply: Connection no longer valid, id=%" PRIu64, syncRequestID.toUInt64());
        return makeUnexpected(Error::InvalidConnection);
    case SyncReplyWaitResult::Timeout:
        break;
    }

#if OS(DARWIN)
    RELEASE_LOG_ERROR(IPC, "Connection::waitForSyncReply: Timed-out while waiting for reply for %" PUBLIC_LOG_STRING " from process %d, id=%" PRIu64, description(messageName).characters(), remoteProcessID(), syncRequestID.toUInt64());
#else
    RELEASE_LOG_ERROR(IPC, "Connection::waitForSyncReply: Timed-out while waiting for reply for %s, id=%" PRIu64, description(messageName).characters(), syncRequestID.toUInt64());
#endif

    return makeUnexpected(Error::Timeout);
}

void Connection::processIncomingMessage(Decoder& message)
{
    bool isAsyncReplyOrCancel = message.isValid() && (message.isAsyncReplyMessage() || message.messageName() == MessageName::CancelAsyncReply);
    SetForScope callingSwift { connectionCallingSwift, this };
    connectionState(m_swiftState).processIncomingMessage(ConnectionStateKey { }, &message, message.messageReceiverName(), isAsyncReplyOrCancel, m_dispatcherIsMainRunLoop, this);
}

void Connection::dispatchIncomingSyncMessageCallbacks()
{
    Locker locker { m_incomingSyncMessageCallbackLock };

    for (auto& callback : m_incomingSyncMessageCallbacks.values())
        m_incomingSyncMessageCallbackQueue->dispatch(WTF::move(callback));

    m_incomingSyncMessageCallbacks.clear();
}

uint64_t Connection::installIncomingSyncMessageCallback(WTF::Function<void ()>&& callback)
{
    Locker locker { m_incomingSyncMessageCallbackLock };

    m_nextIncomingSyncMessageCallbackID++;

    if (!m_incomingSyncMessageCallbackQueue)
        lazyInitialize(m_incomingSyncMessageCallbackQueue, WorkQueue::create("com.apple.WebKit.IPC.IncomingSyncMessageCallbackQueue"_s));

    m_incomingSyncMessageCallbacks.add(m_nextIncomingSyncMessageCallbackID, WTF::move(callback));

    return m_nextIncomingSyncMessageCallbackID;
}

void Connection::uninstallIncomingSyncMessageCallback(uint64_t callbackID)
{
    Locker locker { m_incomingSyncMessageCallbackLock };
    m_incomingSyncMessageCallbacks.remove(callbackID);
}

void Connection::enableIncomingMessagesThrottling()
{
    // Must be called before open().
    ASSERT(!m_isOpen);
    connectionState(m_swiftState).enableIncomingMessagesThrottling(ConnectionStateKey { });
}

#if ENABLE(IPC_TESTING_API)
void Connection::addMessageObserver(const MessageObserver& observer)
{
    m_messageObservers.append(observer);
}

void Connection::dispatchIncomingMessageForTesting(Ref<Decoder>&& decoder)
{
    m_connectionQueue->dispatch([protectedThis = Ref { *this }, decoder = WTF::move(decoder)]() mutable {
        protectedThis->processIncomingMessage(decoder.get());
    });
}
#endif

void Connection::connectionDidClose()
{
    // The connection is now invalid.
    m_isValid = false;
    platformInvalidate();

    connectionState(m_swiftState).connectionDidClose(ConnectionStateKey { });

    clearOutgoingMessages();

    if (m_didCloseOnConnectionWorkQueueCallback)
        m_didCloseOnConnectionWorkQueueCallback(this);

    dispatchDidCloseAndInvalidate();
}

#if PLATFORM(COCOA)

void Connection::outgoingMessageQueueIsGrowingLarge(size_t outgoingMessagesCount, MessageName mostCommonName, unsigned mostCommonCount, const OutgoingMessageQueueIsGrowingLargeCallbackBox& callback)
{
    RELEASE_LOG_ERROR(IPC, "Connection::sendMessage(): Too many messages (%zu) in the queue to remote PID: %d (most common: %u %" PUBLIC_LOG_STRING " messages), notifying client", outgoingMessagesCount, remoteProcessID(), mostCommonCount, description(mostCommonName).characters());
    (*callback)();
}

bool Connection::canSendOnCallingThread(std::optional<Thread::QOS> qos) const
{
    if (!sendOnCallingThreadEnabled())
        return false;

    // Never send at a lower QoS than the connection queue or the requested one, or from a thread without a QoS class.
    // Lower Thread::QOS values are higher QoS classes.
    auto requiredQOS = std::min(m_connectionQueueQOS, qos.value_or(m_connectionQueueQOS));
    auto currentQOS = Thread::currentThreadQOS();
    return currentQOS && *currentQOS <= requiredQOS;
}

void Connection::sendOutgoingMessages()
{
    assertIsCurrent(m_connectionQueue.get());
    connectionState(m_swiftState).sendOutgoingMessages(ConnectionStateKey { });
}

void Connection::initializeSendSource()
{
    ASSERT(m_isConnected);
    connectionState(m_swiftState).initializeSendSource(ConnectionStateKey { }, this);
}

void Connection::platformInvalidate()
{
    assertIsCurrent(m_connectionQueue.get());
    bool wasConnected = std::exchange(m_isConnected, false);
    connectionState(m_swiftState).platformInvalidate(ConnectionStateKey { }, wasConnected, m_isServer, m_uniqueID.toUInt64());
    m_receivePort = MACH_PORT_NULL;
}

void Connection::setSendPort(mach_port_t port)
{
    connectionState(m_swiftState).setSendPort(ConnectionStateKey { }, port);
}

void Connection::setReceivePort(mach_port_t port)
{
    connectionState(m_swiftState).setReceivePort(ConnectionStateKey { }, port);
}

void Connection::openReceiveSource()
{
    connectionState(m_swiftState).openReceiveSource(ConnectionStateKey { }, this, m_receivePort, m_uniqueID.toUInt64());
}

auto Connection::identifier() const -> Identifier
{
    return Identifier(connectionState(m_swiftState).identifierPort(ConnectionStateKey { }, m_isServer), m_xpcConnection);
}

void Connection::clearOutgoingMessages()
{
    assertIsCurrent(m_connectionQueue.get());
    connectionState(m_swiftState).clearOutgoingMessages(ConnectionStateKey { });
}

#else

void Connection::sendOutgoingMessages()
{
    assertIsCurrent(m_connectionQueue.get());

    Locker locker { m_sendLock };
    while (platformCanSendOutgoingMessages() && !m_outgoingMessages.isEmpty()) {
        // Drops m_sendLock while it sends, so that other threads can queue messages in the meantime.
        auto result = sendFirstOutgoingMessage(locker);
        if (result == PlatformSendResult::ReceiverIsFull)
            break;
        if (result == PlatformSendResult::ReceiverIsGone)
            markReceiverGone();
    }

    m_sendInProgress = platformHasMessageInFlight();
    if (!hasUnsentMessages())
        m_outgoingMessagesEmptyCondition.notifyAll();
}

auto Connection::sendFirstOutgoingMessage(Locker<SendLock>& locker) -> PlatformSendResult
{
    // Only the connection queue sends, so the message can be sent without m_sendLock.
    auto message = m_outgoingMessages.takeFirst();
    m_sendInProgress = true;
    auto result = [&] {
        DropLockForScope unlocker { locker };
        return platformSendOutgoingMessage(message);
    }();
    m_sendInProgress = platformHasMessageInFlight();
    if (result == PlatformSendResult::ReceiverIsFull)
        m_outgoingMessages.prepend(WTF::move(message));
    return result;
}

bool Connection::hasUnsentMessages() const
{
    if (m_sendInProgress)
        return true;
    return !m_outgoingMessages.isEmpty() || m_receiverIsGone;
}

void Connection::markReceiverGone()
{
    // No message can be sent anymore, so drop them all. This releases the send rights that they carry.
    // For example, a queued InitializeConnection message carries the send right to this connection's
    // receive port, and this connection only gets the no-senders notification that closes it once that
    // send right is released.
    m_receiverIsGone = true;
    m_outgoingMessages.clear();
}

void Connection::clearOutgoingMessages()
{
    // Declared before the locker, so that the dropped messages are destroyed after m_sendLock is
    // released. Destroying a message makes syscalls.
    Deque<OutgoingMessage> droppedMessages;
    Locker locker { m_sendLock };
    droppedMessages = std::exchange(m_outgoingMessages, { });
    m_sendInProgress = false;
    m_outgoingMessagesEmptyCondition.notifyAll();
}

#endif // PLATFORM(COCOA)

void Connection::dispatchSyncMessage(Decoder& decoder)
{
    assertIsOnDispatcher();
    ASSERT(decoder.isSyncMessage());

    ++m_inDispatchSyncMessageCount;
    auto decrementSyncMessageCount = makeScopeExit([&] {
        ASSERT(m_inDispatchSyncMessageCount);
        --m_inDispatchSyncMessageCount;
    });

    UniqueRef replyEncoder = makeUniqueRef<Encoder>(MessageName::SyncMessageReply, decoder.syncRequestID().toUInt64());
    if (decoder.messageName() == MessageName::WrappedAsyncMessageForTesting) {
        if (m_fullySynchronousModeIsAllowedForTesting) {
            RefPtr unwrappedDecoder = Decoder::unwrapForTesting(decoder);
            RELEASE_ASSERT(unwrappedDecoder);
            processIncomingMessage(*unwrappedDecoder);
            connectionState(m_swiftState).dispatchSyncStateMessagesWhileWaiting(ConnectionStateKey { });
            sendMessageImpl(WTF::move(replyEncoder), { });
        } else
            decoder.markInvalid();
    } else
        protect(client())->didReceiveSyncMessage(*this, decoder, replyEncoder);

    // If the message was not handled, i.e. replyEncoder was not consumed, reply with cancel
    // message. We do not distinquish between a decode failure and failure to find a
    // destination, as there would be an observable difference when sending malformed message to
    // non-existing id (cancel) and sending malformed message to existing id (decoding error).
    // FIXME: Using potentially moved-from UniquePtr is not nice but at the moment well-defined.
    // In later work, the encoder will be removed altogether.
    std::unique_ptr remainingReplyEncoder = replyEncoder.moveToUniquePtr();
    if (remainingReplyEncoder)
        sendMessageImpl(makeUniqueRef<Encoder>(MessageName::CancelSyncMessageReply, decoder.syncRequestID().toUInt64()), { });
}

size_t Connection::pendingMessageCountForTesting()
{
    // Note: current testing does not need to inspect the sync message state.
    return connectionState(m_swiftState).pendingMessageCount(ConnectionStateKey { });
}

void Connection::dispatchOnReceiveQueueForTesting(Function<void()>&& completionHandler)
{
    m_connectionQueue->dispatch(WTF::move(completionHandler));
}

void Connection::didFailToSendSyncMessage(Error)
{
    if (!m_shouldExitOnSyncMessageSendFailure)
        return;

    exitProcess(0);
}

// FIXME: Move this to ConnectionState.swift when WTF's SerialFunctionDispatcher is a Swift reference type.
void Connection::dispatchClientHop(ClientCall call, MessageName messageName, IndicesOfObjectsFailingDecoding indicesOfObjectsFailingDecoding)
{
    RefPtr dispatcher = m_dispatcher;
    RELEASE_ASSERT(dispatcher);
    switch (call) {
    case ClientCall::DidReceiveInvalidMessage:
        dispatcher->dispatch([protectedThis = Ref { *this }, messageName, indicesOfObjectsFailingDecoding = WTF::move(indicesOfObjectsFailingDecoding)] {
            if (!protectedThis->isValid())
                return;
            protect(protectedThis->client())->didReceiveInvalidMessage(protectedThis, messageName, indicesOfObjectsFailingDecoding);
        });
        return;
    case ClientCall::DidClose:
        dispatcher->dispatch([protectedThis = Ref { *this }] {
            // If the connection has been explicitly invalidated before dispatchConnectionDidClose was called,
            // then the connection client will be nullptr here.
            RefPtr client = protectedThis->m_client;
            if (!client)
                return;
            client->didClose(protectedThis);
            protectedThis->invalidate();
        });
        return;
    case ClientCall::RequestRemoteProcessTermination:
#if PLATFORM(COCOA)
        dispatcher->dispatch([protectedThis = Ref { *this }] {
            RefPtr client = protectedThis->m_client;
            if (!client)
                return;
            client->requestRemoteProcessTermination();
            RELEASE_LOG_FAULT(IPC, "%p - Connection::enqueueIncomingMessage: Over %zu incoming messages have been queued without the main thread processing them, terminating the remote process as it seems to be misbehaving", protectedThis.ptr(), maxPendingIncomingMessagesKillingThreshold);
            connectionState(protectedThis->m_swiftState).clearIncomingMessages(ConnectionStateKey { });
        });
#endif
        return;
    }
}

void Connection::callerDispatchIncomingMessageWork(IncomingMessageWork work)
{
    Connection& connection = caller();
    RefPtr dispatcher = connection.m_dispatcher;
    RELEASE_ASSERT(dispatcher);
    dispatcher->dispatch([protectedThis = Ref { connection }, work] {
        switch (work) {
        case IncomingMessageWork::SyncStateMessages:
            protectedThis->dispatchSyncStateMessages();
            return;
        case IncomingMessageWork::OneIncomingMessage:
            protectedThis->dispatchOneIncomingMessage();
            return;
        case IncomingMessageWork::IncomingMessages:
            protectedThis->dispatchIncomingMessages();
            return;
        }
    });
}

void Connection::dispatchMessage(Decoder& decoder)
{
    assertIsOnDispatcher();
    RefPtr client = m_client.get();
    RELEASE_ASSERT(client);
    if (decoder.isAsyncReplyMessage()) {
        if (!callAsyncReplyHandler(AtomicObjectIdentifier<AsyncReplyIDType>(decoder.destinationID()), this, &decoder)) {
            markCurrentlyDispatchedMessageAsInvalid("Failed to get reply handler for message"_s);
#if ENABLE(IPC_TESTING_API)
            if (m_ignoreInvalidMessageForTesting)
                return;
#endif
            ASSERT_NOT_REACHED();
            return;
        }
        return;
    }

    if (decoder.messageName() == MessageName::CancelAsyncReply) {
        callAsyncReplyHandler(AtomicObjectIdentifier<AsyncReplyIDType>(decoder.destinationID()), this, nullptr);
        return;
    }

#if ENABLE(IPC_TESTING_API)
    if (isMainRunLoop()) {
        bool hasDeadObservers = false;
        for (WeakPtr observerWeakPtr : borrow(m_messageObservers)) {
            if (RefPtr observer = observerWeakPtr.get())
                observer->didReceiveMessage(decoder);
            else
                hasDeadObservers = true;
        }
        if (hasDeadObservers)
            m_messageObservers.removeAllMatching([](auto& observer) { return !observer; });
    }
#endif

    client->didReceiveMessage(*this, decoder);

    if (decoder.isAsyncWithReplyMessage() && !decoder.wasHandled())
        sendAsyncReplyCancel(decoder.asyncReplyID());

#if ENABLE(IPC_TESTING_API)
    // If we haven't registered an error yet, check whether we found one
    // when decoding. It's possible we failed before we reached the message
    // receiver.
    if (!hasErrorString() && decoder.hasErrorString())
        setErrorString(decoder.takeErrorString());
#endif
}

bool Connection::dispatchToReceiver(Decoder& message)
{
    assertIsOnDispatcher();

    MessageDispatchScope dispatchScope { *this };

    messageLog().add(message.messageName());

    if (message.isSyncMessage())
        dispatchSyncMessage(message);
    else
        dispatchMessage(message);

    return dispatchScope.didReceiveInvalidMessage() || !message.isValid();
}

void Connection::clientDidReceiveInvalidMessage(Decoder& message)
{
#if ENABLE(IPC_TESTING_API)
    if (m_ignoreInvalidMessageForTesting)
        return;
#endif
    protect(client())->didReceiveInvalidMessage(*this, message.messageName(), message.indicesOfObjectsFailingDecoding());
}

void Connection::logIncomingMessagesThrottling(size_t totalMessages, size_t messagesToProcess, MessageName firstMessageName)
{
    RELEASE_LOG_ERROR(IPC, "%p - Connection::dispatchIncomingMessages: IPC throttling was triggered (has %zu pending incoming messages, will only process %zu before yielding)", this, totalMessages, messagesToProcess);
    RELEASE_LOG_ERROR(IPC, "%p - Connection::dispatchIncomingMessages: first IPC message in queue is %" PUBLIC_LOG_STRING, this, description(firstMessageName).characters());
}

void Connection::assertIsOnDispatcher()
{
    RELEASE_ASSERT(m_isOpen);
#if !ASSERT_WITH_SECURITY_IMPLICATION_DISABLED
    RefPtr dispatcher = m_dispatcher;
    RELEASE_ASSERT(dispatcher);
    assertIsCurrent(*dispatcher);
#endif
}

Connection& Connection::caller()
{
    RELEASE_ASSERT(connectionCallingSwift);
    return *connectionCallingSwift;
}

void Connection::callerDispatchIncomingSyncMessageCallbacks()
{
    caller().dispatchIncomingSyncMessageCallbacks();
}

bool Connection::callerEnqueueToReceiveQueueLocked(Decoder& message, RefCountedMessageReceiveQueue* queueIfValid, RefCountedMessageReceiveQueue* queue)
{
    auto* receiveQueue = queueIfValid && message.isValid() ? queueIfValid : queue;
    if (!receiveQueue)
        return false;
    receiveQueue->enqueueMessage(caller(), Ref { message });
    return true;
}

void Connection::dispatchOneIncomingMessage()
{
    SetForScope callingSwift { connectionCallingSwift, this };
    connectionState(m_swiftState).dispatchOneIncomingMessage(ConnectionStateKey { }, this);
}

void Connection::dispatchSyncStateMessages()
{
    connectionState(m_swiftState).dispatchSyncStateMessages(ConnectionStateKey { }, this);
}

void Connection::dispatchIncomingMessages()
{
    if (!isValid())
        return;
    SetForScope callingSwift { connectionCallingSwift, this };
    connectionState(m_swiftState).dispatchIncomingMessages(ConnectionStateKey { }, this);
}

void Connection::dispatchMessageFromSyncState(Decoder& message)
{
    SetForScope callingSwift { connectionCallingSwift, this };
    connectionState(m_swiftState).dispatchMessageFromSyncState(ConnectionStateKey { }, this, &message);
}

void Connection::cancelAsyncReplyHandlers()
{
    connectionState(m_swiftState).cancelAsyncReplyHandlers(ConnectionStateKey { });
}

CompletionHandler<void(Connection*, Decoder*)> Connection::takeAsyncReplyHandler(AsyncReplyID replyID)
{
    CompletionHandler<void(Connection*, Decoder*)> handler;
    SetForScope slot { takenAsyncReplyHandlerSlot, &handler };
    takeAsyncReplyHandlerForAdoption(replyID);
    return handler;
}

CompletionHandler<void(Connection*, Decoder*)> Connection::takeAsyncReplyHandlerWithDispatcher(AsyncReplyID replyID)
{
    CompletionHandler<void(Connection*, Decoder*)> handler;
    SetForScope slot { takenAsyncReplyHandlerSlot, &handler };
    takeAsyncReplyHandlerWithDispatcherForAdoption(replyID);
    return handler;
}

void Connection::adoptTakenAsyncReplyHandler(AsyncReplyHandlerBox& handler)
{
    RELEASE_ASSERT(takenAsyncReplyHandlerSlot);
    // The wrapped handler checks its own thread, so the wrapper can run on any thread.
    *takenAsyncReplyHandlerSlot = { [handler = Ref { handler }](Connection* connection, Decoder* decoder) {
        handler.get()(connection, decoder);
    }, CompletionHandlerCallThread::AnyThread };
}

#if !USE(UNIX_DOMAIN_SOCKETS) && !OS(DARWIN) && !OS(WINDOWS)
std::optional<Connection::ConnectionIdentifierPair> Connection::createConnectionIdentifierPair()
{
    notImplemented();
    return std::nullopt;
}
#endif

ASCIILiteral errorAsString(Error error)
{
    switch (error) {
    case Error::NoError: return "NoError"_s;
    case Error::InvalidConnection: return "InvalidConnection"_s;
    case Error::NoConnectionForIdentifier: return "NoConnectionForIdentifier"_s;
    case Error::NoMessageSenderConnection: return "NoMessageSenderConnection"_s;
    case Error::Timeout: return "Timeout"_s;
    case Error::Unspecified: return "Unspecified"_s;
    case Error::MultipleWaitingClients: return "MultipleWaitingClients"_s;
    case Error::AttemptingToWaitOnClosedConnection: return "AttemptingToWaitOnClosedConnection"_s;
    case Error::WaitingOnAlreadyDispatchedMessage: return "WaitingOnAlreadyDispatchedMessage"_s;
    case Error::AttemptingToWaitInsideSyncMessageHandling: return "AttemptingToWaitInsideSyncMessageHandling"_s;
    case Error::SyncMessageInterruptedWait: return "SyncMessageInterruptedWait"_s;
    case Error::SyncMessageCancelled: return "SyncMessageCancelled"_s;
    case Error::AsyncReplyCancelled: return "AsyncReplyCancelled"_s;
    case Error::CantWaitForSyncReplies: return "CantWaitForSyncReplies"_s;
    case Error::FailedToEncodeMessageArguments: return "FailedToEncodeMessageArguments"_s;
    case Error::FailedToDecodeReplyArguments: return "FailedToDecodeReplyArguments"_s;
    case Error::FailedToFindReplyHandler: return "FailedToFindReplyHandler"_s;
    case Error::FailedToAcquireBufferSpan: return "FailedToAcquireBufferSpan"_s;
    case Error::FailedToAcquireReplyBufferSpan: return "FailedToAcquireReplyBufferSpan"_s;
    case Error::StreamConnectionEncodingError: return "StreamConnectionEncodingError"_s;
    }

    return ""_s;
}

static bool s_shouldCrashOnMessageCheckFailure { false };

bool Connection::shouldCrashOnMessageCheckFailure()
{
    return s_shouldCrashOnMessageCheckFailure;
}

void Connection::setShouldCrashOnMessageCheckFailure(bool shouldCrash)
{
    s_shouldCrashOnMessageCheckFailure = shouldCrash;
}

void Connection::logFailedMessageCheck(const String& reason, const String& function, const String& file, unsigned line)
{
    RELEASE_LOG_FAULT_WITH_PAYLOAD(IPC, "%s %u: Invalid message dispatched %s: %s", makeUTF8CString(file), line, makeUTF8CString(function), makeUTF8CString(reason));
    CRASH_IF_TESTING
}

} // namespace IPC

#if ENABLE(SWIFT_BASE_CLASS_ANNOTATIONS)
// Workaround for rdar://188816334
template void WTF::ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<IPC::Connection, WTF::DestructionThread::MainRunLoop>::operator delete(void*);
#endif
