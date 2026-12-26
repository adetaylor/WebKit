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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import WebCore_Private.Core.ImageBufferBackend
import WebCore_Private.Core.ImageBufferCGBackend
import WebCore_Private.Core.ImageBufferCGBitmapBackend
import WebCore_Private.Core.ImageBufferParameters
import WebCore_Private.Core.PixelBuffer
import WebCore_Private.Core.NativeImage
import CoreGraphics
#if HAVE_IOSURFACE
import WebCore_Private.Core.ImageBufferIOSurfaceBackend
import WebCore_Private.Core.IOSurface
#endif

// The members of the Core Graphics image buffer backends that read no more than the base's size and pixel format,
// copied out in one values() call. Swift has no reach to the backends' protected members except through the file ids
// of the classes (ImageBufferIOSurfaceBackend's and ImageBufferCGBackend's). There the surface core and the IOSurface
// are unavailable in Swift, which calls the core through private C++ members, and the context's unique_ptr is
// swapped, reset or read through unsafe code: C++ replaces, moves and swaps the core, surface and context.
extension WebCore.ImageBufferCGBackend {
    /// The bytes in a row of a backend of this size and format.
    @cxx
    @implementation
    public static func calculateBytesPerRow(_ backendSize: WebCore.IntSize, _ pixelFormat: WebCore.PixelFormat) -> UInt32 {
        #if ASSERT_ENABLED
        precondition(!backendSize.isEmpty())
        #endif
        // A negative or overflowing width traps, as reading the CheckedUint32 did.
        return UInt32(backendSize.width()) * WebCore.PixelBuffer.bytesPerPixel(pixelFormat)
    }
}

extension WebCore {
    /// The CG bitmap info of a pixel format.
    @cxx
    @implementation
    public static func bitmapInfoForPixelFormat(_ pixelFormat: WebCore.PixelFormat) -> CGBitmapInfo {
        // CG is little endian on every platform that has it, so the host byte orders are the little ones.
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        if pixelFormat == .RGBA16F {
            return CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
                    | CGBitmapInfo.floatComponents.rawValue
            )
        }
        #endif
        #if ENABLE_PIXEL_FORMAT_RGBA16
        if pixelFormat == .RGBA16 {
            return CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        }
        #endif
        return CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
}

extension WebCore.ImageBufferCGBitmapBackend {
    @cxx
    @implementation
    override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(createCoreImage())
    }

    @cxx
    @implementation
    override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(createCoreImageReference())
    }

    @cxx
    @implementation
    override func canMapBackingStore() -> Bool {
        true
    }

    /// The bytes in a row of this backend's bitmap.
    @cxx
    @implementation
    public override func bytesPerRow() -> UInt32 {
        let state = values()
        return WebCore.ImageBufferCGBackend.calculateBytesPerRow(state.size, state.pixelFormat)
    }
}

#if HAVE_IOSURFACE
extension WebCore.ImageBufferIOSurfaceBackend {
    /// The backend size for these parameters, or an empty size if it is empty or larger than an IOSurface can be.
    @cxx
    @implementation
    public static func calculateSafeBackendSize(_ parameters: WebCore.ImageBufferParameters) -> WebCore.IntSize {
        let backendSize = parameters.backendSize()
        if backendSize.isEmpty() {
            return WebCore.IntSize()
        }
        let maxSize = WebCore.IOSurface.maximumSize()
        if backendSize.width() > maxSize.width() || backendSize.height() > maxSize.height() {
            return WebCore.IntSize()
        }
        return backendSize
    }

    /// The bytes in a row of a surface of this size and format, rounded up to the IOSurface row alignment.
    @cxx
    @implementation
    public static func calculateBytesPerRow(_ backendSize: WebCore.IntSize, _ pixelFormat: WebCore.PixelFormat) -> UInt32 {
        // In size_t, truncated to 32 bits on return, as the C++ did: a row that rounds up past UInt32.max wraps.
        let bytesPerRow = UInt(WebCore.ImageBufferCGBackend.calculateBytesPerRow(backendSize, pixelFormat))
        let alignmentMask = UInt(bitPattern: WebCore.IOSurface.bytesPerRowAlignment()) &- 1
        return UInt32(truncatingIfNeeded: (bytesPerRow &+ alignmentMask) & ~alignmentMask)
    }

    /// An IOSurface backend renders accelerated.
    @cxx
    @implementation
    public override func renderingMode() -> WebCore.RenderingMode {
        .Accelerated
    }

    /// An IOSurface can be mapped.
    @cxx
    @implementation
    public override func canMapBackingStore() -> Bool {
        true
    }

    /// The bytes of this backend's surface, its rows rounded up to the IOSurface row alignment.
    @cxx
    @implementation
    public override func memoryCost() -> Int {
        let state = values()
        let bytesPerRow = WebCore.ImageBufferIOSurfaceBackend.calculateBytesPerRow(state.size, state.pixelFormat)
        return WebCore.ImageBufferBackend.calculateMemoryCost(state.size, bytesPerRow)
    }
}
#endif

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
