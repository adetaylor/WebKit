// Copyright (C) 2016 Apple Inc. All rights reserved.
// Copyright (C) 2010-2020 Apple Inc. All rights reserved.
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

import Foundation
import Synchronization
import WebKit_Platform_IPC
import os

// Sizes and offsets in a Mach message, which this file and IPCEventDarwin.swift read and write.
enum MachMessageLayout {
    static let header = MemoryLayout<mach_msg_header_t>.size
    static let body = MemoryLayout<mach_msg_body_t>.size
    static let portDescriptor = MemoryLayout<mach_msg_port_descriptor_t>.size
    // sizeof(mach_msg_ool_descriptor_t) and mach_msg_header_t's offsets, which MachMessage.cpp asserts.
    static let outOfLineDescriptor = 16
    static let bits = 0
    static let size = 4
    static let remotePort = 8
    static let localPort = 12
    static let voucherPort = 16
    static let id = 20
    // The bytes of the bit fields that end mach_msg_port_descriptor_t and mach_msg_type_descriptor_t.
    static let disposition = 10
    static let descriptorType = 11
}

// The deadline's milliseconds, clamped to mach_msg_timeout_t, with NaN as 0.
func machMessageTimeout(_ timeout: IPC.Timeout) -> mach_msg_timeout_t {
    let milliseconds = timeout.secondsUntilDeadline().milliseconds()
    if milliseconds >= Double(mach_msg_timeout_t.max) {
        return .max
    }
    return milliseconds > 0 ? mach_msg_timeout_t(milliseconds) : 0
}

private func roundMessage(_ size: Int) -> Int {
    let natural = MemoryLayout<natural_t>.size
    return (size + natural - 1) & ~(natural - 1)
}

// MachMessage::create bounds the attachment count before calling this, so the size cannot overflow and is at most
// machMessageMaxSize.
@_expose(Cxx)
func machMessageSize(_ attachmentCount: Int, _ bodySize: Int, _ bodyIsOutOfLine: Bool) -> Int {
    let attachmentDescriptorsSize = attachmentCount * MachMessageLayout.portDescriptor
    if bodyIsOutOfLine {
        let descriptorsSize = MachMessageLayout.body + attachmentDescriptorsSize + MachMessageLayout.outOfLineDescriptor
        return roundMessage(MachMessageLayout.header + descriptorsSize)
    }
    let descriptorsSize = attachmentCount > 0 ? MachMessageLayout.body + attachmentDescriptorsSize : 0
    return roundMessage(MachMessageLayout.header + descriptorsSize + bodySize)
}

// Writes the header, the descriptor count and the attachments' descriptors of a message of machMessageSize() bytes,
// and zeroes the padding after its body. Returns the offset of the body (or of its out-of-line descriptor), which
// MachMessage::create writes.
//
// `messageBytes` is the storage MachMessage::create allocated for the message, and `attachmentRights` the
// attachments it took from the encoder. create holds both for the call, nothing else reads or writes them, their
// elements have no invalid bit patterns (bytes, send rights), and they do not overlap.
//
// FIXME: Take the spans as MutableSpans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func writeMachMessage(
    _ messageBytes: IPC.MachMessageBytes,
    _ attachmentRights: IPC.MachMessageAttachments,
    _ bodySize: Int,
    _ bodyIsOutOfLine: Bool
) -> Int {
    // Safety: see the comment above the function.
    var message = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: messageBytes)
    // Safety: see above.
    var attachments = unsafe MutableSpan<WTF.MachSendRight>(_unsafeCxxSpan: attachmentRights)
    let messageSize = message.count
    let descriptorCount = attachments.count + (bodyIsOutOfLine ? 1 : 0)
    var offset = MachMessageLayout.header
    do {
        var bytes = message.mutableBytes
        let bits = mach_msg_bits_t(MACH_MSG_TYPE_COPY_SEND) | (descriptorCount > 0 ? MACH_MSGH_BITS_COMPLEX : 0)
        bytes.storeBytes(of: bits, toByteOffset: MachMessageLayout.bits, as: mach_msg_bits_t.self)
        bytes.storeBytes(of: mach_msg_size_t(messageSize), toByteOffset: MachMessageLayout.size, as: mach_msg_size_t.self)
        bytes.storeBytes(of: mach_port_t(MACH_PORT_NULL), toByteOffset: MachMessageLayout.remotePort, as: mach_port_t.self)
        bytes.storeBytes(of: mach_port_t(MACH_PORT_NULL), toByteOffset: MachMessageLayout.localPort, as: mach_port_t.self)
        bytes.storeBytes(of: mach_port_t(MACH_PORT_NULL), toByteOffset: MachMessageLayout.voucherPort, as: mach_port_t.self)
        bytes.storeBytes(of: IPC.webkitMachMessageID, toByteOffset: MachMessageLayout.id, as: mach_msg_id_t.self)
        if descriptorCount > 0 {
            bytes.storeBytes(of: mach_msg_size_t(descriptorCount), toByteOffset: offset, as: mach_msg_size_t.self)
            offset += MachMessageLayout.body
        }

        // The attachments are written in reverse: the decoder takes them from the end of what it is given, so
        // the last one in the message is the first one decoded, which is the order they were encoded in. Writing
        // them this way is what saves the receiver from turning them around.
        for index in attachments.indices.reversed() {
            bytes.storeBytes(of: attachments[index].leakSendRight(), toByteOffset: offset, as: mach_port_t.self)
            bytes.storeBytes(of: 0, toByteOffset: offset + 4, as: UInt32.self)
            // pad2, disposition and type, the descriptor's last word.
            let lastWord = UInt32(MACH_MSG_TYPE_MOVE_SEND) << 16 | UInt32(MACH_MSG_PORT_DESCRIPTOR) << 24
            bytes.storeBytes(of: lastWord, toByteOffset: offset + 8, as: UInt32.self)
            offset += MachMessageLayout.portDescriptor
        }
    }

    // round_msg() rounded the size of the message up, so zero the padding after the body.
    let bodyEnd = offset + (bodyIsOutOfLine ? MachMessageLayout.outOfLineDescriptor : bodySize)
    for index in bodyEnd..<messageSize {
        message[index] = 0
    }
    return offset
}

// Sends the message of MachMessage::send, and updates `state`.
//
// `headerBytes` is the message MachMessage::send holds for the call, from its header on. Nothing else reads or writes it
// during the call, but the kernel, in the mach_msg() this makes; its elements are bytes.
//
// FIXME: Take the bytes as a MutableSpan when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func sendMachMessage(
    _ headerBytes: IPC.MachMessageBytes,
    _ state: inout IPC.MachMessageState,
    _ destination: mach_port_t,
    _ timeout: IPC.Timeout,
    _ messageName: IPC.MessageName
) -> IPC.MachMessageSendResult {
    // Safety: see the comment above the function.
    var header = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: headerBytes)
    precondition(state != .Sent)
    do {
        var bytes = header.mutableBytes
        // A message returned from a timed-out send holds its own reference to the destination, so
        // readdressing it would leak that reference. Its msgh_remote_port should be one of:
        //
        // - `destination`, if the port was alive when the kernel returned the message.
        // - MACH_PORT_DEAD, if the port died before the kernel returned the message.
        let remotePort = bytes.load(fromByteOffset: MachMessageLayout.remotePort, as: mach_port_t.self)
        precondition(state != .TimedOut || remotePort == destination || remotePort == mach_port_t(MACH_PORT_DEAD))

        if state == .NotSent {
            bytes.storeBytes(of: destination, toByteOffset: MachMessageLayout.remotePort, as: mach_port_t.self)
        }
    }

    let hasTimeout = !timeout.isInfinity()
    let options = hasTimeout ? mach_msg_option_t(MACH_SEND_TIMEOUT | MACH_SEND_NOTIFY) : 0
    let timeoutMilliseconds = hasTimeout ? machMessageTimeout(timeout) : mach_msg_timeout_t(MACH_MSG_TIMEOUT_NONE)

    let kr = sendBuiltMessage(&header, options, timeoutMilliseconds)
    switch kr {
    case MACH_MSG_SUCCESS:
        state = .Sent
        return .Success
    case MACH_SEND_TIMED_OUT:
        state = .TimedOut
        return .Timeout
    case MACH_SEND_INVALID_DEST:
        return .InvalidDestinationPort
    default:
        IPC.crashForSendResult(kr, messageName)
    }
}

// Sends `header`, the message MachMessage::send holds, which sendMachMessage() addresses.
private func sendBuiltMessage(
    _ header: inout MutableSpan<UInt8>,
    _ options: mach_msg_option_t,
    _ timeoutMilliseconds: mach_msg_timeout_t
) -> kern_return_t {
    // Safety: the message is one MachMessage::create built, whose descriptors name only the rights it took from its
    // attachments and the out-of-line body it owns.
    unsafe IPC.sendMachMessageBytes(&header, options, timeoutMilliseconds)
}

// 4384 bytes, machMessageStorageSize plus MAX_TRAILER_SIZE (the largest trailer), as MachMessage.h asserts.
typealias MachMessageReceiveWords = InlineArray<1096, UInt32>

final class MachMessageReceiveStorage: Sendable {
    private let words = Mutex<MachMessageReceiveWords>(MachMessageReceiveWords(repeating: 0))

    func receive(_ port: mach_port_t, _ error: inout IPC.MachMessageReceiveResult) -> ReceivedDecoder {
        words.withLock { storage in receiveMachMessage(port, IPC.Timeout.now(), &error, into: &storage) }
    }
}

// Receives a message from `port` for MachMessage::receiveDecoder. Returns a null decoder, and sets `error`, when there
// is none to decode.
//
// FIXME: (rdar://126558127) @_expose(Cxx) refuses a noncopyable type, so this returns a decoder and `error`, not a
// ReceivedMessage.
@_expose(Cxx)
func receiveMachMessage(
    _ port: mach_port_t,
    _ timeout: IPC.Timeout,
    _ error: inout IPC.MachMessageReceiveResult
) -> IPC.DecoderRefPtr {
    var storage = MachMessageReceiveWords(repeating: 0)
    var decoder = receiveMachMessage(port, timeout, &error, into: &storage)
    return decoder.takeForCxx()
}

private func receiveMachMessage(
    _ port: mach_port_t,
    _ timeout: IPC.Timeout,
    _ error: inout IPC.MachMessageReceiveResult,
    into storage: inout MachMessageReceiveWords
) -> ReceivedDecoder {
    assert(port != mach_port_t(MACH_PORT_NULL) && port != mach_port_t(MACH_PORT_DEAD))
    // MACH_RCV_LARGE leaves a message that does not fit in the queue and sets msgh_size to the size it
    // needs, so that it can be received into storage of that size instead.
    let hasTimeout = !timeout.isInfinity()
    let timeoutOption = hasTimeout ? mach_msg_option_t(MACH_RCV_TIMEOUT) : 0
    let options = mach_msg_option_t(MACH_RCV_MSG | MACH_RCV_LARGE | MACH_RCV_VOUCHER) | timeoutOption
    let timeoutMilliseconds = hasTimeout ? machMessageTimeout(timeout) : mach_msg_timeout_t(MACH_MSG_TIMEOUT_NONE)
    switch receive(port, options, timeoutMilliseconds, &storage) {
    case .decoded(let decoder):
        return decoder
    case .tooLarge:
        // Reached only if the heap receive, sized to the msgh_size the kernel reported, is still too large, which mach_msg
        // does not do.
        assertionFailure()
        error = .InvalidMessage
        return ReceivedDecoder()
    case .failed(let result):
        error = result
        return ReceivedDecoder()
    }
}

// What receiveAndDecode() found: a decoded message, the size of one too large for its storage, or why there is none.
private enum ReceivedMessage: ~Copyable {
    case decoded(ReceivedDecoder)
    case tooLarge(Int)
    case failed(IPC.MachMessageReceiveResult)
}

private func receive(
    _ port: mach_port_t,
    _ options: mach_msg_option_t,
    _ timeoutMilliseconds: mach_msg_timeout_t,
    _ storage: inout MachMessageReceiveWords
) -> ReceivedMessage {
    let largeMessageSize: Int
    do {
        var message = storage.mutableSpan
        switch receiveAndDecode(&message, options, port, timeoutMilliseconds) {
        case .decoded(let decoder):
            return .decoded(decoder)
        case .failed(let result):
            return .failed(result)
        case .tooLarge(let size):
            largeMessageSize = size + MemoryLayout<mach_msg_max_trailer_t>.size
        }
        guard largeMessageSize <= IPC.machMessageMaxSize + MemoryLayout<mach_msg_max_trailer_t>.size else {
            // No legitimate sender sends a message this large. Receiving it without MACH_RCV_LARGE dequeues
            // and destroys it, so that it does not sit in the queue and be found again on every receive.
            _ = IPC.receiveMachMessageBytes(&message, options & ~mach_msg_option_t(MACH_RCV_LARGE), port, timeoutMilliseconds)
            return .failed(.InvalidMessage)
        }
    }
    let wordSize = MemoryLayout<UInt32>.size
    // Safety: MallocSpan holds a raw span; this one owns its allocation, zeroed by tryZeroedMalloc(), or is empty, and
    // Swift reaches its words only through machMessageHeapWords().
    var heap = unsafe IPC.MachMessageHeapStorage.tryZeroedMalloc((largeMessageSize + wordSize - 1) / wordSize * wordSize)
    // Safety: MallocSpan is an unsafe type; `message` depends on `heap` (@_lifetime(&storage)), which the compiler checks.
    // The MutableSpan<UInt32> annotation selects the checked overload.
    var message: MutableSpan<UInt32> = unsafe IPC.machMessageHeapWords(&heap)
    guard !message.isEmpty else {
        return .failed(.OutOfMemory)
    }
    return receiveAndDecode(&message, options, port, timeoutMilliseconds)
}

// Receives a message into `message` and, only if mach_msg() received one there, decodes it and destroys it.
private func receiveAndDecode(
    _ message: inout MutableSpan<UInt32>,
    _ options: mach_msg_option_t,
    _ port: mach_port_t,
    _ timeoutMilliseconds: mach_msg_timeout_t
) -> ReceivedMessage {
    let kr = IPC.receiveMachMessageBytes(&message, options, port, timeoutMilliseconds)
    guard kr == MACH_MSG_SUCCESS else {
        if kr == MACH_RCV_TOO_LARGE {
            return .tooLarge(Int(message.bytes.load(fromByteOffset: MachMessageLayout.size, as: mach_msg_size_t.self)))
        }
        return .failed(kr == MACH_RCV_TIMED_OUT ? .NoMessage : .InvalidMessage)
    }
    var attachments: IPC.MachMessageAttachmentVector
    let (isValid, isOutOfLine, offset, size, failure): (Bool, Bool, Int, Int, IPC.MachMessageReceiveResult)
    switch findMessageBody(&message) {
    case .found(let found, let foundIsOutOfLine, let foundOffset, let foundSize):
        attachments = found
        (isValid, isOutOfLine, offset, size, failure) = (true, foundIsOutOfLine, foundOffset, foundSize, .InvalidMessage)
    case .refused(let error):
        // Still passed to takeReceivedDecoder(), which destroys the message.
        attachments = IPC.MachMessageAttachmentVector()
        (isValid, isOutOfLine, offset, size, failure) = (false, false, 0, 0, error)
    }
    var slot = IPC.MachMessageReceivedDecoderSlot()
    // Safety: mach_msg() received the message in `message` just above, which takeReceivedDecoder() destroys; the
    // attachments are moved out.
    unsafe IPC.takeReceivedDecoder(&message, &attachments, isValid, isOutOfLine, offset, size, &slot)
    guard let decoder = slot.take() else {
        return .failed(failure)
    }
    return .decoded(ReceivedDecoder(decoder))
}

// Where findMessageBody() found the body of a received message, or why it found none.
private enum FoundMessageBody: ~Copyable {
    case found(IPC.MachMessageAttachmentVector, isOutOfLine: Bool, offset: Int, size: Int)
    case refused(IPC.MachMessageReceiveResult)
}

// Finds the body of a message receiveAndDecode() received, msgh_size bytes at the start of `message`, and takes the
// send rights it carries.
private func findMessageBody(_ message: inout MutableSpan<UInt32>) -> FoundMessageBody {
    switch message.bytes.load(fromByteOffset: MachMessageLayout.id, as: mach_msg_id_t.self) {
    case mach_msg_id_t(MACH_NOTIFY_NO_SENDERS):
        return .refused(.NoSenders)
    case IPC.webkitMachMessageID:
        break
    default:
        return .refused(.Notification)
    }

    let messageSize = Int(message.bytes.load(fromByteOffset: MachMessageLayout.size, as: mach_msg_size_t.self))
    guard messageSize <= message.bytes.byteCount, messageSize >= MachMessageLayout.header else {
        assertionFailure()
        return .refused(.InvalidMessage)
    }

    let bits = message.bytes.load(fromByteOffset: MachMessageLayout.bits, as: mach_msg_bits_t.self)
    if bits & mach_msg_bits_t(MACH_MSGH_BITS_COMPLEX) == 0 {
        return .found(
            IPC.MachMessageAttachmentVector(),
            isOutOfLine: false,
            offset: MachMessageLayout.header,
            size: messageSize - MachMessageLayout.header
        )
    }

    var offset = MachMessageLayout.header
    var descriptorCount = Int(word(message, messageSize, offset))
    offset += MachMessageLayout.body
    guard descriptorCount > 0, descriptorCount <= IPC.machMessageMaxAttachmentCount() + 1 else {
        return .refused(.InvalidMessage)
    }

    // A port descriptor each, up to the descriptor of an out-of-line body. An out-of-line array of port
    // names is not a form this accepts, because it is not one that can be sent.
    var attachments = IPC.MachMessageAttachmentVector()
    while descriptorCount > 0,
        byte(message, messageSize, offset + MachMessageLayout.descriptorType) == UInt8(MACH_MSG_PORT_DESCRIPTOR)
    {
        // Note: A null send right is a valid attachment currently.
        guard byte(message, messageSize, offset + MachMessageLayout.disposition) == UInt8(MACH_MSG_TYPE_PORT_SEND) else {
            return .refused(.InvalidMessage)
        }
        let name = word(message, messageSize, offset)
        do {
            var bytes = message.mutableBytes
            bytes.storeBytes(of: mach_port_t(MACH_PORT_NULL), toByteOffset: offset, as: mach_port_t.self)
        }
        attachments.append(consuming: adoptSendRight(name))
        offset += MachMessageLayout.portDescriptor
        descriptorCount -= 1
    }

    if descriptorCount > 0 {
        guard descriptorCount == 1,
            byte(message, messageSize, offset + MachMessageLayout.descriptorType) == UInt8(MACH_MSG_OOL_DESCRIPTOR)
        else {
            return .refused(.InvalidMessage)
        }
    }
    let isOutOfLine = descriptorCount > 0
    return .found(consume attachments, isOutOfLine: isOutOfLine, offset: offset, size: messageSize - offset)
}

private func byte(_ message: borrowing MutableSpan<UInt32>, _ messageSize: Int, _ offset: Int) -> UInt8 {
    message.bytes.extracting(0..<messageSize).load(fromByteOffset: offset, as: UInt8.self)
}

private func word(_ message: borrowing MutableSpan<UInt32>, _ messageSize: Int, _ offset: Int) -> UInt32 {
    message.bytes.extracting(0..<messageSize).load(fromByteOffset: offset, as: UInt32.self)
}

private func adoptSendRight(_ name: mach_port_t) -> WTF.MachSendRight {
    // Safety: a send right the received message carried, whose name the caller clears in the message.
    unsafe WTF.MachSendRight.adopt(name)
}

// The task's own port, for Mach calls that take no pointer.
var machTaskSelf: mach_port_t { taskSelfPort }

// The task port global is set once at process start and never written.
private var taskSelfPort: mach_port_t { unsafe mach_task_self_ }

extension IPC {
    @cxx
    @implementation
    static func requestNoSenderNotifications(_ port: mach_port_t) {
        requestNoSenderNotification(port, notify: port)
    }

    @cxx
    @implementation
    static func clearNoSenderNotifications(_ port: mach_port_t) {
        requestNoSenderNotification(port, notify: mach_port_t(MACH_PORT_NULL))
    }
}

// Asks for a no-senders notification for `port`, sent to `notify`, or cancels it when `notify` is MACH_PORT_NULL.
private func requestNoSenderNotification(_ port: mach_port_t, notify: mach_port_t) {
    var previous = mach_port_t(MACH_PORT_NULL)
    let result = requestNotification(port, notify, &previous)
    assert(result == KERN_SUCCESS)
    if result == KERN_SUCCESS {
        // Safety: the kernel handed this body the previous notification right, which nothing else names.
        unsafe WTF.deallocateSendRightSafely(previous)
    } else {
        // If mach_port_request_notification fails, 'previous' will be uninitialized.
        logRequestNotificationError(result)
    }
}

// The out-parameter is a local, which the kernel writes only on success.
private func requestNotification(_ port: mach_port_t, _ notify: mach_port_t, _ previous: inout mach_port_t) -> kern_return_t {
    // Safety: previous is the inout local, which the kernel writes only on success, as the comment above says.
    unsafe mach_port_request_notification(
        machTaskSelf,
        port,
        MACH_NOTIFY_NO_SENDERS,
        0,
        notify,
        mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND_ONCE),
        &previous
    )
}

#if ASSERT_ENABLED
private func machErrorString(_ code: kern_return_t) -> Swift.String {
    // Safety: mach_error_string() returns a NUL-terminated string that is valid for any code, and String copies it here.
    unsafe Swift.String(cString: mach_error_string(code))
}

private let genericLog = Logger(subsystem: "com.apple.WebKit", category: "Generic")

// Logs as WTFLogAlways() does: `toGenericLog` logs the text with its format to the WebKit subsystem's generic log when
// WTF forwards standard error there, and the text always goes to standard error.
//
// FIXME: Share one helper and Logger with Sandbox.swift's logAlways(_:toGenericLog:). WebKit's Swift cannot import this
// module, which needs WebKit_Platform_IPC; no radar tracks that yet.
private func logToStandardError(_ text: Swift.String, toGenericLog: () -> Void) {
    if IPC.forwardsStandardErrorToOSLog() {
        toGenericLog()
    }
    try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
}
#endif

// In a build with assertions, logs as LOG_ERROR() does: "ERROR: " and the message, a newline, then the call site.
private func logRequestNotificationError(
    _ result: kern_return_t,
    file: StaticString = #fileID,
    line: Int = #line,
    function: StaticString = #function
) {
    #if ASSERT_ENABLED
    let code = UInt32(bitPattern: result)
    let reason = machErrorString(result)
    logToStandardError("ERROR: mach_port_request_notification failed: (\(Swift.String(code, radix: 16))) \(reason)") {
        genericLog.log("ERROR: mach_port_request_notification failed: (\(code, format: .hex)) \(reason)")
    }
    logToStandardError("\n") {
        genericLog.log("\n")
    }
    let fileName = "\(file)"
    let lineNumber = Int32(line)
    let functionName = "\(function)"
    logToStandardError("\(fileName)(\(lineNumber)) : \(functionName)\n") {
        genericLog.log("\(fileName)(\(lineNumber)) : \(functionName)\n")
    }
    #endif
}
