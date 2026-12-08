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
#include "ResourceMonitorDispatch.h"

#if ENABLE(CONTENT_EXTENSIONS) && OS(LINUX) && defined(__BLOCKS__)

#include "ResourceMonitorThrottlerHolder.h"
#include <wtf/BlockPtr.h>
#include <wtf/MainThread.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/RunLoop.h>
#include <wtf/WorkQueue.h>

namespace WebCore {

void callOnMainThreadWithBlock(void (^block)(void))
{
    callOnMainThread([block = makeBlockPtr(block)] {
        block();
    });
}

void callOnMainRunLoopWithBlock(void (^block)(void))
{
    callOnMainRunLoop([block = makeBlockPtr(block)] {
        block();
    });
}

static WorkQueue& resourceMonitorCheckerQueue()
{
    static NeverDestroyed<Ref<WorkQueue>> queue = WorkQueue::create("ResourceMonitorChecker Work Queue"_s);
    return queue.get();
}

void dispatchOnResourceMonitorCheckerQueue(void (^job)(void))
{
    resourceMonitorCheckerQueue().dispatch([job = makeBlockPtr(job)] {
        job();
    });
}

void dispatchOnResourceMonitorCheckerQueueAfter(double seconds, void (^job)(void))
{
    resourceMonitorCheckerQueue().dispatchAfter(Seconds(seconds), [job = makeBlockPtr(job)] {
        job();
    });
}

void ResourceMonitorThrottlerHolder::dispatchOnSharedWorkQueue(void (^job)(void))
{
    sharedWorkQueueSingleton()->dispatch([job = makeBlockPtr(job)] {
        job();
    });
}

} // namespace WebCore

#endif
