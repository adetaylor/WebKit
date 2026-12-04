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

#include "config.h"
#include "IPCTester.h"

#if ENABLE(IPC_TESTING_API)
#include "Connection.h"
#include "Decoder.h"
#include "IPCConnectionTester.h"
#include "IPCStreamTester.h"
#include "IPCStreamTesterMessages.h"
#include "IPCTesterMessages.h"
#include "IPCTesterPayload.h"
#include "IPCTesterReceiver.h"
#include "IPCTesterReceiverMessages.h"
#if ENABLE(IPC_TESTING_SWIFT)
#include "IPCSwiftStreamTesterCount.h"
#include "IPCSwiftStreamTesterMessages.h"
#include "IPCSwiftWorkQueueTesterMessages.h"
#include "IPCSwiftWorkQueueTesterSupport.h"
#endif
#include "IPCUtilities.h"
#include "IPCWorkQueueTester.h"
#include "IPCWorkQueueTesterMessages.h"
#include "Logging.h"
#include "StreamClientConnection.h"
#include "TestParameter.h"
#include "WebKit-Swift.h"
#include <WebCore/ExceptionData.h>
#include <array>
#include <atomic>
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
#include <wtf/Borrow.h>
#include <wtf/Box.h>
#include <wtf/CallbackAggregator.h>
#include <wtf/CryptographicallyRandomNumber.h>
#include <wtf/MainThread.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/threads/BinarySemaphore.h>

// The tester API.
extern "C" {
// Returns 0 if driver should continue.
typedef int (*WKMessageTestSendMessageFunc)(std::span<const uint8_t> buffer, void* context);
typedef void (*WKMessageTestDriverFunc)(WKMessageTestSendMessageFunc sendMessageFunc, void* context);
}

namespace {
struct SendMessageContext {
    Ref<IPC::Connection> connection;
    std::atomic<bool>& shouldStop;
};

}

extern "C" {

static void defaultTestDriver(WKMessageTestSendMessageFunc sendMessageFunc, void* context)
{
    Vector<uint8_t> data(1000);
    Borrow borrowedData = data;
    for (unsigned i = 0; i < 1000; ++i) {
        cryptographicallyRandomValues(borrowedData->mutableSpan());
        if (sendMessageFunc(borrowedData->span(), context))
            return;
    }
}

static int sendTestMessage(std::span<const uint8_t> buffer, void* context)
{
    auto messageContext = reinterpret_cast<SendMessageContext*>(context);
    if (messageContext->shouldStop)
        return 1;
    Ref testedConnection = messageContext->connection;
    if (!testedConnection->isValid())
        return 1;
    BinarySemaphore semaphore;
    auto decoder = IPC::Decoder::create(buffer, [&semaphore] (std::span<const uint8_t>) { semaphore.signal(); }, { }); // NOLINT
    if (decoder) {
        testedConnection->dispatchIncomingMessageForTesting(makeUniqueRefFromNonNullUniquePtr(WTF::move(decoder)));
        semaphore.wait();
    }
    return 0;
}

}

namespace WebKit {

static WKMessageTestDriverFunc messageTestDriver(String&& driverName)
{
    if (driverName.isEmpty() || driverName == "default"_s)
        driverName = String::fromUTF8(getenv("WEBKIT_MESSAGE_TEST_DEFAULT_DRIVER"));
    if (driverName.isEmpty() || driverName == "default"_s)
        return defaultTestDriver;
    auto testDriver = reinterpret_cast<WKMessageTestDriverFunc>(dlsym(RTLD_DEFAULT, makeUTF8CString(driverName).legacyCStringPointer()));
    RELEASE_ASSERT(testDriver);
    return testDriver;
}

static void runMessageTesting(IPC::Connection& connection, std::atomic<bool>& shouldStop, String&& driverName)
{
    connection.setIgnoreInvalidMessageForTesting();
    SendMessageContext context { connection, shouldStop };
    auto driver = messageTestDriver(WTF::move(driverName));
    driver(sendTestMessage, &context);
}

Ref<IPCTester> IPCTester::create()
{
    return adoptRef(*new IPCTester);
}

IPCTester::IPCTester() = default;

IPCTester::~IPCTester()
{
    stopIfNeeded();
}

void IPCTester::startMessageTesting(IPC::Connection& connection, String&& driverName)
{
    if (!m_testQueue)
        m_testQueue = WorkQueue::create("IPC testing work queue"_s);
    m_testQueue->dispatch([connection = Ref { connection }, &shouldStop = m_shouldStop, driverName = WTF::move(driverName)]() mutable {
        IPC::startTestingIPC();
        runMessageTesting(connection, shouldStop, WTF::move(driverName));
        IPC::stopTestingIPC();
    });
}

void IPCTester::stopMessageTesting(CompletionHandler<void()>&& completionHandler)
{
    stopIfNeeded();
    completionHandler();
}

void IPCTester::createStreamTester(IPC::Connection& connection, IPCStreamTesterIdentifier identifier, IPC::StreamServerConnection::Handle&& serverConnection)
{
    auto addResult = m_streamTesters.ensure(identifier, [&] {
        return IPC::ScopedActiveMessageReceiveQueue<IPCStreamTester> { IPCStreamTester::create(identifier, WTF::move(serverConnection), connection.ignoreInvalidMessageForTesting()) };
    });
    ASSERT_UNUSED(addResult, addResult.isNewEntry || IPC::isTestingIPC());
}

void IPCTester::releaseStreamTester(IPCStreamTesterIdentifier identifier, CompletionHandler<void()>&& completionHandler)
{
    m_streamTesters.remove(identifier);
    completionHandler();
}

void IPCTester::sendSameSemaphoreBack(IPC::Connection& connection, IPC::Semaphore&& semaphore)
{
    connection.send(Messages::IPCTester::SendSameSemaphoreBack(semaphore), 0);
}

void IPCTester::sendSemaphoreBackAndSignalProtocol(IPC::Connection& connection, IPC::Semaphore&& semaphore)
{
    IPC::Semaphore newSemaphore;
    connection.send(Messages::IPCTester::SendSemaphoreBackAndSignalProtocol(newSemaphore), 0);
    if (!semaphore.waitFor(10_s)) {
        ASSERT_IS_TESTING_IPC();
        return;
    }
    newSemaphore.signal();
    // Wait for protocol commit. Otherwise newSemaphore will be destroyed, and the waiter on the other side
    // will fail to wait.
    if (!semaphore.waitFor(10_s)) {
        ASSERT_IS_TESTING_IPC();
        return;
    }
}

void IPCTester::sendSemaphores(Vector<IPC::Semaphore>&& semaphores, CompletionHandler<void(uint64_t)>&& completionHandler)
{
    completionHandler(semaphores.size());
}

void IPCTester::sendAsyncMessageToReceiver(IPC::Connection& connection, uint32_t arg0)
{
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::AsyncMessage(arg0 + 1), [arg0](uint32_t newArg0) {
        ASSERT_UNUSED(arg0, newArg0 == arg0 + 2);
    }, 0);
}

void IPCTester::sendAsyncMessageToReceiverRequestingReply(IPC::Connection& connection, uint32_t arg0, CompletionHandler<void(uint32_t, bool)>&& completionHandler)
{
#if ENABLE(IPC_TESTING_SWIFT)
    constexpr bool usingSwift = true;
#else
    constexpr bool usingSwift = false;
#endif
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::AsyncMessage(arg0 + 1), [completionHandler = WTF::move(completionHandler)](uint32_t newArg0) mutable {
        completionHandler(newArg0, usingSwift);
    }, 0);
}

void IPCTester::sendDeferredReplyMessageToReceiver(IPC::Connection& connection, uint32_t arg0, CompletionHandler<void(uint64_t, bool)>&& completionHandler)
{
#if ENABLE(IPC_TESTING_SWIFT)
    constexpr bool usingSwift = true;
#else
    constexpr bool usingSwift = false;
#endif
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::DeferredReplyMessage(arg0 + 1), [completionHandler = WTF::move(completionHandler)](uint64_t newArg0) mutable {
        completionHandler(newArg0, usingSwift);
    }, 0);
}

void IPCTester::completeDeferredReplyOnReceiver(IPC::Connection& connection, uint32_t arg0)
{
    connection.send(Messages::IPCTesterReceiver::CompleteDeferredReply(arg0), 0);
}

void IPCTester::createConnectionTester(IPC::Connection& connection, IPCConnectionTesterIdentifier identifier, IPC::Connection::Handle&& testedConnectionIdentifier)
{
    auto addResult = m_connectionTesters.ensure(identifier, [&] {
        return IPC::ScopedActiveMessageReceiveQueue<IPCConnectionTester> { IPCConnectionTester::create(connection, identifier, WTF::move(testedConnectionIdentifier)) };
    });
    ASSERT_UNUSED(addResult, addResult.isNewEntry || IPC::isTestingIPC());
}

void IPCTester::createConnectionTesterAndSendAsyncMessages(IPC::Connection& connection, IPCConnectionTesterIdentifier identifier, IPC::Connection::Handle&& testedConnectionIdentifier, uint32_t messageCount)
{
    auto addResult = m_connectionTesters.ensure(identifier, [&] {
        return IPC::ScopedActiveMessageReceiveQueue<IPCConnectionTester> { IPCConnectionTester::create(connection, identifier, WTF::move(testedConnectionIdentifier)) };
    });
    if (!addResult.isNewEntry) {
        ASSERT_IS_TESTING_IPC();
        return;
    }
    addResult.iterator->value->sendAsyncMessages(messageCount);
}

void IPCTester::releaseConnectionTester(IPCConnectionTesterIdentifier identifier, CompletionHandler<void()>&& completionHandler)
{
    m_connectionTesters.remove(identifier);
    completionHandler();
}

void IPCTester::asyncPing(uint32_t value, CompletionHandler<void(uint32_t)>&& completionHandler)
{
    completionHandler(value + 1);
}

void IPCTester::syncPing(IPC::Connection&, uint32_t value, CompletionHandler<void(uint32_t)>&& completionHandler)
{
    completionHandler(value + 1);
}

void IPCTester::syncPingEmptyReply(IPC::Connection&, uint32_t value, CompletionHandler<void()>&& completionHandler)
{
    UNUSED_PARAM(value);
    completionHandler();
}

void IPCTester::asyncOptionalExceptionData(IPC::Connection&, bool sendEngaged, CompletionHandler<void(std::optional<WebCore::ExceptionData>, String)>&& completionHandler)
{
    if (sendEngaged) {
        completionHandler(WebCore::ExceptionData { WebCore::ExceptionCode::WrongDocumentError, "m"_s }, "a"_s);
        return;
    }
    completionHandler(std::nullopt, "b"_s);
}

void IPCTester::stopIfNeeded()
{
    if (RefPtr testQueue = m_testQueue) {
        m_shouldStop = true;
        testQueue->dispatchSync([] { });
        m_testQueue = nullptr;
    }
}

void IPCTester::emptyMessageWithReply(CompletionHandler<void(uint64_t)>&& completionHandler)
{
    completionHandler(0x1);
}

void IPCTester::checkTestParameter(IPC::Connection& connection, TestParameter param)
{
    MESSAGE_CHECK_WITH_MESSAGE_BASE(param.value < 100, connection, "Test parameter must be less than 100");
}

static bool nodesAreEqual(const IPCTesterNode& a, const IPCTesterNode& b)
{
    if (a.name() != b.name() || a.children().size() != b.children().size())
        return false;
    for (size_t i = 0; i < a.children().size(); ++i) {
        if (!nodesAreEqual(a.children()[i], b.children()[i]))
            return false;
    }
    return true;
}

// Sends IPCTesterReceiver in the WebContent process messages that it takes as C++ types and as Swift
// types, and replies with the names of the messages whose replies differ from what IPCTesterPayload.h
// says they should be.
void IPCTester::sendSwiftTypesMessagesToReceiver(IPC::Connection& connection, CompletionHandler<void(String&&)>&& completionHandler)
{
    auto failures = Box<Vector<String>>::create();
    Ref aggregator = CallbackAggregator::create([failures, completionHandler = WTF::move(completionHandler)] mutable {
        completionHandler(makeStringByJoining(failures->span(), ", "_s));
    });
    auto check = [failures](bool passed, ASCIILiteral description) {
        if (!passed)
            failures->append(description);
    };

    auto latin1 = String::fromLatin1("caf\xe9");
    auto utf16 = String::fromUTF8("caf\xc3\xa9 \xe2\x98\xba \xf0\x9f\x98\x80");

    IPCTesterInner inner { -5, "inner"_s };
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TransformInner(inner), [aggregator, check, inner](IPCTesterInner&& reply) {
        check(reply == IPCTesterInner { 5, inner.label }, "TransformInner"_s);
    }, 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TransformInnerSwift(inner), [aggregator, check, inner](IPCTesterInner&& reply) {
        check(reply == ipcTesterTransformed(inner), "TransformInnerSwift"_s);
    }, 0);

    Vector<IPCTesterPayload> payloads;
    payloads.append(IPCTesterPayload {
        .flag = true,
        .u8 = 0xFE,
        .u16 = 0xFFFF,
        .u32 = 123456789,
        .u64 = 0x123456789ABCDEF0,
        .i8 = std::numeric_limits<int8_t>::min(),
        .i16 = -2,
        .i32 = std::numeric_limits<int32_t>::max(),
        .i64 = 42,
        .f = 1.5f,
        .d = -0.25,
        .text = "Hello, world"_s,
        .nullText = { },
        .numbers = { 1, 2, 3, 0xFFFFFFFF },
        .strings = { "a"_s, latin1, utf16, emptyString(), String() },
        .color = IPCTesterColor::Blue,
        .flags = { IPCTesterFlag::First, IPCTesterFlag::Third },
        .choice = IPCTesterChoice::Yes,
        .inner = { 7, "inner"_s },
        .inners = { { -1, utf16 }, { 0, String() } },
        .variant = IPCTesterInner { 3, "variant"_s },
        .identifier = IPCConnectionTesterIdentifier::generate(),
    });
    payloads.append(IPCTesterPayload {
        .u64 = std::numeric_limits<uint64_t>::max(),
        .i64 = std::numeric_limits<int64_t>::min(),
        .text = emptyString(),
        .flags = { IPCTesterFlag::First, IPCTesterFlag::Second },
        .variant = std::numeric_limits<uint64_t>::max(),
    });
    payloads.append(IPCTesterPayload {
        .text = latin1,
        .color = IPCTesterColor::Red,
        .flags = { IPCTesterFlag::Second },
        .variant = utf16,
    });
    for (auto& payload : payloads) {
        connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TransformPayloadSwift(payload), [aggregator, check, payload](IPCTesterPayload&& reply) {
            check(reply == ipcTesterTransformed(payload), "TransformPayloadSwift"_s);
        }, 0);
    }

    auto syncResult = connection.sendSync(Messages::IPCTesterReceiver::TransformPayloadSynchronouslySwift(payloads[0]), 0);
    check(syncResult.succeeded() && std::get<0>(syncResult.reply()) == ipcTesterTransformed(payloads[0]), "TransformPayloadSynchronouslySwift"_s);

    Ref node = IPCTesterNode::create("root"_s, { IPCTesterNode::create("first"_s, { }), IPCTesterNode::create(String { utf16 }, { IPCTesterNode::create("grandchild"_s, { }) }) });
    RefPtr link = IPCTesterNode::create("link"_s, { IPCTesterNode::create("child"_s, { }) });
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TransformNodeSwift(node, link), [aggregator, check, node](RefPtr<IPCTesterNode>&& mirrored, uint32_t nodeCount) {
        check(mirrored && nodesAreEqual(*mirrored, ipcTesterMirrored(node)), "TransformNodeSwift mirrored"_s);
        check(nodeCount == 6, "TransformNodeSwift nodeCount"_s);
    }, 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TransformNodeSwift(node, nullptr), [aggregator, check](RefPtr<IPCTesterNode>&& mirrored, uint32_t nodeCount) {
        check(!mirrored, "TransformNodeSwift without link mirrored"_s);
        check(nodeCount == 4, "TransformNodeSwift without link nodeCount"_s);
    }, 0);

    auto identifier = IPCConnectionTesterIdentifier::generate();
    IPCTesterVariant variant = IPCTesterInner { -9, String() };
    auto expectedDescription = ipcTesterDescription(IPCTesterColor::Green, { IPCTesterFlag::First, IPCTesterFlag::Second }, IPCTesterChoice::No, identifier, variant, true);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::DescribeSwift(IPCTesterColor::Green, { IPCTesterFlag::First, IPCTesterFlag::Second }, IPCTesterChoice::No, identifier, variant, true), [aggregator, check, expectedDescription](String&& description) {
        check(description == expectedDescription, "DescribeSwift"_s);
    }, 0);

    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::HalveEvenNumberSwift(10), [aggregator, check](uint32_t half) {
        check(half == 5, "HalveEvenNumberSwift"_s);
    }, 0);

    connection.send(Messages::IPCTesterReceiver::RecordSwift("one"_s), 0);
    connection.send(Messages::IPCTesterReceiver::RecordSwift(String()), 0);
    connection.send(Messages::IPCTesterReceiver::RecordSwift(latin1), 0);
    connection.send(Messages::IPCTesterReceiver::RecordSwift(utf16), 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TakeRecordedSwift(), [aggregator, check, latin1, utf16](Vector<String>&& texts) {
        check(texts == Vector<String> { "one"_s, String(), latin1, utf16 } && texts[1].isNull(), "TakeRecordedSwift"_s);
    }, 0);
    connection.send(Messages::IPCTesterReceiver::RecordSwift("two"_s), 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::ClearRecordedSwift(), [aggregator] { }, 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TakeRecordedSwift(), [aggregator, check](Vector<String>&& texts) {
        check(texts.isEmpty(), "ClearRecordedSwift"_s);
    }, 0);

    Vector<AtomString> atoms { AtomString { "one"_s }, nullAtom(), AtomString { latin1 }, AtomString { utf16 } };
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::ReverseAtomsSwift(atoms), [aggregator, check, atoms](Vector<AtomString>&& reversed) {
        check(reversed == Vector<AtomString> { atoms[3], atoms[2], atoms[1], atoms[0] } && reversed[2].isNull(), "ReverseAtomsSwift"_s);
    }, 0);

#if ENABLE(IPC_TESTING_SWIFT)
    constexpr bool usingSwift = true;
#else
    constexpr bool usingSwift = false;
#endif
    // Swift has no String with an unpaired surrogate, so it decodes one as U+FFFD.
    const std::array<char16_t, 2> loneSurrogate { 0xD800, 'x' };
    const std::array<char16_t, 2> replacedLoneSurrogate { 0xFFFD, 'x' };
    Vector<std::pair<String, String>> textsAndRoundTrips {
        { String(), String() },
        { emptyString(), emptyString() },
        { "abc"_s, "abc"_s },
        { latin1, latin1 },
        { utf16, utf16 },
        { String(std::span { loneSurrogate }), String(std::span { usingSwift ? replacedLoneSurrogate : loneSurrogate }) },
    };
    for (auto& [text, expected] : textsAndRoundTrips) {
        connection.sendWithAsyncReply(Messages::IPCTesterReceiver::RoundTripStringThroughCxxSwift(text), [aggregator, check, expected](String&& roundTripped, uint32_t cxxLength, bool cxxIsNull, bool cxxIs8Bit) {
            check(roundTripped == expected && roundTripped.isNull() == expected.isNull() && cxxLength == expected.length() && cxxIsNull == expected.isNull() && cxxIs8Bit == expected.is8Bit(), "RoundTripStringThroughCxxSwift"_s);
        }, 0);
    }

    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::HalveEvenNumberSyncHandlerSwift(10), [aggregator, check](uint32_t half) {
        check(half == 5, "HalveEvenNumberSyncHandlerSwift"_s);
    }, 0);
    auto syncHandlerResult = connection.sendSync(Messages::IPCTesterReceiver::TransformPayloadSyncHandlerSwift(payloads[0]), 0);
    check(syncHandlerResult.succeeded() && std::get<0>(syncHandlerResult.reply()) == ipcTesterTransformed(payloads[0]), "TransformPayloadSyncHandlerSwift"_s);
    connection.send(Messages::IPCTesterReceiver::RecordSyncHandlerSwift("three"_s), 0);
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::TakeRecordedSwift(), [aggregator, check](Vector<String>&& texts) {
        check(texts == Vector<String> { "three"_s }, "RecordSyncHandlerSwift"_s);
    }, 0);

    // Below 4096 bytes a SharedBuffer is sent inline, and from 4096 in shared memory.
    for (size_t size : { 0, 1, 4095, 4096, 10000 }) {
        Vector<uint8_t> bytes(size);
        for (size_t index = 0; index < size; ++index)
            bytes[index] = static_cast<uint8_t>(index * 7);
        RefPtr<WebCore::SharedBuffer> buffer = WebCore::SharedBuffer::create(WTF::move(bytes));
        connection.sendWithAsyncReply(Messages::IPCTesterReceiver::RoundTripBufferSwift(buffer), [aggregator, check, buffer](RefPtr<WebCore::SharedBuffer>&& roundTripped, uint64_t size) {
            check(roundTripped && size == buffer->size() && equalSpans(roundTripped->span(), buffer->span()), "RoundTripBufferSwift"_s);
        }, 0);
    }
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::RoundTripBufferSwift(nullptr), [aggregator, check](RefPtr<WebCore::SharedBuffer>&& roundTripped, uint64_t size) {
        check(!roundTripped && !size, "RoundTripBufferSwift null"_s);
    }, 0);

    Vector<std::pair<String, uint32_t>> pairs { { "one"_s, 1 }, { String(), 2 }, { latin1, 3 }, { utf16, 4 } };
    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::SwapPairsSwift(pairs), [aggregator, check, pairs](Vector<std::pair<uint32_t, String>>&& swapped) {
        bool matches = swapped.size() == pairs.size();
        for (size_t index = 0; matches && index < pairs.size(); ++index)
            matches = swapped[index].first == pairs[index].second && swapped[index].second == pairs[index].first && swapped[index].second.isNull() == pairs[index].first.isNull();
        check(matches, "SwapPairsSwift"_s);
    }, 0);

    connection.sendWithAsyncReply(Messages::IPCTesterReceiver::EnabledMessageSwift(21), [aggregator, check](uint32_t doubled) {
        check(doubled == 42, "EnabledMessageSwift"_s);
    }, 0);
}

// Connection::addMessageReceiver() refs its receiver on the connection's queue, but IPCTesterReceiver's
// message receiver is only RefCounted, so is registered through this, which forwards on the main thread.
class MainThreadMessageReceiver final : public IPC::MessageReceiver, public ThreadSafeRefCounted<MainThreadMessageReceiver, WTF::DestructionThread::Main> {
public:
    static Ref<MainThreadMessageReceiver> create(Ref<IPC::MessageReceiver>&& receiver)
    {
        return adoptRef(*new MainThreadMessageReceiver(WTF::move(receiver)));
    }

    void ref() const final { ThreadSafeRefCounted::ref(); }
    void deref() const final { ThreadSafeRefCounted::deref(); }

    void didReceiveMessage(IPC::Connection& connection, IPC::Decoder& decoder) final
    {
        assertIsMainThread();
        m_receiver->didReceiveMessage(connection, decoder);
    }

    void didReceiveSyncMessage(IPC::Connection& connection, IPC::Decoder& decoder, UniqueRef<IPC::Encoder>& replyEncoder) final
    {
        assertIsMainThread();
        m_receiver->didReceiveSyncMessage(connection, decoder, replyEncoder);
    }

private:
    explicit MainThreadMessageReceiver(Ref<IPC::MessageReceiver>&& receiver)
        : m_receiver(WTF::move(receiver))
    {
    }

    const Ref<IPC::MessageReceiver> m_receiver;
};

void IPCTester::addReceiverForSwiftTypesTesting(IPC::Connection& connection, CompletionHandler<void(bool)>&& completionHandler)
{
    if (!m_threadSafeReceiverForSwiftTypesTesting) {
#if ENABLE(IPC_TESTING_SWIFT)
#if USE(SWIFT_EMBEDDED)
        m_receiverForSwiftTypesTesting = WTF::makeUniqueWithoutFastMallocCheck<IPCTesterReceiver>(makeIPCTesterReceiver());
#else
        m_receiverForSwiftTypesTesting = WTF::makeUniqueWithoutFastMallocCheck<IPCTesterReceiver>(IPCTesterReceiver::init());
#endif
        m_threadSafeReceiverForSwiftTypesTesting = MainThreadMessageReceiver::create(m_receiverForSwiftTypesTesting->getMessageReceiver());
#else
        m_receiverForSwiftTypesTesting = IPCTesterReceiver::create();
        m_threadSafeReceiverForSwiftTypesTesting = MainThreadMessageReceiver::create(*m_receiverForSwiftTypesTesting);
#endif
    }
    connection.addMessageReceiver(RunLoop::mainSingleton(), protect(*m_threadSafeReceiverForSwiftTypesTesting), Messages::IPCTesterReceiver::messageReceiverName());
#if ENABLE(IPC_TESTING_SWIFT)
    completionHandler(true);
#else
    completionHandler(false);
#endif
}

void IPCTester::removeReceiverForSwiftTypesTesting(IPC::Connection& connection, CompletionHandler<void()>&& completionHandler)
{
    connection.removeMessageReceiver(Messages::IPCTesterReceiver::messageReceiverName());
    completionHandler();
}

#if PLATFORM(COCOA)
void IPCTester::describeControl(Ref<WebCore::ControlPart>&& part, const WebCore::ControlStyle& style, CompletionHandler<void(String&&)>&& completionHandler)
{
    completionHandler(ipcTesterDescription(part, style));
}

void IPCTester::describeSystemImage(Ref<WebCore::SystemImage>&& image, CompletionHandler<void(String&&)>&& completionHandler)
{
    completionHandler(ipcTesterDescription(image));
}

void IPCTester::describeFilter(Ref<WebCore::Filter>&& filter, CompletionHandler<void(String&&)>&& completionHandler)
{
    completionHandler(ipcTesterDescription(filter));
}
#endif

#if ENABLE(IPC_TESTING_SWIFT)

namespace {

// The client end of a stream connection whose server end is in this process. It is only sent replies.
class InProcessStreamConnectionClient final : public IPC::Connection::Client, public RefCounted<InProcessStreamConnectionClient> {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(InProcessStreamConnectionClient);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(InProcessStreamConnectionClient);
public:
    static Ref<InProcessStreamConnectionClient> create() { return adoptRef(*new InProcessStreamConnectionClient); }

    void ref() const final { RefCounted::ref(); }
    void deref() const final { RefCounted::deref(); }

private:
    void didClose(IPC::Connection&) final { }
    void didReceiveInvalidMessage(IPC::Connection&, IPC::MessageName, const Vector<uint32_t>&) final { }
};

// A message to IPCSwiftStreamTester without a reply, with arbitrary bytes for arguments. It goes out of stream, where
// its decoder ends with it: in the stream buffer, bytes the receiver doesn't decode would be read as the next message.
template<IPC::MessageName messageName>
struct ArbitrarySwiftStreamTesterMessage {
    static constexpr bool isSync = false;
    static constexpr bool isStreamEncodable = false;
    static constexpr bool isStreamBatched = false;
    static constexpr IPC::MessageName name() { return messageName; }

    template<typename Encoder> void encode(Encoder& encoder)
    {
        for (auto byte : bytes)
            encoder << byte;
    }

    Vector<uint8_t> bytes;
};

template<IPC::MessageName messageName>
IPC::Error sendArbitrarySwiftStreamTesterMessage(IPC::StreamClientConnection& connection, IPCStreamTesterIdentifier identifier, Vector<uint8_t>&& bytes)
{
    return connection.send(ArbitrarySwiftStreamTesterMessage<messageName> { WTF::move(bytes) }, identifier);
}

// RecordTextSwift whose is8Bit flag is not a bool, whichever bytes follow it in the stream buffer.
struct MalformedRecordTextSwift {
    static constexpr bool isSync = false;
    static constexpr bool isStreamEncodable = true;
    static constexpr bool isStreamBatched = false;
    static constexpr IPC::MessageName name() { return IPC::MessageName::IPCSwiftStreamTester_RecordTextSwift; }

    template<typename Encoder> void encode(Encoder& encoder)
    {
        encoder << static_cast<uint32_t>(1) << static_cast<uint8_t>(2);
    }
};

}

// Sends IPCSwiftStreamTester messages through the stream buffer, which the IPC testing API can't, since it sends
// stream messages out of stream. Replies with the names of the checks that failed.
void IPCTester::sendSwiftStreamMessagesInProcess(CompletionHandler<void(String&&)>&& completionHandler)
{
    Vector<String> failures;
    auto check = [&failures](bool passed, ASCIILiteral description) {
        if (!passed)
            failures.append(description);
    };

    constexpr unsigned bufferSizeLog2 = 9;
    auto connectionPair = IPC::StreamClientConnection::create(bufferSizeLog2, 2_s);
    if (!connectionPair) {
        completionHandler("StreamClientConnection::create"_s);
        return;
    }
    Ref streamConnection = WTF::move(connectionPair->streamConnection);
    auto identifier = IPCStreamTesterIdentifier::generate();
    RefPtr tester = IPCStreamTester::create(identifier, WTF::move(connectionPair->connectionHandle), false);
    Ref client = InProcessStreamConnectionClient::create();
    streamConnection->open(client);

    // Enough messages to wrap around the stream buffer.
    uint32_t expectedDigest = 0;
    for (uint32_t value = 1; value <= 100; ++value) {
        check(streamConnection->send(Messages::IPCSwiftStreamTester::Record(value), identifier) == IPC::Error::NoError, "Record"_s);
        expectedDigest = expectedDigest * 31 + value;
    }
    for (const auto& text : { String("ascii"_s), String::fromLatin1("caf\xe9"), String::fromUTF8("\xe6\x97\xa5\xe6\x9c\xac \xe2\x98\xba") }) {
        check(streamConnection->send(Messages::IPCSwiftStreamTester::RecordTextSwift(text), identifier) == IPC::Error::NoError, "RecordTextSwift"_s);
        auto utf8 = makeUTF8CString(text);
        for (auto byte : utf8.span())
            expectedDigest = expectedDigest * 31 + static_cast<uint8_t>(byte);
        expectedDigest *= 31;
    }
    auto digest = streamConnection->sendSync(Messages::IPCSwiftStreamTester::TakeRecordedDigest(), identifier);
    check(digest.succeeded() && std::get<0>(digest.reply()) == expectedDigest, "TakeRecordedDigest"_s);

    auto digestSwift = streamConnection->sendSync(Messages::IPCSwiftStreamTester::TakeRecordedDigestSwift(), identifier);
    check(digestSwift.succeeded() && !std::get<0>(digestSwift.reply()), "TakeRecordedDigestSwift"_s);

    // Vectors of trivially copyable primitives, which Swift decodes as blocks.
    for (size_t count : { 0, 1, 7, 100 }) {
        Vector<uint16_t> shorts;
        Vector<uint32_t> words;
        Vector<int64_t> longs;
        Vector<double> doubles;
        for (size_t i = 0; i < count; ++i) {
            shorts.append(static_cast<uint16_t>(i * 7));
            words.append(static_cast<uint32_t>(i * 0x01010101));
            longs.append(-static_cast<int64_t>(i) * 1000003);
            doubles.append(static_cast<double>(i) / 3);
        }
        uint64_t expected = 0;
        auto mix = [&expected](uint64_t value) {
            expected = expected * 31 + value;
        };
        mix(shorts.size());
        for (auto value : shorts)
            mix(value);
        mix(words.size());
        for (auto value : words)
            mix(value);
        mix(longs.size());
        for (auto value : longs)
            mix(static_cast<uint64_t>(value));
        mix(doubles.size());
        for (auto value : doubles)
            mix(std::bit_cast<uint64_t>(value));
        auto digest = streamConnection->sendSync(Messages::IPCSwiftStreamTester::DigestVectorsSwift(shorts, words, longs, doubles), identifier);
        check(digest.succeeded() && std::get<0>(digest.reply()) == expected, "DigestVectorsSwift"_s);
    }

    // Replies that fit in the stream buffer, and one that has to be sent out of stream.
    for (uint32_t count : { 0u, 1u, 3u, 300u }) {
        StringBuilder expected;
        for (uint32_t i = 0; i < count; ++i)
            expected.append("abc"_s);
        auto repeated = streamConnection->sendSync(Messages::IPCSwiftStreamTester::RepeatTextSwift("abc"_s, count), identifier);
        check(repeated.succeeded() && std::get<0>(repeated.reply()) == expected.toString(), "RepeatTextSwift"_s);
    }
    auto repeatedNull = streamConnection->sendSync(Messages::IPCSwiftStreamTester::RepeatTextSwift(String(), 2), identifier);
    check(repeatedNull.succeeded() && std::get<0>(repeatedNull.reply()).isNull(), "RepeatTextSwift null"_s);

    // Asynchronous replies, sent at once, later, and dropped for the default reply.
    auto sendAdd = [&]<typename Message>(Message&& message, std::optional<bool> sendDeferredReply, uint32_t expected, ASCIILiteral description) {
        auto sum = std::make_shared<std::optional<uint32_t>>();
        auto replyID = streamConnection->sendWithAsyncReply(std::forward<Message>(message), [sum](uint32_t reply) {
            *sum = reply;
        }, identifier);
        if (sendDeferredReply)
            check(streamConnection->send(Messages::IPCSwiftStreamTester::CompleteDeferredAddSwift(*sendDeferredReply), identifier) == IPC::Error::NoError, description);
        check(replyID && streamConnection->waitForAsyncReplyAndDispatchImmediately<std::remove_cvref_t<Message>>(*replyID) == IPC::Error::NoError, description);
        check(*sum == expected, description);
    };
    sendAdd(Messages::IPCSwiftStreamTester::AddSwift(40, 2), std::nullopt, 42, "AddSwift"_s);
    sendAdd(Messages::IPCSwiftStreamTester::DeferAddSwift(40, 2), true, 42, "DeferAddSwift"_s);
    sendAdd(Messages::IPCSwiftStreamTester::DeferAddSwift(40, 2), false, 0, "DeferAddSwift dropped"_s);

    // A malformed message invalidates the stream connection, so nothing more is answered.
    check(streamConnection->send(MalformedRecordTextSwift { }, identifier) == IPC::Error::NoError, "MalformedRecordTextSwift"_s);
    auto afterMalformed = streamConnection->sendSync(Messages::IPCSwiftStreamTester::TakeRecordedDigest(), identifier);
    check(!afterMalformed.succeeded(), "TakeRecordedDigest after MalformedRecordTextSwift"_s);

    streamConnection->invalidate();
    Ref protectedTester = tester.releaseNonNull();
    protectedTester->stopListeningForIPC(protectedTester.copyRef());
    check(protectedTester->invalidMessageCount() == 1, "invalid message count"_s);
    completionHandler(makeStringByJoining(failures.span(), ", "_s));
}

// Sends IPCSwiftStreamTester each of its messages with arbitrary arguments through the stream buffer, each on a new
// stream connection, then checks with TakeRecordedDigest whether the connection accepted it or rejected it as malformed.
// The arguments are a valid encoding, then that encoding cut short, then random bytes, in turn. Replies with how many
// were accepted and rejected, and with the iterations where neither happened.
void IPCTester::fuzzSwiftStreamReceiver(uint64_t seed, uint32_t iterations, CompletionHandler<void(uint32_t, uint32_t, String&&)>&& completionHandler)
{
    // The messages without replies, since the arguments are sent without a reply ID.
    static constexpr std::array messageNames {
        IPC::MessageName::IPCSwiftStreamTester_Record,
        IPC::MessageName::IPCSwiftStreamTester_RecordTextSwift,
        IPC::MessageName::IPCSwiftStreamTester_CompleteDeferredAddSwift,
        IPC::MessageName::IPCSwiftStreamTester_BenchFourValues,
        IPC::MessageName::IPCSwiftStreamTester_BenchEmptySwift,
        IPC::MessageName::IPCSwiftStreamTester_BenchFourValuesSwift,
        IPC::MessageName::IPCSwiftStreamTester_BenchStringSwift,
        IPC::MessageName::IPCSwiftStreamTester_BenchVectorSwift,
    };
    static constexpr std::array senders {
        &sendArbitrarySwiftStreamTesterMessage<messageNames[0]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[1]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[2]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[3]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[4]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[5]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[6]>,
        &sendArbitrarySwiftStreamTesterMessage<messageNames[7]>,
    };
    static_assert(senders.size() == messageNames.size());
    uint64_t state = seed ? seed : 1;
    auto random = [&state] {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        return state;
    };

    uint32_t accepted = 0;
    uint32_t rejected = 0;
    Vector<String> failures;

    // A message that decodes, but fails the handler's message check.
    {
        auto connectionPair = IPC::StreamClientConnection::create(9, 2_s);
        if (!connectionPair) {
            completionHandler(0, 0, "create"_s);
            return;
        }
        Ref streamConnection = WTF::move(connectionPair->streamConnection);
        auto identifier = IPCStreamTesterIdentifier::generate();
        RefPtr tester = IPCStreamTester::create(identifier, WTF::move(connectionPair->connectionHandle), false);
        Ref client = InProcessStreamConnectionClient::create();
        streamConnection->open(client);
        auto reply = streamConnection->sendSync(Messages::IPCSwiftStreamTester::RepeatTextSwift("a"_s, 5000), identifier);
        streamConnection->invalidate();
        Ref protectedTester = tester.releaseNonNull();
        protectedTester->stopListeningForIPC(protectedTester.copyRef());
        if (reply.succeeded() || protectedTester->invalidMessageCount() != 1)
            failures.append("RepeatTextSwift message check"_s);
    }

    for (uint32_t iteration = 0; iteration < iterations; ++iteration) {
        // A rejected message invalidates the connection, which the next sync message waits for until it times out.
        auto connectionPair = IPC::StreamClientConnection::create(9, 250_ms);
        if (!connectionPair) {
            failures.append(makeString("create "_s, iteration));
            break;
        }
        Ref streamConnection = WTF::move(connectionPair->streamConnection);
        auto identifier = IPCStreamTesterIdentifier::generate();
        RefPtr tester = IPCStreamTester::create(identifier, WTF::move(connectionPair->connectionHandle), false);
        Ref client = InProcessStreamConnectionClient::create();
        streamConnection->open(client);

        // A valid-looking prefix: a small count or length, a bool, then text, then more small values.
        Vector<uint8_t> valid { 3, 0, 0, 0, 1, 'a', 'b', 'c', 2, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0 };
        Vector<uint8_t> bytes;
        switch (iteration % 3) {
        case 0:
            bytes = valid;
            break;
        case 1:
            bytes = valid.subvector(0, random() % valid.size());
            break;
        default:
            for (size_t count = random() % 64; count; --count)
                bytes.append(static_cast<uint8_t>(random()));
            break;
        }
        auto index = random() % messageNames.size();
        auto messageName = messageNames[index];
        bool sent = senders[index](streamConnection, identifier, WTF::move(bytes)) == IPC::Error::NoError;
        auto reply = streamConnection->sendSync(Messages::IPCSwiftStreamTester::TakeRecordedDigest(), identifier);

        streamConnection->invalidate();
        Ref protectedTester = tester.releaseNonNull();
        protectedTester->stopListeningForIPC(protectedTester.copyRef());
        if (sent && reply.succeeded() && !protectedTester->invalidMessageCount())
            ++accepted;
        else if (sent && !reply.succeeded() && protectedTester->invalidMessageCount() == 1)
            ++rejected;
        else
            failures.append(makeString(iteration, ' ', IPC::description(messageName)));
    }
    completionHandler(accepted, rejected, makeStringByJoining(failures.span(), ", "_s));
}

// Times sending messageCount messages of one shape through the stream buffer, from this process, to IPCStreamTester's
// C++ handlers or IPCSwiftStreamTester's Swift ones, until the last one has been handled. The stream buffer is large
// enough that the time is the server's dispatch rather than the client waiting for room. Replies with 0 on failure.
void IPCTester::benchmarkStreamDispatch(uint32_t kind, bool swift, uint32_t messageCount, CompletionHandler<void(uint64_t)>&& completionHandler)
{
    constexpr unsigned bufferSizeLog2 = 20;
    auto connectionPair = IPC::StreamClientConnection::create(bufferSizeLog2, 10_s);
    if (!connectionPair) {
        completionHandler(0);
        return;
    }
    Ref streamConnection = WTF::move(connectionPair->streamConnection);
    auto identifier = IPCStreamTesterIdentifier::generate();
    RefPtr tester = IPCStreamTester::create(identifier, WTF::move(connectionPair->connectionHandle), false);
    Ref client = InProcessStreamConnectionClient::create();
    streamConnection->open(client);

    String text = "0123456789abcdef"_s;
    String text16 = String::fromUTF8("0123456789abcde\xe2\x98\xba");
    Vector<uint32_t> values;
    values.fill(7, 16);
    bool succeeded = true;
    auto sendOne = [&](uint32_t index) {
        IPC::Error error = IPC::Error::NoError;
        switch (kind) {
        case 0:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchEmptySwift(), identifier) : streamConnection->send(Messages::IPCStreamTester::EmptyMessage(), identifier);
            break;
        case 1:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchFourValuesSwift(index, 1, 2, 3), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchFourValues(index, 1, 2, 3), identifier);
            break;
        case 2:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchStringSwift(text), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchString(text), identifier);
            break;
        case 3:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchVectorSwift(values), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchVector(values), identifier);
            break;
        case 4:
            if (swift) {
                auto result = streamConnection->sendSync(Messages::IPCSwiftStreamTester::BenchSyncSwift(index), identifier);
                succeeded &= result.succeeded() && std::get<0>(result.reply()) == index;
            } else {
                auto result = streamConnection->sendSync(Messages::IPCStreamTester::BenchSync(index), identifier);
                succeeded &= result.succeeded() && std::get<0>(result.reply()) == index;
            }
            break;
        case 7:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchStringSwift(text16), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchString(text16), identifier);
            break;
        case 6:
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchEnabledFourValuesSwift(index, 1, 2, 3), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchEnabledFourValues(index, 1, 2, 3), identifier);
            break;
        case 5:
            // Swift taking C++ types.
            error = swift ? streamConnection->send(Messages::IPCSwiftStreamTester::BenchFourValues(index, 1, 2, 3), identifier) : streamConnection->send(Messages::IPCStreamTester::BenchFourValues(index, 1, 2, 3), identifier);
            break;
        default:
            succeeded = false;
        }
        succeeded &= error == IPC::Error::NoError;
    };
    auto waitUntilHandled = [&] {
        succeeded &= streamConnection->sendSync(Messages::IPCStreamTester::SyncMessage(0), identifier).succeeded();
    };

    for (uint32_t index = 0; index < 1000; ++index)
        sendOne(index);
    waitUntilHandled();
    auto start = MonotonicTime::now();
    for (uint32_t index = 0; index < messageCount; ++index)
        sendOne(index);
    waitUntilHandled();
    auto elapsed = MonotonicTime::now() - start;

    streamConnection->invalidate();
    Ref protectedTester = tester.releaseNonNull();
    protectedTester->stopListeningForIPC(protectedTester.copyRef());
    completionHandler(succeeded ? static_cast<uint64_t>(elapsed.nanoseconds()) : 0);
}

void IPCTester::swiftStreamTesterCount(CompletionHandler<void(uint32_t)>&& completionHandler)
{
    completionHandler(WebKit::swiftStreamTesterCount());
}

static WorkQueue& swiftWorkQueueTesterQueue()
{
    static NeverDestroyed<Ref<WorkQueue>> queue = WorkQueue::create("org.webkit.IPCSwiftWorkQueueTester"_s);
    return queue.get();
}

static std::atomic<unsigned> liveSwiftWorkQueueTesters;

bool isOnSwiftWorkQueueTesterQueue()
{
    return !isMainRunLoop() && swiftWorkQueueTesterQueue().isCurrent();
}

void didCreateSwiftWorkQueueTester()
{
    ++liveSwiftWorkQueueTesters;
}

void didDestroySwiftWorkQueueTester()
{
    --liveSwiftWorkQueueTesters;
}

// Registers a new IPCSwiftWorkQueueTester for the messages to identifier on this connection. The connection keeps its
// forwarder, which keeps it, until removeSwiftWorkQueueTester().
void IPCTester::addSwiftWorkQueueTester(IPC::Connection& connection, uint64_t identifier, CompletionHandler<void()>&& completionHandler)
{
    // Destination 0 would match the messages to every destination.
    if (identifier) {
#if USE(SWIFT_EMBEDDED)
        Ref forwarder = makeIPCSwiftWorkQueueTester().getMessageReceiver();
#else
        Ref forwarder = IPCSwiftWorkQueueTester::init().getMessageReceiver();
#endif
        forwarder->startReceivingMessages(connection, swiftWorkQueueTesterQueue(), identifier);
    }
    completionHandler();
}

void IPCTester::removeSwiftWorkQueueTester(IPC::Connection& connection, uint64_t identifier, CompletionHandler<void()>&& completionHandler)
{
    connection.removeWorkQueueMessageReceiver(Messages::IPCSwiftWorkQueueTester::messageReceiverName(), identifier);
    completionHandler();
}

// The number of IPCSwiftWorkQueueTesters alive once the messages already on their queue have been handled.
void IPCTester::swiftWorkQueueTesterCount(CompletionHandler<void(uint32_t)>&& completionHandler)
{
    swiftWorkQueueTesterQueue().dispatchSync([] { });
    completionHandler(liveSwiftWorkQueueTesters.load());
}

// Times what a connection's receive queue does on the work queue for each of messageCount messages of one shape, decoding
// the message, dispatching it and running the handler, for IPCWorkQueueTester's C++ handlers or IPCSwiftWorkQueueTester's
// Swift ones. The messages are encoded once, and their decoders made, beforehand. The connection is invalidated before
// dispatch, so the C++ and Swift replies are both dropped where they would be sent. Kinds 0-3 are an empty message, four
// uint32_t, a 16-character String and an async uint64_t reply, which Swift takes as C++ types; kinds 4-8 are an empty
// message, four uint32_t, a 16-character String, a 16-element Vector<uint32_t> and an async uint64_t reply, which Swift
// takes as Swift types. Replies with 0 on failure.
void IPCTester::benchmarkWorkQueueDispatch(uint32_t kind, bool swift, uint32_t messageCount, CompletionHandler<void(uint64_t)>&& completionHandler)
{
    auto connectionIdentifiers = IPC::Connection::createConnectionIdentifierPair();
    if (!connectionIdentifiers || kind > 8) {
        completionHandler(0);
        return;
    }
    Ref connection = IPC::Connection::createServerConnection(WTF::move(connectionIdentifiers->server));
    connection->invalidate();

    constexpr uint64_t destinationID = 1;
    RefPtr<IPC::WorkQueueMessageReceiverBase> receiver;
    if (swift) {
#if USE(SWIFT_EMBEDDED)
        Ref forwarder = makeIPCSwiftWorkQueueTester().getMessageReceiver();
#else
        Ref forwarder = IPCSwiftWorkQueueTester::init().getMessageReceiver();
#endif
        forwarder->startReceivingMessages(connection.get(), swiftWorkQueueTesterQueue(), destinationID);
        receiver = forwarder.ptr();
    } else
        receiver = IPCWorkQueueTester::create().ptr();

    auto replyID = IPC::Connection::AsyncReplyID::generate();
    auto encoder = makeUniqueRef<IPC::Encoder>(IPC::MessageName::IPCWorkQueueTester_BenchEmpty, destinationID);
    auto encode = [&]<typename Message>(Message&& message) {
        encoder = makeUniqueRef<IPC::Encoder>(Message::name(), destinationID);
        if constexpr (IPC::messageIsAsyncWithReply(Message::name()))
            encoder.get() << replyID;
        message.encode(encoder.get());
    };
    String text = "0123456789abcdef"_s;
    Vector<uint32_t> values;
    values.fill(7, 16);
    enum class Shape : uint8_t { Empty, FourValues, String, Vector, Reply };
    static constexpr std::array<Shape, 9> shapes { Shape::Empty, Shape::FourValues, Shape::String, Shape::Reply, Shape::Empty, Shape::FourValues, Shape::String, Shape::Vector, Shape::Reply };
    bool swiftTypes = kind >= 4;
    switch (shapes[kind]) {
    case Shape::Empty:
        if (!swift)
            encode(Messages::IPCWorkQueueTester::BenchEmpty());
        else if (swiftTypes)
            encode(Messages::IPCSwiftWorkQueueTester::BenchEmptySwift());
        else
            encode(Messages::IPCSwiftWorkQueueTester::BenchEmpty());
        break;
    case Shape::FourValues:
        if (!swift)
            encode(Messages::IPCWorkQueueTester::BenchFourValues(0, 1, 2, 3));
        else if (swiftTypes)
            encode(Messages::IPCSwiftWorkQueueTester::BenchFourValuesSwift(0, 1, 2, 3));
        else
            encode(Messages::IPCSwiftWorkQueueTester::BenchFourValues(0, 1, 2, 3));
        break;
    case Shape::String:
        if (!swift)
            encode(Messages::IPCWorkQueueTester::BenchString(text));
        else if (swiftTypes)
            encode(Messages::IPCSwiftWorkQueueTester::BenchStringSwift(text));
        else
            encode(Messages::IPCSwiftWorkQueueTester::BenchString(text));
        break;
    case Shape::Vector:
        if (!swift)
            encode(Messages::IPCWorkQueueTester::BenchVector(values));
        else
            encode(Messages::IPCSwiftWorkQueueTester::BenchVectorSwift(values));
        break;
    case Shape::Reply:
        if (!swift)
            encode(Messages::IPCWorkQueueTester::BenchReply(7));
        else if (swiftTypes)
            encode(Messages::IPCSwiftWorkQueueTester::BenchReplySwift(7));
        else
            encode(Messages::IPCSwiftWorkQueueTester::BenchReply(7));
        break;
    }

    constexpr uint32_t warmUpCount = 1000;
    Vector<UniqueRef<IPC::Decoder>> decoders;
    decoders.reserveInitialCapacity(warmUpCount + messageCount);
    for (uint32_t index = 0; index < warmUpCount + messageCount; ++index) {
        auto decoder = IPC::Decoder::create(encoder->span(), [](auto) { }, { });
        if (!decoder) {
            completionHandler(0);
            return;
        }
        decoders.append(makeUniqueRefFromNonNullUniquePtr(WTF::move(decoder)));
    }

    uint64_t nanoseconds = 0;
    swiftWorkQueueTesterQueue().dispatchSync([&] {
        for (uint32_t index = 0; index < warmUpCount; ++index)
            connection->dispatchMessageReceiverMessage(*receiver, WTF::move(decoders[index]));
        auto start = MonotonicTime::now();
        for (uint32_t index = warmUpCount; index < warmUpCount + messageCount; ++index)
            connection->dispatchMessageReceiverMessage(*receiver, WTF::move(decoders[index]));
        nanoseconds = static_cast<uint64_t>((MonotonicTime::now() - start).nanoseconds());
    });
    completionHandler(nanoseconds);
}

#endif

} // namespace WebKit

#endif
