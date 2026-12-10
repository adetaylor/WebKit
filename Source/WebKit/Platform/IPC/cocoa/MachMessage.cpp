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

#include "config.h"
#include "MachMessage.h"

#include "Attachment.h"
#include "Decoder.h"
#include "ImportanceAssertion.h"
#include "Logging.h"
#include "WKCrashReporter.h"
#include "WebKitPlatform-Swift.h"
#include <mach/mach.h>
#include <wtf/HexNumber.h>
#include <wtf/MathExtras.h>
#include <wtf/Scope.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/MakeString.h>

namespace IPC {

static_assert(sizeof(mach_msg_ool_descriptor_t) == 16);
static_assert(offsetof(mach_msg_header_t, msgh_size) == 4 && offsetof(mach_msg_header_t, msgh_remote_port) == 8);
static_assert(offsetof(mach_msg_header_t, msgh_local_port) == 12 && offsetof(mach_msg_header_t, msgh_voucher_port) == 16);
static_assert(offsetof(mach_msg_header_t, msgh_id) == 20);

void crashForSendResult(kern_return_t kr, MessageName messageName)
{
    auto errorMessage = makeString("Unhandled error code 0x"_s, hex(kr), ", message '"_s, description(messageName), "' ("_s, messageName, ")"_s);
    WebKit::logAndSetCrashLogMessage(makeUTF8CString(errorMessage));
    CRASH_WITH_INFO(kr, std::to_underlying(messageName));
}

MachMessage::MachMessage(MessageName messageName, MmapSpan<uint8_t>&& outOfLineBody)
    : m_messageName { messageName }
    , m_outOfLineBody { WTF::move(outOfLineBody) }
{
}

MachMessage::~MachMessage()
{
    // Successful message sends already consume the rights associated with the message.
    if (m_state != State::Sent)
        ::mach_msg_destroy(m_messageHeader);
}

// A message with no attachments and a body that fits is the header and the body of the encoder:
//     mach_msg_header_t header;
//     std::byte encoderBody[];
//
// Anything else is a complex message, and its descriptors come in a fixed order: the attachments and then
// the body, when the body is out-of-line. So the first descriptor says which form the attachments are in,
// and the body is what is left over:
//     mach_msg_header_t header;
//     mach_msg_body_t body;
//     mach_msg_port_descriptor_t attachments[attachmentCount];
//     mach_msg_ool_descriptor_t outOfLineEncoderBody  // when the encoder keeps the body out-of-line,
//         | std::byte encoderBody[];                  // and otherwise the body itself
//
// The attachments are not sent as an out-of-line array of port names, even though that would keep every
// message within machMessageStorageSize: the kernel refuses a mach_msg_ool_ports_descriptor_t sent to an
// ordinary connection port with a fatal EXC_GUARD, see IPC_SEC_POLICY_RESTRICT_OOL_PORT_ARRAYS.

std::unique_ptr<MachMessage> MachMessage::create(UniqueRef<Encoder>&& encoderIn)
{
    auto encoder = WTF::move(encoderIn);

    // To optimize the base-case, encoder does not record validity during encoding.
    size_t attachmentCount = encoder->attachmentCount();
    if (attachmentCount > maxAttachmentCount) [[unlikely]]
        return nullptr;

    auto body = encoder->span();
    auto outOfLineBuffer = encoder->releaseOutOfLineBuffer();
    bool bodyIsOutOfLine = !!outOfLineBuffer;
    ASSERT(bodyIsOutOfLine || body.size() <= Encoder::maximumInlineBodySize);

    size_t messageSize = WebKitPlatform::machMessageSize(attachmentCount, body.size(), bodyIsOutOfLine);
    ASSERT(messageSize <= machMessageMaxSize);

    // Every byte of the trailing messageSize storage is initialized below (including padding).
    void* memory = fastMalloc(sizeof(MachMessage) + messageSize);
    std::unique_ptr<MachMessage> result { new (NotNull, memory) MachMessage { encoder->messageName(), WTF::move(outOfLineBuffer) } };

    auto remaining = unsafeMakeSpan(reinterpret_cast<std::byte*>(result->m_messageHeader), messageSize);
    result->m_messageBytes = byteCast<uint8_t>(remaining);
    auto attachments = encoder->releaseAttachments();
    skip(remaining, WebKitPlatform::writeMachMessage(byteCast<uint8_t>(remaining), attachments.mutableSpan(), body.size(), bodyIsOutOfLine));

    if (bodyIsOutOfLine) {
        mach_msg_ool_descriptor_t descriptor { };
        descriptor.address = const_cast<uint8_t*>(body.data());
        descriptor.size = static_cast<mach_msg_size_t>(body.size());
        descriptor.deallocate = false;
        descriptor.copy = MACH_MSG_VIRTUAL_COPY;
        descriptor.type = MACH_MSG_OOL_DESCRIPTOR;
        consumeAndReinterpretCastTo<mach_msg_ool_descriptor_t>(remaining) = descriptor;
    } else
        memcpySpan(consumeSpan(remaining, body.size()), body);

    return result;
}

MachMessage::SendResult MachMessage::send(mach_port_t destination, Timeout timeout)
{
    auto result = WebKitPlatform::sendMachMessage(m_messageBytes, m_state, destination, timeout, m_messageName);
    // A sent message no longer needs the OOL body, and on timeout the kernel rewrote the message with a descriptor to a
    // mapping it owns.
    if (result != SendResult::InvalidDestinationPort)
        m_outOfLineBody = { };
    return result;
}

std::expected<Ref<Decoder>, MachMessage::ReceiveResult> MachMessage::receiveDecoder(mach_port_t port, Timeout timeout)
{
    auto error = ReceiveResult::InvalidMessage;
    if (RefPtr decoder = WebKitPlatform::receiveMachMessage(port, timeout, error))
        return decoder.releaseNonNull();
    return makeUnexpected(error);
}

void takeReceivedDecoder(std::span<uint32_t> messageWords NOESCAPE, MachMessageAttachmentVector& attachments, bool isValid, bool isOutOfLine, size_t offset, size_t bodySize, MachMessageReceivedDecoderSlot& slot)
{
    auto message = asMutableByteSpan(messageWords);
    auto* header = &reinterpretCastSpanStartTo<mach_msg_header_t>(message);

    // NOTE: currently XNU mach_msg_ool_descriptor_t::deallocate == false for mach_msg_ool_descriptor_t::copy == MACH_MSG_PHYSICAL_COPY.
    // We do not deallocate the vm allocations of these malicious messages, rather leak the mapping. See more: <rdar://problem/62086358>.
    auto destroyMessage = makeScopeExit([header] {
        ::mach_msg_destroy(header);
    });

    if (!isValid)
        return;
    auto remaining = message.subspan(offset, bodySize);

    RefPtr<Decoder> decoder;
    if (isOutOfLine) {
        // Cast ok: MachMessage.swift found a MACH_MSG_OOL_DESCRIPTOR here -> kernel guarantees remaining has mach_msg_ool_descriptor_t.
        auto& descriptor = consumeAndReinterpretCastTo<mach_msg_ool_descriptor_t>(remaining);
        if (!descriptor.address || !descriptor.size) [[unlikely]]
            return;

        auto span = unsafeMakeSpan(static_cast<uint8_t*>(descriptor.address), descriptor.size);
        descriptor.deallocate = false; // Adopt the mapping. Failing create will also invoke the destruction handler.
        decoder = Decoder::create(span, [address = descriptor.address, size = descriptor.size](auto) {
            vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(address), size);
        }, WTF::move(attachments));
    } else
        decoder = Decoder::create(remaining, WTF::move(attachments));

    if (!decoder)
        return;

#if PLATFORM(MAC)
    decoder->setImportanceAssertion(ImportanceAssertion { header });
#endif
    slot.decoder = WTF::move(decoder);
}

} // namespace IPC
