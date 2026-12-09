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

#include <WebCore/PlatformExportMacros.h>
#include <wtf/Platform.h>

#if ENABLE(CONTENT_EXTENSIONS) && OS(LINUX) && defined(__BLOCKS__)

namespace WebCore {

// The block-taking calls onto the main thread and the main run loop that the resource monitors' Swift makes, which
// WTF's MainThreadBlocks.h declares on the Apple platforms only. Blocks, as ThreadedScrollingTree's
// dispatchToScrollingCoordinator takes on every port; ResourceMonitorDispatch.cpp is built with them.
WEBCORE_EXPORT void callOnMainThreadWithBlock(void (^ __attribute__((swift_attr("@Sendable"))) _Nonnull block)(void));
WEBCORE_EXPORT void callOnMainRunLoopWithBlock(void (^ __attribute__((swift_attr("@Sendable"))) _Nonnull block)(void));

// The resource monitor checker's serial work queue, for its Swift under Embedded Swift, which has no Dispatch overlay.
WEBCORE_EXPORT void dispatchOnResourceMonitorCheckerQueue(void (^ __attribute__((swift_attr("@Sendable"))) _Nonnull job)(void));
WEBCORE_EXPORT void dispatchOnResourceMonitorCheckerQueueAfter(double seconds, void (^ __attribute__((swift_attr("@Sendable"))) _Nonnull job)(void));

} // namespace WebCore

#endif
