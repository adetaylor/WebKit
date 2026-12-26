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

// The members of RemoteImageBufferSetProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

#if ENABLE_GPU_PROCESS

import WebKit_Internal

extension WebKit.RemoteImageBufferSetProxy {
    @cxx
    @implementation
    func connection() -> WebKit.RefPtrStreamClientConnection {
        guard let backend = m_remoteRenderingBackendProxy.get() else {
            return WebKit.RefPtrStreamClientConnection()
        }
        return backend.connection()
    }

    @cxx
    @implementation
    func didBecomeUnresponsive() {
        guard let backend = m_remoteRenderingBackendProxy.get() else {
            return
        }
        backend.didBecomeUnresponsive()
    }

    @cxx
    @implementation
    func addRequestedVolatility(_ request: WebKit.OptionSetBufferInSetType) {
        m_requestedVolatility.add(request)
    }

    @cxx
    @implementation
    func setConfirmedVolatility(_ types: WebKit.OptionSetBufferInSetType) {
        m_confirmedVolatility.add(types)
    }

    @cxx
    @implementation
    func clearVolatility() {
        m_requestedVolatility = .init()
        m_confirmedVolatility = .init()
    }

    @cxx
    @implementation
    func setConfiguration(_ configuration: WebKit.RemoteImageBufferSetConfiguration) {
        m_configuration = configuration
        m_remoteNeedsConfigurationUpdate = true
    }

    /// Has the GPU process submit the commands drawn into the set so far.
    ///
    /// Calls the sender the IPC generator makes for SubmitDrawingCommands (CxxStreamSenders) and keeps what the send()
    /// template of the C++ did, which the sender does not: nothing with no connection; a send that fails is logged, by
    /// logSendFailure() (C++, which passes IPC::description() to the log), and the backend becomes unresponsive.
    @cxx
    @implementation
    func submitDrawingCommands() {
        guard let connection = self.connection().get() else {
            return
        }
        let result = Messages.RemoteImageBufferSet.sendSubmitDrawingCommands(connection, bufferSetIdentifier())
        if result != .NoError {
            logSendFailure(.RemoteImageBufferSet_SubmitDrawingCommands, result)
            didBecomeUnresponsive()
        }
    }

    @cxx
    @implementation
    func willPrepareForDisplay() {
        guard connection().get() != nil, let backend = m_remoteRenderingBackendProxy.get() else {
            return
        }
        if m_remoteNeedsConfigurationUpdate {
            updateConfiguration(backend)
        }
        m_remoteNeedsConfigurationUpdate = false
        markPrepareForDisplayPending()
    }

    /// Marks the set closed and releases it from the rendering backend.
    ///
    /// The backend releases it after the lock is dropped.
    @cxx
    @implementation
    public func close() {
        assert(WTF.isMainRunLoop())
        markClosed()
        if let backend = m_remoteRenderingBackendProxy.get() {
            backend.releaseImageBufferSet(self)
        }
    }

    /// True if the GPU process reported that the last prepare did not produce a front buffer.
    @cxx
    @implementation
    public func remoteFrontBufferIsMissing() -> Bool {
        storedRemoteFrontBufferIsMissing()
    }

    /// Forgets the connection's state, so the next prepare repaints the whole layer.
    @cxx
    @implementation
    public func disconnect() {
        markDisconnected()
    }

    /// Sends the set's buffers for display, with the dirty region and what the drawing needs.
    @cxx
    @implementation
    public func prepareToDisplay(
        _ dirtyRegion: WebCore.Region,
        _ supportsPartialRepaint: Bool,
        _ hasEmptyDirtyRegion: Bool,
        _ drawingRequiresClearedPixels: Bool
    ) {
        guard let backend = m_remoteRenderingBackendProxy.get() else {
            return
        }
        sendPrepareImageBufferSetForDisplay(backend, dirtyRegion, supportsPartialRepaint, hasEmptyDirtyRegion, drawingRequiresClearedPixels)
    }
}

#endif // ENABLE_GPU_PROCESS
