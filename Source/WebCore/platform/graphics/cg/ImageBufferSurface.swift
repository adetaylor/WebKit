// Copyright (C) 2020-2023 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// Copyright (C) 2020-2024 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// Copyright (C) 2020-2023 Apple Inc. All rights reserved.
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
//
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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
#if HAVE_IOSURFACE
import IOSurface
#endif
import Synchronization
import WebCore_Private.Core.ImageBufferBackend
import WebCore_Private.Core.ImageBufferSurface
import WebCore_Private.Core.ShareableBitmap
#if HAVE_IOSURFACE
import WebCore_Private.Core.ImageBufferIOSurfaceBackend
import WebCore_Private.Core.IOSurface
import WebCore_Private.Core.IOSurfacePool
#endif

private let contextFlushCount = Atomic<UInt64>(0)
private let cachedImageInvalidationCount = Atomic<UInt64>(0)
private let drawingCommandSubmissionCount = Atomic<UInt64>(0)
private let imageCreationCount = Atomic<UInt64>(0)
private let imageReferenceCreationCount = Atomic<UInt64>(0)
private let imageSinkCount = Atomic<UInt64>(0)
private let displayCopyCount = Atomic<UInt64>(0)

private func count(_ counter: borrowing Atomic<UInt64>) {
    counter.wrappingAdd(1, ordering: .relaxed)
}

// The surface of an ImageBufferCGBackend and its state: an IOSurface with the context that draws into it, when Core
// Graphics must flush it and invalidate the images of it, and its volatility; an IOSurface that a bitmap context draws
// into while it's locked, and its volatility; a shareable bitmap; or a bitmap context and the data provider that owns
// its memory. WebCore::ImageBufferSurface is a facade over it for the C++ backends.
// It isn't Sendable: like the backend that owns it, it's used on one thread at a time.
// The context of a surface, in a class, so that a call that draws through it borrows it rather than retaining it.
private final class PlatformContextHolder {
    let platformContext: IOSurfacePlatformContext

    init(_ platformContext: IOSurfacePlatformContext) {
        self.platformContext = platformContext
    }
}

final class ImageBufferSurfaceCore {
    struct BitmapConfiguration {
        let bitsPerComponent: Int
        let bitsPerPixel: Int
        let bytesPerRow: Int
        let bitmapInfo: CGBitmapInfo
    }

    private enum Storage {
        #if HAVE_IOSURFACE
        case ioSurface(IOSurfaceCore)
        case mappedIOSurfaceBitmap(IOSurfaceCore)
        #endif
        case shareableBitmap(ShareableBitmapCore)
        case bitmap(CGContext, CGDataProvider, BitmapConfiguration)
        case sunk
    }

    let width: Int32
    let height: Int32
    private let colorSpace: CGColorSpace
    private var storage: Storage

    #if HAVE_IOSURFACE
    private let format: IOSurfaceFormat
    private let useLosslessCompression: Bool
    private let displayID: UInt32
    private let useWebKitBehavior: Bool
    private var pool: IOSurfacePoolCore?
    private var platformContext: PlatformContextHolder?
    private var displayCopySendRight = mach_port_t(MACH_PORT_NULL)
    private var needsFirstFlush = true
    private var mayHaveOutstandingBackingStoreReferences = false
    private(set) var volatilityState: WebCore.VolatilityState = .NonVolatile

    init(surface: IOSurfaceCore, pool: IOSurfacePoolCore?, format: IOSurfaceFormat, useLosslessCompression: Bool, displayID: UInt32, useWebKitBehavior: Bool) {
        self.width = surface.width
        self.height = surface.height
        self.colorSpace = surface.colorSpace
        self.storage = .ioSurface(surface)
        self.format = format
        self.useLosslessCompression = useLosslessCompression
        self.displayID = displayID
        self.useWebKitBehavior = useWebKitBehavior
        self.pool = pool
    }

    // A surface for a bitmap context, which the facade makes while it holds the surface's lock.
    init(mappedBitmapSurface surface: IOSurfaceCore, pool: IOSurfacePoolCore?) {
        self.width = surface.width
        self.height = surface.height
        self.colorSpace = surface.colorSpace
        self.storage = .mappedIOSurfaceBitmap(surface)
        self.format = surface.usedFormat?.format ?? .BGRA
        self.useLosslessCompression = false
        self.displayID = 0
        self.useWebKitBehavior = false
        self.pool = pool
    }
    #endif

    init(bitmap: ShareableBitmapCore) {
        self.width = bitmap.width
        self.height = bitmap.height
        self.colorSpace = bitmap.colorSpace
        self.storage = .shareableBitmap(bitmap)
        #if HAVE_IOSURFACE
        self.format = .BGRA
        self.useLosslessCompression = false
        self.displayID = 0
        self.useWebKitBehavior = false
        #endif
    }

    init(context: CGContext, provider: CGDataProvider, colorSpace: CGColorSpace, width: Int32, height: Int32, configuration: BitmapConfiguration) {
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        self.storage = .bitmap(context, provider, configuration)
        #if HAVE_IOSURFACE
        self.format = .BGRA
        self.useLosslessCompression = false
        self.displayID = 0
        self.useWebKitBehavior = false
        #endif
    }

    private var bounds: CGRect {
        CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
    }

    // The context the facade draws through: nil for the surfaces whose facade makes its own.
    var context: CGContext? {
        switch storage {
        #if HAVE_IOSURFACE
        case .ioSurface(let surface):
            return ensurePlatformContext(surface).platformContext.context
        case .mappedIOSurfaceBitmap:
            return nil
        #endif
        case .bitmap(let context, _, _):
            return context
        case .shareableBitmap, .sunk:
            return nil
        }
    }

    // An immutable copy of the drawing so far. Consumers may hold on to it, so a later write through the surface must
    // first invalidate the images of it.
    func createImage() -> CGImage? {
        switch storage {
        #if HAVE_IOSURFACE
        case .ioSurface(let surface):
            mayHaveOutstandingBackingStoreReferences = true
            count(imageCreationCount)
            let holder = ensurePlatformContext(surface)
            return surface.createImage(holder.platformContext)
        case .mappedIOSurfaceBitmap:
            return nil
        #endif
        case .shareableBitmap(let bitmap):
            return bitmap.createBasePlatformImage(copyBackingStore: true, shouldInterpolate: false)
        case .bitmap(let context, _, _):
            return context.makeImage()
        case .sunk:
            return nil
        }
    }

    // An image of the surface that only lasts until the next draw into it.
    func createImageReference() -> CGImage? {
        switch storage {
        #if HAVE_IOSURFACE
        case .ioSurface(let surface):
            // The reference is used only synchronously, so a later write needs no invalidation, and
            // mayHaveOutstandingBackingStoreReferences stays as it is.
            count(imageReferenceCreationCount)
            let holder = ensurePlatformContext(surface)
            // The context is one of this surface's. An image made again for every use gets no hits from Core Graphics'
            // per-image caches, nor from GraphicsContext's subimage cache.
            return unsafe WebCore.ioSurfaceContextCreateImageReference(holder.platformContext.context, true)
        case .mappedIOSurfaceBitmap:
            return nil
        #endif
        case .shareableBitmap(let bitmap):
            return bitmap.createBasePlatformImage(copyBackingStore: false, shouldInterpolate: false)
        case .bitmap(_, let provider, let configuration):
            // No decode array.
            return unsafe CGImage(
                width: Int(width),
                height: Int(height),
                bitsPerComponent: configuration.bitsPerComponent,
                bitsPerPixel: configuration.bitsPerPixel,
                bytesPerRow: configuration.bytesPerRow,
                space: colorSpace,
                bitmapInfo: configuration.bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        case .sunk:
            return nil
        }
    }

    #if HAVE_IOSURFACE
    private func ensurePlatformContext(_ surface: IOSurfaceCore) -> PlatformContextHolder {
        if let platformContext {
            return platformContext
        }
        guard let context = surface.createPlatformContext(displayID: displayID, useWebKitBehavior: useWebKitBehavior) else {
            preconditionFailure("Failed to create the context of an ImageBuffer's IOSurface")
        }
        let holder = PlatformContextHolder(context)
        platformContext = holder
        return holder
    }

    // The surface of an accelerated backend.
    private var surface: IOSurfaceCore? {
        guard case .ioSurface(let surface) = storage else {
            return nil
        }
        return surface
    }

    // The surface of an accelerated backend, or of a backend that draws into its surface through a bitmap context.
    private var anySurface: IOSurfaceCore? {
        switch storage {
        case .ioSurface(let surface), .mappedIOSurfaceBitmap(let surface):
            return surface
        case .shareableBitmap, .bitmap, .sunk:
            return nil
        }
    }

    // The context of an accelerated backend's surface.
    private var surfaceContext: CGContext {
        guard let surface else {
            preconditionFailure("Not the surface of an accelerated backend")
        }
        return ensurePlatformContext(surface).platformContext.context
    }

    // Makes the context of an accelerated backend's surface: false if it can't.
    fileprivate func createPlatformContext() -> Bool {
        guard let surface, platformContext == nil else {
            return false
        }
        guard let context = surface.createPlatformContext(displayID: displayID, useWebKitBehavior: useWebKitBehavior) else {
            return false
        }
        platformContext = PlatformContextHolder(context)
        return true
    }

    fileprivate func clear() {
        surfaceContext.clear(bounds)
    }

    func releasePlatformContext() {
        platformContext = nil
    }

    // Flushes the draws through the context, if there are any, and before the first external access. True if it
    // flushed.
    @discardableResult
    func flushContextDraws(contextHasDrawn: Bool) -> Bool {
        guard contextHasDrawn || needsFirstFlush else {
            return false
        }
        needsFirstFlush = false
        count(contextFlushCount)
        surfaceContext.flush()
        return true
    }

    // Before something other than the context writes to the surface: no image of it, which Core Graphics caches for
    // the context, may still be drawn from, and no draw into it may still be pending.
    func prepareForExternalWrite(contextHasDrawn: Bool) {
        var needsFlush = false
        if mayHaveOutstandingBackingStoreReferences {
            needsFlush = invalidateCachedImage()
            mayHaveOutstandingBackingStoreReferences = false
        }
        // The invalidation marker makes the draws from the surface complete before it does, so flushing the context
        // completes both.
        if flushContextDraws(contextHasDrawn: contextHasDrawn) {
            needsFlush = false
        }
        if needsFlush {
            count(contextFlushCount)
            surfaceContext.flush()
        }
    }

    var hasOutstandingBackingStoreReferences: Bool {
        mayHaveOutstandingBackingStoreReferences
    }

    // Whether the window server or another process still reads the accelerated backend's surface.
    var isSurfaceInUse: Bool {
        guard let surface else {
            preconditionFailure("Not the surface of an accelerated backend")
        }
        return surface.isInUse
    }

    var surfaceBytesPerRow: Int {
        guard let surface else {
            preconditionFailure("Not the surface of an accelerated backend")
        }
        return surface.bytesPerRow
    }

    // Makes QuartzCore drop the image of the surface it caches, which the surface no longer matches once it's written
    // to (https://webkit.org/b/157966, https://webkit.org/b/228682). True if a flush must complete it.
    private func invalidateCachedImage() -> Bool {
        count(cachedImageInvalidationCount)
        let context = surfaceContext
        // The context is one of this surface's.
        if unsafe WebCore.ioSurfaceContextInvalidateSurface(context) {
            return false
        }
        context.fill(CGRect.zero)
        return true
    }

    func submitDrawingCommands() {
        count(drawingCommandSubmissionCount)
        // The context is one of this surface's.
        if unsafe WebCore.ioSurfaceContextFlushQueue(surfaceContext) {
            return
        }
        // Making an image makes the rendering start.
        _ = createImage()
    }

    func sinkIntoImage() -> CGImage? {
        guard let surface else {
            return nil
        }
        count(imageSinkCount)
        let context = ensurePlatformContext(surface)
        platformContext = nil
        storage = .sunk
        return IOSurfaceCore.sinkIntoImage(surface, context: context.platformContext)
    }

    func setVolatile() -> Bool {
        switch storage {
        case .ioSurface(let surface):
            if surface.isInUse {
                return false
            }
            if volatilityState == .Volatile {
                assert(surface.isVolatile)
                return true
            }
            volatilityState = .Volatile
            surface.setVolatile(true)
            return true
        case .mappedIOSurfaceBitmap(let surface):
            if surface.isInUse {
                return false
            }
            volatilityState = .Volatile
            surface.setVolatile(true)
            return true
        case .shareableBitmap, .bitmap, .sunk:
            return true
        }
    }

    func setNonVolatile() -> WebCore.SetNonVolatileResult {
        switch storage {
        case .ioSurface(let surface):
            guard volatilityState == .Volatile else {
                assert(!surface.isVolatile)
                return .Valid
            }
            volatilityState = .NonVolatile
            let previousState = surface.setVolatile(false)
            if previousState == .Empty {
                let context = surfaceContext
                assert(context.ctm.isIdentity)
                context.clear(bounds)
            }
            return previousState
        case .mappedIOSurfaceBitmap(let surface):
            volatilityState = .NonVolatile
            return surface.setVolatile(false)
        case .shareableBitmap, .bitmap, .sunk:
            return .Valid
        }
    }

    func setVolatilityState(_ state: WebCore.VolatilityState) {
        volatilityState = state
    }

    func setPool(_ pool: IOSurfacePoolCore?) {
        self.pool = pool
    }

    func takeDisplayCopySendRight() -> mach_port_t {
        defer {
            displayCopySendRight = mach_port_t(MACH_PORT_NULL)
        }
        return displayCopySendRight
    }

    func moveSurfaceToPool() {
        guard let surface = anySurface else {
            return
        }
        platformContext = nil
        storage = .sunk
        pool?.addSurface(surface)
    }

    // A copy of the surface, drawn into a surface from the pool, which goes back to the pool; for the layer, the context
    // that drew it, which the layer flushes before it shows the copy, and the copy's send right, which
    // takeDisplayCopySendRight() hands over.
    func createDisplayCopy() -> CGContext? {
        count(displayCopyCount)
        guard let image = createImage() else {
            return nil
        }
        guard let displaySurface = IOSurfaceCore.create(pool: pool, width: width, height: height, colorSpace: colorSpace, name: .ImageBuffer, format: format, useLosslessCompression: useLosslessCompression) else {
            return nil
        }
        defer {
            pool?.addSurface(displaySurface)
        }
        guard let displayContext = displaySurface.createPlatformContext(displayID: displayID)?.context else {
            return nil
        }
        displayContext.setBlendMode(.copy)
        displayContext.draw(image, in: bounds)
        displayCopySendRight = IOSurfaceCreateMachPort(displaySurface.surface)
        return displayContext
    }
    #endif
}

extension ImageBufferSurfaceCore {
    // The core a facade's swiftState refers to, which the facade keeps alive.
    @unsafe
    fileprivate static func borrowed(_ swiftState: UInt) -> ImageBufferSurfaceCore {
        // Safety: swiftState is the pointer retained() made, which its facade owns until destroySwiftState().
        unsafe Unmanaged<ImageBufferSurfaceCore>.fromOpaque(UnsafeRawPointer(bitPattern: swiftState)!).takeUnretainedValue()
    }

    fileprivate static func retained(_ core: ImageBufferSurfaceCore) -> UInt {
        // Safety: the retained core is released by destroySwiftState(), which the owning facade calls once.
        UInt(bitPattern: unsafe Unmanaged.passRetained(core).toOpaque())
    }

    #if HAVE_IOSURFACE
    // The swiftState of a core over the surface, with a context that draws into it, cleared if shouldClear; 0 if no
    // context can be made. IOSurface.swift calls these with the surface's core.
    static func surfaceState(
        surface: IOSurfaceCore,
        pool: IOSurfacePoolCore?,
        format: WebCore.IOSurface.Format,
        useLosslessCompression: WebCore.UseLosslessCompression,
        displayID: UInt32,
        useWebKitBehavior: Bool,
        shouldClear: Bool
    ) -> UInt {
        let core = ImageBufferSurfaceCore(
            surface: surface,
            pool: pool,
            format: format,
            useLosslessCompression: useLosslessCompression == .Yes,
            displayID: displayID,
            useWebKitBehavior: useWebKitBehavior
        )
        guard core.createPlatformContext() else {
            return 0
        }
        if shouldClear {
            core.clear()
        }
        return retained(core)
    }

    static func mappedBitmapSurfaceState(surface: IOSurfaceCore, pool: IOSurfacePoolCore?) -> UInt {
        retained(ImageBufferSurfaceCore(mappedBitmapSurface: surface, pool: pool))
    }
    #endif
}

#if HAVE_IOSURFACE
// The IOSurface backend's answers that its surface's core gives. They are in this file because only this file turns
// a swiftState into the core, which the backend keeps alive.
extension WebCore.ImageBufferIOSurfaceBackend {
    // The core of this backend's surface. Safe: Swift holds the backend for the whole call that uses this, and
    // surfaceState() is the backend's own +1 on the core, so the core lives at least that long.
    fileprivate var surfaceCore: ImageBufferSurfaceCore {
        unsafe ImageBufferSurfaceCore.borrowed(surfaceState())
    }

    /// Makes the surface start rendering the draws submitted so far.
    @cxx
    @implementation
    public override func submitDrawingCommands() {
        surfaceCore.submitDrawingCommands()
    }

    /// Makes the surface volatile, unless it is in use: false if it is.
    @cxx
    @implementation
    public override func setVolatile() -> Bool {
        surfaceCore.setVolatile()
    }

    /// Makes the surface non-volatile, and clears it if the system emptied it.
    @cxx
    @implementation
    public override func setNonVolatile() -> WebCore.SetNonVolatileResult {
        surfaceCore.setNonVolatile()
    }

    /// The volatility the backend last set or was told.
    @cxx
    @implementation
    public override func volatilityState() -> WebCore.VolatilityState {
        surfaceCore.volatilityState
    }

    /// Records the volatility the surface is in.
    @cxx
    @implementation
    public override func setVolatilityState(_ volatilityState: WebCore.VolatilityState) {
        surfaceCore.setVolatilityState(volatilityState)
    }

    /// A copy of the surface's image.
    @cxx
    @implementation
    public override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        // Through the backend's createCoreImage(): the core's CGImage cannot become the RetainPtr that NativeImage.create
        // takes (Swift cannot build one).
        WebCore.NativeImage.create(createCoreImage())
    }

    /// An image of the surface's memory, not a copy.
    @cxx
    @implementation
    public override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        // The destination backend needs to read the actual pixels. Returning non-refence will
        // copy the pixels and but still cache the image to the context. This means we must
        // return the reference or cleanup later if we return the non-reference.
        WebCore.NativeImage.create(createCoreImageReference())
    }

    /// Makes the surface return to the pool, and take its surfaces from it, as the creation context says.
    @cxx
    @implementation
    public func setCoreSurfacePool(_ pool: WebCore.IOSurfacePool?) {
        surfaceCore.setPool(pool?.core)
    }

    /// Flushes the draws the context has made into the surface; true if a flush happened.
    @cxx
    @implementation
    public func flushContextDraws() -> Bool {
        surfaceCore.flushContextDraws(contextHasDrawn: consumeContextHasDrawn())
    }

    /// Before the surface is written from outside: the draws pending in the context reach it first.
    @cxx
    @implementation
    public func prepareForExternalWrite() {
        surfaceCore.prepareForExternalWrite(contextHasDrawn: consumeContextHasDrawn())
    }

    /// Makes the surface's memory the image's own if an image of it may still be read through a reference.
    @cxx
    @implementation
    public override func ensureNativeImagesHaveCopiedBackingStore() {
        // FIXME: This will be removed. This was needed when putImageData was not properly accounting
        // for outstanding reads.
        if !surfaceCore.hasOutstandingBackingStoreReferences {
            return
        }
        prepareForExternalWrite()
    }

    /// Flushes the draws through the context, if there are any.
    @cxx
    @implementation
    public override func flushContext() {
        _ = flushContextDraws()
    }

    /// Whether something other than this backend still reads the surface.
    @cxx
    @implementation
    public override func isInUse() -> Bool {
        surfaceCore.isSurfaceInUse
    }

    /// The surface's row length in bytes.
    @cxx
    @implementation
    public override func bytesPerRow() -> UInt32 {
        UInt32(truncatingIfNeeded: surfaceCore.surfaceBytesPerRow)
    }

    /// Before the surface is read from outside: no draw into it may still be pending, which flushing the context
    /// through which the draws may have come ensures.
    @cxx
    @implementation
    public func prepareForExternalRead() {
        _ = flushContextDraws()
    }
}
#endif

extension WebCore.ImageBufferSurface {
    @cxx
    @implementation
    static func createShareableBitmapSwiftState(_ bitmap: WebCore.ShareableBitmap) -> UInt {
        ImageBufferSurfaceCore.retained(ImageBufferSurfaceCore(bitmap: bitmap.core))
    }

    @cxx
    @implementation
    static func createBitmapSwiftState(
        _ context: CGContext?,
        _ provider: CGDataProvider?,
        _ colorSpace: CGColorSpace?,
        _ width: Int32,
        _ height: Int32,
        _ bitsPerComponent: Int,
        _ bitsPerPixel: Int,
        _ bytesPerRow: Int,
        _ bitmapInfo: UInt32
    ) -> UInt {
        guard let context, let provider, let colorSpace else {
            return 0
        }
        let configuration = ImageBufferSurfaceCore.BitmapConfiguration(
            bitsPerComponent: bitsPerComponent,
            bitsPerPixel: bitsPerPixel,
            bytesPerRow: bytesPerRow,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo)
        )
        return ImageBufferSurfaceCore.retained(ImageBufferSurfaceCore(context: context, provider: provider, colorSpace: colorSpace, width: width, height: height, configuration: configuration))
    }

    @cxx
    @implementation
    static func destroySwiftState(_ swiftState: UInt) {
        // Safety: swiftState is the core retained() made, which its facade releases here, once.
        unsafe Unmanaged<ImageBufferSurfaceCore>.fromOpaque(UnsafeRawPointer(bitPattern: swiftState)!).release()
    }

    @cxx
    @implementation
    static func swiftPlatformContext(_ swiftState: UInt) -> Unmanaged<CGContext>? {
        // Safety: see borrowed() above; the +1 retain passes to the C++ caller, which adopts it with adoptCF.
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).context.map { unsafe Unmanaged.passRetained($0) }
    }

    @cxx
    @implementation
    static func swiftCreateImage(_ swiftState: UInt) -> Unmanaged<CGImage>? {
        guard let image = unsafe ImageBufferSurfaceCore.borrowed(swiftState).createImage() else {
            return nil
        }
        // Safety: the +1 retain passes to the C++ caller, which adopts it with adoptCF.
        return unsafe Unmanaged.passRetained(image)
    }

    @cxx
    @implementation
    static func swiftCreateImageReference(_ swiftState: UInt) -> Unmanaged<CGImage>? {
        guard let image = unsafe ImageBufferSurfaceCore.borrowed(swiftState).createImageReference() else {
            return nil
        }
        // Safety: the +1 retain passes to the C++ caller, which adopts it with adoptCF.
        return unsafe Unmanaged.passRetained(image)
    }

    #if HAVE_IOSURFACE
    @cxx
    @implementation
    static func swiftFlushContextDraws(_ swiftState: UInt, _ contextHasDrawn: Bool) -> Bool {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).flushContextDraws(contextHasDrawn: contextHasDrawn)
    }

    @cxx
    @implementation
    static func swiftPrepareForExternalWrite(_ swiftState: UInt, _ contextHasDrawn: Bool) {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).prepareForExternalWrite(contextHasDrawn: contextHasDrawn)
    }

    @cxx
    @implementation
    static func swiftMayHaveOutstandingBackingStoreReferences(_ swiftState: UInt) -> Bool {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).hasOutstandingBackingStoreReferences
    }

    @cxx
    @implementation
    static func swiftSubmitDrawingCommands(_ swiftState: UInt) {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).submitDrawingCommands()
    }

    @cxx
    @implementation
    static func swiftSinkIntoImage(_ swiftState: UInt) -> Unmanaged<CGImage>? {
        guard let image = unsafe ImageBufferSurfaceCore.borrowed(swiftState).sinkIntoImage() else {
            return nil
        }
        // Safety: the +1 retain passes to the C++ caller, which adopts it with adoptCF.
        return unsafe Unmanaged.passRetained(image)
    }

    @cxx
    @implementation
    static func swiftReleasePlatformContext(_ swiftState: UInt) {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).releasePlatformContext()
    }

    @cxx
    @implementation
    static func swiftSetVolatile(_ swiftState: UInt) -> Bool {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).setVolatile()
    }

    @cxx
    @implementation
    static func swiftSetNonVolatile(_ swiftState: UInt) -> WebCore.SetNonVolatileResult {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).setNonVolatile()
    }

    @cxx
    @implementation
    static func swiftVolatilityState(_ swiftState: UInt) -> WebCore.VolatilityState {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).volatilityState
    }

    @cxx
    @implementation
    static func swiftSetVolatilityState(_ swiftState: UInt, _ state: WebCore.VolatilityState) {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).setVolatilityState(state)
    }

    @cxx
    @implementation
    static func swiftMoveSurfaceToPool(_ swiftState: UInt) {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).moveSurfaceToPool()
    }

    @cxx
    @implementation
    static func swiftCreateDisplayCopy(_ swiftState: UInt) -> Unmanaged<CGContext>? {
        // Safety: see borrowed() above; the +1 retain passes to the C++ caller, which adopts it with adoptCF.
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).createDisplayCopy().map { unsafe Unmanaged.passRetained($0) }
    }

    @cxx
    @implementation
    static func swiftTakeDisplayCopySendRight(_ swiftState: UInt) -> mach_port_t {
        unsafe ImageBufferSurfaceCore.borrowed(swiftState).takeDisplayCopySendRight()
    }
    #endif

    @cxx
    @implementation
    static func countsForTesting() -> WebCore.ImageBufferSurfaceCountsForTesting {
        WebCore.ImageBufferSurfaceCountsForTesting(
            contextFlushes: contextFlushCount.load(ordering: .relaxed),
            cachedImageInvalidations: cachedImageInvalidationCount.load(ordering: .relaxed),
            drawingCommandSubmissions: drawingCommandSubmissionCount.load(ordering: .relaxed),
            imagesCreated: imageCreationCount.load(ordering: .relaxed),
            imageReferencesCreated: imageReferenceCreationCount.load(ordering: .relaxed),
            imagesSunk: imageSinkCount.load(ordering: .relaxed),
            displayCopies: displayCopyCount.load(ordering: .relaxed)
        )
    }
}

extension WebCore {
    /// The surface counters the tests read.
    @cxx
    @implementation
    public static func imageBufferSurfaceCountsForTesting() -> WebCore.ImageBufferSurfaceCountsForTesting {
        WebCore.ImageBufferSurface.countsForTesting()
    }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
