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

#if ENABLE_GPU_PROCESS

import WebCore_Private
import WebKit_Internal

// The web process's image buffer backends' members that answer a constant, are not applicable, or call the surface
// core: none reads or writes the backend's other state, so each takes no reference to it. The core is unavailable in
// Swift; the extension below calls it through ImageBufferCGBackend's private members, which its file id opens to that
// class's own extensions in this file only.

extension WebCore.ImageBufferCGBackend {
    /// Whether the backend has a surface core (a bitmap with a gain map has none).
    fileprivate var hasSurfaceCore: Bool {
        hasCore()
    }

    /// A copy of the core's image.
    fileprivate func copyCoreNativeImage() -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(createCoreImage())
    }

    /// An image of the core's memory, not a copy.
    fileprivate func coreNativeImageReference() -> WebCore.RefPtrNativeImage {
        WebCore.NativeImage.create(createCoreImageReference())
    }

    /// Makes the core's surface volatile, unless it is in use: false if it is.
    fileprivate func makeCoreVolatile() -> Bool {
        setCoreVolatile()
    }

    /// Makes the core's surface non-volatile, and clears it if the system emptied it.
    fileprivate func makeCoreNonVolatile() -> WebCore.SetNonVolatileResult {
        setCoreNonVolatile()
    }

    /// The volatility the core last set or was told.
    fileprivate var coreVolatility: WebCore.VolatilityState {
        coreVolatilityState()
    }

    /// Records the volatility the core's surface is in.
    fileprivate func recordCoreVolatility(_ volatilityState: WebCore.VolatilityState) {
        setCoreVolatilityState(volatilityState)
    }
}

extension WebKit.ImageBufferShareableBitmapBackend {
    /// The bitmap is shared memory that the web process maps.
    @cxx
    @implementation
    override func canMapBackingStore() -> Bool {
        true
    }

    /// The backend size for these parameters, or an empty size if it is empty or its bitmap would overflow.
    @cxx
    @implementation
    public static func calculateSafeBackendSize(_ parameters: WebCore.ImageBufferParameters) -> WebCore.IntSize {
        let backendSize = parameters.backendSize()
        if backendSize.isEmpty() {
            return WebCore.IntSize()
        }
        let numBytes = WebCore.ShareableBitmapConfiguration.calculateSizeInBytes(
            backendSize,
            parameters.bufferFormat.pixelFormat,
            parameters.colorSpace
        )
        if numBytes.hasOverflowed() {
            return WebCore.IntSize()
        }
        return backendSize
    }

    /// The bytes in a row of a bitmap of this size, format and colour space.
    @cxx
    @implementation
    public static func calculateBytesPerRow(
        _ backendSize: WebCore.IntSize,
        _ pixelFormat: WebCore.PixelFormat,
        _ colorSpace: WebCore.ColorSpace
    ) -> UInt32 {
        #if ASSERT_ENABLED
        precondition(!backendSize.isEmpty())
        #endif
        return WebCore.ShareableBitmapConfiguration.calculateBytesPerRow(backendSize, pixelFormat, colorSpace).value()
    }

    /// The bytes in a row of the bitmap.
    @cxx
    @implementation
    override func bytesPerRow() -> UInt32 {
        // Through bitmap(), the by-value reader of the const m_bitmap.
        guard let bitmap = bitmap().get() else {
            preconditionFailure("The shareable bitmap backend always has a bitmap")
        }
        return UInt32(truncatingIfNeeded: bitmap.bytesPerRow())
    }

    /// A copy of the image: the core's, or the bitmap's when it has no core (a bitmap with a gain map).
    @cxx
    @implementation
    override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        if hasSurfaceCore {
            return copyCoreNativeImage()
        }
        guard let bitmap = bitmap().get() else {
            preconditionFailure("The shareable bitmap backend always has a bitmap")
        }
        return WebCore.NativeImage.create(bitmap.createPlatformImage(WebCore.CopyBackingStore))
    }

    /// An image of the bitmap's memory, not a copy: the core's, or the bitmap's when it has no core.
    @cxx
    @implementation
    override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        if hasSurfaceCore {
            return coreNativeImageReference()
        }
        guard let bitmap = bitmap().get() else {
            preconditionFailure("The shareable bitmap backend always has a bitmap")
        }
        return WebCore.NativeImage.create(bitmap.createPlatformImage(WebCore.DontCopyBackingStore))
    }
}

#if HAVE_IOSURFACE

extension WebKit.ImageBufferRemoteIOSurfaceBackend {
    /// The backend size an IOSurface backend takes for these parameters.
    @cxx
    @implementation
    public static func calculateSafeBackendSize(_ parameters: WebCore.ImageBufferParameters) -> WebCore.IntSize {
        WebCore.ImageBufferIOSurfaceBackend.calculateSafeBackendSize(parameters)
    }

    /// The GPU process owns the surface, so this process maps nothing.
    @cxx
    @implementation
    override func canMapBackingStore() -> Bool {
        false
    }

    /// A remote surface has no image in this process.
    @cxx
    @implementation
    override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        preconditionFailure("A remote IOSurface backend has no native image")
    }

    /// A remote surface has no image in this process.
    @cxx
    @implementation
    override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        preconditionFailure("A remote IOSurface backend has no native image")
    }

    /// The bytes in a row of a surface of this backend's size and format.
    @cxx
    @implementation
    override func bytesPerRow() -> UInt32 {
        UInt32(truncatingIfNeeded: WebCore.ImageBufferIOSurfaceBackend.calculateBytesPerRow(size(), pixelFormat()))
    }

    /// Drops the handle: the surface stays with the GPU process.
    @cxx
    @implementation
    func clearBackendHandle() {
        clearHandle()
    }
}

extension WebKit.ImageBufferShareableMappedIOSurfaceBitmapBackend {
    /// The surface is mapped into this process.
    @cxx
    @implementation
    override func canMapBackingStore() -> Bool {
        true
    }

    /// Not applicable for LayerBacking: a debug build stops, a release build returns null.
    @cxx
    @implementation
    override func copyNativeImage() -> WebCore.RefPtrNativeImage {
        #if ASSERT_ENABLED
        preconditionFailure("Not applicable for LayerBacking")
        #else
        return WebCore.RefPtrNativeImage()
        #endif
    }

    /// Not applicable for LayerBacking: a debug build stops, a release build returns null.
    @cxx
    @implementation
    override func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        #if ASSERT_ENABLED
        preconditionFailure("Not applicable for LayerBacking")
        #else
        return WebCore.RefPtrNativeImage()
        #endif
    }

    /// Not applicable for LayerBacking: a debug build stops, a release build returns null.
    @cxx
    @implementation
    override func sinkIntoNativeImage() -> WebCore.RefPtrNativeImage {
        #if ASSERT_ENABLED
        preconditionFailure("Not applicable for LayerBacking")
        #else
        return WebCore.RefPtrNativeImage()
        #endif
    }

    /// Makes the surface volatile, unless it is in use: false if it is.
    @cxx
    @implementation
    override func setVolatile() -> Bool {
        makeCoreVolatile()
    }

    /// Makes the surface non-volatile, and clears it if the system emptied it.
    @cxx
    @implementation
    override func setNonVolatile() -> WebCore.SetNonVolatileResult {
        makeCoreNonVolatile()
    }

    /// The volatility the backend last set or was told.
    @cxx
    @implementation
    override func volatilityState() -> WebCore.VolatilityState {
        coreVolatility
    }

    /// Records the volatility the surface is in.
    @cxx
    @implementation
    override func setVolatilityState(_ volatilityState: WebCore.VolatilityState) {
        recordCoreVolatility(volatilityState)
    }
}

#endif // HAVE_IOSURFACE

#endif // ENABLE_GPU_PROCESS
