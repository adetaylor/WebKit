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

#if ENABLE(GPU_PROCESS) && PLATFORM(COCOA)

#include <WebCore/FrameIdentifier.h>
#include <WebCore/ProcessIdentifier.h>
#include <wtf/CompletionHandler.h>
#include <wtf/RawPointer.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>

namespace WebCore {
class SharedBuffer;
}

namespace WebKit {

class RemoteSnapshotSink;

using RefPtrSharedBuffer = RefPtr<WebCore::SharedBuffer>;
using RefSharedBuffer = Ref<WebCore::SharedBuffer>;
using SharedBufferCompletionHandler = CompletionHandler<void(RefPtr<WebCore::SharedBuffer>&&)>;

class SWIFT_PRIVATE_FILEID("WebKit/RemoteSnapshotPDFDrawingTask.swift") RemoteSnapshotPDFDrawingTask : public RefCounted<RemoteSnapshotPDFDrawingTask> {
    WTF_MAKE_TZONE_ALLOCATED(RemoteSnapshotPDFDrawingTask);
public:
    SWIFT_UNSAFE void ref() const { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const { RefCounted::deref(); }

    static Ref<RemoteSnapshotPDFDrawingTask> create(RemoteSnapshotSink&, CompletionHandler<void(RefPtr<WebCore::SharedBuffer>&&)>&&);
    ~RemoteSnapshotPDFDrawingTask();

    void start(std::optional<WebCore::ProcessIdentifier> printProcessIdentifier);

    static uint64_t drawnInPrintProcessCountForTesting() { return s_drawnInPrintProcessCount; }
    static uint64_t drawnAfterPrintProcessFailedCountForTesting() { return s_drawnAfterPrintProcessFailedCount; }

private:
    RemoteSnapshotPDFDrawingTask(RemoteSnapshotSink&, CompletionHandler<void(RefPtr<WebCore::SharedBuffer>&&)>&&);

    // sendToPrintProcess() and drawLocally() need a task that has not finished, and trap otherwise.
    void sendToPrintProcess(WebCore::ProcessIdentifier);
    void complete(RefSharedBuffer);
    void fallback();
    void drawLocally();
    bool isFinished() const { return !m_sink; }
    void countDrawnInPrintProcess() { ++s_drawnInPrintProcessCount; }
    void countDrawnAfterPrintProcessFailed() { ++s_drawnAfterPrintProcessFailedCount; }
    String logAddress() const { return WTF::toString(RawPointer(this)); } // RELEASE_LOG's "%p" of this.
    // For Swift: finishes the task with the PDF, through the completion handler.
    void finish(RefSharedBuffer&& pdf)
    {
        m_sink = nullptr;
        m_completionHandler(WTF::move(pdf));
    }

    // Unavailable in Swift, which would write them through the file id: the task is finished exactly when the sink is
    // null, and only finishing calls the completion handler.
    RefPtr<RemoteSnapshotSink> m_sink SWIFT_UNAVAILABLE_IN_SWIFT;
    CompletionHandler<void(RefPtr<WebCore::SharedBuffer>&&)> m_completionHandler SWIFT_UNAVAILABLE_IN_SWIFT;

    static uint64_t s_drawnInPrintProcessCount;
    static uint64_t s_drawnAfterPrintProcessFailedCount;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS) && PLATFORM(COCOA)
