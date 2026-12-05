/*
 * Copyright (C) 2016 Apple Inc. All rights reserved.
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

#if OS(DARWIN)

#include "Encoder.h"
#include "ReceivedDecoder.h"
#include "Timeout.h"
#include <expected>
#include <limits>
#include <mach/message.h>
#include <memory>
#include <wtf/FastMalloc.h>
#include <wtf/MallocSpan.h>
#include <wtf/MmapSpan.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>
#include <wtf/UniqueRef.h>

namespace IPC {

enum class MachMessageState : uint8_t {
    NotSent, // mach_msg() was not called, or it failed with MACH_SEND_INVALID_DEST.
    TimedOut, // mach_msg() failed with MACH_SEND_TIMED_OUT and copied the message back out.
    Sent, // mach_msg() succeeded.
};

enum class MachMessageReceiveResult : uint8_t {
    NoMessage,
    NoSenders,
    Notification,
    InvalidMessage,
    OutOfMemory, // The message could not be received, so it is still in the queue.
};

enum class MachMessageSendResult : uint8_t {
    Success, // The message was sent.
    Timeout, // The destination had no room for the message. Sending it again as it is can send it.
    InvalidDestinationPort, // The destination does not receive messages anymore. The message is unchanged.
};

// A Mach message built from an Encoder and owning all Mach resources it references:
// - Before send(): attachment send rights and the Encoder's out-of-line MmapSpan (if any).
// - After a timed-out send() (pseudo-receive): a send right to the destination port, attachment
//   send rights, and a kernel-allocated mapping of any out-of-line body.
// Destroying an unsent or timed-out message releases everything it owns.
class MachMessage {
    WTF_MAKE_NONCOPYABLE(MachMessage);
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(MachMessage);
public:
    static constexpr size_t maxAttachmentCount = 16383;

    using SendResult = MachMessageSendResult;

    // Returns nullptr if the encoder has more than maxAttachmentCount attachments.
    SWIFT_UNSAFE static std::unique_ptr<MachMessage> create(UniqueRef<Encoder>&&);

    ~MachMessage();

    // Sends the message to `destination`. If a prior send() timed out, `destination` must match the
    // original destination port (or the port must now be MACH_PORT_DEAD).
    SendResult send(mach_port_t destination, Timeout = Timeout::now());

    using ReceiveResult = MachMessageReceiveResult;

    SWIFT_UNSAFE static std::expected<ReceivedDecoder, ReceiveResult> receiveDecoder(mach_port_t, Timeout = Timeout::now());

    ReceiverName messageReceiverName() const { return receiverName(messageName()); }
    MessageName messageName() const { return m_messageName; }

    bool wasReturnedFromSend() const { return m_state == State::TimedOut; }

private:
    MachMessage(MessageName, MmapSpan<uint8_t>&& outOfLineBody);

    using State = MachMessageState;

    MessageName m_messageName;
    State m_state { State::NotSent };
    std::span<uint8_t> m_messageBytes;
    MmapSpan<uint8_t> m_outOfLineBody;
    mach_msg_header_t m_messageHeader[];
};

// Owns a MachMessage to send. Move-only; SWIFT_SELF_CONTAINED lets Swift hold it without a lifetime annotation.
// FIXME: (rdar://192678485) Swift does not import MachMessage, so it holds one through this.
class __attribute__((swift_attr("~Sendable"))) SWIFT_SELF_CONTAINED OutgoingMachMessage {
public:
    OutgoingMachMessage() = default;

    OutgoingMachMessage(const OutgoingMachMessage&) = delete;
    OutgoingMachMessage& operator=(const OutgoingMachMessage&) = delete;
    OutgoingMachMessage(OutgoingMachMessage&&) = default;
    OutgoingMachMessage& operator=(OutgoingMachMessage&&) = default;
    ~OutgoingMachMessage() = default;

    bool isNull() const { return !m_message; }
    MachMessageSendResult send(mach_port_t destination)
    {
        RELEASE_ASSERT(m_message);
        return m_message->send(destination);
    }
    MessageName messageName() const
    {
        RELEASE_ASSERT(m_message);
        return m_message->messageName();
    }

private:
    friend class Connection;
    explicit OutgoingMachMessage(std::unique_ptr<MachMessage>&& message)
        : m_message(WTF::move(message))
    {
    }

    std::unique_ptr<MachMessage> m_message;
};

// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so it names these through aliases.
using MachMessageBytes = std::span<uint8_t>;
using MachMessageAttachments = std::span<Attachment>;
using MachMessageAttachmentVector = Vector<Attachment>;
using MachMessageHeapStorage = MallocSpan<uint32_t>;

// An arbitrary message ID that does not collide with Mach notification messages, which IPC::Signal::signal() sends too.
static constexpr mach_msg_id_t webkitMachMessageID = 0xdba0dba;

[[noreturn]] void crashForSendResult(kern_return_t, MessageName);
void requestNoSenderNotifications(mach_port_t);
void clearNoSenderNotifications(mach_port_t);

static_assert(alignof(mach_msg_header_t) <= alignof(uint32_t));

// FIXME: Move these two to Swift when the SDK annotates mach_msg()'s header pointer with __sized_by, which gives it a Span
// overload; no radar tracks that yet.
// Sends the message at the start of `message`, which holds its msgh_size bytes. Unsafe, since the message's descriptors
// move or deallocate whatever rights and memory they name.
SWIFT_UNSAFE inline kern_return_t sendMachMessageBytes(std::span<uint8_t> message NOESCAPE, mach_msg_option_t options, mach_msg_timeout_t timeoutMilliseconds)
{
    auto& header = reinterpretCastSpanStartTo<mach_msg_header_t>(message);
    RELEASE_ASSERT(header.msgh_size <= message.size());
    return ::mach_msg(&header, MACH_SEND_MSG | options, header.msgh_size, 0, MACH_PORT_NULL, timeoutMilliseconds, MACH_PORT_NULL);
}

inline kern_return_t receiveMachMessageBytes(std::span<uint32_t> message NOESCAPE, mach_msg_option_t options, mach_port_t port, mach_msg_timeout_t timeoutMilliseconds)
{
    RELEASE_ASSERT(!(options & MACH_SEND_MSG));
    return ::mach_msg(&reinterpretCastSpanStartTo<mach_msg_header_t>(message), options, 0, message.size_bytes(), port, timeoutMilliseconds, MACH_PORT_NULL);
}

// FIXME: (rdar://192678485) Swift does not import MachMessage, so it reads maxAttachmentCount through this.
inline size_t machMessageMaxAttachmentCount() { return MachMessage::maxAttachmentCount; }

static constexpr size_t machMessageTypicalMaximumAttachmentCount = 16;

// Sized to fit the largest inline body plus a typical number of attachments without a heap
// allocation.
static constexpr size_t machMessageStorageSize = round_msg(sizeof(mach_msg_header_t) + sizeof(mach_msg_body_t)
    + machMessageTypicalMaximumAttachmentCount * sizeof(mach_msg_port_descriptor_t) + Encoder::maximumInlineBodySize);
// MachMessage.swift receives into 4384 bytes, the storage and the largest trailer.
static_assert(MAX_TRAILER_SIZE == sizeof(mach_msg_max_trailer_t));
static_assert(machMessageStorageSize + MAX_TRAILER_SIZE == 4384);

static constexpr size_t machMessageMaxSize = sizeof(mach_msg_header_t) + sizeof(mach_msg_body_t)
    + MachMessage::maxAttachmentCount * sizeof(mach_msg_port_descriptor_t) + std::max(sizeof(mach_msg_ool_descriptor_t), Encoder::maximumInlineBodySize);
static_assert(machMessageMaxSize <= std::numeric_limits<mach_msg_size_t>::max());

// Where MachMessage.swift found the body of a received message, or why it found none.
struct ReceivedMachMessageBody {
    ReceivedMachMessageBody(MachMessageReceiveResult error)
        : error(error)
    {
    }
    ReceivedMachMessageBody(MachMessageAttachmentVector&& attachments, bool isOutOfLine, size_t offset, size_t size)
        : attachments(WTF::move(attachments))
        , isValid(true)
        , isOutOfLine(isOutOfLine)
        , offset(offset)
        , size(size)
    {
    }
    ReceivedMachMessageBody(size_t offset, size_t size)
        : isValid(true)
        , offset(offset)
        , size(size)
    {
    }
    MachMessageAttachmentVector attachments;
    MachMessageReceiveResult error { MachMessageReceiveResult::InvalidMessage };
    bool isValid { false };
    bool isOutOfLine { false };
    size_t offset { 0 };
    size_t size { 0 };
};

// FIXME: (rdar://186761331) Swift disfavours the MutableSpan overload of a lifetimebound accessor, so mutableSpan() resolves to its std::span form.
inline std::span<uint32_t> machMessageHeapWords(MachMessageHeapStorage& storage LIFETIME_BOUND) { return storage.mutableSpan(); }

// FIXME: Have takeReceivedDecoder() return the decoder once SafeInteropWrappers wraps signatures naming ReceivedDecoder; no
// radar tracks that yet.
class MachMessageReceivedDecoderSlot {
public:
    ReceivedDecoder decoder;
    ReceivedDecoder take() { return WTF::move(decoder); }
};

// Decodes the message received in `message`, then destroys that message. Leaves `slot` null if `body` is not valid
// or not a valid message.
SWIFT_UNSAFE void takeReceivedDecoder(std::span<uint32_t> message NOESCAPE, ReceivedMachMessageBody&, MachMessageReceivedDecoderSlot&);

} // namespace IPC

#endif // OS(DARWIN)
