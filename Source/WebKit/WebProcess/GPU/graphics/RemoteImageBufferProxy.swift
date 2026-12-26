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

// The members of RemoteImageBufferProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

#if ENABLE_GPU_PROCESS

import WebCore_Private
import WebKit_Internal

extension WebKit.RemoteImageBufferProxy {
    @cxx
    @implementation
    func backingStoreWillChange() {
        prepareForBackingStoreChange()
    }

    @cxx
    @implementation
    public override func flushDrawingContext() {
        flushDrawingContextImpl()
    }

    /// Makes what was drawn so far visible to this process.
    ///
    /// Sends a synchronous flush if anything was drawn since the last one, else waits for the flush that is still
    /// pending. Does nothing without a rendering backend.
    @cxx
    @implementation
    func flushDrawingContextImpl() {
        guard isValid() else {
            return
        }
        if sendFlushContextSync() {
            return
        }
        waitForPendingFlush()
    }

    /// Shows what was drawn on the layer that displays the buffer.
    ///
    /// Without a display delegate the backend here does not hold the drawing results, so there is nothing to show yet
    /// and the buffer is flushed without waiting. With one, the GPU process copies the drawing results to a display
    /// surface after it has seen the buffered draws.
    @cxx
    @implementation
    public override func prepareForDisplay() {
        prepareForDisplayNow()
    }

    // Swift cannot call the virtual prepareForDisplay() (it is SPI-protected from here), so the members that need it call this.
    private func prepareForDisplayNow() {
        #if WTF_PLATFORM_COCOA
        guard hasDisplayDelegate() else {
            if isValid() { _ = sendFlushContext() }
            return
        }
        sendPendingDrawsIfNecessary()
        requestDisplayBuffer()
        #else
        if isValid() { _ = sendFlushContext() }
        #endif
    }

    /// Fetches the backing store handle from the GPU process.
    ///
    /// Only for a backend that stands in for a backing store this process cannot map. Everything else was built in the
    /// constructor.
    @cxx
    @implementation
    func ensureBackendHandle() {
        guard backendStandsInForGPUProcessBackingStore(), awaitsBackendHandle() else {
            return
        }
        // The handle describes the backing store the GPU process is drawing into, so let it see the buffered draws
        // before it answers.
        sendPendingDrawsIfNecessary()
        requestBackendHandle()
    }

    // Its own function so that the backend's checked reference ends before requestBackendHandle() runs: that call
    // replaces the backend when the GPU process fell back to shared memory, and a reference held across it would be
    // released on a backend that is gone.
    private func backendStandsInForGPUProcessBackingStore() -> Bool {
        guard let backend = backend() else {
            return false
        }
        return !backend.canMapBackingStore()
    }

    /// Asks the GPU process to flush what was drawn since the last flush, without waiting.
    ///
    /// True if a flush is then pending. False if the backend is gone, or if no event could be made, in which case
    /// sendFlushContext() flushes and waits. Also reached from the destructor.
    @cxx
    @implementation
    public override func flushDrawingContextAsync() -> Bool {
        guard isValid() else {
            return false
        }
        return sendFlushContext()
    }

    /// A copy of the buffer's image.
    ///
    /// A backend this process maps is flushed and copied here. For one it cannot map, the GPU process makes the copy
    /// and this process holds a stand-in for it. Null without a backend, or, for a stand-in, without a rendering
    /// backend.
    @cxx
    @implementation
    public override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        copyNativeImageNow()
    }

    // As prepareForDisplayNow(), for copyNativeImage().
    private func copyNativeImageNow() -> WebCore.RefPtrNativeImage {
        guard let backend = backend() else {
            return WebCore.RefPtrNativeImage()
        }
        if backend.canMapBackingStore() {
            flushDrawingContextImpl()
            return copyMappedNativeImage()
        }
        guard let renderingBackend = m_renderingBackend.get() else {
            return WebCore.RefPtrNativeImage()
        }
        let nativeImage = createNativeImageForCopy(renderingBackend)
        if let image = nativeImage.get() {
            sendCopyNativeImage(image)
        }
        return nativeImage
    }

    /// Turns the buffer into a NativeImage and leaves it disconnected.
    ///
    /// A mappable buffer keeps a local copy, so that readers in this process need not fetch the pixels and images
    /// cached here survive a GPU process relaunch; so does a buffer that has other references. Otherwise the GPU
    /// process turns the pixels into the image without copying them, after the buffered draws are sent. Null without
    /// a backend or a rendering backend.
    @cxx
    @implementation
    public override func sinkIntoNativeImage() -> WebCore.RefPtrNativeImage {
        guard let backend = backend() else {
            return WebCore.RefPtrNativeImage()
        }
        if backend.canMapBackingStore() || !hasOneRef() {
            return copyNativeImageNow()
        }
        guard let renderingBackend = m_renderingBackend.get() else {
            return WebCore.RefPtrNativeImage()
        }
        sendPendingDrawsIfNecessary()
        let nativeImage = sinkIntoNativeImageOf(renderingBackend)
        disconnect()
        m_renderingBackend = .init()
        return nativeImage
    }

    // The sends of this buffer. Each calls the sender the IPC generator makes for its message (CxxStreamSenders) on the
    // stream connection, and keeps what the send() template of the C++ did, which the senders do not:
    //  - with no connection, the send does nothing;
    //  - a send that fails is logged, then the backend becomes unresponsive;
    //  - a send that waits for a reply fails if the result's `succeeded` is false.
    // A sender returns IPC::Error, except the sync ones, which return only whether they succeeded: that log has no error.

    /// What a send that did not succeed leaves behind: its log line, and an unresponsive backend.
    private func noteFailedSend(_ name: IPC.MessageName, _ error: IPC.Error) {
        logSendFailure(name, error)
        didBecomeUnresponsive()
    }

    /// As noteFailedSend, for a send that waited for its reply and learned only that it failed.
    private func noteFailedSyncSend(_ name: IPC.MessageName) {
        logSyncSendFailure(name)
        didBecomeUnresponsive()
    }

    /// What a send that did not wait for a reply leaves behind.
    private func noteSend(_ name: IPC.MessageName, _ result: IPC.Error) {
        if result != .NoError {
            noteFailedSend(name, result)
        }
    }

    /// Asks the GPU process for the rendering mode of the buffer's backend, and waits for it.
    ///
    /// Empty if the send fails.
    @cxx
    @implementation
    public override func getEffectiveRenderingModeForTesting() -> WebCore.OptionalRenderingMode {
        guard let connection = self.connection().get() else {
            return WebCore.OptionalRenderingMode()
        }
        let reply = Messages.RemoteImageBuffer.sendGetEffectiveRenderingModeForTesting(connection, renderingResourceIdentifier())
        guard reply.succeeded else {
            noteFailedSyncSend(.RemoteImageBuffer_GetEffectiveRenderingModeForTesting)
            return WebCore.OptionalRenderingMode()
        }
        return reply.renderingMode
    }

    /// Has the GPU process turn the buffer into a luminance mask, after the buffered draws are sent.
    @cxx
    @implementation
    public override func convertToLuminanceMask() {
        sendPendingDrawsIfNecessary()
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteImageBuffer_ConvertToLuminanceMask,
            Messages.RemoteImageBuffer.sendConvertToLuminanceMask(connection, renderingResourceIdentifier())
        )
    }

    /// Has the GPU process transform the buffer to a colour space, after the buffered draws are sent.
    @cxx
    @implementation
    public override func transformToColorSpace(_ colorSpace: WebCore.ColorSpace) {
        sendPendingDrawsIfNecessary()
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteImageBuffer_TransformToColorSpace,
            Messages.RemoteImageBuffer.sendTransformToColorSpace(connection, renderingResourceIdentifier(), colorSpace)
        )
    }

    /// Asks the GPU process to copy the buffer into the NativeImage that stands for the copy.
    ///
    /// The buffered draws are sent first. This read-back bypasses flushDrawingContext(), so the buffered line strokes go
    /// into the stream before the (in-order) CopyNativeImage message.
    @cxx
    @implementation
    func sendCopyNativeImage(_ nativeImage: WebCore.NativeImage) {
        sendPendingDrawsIfNecessary()
        guard let connection = self.connection().get() else {
            return
        }
        let copyIdentifier = nativeImage.renderingResourceIdentifier()
        noteSend(
            .RemoteImageBuffer_CopyNativeImage,
            Messages.RemoteImageBuffer.sendCopyNativeImage(connection, renderingResourceIdentifier(), copyIdentifier)
        )
    }
}

extension WebKit.RemoteImageBufferProxy {
    @cxx
    @implementation
    func assertDispatcherIsCurrent() {
        #if ASSERT_ENABLED
        if let renderingBackend = m_renderingBackend.get() {
            precondition(renderingBackend.isCurrent())
        }
        #endif
    }

    @cxx
    @implementation
    func connection() -> WebKit.RefPtrStreamClientConnection {
        guard let renderingBackend = m_renderingBackend.get() else {
            return WebKit.RefPtrStreamClientConnection()
        }
        return renderingBackend.connection()
    }

    @cxx
    @implementation
    func didBecomeUnresponsive() {
        guard let renderingBackend = m_renderingBackend.get() else {
            return
        }
        renderingBackend.didBecomeUnresponsive()
    }

    @cxx
    @implementation
    func didFailToCreateBackend() {
        abandonContext()
        if let renderingBackend = m_renderingBackend.get() {
            m_renderingBackend = .init()
            renderingBackend.releaseImageBuffer(self)
        }
    }

    @cxx
    @implementation
    func takeBackendHandleForSerialization() -> WebKit.OptionalImageBufferBackendHandle {
        guard let backend = backend(), backend.canMapBackingStore() else {
            return WebKit.OptionalImageBufferBackendHandle()
        }
        return takeSharedBackendHandle()
    }

    @cxx
    @implementation
    func createBackingStoreHandleForGPUProcess() -> WebKit.OptionalImageBufferBackendHandle {
        guard let backend = backend(), backend.canMapBackingStore() else {
            return WebKit.OptionalImageBufferBackendHandle()
        }
        return createSharedBackendHandle()
    }

    #if WTF_PLATFORM_COCOA
    @cxx
    @implementation
    public override func layerContentsDisplayDelegate() -> WebCore.RefPtrGraphicsLayerContentsDisplayDelegate {
        if !hasDisplayDelegate() {
            makeDisplayDelegate()
            // The buffer may already have been prepared for display this frame.
            prepareForDisplayNow()
        }
        return currentDisplayDelegate()
    }

    @cxx
    @implementation
    public override func releaseLayerContentsDisplayDelegate() {
        clearDisplayDelegate()
    }
    #endif

    @cxx
    @implementation
    public override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        guard let backend = backend() else {
            return WebCore.RefPtrNativeImage()
        }
        if backend.canMapBackingStore() {
            flushDrawingContextImpl()
            return createMappedNativeImageReference()
        }
        return copyNativeImageNow()
    }

    @cxx
    @implementation
    public override func sinkIntoBufferForDifferentThread() -> WebKit.RefPtrSinkImageBuffer {
        #if ASSERT_ENABLED
        precondition(hasOneRef())
        #endif
        // We can't use these on a different thread, so make a local clone instead.
        let copyBuffer = WebCore.ImageBuffer.create(
            logicalSize(),
            .Unaccelerated,
            renderingPurpose(),
            resolutionScale(),
            colorSpace(),
            pixelFormat(),
            nil
        )
        guard let copy = copyBuffer.get() else {
            return WebKit.RefPtrSinkImageBuffer()
        }
        drawSelfCopyInto(copy)
        return copyBuffer
    }

    @cxx
    @implementation
    func disconnect() {
        disconnectContext()
        prepareForBackingStoreChange()
        clearPendingFlush()
        #if WTF_PLATFORM_COCOA
        forceSignalDisplayBufferFence()
        #endif
        // The backend stays: it is where this buffer's properties come from, and a backing store this process allocated
        // outlives the GPU process. A handle to a GPU process backing store does not, so drop it and ask again if it is
        // needed.
        guard let backend = backend(), !backend.canMapBackingStore() else {
            return
        }
        clearSharedBackendHandle()
    }

    @cxx
    @implementation
    func isValid() -> Bool {
        m_renderingBackend.get() != nil
    }

    @cxx
    @implementation
    func prepareForBackingStoreChange() {
        // If the backing store is mapped in the process and the changes happen in the other process, we need to prepare
        // for the backing store change before we let the change happen.
        backend()?.ensureNativeImagesHaveCopiedBackingStore()
    }

    @cxx
    @implementation
    public override func sinkIntoSerializedImageBuffer() -> WebKit.UniqueSerializedImageBuffer {
        // The C++ asserted hasOneRef() here. The caller, ImageBuffer::sinkIntoSerializedImageBuffer(RefPtr), still does
        // (RELEASE_ASSERT), and a check here would count the reference Swift holds on self while the function runs.
        // flushDrawingContext() is SPI-protected from Swift; flushDrawingContextImpl() is what it forwards to.
        flushDrawingContextImpl()
        abandonContext()
        guard let renderingBackend = m_renderingBackend.get() else {
            return WebKit.RemoteImageBufferProxy.emptySerializedImageBuffer()
        }
        prepareForBackingStoreChange()
        let result = moveToSerializedBufferOf(renderingBackend)
        disconnect()
        m_renderingBackend = .init()
        return result
    }
}

extension WebKit.RemoteSerializedImageBufferProxy {
    @cxx
    @implementation
    public override func sinkIntoTransferHandle() -> WebCore.ImageBufferTransferHandleOrNone {
        guard let renderingBackend = m_renderingBackend.get() else {
            return WebCore.ImageBufferTransferHandleOrNone.none()
        }
        let transferIdentifier = renderingBackend.moveSerializedBufferToTransferHeap(self)
        // The pixels stay in the GPU process, so any backing store this process allocated is of no use to the recipient;
        // it asks the GPU process for a handle if it ever needs one.
        m_backendHandle = .init()
        // Must not be released back into this process's rendering backend when the proxy goes away.
        m_connection = .init()
        m_renderingBackend = .init()
        guard transferIdentifier.hasValue else {
            return WebCore.ImageBufferTransferHandleOrNone.none()
        }
        return WebCore.ImageBufferTransferHandleOrNone(
            handle: WebCore.ImageBufferTransferHandle(
                identifier: transferIdentifier.identifier,
                parameters: m_parameters,
                renderingMode: m_renderingMode,
                memoryCost: m_memoryCost
            ),
            hasValue: true
        )
    }

    @cxx
    @implementation
    static func sinkProxyIntoImageBuffer(
        _ buffer: WebKit.RemoteSerializedImageBufferProxy,
        _ renderingBackend: WebKit.RemoteRenderingBackendProxy
    ) -> WebKit.RefPtrSinkImageBuffer {
        let result = renderingBackend.moveToImageBuffer(buffer)
        guard result.get() != nil else {
            return WebKit.RefPtrSinkImageBuffer()
        }
        buffer.m_connection = .init()
        return upcastToImageBuffer(result)
    }
}

extension WebKit.RemoteSerializedImageBufferProxy {
    @cxx
    @implementation
    static func copyBackendHandle(_ handle: WebKit.OptionalImageBufferBackendHandle) -> WebKit.OptionalImageBufferBackendHandle {
        if holdsDisplayList(handle) {
            return .init()
        }
        return handle
    }
}

#endif // ENABLE_GPU_PROCESS
