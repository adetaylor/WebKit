/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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
#include "SwiftEmbeddedMainRunLoop.h"

#if USE(SWIFT_EMBEDDED)

#include <algorithm>
#include <atomic>
#include <mutex>
#include <time.h>
#include <wtf/Assertions.h>
#include <wtf/MainThread.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/NumberOfCores.h>
#include <wtf/RunLoop.h>
#include <wtf/Vector.h>
#include <wtf/WorkQueue.h>

// The Embedded Swift Concurrency runtime's entry points (swift/Runtime/Concurrency.h, ConcurrencyHooks.def), which
// the toolchain installs no header for.
namespace WebKit {

struct SwiftEmbeddedJob;

using SwiftEmbeddedEnqueueOriginal = __attribute__((swiftcall)) void (*)(SwiftEmbeddedJob*);
using SwiftEmbeddedEnqueueHook = __attribute__((swiftcall)) void (*)(SwiftEmbeddedJob*, SwiftEmbeddedEnqueueOriginal);
using SwiftEmbeddedEnqueueWithDelayOriginal = __attribute__((swiftcall)) void (*)(unsigned long long, SwiftEmbeddedJob*);
using SwiftEmbeddedEnqueueWithDelayHook = __attribute__((swiftcall)) void (*)(unsigned long long, SwiftEmbeddedJob*, SwiftEmbeddedEnqueueWithDelayOriginal);
using SwiftEmbeddedEnqueueWithDeadlineOriginal = __attribute__((swiftcall)) void (*)(long long, long long, long long, long long, int, SwiftEmbeddedJob*);
using SwiftEmbeddedEnqueueWithDeadlineHook = __attribute__((swiftcall)) void (*)(long long, long long, long long, long long, int, SwiftEmbeddedJob*, SwiftEmbeddedEnqueueWithDeadlineOriginal);
using SwiftEmbeddedGetMainExecutorOriginal = __attribute__((swiftcall)) SwiftEmbeddedSerialExecutorRef (*)();
using SwiftEmbeddedGetMainExecutorHook = __attribute__((swiftcall)) SwiftEmbeddedSerialExecutorRef (*)(SwiftEmbeddedGetMainExecutorOriginal);
using SwiftEmbeddedIsMainExecutorOriginal = __attribute__((swiftcall)) bool (*)(SwiftEmbeddedSerialExecutorRef);
using SwiftEmbeddedIsMainExecutorHook = __attribute__((swiftcall)) bool (*)(SwiftEmbeddedSerialExecutorRef, SwiftEmbeddedIsMainExecutorOriginal);
using SwiftEmbeddedCheckIsolatedOriginal = __attribute__((swiftcall)) void (*)(SwiftEmbeddedSerialExecutorRef);
using SwiftEmbeddedCheckIsolatedHook = __attribute__((swiftcall)) void (*)(SwiftEmbeddedSerialExecutorRef, SwiftEmbeddedCheckIsolatedOriginal);
using SwiftEmbeddedIsIsolatingCurrentContextOriginal = __attribute__((swiftcall)) signed char (*)(SwiftEmbeddedSerialExecutorRef);
using SwiftEmbeddedIsIsolatingCurrentContextHook = __attribute__((swiftcall)) signed char (*)(SwiftEmbeddedSerialExecutorRef, SwiftEmbeddedIsIsolatingCurrentContextOriginal);

} // namespace WebKit

extern "C" {
__attribute__((swiftcall)) void swift_job_run(WebKit::SwiftEmbeddedJob*, WebKit::SwiftEmbeddedSerialExecutorRef);
__attribute__((swiftcall)) bool swift_task_isCurrentExecutor(WebKit::SwiftEmbeddedSerialExecutorRef);
__attribute__((swiftcall)) void __real_swift_task_enqueue(WebKit::SwiftEmbeddedJob*, WebKit::SwiftEmbeddedSerialExecutorRef);
__attribute__((swiftcall, visibility("hidden"))) void __wrap_swift_task_enqueue(WebKit::SwiftEmbeddedJob*, WebKit::SwiftEmbeddedSerialExecutorRef);
extern WebKit::SwiftEmbeddedEnqueueHook swift_task_enqueueGlobal_hook;
extern WebKit::SwiftEmbeddedEnqueueWithDelayHook swift_task_enqueueGlobalWithDelay_hook;
extern WebKit::SwiftEmbeddedEnqueueWithDeadlineHook swift_task_enqueueGlobalWithDeadline_hook;
extern WebKit::SwiftEmbeddedEnqueueHook swift_task_enqueueMainExecutor_hook;
extern WebKit::SwiftEmbeddedGetMainExecutorHook swift_task_getMainExecutor_hook;
extern WebKit::SwiftEmbeddedIsMainExecutorHook swift_task_isMainExecutor_hook;
extern WebKit::SwiftEmbeddedCheckIsolatedHook swift_task_checkIsolated_hook;
extern WebKit::SwiftEmbeddedIsIsolatingCurrentContextHook swift_task_isIsolatingCurrentContext_hook;
}

namespace WebKit {

// FIXME: Embedded Swift's default executor has no main queue: its main executor is the generic (global) executor, so
// the runtime can't tell main-actor work from nonisolated work, and its swift_task_enqueue handles only the generic
// executor and default actors, trapping on any other. WebKit's main executor is instead a serial executor of its own:
// its identity is this object, jobs enqueued on it run on the main run loop (__wrap_swift_task_enqueue), and its
// isolation is the main thread (the runtime's hooks below, and the serial executor entry points of
// SwiftEmbeddedExecutorStubs.cpp). Since it is neither generic nor a default actor, the runtime never switches a task
// to or from it in place, so main-actor code runs only on the main thread, and every other job (default actors,
// nonisolated async code) runs on the global executor's work queues, off the main thread. Remove this once Embedded
// Swift has a main executor of its own.
struct alignas(16) SwiftEmbeddedMainExecutorIdentity {
    const void* metadata { nullptr };
};
static SwiftEmbeddedMainExecutorIdentity mainExecutorIdentity;

// The implementation word of an ordinary serial executor reference is its witness table; nothing reads this one.
struct alignas(16) SwiftEmbeddedMainExecutorWitnessTable {
    const void* conformance { nullptr };
};
static const SwiftEmbeddedMainExecutorWitnessTable mainExecutorWitnessTable;

static SwiftEmbeddedSerialExecutorRef mainExecutor()
{
    return { &mainExecutorIdentity, const_cast<SwiftEmbeddedMainExecutorWitnessTable*>(&mainExecutorWitnessTable) };
}

bool isSwiftEmbeddedMainExecutor(void* identity)
{
    return identity == &mainExecutorIdentity;
}

__attribute__((swiftcall)) static void enqueueSwiftEmbeddedJobOnMainRunLoop(SwiftEmbeddedJob* job, SwiftEmbeddedEnqueueOriginal = nullptr)
{
    RunLoop::mainSingleton().dispatch([job] {
        swift_job_run(job, mainExecutor());
    });
}

// The global executor: as many serial work queues as the standard build's cooperative pool has threads, which take
// jobs in turn. A job that blocks delays only the jobs behind it on its own queue.
static WorkQueue& globalExecutorQueue()
{
    static NeverDestroyed<Vector<Ref<WorkQueue>>> queues = [] {
        Vector<Ref<WorkQueue>> queues;
        for (int i = 0; i < std::clamp(WTF::numberOfProcessorCores(), 1, 8); ++i)
            queues.append(WorkQueue::create("com.apple.WebKit.SwiftGlobalExecutor"_s));
        return queues;
    }();
    static std::atomic<size_t> next;
    return queues->at(next.fetch_add(1, std::memory_order_relaxed) % queues->size());
}

static void runOnGlobalExecutor(SwiftEmbeddedJob* job)
{
    // The generic executor ({ null, null }): a default actor's job switches to its actor itself.
    swift_job_run(job, { nullptr, nullptr });
}

__attribute__((swiftcall)) static void enqueueSwiftEmbeddedJobOnGlobalExecutor(SwiftEmbeddedJob* job, SwiftEmbeddedEnqueueOriginal)
{
    globalExecutorQueue().dispatch([job] {
        runOnGlobalExecutor(job);
    });
}

static void enqueueSwiftEmbeddedJobOnGlobalExecutorAfter(Seconds delay, SwiftEmbeddedJob* job)
{
    globalExecutorQueue().dispatchAfter(std::max(delay, 0_s), [job] {
        runOnGlobalExecutor(job);
    });
}

__attribute__((swiftcall)) static void enqueueSwiftEmbeddedJobOnGlobalExecutorWithDelay(unsigned long long nanoseconds, SwiftEmbeddedJob* job, SwiftEmbeddedEnqueueWithDelayOriginal)
{
    enqueueSwiftEmbeddedJobOnGlobalExecutorAfter(Seconds::fromNanoseconds(nanoseconds), job);
}

__attribute__((swiftcall)) static void enqueueSwiftEmbeddedJobOnGlobalExecutorWithDeadline(long long seconds, long long nanoseconds, long long, long long, int clock, SwiftEmbeddedJob* job, SwiftEmbeddedEnqueueWithDeadlineOriginal)
{
    // swift_clock_id_continuous (1) is CLOCK_BOOTTIME on Linux, swift_clock_id_suspending (2) CLOCK_MONOTONIC.
    struct timespec now { };
    clock_gettime(clock == 1 ? CLOCK_BOOTTIME : CLOCK_MONOTONIC, &now);
    auto delay = Seconds(static_cast<double>(seconds - now.tv_sec)) + Seconds::fromNanoseconds(static_cast<double>(nanoseconds - now.tv_nsec));
    enqueueSwiftEmbeddedJobOnGlobalExecutorAfter(delay, job);
}

__attribute__((swiftcall)) static SwiftEmbeddedSerialExecutorRef getSwiftEmbeddedMainExecutor(SwiftEmbeddedGetMainExecutorOriginal)
{
    return mainExecutor();
}

__attribute__((swiftcall)) static bool isSwiftEmbeddedMainExecutorRef(SwiftEmbeddedSerialExecutorRef executor, SwiftEmbeddedIsMainExecutorOriginal)
{
    return isSwiftEmbeddedMainExecutor(executor.identity);
}

__attribute__((swiftcall)) static void checkSwiftEmbeddedIsolated(SwiftEmbeddedSerialExecutorRef executor, SwiftEmbeddedCheckIsolatedOriginal original)
{
    if (isSwiftEmbeddedMainExecutor(executor.identity)) {
        RELEASE_ASSERT(isMainThread());
        return;
    }
    original(executor);
}

__attribute__((swiftcall)) static signed char isSwiftEmbeddedIsolatingCurrentContext(SwiftEmbeddedSerialExecutorRef executor, SwiftEmbeddedIsIsolatingCurrentContextOriginal original)
{
    if (isSwiftEmbeddedMainExecutor(executor.identity))
        return isMainThread() ? 1 : 0;
    return original(executor);
}

void dispatchOnMainRunLoopAfterForSwiftEmbedded(double seconds, CompletionHandler<void()>&& completionHandler)
{
    RunLoop::mainSingleton().dispatchAfter(Seconds { seconds }, [completionHandler = WTF::move(completionHandler)] mutable {
        completionHandler();
    });
}

void installSwiftEmbeddedMainRunLoopHooks()
{
    // InitializeWebKit2() calls this for every API object.
    static std::once_flag onceFlag;
    std::call_once(onceFlag, [] {
        // Main-actor code relies on the thread that initializes WebKit being WebKit's main thread.
        RELEASE_ASSERT(isMainThread());

        swift_task_getMainExecutor_hook = getSwiftEmbeddedMainExecutor;
        swift_task_isMainExecutor_hook = isSwiftEmbeddedMainExecutorRef;
        swift_task_checkIsolated_hook = checkSwiftEmbeddedIsolated;
        swift_task_isIsolatingCurrentContext_hook = isSwiftEmbeddedIsolatingCurrentContext;
        swift_task_enqueueMainExecutor_hook = enqueueSwiftEmbeddedJobOnMainRunLoop;
        swift_task_enqueueGlobal_hook = enqueueSwiftEmbeddedJobOnGlobalExecutor;
        swift_task_enqueueGlobalWithDelay_hook = enqueueSwiftEmbeddedJobOnGlobalExecutorWithDelay;
        swift_task_enqueueGlobalWithDeadline_hook = enqueueSwiftEmbeddedJobOnGlobalExecutorWithDeadline;

        RELEASE_ASSERT(swift_task_isCurrentExecutor(mainExecutor()));
    });
}

} // namespace WebKit

// Linked with --wrap=swift_task_enqueue (Source/WebKit/CMakeLists.txt): the Embedded runtime's swift_task_enqueue traps
// on an executor that is neither generic nor a default actor, so jobs for the main executor go to the main run loop here.
void __wrap_swift_task_enqueue(WebKit::SwiftEmbeddedJob* job, WebKit::SwiftEmbeddedSerialExecutorRef executor)
{
    if (WebKit::isSwiftEmbeddedMainExecutor(executor.identity)) {
        WebKit::enqueueSwiftEmbeddedJobOnMainRunLoop(job);
        return;
    }
    __real_swift_task_enqueue(job, executor);
}

#endif // USE(SWIFT_EMBEDDED)
