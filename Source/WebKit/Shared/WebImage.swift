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

// The members of WebImage that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

import WebCore_Private
import WebKit_Internal

extension WebKit.WebImage {
    /// The size of the stored image buffer's backend, or an empty size without a buffer.
    @cxx
    @implementation
    public func size() -> WebCore.IntSize {
        guard let buffer = storedBuffer().get() else {
            return WebCore.IntSize()
        }
        return buffer.backendSize()
    }

    /// The stored buffer's native image: a copy or a reference to the buffer's own, or null without a buffer.
    @cxx
    @implementation
    public func copyNativeImage(_ copyBehavior: WebCore.BackingStoreCopy) -> WebCore.RefPtrNativeImage {
        guard let buffer = storedBuffer().get() else {
            return WebCore.RefPtrNativeImage()
        }
        if copyBehavior == WebCore.CopyBackingStore {
            return buffer.copyNativeImage()
        }
        return buffer.createNativeImageReference()
    }

    /// Makes an image that no client makes the buffer of.
    ///
    /// A shareable-bitmap buffer if the options ask for a shareable image, else an unaccelerated one. An image with no buffer
    /// if the buffer cannot be made.
    @cxx
    @implementation
    static func createWithoutClient(
        _ size: WebCore.FloatSize,
        _ options: WebKit.ImageOptions,
        _ colorSpace: WebCore.ColorSpace,
        _ format: WebCore.PixelFormat
    ) -> WebKit.RefWebImage {
        if options.contains(.Shareable) {
            return createWithBuffer(createShareableBuffer(size, colorSpace, format))
        }
        return createWithBuffer(WebCore.ImageBuffer.create(size, .Unaccelerated, .Snapshot, 1, colorSpace, format, nil))
    }

    /// Makes an image from the buffer's parameters and handle, with no buffer if the handle cannot be mapped.
    @cxx
    @implementation
    static func create(_ parametersAndHandle: WebKit.WebImage.ParametersAndHandleArgument) -> WebKit.RefWebImage {
        createWithBuffer(createHandleBuffer(parametersAndHandle))
    }

    /// The buffer's parameters, or nothing for an image with no buffer.
    @cxx
    @implementation
    public func parameters() -> WebKit.WebImage.OptionalImageBufferParameters {
        guard !isEmpty() else {
            return WebKit.WebImage.OptionalImageBufferParameters()
        }
        return WebKit.WebImage.OptionalImageBufferParameters(storedParameters())
    }

    /// The bitmap of the buffer's backend, or nothing when the backend shares none.
    @cxx
    @implementation
    public func bitmap() -> WebCore.RefPtrShareableBitmap {
        guard let buffer = storedBuffer().get() else {
            return WebCore.RefPtrShareableBitmap()
        }
        buffer.flushDrawingContext()
        return WebKit.WebImage.bitmapOfBuffer(buffer)
    }

    /// The buffer's backend handle, or nothing when its backend cannot share one.
    @cxx
    @implementation
    public func createImageBufferBackendHandle(_ protection: WebCore.SharedMemory.Protection) -> WebKit.OptionalImageBufferBackendHandle {
        guard let buffer = storedBuffer().get() else {
            return WebKit.OptionalImageBufferBackendHandle()
        }
        buffer.flushDrawingContext()
        return WebKit.WebImage.backendHandleOfBuffer(buffer, protection)
    }

    /// The buffer's bitmap handle, or nothing when its backend does not share one.
    @cxx
    @implementation
    public func createHandle(_ protection: WebCore.SharedMemory.Protection) -> WebKit.WebImage.OptionalShareableBitmapHandle {
        WebKit.WebImage.shareableHandleOf(consuming: createImageBufferBackendHandle(protection))
    }

    /// The buffer's parameters with its handle, or nothing when the image has no handle.
    @cxx
    @implementation
    public func parametersAndHandle() -> WebKit.WebImage.OptionalParametersAndHandle {
        guard !isEmpty() else {
            return WebKit.WebImage.OptionalParametersAndHandle()
        }
        return WebKit.WebImage.pairParametersAndHandle(storedParameters(), consuming: createHandle(.ReadWrite))
    }
}
