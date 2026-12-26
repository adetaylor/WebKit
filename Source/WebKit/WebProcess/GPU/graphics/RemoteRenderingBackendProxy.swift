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

// The members of RemoteRenderingBackendProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

#if ENABLE_GPU_PROCESS

import WebKit_Internal

extension WebKit.RemoteRenderingBackendProxy {
    @cxx
    @implementation
    func renderingBackendIdentifier() -> WebKit.RemoteRenderingBackendIdentifier {
        m_identifier
    }

    // The sends of this backend. Each calls the sender the IPC generator makes for its message (CxxStreamSenders) on the
    // stream connection, and keeps what the send() template of the C++ did, which the senders do not:
    //  - with no connection, the send does nothing (a connection is made first, if the GPU process had none);
    //  - a send that fails is logged, then the backend becomes unresponsive, which stops the sends that follow;
    //  - a send that waits for a reply (the senders that return a result) fails if the result's `succeeded` is false.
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

    /// What a send that did not wait for a reply leaves behind, returning its result.
    @discardableResult
    private func noteSend(_ name: IPC.MessageName, _ result: IPC.Error) -> IPC.Error {
        if result != .NoError {
            noteFailedSend(name, result)
        }
        return result
    }

    /// Re-materializes a serialized buffer.
    ///
    /// Makes its image buffer in this process, then has the GPU process move the buffer it kept into that one. Null if
    /// no backend can be made for the serialized buffer. The send keeps no reference to either buffer, and the GPU
    /// process checks the identifiers.
    @cxx
    @implementation
    func moveToImageBuffer(_ serialized: WebKit.RemoteSerializedImageBufferProxy) -> WebKit.RefPtrRemoteImageBufferProxy {
        let result = createImageBufferForSerialized(serialized)
        guard let imageBuffer = result.get() else {
            return result
        }
        guard let connection = self.connection().get() else {
            return result
        }
        noteSend(
            .RemoteRenderingBackend_MoveToImageBuffer,
            Messages.RemoteRenderingBackend.sendMoveToImageBuffer(
                connection,
                m_identifier,
                serialized.serializedIdentifier(),
                imageBuffer.renderingResourceIdentifier(),
                imageBuffer.contextIdentifier()
            )
        )
        return result
    }

    /// Ends a rendering update.
    ///
    /// Advances the update id, then either asks the GPU process to finalize it, or, without backpressure, flushes the
    /// connection's batch and counts the update as done at once. Does nothing without a connection.
    @cxx
    @implementation
    func finalizeRenderingUpdate(_ usesBackpressure: WebKit.UsesRenderingUpdateBackpressure) {
        if isGPUProcessConnectionClosed() {
            return
        }
        // next(), not increment(), whose result is a reference that Swift imports as an unsafe pointer.
        m_renderingUpdateID = m_renderingUpdateID.next()
        if usesBackpressure == .Yes {
            guard let connection = self.connection().get() else {
                return
            }
            noteSend(
                .RemoteRenderingBackend_FinalizeRenderingUpdate,
                Messages.RemoteRenderingBackend.sendFinalizeRenderingUpdate(connection, m_identifier, m_renderingUpdateID)
            )
            return
        }
        flushConnectionBatch()
        m_didRenderingUpdateID = m_renderingUpdateID
    }

    /// Lets the connection's close reach this backend only if it is the connection this backend is on.
    @cxx
    @implementation
    func gpuProcessConnectionDidClose(_ connection: IPC.Connection) {
        #if ASSERT_ENABLED
        precondition(m_dispatcher.get().get()?.isCurrent() ?? false)
        #endif
        guard isOnGPUProcessConnection(connection) else {
            return
        }
        gpuProcessConnectionDidClose()
    }

    /// Takes everything this backend has on the closed GPU process connection off it, and puts the image buffers and
    /// image buffer sets that are still alive on the next one.
    ///
    /// The sends made after the disconnection connect to a new GPU process through send(). Does nothing without a
    /// connection. Only gpuProcessConnectionDidClose() calls it: that holds the reference that keeps this backend alive
    /// through these calls, which Swift's self does not.
    @cxx
    @implementation
    func disconnectFromClosedGPUProcessConnection() {
        if isGPUProcessConnectionClosed() {
            return
        }
        notifyWebProcessOfGPUProcessConnectionClose()
        disconnectGPUProcess()
        m_remoteResourceCacheProxy.get().disconnect()
        disconnectImageBuffers()
        disconnectImageBufferSets()
        sendCreateImageBuffers()
        sendCreateImageBufferSets()
    }

    /// Has the GPU process turn an image buffer into a NativeImage without copying its pixels.
    ///
    /// Takes the buffer out of the table of this backend's buffers, then makes the NativeImage that stands for it and
    /// sends the message that names both.
    @cxx
    @implementation
    func sinkIntoNativeImage(_ imageBuffer: WebKit.RemoteImageBufferProxy) -> WebKit.RefPtrRemoteNativeImageProxy {
        let identifier = imageBuffer.renderingResourceIdentifier()
        let removed = m_imageBuffers.remove(identifier)
        #if ASSERT_ENABLED
        precondition(removed)
        #else
        _ = removed
        #endif
        let nativeImage = createNativeImageForSink(imageBuffer)
        // A NativeImage the resource cache makes is never null, so this guard only unwraps.
        guard let image = nativeImage.get() else {
            return nativeImage
        }
        guard let connection = self.connection().get() else {
            return nativeImage
        }
        noteSend(
            .RemoteRenderingBackend_SinkImageBufferIntoNativeImage,
            Messages.RemoteRenderingBackend.sendSinkImageBufferIntoNativeImage(
                connection,
                m_identifier,
                identifier,
                image.renderingResourceIdentifier()
            )
        )
        return nativeImage
    }

    /// Makes an image buffer and has the GPU process make its counterpart.
    ///
    /// Makes this process's image buffer with the backend the rendering mode calls for, then sends the message that
    /// creates the buffer in the GPU process, and only then puts it in the table of this backend's buffers: the send can
    /// reconnect to the GPU process, which sends the table's buffers again. Null if no backend can be made.
    @cxx
    @implementation
    func createImageBuffer(
        _ size: WebCore.FloatSize,
        _ renderingMode: WebCore.RenderingMode,
        _ purpose: WebCore.RenderingPurpose,
        _ resolutionScale: Float,
        _ colorSpace: WebCore.ColorSpace,
        _ bufferFormat: WebCore.ImageBufferFormat
    ) -> WebKit.RefPtrRemoteImageBufferProxy {
        let result = makeImageBuffer(size, renderingMode, purpose, resolutionScale, colorSpace, bufferFormat)
        guard let imageBuffer = result.get() else {
            return result
        }
        sendCreateImageBuffer(imageBuffer, bufferFormat.useLosslessCompression)
        addImageBuffer(imageBuffer)
        return result
    }

    /// Takes an image buffer out of this backend's table of buffers and serializes it for another process.
    @cxx
    @implementation
    func moveToSerializedBuffer(_ imageBuffer: WebKit.RemoteImageBufferProxy) -> WebKit.UniqueRemoteSerializedImageBufferProxy {
        let removed = m_imageBuffers.remove(imageBuffer.renderingResourceIdentifier())
        #if ASSERT_ENABLED
        precondition(removed)
        #else
        _ = removed
        #endif
        return createSerializedBuffer(imageBuffer)
    }

    /// Asks the GPU process for the bitmap that backs a NativeImage.
    ///
    /// Null if the send fails or the GPU process has no bitmap for it.
    @cxx
    @implementation
    func nativeImageBitmap(_ image: borrowing WebKit.RemoteNativeImageProxy) -> WebKit.RefPtrShareableBitmap {
        guard let connection = self.connection().get() else {
            return WebKit.RefPtrShareableBitmap()
        }
        var reply = Messages.RemoteRenderingBackend.sendNativeImageBitmap(connection, m_identifier, image.renderingResourceIdentifier())
        guard reply.succeeded else {
            noteFailedSyncSend(.RemoteRenderingBackend_NativeImageBitmap)
            return WebKit.RefPtrShareableBitmap()
        }
        guard reply.handle.hasValue else {
            return WebKit.RefPtrShareableBitmap()
        }
        return adoptNativeImageBitmapHandle(&reply.handle)
    }

    #if WTF_PLATFORM_COCOA
    /// Sends the buffer sets that were queued to be prepared for display.
    ///
    /// Each set is told it is about to be prepared, which makes its buffers non-volatile as far as it knows. The send
    /// waits for the reply when a front buffer might be volatile, to find out whether its pixels could be copied or it
    /// had been discarded.
    @cxx
    @implementation
    func endPreparingImageBufferSetsForDisplay() {
        if m_bufferSetsToPrepare.isEmpty() {
            return
        }
        var needsSync = false
        for perLayerData in m_bufferSetsToPrepare {
            let bufferSet = perLayerData.bufferSet.get()
            if bufferSet.requestedVolatility().contains(.Front) {
                needsSync = true
            }
            bufferSet.clearVolatility()
            bufferSet.willPrepareForDisplay()
        }
        sendPrepareImageBufferSetsForDisplay(needsSync)
        m_bufferSetsToPrepare.shrink(0)
    }
    #endif

    /// Takes over an image buffer another process handed on, whose pixels stay in the GPU process.
    ///
    /// Makes this process's image buffer for the handle, then names it to the GPU process. Null if no backend can be made.
    @cxx
    @implementation
    func takeTransferredBuffer(_ handle: WebCore.ImageBufferTransferHandle) -> WebKit.RefPtrRemoteImageBufferProxy {
        let result = createImageBufferForTransfer(handle)
        guard let imageBuffer = result.get() else {
            return result
        }
        guard let connection = self.connection().get() else {
            return result
        }
        noteSend(
            .RemoteRenderingBackend_TakeTransferredBuffer,
            Messages.RemoteRenderingBackend.sendTakeTransferredBuffer(
                connection,
                m_identifier,
                handle,
                imageBuffer.renderingResourceIdentifier(),
                imageBuffer.contextIdentifier()
            )
        )
        return result
    }

    /// Has the GPU process make the image buffer set's counterpart.
    ///
    /// The send of createImageBufferSet() and, for each set still alive, of the reconnection to a new GPU process. A
    /// member of its own because only C++ can hold the sets.
    @cxx
    @implementation
    func sendCreateImageBufferSet(_ bufferSet: WebKit.RemoteImageBufferSetProxy) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CreateImageBufferSet,
            Messages.RemoteRenderingBackend.sendCreateImageBufferSet(
                connection,
                m_identifier,
                bufferSet.bufferSetIdentifier(),
                bufferSet.contextIdentifier()
            )
        )
    }

    /// Tells the GPU process that an image buffer set is gone.
    ///
    /// The caller has taken it out of the table of sets.
    @cxx
    @implementation
    func sendReleaseImageBufferSet(_ identifier: WebKit.ImageBufferSetIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseImageBufferSet,
            Messages.RemoteRenderingBackend.sendReleaseImageBufferSet(connection, m_identifier, identifier)
        )
    }

    /// Has the GPU process make an image buffer's counterpart, with the backing store this process allocated if it did.
    ///
    /// A buffer that has client-allocated backing store sends CreateMappableImageBuffer, which carries the handle that
    /// only C++ can take out of its optional, so sendCreateMappableImageBuffer() sends it and says so. Any other buffer
    /// sends CreateImageBuffer, and the GPU process allocates the pixels.
    @cxx
    @implementation
    func sendCreateImageBuffer(_ imageBuffer: WebKit.RemoteImageBufferProxy, _ useLosslessCompression: WebCore.UseLosslessCompression) {
        if sendCreateMappableImageBuffer(imageBuffer, useLosslessCompression) {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CreateImageBuffer,
            Messages.RemoteRenderingBackend.sendCreateImageBuffer(
                connection,
                m_identifier,
                imageBuffer.logicalSize(),
                imageBuffer.renderingMode(),
                imageBuffer.renderingPurpose(),
                imageBuffer.resolutionScale(),
                imageBuffer.colorSpace(),
                WebCore.ImageBufferFormat(pixelFormat: imageBuffer.pixelFormat(), useLosslessCompression: useLosslessCompression),
                imageBuffer.renderingResourceIdentifier(),
                imageBuffer.contextIdentifier()
            )
        )
    }

    /// Tells the GPU process which serialized buffer an image buffer's contents move to.
    @cxx
    @implementation
    func sendMoveToSerializedBuffer(
        _ identifier: WebCore.RenderingResourceIdentifier,
        _ serializedIdentifier: WebKit.RemoteSerializedImageBufferIdentifier
    ) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_MoveToSerializedBuffer,
            Messages.RemoteRenderingBackend.sendMoveToSerializedBuffer(
                connection,
                m_identifier,
                identifier,
                serializedIdentifier
            )
        )
    }

    /// Asks the GPU process to move a serialized buffer to its transfer heap, and waits for it.
    ///
    /// The buffer is then already in place when the message naming it is sent, so a recipient's claim never has to wait
    /// for this process. Empty if the send fails.
    @cxx
    @implementation
    func moveSerializedBufferToTransferHeap(
        _ serialized: WebKit.RemoteSerializedImageBufferProxy
    ) -> WebKit.ImageBufferTransferIdentifierOrNone {
        guard let connection = self.connection().get() else {
            return WebKit.ImageBufferTransferIdentifierOrNone.none()
        }
        let reply = Messages.RemoteRenderingBackend.sendMoveSerializedBufferToTransferHeap(
            connection,
            m_identifier,
            serialized.serializedIdentifier()
        )
        guard reply.succeeded else {
            noteFailedSyncSend(.RemoteRenderingBackend_MoveSerializedBufferToTransferHeap)
            return WebKit.ImageBufferTransferIdentifierOrNone.none()
        }
        guard let identifier = Optional(fromCxx: reply.transferIdentifier) else {
            return WebKit.ImageBufferTransferIdentifierOrNone.none()
        }
        return WebKit.ImageBufferTransferIdentifierOrNone(identifier: identifier, hasValue: true)
    }

    /// Creates a snapshot in the GPU process, and waits for it, so that the snapshot exists before any frame hosted
    /// elsewhere is asked to record into it.
    @cxx
    @implementation
    func createSnapshot(
        _ snapshotIdentifier: WebKit.RemoteSnapshotIdentifier,
        _ rootFrameIdentifier: WebCore.FrameIdentifier,
        _ size: WebCore.FloatSize
    ) {
        guard let connection = self.connection().get() else {
            return
        }
        let reply = Messages.RemoteRenderingBackend.sendCreateSnapshot(
            connection,
            m_identifier,
            snapshotIdentifier,
            rootFrameIdentifier,
            size
        )
        if !reply.succeeded {
            noteFailedSyncSend(.RemoteRenderingBackend_CreateSnapshot)
        }
    }

    @cxx
    @implementation
    func releaseImageBuffer(_ imageBuffer: WebKit.RemoteImageBufferProxy) {
        let identifier = imageBuffer.renderingResourceIdentifier()
        let removed = m_imageBuffers.remove(identifier)
        #if ASSERT_ENABLED
        precondition(removed)
        #else
        _ = removed
        #endif
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseImageBuffer,
            Messages.RemoteRenderingBackend.sendReleaseImageBuffer(connection, m_identifier, identifier)
        )
    }

    /// Drops the shared memory that getPixelBuffer reads into, and tells the GPU process to drop it too.
    @cxx
    @implementation
    func destroyGetPixelBufferSharedMemory() {
        if m_getPixelBufferSharedMemory.get() == nil {
            return
        }
        m_getPixelBufferSharedMemory = .init()
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_DestroyGetPixelBufferSharedMemory,
            Messages.RemoteRenderingBackend.sendDestroyGetPixelBufferSharedMemory(connection, m_identifier)
        )
    }

    // The resources a backend caches in the GPU process, which it names by identifier after that: a cache send for
    // each kind, and a release send that does nothing (it does not connect to a GPU process) without a connection.

    @cxx
    @implementation
    func cacheNativeImage(
        _ handleArgument: WebCore.ShareableBitmapHandleArgument,
        _ renderingResourceIdentifier: WebCore.RenderingResourceIdentifier
    ) {
        // A consuming parameter of a C++ class type cannot be implemented in Swift, so the handle comes in a box that this
        // takes it out of, as ShareableBitmap::create() does.
        let handle = handleArgument.take()
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheNativeImage,
            Messages.RemoteRenderingBackend.sendCacheNativeImage(connection, m_identifier, consume handle, renderingResourceIdentifier)
        )
    }

    /// Adopts a shared NativeImage, whose contents the GPU process publishes in the shared resource cache, into this
    /// backend's cache, so that drawing it needs no further set up.
    @cxx
    @implementation
    func cacheNativeImageFromSharedNativeImage(_ image: WebKit.RemoteNativeImageProxy) {
        // The reference is made before the send, as it was when the message was built as an argument of the send.
        let reference = m_remoteResourceCacheProxy.get().recordSharedNativeImageUse(image)
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheNativeImageFromSharedNativeImage,
            Messages.RemoteRenderingBackend.sendCacheNativeImageFromSharedNativeImage(connection, m_identifier, reference)
        )
    }

    @cxx
    @implementation
    func releaseNativeImage(_ identifier: WebCore.RenderingResourceIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseNativeImage,
            Messages.RemoteRenderingBackend.sendReleaseNativeImage(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func cachePathImpl(_ path: WebCore.PathImpl, _ identifier: WebKit.RemotePathImplIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CachePathImpl,
            Messages.RemoteRenderingBackend.sendCachePathImpl(connection, m_identifier, path, identifier)
        )
    }

    @cxx
    @implementation
    func releasePathImpl(_ identifier: WebKit.RemotePathImplIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleasePathImpl,
            Messages.RemoteRenderingBackend.sendReleasePathImpl(connection, m_identifier, identifier)
        )
    }

    /// The send of cacheFontCustomPlatformData(), whose data C++ serializes before it calls this send.
    @cxx
    @implementation
    func sendCacheFontCustomPlatformData(_ data: WebCore.FontCustomPlatformSerializedData) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheFontCustomPlatformData,
            Messages.RemoteRenderingBackend.sendCacheFontCustomPlatformData(connection, m_identifier, data)
        )
    }

    @cxx
    @implementation
    func releaseFont(_ identifier: WebCore.RenderingResourceIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseFont,
            Messages.RemoteRenderingBackend.sendReleaseFont(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func releaseFontCustomPlatformData(_ identifier: WebCore.RenderingResourceIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseFontCustomPlatformData,
            Messages.RemoteRenderingBackend.sendReleaseFontCustomPlatformData(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func cacheGradient(_ gradient: borrowing WebCore.Gradient, _ identifier: WebKit.RemoteGradientIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheGradient,
            Messages.RemoteRenderingBackend.sendCacheGradient(connection, m_identifier, gradient, identifier)
        )
    }

    @cxx
    @implementation
    func releaseGradient(_ identifier: WebKit.RemoteGradientIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseGradient,
            Messages.RemoteRenderingBackend.sendReleaseGradient(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func cacheFreeformGradient(_ gradient: WebCore.FreeformGradient, _ identifier: WebKit.RemoteFreeformGradientIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheFreeformGradient,
            Messages.RemoteRenderingBackend.sendCacheFreeformGradient(connection, m_identifier, gradient, identifier)
        )
    }

    @cxx
    @implementation
    func releaseFreeformGradient(_ identifier: WebKit.RemoteFreeformGradientIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseFreeformGradient,
            Messages.RemoteRenderingBackend.sendReleaseFreeformGradient(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func cacheMeshGradient(_ gradient: WebCore.MeshGradient, _ identifier: WebKit.RemoteMeshGradientIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheMeshGradient,
            Messages.RemoteRenderingBackend.sendCacheMeshGradient(connection, m_identifier, gradient, identifier)
        )
    }

    @cxx
    @implementation
    func releaseMeshGradient(_ identifier: WebKit.RemoteMeshGradientIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseMeshGradient,
            Messages.RemoteRenderingBackend.sendReleaseMeshGradient(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func cacheFilter(_ filter: WebCore.Filter) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CacheFilter,
            Messages.RemoteRenderingBackend.sendCacheFilter(connection, m_identifier, filter)
        )
    }

    @cxx
    @implementation
    func releaseFilter(_ identifier: WebCore.RenderingResourceIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseFilter,
            Messages.RemoteRenderingBackend.sendReleaseFilter(connection, m_identifier, identifier)
        )
    }

    /// The two sends of cacheDisplayList(), around the recording of the display list, which C++ makes with a recorder
    /// that is a stack object of a class Swift cannot construct.
    @cxx
    @implementation
    func sendCreateDisplayListRecorder(_ recorderIdentifier: WebKit.RemoteDisplayListRecorderIdentifier) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_CreateDisplayListRecorder,
            Messages.RemoteRenderingBackend.sendCreateDisplayListRecorder(connection, m_identifier, recorderIdentifier)
        )
    }

    @cxx
    @implementation
    func sendSinkDisplayListRecorderIntoDisplayList(
        _ recorderIdentifier: WebKit.RemoteDisplayListRecorderIdentifier,
        _ displayListIdentifier: WebKit.RemoteDisplayListIdentifier
    ) {
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_SinkDisplayListRecorderIntoDisplayList,
            Messages.RemoteRenderingBackend.sendSinkDisplayListRecorderIntoDisplayList(
                connection,
                m_identifier,
                recorderIdentifier,
                displayListIdentifier
            )
        )
    }

    @cxx
    @implementation
    func releaseDisplayList(_ identifier: WebKit.RemoteDisplayListIdentifier) {
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseDisplayList,
            Messages.RemoteRenderingBackend.sendReleaseDisplayList(connection, m_identifier, identifier)
        )
    }

    @cxx
    @implementation
    func releaseMemory() {
        m_remoteResourceCacheProxy.get().releaseMemory()
        if isGPUProcessConnectionClosed() {
            return
        }
        guard let connection = self.connection().get() else {
            return
        }
        noteSend(
            .RemoteRenderingBackend_ReleaseMemory,
            Messages.RemoteRenderingBackend.sendReleaseMemory(connection, m_identifier)
        )
    }

    @cxx
    @implementation
    func isCurrent() -> Bool {
        guard let dispatcher = m_dispatcher.get().get() else {
            return false
        }
        return dispatcher.isCurrent()
    }

    @cxx
    @implementation
    func didClose(_ connection: IPC.Connection) {
        gpuProcessConnectionDidClose()
    }

    @cxx
    @implementation
    func nativeImageCountForTesting() -> UInt32 {
        m_remoteResourceCacheProxy.get().nativeImageCountForTesting()
    }

    /// Allocates the shared memory that getPixelBuffer reads into, or returns no handle while the one held is large enough.
    @cxx
    @implementation
    func updateSharedMemoryForGetPixelBuffer(_ dataSize: Int) -> WebKit.OptionalSharedMemoryHandle {
        if destroyGetPixelBufferTimerIsActive() {
            stopDestroyGetPixelBufferTimer()
        }
        if let existing = m_getPixelBufferSharedMemory.get(), dataSize <= existing.size() {
            startDestroyGetPixelBufferTimer()
            return .init()
        }
        destroyGetPixelBufferSharedMemory()
        let allocated = WebCore.SharedMemory.allocate(dataSize)
        guard let memory = allocated.get() else {
            return .init()
        }
        var handle = memory.createHandle(.ReadWrite)
        guard handle.hasValue else {
            return .init()
        }
        m_getPixelBufferSharedMemory = allocated
        WebKit.RemoteRenderingBackendProxy.takeGraphicsOwnership(&handle)
        startDestroyGetPixelBufferTimer()
        return handle
    }

    /// Drops the connection and what hangs on it, and leaves the backend unresponsive until the next send reconnects.
    @cxx
    @implementation
    func disconnectGPUProcess() {
        if destroyGetPixelBufferTimerIsActive() {
            stopDestroyGetPixelBufferTimer()
        }
        m_getPixelBufferSharedMemory = .init()
        m_renderingUpdateID = .init()
        m_didRenderingUpdateID = .init()
        invalidateConnection()
        m_connection = .init()
        m_isResponsive = false
        m_gpuProcessConnection = .init()
        m_gpuProcessIPCConnection = .init()
    }

    #if WTF_PLATFORM_COCOA
    /// Queues a buffer set to be prepared for display by endPreparingImageBufferSetsForDisplay().
    @cxx
    @implementation
    func prepareImageBufferSetForDisplay(_ bufferSetToPrepare: WebKit.RemoteRenderingBackendProxy.LayerPrepareBuffersData) {
        m_bufferSetsToPrepare.append(consuming: copy bufferSetToPrepare)
    }

    @cxx
    @implementation
    func startPreparingImageBufferSetsForDisplay() {
        #if ASSERT_ENABLED
        precondition(m_bufferSetsToPrepare.isEmpty())
        #endif
    }
    #endif

    @cxx
    @implementation
    func didPaintLayers() {
        m_remoteResourceCacheProxy.get().didPaintLayers()
    }

    @cxx
    @implementation
    func didFinalizeRenderingUpdate(_ didRenderingUpdateID: WebKit.RenderingUpdateID) {
        #if ASSERT_ENABLED
        precondition(didRenderingUpdateID.toUInt64() <= m_renderingUpdateID.toUInt64())
        #endif
        m_didRenderingUpdateID =
            didRenderingUpdateID.toUInt64() <= m_renderingUpdateID.toUInt64() ? didRenderingUpdateID : m_renderingUpdateID
    }

    @cxx
    @implementation
    func ensureBackendCreated() -> WebKit.RemoteRenderingBackendIdentifier {
        ensureGPUProcessConnection()
        return m_identifier
    }

    @cxx
    @implementation
    func connection() -> WebKit.RefPtrStreamClientConnection {
        ensureGPUProcessConnection()
        if !m_isResponsive {
            return WebKit.RefPtrStreamClientConnection()
        }
        return m_connection
    }

    /// The connection of the GPU process connection that connection() was created on.
    @cxx
    @implementation
    func gpuProcessIPCConnection() -> WebKit.RefPtrIPCConnection {
        ensureGPUProcessConnection()
        return m_gpuProcessIPCConnection
    }

    @cxx
    @implementation
    func cachedImageBuffer(_ imageBuffer: borrowing WebCore.ImageBuffer) -> WebKit.RefPtrRemoteImageBufferProxy {
        let cached = m_imageBuffers.get(imageBuffer.renderingResourceIdentifier()).get()
        #if ASSERT_ENABLED
        precondition(
            cached.get().map { $0.renderingResourceIdentifier().toUInt64() == imageBuffer.renderingResourceIdentifier().toUInt64() } ?? true
        )
        #endif
        return cached
    }

    /// The backend that stands in for a serialized buffer's, or none.
    ///
    /// The pixels exist in the GPU process, so this process cannot allocate a backing store here: it either re-adopts
    /// the one it handed over, or stands in for the GPU process's one with a backend that has no pixels of its own.
    @cxx
    @implementation
    static func createBackendForSerializedBuffer(
        _ parameters: WebCore.ImageBufferParameters,
        _ renderingMode: WebCore.RenderingMode,
        _ handle: WebKit.OptionalImageBufferBackendHandle
    ) -> WebKit.UniqueImageBufferBackend {
        switch renderingMode {
        case .Accelerated:
            #if HAVE_IOSURFACE
            if !hasBackendHandle(handle) {
                return createRemoteIOSurfaceBackend(parameters)
            }
            #endif
            fallthrough
        case .Unaccelerated:
            return createShareableBitmapBackend(parameters, handle)
        case .PDFDocument, .DisplayList:
            // FIXME: PDFDocument and DisplayList are only meaningful for a GraphicsContext. Add a type-specific rendering mode, such as ImageBufferRenderingMode, so that they cannot be passed here.
            preconditionFailure("A serialized image buffer has no PDFDocument or DisplayList backend")
        @unknown default:
            preconditionFailure("Unknown rendering mode")
        }
    }
}

#endif // ENABLE_GPU_PROCESS
