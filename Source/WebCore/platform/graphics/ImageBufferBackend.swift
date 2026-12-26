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

#if ENABLE_WEBCORE_SWIFT

// The safe MutableSpan overload Swift synthesizes for PixelBufferAccess's span accessor calls Cxx's
// MutableSpan(_unsafeCxxSpan:). Xcode builds don't find it unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.AlphaPremultiplication
import WebCore_Private.Core.FEImageParameters
import WebCore_Private.Core.ImageBufferAllocator
import WebCore_Private.Core.ImageBufferBackend
import WebCore_Private.Core.ImageBufferParameters
import WebCore_Private.Core.IntPoint
import WebCore_Private.Core.IntRect
import WebCore_Private.Core.IntSize
import WebCore_Private.Core.NullImageBufferBackend
import WebCore_Private.Core.PixelBuffer
import WebCore_Private.Core.PixelBufferFormat
import WebCore_Private.Core.PixelBufferSwiftBridge
import WebCore_Private.Core.PixelFormat
internal import wtf.Assertions

// AffineTransform's own scale() and translate(), called in the C++'s order with its arguments: each step's arithmetic,
// a NaN scale's sign included, is then the C++'s. Safe: each call mutates the local transform it is made on and returns
// a reference to that same transform, which is dropped at once; nothing outlives the call.
private func baseTransformSteps(_ backendSize: WebCore.IntSize, _ resolutionScale: Float) -> WebCore.AffineTransform {
    var baseTransform = WebCore.AffineTransform()
    #if USE_CG
    // CoreGraphics' origin is at the bottom left corner: flip the drawing with the base transform.
    // The C++'s line 170 of ImageBufferBackend.cpp.
    _ = unsafe baseTransform.scale(1, -1)
    // Its line 171.
    _ = unsafe baseTransform.translate(0, Double(0 &- backendSize.height()))
    #endif
    // Its line 175.
    _ = unsafe baseTransform.scale(Double(resolutionScale))
    return baseTransform
}

// The members of ImageBufferBackend that need none of its state, and baseTransform(), which reads the size and the
// scale through the public values() copy.
extension WebCore.ImageBufferBackend {
    /// The bytes of a backend of this size whose rows are `bytesPerRow` long.
    @cxx
    @implementation
    public static func calculateMemoryCost(_ backendSize: WebCore.IntSize, _ bytesPerRow: UInt32) -> Int {
        #if ASSERT_ENABLED
        precondition(!backendSize.isEmpty())
        #endif
        // A negative height or an overflowing product crashes with CRASH()'s own trap (brk #0xbb08, which the kernel ends
        // with SIGKILL, where Swift's trap is SIGTRAP), as reading the CheckedUint32 did. WTFCrashWithInfo is inline, so
        // the trap sits on the failing branches and the returning path pays nothing for it.
        let height = backendSize.height()
        if height < 0 {
            WTFCrashWithInfo(0, nil, nil)
        }
        let (cost, overflowed) = UInt32(height).multipliedReportingOverflow(by: bytesPerRow)
        if overflowed {
            WTFCrashWithInfo(0, nil, nil)
        }
        return Int(cost)
    }

    /// The backend size for these parameters, or an empty size if it is empty or its bytes would overflow.
    @cxx
    @implementation
    public static func calculateSafeBackendSize(_ parameters: WebCore.ImageBufferParameters) -> WebCore.IntSize {
        let backendSize = parameters.backendSize()
        if backendSize.isEmpty() {
            return backendSize
        }
        // A size that is not empty has a positive width and height.
        let (bytesPerRow, rowOverflowed) = WebCore.PixelBuffer.bytesPerPixel(parameters.bufferFormat.pixelFormat)
            .multipliedReportingOverflow(by: UInt32(backendSize.width()))
        if rowOverflowed {
            return WebCore.IntSize()
        }
        let (_, overflowed) = UInt32(backendSize.height()).multipliedReportingOverflow(by: bytesPerRow)
        if overflowed {
            return WebCore.IntSize()
        }
        return backendSize
    }

    /// The transform from a GraphicsContext's coordinates, whose origin is the top left corner, to the backing store's,
    /// scaled by the resolution.
    @cxx
    @implementation
    public static func baseTransformForBackingStore(_ backendSize: WebCore.IntSize, _ resolutionScale: Float) -> WebCore.AffineTransform {
        baseTransformSteps(backendSize, resolutionScale)
    }

    /// The base transform of a backend with these parameters.
    @cxx
    @implementation
    public static func calculateBaseTransform(_ parameters: WebCore.ImageBufferParameters) -> WebCore.AffineTransform {
        baseTransformForBackingStore(parameters.backendSize(), parameters.resolutionScale)
    }

    /// A native image that references the backend's pixels.
    @cxx
    @implementation
    public func sinkIntoNativeImage() -> WebCore.RefPtrNativeImage {
        createNativeImageReference()
    }

    /// Converts the image to a luminance mask.
    ///
    /// A float16 image is not converted, which the Float16 member logs.
    @cxx
    @implementation
    public func convertToLuminanceMask() {
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        if pixelFormat() == .RGBA16F {
            convertToLuminanceMaskFloat16()
            return
        }
        #endif
        convertToLuminanceMaskUint8()
    }

    /// Converts the image to a luminance mask in unpremultiplied RGBA8.
    ///
    /// Reads the image, masks it by its luminance and puts it back premultiplied. An image whose pixel buffer can't be
    /// allocated is left as it is.
    private func convertToLuminanceMaskUint8() {
        let sourceRect = WebCore.IntRect(WebCore.IntPoint(), size())
        let format = WebCore.PixelBufferFormat(alphaFormat: .Unpremultiplied, pixelFormat: .RGBA8, colorSpace: colorSpaceValue())
        guard let pixelBuffer = WebCore.ImageBufferAllocator.defaultAllocator().createPixelBuffer(format, sourceRect.size()).get() else {
            return
        }
        getPixelBuffer(sourceRect, pixelBuffer)

        var access = WebCore.PixelBufferAccess(pixelBuffer)
        do {
            var bytes: MutableSpan<UInt8> = access.mutableSpan()
            LuminanceMask.apply(&bytes)
        }
        putPixelBuffer(access.sourceView(), sourceRect, WebCore.IntPoint.zero(), .Premultiplied)
    }

    /// The transform from this backend's GraphicsContext coordinates to its backing store's.
    @cxx
    @implementation
    public func baseTransform() -> WebCore.AffineTransform {
        // One call on the backend, so Swift does not retain it around a second.
        let state = values()
        return Self.baseTransformForBackingStore(state.size, state.resolutionScale)
    }
}

// The members of the backend of an image buffer that failed to allocate, whose answers are constants.
extension WebCore.NullImageBufferBackend {
    /// A null backend holds no memory.
    @cxx
    @implementation
    public override func memoryCost() -> Int {
        0
    }

    /// A null backend has no image to copy.
    @cxx
    @implementation
    public override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        WebCore.RefPtrNativeImage()
    }

    /// A null backend has no back buffer to reference.
    @cxx
    @implementation
    public override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        WebCore.RefPtrNativeImage()
    }

    /// A null backend has nothing to map.
    @cxx
    @implementation
    public override func canMapBackingStore() -> Bool {
        false
    }

    /// A null backend has no rows.
    @cxx
    @implementation
    public override func bytesPerRow() -> UInt32 {
        0
    }

    /// This is a null backend.
    @cxx
    @implementation
    public override func isNullImageBufferBackend() -> Bool {
        true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
