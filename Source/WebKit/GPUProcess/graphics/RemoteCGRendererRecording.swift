// Copyright (C) 2021-2024 Apple Inc. All rights reserved.
// Copyright (C) 2025 Apple Inc. All rights reserved.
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

import Synchronization
@_spi(WebKitGPU) internal import WebCore
import WebCore_Private
import WebKit_Internal

// The native images and image buffers that a recording's draws name, by identifier, as the recording found them, and, in the
// print process, the PDF documents that its DrawPDFPage messages name.
final class RemoteCGRendererRecordedImages {
    fileprivate(set) var nativeImages: [RemoteIdentifierKey: RemoteCGRendererImage] = [:]
    fileprivate(set) var imageBuffers: [RemoteIdentifierKey: WebCore.ImageBuffer] = [:]
    // The native images that only DrawPDFPage messages name, as the pages' fallback images, which the print process doesn't
    // draw, so they aren't sent there.
    fileprivate var pdfPageFallbackImages: Set<RemoteIdentifierKey> = []
    // The documents that the print process made of the PDF data that the GPU process sent (drawRemoteSnapshotPrintData()),
    // which draw the pages. The GPU process keeps none: it draws a page's fallback image, and doesn't parse the data.
    fileprivate(set) var pdfDocuments: [RemoteIdentifierKey: WebCore.SharedPDFDocument] = [:]

    fileprivate init() {
    }

    fileprivate init(copying other: RemoteCGRendererRecordedImages) {
        nativeImages = other.nativeImages
        imageBuffers = other.imageBuffers
        pdfPageFallbackImages = other.pdfPageFallbackImages
        pdfDocuments = other.pdfDocuments
    }

    // The images, for the print process (RemoteSnapshotPrintData): the builder's last recording's. False where one's pixels
    // can't be copied.
    fileprivate func export(to builder: WebKit.RemoteSnapshotPrintDataBuilder) -> Bool {
        for (key, image) in nativeImages where !pdfPageFallbackImages.contains(key) {
            guard builder.addNativeImage(key.value, image.nativeImage) else {
                return false
            }
        }
        for (key, imageBuffer) in imageBuffers {
            guard builder.addImageBuffer(key.value, imageBuffer) else {
                return false
            }
        }
        return true
    }
}

// A recording of RemoteCGRenderer's messages, which a display list or a snapshot's frame is: the messages, the resources they
// name, kept from when they were recorded, and the display lists they draw, by their identifiers' values. The native images
// and image buffers that its draws name are kept apart from the other resources (RemoteCGRendererRecordedResources).
@_expose(Cxx)
final class RemoteCGRendererRecording {
    @_expose(!Cxx)
    let messages: [RemoteCGRenderer.RecordedMessage]
    @_expose(!Cxx)
    let resources: RemoteCGRendererRecordedResources
    // Nil for a recording whose draws name none, which most don't.
    @_expose(!Cxx)
    let images: RemoteCGRendererRecordedImages?
    @_expose(!Cxx)
    let displayLists: [RemoteIdentifierKey: RemoteCGRendererRecording]
    // Whether a replay looks up the recording or the transform it started at: only SetCTM and DrawDisplayList do.
    @_expose(!Cxx)
    let replayNeedsContext: Bool
    // Whether a replay looks up any of the recorded resources: a run of glyphs keeps its font itself.
    @_expose(!Cxx)
    let replayNeedsResources: Bool

    @_expose(!Cxx)
    fileprivate init(
        messages: [RemoteCGRenderer.RecordedMessage],
        resources: RemoteCGRendererRecordedResources,
        images: RemoteCGRendererRecordedImages?,
        displayLists: [RemoteIdentifierKey: RemoteCGRendererRecording],
        needsContext: Bool,
        namesResources: Bool
    ) {
        self.messages = messages
        self.resources = resources
        self.images = images
        self.displayLists = displayLists
        self.replayNeedsContext = needsContext
        self.replayNeedsResources = namesResources
    }

    // Draws the messages into a context's renderer, lent for the draw (GraphicsContextCG::lendSwiftRendererForReplay()), as
    // GraphicsContext::drawDisplayList() draws a WebCore display list.
    @used
    func draw(state: inout CGRendererCore) {
        let resources = RemoteCGRendererResources.forReplay()
        RemoteCGRenderer.makeReplayer(resources: resources, snapshotFrames: nil).replay(self, state: &state)
    }

    // The messages as the stream sends them, for the print process: none if one draws what the print data can't send there, an
    // ARKit badge. A PDF page is sent as DisplayListData sends a DrawPDFPage item, without its document's data, which
    // exportPDFDocuments() sends once, or its fallback image: the print process draws the page from the data.
    @_expose(!Cxx)
    func encodedMessages() -> WebKit.RemoteCGRendererRecordedMessageEncoder? {
        var hasPDFPages = false
        for message in messages {
            if case .drawPDFPage = message {
                hasPDFPages = true
            }
            #if USE_SYSTEM_PREVIEW
            if case .drawBadgeSystemImage = message {
                return nil
            }
            #endif
        }
        var encoder = WebKit.RemoteCGRendererRecordedMessageEncoder()
        if hasPDFPages {
            RemoteCGRenderer.encode(messages.map(RemoteCGRendererRecording.messageForPrintProcess), to: &encoder)
        } else {
            RemoteCGRenderer.encode(messages, to: &encoder)
        }
        return encoder
    }

    private static func messageForPrintProcess(_ message: RemoteCGRenderer.RecordedMessage) -> RemoteCGRenderer.RecordedMessage {
        guard case .drawPDFPage(let documentIdentifier, _, let pageIndex, let pageRect, _) = message else {
            return message
        }
        return .drawPDFPage(
            documentIdentifier: documentIdentifier,
            data: nil,
            pageIndex: pageIndex,
            pageRect: pageRect,
            fallbackImageIdentifier: nil
        )
    }

    // The data of the PDF documents that its DrawPDFPage messages name, for the print process: the builder's last recording's.
    // The first message that names a document has its data, which the recorder checked.
    @_expose(!Cxx)
    func exportPDFDocuments(to builder: WebKit.RemoteSnapshotPrintDataBuilder) {
        for message in messages {
            if case .drawPDFPage(let documentIdentifier, let data?, _, _, _) = message {
                builder.addPDFDocument(documentIdentifier.rawValue, data)
            }
        }
    }
}

// What a recorder's DrawSnapshotFrame messages reference: nothing, which makes them invalid messages, the frames of the snapshot
// it records a frame of, or, in the print process, which records a snapshot's recordings again, the frames that the snapshot
// had. The print process's recorder looks up the native images and image buffers that the GPU process sent with the recording.
enum RemoteCGRendererSnapshotFrameReferences {
    case none
    case snapshot(RemoteSnapshot)
    case rerecording(RemoteCGRendererRecordedImages)
}

// The lock of a recorder whose recording another thread draws (RemoteCGRendererRecordedDrawing), so that it draws whole
// messages.
final class RemoteCGRendererRecorderLock: Sendable {
    let mutex = Mutex<Void>(())
}

// Records the RemoteCGRenderer messages to a display list recorder, a snapshot recorder or the recorder of an image buffer whose
// drawing is recorded, on its stream connection's work queue, as RemoteGraphicsContext records them into a WebCore display list
// recorder: the resources that a message names are looked up and kept as it is recorded, and a missing one is an invalid
// message. The print process records a snapshot's recordings again with one. Exposed only for the generated C++ forwarder's
// weak reference.
@_expose(Cxx)
final class RemoteCGRendererRecorder {
    private let resources: RemoteCGRendererResources
    private let displayLists: RemoteCGRendererDisplayLists
    private let snapshotFrames: RemoteCGRendererSnapshotFrameReferences
    // Which a message is recorded under, for a recorder whose recording another thread draws: its takeRecording() and
    // currentRecording() are then called under it.
    private let lock: RemoteCGRendererRecorderLock?
    private var messages: [RemoteCGRenderer.RecordedMessage] = []
    private var images: RemoteCGRendererRecordedImages?
    private var recordedDisplayLists: [RemoteIdentifierKey: RemoteCGRendererRecording] = [:]
    // The PDF documents that its DrawPDFPage messages have sent the data of, which they name afterwards without it. The data
    // stays in the message that sent it, for the print process: the GPU process draws a page's fallback image, and doesn't
    // parse the data.
    private var pdfDocuments: Set<RemoteIdentifierKey> = []
    private var needsContext = false
    private var namesResources = false
    private var videoFrames: RemoteCGRendererVideoFrames
    // Whether its video frame reader has state, from SetSharedVideoFrameSemaphore, SetSharedVideoFrameMemory or
    // DrawVideoFrame.
    @_expose(!Cxx)
    private(set) var readVideoFrames = false

    @_expose(!Cxx)
    init(
        resources: RemoteCGRendererResources,
        displayLists: RemoteCGRendererDisplayLists,
        videoFrameSources: GPUVideoFrameSources?,
        snapshotFrames: RemoteCGRendererSnapshotFrameReferences = .none,
        lock: RemoteCGRendererRecorderLock? = nil
    ) {
        self.resources = resources
        self.displayLists = displayLists
        self.videoFrames = RemoteCGRendererVideoFrames(videoFrameSources)
        self.snapshotFrames = snapshotFrames
        self.lock = lock
    }

    // The snapshot whose frame it records, if it records one.
    @_expose(!Cxx)
    var snapshot: RemoteSnapshot? {
        guard case .snapshot(let snapshot) = snapshotFrames else {
            return nil
        }
        return snapshot
    }

    // The forwarder of the recorder's messages, which keeps it, as the stream connection the forwarder is registered with keeps
    // the forwarder.
    @_expose(!Cxx)
    static func createMessageReceiver(recorder: RemoteCGRendererRecorder) -> RefRemoteCGRendererRecorderMessageForwarder {
        WebKit.RemoteCGRendererRecorderMessageForwarder.create(target: recorder)
    }

    // What it recorded, after which it records into a new recording.
    @_expose(!Cxx)
    func takeRecording() -> RemoteCGRendererRecording {
        let recording = RemoteCGRendererRecording(
            messages: messages,
            resources: resources.takeRecordedResources(),
            images: images,
            displayLists: recordedDisplayLists,
            needsContext: needsContext,
            namesResources: namesResources
        )
        messages = []
        images = nil
        if !recordedDisplayLists.isEmpty {
            recordedDisplayLists = [:]
        }
        needsContext = false
        namesResources = false
        return recording
    }

    // What it recorded so far, while it records more.
    @_expose(!Cxx)
    func currentRecording() -> RemoteCGRendererRecording {
        RemoteCGRendererRecording(
            messages: messages,
            resources: resources.copyRecordedResources(),
            images: images.map { RemoteCGRendererRecordedImages(copying: $0) },
            displayLists: recordedDisplayLists,
            needsContext: needsContext,
            namesResources: namesResources
        )
    }

    @_expose(!Cxx)
    func record(_ message: consuming RemoteCGRenderer.RecordedMessage) throws(InvalidMessage) {
        guard let lock else {
            try recordUnlocked(consume message)
            return
        }
        let message = consume message
        try lock.mutex.withLock { _ throws(InvalidMessage) in
            try recordUnlocked(message)
        }
    }

    private func recordUnlocked(_ message: consuming RemoteCGRenderer.RecordedMessage) throws(InvalidMessage) {
        var namesResource = true
        var message = message
        switch copy message {
        case .fillCachedPath(let identifier), .clipCachedPath(let identifier, _), .clipTransformedCachedPath(_, let identifier, _):
            try messageCheck { resources.recordPath(identifier) }
        case .drawNativeImage(let identifier, _, _, _),
            .drawPatternNativeImage(let identifier, _, _, _, _, _, _),
            .setFillPatternNativeImage(let identifier, _),
            .setStrokePatternNativeImage(let identifier, _),
            .clipToNativeImage(let identifier, _):
            namesResource = false
            try recordNativeImage(identifier)
        case .drawImageBuffer(let identifier, _, _, _),
            .drawPatternImageBuffer(let identifier, _, _, _, _, _, _),
            .setFillPatternImageBuffer(let identifier, _),
            .setStrokePatternImageBuffer(let identifier, _):
            namesResource = false
            try recordImageBuffer(identifier)
        case .setFillCachedGradient(let identifier, _),
            .setStrokeCachedGradient(let identifier, _),
            .fillRectWithCachedGradient(_, let identifier),
            .fillRectWithCachedGradientAndSpaceTransform(_, let identifier, _, _):
            try messageCheck { resources.recordGradient(identifier) }
        case .drawGlyphs(let fontIdentifier, let glyphs, _, _):
            namesResource = false
            try messageCheck { resources.recordGlyphs(fontIdentifier, glyphs) }
        case .drawFreeformGradient(let identifier, _):
            try messageCheck { resources.recordFreeformGradient(identifier) }
        case .drawMeshGradient(let identifier, _):
            try messageCheck { resources.recordMeshGradient(identifier) }
        case .drawFilteredImageBuffer(let sourceImageIdentifier, let sourceImageRect, let filter):
            namesResource = false
            if let sourceImageIdentifier {
                try recordImageBuffer(key: sourceImageIdentifier.rawValue)
            }
            for key in filter.feImageIdentifiers {
                try recordNativeImageOrImageBuffer(key: key)
            }
            // The cached SVG filter that the filter names, with the filter's effects merged in, as a filter of the recording's
            // own, which a replay applies with results of its own.
            if case .svgFilterRenderer(let svgFilter) = filter, let identifier = svgFilter.renderingResourceIdentifierIfExists {
                let cachedFilter = displayLists.backendResources?.filter(key: identifier.rawValue)
                guard var merged = cachedFilter?.merge(svgFilter) else {
                    try messageCheck { false }
                    return
                }
                merged.renderingResourceIdentifierIfExists = nil
                message = .drawFilteredImageBuffer(
                    sourceImageIdentifier: sourceImageIdentifier,
                    sourceImageRect: sourceImageRect,
                    filter: .svgFilterRenderer(merged)
                )
            }
        #if USE_SYSTEM_PREVIEW
        case .drawBadgeSystemImage(let imageIdentifier, _):
            namesResource = false
            if let identifier = imageIdentifier.value {
                try recordNativeImage(identifier)
            }
        #endif
        case .setCTM:
            namesResource = false
            needsContext = true
        case .drawDisplayList(let identifier):
            namesResource = false
            needsContext = true
            let key = identifier.toUInt64()
            guard let recording = displayLists.recording(key: key) else {
                try messageCheck { false }
                return
            }
            if recordedDisplayLists.index(forKey: RemoteIdentifierKey(value: key)) == nil {
                recordedDisplayLists[RemoteIdentifierKey(value: key)] = recording
            }
        case .drawPDFPage(let documentIdentifier, let data, _, _, let fallbackImageIdentifier):
            namesResource = false
            let document = RemoteIdentifierKey(value: documentIdentifier.rawValue)
            switch snapshotFrames {
            case .none:
                try messageCheck { false }
                return
            case .snapshot:
                if data != nil {
                    try messageCheck { pdfDocuments.insert(document).inserted }
                }
                try messageCheck { pdfDocuments.contains(document) }
            case .rerecording(let printImages):
                // The GPU process sends the page without the data, which came with the recording, as a document the print
                // process made of it.
                try messageCheck { data == nil }
                let pdfDocument = printImages.pdfDocuments[document]
                try messageCheck { pdfDocument != nil }
                let images = recordedImages()
                if let pdfDocument, images.pdfDocuments.index(forKey: document) == nil {
                    images.pdfDocuments[document] = pdfDocument
                }
            }
            if let fallbackImageIdentifier {
                try recordNativeImage(key: fallbackImageIdentifier.rawValue, isPDFPageFallback: true)
            }
        case .drawSnapshotFrame(let frameIdentifier):
            namesResource = false
            // A frame that the snapshot then waits for.
            switch snapshotFrames {
            case .none:
                try messageCheck { false }
            case .snapshot(let snapshot):
                snapshot.addFrameReference(frameIdentifier.toUInt64())
            case .rerecording:
                break
            }
        default:
            namesResource = false
        }
        namesResources = namesResources || namesResource
        messages.append(message)
    }

    // The backend's native image or image buffer that a message names, which the recording keeps: a missing one is an invalid
    // message.
    private func recordNativeImage(_ identifier: WebCore.RenderingResourceIdentifier) throws(InvalidMessage) {
        try recordNativeImage(key: identifier.toUInt64())
    }

    // `isPDFPageFallback`: a DrawPDFPage's fallback image, which the print process doesn't need unless another draw names it.
    private func recordNativeImage(key: UInt64, isPDFPageFallback: Bool = false) throws(InvalidMessage) {
        let image = foundNativeImage(key: key)
        try messageCheck { image != nil }
        // As the C++ keeps a recording's other resources, the first one an identifier names.
        let images = recordedImages()
        let imageKey = RemoteIdentifierKey(value: key)
        if images.nativeImages.index(forKey: imageKey) == nil {
            guard let image else {
                return
            }
            images.nativeImages[imageKey] = image
            if isPDFPageFallback {
                images.pdfPageFallbackImages.insert(imageKey)
            }
        } else if !isPDFPageFallback, !images.pdfPageFallbackImages.isEmpty {
            images.pdfPageFallbackImages.remove(imageKey)
        }
    }

    private func recordImageBuffer(_ identifier: WebCore.RenderingResourceIdentifier) throws(InvalidMessage) {
        try recordImageBuffer(key: identifier.toUInt64())
    }

    private func recordImageBuffer(key: UInt64) throws(InvalidMessage) {
        let imageBuffer = foundImageBuffer(key: key)
        try messageCheck { imageBuffer != nil }
        let images = recordedImages()
        if let imageBuffer, images.imageBuffers.index(forKey: RemoteIdentifierKey(value: key)) == nil {
            images.imageBuffers[RemoteIdentifierKey(value: key)] = imageBuffer
        }
    }

    // The native image, or else the image buffer, that an FEImage names (FEImage's SourceImage).
    private func recordNativeImageOrImageBuffer(key: UInt64) throws(InvalidMessage) {
        if foundNativeImage(key: key) != nil {
            try recordNativeImage(key: key)
        } else {
            try recordImageBuffer(key: key)
        }
    }

    // The native image or image buffer that a message names: the backend's, or the print process's.
    private func foundNativeImage(key: UInt64) -> RemoteCGRendererImage? {
        if case .rerecording(let images) = snapshotFrames {
            return images.nativeImages[RemoteIdentifierKey(value: key)]
        }
        return displayLists.backendResources?.nativeImage(key: key)
    }

    private func foundImageBuffer(key: UInt64) -> WebCore.ImageBuffer? {
        if case .rerecording(let images) = snapshotFrames {
            return images.imageBuffers[RemoteIdentifierKey(value: key)]
        }
        return displayLists.backendResources?.imageBuffer(key: key)
    }

    // The recording's images, made when it first names one. A recording that currentRecording() made has its own copy.
    private func recordedImages() -> RemoteCGRendererRecordedImages {
        if let images {
            return images
        }
        let images = RemoteCGRendererRecordedImages()
        self.images = images
        return images
    }

    #if WTF_PLATFORM_COCOA && ENABLE_VIDEO
    // RemoteGraphicsContext reads the frame, which a WebCore display list recorder then doesn't record, so that the reader
    // keeps in step with the sender.
    @_expose(!Cxx)
    func drawVideoFrame(
        frame: WebKit.SharedVideoFrame,
        rect: WebCore.FloatRect,
        shouldDiscardAlpha: WebCore.ShouldDiscardAlpha,
        options: WebCore.RasterDrawingOptions
    ) {
        readVideoFrames = true
        _ = videoFrames.source()?.readBuffer(frame.bufferTag())
    }

    @_expose(!Cxx)
    func setSharedVideoFrameSemaphore(semaphore: consuming IPCTypes.Semaphore) {
        readVideoFrames = true
        videoFrames.setSemaphore(semaphore)
    }

    @_expose(!Cxx)
    func setSharedVideoFrameMemory(storageHandle: consuming IPCTypes.SharedMemoryHandle) {
        readVideoFrames = true
        videoFrames.setSharedMemory(storageHandle)
    }
    #endif
}

// The drawing of an image buffer whose drawing is recorded (RenderingMode::DisplayList), whose context can't lend a renderer:
// recorded while the buffer receives drawing (RemoteImageBuffer.swift), and drawn where the WebCore display list that the
// buffer's context records is drawn, by the one placeholder that display list has, which keeps it, on any thread. Once the
// buffer no longer receives drawing, it keeps the recording and lets the recorder, which keeps the rendering backend, go.
// @unchecked Sendable: its recorder and recording are only used under the recorder's lock.
@_expose(Cxx)
final class RemoteCGRendererRecordedDrawing: @unchecked Sendable {
    // A recording that leaves the lock. @unchecked Sendable: a recording is immutable, and is replayed on other threads.
    private struct LockedRecording: @unchecked Sendable {
        let recording: RemoteCGRendererRecording?
    }

    private let lock: RemoteCGRendererRecorderLock
    private let backend: WebKit.RemoteRenderingBackend
    private var recorder: RemoteCGRendererRecorder?
    private var recording: RemoteCGRendererRecording?

    @_expose(!Cxx)
    private init(
        recorder: RemoteCGRendererRecorder,
        lock: RemoteCGRendererRecorderLock,
        backend: WebKit.RemoteRenderingBackend
    ) {
        self.recorder = recorder
        self.lock = lock
        self.backend = backend
    }

    deinit {
        if let recorder = self.recorder.take() {
            releaseRecording(recorder.takeRecording())
        }
        releaseRecording(self.recording.take())
    }

    private func releaseRecording(_ recording: consuming RemoteCGRendererRecording?) {
        guard let recording = consume recording else {
            return
        }
        if backend.workQueue().isCurrent() {
            withExtendedLifetime(recording) {}
        } else {
            backend.releaseOnWorkQueue(consume recording)
        }
    }

    // The drawing, and the receiver of the buffer's drawing, which records it until stopRecording().
    @_expose(!Cxx)
    static func create(
        resources: RemoteCGRendererResources,
        displayLists: RemoteCGRendererDisplayLists,
        videoFrameSources: GPUVideoFrameSources,
        backend: WebKit.RemoteRenderingBackend
    ) -> (RemoteCGRendererRecordedDrawing, RefRemoteCGRendererRecorderMessageForwarder) {
        let lock = RemoteCGRendererRecorderLock()
        let recorder = RemoteCGRendererRecorder(
            resources: resources,
            displayLists: displayLists,
            videoFrameSources: videoFrameSources,
            lock: lock
        )
        let forwarder = RemoteCGRendererRecorder.createMessageReceiver(recorder: recorder)
        return (RemoteCGRendererRecordedDrawing(recorder: recorder, lock: lock, backend: backend), forwarder)
    }

    @_expose(!Cxx)
    func stopRecording() {
        lock.mutex.withLock { _ in
            guard let recorder else {
                return
            }
            recording = recorder.takeRecording()
            self.recorder = nil
        }
    }

    private func currentRecording() -> RemoteCGRendererRecording? {
        let locked = lock.mutex.withLock { _ in
            LockedRecording(recording: recorder?.currentRecording() ?? recording)
        }
        return locked.recording
    }

    // Draws what the buffer's drawing recorded so far into a context's renderer, lent for the draw
    // (GraphicsContextCG::lendSwiftRendererForReplay()), for the placeholder that keeps the drawing
    // (RemoteImageBufferGraphicsContext::installRecordedDrawing()).
    @used
    static func draw(_ drawing: UInt, state: inout CGRendererCore) {
        // Safety: the placeholder keeps the drawing retained from installRecordedDrawing() until it lets go of it (releaseDrawing()).
        let drawing = unsafe Unmanaged<RemoteCGRendererRecordedDrawing>.fromOpaque(address(drawing)).takeUnretainedValue()
        let recording = drawing.currentRecording()
        recording?.draw(state: &state)
        drawing.releaseRecording(consume recording)
    }

    @used
    static func releaseDrawing(_ drawing: UInt) {
        // Safety: installRecordedDrawing() was given the drawing retained, which only the placeholder releases, once.
        unsafe Unmanaged<RemoteCGRendererRecordedDrawing>.fromOpaque(address(drawing)).release()
    }

    private static func address(_ drawing: UInt) -> UnsafeMutableRawPointer {
        // Safety: only converts the address, which the guard checks is non-zero.
        guard let address = unsafe UnsafeMutableRawPointer(bitPattern: drawing) else {
            preconditionFailure("A placeholder has no recorded drawing")
        }
        // Safety: the address stays valid while the placeholder holds the drawing.
        return unsafe address
    }
}

// The display lists of a rendering backend, which its contexts' DrawDisplayList messages name, on its work queue, by their
// identifiers' values.
@_expose(Cxx)
final class RemoteCGRendererDisplayLists {
    // Changed only by changes that release what they replace or remove after they end, so that no access to it can overlap
    // another, and the lookups need no dynamic exclusivity check.
    private var recordings: [RemoteIdentifierKey: RemoteCGRendererRecording] = [:]
    // The backend's resources, which the recorders that record into these display lists look up: none for the print
    // process's, whose recorders look up the images that the GPU process sent (RemoteCGRendererSnapshotFrameReferences).
    @_expose(!Cxx)
    let backendResources: RemoteRenderingBackendResources?

    @_expose(!Cxx)
    init(backendResources: RemoteRenderingBackendResources?) {
        self.backendResources = backendResources
    }

    // The display lists of a rendering backend (RemoteRenderingBackend.swift), for its C++ that records into them or draws
    // them.
    @used
    static func forBackend(_ backend: WebKit.RemoteRenderingBackend) -> RemoteCGRendererDisplayLists {
        backend.state.displayLists
    }

    // False for a key that already names a display list, which is an invalid message.
    @_expose(!Cxx)
    func add(_ recording: RemoteCGRendererRecording, key: UInt64) -> Bool {
        let key = RemoteIdentifierKey(value: key)
        guard recordings[key] == nil else {
            return false
        }
        _ = recordings.updateValue(recording, forKey: key)
        return true
    }

    @_expose(!Cxx)
    func remove(key: UInt64) -> Bool {
        recordings.removeValue(forKey: RemoteIdentifierKey(value: key)) != nil
    }

    @_expose(!Cxx)
    func removeAll() {
        var removed: [RemoteIdentifierKey: RemoteCGRendererRecording] = [:]
        swap(&recordings, &removed)
    }

    func recording(key: UInt64) -> RemoteCGRendererRecording? {
        recordings[RemoteIdentifierKey(value: key)]
    }
}

// A recording of a snapshot's frame, which is let go of on the work queue of the rendering backend that recorded it: a frame's
// recording keeps resources that the backend's work queue references too, such as fonts, which another thread can replay but
// can't release. None for a recording that the print process records again, which it lets go of where it draws it.
// @unchecked Sendable: it is immutable, and is replayed on other threads as the C++ snapshot replayed its recordings.
final class RemoteSnapshotFrameRecording: @unchecked Sendable {
    private var storedRecording: RemoteCGRendererRecording?
    private let backend: WebKit.RemoteRenderingBackend?

    var recording: RemoteCGRendererRecording {
        guard let storedRecording else {
            preconditionFailure("Snapshot frame recording accessed during deinit")
        }
        return storedRecording
    }

    init(recording: RemoteCGRendererRecording, backend: WebKit.RemoteRenderingBackend?) {
        self.storedRecording = recording
        self.backend = backend
    }

    deinit {
        if let recording = storedRecording.take(), let backend {
            backend.releaseOnWorkQueue(consume recording)
        }
    }
}

// The frames of a snapshot whose root a replay draws (RemoteSnapshot.swift): each frame's recording, or none for a frame that
// was abandoned, which draws nothing. The GPU process's sinks draw the frames that the snapshot had when it completed
// (forSink()), on the main thread; the print process makes them from the snapshot's print data, recording each recording
// again (beginRerecording()), and draws them where it makes them.
@_expose(Cxx)
final class RemoteCGRendererSnapshotFrames {
    private var recordings: [UInt64: RemoteSnapshotFrameRecording] = [:]
    private var abandonedFrames: Set<UInt64> = []
    private var framesBeingDrawn: Set<UInt64> = []
    // The print process's recordings, in the order of the snapshot's print data, the display lists and images that the next
    // one draws, and its recorder while it records it.
    private var rerecordings: [RemoteCGRendererRecording] = []
    private var nextDisplayLists: [(key: UInt64, recording: RemoteCGRendererRecording)] = []
    private var nextImages = RemoteCGRendererRecordedImages()
    private var rerecorder: (recorder: RemoteCGRendererRecorder, resources: RemoteCGRendererResources)?

    @_expose(!Cxx)
    private init() {
    }

    // The frames of a snapshot when it completed, by their frame identifiers' values.
    @_expose(!Cxx)
    init(recordings: [UInt64: RemoteSnapshotFrameRecording], abandonedFrames: Set<UInt64>) {
        self.recordings = recordings
        self.abandonedFrames = abandonedFrames
    }

    @used
    static func create() -> RemoteCGRendererSnapshotFrames {
        RemoteCGRendererSnapshotFrames()
    }

    // The frames of the snapshot that a sink waited for, which it draws once the snapshot completed with its root.
    @used
    static func forSink(_ sink: WebKit.RemoteSnapshotSink) -> RemoteCGRendererSnapshotFrames {
        guard let frames = sink.frames else {
            preconditionFailure("A sink draws only a snapshot that completed with its root")
        }
        return frames
    }

    // A display list, by key, that the recording that the print process records next draws: the recording at the index, which
    // it recorded before. False for an index past those, or a key that another of its display lists has.
    @used
    func addDisplayListToNextRecording(key: UInt64, index: UInt64) -> Bool {
        guard index < rerecordings.count, !nextDisplayLists.contains(where: { $0.key == key }) else {
            return false
        }
        nextDisplayLists.append((key, rerecordings[Int(index)]))
        return true
    }

    // A native image or image buffer, by key, that the recording that the print process records next draws, as the GPU process
    // looked it up: false for a key that another of its images of the kind has.
    @used
    func addNativeImageToNextRecording(key: UInt64, nativeImage: WebCore.NativeImage) -> Bool {
        let key = RemoteIdentifierKey(value: key)
        guard nextImages.nativeImages.index(forKey: key) == nil else {
            return false
        }
        var width: Float = 0
        var height: Float = 0
        var headroom: Float = 0
        let image = WebKit.nativeImageFactsOf(nativeImage, &width, &height, &headroom)
        nextImages.nativeImages[key] = RemoteCGRendererImage(
            nativeImage: nativeImage,
            image: image,
            width: width,
            height: height,
            headroom: headroom
        )
        return true
    }

    @used
    func addImageBufferToNextRecording(key: UInt64, imageBuffer: WebCore.ImageBuffer) -> Bool {
        let key = RemoteIdentifierKey(value: key)
        guard nextImages.imageBuffers.index(forKey: key) == nil else {
            return false
        }
        nextImages.imageBuffers[key] = imageBuffer
        return true
    }

    // A PDF document, by key, that the DrawPDFPage messages of the recording that the print process records next name, made of
    // the data that the GPU process sent: false for a key that another of its documents has.
    @used
    func addPDFDocumentToNextRecording(key: UInt64, document: WebCore.SharedPDFDocument) -> Bool {
        let key = RemoteIdentifierKey(value: key)
        guard nextImages.pdfDocuments.index(forKey: key) == nil else {
            return false
        }
        nextImages.pdfDocuments[key] = document
        return true
    }

    // The receiver of the messages of the recording that the print process records next, until endRerecording(), with the
    // resources that the GPU process looked up for it.
    @used
    func beginRerecording(resources recordedResources: RemoteCGRendererRecordedResources) -> RefRemoteCGRendererRecorderMessageForwarder {
        let resources = RemoteCGRendererResources.forReplay()
        resources.beginReplay(recordedResources)
        let displayLists = RemoteCGRendererDisplayLists(backendResources: nil)
        for displayList in nextDisplayLists {
            _ = displayLists.add(displayList.recording, key: displayList.key)
        }
        nextDisplayLists = []
        let images = nextImages
        nextImages = RemoteCGRendererRecordedImages()
        let recorder = RemoteCGRendererRecorder(
            resources: resources,
            displayLists: displayLists,
            videoFrameSources: nil,
            snapshotFrames: .rerecording(images)
        )
        rerecorder = (recorder, resources)
        return RemoteCGRendererRecorder.createMessageReceiver(recorder: recorder)
    }

    @used
    func endRerecording() {
        guard let rerecorder else {
            preconditionFailure("The print process ends a recording it didn't begin")
        }
        rerecorder.resources.endReplay()
        rerecordings.append(rerecorder.recorder.takeRecording())
        self.rerecorder = nil
    }

    // A frame, by key, and the recording at the index that the print process recorded: false for an index past those.
    @used
    func addFrame(key: UInt64, index: UInt64) -> Bool {
        guard index < rerecordings.count else {
            return false
        }
        recordings[key] = RemoteSnapshotFrameRecording(recording: rerecordings[Int(index)], backend: nil)
        return true
    }

    @used
    func addAbandoned(key: UInt64) {
        abandonedFrames.insert(key)
    }

    // Draws the root frame, and the frames it draws in turn, into a context's renderer, lent for the draw
    // (GraphicsContextCG::lendSwiftRendererForReplay()): false if the root has no recording and wasn't abandoned.
    @used
    func draw(rootKey: UInt64, state: inout CGRendererCore) -> Bool {
        let resources = RemoteCGRendererResources.forReplay()
        return draw(rootKey, to: RemoteCGRenderer.makeReplayer(resources: resources, snapshotFrames: self), state: &state)
    }

    // The recordings of the frames, and of the display lists they draw, for the print process (RemoteSnapshotPrintData): false
    // if it can't have one of them.
    @used
    func encode(to builder: WebKit.RemoteSnapshotPrintDataBuilder) -> Bool {
        var indices: [ObjectIdentifier: UInt64] = [:]
        var count: UInt64 = 0
        func add(_ recording: RemoteCGRendererRecording) -> UInt64? {
            if let index = indices[ObjectIdentifier(recording)] {
                return index
            }
            var displayLists: [(key: UInt64, index: UInt64)] = []
            for (key, displayList) in recording.displayLists {
                guard let index = add(displayList) else {
                    return nil
                }
                displayLists.append((key.value, index))
            }
            guard var encoder = recording.encodedMessages() else {
                return nil
            }
            builder.addRecording(&encoder)
            recording.exportPDFDocuments(to: builder)
            recording.resources.export(to: builder)
            if let images = recording.images, !images.export(to: builder) {
                return nil
            }
            for displayList in displayLists {
                builder.addDisplayList(displayList.key, displayList.index)
            }
            let index = count
            count += 1
            indices[ObjectIdentifier(recording)] = index
            return index
        }
        for (key, frame) in recordings {
            guard let index = add(frame.recording) else {
                return false
            }
            builder.addFrame(key, index)
        }
        for key in abandonedFrames {
            builder.addAbandonedFrame(key)
        }
        return true
    }

    // A frame that the replay draws, the root or one a DrawSnapshotFrame draws. A frame that is being drawn, which only a frame
    // that draws itself reaches, isn't drawn again.
    @_expose(!Cxx)
    func draw(_ key: UInt64, to renderer: RemoteCGRenderer, state: inout CGRendererCore) -> Bool {
        if abandonedFrames.contains(key) {
            return true
        }
        guard let recording = recordings[key]?.recording else {
            return false
        }
        guard framesBeingDrawn.insert(key).inserted else {
            return true
        }
        renderer.replay(recording, state: &state)
        framesBeingDrawn.remove(key)
        return true
    }
}

#endif // ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_CG_RENDERER_SWIFT
