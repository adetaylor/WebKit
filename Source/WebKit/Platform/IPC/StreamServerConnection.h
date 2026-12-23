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

#include "Connection.h"
#include "Decoder.h"
#include "Encoder.h"
#include "IPCEvent.h"
#include "MessageNames.h"
#include "StreamMessageReceiver.h"
#include "StreamServerConnectionBuffer.h"
#include <wtf/Deque.h>
#include <wtf/Lock.h>
#include <wtf/SwiftBridging.h>

namespace IPC {

class StreamConnectionWorkQueue;

struct StreamServerConnectionHandle {
    WTF_MAKE_NONCOPYABLE(StreamServerConnectionHandle);
    StreamServerConnectionHandle(Connection::Handle&& connection, StreamConnectionBuffer::Handle&& bufferHandle, Signal&& clientWaitSignal)
        : outOfStreamConnection(WTF::move(connection))
        , buffer(WTF::move(bufferHandle))
        , clientWaitSignal(WTF::move(clientWaitSignal))
    { }
    StreamServerConnectionHandle(StreamServerConnectionHandle&&) = default;
    StreamServerConnectionHandle& operator=(StreamServerConnectionHandle&&) = default;

    Connection::Handle outOfStreamConnection;
    StreamConnectionBuffer::Handle buffer;
    // Signals the client's clientWait Event to release it from ring buffer backpressure. The client
    // creates the pair so that the wait is interrupted if this process dies and no senders remain.
    Signal clientWaitSignal;
};

struct StreamServerConnectionParameters {
#if ENABLE(IPC_TESTING_API)
    bool ignoreInvalidMessageForTesting { false };
#endif
};

class StreamServerConnectionClient : public StreamMessageReceiver, public CanMakeThreadSafeCheckedPtr<StreamServerConnectionClient> {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(StreamServerConnectionClient);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(StreamServerConnectionClient);
public:
    virtual void didReceiveInvalidMessage(StreamServerConnection&, MessageName, const Vector<uint32_t>& indicesOfObjectsFailingDecoding) = 0;
    virtual void didRunOutOfMessages() { }

protected:
    virtual ~StreamServerConnectionClient() = default;
};

// StreamServerConnection represents the connection between stream client and server, as used by the server.
//
// StreamServerConnection:
//  * Holds the messages towards the server.
//  * Sends the replies back to the client via the stream or normal Connection fallback.
//
// Receiver template contract:
//   void didReceiveStreamMessage(StreamServerConnection&, Decoder&);
//
// The StreamServerConnection does not trust the StreamClientConnection.
class SWIFT_PRIVATE_FILEID("WebKitPlatform/StreamServerConnection.swift") StreamServerConnection final : public ThreadSafeRefCounted<StreamServerConnection>, private MessageReceiveQueue, private Connection::Client {
    WTF_MAKE_NONCOPYABLE(StreamServerConnection);
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(StreamServerConnection);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(StreamServerConnection);
public:
    using AsyncReplyID = Connection::AsyncReplyID;
    using Handle = StreamServerConnectionHandle;
    using Client = StreamServerConnectionClient;

    static RefPtr<StreamServerConnection> tryCreate(Handle&&, const StreamServerConnectionParameters&);
    ~StreamServerConnection() final;

    SWIFT_UNSAFE void ref() const final { ThreadSafeRefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { ThreadSafeRefCounted::deref(); }

    void startReceivingMessages(StreamMessageReceiver&, ReceiverName, uint64_t destinationID);
    // Stops the message receipt. Note: already received messages might still be delivered.
    void stopReceivingMessages(ReceiverName, uint64_t destinationID);
    // As startReceivingMessages() and stopReceivingMessages(), for a destination that a message names, which may already
    // have a receiver, or have none: false then.
    bool tryStartReceivingMessages(StreamMessageReceiver&, ReceiverName, uint64_t destinationID);
    bool tryStopReceivingMessages(ReceiverName, uint64_t destinationID);

    Connection& connection() LIFETIME_BOUND { return m_connection; }
    bool isCurrentWorkQueue() const;
    // FIXME: Remove identityForSwift when each connection holds its own state, not StreamServerReceiversLock, and
    // StreamConnectionWorkQueue.swift does not compare its connections by it.
    // The key of this connection in the Swift tables: a number no other connection has had.
    uint64_t identityForSwift() const { return m_identityForSwift; }

    enum DispatchResult : bool {
        HasNoMessages,
        HasMoreMessages
    };
    NODELETE void markCurrentlyDispatchedMessageAsInvalid(ASCIILiteral error);
    NODELETE void markCurrentlyDispatchedMessageAsInvalid(const String&);
    // Runs the receivers on the calling thread: only the processing thread of the work queue this connection was
    // opened with calls it, from StreamConnectionWorkQueue.swift's processStreams().
    SWIFT_UNSAFE DispatchResult dispatchStreamMessages(size_t messageLimit);

    // Called from a stream message handler. True if the handler can defer the message, i.e. the message is
    // an asynchronous message without a reply or attachments.
    bool canCurrentlyDispatchedMessageWait() const { return m_canCurrentlyDispatchedMessageWait; }
    // Called from a stream message handler that cannot handle the message yet, for example because it waits
    // for an object that another connection produces. The message stays in the stream and holds back the
    // messages after it. The work queue dispatches it again when woken up, so the handler must arrange that,
    // and must not have done anything with the message. Only when canCurrentlyDispatchedMessageWait().
    void markCurrentlyDispatchedMessageAsDeferred();
    // The work queue that dispatches the messages of this connection. Null until open().
    StreamConnectionWorkQueue* workQueue() const LIFETIME_BOUND_EXCEPT_IN_SWIFT { return m_workQueue.get(); }

    SWIFT_UNSAFE void open(Client&, StreamConnectionWorkQueue&);
    SWIFT_UNSAFE void invalidate();
    template<typename T> Error send(T&& message, const ObjectIdentifierGenericBase& destinationID);

    template<typename T, typename... Arguments>
    void sendSyncReply(Connection::SyncRequestID, Arguments&&...);

#if ENABLE(IPC_TESTING_API)
    void setIgnoreInvalidMessageForTesting() { m_connection->setIgnoreInvalidMessageForTesting(); }
    bool ignoreInvalidMessageForTesting() const { return m_connection->ignoreInvalidMessageForTesting(); }
#endif

    template<typename T, typename... Arguments>
    void sendAsyncReply(AsyncReplyID, Arguments&&...);

private:
    StreamServerConnection(Ref<Connection>, StreamServerConnectionBuffer&&, Signal&& clientWaitSignal);

    // Implemented in Swift, under StreamServerReceiversLock.
    StreamMessageReceiver* WTF_NULLABLE lookUpReceiver(uint8_t receiverName, uint64_t destinationID) SWIFT_RETURNS_RETAINED;
    bool hasNoReceivers();
    void invalidateReceivers();
    static void eraseReceivers(uint64_t identityForSwift);
    // FIXME: Move incrementReceiversGeneration and receiversGeneration to StreamServerConnection.swift when Swift imports std::atomic<unsigned> members.
    // m_receiversGeneration changes only under StreamServerReceiversLock.
    void incrementReceiversGeneration() { m_receiversGeneration.fetch_add(1, std::memory_order_relaxed); }
    unsigned receiversGeneration() const { return m_receiversGeneration.load(std::memory_order_relaxed); }

    // MessageReceiveQueue
    void enqueueMessage(Connection&, Ref<Decoder>&&) final;

    // Connection::Client
    void didReceiveMessage(Connection&, Decoder&) final;
    void didReceiveSyncMessage(Connection&, Decoder&, UniqueRef<Encoder>&) final;
    void didClose(Connection&) final;
    void didReceiveInvalidMessage(Connection&, MessageName, const Vector<uint32_t>& indicesOfObjectsFailingDecoding) final;

    // Not for Swift: these run on the work queue's processing thread or need a lock.
    bool processSetStreamDestinationID(Decoder&, RefPtr<StreamMessageReceiver>& currentReceiver) __attribute__((availability(swift, unavailable)));
    enum class ProcessResult : uint8_t { Processed, Deferred, Invalid };
    ProcessResult processStreamMessage(Decoder&, StreamMessageReceiver&) __attribute__((availability(swift, unavailable)));
    ProcessResult processOutOfStreamMessage(Decoder&) __attribute__((availability(swift, unavailable)));
    ProcessResult dispatchDeferrableStreamMessage(Decoder&, StreamMessageReceiver&) __attribute__((availability(swift, unavailable)));
    bool dispatchStreamMessage(Decoder&, StreamMessageReceiver&) __attribute__((availability(swift, unavailable)));
    void dispatchDidReceiveInvalidMessage(Decoder&) __attribute__((availability(swift, unavailable)));
    // If an async-reply message was not handled (no receiver, or the receiver did not take ownership
    // of the reply handler), tell the sender to cancel its pending reply handler over the underlying
    // connection so it is not orphaned.
    void sendAsyncReplyCancelIfNeeded(const Decoder&) __attribute__((availability(swift, unavailable)));

    using WakeUpClient = StreamServerConnectionBuffer::WakeUpClient;
    const Ref<IPC::Connection> m_connection __attribute__((availability(swift, unavailable)));
    RefPtr<StreamConnectionWorkQueue> m_workQueue __attribute__((availability(swift, unavailable)));
    CheckedPtr<Client> m_client __attribute__((availability(swift, unavailable)));
    StreamServerConnectionBuffer m_buffer __attribute__((availability(swift, unavailable)));

    Lock m_outOfStreamMessagesLock __attribute__((availability(swift, unavailable)));
    Deque<Ref<Decoder>> m_outOfStreamMessages WTF_GUARDED_BY_LOCK(m_outOfStreamMessagesLock) __attribute__((availability(swift, unavailable)));

    std::unique_ptr<IPC::Encoder> m_syncReplyToDispatch __attribute__((availability(swift, unavailable)));
    // Changed, under StreamServerReceiversLock, whenever a receiver stops receiving messages, so that dispatch
    // can tell whether a receiver it looked up earlier may have stopped.
    std::atomic<unsigned> m_receiversGeneration __attribute__((availability(swift, unavailable))) { 0 };
    const uint64_t m_identityForSwift __attribute__((availability(swift, unavailable)));
    uint64_t m_currentDestinationID __attribute__((availability(swift, unavailable))) { 0 };
    // Signalled to release the client from ring buffer backpressure.
    Signal m_clientWaitSignal __attribute__((availability(swift, unavailable)));
    bool m_isProcessingStreamMessage __attribute__((availability(swift, unavailable))) { false };
    bool m_canCurrentlyDispatchedMessageWait { false };
    bool m_isCurrentlyDispatchedMessageDeferred { false };
    bool m_didReceiveInvalidMessage { false };
#if ASSERT_ENABLED
    bool m_isDispatchingMessage { false };
#endif
    friend class SwiftReplyEncoder;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(refStreamServerConnection, derefStreamServerConnection);

template<typename T>
Error StreamServerConnection::send(T&& message, const ObjectIdentifierGenericBase& destinationID)
{
    return m_connection->send(std::forward<T>(message), destinationID);
}

template<typename T, typename... Arguments>
void StreamServerConnection::sendSyncReply(Connection::SyncRequestID syncRequestID, Arguments&&... arguments)
{
    if constexpr(T::isReplyStreamEncodable) {
        if (m_isProcessingStreamMessage) {
            auto span = m_buffer.acquireAll();
            {
                StreamConnectionEncoder messageEncoder { MessageName::SyncMessageReply, span };
                if ((messageEncoder << ... << arguments))
                    return;
            }
            StreamConnectionEncoder outOfStreamEncoder { MessageName::ProcessOutOfStreamMessage, span };
        }
    }
    auto encoder = makeUniqueRef<Encoder>(MessageName::SyncMessageReply, syncRequestID.toUInt64());
    (encoder.get() << ... << std::forward<Arguments>(arguments));
    if (m_isProcessingStreamMessage) {
        // Send sync reply only after releasing the buffer. Otherwise client might receive the message before server
        // releases the buffer. Client would the send a new message, and release would happen only after.
        m_syncReplyToDispatch = encoder.moveToUniquePtr();
    } else {
        // Asynchronously replying from the current thread is supported. Note: This is not thread safe,
        // as any other thread might execute before the buffer release.
        m_connection->sendSyncReply(WTF::move(encoder));
    }
}

template<typename T, typename... Arguments>
void StreamServerConnection::sendAsyncReply(AsyncReplyID asyncReplyID, Arguments&&... arguments)
{
    m_connection->sendAsyncReply<T>(asyncReplyID, std::forward<Arguments>(arguments)...);
}

inline void markCurrentlyDispatchedMessageAsInvalid(StreamServerConnection& connection, ASCIILiteral error)
{
    connection.markCurrentlyDispatchedMessageAsInvalid(error);
}

inline void markCurrentlyDispatchedMessageAsInvalid(const RefPtr<StreamServerConnection>& connection, ASCIILiteral error)
{
    if (connection)
        connection->markCurrentlyDispatchedMessageAsInvalid(error);
}

// tryStartReceivingMessages() for a Swift receiver's message forwarder, which Swift can't pass as the
// StreamMessageReceiver it is: a template so that Swift can pass the Ref to the forwarder that it holds.
template<typename ForwarderRef>
bool tryStartReceivingSwiftMessages(StreamServerConnection& connection, const ForwarderRef& forwarder, ReceiverName receiverName, uint64_t destinationID)
{
    return connection.tryStartReceivingMessages(forwarder.get(), receiverName, destinationID);
}

}

#if !ENABLE(SWIFT_BASE_CLASS_ANNOTATIONS)
inline void refStreamServerConnection(IPC::StreamServerConnection* obj)
{
    obj->ref();
}

inline void derefStreamServerConnection(IPC::StreamServerConnection* obj)
{
    obj->deref();
}
#endif
