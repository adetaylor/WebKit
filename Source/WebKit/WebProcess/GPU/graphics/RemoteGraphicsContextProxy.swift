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

// What RemoteGraphicsContextProxy's members do with the rendering backend. The context is not a type Swift imports, so
// each takes the backend and what else it reads of the context as parameters, and the C++ member forwards to it.

#if ENABLE_GPU_PROCESS

import WebKit_Internal

/// The backend a context records its resources through.
///
/// Absent only once the backend is discarded, which a debug build asserts.
private func recordingBackend(_ backend: WebKit.RefPtrContextRenderingBackend) -> WebKit.RemoteRenderingBackendProxy? {
    let result = backend.get()
    #if ASSERT_ENABLED
    precondition(result != nil)
    #endif
    return result
}

extension WebKit {
    @cxx
    @implementation
    static func didBecomeUnresponsiveOf(_ backend: WebKit.RefPtrContextRenderingBackend) {
        backend.get()?.didBecomeUnresponsive()
    }

    /// Records a NativeImage's use.
    ///
    /// An image with headroom is recorded in `headroomColorSpace`, which the context
    /// chooses for its backing; any other in its own.
    @cxx
    @implementation
    static func recordNativeImageUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ image: borrowing WebCore.NativeImage,
        _ headroomColorSpace: WebCore.ColorSpace
    ) -> Bool {
        guard let renderingBackend = recordingBackend(backend) else {
            return false
        }
        let colorSpace = image.headroom().headroom > 1 ? headroomColorSpace : image.colorSpace()
        return renderingBackend.resourceCacheForSwift().recordNativeImageUse(image, colorSpace)
    }

    /// Records the use of the fallback image of a PDF page, whose identifier the page is sent with.
    ///
    /// Absent when there is no image or its use could not be recorded, in which case the page is sent without one.
    ///
    /// The image is a copy of the caller's reference, which the caller keeps until after the page is sent: the last
    /// reference to a NativeImage sends ReleaseNativeImage, which must not reach the GPU process before the page does.
    @cxx
    @implementation
    static func recordFallbackImageUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ image: WebCore.RefPtrNativeImage,
        _ headroomColorSpace: WebCore.ColorSpace
    ) -> WebKit.RenderingResourceIdentifierOrNone {
        let absent = WebKit.RenderingResourceIdentifierOrNone(identifier: .init(1), hasValue: false)
        guard let fallbackImage = image.get() else {
            return absent
        }
        guard recordNativeImageUseOf(backend, fallbackImage, headroomColorSpace) else {
            return absent
        }
        let identifier = fallbackImage.renderingResourceIdentifier()
        return WebKit.RenderingResourceIdentifierOrNone(identifier: identifier, hasValue: true)
    }

    /// Records an ImageBuffer's use.
    ///
    /// False if the backend has no such buffer; otherwise the buffer's line strokes
    /// still buffered are sent first, since this draw consumes its contents.
    @cxx
    @implementation
    static func recordImageBufferUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ imageBuffer: WebCore.ImageBuffer
    ) -> Bool {
        guard
            let renderingBackend = recordingBackend(backend),
            let cachedImageBuffer = renderingBackend.cachedImageBuffer(imageBuffer).get()
        else {
            return false
        }
        cachedImageBuffer.sendPendingDrawsIfNecessary()
        return true
    }

    @cxx
    @implementation
    static func recordSourceImageUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ image: WebCore.SourceImage,
        _ headroomColorSpace: WebCore.ColorSpace
    ) -> Bool {
        if let imageBuffer = image.imageBufferIfExists() {
            return recordImageBufferUseOf(backend, imageBuffer)
        }
        if let nativeImage = image.nativeImageIfExists() {
            return recordNativeImageUseOf(backend, nativeImage, headroomColorSpace)
        }
        return true
    }

    @cxx
    @implementation
    static func recordGradientUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ gradient: borrowing WebCore.Gradient
    ) -> WebKit.GradientIdentifierOrNone {
        // RemoteCGRenderer takes every gradient from the resource cache, and RemoteGraphicsContext a transient one inline.
        #if !ENABLE_GPU_PROCESS_CG_RENDERER_SWIFT
        if gradient.isTransient() {
            return WebKit.GradientIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        #endif
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.GradientIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        return WebKit.GradientIdentifierOrNone(
            identifier: renderingBackend.resourceCacheForSwift().recordGradientUse(gradient),
            hasValue: true
        )
    }

    @cxx
    @implementation
    static func recordFreeformGradientUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ gradient: WebCore.FreeformGradient
    ) -> WebKit.FreeformGradientIdentifierOrNone {
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.FreeformGradientIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        return WebKit.FreeformGradientIdentifierOrNone(
            identifier: renderingBackend.resourceCacheForSwift().recordFreeformGradientUse(gradient),
            hasValue: true
        )
    }

    @cxx
    @implementation
    static func recordMeshGradientUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ gradient: WebCore.MeshGradient
    ) -> WebKit.MeshGradientIdentifierOrNone {
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.MeshGradientIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        return WebKit.MeshGradientIdentifierOrNone(
            identifier: renderingBackend.resourceCacheForSwift().recordMeshGradientUse(gradient),
            hasValue: true
        )
    }

    @cxx
    @implementation
    static func recordPathImplUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ path: borrowing WebCore.PathImpl
    ) -> WebKit.PathImplIdentifierOrNone {
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.PathImplIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        return WebKit.PathImplIdentifierOrNone(
            identifier: renderingBackend.resourceCacheForSwift().recordPathImplUse(path),
            hasValue: true
        )
    }

    @cxx
    @implementation
    static func recordFilterUseOf(_ backend: WebKit.RefPtrContextRenderingBackend, _ filter: WebCore.Filter) -> Bool {
        guard let renderingBackend = recordingBackend(backend) else {
            return false
        }
        renderingBackend.resourceCacheForSwift().recordFilterUse(filter)
        return true
    }

    @cxx
    @implementation
    static func recordFontUseOf(_ backend: WebKit.RefPtrContextRenderingBackend, _ font: WebKit.RefFontBase) -> Bool {
        guard let renderingBackend = recordingBackend(backend) else {
            return false
        }
        renderingBackend.resourceCacheForSwift().recordFontUse(font)
        return true
    }

    @cxx
    @implementation
    static func recordDisplayListUseOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ displayList: borrowing WebCore.DisplayList.DisplayList
    ) -> WebKit.DisplayListIdentifierOrNone {
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.DisplayListIdentifierOrNone(identifier: .init(1), hasValue: false)
        }
        return WebKit.DisplayListIdentifierOrNone(
            identifier: renderingBackend.resourceCacheForSwift().recordDisplayListUse(displayList),
            hasValue: true
        )
    }

    /// Makes an image buffer on the backend, for no purpose in particular.
    ///
    /// Null without a backend.
    @cxx
    @implementation
    static func createContextImageBufferOf(
        _ backend: WebKit.RefPtrContextRenderingBackend,
        _ size: WebCore.FloatSize,
        _ renderingMode: WebCore.RenderingMode,
        _ resolutionScale: Float,
        _ colorSpace: WebCore.ColorSpace,
        _ pixelFormat: WebCore.ImageBufferFormat
    ) -> WebKit.RefPtrRemoteImageBufferProxy {
        guard let renderingBackend = recordingBackend(backend) else {
            return WebKit.RefPtrRemoteImageBufferProxy()
        }
        return renderingBackend.createImageBuffer(size, renderingMode, .Unspecified, resolutionScale, colorSpace, pixelFormat)
    }
}

#endif // ENABLE_GPU_PROCESS
