// Copyright (C) 2010-2026 Apple Inc. All rights reserved.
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

public import CoreGraphics
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.NativeImage
public import WebCore_Private.Core.ShareableBitmap
import WebCore_Private.Core.ShareableGainMap
import WebCore_Private.Core.SharedMemory

// Safety: All stored properties are immutable `let` bindings, and the underlying `SharedMemory` mapping remains valid
// for the lifetime of its thread-safe reference-counted (`ThreadSafeRefCounted`) backing.
/// A shareable bitmap's pixels in shared memory and Core Graphics views over them.
///
/// `WebCore::ShareableBitmap` owns an instance whose properties are immutable and whose
/// `SharedMemory` mapping lives for the lifetime of the thread-safe reference-counted backing.
@_spi(WebKitGPU)
public final class ShareableBitmapCore: @unchecked Sendable {
    public let width: Int32
    public let height: Int32
    public let colorSpace: CGColorSpace
    public let bitsPerComponent: Int
    public let bytesPerPixel: Int
    public let bytesPerRow: Int
    public let bitmapInfo: UInt32
    public let headroom: Float
    public let sizeInBytes: Int
    private let memory: WebCore.SharedMemory

    fileprivate init(
        memory: WebCore.SharedMemory,
        width: Int32,
        height: Int32,
        colorSpace: CGColorSpace,
        bitsPerComponent: Int,
        bytesPerPixel: Int,
        bytesPerRow: Int,
        bitmapInfo: UInt32,
        headroom: Float,
        sizeInBytes: Int
    ) {
        self.memory = memory
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        self.bitsPerComponent = bitsPerComponent
        self.bytesPerPixel = bytesPerPixel
        self.bytesPerRow = bytesPerRow
        self.bitmapInfo = bitmapInfo
        self.headroom = headroom
        self.sizeInBytes = sizeInBytes
        // ShareableBitmap::create checks the same before it constructs one: the rows and the bytes in them are not
        // negative, and the rows (height * bytesPerRow, which is sizeInBytes) fit in the memory. createCGContext()
        // has Core Graphics write that many bytes.
        let (rowsByteCount, overflowed) = Int(height).multipliedReportingOverflow(by: bytesPerRow)
        precondition(height >= 0 && bytesPerRow >= 0 && sizeInBytes >= 0)
        precondition(!overflowed && rowsByteCount <= sizeInBytes && sizeInBytes <= memory.size())
    }

    // The start of the memory, which this object keeps.
    private var baseAddress: UnsafeMutableRawPointer? {
        // Keep self (and SharedMemory) alive across mutableSpan() extraction; do not strip const from read-only span().
        unsafe withExtendedLifetime(self) {
            var span = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: memory.mutableSpan())
            return span.withUnsafeMutableBufferPointer {
                UnsafeMutableRawPointer($0.baseAddress)
            }
        }
    }

    public func withBytes<Result>(_ body: (Span<UInt8>) throws -> Result) rethrows -> Result {
        // The span is over the memory this object keeps; withExtendedLifetime keeps self and SharedMemory alive for body.
        try withExtendedLifetime(self) {
            try body(unsafe Span(_unsafeCxxSpan: memory.span()))
        }
    }

    // What a data provider over the pixels keeps: the bitmap, until the provider releases it.
    private final class ProviderData {
        let bitmap: ShareableBitmapCore
        var released = false

        init(_ bitmap: ShareableBitmapCore) {
            self.bitmap = bitmap
        }
    }

    private final class ContextData {
        let bitmap: ShareableBitmapCore
        var released = false

        init(_ bitmap: ShareableBitmapCore) {
            self.bitmap = bitmap
        }
    }

    // A context that draws into the bitmap, with the origin at the top left. The context keeps the bitmap.
    public func createCGContext() -> CGContext? {
        // A width that is negative, or whose pixels don't fit in a row, is a context Core Graphics refuses; the C++
        // got null from it, and so does this, without asking.
        let (rowByteCount, overflowed) = Int(width).multipliedReportingOverflow(by: bytesPerPixel)
        guard width >= 0, !overflowed, rowByteCount <= bytesPerRow else {
            return nil
        }
        let data = ContextData(self)
        // Safety: the +1 retain on data is balanced by the release callback below, or by the release on failure.
        let info = unsafe Unmanaged.passRetained(data)
        // Safety: baseAddress has bytesPerRow * height bytes (checked by init), kept alive by the retained data.
        let context = unsafe CGContext(
            data: baseAddress,
            width: Int(width),
            height: Int(height),
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            releaseCallback: { info, _ in
                // Safety: only unwraps info, the retained ContextData that was passed as releaseInfo.
                guard let info = unsafe info else {
                    return
                }
                // Safety: info is the retained ContextData passed as releaseInfo, which CoreGraphics releases once.
                let data = unsafe Unmanaged<ContextData>.fromOpaque(info)
                // Safety: see above.
                unsafe data.takeUnretainedValue().released = true
                // Safety: this callback owns the +1 from passRetained, and releases it once.
                unsafe data.release()
            },
            releaseInfo: info.toOpaque()
        )
        guard let context else {
            // When CGBitmapContextCreateWithData fails and returns null, it will only call the release callback in some
            // circumstances <rdar://82228446>.
            if !data.released {
                // Safety: the callback has not run (data.released is false), so this releases the +1 once.
                unsafe info.release()
            }
            return nil
        }
        assert(!data.released)

        // We want the origin to be in the top left corner so we flip the backing store context.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    // An image of the bitmap: of a copy of its pixels, or of the pixels themselves, which is only safe when they won't
    // change. An image of the pixels keeps the bitmap.
    public func createBasePlatformImage(copyBackingStore: Bool, shouldInterpolate: Bool) -> CGImage? {
        withBytes { bytes in
            precondition(!bytes.isEmpty)
            _ = bytes[bytes.count - 1]
        }

        let provider: CGDataProvider
        if copyBackingStore {
            let copy = withBytes { bytes in
                bytes.withUnsafeBufferPointer { buffer in
                    // Safety: buffer has buffer.count valid bytes in the closure, and CFDataCreate copies them.
                    unsafe CFDataCreate(kCFAllocatorDefault, buffer.baseAddress, buffer.count)
                }
            }
            guard let copy, let copyProvider = CGDataProvider(data: copy) else {
                return nil
            }
            provider = copyProvider
        } else {
            // Safety: only reads the optional base address, which is passed to the provider with sizeInBytes below.
            guard sizeInBytes > 0, let baseAddress = unsafe baseAddress else {
                return nil
            }
            let box = ProviderData(self)
            // Safety: the +1 retain on box is balanced by the release callback below, or by the release on failure.
            let data = unsafe Unmanaged.passRetained(box)
            // Safety: baseAddress has sizeInBytes bytes, which init checks fit memory; the retained box keeps it alive.
            guard
                let dataProvider = unsafe CGDataProvider(
                    dataInfo: data.toOpaque(),
                    data: baseAddress,
                    size: sizeInBytes,
                    releaseData: { info, _, _ in
                        // Safety: only unwraps info, the retained ProviderData that was passed as dataInfo.
                        guard let info = unsafe info else {
                            return
                        }
                        // Safety: info is the retained ProviderData passed as dataInfo, which CoreGraphics releases once.
                        let data = unsafe Unmanaged<ProviderData>.fromOpaque(info)
                        // Safety: see above.
                        unsafe data.takeUnretainedValue().released = true
                        // Safety: this callback owns the +1 from passRetained, and releases it once.
                        unsafe data.release()
                    }
                )
            else {
                if !box.released {
                    // Safety: the callback has not run (box.released is false), so this releases the +1 once.
                    unsafe data.release()
                }
                return nil
            }
            provider = dataProvider
        }

        let bitsPerPixel = bytesPerPixel * 8
        #if HAVE_SUPPORT_HDR_DISPLAY_APIS
        if headroom > 1 {
            // Safety: the provider holds bytesPerRow * height bytes, which the width, height and bytesPerRow describe.
            return unsafe CGImage(
                headroom: headroom,
                width: Int(width),
                height: Int(height),
                bitsPerComponent: bitsPerComponent,
                bitsPerPixel: bitsPerPixel,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: shouldInterpolate,
                intent: .defaultIntent
            )
        }
        #endif
        // Safety: see above.
        return unsafe CGImage(
            width: Int(width),
            height: Int(height),
            bitsPerComponent: bitsPerComponent,
            bitsPerPixel: bitsPerPixel,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: shouldInterpolate,
            intent: .defaultIntent
        )
    }

    // Draws the part `source` of an image of the bitmap at `destination` in a context whose origin is at the top left.
    public static func paint(_ image: CGImage, in context: CGContext, scaleFactor: Float, destination: CGPoint, source: CGRect) {
        context.saveGState()

        context.clip(to: CGRect(x: destination.x, y: destination.y, width: source.width, height: source.height))
        context.scaleBy(x: 1, y: -1)

        let imageHeight = CGFloat(image.height) / CGFloat(scaleFactor)
        let imageWidth = CGFloat(image.width) / CGFloat(scaleFactor)

        let destinationX = destination.x - source.minX
        let destinationY = -imageHeight - destination.y + source.minY

        context.draw(image, in: CGRect(x: destinationX, y: destinationY, width: imageWidth, height: imageHeight))

        context.restoreGState()
    }
}

extension WebCore.ShareableBitmap {
    // Safety: m_swiftState is the +1 reference to the core that the constructor made and the destructor releases. It is
    // SWIFT_UNSAFE and the configuration and the memory it was made for are unavailable in Swift, so Swift changes none.
    // The core's own initializer checks that its rows fit in that memory, so a context over it writes only inside it.
    /// Returns the retained `ShareableBitmapCore` associated with this bitmap.
    @_spi(WebKitGPU)
    public var core: ShareableBitmapCore {
        // Safety: m_swiftState is the pointer createSwiftState retained; withExtendedLifetime(self) prevents OSSA from
        // releasing the bitmap and running destroySwiftState() before takeUnretainedValue() retains ShareableBitmapCore.
        withExtendedLifetime(self) {
            guard let raw = unsafe UnsafeRawPointer(bitPattern: m_swiftState) else {
                fatalError("Null ShareableBitmap state")
            }
            return unsafe Unmanaged<ShareableBitmapCore>.fromOpaque(raw).takeUnretainedValue()
        }
    }

    @unsafe
    fileprivate static func borrowed(_ swiftState: UInt) -> ShareableBitmapCore {
        // Safety: swiftState is the pointer createSwiftState retained, which its bitmap owns until destroySwiftState().
        unsafe Unmanaged<ShareableBitmapCore>.fromOpaque(UnsafeRawPointer(bitPattern: swiftState)!).takeUnretainedValue()
    }

    @cxx
    @implementation
    static func createSwiftState(
        _ memory: WebCore.SharedMemory,
        _ width: Int32,
        _ height: Int32,
        _ colorSpace: CGColorSpace?,
        _ bitsPerComponent: UInt32,
        _ bytesPerPixel: UInt32,
        _ bytesPerRow: UInt32,
        _ bitmapInfo: UInt32,
        _ headroom: Float,
        _ sizeInBytes: UInt32
    ) -> UInt {
        let core = ShareableBitmapCore(
            memory: memory,
            width: width,
            height: height,
            colorSpace: colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitsPerComponent: Int(bitsPerComponent),
            bytesPerPixel: Int(bytesPerPixel),
            bytesPerRow: Int(bytesPerRow),
            bitmapInfo: bitmapInfo,
            headroom: headroom,
            sizeInBytes: Int(sizeInBytes)
        )
        // Safety: the retained core is released by destroySwiftState(), which the bitmap destructor calls once.
        return UInt(bitPattern: unsafe Unmanaged.passRetained(core).toOpaque())
    }

    @cxx
    @implementation
    static func destroySwiftState(_ swiftState: UInt) {
        // Safety: swiftState is the core createSwiftState retained, which its bitmap releases here, once.
        unsafe Unmanaged<ShareableBitmapCore>.fromOpaque(UnsafeRawPointer(bitPattern: swiftState)!).release()
    }

    @cxx
    @implementation
    static func swiftCreateCGContext(_ swiftState: UInt) -> Unmanaged<CGContext>? {
        // Safety: see borrowed() above; the +1 retain passes to the C++ caller, which adopts it.
        unsafe borrowed(swiftState).createCGContext().map { unsafe Unmanaged.passRetained($0) }
    }

    @cxx
    @implementation
    static func swiftCreateBasePlatformImage(_ swiftState: UInt, _ copyBackingStore: Bool, _ shouldInterpolate: Bool) -> Unmanaged<CGImage>?
    {
        // Safety: see borrowed() above; the +1 retain passes to the C++ caller, which adopts it.
        unsafe borrowed(swiftState).createBasePlatformImage(copyBackingStore: copyBackingStore, shouldInterpolate: shouldInterpolate)
            .map { unsafe Unmanaged.passRetained($0) }
    }

    /// Paints the part of the bitmap's image in the source rectangle into the context, at the destination.
    @cxx
    @implementation
    func swiftPaint(
        _ context: CGContext?,
        _ scaleFactor: Float,
        _ destination: WebCore.IntPoint,
        _ source: WebCore.IntRect
    ) {
        guard let image = WebCore.shareableBitmapCopyPlatformImage(self), let context else {
            return
        }
        ShareableBitmapCore.paint(
            image,
            in: context,
            scaleFactor: scaleFactor,
            destination: CGPoint(x: Int(destination.x()), y: Int(destination.y())),
            source: CGRect(x: Int(source.x()), y: Int(source.y()), width: Int(source.width()), height: Int(source.height()))
        )
    }

    /// A bitmap over a copy of the image's own pixels; none if the image is not RGB, has no data provider or pixels, or
    /// its pixels are not the size its geometry says.
    @cxx
    @implementation
    public static func createFromImagePixels(_ image: borrowing WebCore.NativeImage) -> WebCore.RefPtrShareableBitmap {
        guard WebCore.platformColorSpace(image.colorSpace()).model == .rgb,
            let platformImage = WebCore.nativeImageCopyPlatformImage(image),
            let provider = platformImage.dataProvider,
            let pixels = WebCore.shareableBitmapCopyProviderDataCatchingException(image, provider)
        else {
            return WebCore.RefPtrShareableBitmap()
        }
        let byteCount = CFDataGetLength(pixels)
        let check = shareableBitmapCheckImagePixels(WebCore.shareableBitmapImageGeometry(image), byteCount: byteCount)
        if check == .SizeMismatch {
            WebCore.shareableBitmapLogImagePixelsMismatch(image, byteCount)
        }
        guard check == .Copyable else {
            return WebCore.RefPtrShareableBitmap()
        }
        return WebCore.ShareableBitmap.createFromCopiedImagePixels(image, pixels)
    }
}

extension WebCore.ShareableBitmap {
    // 2240
    /// A native image of the bitmap that shares its backing store.
    @cxx
    @implementation
    public func createNativeImage() -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(createPlatformImage(WebCore.DontCopyBackingStore, .No))
    }

    /// The base image, or if the bitmap has a gain map and applying it works, the HDR image it gives.
    @cxx
    @implementation
    public func createPlatformImage(
        _ copyBehavior: WebCore.BackingStoreCopy,
        _ shouldInterpolate: WebCore.ShouldInterpolate
    ) -> WebCore.PlatformImagePtr {
        let basePlatformImage = createBasePlatformImage(copyBehavior, shouldInterpolate)
        guard Bool(fromCxx: basePlatformImage),
            let shareableGainMap = Optional(fromCxx: configurationValue().shareableGainMap())
        else {
            return basePlatformImage
        }

        let outputPlatformImage = shareableGainMap.applyGainMapToBaseImage(basePlatformImage)
        guard Bool(fromCxx: outputPlatformImage) else {
            return basePlatformImage
        }

        #if ENABLE_DUMP_GAIN_MAP_IMAGES
        ShareableBitmapDumpPlatformImages(basePlatformImage, outputPlatformImage)
        #endif

        return outputPlatformImage
    }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
