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

#include "IPCSemaphore.h"
#include "StreamServerConnection.h"
#include <atomic>
#include <wtf/Deque.h>
#include <wtf/FunctionDispatcher.h>
#include <wtf/RefCountable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/Threading.h>
#include <wtf/Vector.h>

namespace IPC {

// Sendable for Swift, which calls only the public members not marked unavailable, each of which may be called on any
// thread. Its state is in StreamConnectionWorkQueueLock. Swift gets onto a work queue through the owner of its
// receiver (SwiftReceiverOwner::scheduleWork()).
class WTF_CAPABILITY("is current") SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT SWIFT_UNCHECKED_SENDABLE SWIFT_PRIVATE_FILEID("WebKitPlatform/StreamConnectionWorkQueue.swift") StreamConnectionWorkQueue final : public SerialFunctionDispatcher {
public:
    using WorkItem = WTF::Function<void()>;
    // FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so it names this MoveOnlyArgument through an alias.
    using WorkItemArgument = WTF::MoveOnlyArgument<WorkItem>;

    static Ref<StreamConnectionWorkQueue> create(ASCIILiteral name) __attribute__((availability(swift, unavailable)))
    {
        return adoptRef(*new StreamConnectionWorkQueue(name));
    }

    StreamConnectionWorkQueue(ASCIILiteral) __attribute__((availability(swift, unavailable)));
    ~StreamConnectionWorkQueue();
    // FIXME: Remove stopAndWaitForCompletion and dispatch, which forward to Swift, when WTF::Function<void()>&& imports into Swift as a parameter.
    // Runs all the work dispatched before the work queue stops, including the work dispatched while it is
    // stopping, then the cleanup function. The work dispatched once the cleanup function runs is dropped.
    // Neither on the processing thread, nor while another call waits.
    void stopAndWaitForCompletion(NOESCAPE WTF::Function<void()>&& cleanupFunction = nullptr) __attribute__((availability(swift, unavailable))) { stopAndWait(WTF::move(cleanupFunction)); }
    void wakeUp();
    Semaphore& wakeUpSemaphore() LIFETIME_BOUND __attribute__((availability(swift, unavailable))) { return m_wakeUpSemaphore; }

    // SerialFunctionDispatcher
    void dispatch(WTF::Function<void()>&& function) final __attribute__((availability(swift, unavailable))) { dispatchWorkItem(WTF::move(function)); }
    bool isCurrent() const final;

#ifdef __swift__
    // FIXME: rdar://165684636 means we have to define these at this level of the type hierarchy.
    SWIFT_UNSAFE void ref() const { SerialFunctionDispatcher::ref(); }
    SWIFT_UNSAFE void deref() const { SerialFunctionDispatcher::deref(); }
#endif

private:
    friend class StreamServerConnection;

    // Implemented in Swift. StreamServerConnection's open() and invalidate() add and remove it.
    SWIFT_UNSAFE void addStreamConnection(StreamServerConnection&);
    void removeStreamConnection(StreamServerConnection&);
    void dispatchWorkItem(WorkItemArgument);
    void stopAndWait(WorkItemArgument cleanupFunction);
    static void eraseState(uint64_t identityForSwift);

    // Called by StreamConnectionWorkQueue.swift with StreamConnectionWorkQueueLock held.
    Ref<Thread> createProcessingThread();
    // Implemented in Swift: the processing thread's body, which only createProcessingThread() calls.
    SWIFT_UNSAFE void runProcessingThread();
    // FIXME: Move waitForWakeUp, shouldQuit and setShouldQuit to StreamConnectionWorkQueue.swift when Swift imports Semaphore and std::atomic<bool> members.
    // Called by StreamConnectionWorkQueue.swift.
    void waitForWakeUp() { m_wakeUpSemaphore.wait(); }
    // m_shouldQuit is read without the lock, on the processing thread, once per pass.
    bool shouldQuit() const { return m_shouldQuit; }
    void setShouldQuit() { m_shouldQuit = true; }
    // FIXME: Remove identityForSwift and nextIdentityForSwift when each work queue holds its own state, not
    // StreamConnectionWorkQueueLock, and StreamServerConnection does not take its identity from nextIdentityForSwift.
    // The key of this work queue's entry in StreamConnectionWorkQueueLock: a number no other work queue has had.
    uint64_t identityForSwift() const { return m_identityForSwift; }
    static uint64_t nextIdentityForSwift();

    // Not for Swift: StreamConnectionWorkQueue.swift reaches them through the members above.
    ASCIILiteral m_name __attribute__((availability(swift, unavailable)));

    Semaphore m_wakeUpSemaphore __attribute__((availability(swift, unavailable)));
    std::atomic<bool> m_shouldQuit __attribute__((availability(swift, unavailable))) { false };
    const uint64_t m_identityForSwift __attribute__((availability(swift, unavailable))) { nextIdentityForSwift() };
};

}
