// Copyright (C) 2010-2016 Apple Inc. All rights reserved.
// Copyright (C) 2010-2018 Apple Inc. All rights reserved.
// Copyright (C) 2010 Nokia Corporation and/or its subsidiary(-ies)
// Portions Copyright (c) 2010 Motorola Mobility, Inc. All rights reserved.
// Copyright (C) 2017 Sony Interactive Entertainment Inc.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

import Synchronization
import WebKit_Platform_IPC

// What processIncomingMessage decided for the message with its locks held, acted on once both are released.
private enum IncomingMessageAction: Sendable {
    // Nothing more to do here; the outcome goes to the C++ caller.
    case finish(IPC.IncomingMessageOutcome)
    // A sync reply, for its pending sync request.
    case processSyncReply
    // Queued, or for no one: dispatch the work for the main run loop, if any.
    case dispatch(mainRunLoopWork: IPC.IncomingMessageWork?)
    // Taken by the waiter, or queued while it waits: wake it, then dispatch the work for the main run loop, if any.
    case wakeAndDispatch(waiter: SharedMachSemaphore, mainRunLoopWork: IPC.IncomingMessageWork?)

    @inline(always)
    init(waking waiter: SharedMachSemaphore?, mainRunLoopWork: IPC.IncomingMessageWork?) {
        if let waiter {
            self = .wakeAndDispatch(waiter: waiter, mainRunLoopWork: mainRunLoopWork)
        } else {
            self = .dispatch(mainRunLoopWork: mainRunLoopWork)
        }
    }
}

// What processIncomingMessage needs to know of its connection, which does not change once the connection is open.
private struct ReceivingConnection {
    let dispatcherIsMainRunLoop: Bool
    let isIncomingMessagesThrottlingEnabled: Bool
}

// What processIncomingMessage needs to know of a received message that no receive queue took.
private struct IncomingMessageTraits {
    let isSyncMessage: Bool
    let isSyncReply: Bool
    let hasValidAsyncReplyDestination: Bool
    let isDisallowedWhileWaitingForSyncReply: Bool
    let dispatchWhenWaitingForSyncReply: IPC.ShouldDispatchWhenWaitingForSyncReply
    let maintainsOrderingWithAsyncMessages: Bool

    init?(_ header: IPC.DecoderHeader, _ message: borrowing IPC.ReceivedDecoder) {
        guard unsafe message.isValid() else { // U5(incoming messages lock): held by incomingMessageAction, the only caller, before the message is queued, so its ReceivedDecoder is the decoder's one owner
            return nil
        }
        let name = header.messageName
        isSyncMessage = IPC.messageIsSync(name)
        isSyncReply = name == .SyncMessageReply || name == .CancelSyncMessageReply
        hasValidAsyncReplyDestination = header.destinationIsValidIdentifier
        dispatchWhenWaitingForSyncReply = header.shouldDispatchMessageWhenWaitingForSyncReply
        maintainsOrderingWithAsyncMessages = header.shouldMaintainOrderingWithAsyncMessages
        isDisallowedWhileWaitingForSyncReply =
            (dispatchWhenWaitingForSyncReply == .YesDuringUnboundedIPC && !IPC.messageAllowedWhenWaitingForUnboundedSyncReply(name))
            || (dispatchWhenWaitingForSyncReply == .Yes && !message.isAllowedWhenWaitingForSyncReply())
    }
}

// What waitForMessage's search of the incoming messages found.
private enum IncomingMessageSearch: Sendable {
    // The waited-for message was queued, and is taken.
    case found
    case notFound(hasSyncMessage: Bool, syncState: SyncMessageState?)
}

private enum WaitForMessageStart: Sendable {
    case found
    case wait(SharedMachSemaphore, SyncMessageState)
    case failed(IPC.Error)
}

private enum WaitForMessageStep: Sendable {
    case found
    case wait
    case failed(IPC.Error)
}

private enum SyncReplyStep: Sendable {
    case reply(UInt64?)
    case wait
    case closed
}

// What the dispatcher's thread did with a message, with the incoming messages lock held: dispatchMessageLocked runs
// on the message it takes, unless the caller must reschedule first.
private enum LockedDispatchStep: Sendable {
    // No message was queued.
    case empty
    // Taken; dispatchMessageLocked runs on it after the caller reschedules.
    case taken
    // Taken, and given to a receive queue or dropped because the connection has no SyncMessageState.
    case handled
    // Taken, for the dispatcher to dispatch once the lock is released.
    case dispatch
}

// Without a name, the wait is for any async reply, or reply cancel, whose handler can dispatch out of order:
// `canDispatchOutOfOrder` looks the handler of a destination up, with the incoming messages lock held.
private func isWaitedForMessage(
    _ name: IPC.MessageName?,
    _ destinationID: UInt64,
    _ header: IPC.DecoderHeader,
    canDispatchOutOfOrder: (UInt64) -> Bool
) -> Bool {
    guard let name else {
        return isAsyncReplyThatCanDispatchOutOfOrder(header, canDispatchOutOfOrder)
    }
    guard header.destinationID == destinationID else {
        return false
    }
    if header.messageName == name {
        return true
    }
    return header.messageName == .CancelAsyncReply && IPC.messageIsReplyToAsyncWithReply(name)
}

private func isAsyncReplyThatCanDispatchOutOfOrder(
    _ header: IPC.DecoderHeader,
    _ canDispatchOutOfOrder: (UInt64) -> Bool
) -> Bool {
    guard IPC.messageIsReplyToAsyncWithReply(header.messageName) || header.messageName == .CancelAsyncReply else {
        return false
    }
    guard header.destinationIsValidIdentifier else {
        return false
    }
    return canDispatchOutOfOrder(header.destinationID)
}

/// A waitForMessage in progress.
struct ActiveWait: Sendable {
    /// Nil for any async reply that can dispatch out of order.
    let messageName: IPC.MessageName?
    let destinationID: UInt64
    let interruptsIfSyncMessageArrives: Bool
    let dispatchesIncomingSyncMessagesWhileWaiting: Bool
    var interrupted = false
}

/// The state behind the connection's wait-for-message lock; WaitForMessageLock names the threads that reach it.
///
/// The slot's decoder moves only by swap. The semaphore is kept until the connection is destroyed.
struct WaitForMessageState: ~Copyable {
    var active: ActiveWait?
    var shouldWaitForMessages = true
    var semaphore: SharedMachSemaphore?
    private var slot = IPC.ReceivedDecoder()

    init() {
    }

    var hasMessage: Bool { !slot.isNull() }

    /// Fills the empty slot from `decoder`, leaving it null.
    mutating func fill(from decoder: inout IPC.ReceivedDecoder) {
        precondition(active != nil && slot.isNull())
        swap(&slot, &decoder)
    }

    /// Ends the wait, and moves the slot into `decoder`, which must be null.
    mutating func finish(into decoder: inout IPC.ReceivedDecoder) {
        precondition(decoder.isNull())
        active = nil
        swap(&slot, &decoder)
    }
}

@available(*, unavailable)
extension WaitForMessageState: Sendable {
}

/// The state behind the connection's incoming messages lock; IncomingMessagesLock names the threads that reach it.
///
/// The connection's receive queue map, in C++, is reached with this lock held only, through SWIFT_UNSAFE members. A
/// decoder leaves the messages only by swap with a null one.
struct IncomingMessagesState: ~Copyable {
    var messages = MessageRing<IPC.ReceivedDecoder>(capacity: 16)
    var syncState: SyncMessageState?

    init() {
    }
}

@available(*, unavailable)
extension IncomingMessagesState: Sendable {
}

/// A sync request waiting for its reply.
///
/// A null reply decoder is no reply yet.
struct PendingSyncReply: ~Copyable {
    let syncRequestID: UInt64
    var replyDecoder = IPC.ReceivedDecoder()
    var identifierOfLastMessageToDispatchBeforeSyncReply: UInt64?

    init(syncRequestID: UInt64) {
        self.syncRequestID = syncRequestID
    }
}

/// The state behind the connection's sync reply lock; SyncReplyLock names the threads that reach it.
///
/// A reply decoder moves only by swap.
struct SyncReplyState: ~Copyable {
    var pendingSyncReplies = UniqueArray<PendingSyncReply>(capacity: 4)
    var shouldWaitForSyncReplies = true

    init() {
    }
}

@available(*, unavailable)
extension SyncReplyState: Sendable {
}

/// The state of one IPC::Connection: its incoming messages, its wait for a message, its pending sync replies, its
/// dispatcher's SyncMessageState, and on Cocoa its outgoing messages and send port.
///
/// Held by the Connection from its constructor to its destructor. No reference to a connection is dropped with a lock
/// held: each entry borrows its C++ caller's, and the async reply handlers leave the lock only in the C++ caller's
/// slots.
///
/// Lock order: receive queue registration (C++), then wait-for-message, then incoming messages, then SyncMessageState;
/// sync reply, then incoming messages, then SyncMessageState; incoming messages, then the async reply handlers lock
/// (C++, a leaf). The send lock nests no other and is nested in none, and the wait-for-message and sync reply locks
/// never nest.
@_expose(Cxx)
final class ConnectionState: Sendable {
    private let waitForMessage = WaitForMessageLock()
    private let incoming = IncomingMessagesLock()
    private let syncReply = SyncReplyLock()
    #if canImport(Darwin)
    // The Mach send state. The other platforms send in C++ (Connection::platformSendOutgoingMessage).
    private let send: ConnectionSendLock
    #endif
    /// The bound SyncMessageState's scheduling of this connection.
    ///
    /// Guarded, with syncStateSerial, by the state's queues lock: relaxed loads and stores inside queues.withLock only.
    let syncStateScheduling = Atomic<SyncStateScheduling>(.idle)
    /// The serial of the SyncMessageState the scheduling belongs to; 0 if never bound.
    let syncStateSerial = Atomic<UInt64>(0)

    private init(_ key: IPC.ConnectionStateKey) {
        #if canImport(Darwin)
        send = ConnectionSendLock(key)
        #endif
    }

    static func create(_ key: IPC.ConnectionStateKey) -> ConnectionState {
        ConnectionState(key)
    }

    /// Binds the connection to its dispatcher's SyncMessageState.
    ///
    /// On the thread that opens it, before it receives.
    @used
    func open(_ dispatcher: consuming IPC.SyncMessageStateDispatcher) {
        let syncState = SyncMessageState.getOrCreate(dispatcher)
        incoming.withLock { incoming in
            syncState.bind(self)
            incoming.syncState = syncState
        }
    }

    /// Drops the SyncMessageState with the incoming messages lock held, on the dispatcher's thread.
    @used
    func invalidate() {
        incoming.withLock { $0.syncState = nil }
    }

    /// Dispatches the C++ caller's task to the dispatcher if the connection is open; any thread.
    ///
    /// The task is dispatched with the incoming messages lock held.
    @used
    func dispatchToClient(_ connection: IPC.Connection) {
        incoming.withLock { incoming in
            if incoming.syncState != nil {
                connection.dispatchClientRunLoopTask()
            }
        }
    }

    // The C++ caller points the handler slots at its locals for the call.
    private func asyncReplyHandlersWithDispatcher(
        _ operation: IPC.AsyncReplyHandlersOperation,
        _ destinationID: UInt64,
        _ incoming: inout IncomingMessagesState
    ) -> Bool {
        unsafe IPC.Connection.callerAsyncReplyHandlersWithDispatcherLocked(operation, destinationID) // U5(incoming messages lock): held
    }

    @used
    func addAsyncReplyHandlerWithDispatcher(_ destinationID: UInt64) {
        incoming.withLock { _ = asyncReplyHandlersWithDispatcher(.Add, destinationID, &$0) }
    }

    @used
    func takeAsyncReplyHandlerWithDispatcher(_ destinationID: UInt64) {
        incoming.withLock { _ = asyncReplyHandlersWithDispatcher(.Take, destinationID, &$0) }
    }

    @used
    func hasAsyncReplyHandlerWithDispatcher(_ destinationID: UInt64) -> Bool {
        incoming.withLock { asyncReplyHandlersWithDispatcher(.Contains, destinationID, &$0) }
    }

    @used
    func takeAllAsyncReplyHandlers() {
        incoming.withLock { _ = asyncReplyHandlersWithDispatcher(.TakeAll, 0, &$0) }
    }

    private func enqueueToReceiveQueue(
        _ message: inout IPC.ReceivedDecoder,
        _ incoming: inout IncomingMessagesState
    ) -> Bool {
        unsafe IPC.Connection.callerEnqueueToReceiveQueueLocked(&message) // U5(incoming messages lock): held
    }

    /// Receives a message on the connection queue (or, for a test's unwrapped message, the dispatcher's thread).
    ///
    /// A message that the outcome names stays in `message` for the caller.
    ///
    /// Safety: `message` is the by-value parameter of `Connection::processIncomingMessage`, passed by reference, so
    /// Swift has sole access to it for the call. During the borrow Swift calls `ReceivedDecoder`'s `header`, `isValid`,
    /// `isAllowedWhenWaitingForSyncReply`, `isNull`, constructor, move constructor and destructor; `messageIsSync`,
    /// `messageAllowedWhenWaitingForUnboundedSyncReply`, `messageIsReplyToAsyncWithReply` and
    /// `UnboundedSynchronousIPCScope::hasOngoingUnboundedSyncIPC`; `Connection::caller` (with a `Connection` ref),
    /// `callerEnqueueToReceiveQueueLocked`, `callerAsyncReplyHandlersWithDispatcherLocked`,
    /// `callerDispatchIncomingSyncMessageCallbacks`, `callerDidRequestProcessTermination`,
    /// `callerRequestRemoteProcessTerminationForPendingMessages` and `callerDispatchIncomingMessageWork`; and
    /// `semaphore_signal`. Only the `ReceivedDecoder` members and `callerEnqueueToReceiveQueueLocked`, which moves the
    /// decoder out to a receive queue, reach `message`, each through Swift's reference. The others run no handler
    /// inline.
    @used
    func processIncomingMessage(
        _ message: inout IPC.ReceivedDecoder,
        _ isAsyncReplyOrCancel: Bool,
        dispatcherIsMainRunLoop: Bool,
        isIncomingMessagesThrottlingEnabled: Bool
    ) -> IPC.IncomingMessageOutcome {
        let connection = ReceivingConnection(
            dispatcherIsMainRunLoop: dispatcherIsMainRunLoop,
            isIncomingMessagesThrottlingEnabled: isIncomingMessagesThrottlingEnabled
        )
        let header = message.header()
        // FIXME: These are practically the same mutex, so maybe they could be merged.
        let action = waitForMessage.withLock { wait -> IncomingMessageAction in
            incoming.withLock { incoming -> IncomingMessageAction in
                incomingMessageAction(connection, &message, header, isAsyncReplyOrCancel, &wait, &incoming)
            }
        }
        switch consume action {
        case .finish(let outcome):
            return outcome
        case .processSyncReply:
            processIncomingSyncReply(&message)
            return .Handled
        case .dispatch(let mainRunLoopWork):
            if let mainRunLoopWork {
                IPC.Connection.callerDispatchIncomingMessageWork(mainRunLoopWork)
            }
            return .Handled
        case .wakeAndDispatch(let waiter, let mainRunLoopWork):
            waiter.signal()
            if let mainRunLoopWork {
                IPC.Connection.callerDispatchIncomingMessageWork(mainRunLoopWork)
            }
            return .Handled
        }
    }

    // processIncomingMessage with its wait-for-message and incoming messages locks held: gives the message to a receive
    // queue, the waiter, the SyncMessageState or the incoming messages, and dispatches the work for a dispatcher that
    // is not the main run loop.
    @inline(always)
    private func incomingMessageAction(
        _ connection: ReceivingConnection,
        _ message: inout IPC.ReceivedDecoder,
        _ header: IPC.DecoderHeader,
        _ isAsyncReplyOrCancel: Bool,
        _ wait: inout WaitForMessageState,
        _ incoming: inout IncomingMessagesState
    ) -> IncomingMessageAction {
        if enqueueToReceiveQueue(&message, &incoming) {
            return .finish(.Handled)
        }
        guard let traits = IncomingMessageTraits(header, message) else {
            // If the message is invalid, we could send back a SyncMessageError. In case the message
            // would need a reply, we do not cancel it as we don't know the destination to cancel it
            // with. Currently ther is no use-case to handle invalid messages.
            return .finish(.InvalidMessage)
        }
        if traits.isSyncReply {
            return .processSyncReply
        }
        guard let syncState = incoming.syncState else {
            return .finish(.Handled)
        }
        if isAsyncReplyOrCancel {
            // Disallow async replies and async reply cancels with invalid destinationIDs to be sent
            guard traits.hasValidAsyncReplyDestination else {
                return .finish(.InvalidAsyncReplyDestination)
            }
            if asyncReplyHandlersWithDispatcher(.Take, header.destinationID, &incoming) {
                return .finish(.AsyncReplyWithDispatcher)
            }
            // Fallback to default case, error handling will be performed in dispatchMessage().
        }
        if traits.isSyncMessage {
            IPC.Connection.callerDispatchIncomingSyncMessageCallbacks()
        }

        // Check if we're waiting for this message, or if we need to interrupt waiting due to an incoming sync message.
        if let active = wait.active, !wait.hasMessage {
            if isWaitedForMessage(
                active.messageName,
                active.destinationID,
                header,
                canDispatchOutOfOrder: { IPC.Connection.callerAsyncReplyCanDispatchOutOfOrder($0) }
            ) {
                wait.fill(from: &message)
                return IncomingMessageAction(waking: wait.semaphore, mainRunLoopWork: nil)
            }
            if active.dispatchesIncomingSyncMessagesWhileWaiting && traits.isSyncMessage {
                let queued = syncState.processIncomingMessage(
                    self,
                    &message,
                    traits.dispatchWhenWaitingForSyncReply,
                    maintainsOrderingWithAsyncMessages: traits.maintainsOrderingWithAsyncMessages,
                    &incoming
                )
                if queued != .notQueued {
                    return incomingMessageAction(connection, dispatching: nil, queued, syncState, waking: wait.semaphore)
                }
            }
            if active.interruptsIfSyncMessageArrives && traits.isSyncMessage {
                wait.active?.interrupted = true
                let work = enqueueIncomingMessage(connection, &message, &incoming)
                return incomingMessageAction(connection, dispatching: work, .notQueued, syncState, waking: wait.semaphore)
            }
        }

        precondition(!traits.isDisallowedWhileWaitingForSyncReply)
        // Check if this is a sync message or if it's a message that should be dispatched even when waiting for
        // a sync reply. If it is, and we're waiting for a sync reply this message needs to be dispatched.
        // If we don't we'll end up with a deadlock where both sync message senders are stuck waiting for a reply.
        let queued = syncState.processIncomingMessage(
            self,
            &message,
            traits.dispatchWhenWaitingForSyncReply,
            maintainsOrderingWithAsyncMessages: traits.maintainsOrderingWithAsyncMessages,
            &incoming
        )
        let work = queued == .notQueued ? enqueueIncomingMessage(connection, &message, &incoming) : nil
        return incomingMessageAction(connection, dispatching: work, queued, syncState, waking: nil)
    }

    // The end of incomingMessageAction, with both locks still held: dispatches the work for a dispatcher that is not the
    // main run loop, and wakes the client run loop for a message the SyncMessageState queued. The main run loop's work
    // and the waiter's wake-up wait for the locks to be released.
    @inline(always)
    private func incomingMessageAction(
        _ connection: ReceivingConnection,
        dispatching work: IPC.IncomingMessageWork?,
        _ queued: SyncMessageQueueResult,
        _ syncState: SyncMessageState,
        waking waiter: SharedMachSemaphore?
    ) -> IncomingMessageAction {
        let work = queued == .queuedSchedulingDispatch ? .SyncStateMessages : work
        var mainRunLoopWork: IPC.IncomingMessageWork?
        if let work {
            if connection.dispatcherIsMainRunLoop {
                mainRunLoopWork = work
            } else {
                IPC.Connection.callerDispatchIncomingMessageWork(work)
            }
        }
        if queued != .notQueued {
            // Signal before the incoming messages lock is released, since syncState's reference is dropped while it is
            // still held.
            syncState.wakeUpClientRunLoop()
        }
        return IncomingMessageAction(waking: waiter, mainRunLoopWork: mainRunLoopWork)
    }

    // Queues the message with the incoming messages lock held, returning the work to dispatch, if any.
    @inline(always)
    private func enqueueIncomingMessage(
        _ connection: ReceivingConnection,
        _ message: inout IPC.ReceivedDecoder,
        _ incoming: inout IncomingMessagesState
    ) -> IPC.IncomingMessageWork? {
        if IPC.Connection.callerDidRequestProcessTermination() {
            return nil
        }
        if connection.isIncomingMessagesThrottlingEnabled
            && incoming.messages.count >= IPC.maxPendingIncomingMessagesKillingThreshold
        {
            IPC.Connection.callerRequestRemoteProcessTerminationForPendingMessages()
            return nil
        }
        incoming.messages.append(from: &message)
        if connection.isIncomingMessagesThrottlingEnabled {
            return incoming.messages.count == 1 ? .IncomingMessages : nil
        }
        return .OneIncomingMessage
    }

    private func processIncomingSyncReply(_ message: inout IPC.ReceivedDecoder) {
        let syncRequestID = message.header().destinationID
        var reply = IPC.ReceivedDecoder()
        swap(&reply, &message)
        syncReply.withLock { syncReply in
            // Go through the stack of sync requests that have pending replies and see which one
            // this reply is for.
            for index in syncReply.pendingSyncReplies.indices.reversed()
            where syncReply.pendingSyncReplies[index].syncRequestID == syncRequestID {
                assert(syncReply.pendingSyncReplies[index].replyDecoder.isNull())
                swap(&syncReply.pendingSyncReplies[index].replyDecoder, &reply)
                let isTop = index == syncReply.pendingSyncReplies.count - 1
                incoming.withLock { incoming in
                    guard let syncState = incoming.syncState else {
                        return
                    }
                    // Keep track of the last message (that returns true for shouldDispatchMessageWhenWaitingForSyncReply())
                    // we've received before this sync reply. This is to make sure that we dispatch all messages up to this
                    // one, before the sync reply, to maintain ordering.
                    syncReply.pendingSyncReplies[index].identifierOfLastMessageToDispatchBeforeSyncReply =
                        syncState.identifierOfLastMessageToDispatchWhileWaitingForSyncReply()
                    // We got a reply to the last send message, wake up the client run loop so it can be processed.
                    if isTop {
                        syncState.wakeUpClientRunLoop()
                    }
                }
                return
            }
            // If we get here, it means we got a reply for a message that wasn't in the sync request stack or map.
            // This can happen if the send timed out, so it's fine to ignore.
        }
    }

    private func currentSyncState() -> SyncMessageState? {
        incoming.withLock { $0.syncState }
    }

    // FIXME: (rdar://126558127) @_expose(Cxx) refuses a noncopyable type, so this returns the message through `error`.
    /// Waits for a message on the dispatcher's thread, dispatching the sync messages that arrive meanwhile. With
    /// `anyAsyncReplyThatCanDispatchOutOfOrder`, `name` and `destinationID` are ignored, and the wait is for any async
    /// reply, or reply cancel, whose handler can dispatch out of order.
    ///
    /// A null result has `error` set.
    @used
    func waitForMessage(
        _ connection: IPC.Connection,
        _ name: IPC.MessageName,
        _ anyAsyncReplyThatCanDispatchOutOfOrder: Bool,
        _ destinationID: UInt64,
        _ deadlineUptimeNanoseconds: UInt64,
        _ interruptsIfSyncMessageArrives: Bool,
        _ dispatchesIncomingSyncMessagesWhileWaiting: Bool,
        _ error: inout IPC.Error
    ) -> IPC.ReceivedDecoder {
        var found = IPC.ReceivedDecoder()
        let waitedForName: IPC.MessageName? = anyAsyncReplyThatCanDispatchOutOfOrder ? nil : name
        let request = ActiveWait(
            messageName: waitedForName,
            destinationID: destinationID,
            interruptsIfSyncMessageArrives: interruptsIfSyncMessageArrives,
            dispatchesIncomingSyncMessagesWhileWaiting: dispatchesIncomingSyncMessagesWhileWaiting
        )
        let start = waitForMessage.withLock { wait -> WaitForMessageStart in
            startWaitForMessage(connection, request, &wait, &found)
        }
        switch start {
        case .found:
            error = .NoError
            return found
        case .failed(let startError):
            error = startError
            return found
        case .wait(let semaphore, let syncState):
            let deadline = WaitDeadline(uptimeNanoseconds: deadlineUptimeNanoseconds)
            return continueWaitForMessage(connection, waitedForName, destinationID, deadline, semaphore, syncState, &error)
        }
    }

    // waitForMessage's start, with its wait-for-message lock held: takes the waited-for message if it is queued, or
    // starts the wait.
    private func startWaitForMessage(
        _ connection: IPC.Connection,
        _ request: ActiveWait,
        _ wait: inout WaitForMessageState,
        _ found: inout IPC.ReceivedDecoder
    ) -> WaitForMessageStart {
        if wait.active != nil {
            return .failed(.MultipleWaitingClients)
        }
        // If the connection is already invalidated, don't even start waiting.
        // Once wait.active is set, interrupted will cover this instead.
        if !wait.shouldWaitForMessages {
            return .failed(.AttemptingToWaitOnClosedConnection)
        }
        // First, check if this message is already in the incoming messages queue.
        let search = incoming.withLock { incoming -> IncomingMessageSearch in
            var hasSyncMessage = false
            for offset in 0..<incoming.messages.count {
                let header = incoming.messages.header(at: offset)
                if isWaitedForMessage(
                    request.messageName,
                    request.destinationID,
                    header,
                    canDispatchOutOfOrder: { connection.asyncReplyCanDispatchOutOfOrder($0) }
                ) {
                    incoming.messages.remove(at: offset, into: &found)
                    return .found
                }
                if IPC.messageIsSync(header.messageName) {
                    hasSyncMessage = true
                }
            }
            return .notFound(hasSyncMessage: hasSyncMessage, syncState: incoming.syncState)
        }
        guard case .notFound(let hasIncomingSyncMessage, let syncState) = search else {
            return .found
        }
        // Don't even start waiting if we have interruptsIfSyncMessageArrives and there's a sync message already in the queue.
        if hasIncomingSyncMessage && request.interruptsIfSyncMessageArrives {
            return .failed(.SyncMessageInterruptedWait)
        }
        guard let syncState else {
            fatalError()
        }
        let semaphore: SharedMachSemaphore
        if let existing = wait.semaphore {
            semaphore = existing
        } else {
            semaphore = SharedMachSemaphore()
            wait.semaphore = semaphore
        }
        wait.active = request
        return .wait(semaphore, syncState)
    }

    // waitForMessage once its wait started: dispatches the sync messages that arrive, and waits until the message
    // fills the slot, the wait fails, or the deadline passes.
    private func continueWaitForMessage(
        _ connection: IPC.Connection,
        _ name: IPC.MessageName?,
        _ destinationID: UInt64,
        _ deadline: WaitDeadline,
        _ semaphore: SharedMachSemaphore,
        _ syncState: SyncMessageState,
        _ error: inout IPC.Error
    ) -> IPC.ReceivedDecoder {
        var found = IPC.ReceivedDecoder()
        // Now wait for it to be set.
        while true {
            // Handle any messages that are blocked on a response from us.
            let alreadyDispatched = syncState.dispatchMessages(checking: { $0 == name && $1 == destinationID })
            // A message that filled the slot after a failure is destroyed once the lock is released.
            var abandoned = IPC.ReceivedDecoder()
            let step = waitForMessage.withLock { wait -> WaitForMessageStep in
                if alreadyDispatched {
                    wait.finish(into: &abandoned)
                    return .failed(.WaitingOnAlreadyDispatchedMessage)
                }
                if connection.inDispatchSyncMessageCount() > 0 && !deadline.isInfinite {
                    wait.finish(into: &abandoned)
                    return .failed(.AttemptingToWaitInsideSyncMessageHandling)
                }
                if wait.hasMessage {
                    wait.finish(into: &found)
                    return .found
                }
                if !connection.isValid() {
                    wait.finish(into: &abandoned)
                    return .failed(.InvalidConnection)
                }
                return .wait
            }
            switch step {
            case .found:
                error = .NoError
                return found
            case .failed(let stepError):
                error = stepError
                return found
            case .wait:
                break
            }

            let woken = semaphore.wait(until: deadline)
            let afterWait = waitForMessage.withLock { wait -> WaitForMessageStep in
                if !woken {
                    wait.finish(into: &abandoned)
                    return .failed(.Timeout)
                }
                if let active = wait.active, active.interrupted {
                    let shouldWaitForMessages = wait.shouldWaitForMessages
                    wait.finish(into: &abandoned)
                    return .failed(shouldWaitForMessages ? .SyncMessageInterruptedWait : .AttemptingToWaitOnClosedConnection)
                }
                return .wait
            }
            if case .failed(let waitError) = afterWait {
                error = waitError
                return found
            }
        }
    }

    /// Pushes a sync request on the dispatcher's thread; false once the connection closed.
    @used
    func pushPendingSyncRequestID(_ syncRequestID: UInt64) -> Bool {
        syncReply.withLock { syncReply -> Bool in
            guard syncReply.shouldWaitForSyncReplies else {
                return false
            }
            syncReply.pendingSyncReplies.append(PendingSyncReply(syncRequestID: syncRequestID))
            return true
        }
    }

    /// Pops the top sync request on the dispatcher's thread, destroying any reply with the lock held.
    @used
    func popPendingSyncRequestID(_ syncRequestID: UInt64) {
        syncReply.withLock { syncReply in
            precondition(syncReply.pendingSyncReplies.count > 0)
            assert(syncReply.pendingSyncReplies[syncReply.pendingSyncReplies.count - 1].syncRequestID == syncRequestID)
            _ = syncReply.pendingSyncReplies.removeLast()
        }
    }

    // FIXME: (rdar://126558127) @_expose(Cxx) refuses a noncopyable type, so this returns the reply through `reply`.
    /// Waits for the reply to the top sync request on the dispatcher's thread, dispatching the messages that arrive
    /// meanwhile.
    ///
    /// `reply`, null on entry, holds the reply when the result is `.Reply`.
    ///
    /// Safety: `reply` is a stack local of `Connection::waitForSyncReply`, passed by reference, so Swift has sole
    /// access to it for the call. During the borrow Swift calls `Connection::isValid`,
    /// `SyncMessageStateDispatcher::isCurrent`, `ReceivedDecoder`'s `isNull`, constructor, move constructor and
    /// destructor, the Mach semaphore waits and `clock_gettime_nsec_np`, and
    /// `Connection::dispatchMessageFromSyncState`, which runs client handlers and the calls named at
    /// `dispatchMessageFromSyncState`, then a `Connection` deref. If a handler's invalidation leaves this call the last
    /// reference to the `SyncMessageState`, its deinit runs `SyncMessageStateDispatcher`'s `hash`, `==`, move
    /// constructor and destructor, its queued entries' destructors and `semaphore_destroy`. Only the `ReceivedDecoder`
    /// members, in Swift's swap with the top request's reply under the sync reply lock, reach `reply`, through Swift's
    /// reference. A client handler, a nested `waitForSyncReply` with its own local included, cannot reach it.
    @used
    func waitForSyncReply(
        _ connection: IPC.Connection,
        _ syncRequestID: UInt64,
        _ deadlineUptimeNanoseconds: UInt64,
        _ reply: inout IPC.ReceivedDecoder
    ) -> IPC.SyncReplyWaitResult {
        let deadline = WaitDeadline(uptimeNanoseconds: deadlineUptimeNanoseconds)
        guard let syncState = currentSyncState() else {
            fatalError()
        }
        while true {
            // First, check if we have any messages that we need to process.
            syncState.dispatchMessages()
            let step = syncReply.withLock { syncReply -> SyncReplyStep in
                // Second, check if there is a sync reply at the top of the stack.
                let top = syncReply.pendingSyncReplies.count - 1
                precondition(top >= 0)
                assert(syncReply.pendingSyncReplies[top].syncRequestID == syncRequestID)
                // We found the sync reply.
                if !syncReply.pendingSyncReplies[top].replyDecoder.isNull() {
                    swap(&syncReply.pendingSyncReplies[top].replyDecoder, &reply)
                    return .reply(syncReply.pendingSyncReplies[top].identifierOfLastMessageToDispatchBeforeSyncReply)
                }
                return syncReply.shouldWaitForSyncReplies ? .wait : .closed
            }
            switch step {
            case .reply(let lastMessageToDispatch):
                if let lastMessageToDispatch {
                    // Dispatch messages (that return true for shouldDispatchMessageWhenWaitingForSyncReply()) that
                    // were received before this sync reply, in order to maintain ordering.
                    syncState.dispatchMessagesUntil(lastMessageToDispatch)
                }
                return .Reply
            case .closed:
                return .ConnectionClosed
            case .wait:
                break
            }
            // Processing a sync message could cause the connection to be invalidated.
            // (If the handler ends up calling Connection::invalidate).
            // If that happens, we need to stop waiting, or we'll hang since we won't get
            // any more incoming messages.
            if !connection.isValid() {
                return .InvalidConnection
            }
            // We didn't find a sync reply yet, keep waiting.
            // This allows the WebProcess to still serve clients while waiting for the message to return.
            // Notably, it can continue to process accessibility requests, which are on the main thread.
            if !syncState.wait(until: deadline) {
                return .Timeout
            }
        }
    }

    /// Dispatches the queued sync state messages on the dispatcher's thread (a test's fully synchronous dispatch).
    @used
    func dispatchSyncStateMessagesWhileWaiting() {
        currentSyncState()?.dispatchMessages()
    }

    /// The dispatch scheduled for the connection's sync state messages, on the dispatcher's thread.
    @used
    func dispatchSyncStateMessages(_ connection: IPC.Connection) {
        guard let syncState = currentSyncState() else {
            return
        }
        syncState.dispatchScheduledMessages(for: connection, self)
    }

    /// Dispatches the first incoming message on the dispatcher's thread.
    @used
    func dispatchOneIncomingMessage() {
        var message = IPC.ReceivedDecoder()
        let step = takeFirstIncomingMessage(&message)
        finishDispatchMessage(&message, step)
    }

    /// Dispatches a throttled batch of the incoming messages on the dispatcher's thread of a valid connection,
    /// rescheduling itself first if more remain.
    @used
    func dispatchIncomingMessages() {
        var message = IPC.ReceivedDecoder()
        let batch = incoming.withLock { incoming -> (count: Int, step: LockedDispatchStep) in
            guard incoming.messages.count > 0 else {
                return (0, .empty)
            }
            incoming.messages.popFirst(into: &message)
            // Incoming messages may get adding to the queue by the IPC thread while we're dispatching the messages below.
            // To make sure dispatchIncomingMessages() yields, we only ever process messages that were in the queue when
            // dispatchIncomingMessages() was called. Additionally, the message throttling may further cap the number of
            // messages to process to make sure we give the main run loop a chance to process other events.
            let name = message.header().messageName
            let pending = incoming.messages.count
            let count = unsafe IPC.Connection.callerNumberOfMessagesToProcessLocked(pending, name) // U5(incoming messages lock): held
            // Re-schedule ourselves *before* we dispatch the messages because we want to process follow-up messages if the client
            // spins a nested run loop while we're dispatching a message. Note that this means we can re-enter this method.
            let reschedules = !incoming.messages.isEmpty
            precondition(!reschedules || incoming.syncState != nil)
            // The reschedule is dispatched once the lock is released, before the message may go to a receive queue.
            guard !reschedules else {
                return (count, .taken)
            }
            assert(IPC.Connection.isCallerDispatcherCurrent())
            return (count, dispatchMessageLocked(&message, &incoming))
        }
        switch batch.step {
        case .empty:
            return
        case .taken:
            // Re-dispatch after releasing the incoming messages lock, so that the connection work queue
            // doesn't wait for the lock while we wake the run loop.
            IPC.Connection.callerDispatchIncomingMessageWork(.IncomingMessages)
            dispatchMessage(&message)
        default:
            finishDispatchMessage(&message, batch.step)
        }
        for _ in stride(from: 1, to: batch.count, by: 1) {
            var next = IPC.ReceivedDecoder()
            let step = takeFirstIncomingMessage(&next)
            guard step != .empty else {
                return
            }
            finishDispatchMessage(&next, step)
        }
    }

    /// Takes the first incoming message on the dispatcher's thread and runs dispatchMessageLocked on it, with the lock
    /// held once.
    @inline(always)
    private func takeFirstIncomingMessage(_ message: inout IPC.ReceivedDecoder) -> LockedDispatchStep {
        incoming.withLock { incoming -> LockedDispatchStep in
            guard incoming.messages.count > 0 else {
                return .empty
            }
            incoming.messages.popFirst(into: &message)
            assert(IPC.Connection.isCallerDispatcherCurrent())
            return dispatchMessageLocked(&message, &incoming)
        }
    }

    /// Dispatches a message that the SyncMessageState queued, on the dispatcher's thread.
    ///
    /// Safety: `message` is the message of `entry`, a local of `SyncMessageState.dispatchMessagesBeingDispatched`,
    /// which `Connection::dispatchMessageFromSyncState` passes back by reference. During the borrow Swift calls
    /// `Connection::isCallerDispatcherCurrent`, `callerEnqueueToReceiveQueueLocked` and
    /// `callerDispatchReceivedMessage`. The last two are given `message` through Swift's reference and move its decoder
    /// out (`takeNonNull`) before a receive queue or the client's handler gets it. The handler runs during the borrow
    /// but cannot reach `entry`, and nothing else has its address.
    @used
    func dispatchMessageFromSyncState(_ message: inout IPC.ReceivedDecoder) {
        dispatchMessage(&message)
    }

    // Dispatches a message on the dispatcher's thread, giving it to its receive queue if it has one.
    @inline(always)
    private func dispatchMessage(_ message: inout IPC.ReceivedDecoder) {
        assert(IPC.Connection.isCallerDispatcherCurrent())
        let step = incoming.withLock { dispatchMessageLocked(&message, &$0) }
        finishDispatchMessage(&message, step)
    }

    // Gives the message to its receive queue, with the incoming messages lock held on the dispatcher's thread.
    @inline(always)
    private func dispatchMessageLocked(
        _ message: inout IPC.ReceivedDecoder,
        _ incoming: inout IncomingMessagesState
    ) -> LockedDispatchStep {
        guard incoming.syncState != nil else {
            return .handled
        }
        // FIXME: The matches here come from
        // toDispatch. This causes message
        // reordering, because some of the messages go to
        // the sync state's toDispatch while others
        // go to incoming.messages. Should be fixed by adding all
        // messages to one list.
        return enqueueToReceiveQueue(&message, &incoming) ? .handled : .dispatch
    }

    // Has the dispatcher dispatch a message no receive queue took, once the lock is released.
    @inline(always)
    private func finishDispatchMessage(_ message: inout IPC.ReceivedDecoder, _ step: LockedDispatchStep) {
        if step == .dispatch {
            IPC.Connection.dispatchCallerMessageNoReceiveQueueTook(&message)
        }
    }

    /// Stops the waits when the connection closes, on the connection queue.
    @used
    func connectionDidClose() {
        let hasPendingWaiters = syncReply.withLock { syncReply -> Bool in
            assert(syncReply.shouldWaitForSyncReplies)
            syncReply.shouldWaitForSyncReplies = false
            return !syncReply.pendingSyncReplies.isEmpty
        }
        if hasPendingWaiters {
            incoming.withLock { $0.syncState?.wakeUpClientRunLoop() }
        }
        let waiter = waitForMessage.withLock { wait -> SharedMachSemaphore? in
            assert(wait.shouldWaitForMessages)
            wait.shouldWaitForMessages = false
            guard wait.active != nil else {
                return nil
            }
            wait.active?.interrupted = true
            return wait.semaphore
        }
        waiter?.signal()
    }

    /// Registers the C++ caller's receive queue, moving the queued messages it matches to it first.
    ///
    /// Safety: `queue` is a stack local of `Connection::addPendingReceiveQueue`, passed by reference, so Swift has sole
    /// access to it for the call. During the borrow, under the incoming messages lock, Swift calls `Connection`'s
    /// `isValid`, `uniqueID` (with `toUInt64`, also on each queued entry's connection),
    /// `enqueueToPendingReceiveQueueLocked` and `addPendingReceiveQueueLocked`;
    /// `SyncMessageStateDispatcher::isCurrent`; `ReceivedDecoder`'s `isNull`, constructor, move constructor and
    /// destructor; and a `Connection` deref for each entry it empties. Only the two Locked members reach `queue`,
    /// through Swift's reference: the first gives its receive queue a message's moved-out decoder, the second adds its
    /// receive queue to the receive queue map. Nothing else has its address.
    @used
    func addPendingReceiveQueue(_ connection: IPC.Connection, _ queue: inout IPC.PendingReceiveQueue) {
        // Enqueue any pending message to the MessageReceiveQueue that is meant to go on that queue. This is important to maintain
        // the ordering of IPC messages as some messages may get received on the IPC thread before the message receiver registered
        // itself on the main thread.
        incoming.withLock { incoming in
            if connection.isValid() {
                // FIXME: isValid() starts as true. It will be switched to start as false and toggled as true on
                // open. For the time being, check for syncState.
                if let syncState = incoming.syncState {
                    syncState.removeTakenMessages(for: connection) { message in
                        _ = unsafe connection.enqueueToPendingReceiveQueueLocked(&queue, &message) // U5(incoming messages lock): held
                    }
                }
                incoming.messages.removeTaken { message in
                    _ = unsafe connection.enqueueToPendingReceiveQueueLocked(&queue, &message) // U5(incoming messages lock): held
                }
            }
            unsafe connection.addPendingReceiveQueueLocked(&queue) // U5(incoming messages lock): held
        }
    }

    /// Removes the receive queue that the receiver matcher names.
    @used
    func removePendingReceiveQueue(_ connection: IPC.Connection, _ receiverMatcher: IPC.ReceiverMatcher) {
        incoming.withLock { _ in
            unsafe connection.removePendingReceiveQueueLocked(receiverMatcher) // U5(incoming messages lock): held
        }
    }

    @used
    func hasIncomingSyncMessage() -> Bool {
        incoming.withLock { incoming in
            (0..<incoming.messages.count).contains { IPC.messageIsSync(incoming.messages.header(at: $0).messageName) }
        }
    }

    @used
    func pendingMessageCount() -> Int {
        incoming.withLock { $0.messages.count }
    }

    /// Destroys the incoming messages after a termination request, on the dispatcher's thread.
    @used
    func clearIncomingMessages() {
        incoming.withLock { $0.messages.removeAll() }
    }

    #if canImport(Darwin)
    /// Sends the message on the calling thread if it may and nothing is queued, or queues it; any thread.
    ///
    /// A message sent directly, or refused, stays in `message` for the C++ caller to destroy. A queue growing large
    /// fills in `growingLargeReport` for the caller to report.
    ///
    /// Safety: `message` and `growingLargeReport` are stack locals of `Connection::sendMessageImpl`, which passes them
    /// by reference and gives Swift sole access for the call; it runs the report's callback after Swift returns.
    /// During the borrow, with the send lock held, Swift calls `OutgoingMachMessage`'s `send`, `isNull`, `messageName`,
    /// constructor, move constructor and destructor; the growing-large callback `Box`'s `isValid` and its copy into the
    /// report; `MonotonicTime::now`, `secondsSinceEpoch` and `Seconds::value`; and the send source's `cancel`. `send`,
    /// `isNull` and the move reach `message`, and the `Box` copy reaches `growingLargeReport`, each through Swift's
    /// reference. Nothing else has their addresses.
    @used
    func sendMessage(
        _ message: inout IPC.OutgoingMachMessage,
        _ canSendOnCallingThread: Bool,
        _ growingLargeReport: inout IPC.OutgoingMessageQueueGrowingLargeReport
    ) -> IPC.OutgoingMessageQueueResult {
        let result = send.withLock { state in
            state.sendOrQueue(&message, canSendOnCallingThread: canSendOnCallingThread, growingLargeReport: &growingLargeReport)
        }
        switch result {
        case .sent:
            return .Sent
        case .invalidConnection:
            return .InvalidConnection
        case .queued(let isFirst):
            return isFirst ? .QueuedFirst : .Queued
        }
    }

    /// Sends the queued messages until the receiver is full or gone, on the connection queue.
    @used
    func sendOutgoingMessages() {
        send.sendOutgoingMessages()
    }

    /// Waits until the queued messages are sent, the connection is invalid, or the deadline passes; any thread.
    @used
    func flushSentMessages(_ connection: IPC.Connection, _ deadlineUptimeNanoseconds: UInt64) -> IPC.Error {
        send.flushSentMessages(connection, until: WaitDeadline(uptimeNanoseconds: deadlineUptimeNanoseconds))
    }

    /// On the connection queue.
    @used
    func clearOutgoingMessages() {
        send.clearOutgoingMessages()
    }

    /// On the connection queue, once connected.
    @used
    func initializeSendSource(_ connection: IPC.Connection) {
        send.initializeSendSource(connection)
    }

    /// Invalidates the ports on the connection queue.
    @used
    func platformInvalidate(_ wasConnected: Bool, _ isServer: Bool, _ guardContext: UInt64) {
        send.platformInvalidate(
            wasConnected: wasConnected,
            isServer: isServer,
            guardContext: guardContext
        )
    }

    /// In open: receives on `port` on the connection queue.
    @used
    func openReceiveSource(_ connection: IPC.Connection, _ port: mach_port_t, _ guardContext: UInt64) {
        send.openReceiveSource(connection, port: port, guardContext: guardContext)
    }

    /// The port identifier() names; any thread.
    @used
    func identifierPort(_ isServer: Bool) -> mach_port_t {
        send.withLock { isServer ? $0.receivePort : $0.sendPortState.port }
    }

    /// Takes the send right `port` names, which the caller owns, before the send source exists: in platformInitialize,
    /// or on the connection queue.
    @used
    func setSendPort(_ port: mach_port_t) {
        send.setSendPort(port)
    }

    /// In platformInitialize.
    @used
    func setReceivePort(_ port: mach_port_t) {
        send.withLock { $0.receivePort = port }
    }

    /// Any thread; the old callback is destroyed once the lock is released.
    @used
    func setOutgoingMessageQueueIsGrowingLargeCallback(_ callback: consuming IPC.OutgoingMessageQueueIsGrowingLargeCallbackBox) {
        var callback = callback
        send.withLock { swap(&$0.growingLargeCallback, &callback) }
    }
    #endif
}

extension IPC.Connection: SwiftInlineStateHolder {
    typealias SwiftState = ConnectionState
}

extension IPC.Connection {
    // Connection.h keeps callerDispatchReceivedMessage private, and its SWIFT_PRIVATE_FILEID lets only an extension in
    // this file call it. On the caller connection's dispatcher thread.
    @inline(always)
    fileprivate static func dispatchCallerMessageNoReceiveQueueTook(_ message: inout IPC.ReceivedDecoder) {
        unsafe callerDispatchReceivedMessage(&message) // U5(dispatcher): only finishDispatchMessage calls this, from dispatchMessage
    }
}

// C++ calls the free functions below, never a static member or an initializer of a Swift type: under Embedded Swift
// the generated header reaches those through the type's metadata, which Embedded Swift does not emit. Each is @used, as
// -O -wmo drops an internal declaration only C++ uses: rdar://179098545

/// `ConnectionState.create`.
@used
@_expose(Cxx)
func makeConnectionState(_ key: IPC.ConnectionStateKey) -> ConnectionState {
    ConnectionState.create(key)
}
