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

import WebKit_Internal
import wtf
#if hasFeature(Embedded)
import _Concurrency
#endif

/// The Swift spelling of the C++ MESSAGE_CHECK_* family (Connection.h).
///
/// A failed message check means the message being dispatched is malformed or malicious, so
/// dispatch of that message must be abandoned. In C++ that is a hidden `return` inside a macro;
/// in Swift it is a thrown error, which makes the early exit visible at the call site as `try`
/// and makes propagating it the compiler's job rather than the author's.
///
/// A receiver can name this to declare `throws(InvalidMessage)`, and catch it, but cannot construct
/// one: the stored properties are fileprivate, so the memberwise initializer is too and only
/// `messageCheck(_:)` can originate the failure. A receiver must never swallow it with `try?` or
/// `try!`.
struct InvalidMessage: Error {
    fileprivate let reason: StaticString
    fileprivate let function: StaticString
    fileprivate let file: StaticString
    fileprivate let line: UInt
    // The reply a failed `messageCheck(_:orReply:body:)` sends instead of the message's default reply.
    fileprivate var failureReply: (any Sendable)? = nil

    /// The reply generated dispatch sends for this failure, or nil for the message's default reply: a failure of
    /// `messageCheck(_:body:)`, or of `messageCheck(_:orReply:body:)` with a reply of another type than `Reply`.
    func reply<Reply>(as _: Reply.Type) -> Reply? {
        guard let failureReply else {
            return nil
        }
        guard let reply = failureReply as? InvalidMessageFailureReply<Reply> else {
            assertionFailure("messageCheck(_:orReply:body:) was given a reply of another type than the handler's")
            return nil
        }
        return reply.make()
    }
}

// Sendable whatever the reply is: the closure captures nothing that is not Sendable, and makes the reply only when
// generated dispatch sends it.
private struct InvalidMessageFailureReply<Reply>: Sendable {
    let make: @Sendable () -> Reply
}

/// Equivalent of MESSAGE_CHECK_BASE / MESSAGE_CHECK_WITH_MESSAGE_BASE.
///
/// Logs and crashes here rather than where the error is caught, so that the failing check is still
/// on the stack as it is for the C++ macros. Marking the in-flight message invalid needs the
/// connection, so that is left to the catch site.
///
@inline(__always)
func messageCheck(
    _ reason: StaticString = "",
    function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line,
    body: () -> Bool
) throws(InvalidMessage) {
    guard body() else {
        logFailedMessageCheck(reason, function: function, file: file, line: line)
        throw InvalidMessage(reason: reason, function: function, file: file, line: line)
    }
}

/// Equivalent of MESSAGE_CHECK_COMPLETION_BASE: a failed check replies with `reply`, as the C++ handler's `completion`
/// does, rather than with the message's default reply.
///
/// It throws, as `messageCheck(_:body:)` does, so a failed check returns from the handler. Generated dispatch then
/// marks the message invalid and sends `reply`, which must be of the type the handler returns, so spell it (an integer
/// literal is an `Int`): a reply of any other type, or of a type messages.py cannot name, sends the default reply.
@inline(always)
func messageCheck<Reply>(
    _ reason: StaticString = "",
    orReply reply: @autoclosure @escaping @Sendable () -> Reply,
    function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line,
    body: () -> Bool
) throws(InvalidMessage) {
    guard body() else {
        logFailedMessageCheck(reason, function: function, file: file, line: line)
        throw InvalidMessage(
            reason: reason,
            function: function,
            file: file,
            line: line,
            failureReply: InvalidMessageFailureReply(make: reply)
        )
    }
}

/// Equivalent of EXTRACT_WITH_MESSAGE_CHECK_BASE with `ProcessSpeaksForDomain { connection }`: the origin, once
/// the sending process is found to speak for its domain.
///
/// Returns nil when the handler replies with its completion value and returns: when the validation can't be sure,
/// and the message is ignored, or when it fails, which is a failed message check, logged, and marked on
/// `connection`, here. Like the macro, it is called while the message is dispatched, before the handler's first
/// `await`; after it, a failed check terminates the sender directly.
func extractWithMessageCheck(
    _ untrustedOrigin: WebCore.UntrustedSecurityOriginData,
    speakingForDomainOn connection: IPC.Connection,
    function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line
) -> WebCore.SecurityOriginData? {
    WebKit.extractProcessSpeaksForDomainWithMessageCheck(
        untrustedOrigin,
        connection,
        WTF.String(fromUTF8: function.description),
        WTF.String(fromUTF8: file.description),
        UInt32(truncatingIfNeeded: line)
    )
    .value
}

// Lets generated dispatch mark every handler call with `try`, whether or not that handler throws.
@inline(__always)
@discardableResult
func mayThrowInvalidMessage<T: ~Copyable>(_ result: consuming T) throws(InvalidMessage) -> T {
    result
}

@inline(__always)
@discardableResult
nonisolated(nonsending) func mayThrowInvalidMessage<T>(_ result: T) async throws(InvalidMessage) -> T {
    result
}

// Returns false if the message was invalid, so that generated dispatch can send a default reply.
@discardableResult
func dispatchMessage(
    on connection: IPC.Connection,
    body: () throws(InvalidMessage) -> Void
) -> Bool {
    do {
        try body()
    } catch {
        markMessageInvalid(error, on: connection)
        return false
    }
    return true
}

// A check that failed after the handler's first suspension, when the message is no longer being dispatched,
// terminates the sender directly.
func markMessageInvalid(_ error: InvalidMessage, on connection: IPC.Connection) {
    WebKit.markCurrentlyDispatchedMessageAsInvalidOrTerminateSender(connection, WTF.String(fromUTF8: error.reason.description))
}

func markMessageInvalid(_ error: InvalidMessage, on connection: IPC.StreamServerConnection) {
    connection.markCurrentlyDispatchedMessageAsInvalid(WTF.String(fromUTF8: error.reason.description))
}

// For a stream message, whose connection treats an invalid decoder as it treats a message marked invalid, and whose
// dispatch has no connection unless the message is WantsConnection.
func markMessageInvalid(_ error: InvalidMessage, on decoder: inout IPC.SwiftDecoder) {
    decoder.markInvalid()
}

/// Equivalent of MESSAGE_CHECK_BASE and MESSAGE_CHECK_WITH_RETURN_VALUE_BASE in a handler that does not throw.
///
/// Logs as `messageCheck(_:body:)` does, crashing when testing, then marks the message being dispatched on
/// `connection` invalid. `reason` is "Message check failed: " followed by the failed condition, as the macro builds it.
func markMessageInvalidWithoutTerminating(
    _ reason: StaticString,
    on connection: IPC.Connection,
    function: StaticString = #function,
    file: StaticString = #fileID,
    line: UInt = #line
) {
    logFailedMessageCheck(reason, function: function, file: file, line: line)
    connection.markCurrentlyDispatchedMessageAsInvalid(WTF.String(fromUTF8: reason.description))
}

private func logFailedMessageCheck(
    _ reason: StaticString,
    function: StaticString,
    file: StaticString,
    line: UInt
) {
    IPC.Connection.logFailedMessageCheck(
        WTF.String(fromUTF8: reason.description),
        WTF.String(fromUTF8: function.description),
        WTF.String(fromUTF8: file.description),
        UInt32(truncatingIfNeeded: line)
    )
}
