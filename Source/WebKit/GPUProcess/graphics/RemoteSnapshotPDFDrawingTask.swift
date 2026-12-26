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

#if ENABLE_GPU_PROCESS && WTF_PLATFORM_COCOA

import WebCore_Private
import WebKit_Internal

// The task that draws a snapshot into a PDF, in the print process if it can and otherwise here.
extension WebKit.RemoteSnapshotPDFDrawingTask {
    /// The print process drew the PDF: finishes with it, unless the task has finished.
    @cxx
    @implementation
    func complete(_ pdf: WebKit.RefSharedBuffer) {
        if isFinished() {
            return
        }
        countDrawnInPrintProcess()
        finish(consuming: pdf)
    }

    /// The print process did not draw the PDF: draws it here, unless the task has finished.
    @cxx
    @implementation
    func fallback() {
        if isFinished() {
            return
        }
        let log = WebKit.LogChannel.Process().releaseLog
        log.error(
            "\(self.logAddress().description, privacy: .public) - RemoteSnapshotPDFDrawingTask::fallback: The print process did not draw the snapshot, so the GPU process draws it"
        )
        countDrawnAfterPrintProcessFailed()
        drawLocally()
    }
}

#endif
