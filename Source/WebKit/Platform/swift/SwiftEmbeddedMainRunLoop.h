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

#pragma once

#include <wtf/Platform.h>

#if USE(SWIFT_EMBEDDED)

#include <wtf/CompletionHandler.h>

namespace WebKit {

// The layout of the Swift runtime's executor references, and of Swift's UnownedSerialExecutor.
struct SwiftEmbeddedSerialExecutorRef {
    void* identity;
    void* implementation;
};

// Gives the Embedded Swift Concurrency runtime a main executor that runs its jobs on the main run loop, and a global
// executor that runs the rest on work queues, off the main thread. Called on the main thread before any Swift task or
// actor job is created; calls after the first do nothing.
void installSwiftEmbeddedMainRunLoopHooks();

// Whether a serial executor's identity is the main executor's.
bool isSwiftEmbeddedMainExecutor(void* identity);

// Calls the handler on the main run loop after the delay: the sleep of WebKit's Swift, since Embedded Swift has no
// Task.sleep (Concurrency+Extras.swift).
void dispatchOnMainRunLoopAfterForSwiftEmbedded(double seconds, CompletionHandler<void()>&&);

} // namespace WebKit

#endif // USE(SWIFT_EMBEDDED)
