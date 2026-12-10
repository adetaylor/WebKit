/*
 * Copyright (C) 2012-2025 Apple Inc. All rights reserved.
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
#include "MessageReceiveQueue.h"
#include "WorkQueueMessageReceiver.h"
#include <WebCore/ScriptExecutionContext.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/WeakRef.h>

namespace IPC {

class FunctionDispatcherQueue final : public RefCountedMessageReceiveQueue {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(FunctionDispatcherQueue);
public:
    static Ref<FunctionDispatcherQueue> create(FunctionDispatcher& dispatcher, MessageReceiver& receiver)
    {
        return adoptRef(*new FunctionDispatcherQueue(dispatcher, receiver));
    }
    ~FunctionDispatcherQueue() final = default;

    void enqueueMessage(Connection& connection, Ref<Decoder>&& message) final
    {
        m_dispatcher.dispatch([connection = protect(connection), message = WTF::move(message), receiver = protect(m_receiver.get())]() mutable {
            connection->dispatchMessageReceiverMessage(receiver.get(), WTF::move(message));
        });
    }
private:
    FunctionDispatcherQueue(FunctionDispatcher& dispatcher, MessageReceiver& receiver)
        : m_dispatcher(dispatcher)
        , m_receiver(receiver, EnableWeakPtrThreadingAssertions::No) // FIXME: Re-enable threading assertions when possible.
    {
    }

    FunctionDispatcher& m_dispatcher;
    WeakRef<MessageReceiver> m_receiver;
};

class WorkQueueMessageReceiverQueue final : public RefCountedMessageReceiveQueue {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(WorkQueueMessageReceiverQueue);
public:
    static Ref<WorkQueueMessageReceiverQueue> create(WorkQueue& queue, WorkQueueMessageReceiverBase& receiver)
    {
        return adoptRef(*new WorkQueueMessageReceiverQueue(queue, receiver));
    }
    ~WorkQueueMessageReceiverQueue() final = default;

    void enqueueMessage(Connection& connection, Ref<Decoder>&& message) final
    {
        m_queue->dispatch([connection = protect(connection), message = WTF::move(message), receiver = m_receiver]() mutable {
            connection->dispatchMessageReceiverMessage(receiver.get(), WTF::move(message));
        });
    }
private:
    WorkQueueMessageReceiverQueue(WorkQueue& queue, WorkQueueMessageReceiverBase& receiver)
        : m_queue(queue)
        , m_receiver(receiver)
    {
    }

    const Ref<WorkQueue> m_queue;
    const Ref<WorkQueueMessageReceiverBase> m_receiver;
};

class ScriptExecutionContextQueue final : public RefCountedMessageReceiveQueue {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(ScriptExecutionContextQueue);
public:
    static Ref<ScriptExecutionContextQueue> create(WebCore::ScriptExecutionContextIdentifier contextIdentifier, ThreadSafeMessageReceiver& receiver)
    {
        return adoptRef(*new ScriptExecutionContextQueue(contextIdentifier, receiver));
    }
    ~ScriptExecutionContextQueue() final = default;

    void enqueueMessage(Connection& connection, Ref<Decoder>&& message) final
    {
        WebCore::ScriptExecutionContext::postTaskTo(m_contextIdentifier, [connection = protect(connection), message = WTF::move(message), receiver = m_receiver](WebCore::ScriptExecutionContext&) mutable {
            if (RefPtr protectedReceiver = receiver)
                connection->dispatchMessageReceiverMessage(*protectedReceiver, WTF::move(message));
        });
    }

private:
    ScriptExecutionContextQueue(WebCore::ScriptExecutionContextIdentifier contextIdentifier, ThreadSafeMessageReceiver& receiver)
        : m_contextIdentifier(contextIdentifier)
        , m_receiver(receiver)
    {
    }

    const WebCore::ScriptExecutionContextIdentifier m_contextIdentifier;
    const ThreadSafeWeakPtr<ThreadSafeMessageReceiver> m_receiver;
};

// FIXME: Remove MessageReceiveQueueForwarder when ConnectionState.swift holds a MessageReceiveQueue registered by reference.
class MessageReceiveQueueForwarder final : public RefCountedMessageReceiveQueue {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(MessageReceiveQueueForwarder);
public:
    static Ref<MessageReceiveQueueForwarder> create(MessageReceiveQueue& queue) { return adoptRef(*new MessageReceiveQueueForwarder(queue)); }

    void enqueueMessage(Connection& connection, Ref<Decoder>&& message) final { m_queue.enqueueMessage(connection, WTF::move(message)); }
private:
    explicit MessageReceiveQueueForwarder(MessageReceiveQueue& queue)
        : m_queue(queue)
    {
    }

    MessageReceiveQueue& m_queue;
};

} // namespace IPC
