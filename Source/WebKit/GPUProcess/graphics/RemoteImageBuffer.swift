// Copyright (C) 2020-2022 Apple Inc. All rights reserved.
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

#if ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_CG_RENDERER_SWIFT

@_spi(WebKitGPU) internal import WebCore
import WebCore_Private
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebKit_Internal

// The receiver of an image buffer's messages, from the buffer's creation until the rendering backend releases it, on the
// backend's work queue. The buffer is a WebCore::ImageBuffer, with the backend it was made with; its context, which
// receives its drawing, does what takes the WebCore types that Swift can't handle safely. Until then, it counts the buffer
// in the shared resource cache, and keeps the GPU process's rendering resources.
@_expose(Cxx)
final class RemoteImageBuffer {
    @_expose(!Cxx)
    let imageBuffer: WebCore.ImageBuffer
    private let identifier: UInt64
    private let backend: WebKit.RemoteRenderingBackend
    private let context: WebKit.RemoteImageBufferGraphicsContext
    // The drawing of a buffer whose drawing is recorded (RenderingMode::DisplayList), which its context can't draw.
    private var recordedDrawing: RemoteCGRendererRecordedDrawing?
    // The signal that FlushContext signals once the buffer's drawing is flushed.
    private var flushSignal: FlushSignal?
    // Whether the buffer is still counted, and what it keeps until it isn't (releaseImageBuffer()).
    private var countsImageBuffer = true
    private var renderingResourcesRequest = WebKit.ScopedRenderingResourcesRequest.acquire()

    @_expose(!Cxx)
    private init(
        imageBuffer: WebCore.ImageBuffer,
        identifier: UInt64,
        backend: WebKit.RemoteRenderingBackend,
        context: WebKit.RemoteImageBufferGraphicsContext
    ) {
        self.imageBuffer = imageBuffer
        self.identifier = identifier
        self.backend = backend
        self.context = context
        resourceCache.didCreateImageBuffer(imageBuffer.renderingPurpose(), imageBuffer.renderingMode())
    }

    deinit {
        releaseImageBuffer()
    }

    private var resourceCache: WebKit.RemoteSharedResourceCache {
        backend.sharedResourceCache()
    }

    // A receiver of the buffer's messages, which the backend's stream connection keeps until stopReceivingMessages(): nil
    // if another receiver has the identifier.
    @_expose(!Cxx)
    static func create(
        _ imageBuffer: WebCore.ImageBuffer,
        identifier: UInt64,
        contextIdentifier: WebKit.RemoteGraphicsContextIdentifier,
        backend: WebKit.RemoteRenderingBackend
    ) -> RemoteImageBuffer? {
        let context = WebKit.RemoteImageBufferGraphicsContext.createForSwift(imageBuffer, contextIdentifier, backend)
        let receiver = RemoteImageBuffer(imageBuffer: imageBuffer, identifier: identifier, backend: backend, context: context)
        if imageBuffer.renderingMode() == .DisplayList {
            // Another receiver of drawing has the context's identifier: the message is invalid.
            guard let drawing = startRecordedDrawing(context, contextIdentifier, backend) else {
                receiver.releaseImageBuffer()
                return nil
            }
            receiver.recordedDrawing = drawing
        }
        let forwarder = WebKit.RemoteImageBufferMessageForwarder.create(target: receiver)
        guard WebKit.tryStartReceivingSwiftMessages(backend, forwarder, .RemoteImageBuffer, identifier) else {
            context.stopListeningForIPC()
            receiver.recordedDrawing?.stopRecording()
            receiver.releaseImageBuffer()
            return nil
        }
        return receiver
    }

    // Stops counting the buffer, and unwinds its context's state stack, whose restores may never come, as the web process may
    // have gone.
    private func releaseImageBuffer() {
        guard countsImageBuffer else {
            return
        }
        countsImageBuffer = false
        resourceCache.didReleaseImageBuffer(imageBuffer.renderingPurpose(), imageBuffer.renderingMode())
        renderingResourcesRequest = WebKit.ScopedRenderingResourcesRequest()
        // Volatile image buffers do not have contexts.
        guard imageBuffer.volatilityState() != .Volatile, imageBuffer.hasBackend() else {
            return
        }
        let drawing = WebCore.ImageBufferDrawing(imageBuffer)
        drawing.context().unwindStateStack()
    }

    // Records the drawing of a buffer whose drawing is recorded, which its context's recording draws where the buffer is drawn,
    // until the buffer no longer receives drawing.
    private static func startRecordedDrawing(
        _ context: WebKit.RemoteImageBufferGraphicsContext,
        _ contextIdentifier: WebKit.RemoteGraphicsContextIdentifier,
        _ backend: WebKit.RemoteRenderingBackend
    ) -> RemoteCGRendererRecordedDrawing? {
        let backendState = backend.state
        let (recordedDrawing, forwarder) = RemoteCGRendererRecordedDrawing.create(
            resources: RemoteCGRendererResources(recorderOf: backend),
            displayLists: backendState.displayLists,
            videoFrameSources: backendState.videoFrameSources,
            backend: backend
        )
        guard WebKit.tryStartReceivingSwiftMessages(backend, forwarder, .RemoteCGRenderer, contextIdentifier.toUInt64())
        else {
            return nil
        }
        // Safety: the drawing is retained once, which only the placeholder that the context gives it releases.
        unsafe context.installRecordedDrawing(UInt(bitPattern: unsafe Unmanaged.passRetained(recordedDrawing).toOpaque()))
        return recordedDrawing
    }

    // The buffer's messages, and its context's, stop coming; the buffer stops being counted.
    @_expose(!Cxx)
    func stopReceivingMessages() {
        context.stopListeningForIPC()
        recordedDrawing?.stopRecording()
        _ = backend.tryStopReceivingMessages(.RemoteImageBuffer, identifier)
        releaseImageBuffer()
    }

    // The pixels of a buffer that holds them, which isn't a layer's: other messages are invalid.
    private func checkPixelsCanBeRead() throws(InvalidMessage) {
        try messageCheck("Backend does not hold pixels") {
            let renderingMode = imageBuffer.renderingMode()
            return renderingMode != .PDFDocument && renderingMode != .DisplayList
        }
        try messageCheck("We should not interact with the pixelBuffer for LayerBacking") {
            imageBuffer.renderingPurpose() != .LayerBacking
        }
    }

    // This is using location and size as opposed to rect because invalid rect object gets restricted by IPC rect object
    // decoder and triggers timeout in WebContent process.
    func getPixelBuffer(
        outputFormat: CxxDecodedArguments.RemoteImageBuffer.GetPixelBufferOutputFormat,
        srcPoint: IPCTypes.IntPoint,
        srcSize: IPCTypes.IntSize
    ) throws(InvalidMessage) {
        try checkPixelsCanBeRead()
        let result = context.getPixelBuffer(outputFormat, srcPoint.x, srcPoint.y, srcSize.width, srcSize.height)
        try messageCheck("No shared memory for getPixelBufferForImageBuffer") {
            result != .NoSharedMemory
        }
        try messageCheck("Pixel format not supported") {
            result != .UnsupportedFormat
        }
        try messageCheck("Shmem for return of getPixelBuffer is too small") {
            result != .SharedMemoryTooSmall
        }
    }

    func getPixelBufferWithNewMemory(
        handle: CxxDecodedArguments.RemoteImageBuffer.GetPixelBufferWithNewMemoryHandle,
        outputFormat: CxxDecodedArguments.RemoteImageBuffer.GetPixelBufferWithNewMemoryOutputFormat,
        srcPoint: IPCTypes.IntPoint,
        srcSize: IPCTypes.IntSize
    ) throws(InvalidMessage) {
        try messageCheck("Shared memory could not be mapped.") {
            context.setPixelBufferSharedMemory(handle)
        }
        try getPixelBuffer(outputFormat: outputFormat, srcPoint: srcPoint, srcSize: srcSize)
    }

    func putPixelBuffer(
        connection: IPC.StreamServerConnection,
        pixelBuffer: borrowing WebCore.PixelBufferSourceView,
        srcPoint: WebCore.IntPoint,
        srcSize: WebCore.IntSize,
        destPoint: WebCore.IntPoint,
        destFormat: WebCore.AlphaPremultiplication
    ) throws(InvalidMessage) {
        try messageCheck("putPixelBuffer() should not be called if (resolutionScale() != 1)") {
            imageBuffer.resolutionScale() == 1
        }
        try checkPixelsCanBeRead()
        imageBuffer.putPixelBuffer(pixelBuffer, WebCore.IntRect(srcPoint, srcSize), destPoint, destFormat)
    }

    func copyNativeImage(image: IPCTypes.RenderingResourceIdentifier) throws(InvalidMessage) {
        try messageCheck("NativeImage could not be created, or already exists") {
            context.copyNativeImage(image.rawValue)
        }
    }

    func convertToLuminanceMask() {
        imageBuffer.convertToLuminanceMask()
    }

    func transformToColorSpace(connection: IPC.StreamServerConnection, colorSpace: WebCore.ColorSpace) {
        imageBuffer.transformToColorSpace(colorSpace)
    }

    func setFlushSignal(signal: consuming IPCTypes.Signal) {
        flushSignal = FlushSignal(signal)
    }

    func flushContext() throws(InvalidMessage) {
        try messageCheck("Cannot flush context without a valid flush signal. Use FlushContextSync for synchronous flushing.") {
            flushSignal != nil
        }
        imageBuffer.flushDrawingContext()
        flushSignal?.signal.signal()
    }

    func flushContextSync() {
        imageBuffer.flushDrawingContext()
    }

    func getEffectiveRenderingModeForTesting(connection: IPC.StreamServerConnection) -> WebCore.OptionalRenderingMode {
        imageBuffer.getEffectiveRenderingModeForTesting()
    }

    func getBackendHandle(reply: consuming RemoteImageBufferGetBackendHandleReply) {
        let context = context
        reply.send { encoder in
            context.encodeBackendHandle(encoder)
        }
    }

    #if WTF_PLATFORM_COCOA
    // The finished signal is signalled once the display is done with the buffer, or once it gives up waiting.
    func prepareForDisplay(finishedSignal: consuming IPCTypes.Semaphore, reply: consuming RemoteImageBufferPrepareForDisplayReply) {
        let context = context
        reply.send { encoder in
            context.encodeDisplayBuffer(encoder)
        }
        context.waitForDisplayBuffer()
        finishedSignal.signal()
    }
    #endif
}

// A flush signal, which the receiver keeps in a class since IPCTypes.Signal is ~Copyable.
private final class FlushSignal {
    let signal: IPCTypes.Signal

    init(_ signal: consuming IPCTypes.Signal) {
        self.signal = signal
    }
}

#if !ENABLE_RE_DYNAMIC_CONTENT_SCALING

extension WebKit.RemoteImageBufferGraphicsContext {
    /// Starts the receiver of the drawing, if the context lends a renderer.
    @cxx
    @implementation
    func startListeningForIPC() {
        // The image buffer's Swift receiver records the drawing of one whose drawing is recorded (installRecordedDrawing()).
        if !isSwiftRendererLender() {
            precondition(drawingTarget().renderingMode() == WebCore.RenderingMode.DisplayList)
            return
        }
        let forwarder = RemoteCGRenderer.createMessageReceiver(backend: renderingBackend(), target: drawingTarget())
        forwarder.ptr().setStateLender(self)
        startReceivingMessages(forwarder.ptr())
    }

    /// Caches a copy of the buffer's image, or a placeholder if there is none, as the native image with the identifier: false
    /// if one already has it.
    @cxx
    @implementation
    func copyNativeImage(_ imageIdentifier: UInt64) -> Bool {
        // The buffer may have failed to allocate, or the copy may fail.
        guard let image = imageBuffer().copyNativeImage().get() ?? WebKit.RemoteRenderingBackend.createPlaceholderNativeImage().get() else {
            return false
        }
        return renderingBackend().putNativeImageInCache(image, WebCore.RenderingResourceIdentifier(imageIdentifier), false)
    }

    /// Copies the pixels of the rect into the shared memory that the rendering backend keeps for them, as the buffer's
    /// getPixelBuffer() gives them in the format, or zeroes the memory if it gives none.
    @cxx
    @implementation
    func getPixelBuffer(
        _ outputFormat: CxxDecodedArguments.RemoteImageBuffer.GetPixelBufferOutputFormat,
        _ x: Int32,
        _ y: Int32,
        _ width: Int32,
        _ height: Int32
    ) -> WebKit.RemoteImageBufferPixelsResult {
        guard let memory = renderingBackend().sharedMemoryForGetPixelBuffer().get() else {
            return .NoSharedMemory
        }
        guard let destinationFormat = Optional(fromCxx: outputFormat.take()) else {
            preconditionFailure("The output format was already taken")
        }
        guard WebCore.ImageBuffer.supportedPixelBufferFormats(destinationFormat.pixelFormat) else {
            return .UnsupportedFormat
        }
        let srcRect = WebCore.IntRect(WebCore.IntPoint(x, y), WebCore.IntSize(width, height))
        let allocator = WebCore.ImageBufferAllocator.defaultAllocator()
        guard let pixelBuffer = imageBuffer().getPixelBuffer(destinationFormat, srcRect, allocator).get() else {
            WebKit.RemoteImageBufferGraphicsContext.zeroPixelBufferBytes(memory)
            return .Copied
        }
        guard WebKit.RemoteImageBufferGraphicsContext.copyPixelBufferBytes(memory, pixelBuffer) else {
            return .SharedMemoryTooSmall
        }
        return .Copied
    }

    /// Waits until the display is done with the buffer displayed last, or until a timeout.
    @cxx
    @implementation
    func waitForDisplayBuffer() {
        let fence = takeDisplayBufferFence()
        _ = fence.get()?.waitFor(WebCore.delegatedContentsFinishedTimeout)
    }

    /// Prepares the buffer for display, and encodes the send right of the surface to display, or none.
    ///
    /// The display may still be drawing it: waitForDisplayBuffer() waits until it is done, or until a timeout.
    @cxx
    @implementation
    func encodeDisplayBuffer(_ encoder: IPC.SwiftReplyEncoder) {
        var displayDelegate = displayDelegate().get()
        if displayDelegate == nil {
            displayDelegate = imageBuffer().layerContentsDisplayDelegate().get()
            setDisplayDelegate(WebCore.RefPtrGraphicsLayerContentsDisplayDelegate(displayDelegate))
        } else {
            imageBuffer().prepareForDisplay()
        }
        guard let displayDelegate, let contents = Optional(fromCxx: displayDelegate.delegatedContents()) else {
            setDisplayBufferFence(WebKit.RefPtrPlatformCALayerDelegatedContentsFence())
            IPCTypes.MachSendRight.encode(IPCTypes.MachSendRight(), to: encoder)
            return
        }
        setDisplayBufferFence(contents.finishedFence)
        // Safety: contents owns the send right for the whole call, and init(copying:) takes its own send reference.
        IPCTypes.MachSendRight.encode(IPCTypes.MachSendRight(copying: unsafe contents.surface.sendRight()), to: encoder)
    }

    /// Maps the memory of the handle as the shared memory that the rendering backend keeps for pixels: false if it can't be
    /// mapped, in which case the backend keeps none.
    @cxx
    @implementation
    func setPixelBufferSharedMemory(_ handle: CxxDecodedArguments.RemoteImageBuffer.GetPixelBufferWithNewMemoryHandle) -> Bool {
        let backend = renderingBackend()
        backend.setSharedMemoryForGetPixelBuffer(WebCore.RefPtrSharedMemory())
        guard let memoryHandle = Optional(fromCxx: handle.take()) else {
            preconditionFailure("The memory handle was already taken")
        }
        let sharedMemory = WebCore.SharedMemory.map(consuming: memoryHandle, .ReadWrite, .No)
        guard sharedMemory.get() != nil else {
            return false
        }
        backend.setSharedMemoryForGetPixelBuffer(sharedMemory)
        return true
    }
}

#endif

#endif // ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_CG_RENDERER_SWIFT
