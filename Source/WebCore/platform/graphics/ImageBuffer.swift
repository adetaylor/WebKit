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

import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.Color
import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.FEImageParameters
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.FreeformGradient
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.ImageBufferBackend
import WebCore_Private.Core.ImageBufferParameters
import WebCore_Private.Core.IntRect
import WebCore_Private.Core.IntSize
import WebCore_Private.Core.Path
import WebCore_Private.Core.PixelBufferFormat
import WebCore_Private.Core.PixelBufferSwiftBridge
import WebCore_Private.Core.PixelFormat
import WebCore_Private.Core.RenderingMode

// The limits of the size of an ImageBuffer created for a filter, masker or clipper.
private let maxClampedLength: Float = 4096
private let maxClampedArea: Float = maxClampedLength * maxClampedLength
// A side longer than a GPU texture can be only tiles or falls back to an unaccelerated buffer, and no destination
// shows that many pixels of one. A long, thin strip, such as a generated image tiled along a very wide box, stays
// under the area limit without this.
private let maxClampedDimension: Float = 16384

// The size functions of ImageBuffer that take no buffer: they are plain arithmetic on the sizes.
extension WebCore.ImageBuffer {
    /// ImageBuffer::sizeNeedsClamping(const FloatSize&): whether the size's area or its longest side is over its limit.
    @cxx
    @implementation
    public static func sizeNeedsClamping(_ size: WebCore.FloatSize) -> Bool {
        if size.isEmpty() {
            return false
        }
        return size.height().rounded(.down) * size.width().rounded(.down) > maxClampedArea
            || max(size.width(), size.height()).rounded(.down) > maxClampedDimension
    }

    /// ImageBuffer::sizeNeedsClamping(FloatSize, FloatSize): none if the size scaled by the scale fits the limits;
    /// otherwise the scale reduced so that the size scaled by it does.
    @cxx
    @implementation
    public static func sizeNeedsClamping(
        _ size: WebCore.FloatSize,
        _ scale: WebCore.FloatSize
    ) -> WebCore.OptionalFloatSize {
        let scaledSize = WebCore.FloatSize(size.width() * scale.width(), size.height() * scale.height())
        if !sizeNeedsClamping(scaledSize) {
            return WebCore.OptionalFloatSize()
        }

        // The scaled size's area or longest side is over its limit: scale uniformly to fit both, except that a side is
        // never shrunk below a pixel, which would lose a thin strip entirely.
        let areaScale = (maxClampedArea / (scaledSize.width() * scaledSize.height())).squareRoot()
        let dimensionScale = maxClampedDimension / max(scaledSize.width(), scaledSize.height())
        let uniformScale = min(areaScale, dimensionScale, 1)
        let clampingScale = WebCore.FloatSize(
            scale.width() * max(uniformScale, min(1 / scaledSize.width(), 1)),
            scale.height() * max(uniformScale, min(1 / scaledSize.height(), 1))
        )
        #if ASSERT_ENABLED
        precondition(sizeNeedsClamping(size, clampingScale).value == nil)
        #endif
        return WebCore.OptionalFloatSize(clampingScale)
    }

    /// ImageBuffer::clampedSize(const FloatSize&): the size shrunk to the length limit on each side.
    @cxx
    @implementation
    public static func clampedSize(_ size: WebCore.FloatSize) -> WebCore.FloatSize {
        WebCore.FloatSize(min(size.width(), maxClampedLength), min(size.height(), maxClampedLength))
    }

    /// ImageBuffer::clampedSize(FloatSize, FloatSize): the size shrunk to the length limit on each side, and the scale
    /// from the size to it; the size and the scale as they are for an empty size.
    @cxx
    @implementation
    public static func clampedSize(_ size: WebCore.FloatSize, _ scale: WebCore.FloatSize) -> WebCore.FloatSizePair {
        if size.isEmpty() {
            return WebCore.FloatSizePair(first: size, second: scale)
        }

        let clamped = clampedSize(size)
        let clampingScale = WebCore.FloatSize(clamped.width() / size.width(), clamped.height() / size.height())
        #if ASSERT_ENABLED
        precondition(!sizeNeedsClamping(clamped))
        precondition(sizeNeedsClamping(size, clampingScale).value == nil)
        #endif
        return WebCore.FloatSizePair(first: clamped, second: clampingScale)
    }

    /// ImageBuffer::clampedRect(): the rect at its location with its size clamped.
    @cxx
    @implementation
    public static func clampedRect(_ rect: WebCore.FloatRect) -> WebCore.FloatRect {
        WebCore.FloatRect(rect.location(), clampedSize(rect.size()))
    }

    /// ImageBuffer::calculateBackendSize(): the backend size of a buffer of this logical size and scale.
    @cxx
    @implementation
    public static func calculateBackendSize(_ logicalSize: WebCore.FloatSize, _ resolutionScale: Float) -> WebCore.IntSize {
        scaledBackendSize(logicalSize, resolutionScale)
    }

    /// ImageBuffer::supportedPixelBufferFormats(): the formats getPixelBuffer() and putPixelBuffer() take.
    @cxx
    @implementation
    public static func supportedPixelBufferFormats(_ pixelFormat: WebCore.PixelFormat) -> Bool {
        switch pixelFormat {
        case .RGBA8, .BGRA8:
            return true
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        case .RGBA16F:
            return true
        #endif
        #if ENABLE_PIXEL_FORMAT_RGBA16
        case .RGBA16:
            return true
        #endif
        default:
            return false
        }
    }
}

// The answers of a buffer in this process, which RemoteImageBufferProxy overrides.
extension WebCore.ImageBuffer {
    /// Flushes the drawing context, and returns true.
    ///
    /// This function is only really useful for the remote subclass.
    @cxx
    @implementation
    public func flushDrawingContextAsync() -> Bool {
        self.flushDrawingContext()
        return true
    }

    /// Whether the buffer is a RemoteImageBufferProxy: false for a buffer in this process.
    @cxx
    @implementation
    public func isRemoteImageBufferProxy() -> Bool {
        false
    }
}

// The members of ImageBuffer that pass on to its backend, and answer a constant when it has none. Swift holds the backend
// through its checked-pointer counters for the call.
extension WebCore.ImageBuffer {
    /// Flushes the backend's context, if there is a backend.
    @cxx
    @implementation
    public func flushDrawingContext() {
        backend()?.flushContext()
    }

    /// Submits the backend's drawing commands, if there is a backend.
    @cxx
    @implementation
    public func submitDrawingCommands() {
        backend()?.submitDrawingCommands()
    }

    /// Prepares the backend for display, if there is a backend.
    @cxx
    @implementation
    public func prepareForDisplay() {
        backend()?.prepareForDisplay()
    }

    /// The size in pixels of this buffer.
    @cxx
    @implementation
    public func backendSize() -> WebCore.IntSize {
        scaledBackendSize(logicalSize(), resolutionScale())
    }

    /// The rendering mode of the backend, or none for a buffer with no backend or a null one.
    @cxx
    @implementation
    public func getEffectiveRenderingModeForTesting() -> WebCore.OptionalRenderingMode {
        guard let backend = backend(), !backend.isNullImageBufferBackend() else {
            return WebCore.OptionalRenderingMode()
        }
        return WebCore.OptionalRenderingMode(backend.renderingMode())
    }

    /// A copy of the backend's image, or none for a buffer with no backend.
    @cxx
    @implementation
    public func copyNativeImage() -> WebCore.RefPtrNativeImage {
        guard let backend = backend() else {
            return WebCore.RefPtrNativeImage()
        }
        return backend.copyNativeImage()
    }

    /// A reference to the backend's back buffer, or none for a buffer with no backend.
    @cxx
    @implementation
    public func createNativeImageReference() -> WebCore.RefPtrNativeImage {
        guard let backend = backend() else {
            return WebCore.RefPtrNativeImage()
        }
        return backend.createNativeImageReference()
    }

    /// Whether the backend is in use; a buffer with no backend is not.
    @cxx
    @implementation
    public func isInUse() -> Bool {
        backend()?.isInUse() ?? false
    }

    /// Whether the backend has a graphics context; a buffer with no backend has none.
    @cxx
    @implementation
    public func hasGraphicsContext() -> Bool {
        backend()?.hasGraphicsContext() ?? false
    }

    /// Makes the backend's memory volatile; a buffer with no backend claims it succeeded.
    @cxx
    @implementation
    public func setVolatile() -> Bool {
        backend()?.setVolatile() ?? true
    }

    /// Makes the backend's memory non-volatile, and answers whether it kept its contents: a buffer with no backend kept
    /// them, and one setVolatileAndPurgeForTesting() purged did not, once.
    @cxx
    @implementation
    public func setNonVolatile() -> WebCore.SetNonVolatileResult {
        let result = backend()?.setNonVolatile() ?? .Valid
        return takeForcedPurgeForTesting() ? .Empty : result
    }

    /// The backend's volatility state; a buffer with no backend is non-volatile.
    @cxx
    @implementation
    public func volatilityState() -> WebCore.VolatilityState {
        guard let backend = backend() else {
            return .NonVolatile
        }
        return backend.volatilityState()
    }

    /// Sets the backend's volatility state, if there is a backend.
    @cxx
    @implementation
    public func setVolatilityState(_ volatilityState: WebCore.VolatilityState) {
        backend()?.setVolatilityState(volatilityState)
    }

    /// The backend's layer contents display delegate, or none for a buffer with no backend.
    @cxx
    @implementation
    public func layerContentsDisplayDelegate() -> WebCore.RefPtrGraphicsLayerContentsDisplayDelegate {
        guard let backend = backend() else {
            return WebCore.RefPtrGraphicsLayerContentsDisplayDelegate()
        }
        return backend.layerContentsDisplayDelegate()
    }

    /// Moves the backend to a new creation context, if there is a backend.
    @cxx
    @implementation
    public func transferToNewContext(_ context: WebCore.ImageBufferCreationContext) {
        backend()?.transferToNewContext(context)
    }

    /// Releases the backend's layer contents display delegate, if there is a backend.
    @cxx
    @implementation
    public func releaseLayerContentsDisplayDelegate() {
        backend()?.releaseLayerContentsDisplayDelegate()
    }

    /// Converts the backend's image to a luminance mask, if there is a backend.
    @cxx
    @implementation
    public func convertToLuminanceMask() {
        backend()?.convertToLuminanceMask()
    }

    /// Transforms the backend's image to the color space, and records it as the buffer's; a buffer with no backend keeps
    /// its own.
    @cxx
    @implementation
    public func transformToColorSpace(_ newColorSpace: WebCore.ColorSpace) {
        guard let backend = backend() else {
            return
        }
        backend.transformToColorSpace(newColorSpace)
        setParametersColorSpace(newColorSpace)
    }
}

// A copy of a buffer.
extension WebCore.ImageBuffer {
    /// A buffer of the same logical size, resolution scale, color space and pixel format, in the rendering mode this
    /// buffer's context gives it, with this buffer drawn into it; none if the copy cannot be created.
    ///
    /// The copy is never this buffer itself: the C++ took a reference to the buffer before asking whether it had only one,
    /// so the answer was always no and the buffer was drawn, not moved from.
    @cxx
    @implementation
    public func clone() -> WebCore.RefPtrImageBuffer {
        let sourceDrawing = WebCore.ImageBufferDrawing(self)
        let copyBuffer = sourceDrawing.context().createImageBuffer(logicalSize(), resolutionScale(), colorSpace(), pixelFormat())
        guard let copy = copyBuffer.get() else {
            return WebCore.RefPtrImageBuffer()
        }
        let copyDrawing = WebCore.ImageBufferDrawing(copy)
        copyDrawing.context().drawImageBuffer(self, WebCore.FloatPoint(), WebCore.GraphicsContextSwiftBridge.rasterOptions(.Copy))
        return copyBuffer
    }
}

// The size in pixels of a buffer for this logical size and scale: each side rounded up, or an empty size if that is
// empty or does not fit an `Int32`. Shared by ImageBuffer::calculateBackendSize() and the free function.
private func scaledBackendSize(_ logicalSize: WebCore.FloatSize, _ resolutionScale: Float) -> WebCore.IntSize {
    let scaledSize = WebCore.FloatSize(
        (resolutionScale * logicalSize.width()).rounded(.up),
        (resolutionScale * logicalSize.height()).rounded(.up)
    )
    // A NaN side is not empty but is not expressible either. Each side is then a whole number inside Int32's range.
    if scaledSize.isEmpty() || !scaledSize.isExpressibleAsIntSize() {
        return WebCore.IntSize()
    }
    return WebCore.IntSize(Int32(scaledSize.width()), Int32(scaledSize.height()))
}

// The global enclosingIntRect(FloatRect), which WebCore.enclosingIntRect(CGRect) hides inside an extension of WebCore.
private func enclosingIntRectOfFloatRect(_ rect: WebCore.FloatRect) -> WebCore.IntRect {
    enclosingIntRect(rect)
}

extension WebCore {
    /// calculateImageBufferBackendSize(): the size in pixels of a buffer for this logical size and scale.
    @cxx
    @implementation
    public static func calculateImageBufferBackendSize(
        _ logicalSize: WebCore.FloatSize,
        _ resolutionScale: Swift.Float
    ) -> WebCore.IntSize {
        scaledBackendSize(logicalSize, resolutionScale)
    }
}

// MARK: Scaled image buffers of a context

// The scale that shrinks a buffer of this size to the limits, or one if it fits them.
private func clampingScaleForImageBufferSize(_ size: WebCore.FloatSize) -> WebCore.FloatSize {
    let unit = WebCore.FloatSize(1, 1)
    return WebCore.ImageBuffer.sizeNeedsClamping(size, unit).value ?? unit
}

extension WebCore {
    /// How GraphicsContext::createScaledImageBuffer(const FloatSize&, ...) makes its buffer: of the size enlarged by the scale,
    /// shrunk to the limits, with a context that maps the size onto it; empty if the enlarged size is.
    @cxx
    @implementation
    public static func scaledImageBufferLayout(
        _ size: WebCore.FloatSize,
        _ scale: WebCore.FloatSize
    ) -> WebCore.ScaledImageBufferLayout {
        var layout = WebCore.ScaledImageBufferLayout()
        // Enlarge the buffer size if the context's transform is scaling it so we need a higher resolution than one pixel per
        // unit.
        let expandedScaledSize = WebCore.expandedIntSize(size.scaled(scale.width(), scale.height()))
        if expandedScaledSize.isEmpty() {
            return layout
        }

        let bufferSize = WebCore.FloatSize(expandedScaledSize)
        let clampingScale = clampingScaleForImageBufferSize(bufferSize)
        layout.isEmpty = false
        layout.bufferSize = bufferSize.scaled(clampingScale.width(), clampingScale.height())
        layout.clampingScale = clampingScale
        // 'expandedScaledSize' is mapped to 'size'. So use 'expandedScaledSize / size' not 'scale' because they are not
        // necessarily equal.
        layout.contentScale = WebCore.FloatSize(bufferSize.width() / size.width(), bufferSize.height() / size.height())
        return layout
    }

    /// GraphicsContext::createScaledImageBuffer(const FloatRect&, ...): the same for a rect, enlarged by the scale to whole
    /// pixels, whose context maps the rect onto it.
    @cxx
    @implementation
    public static func scaledImageBufferLayout(
        _ rect: WebCore.FloatRect,
        _ scale: WebCore.FloatSize
    ) -> WebCore.ScaledImageBufferLayout {
        var layout = WebCore.ScaledImageBufferLayout()
        var scaledRect = rect
        scaledRect.scale(scale.width(), scale.height())
        let expandedScaledRect = enclosingIntRectOfFloatRect(scaledRect)
        if expandedScaledRect.isEmpty() {
            return layout
        }

        let bufferSize = WebCore.FloatSize(expandedScaledRect.size())
        let clampingScale = clampingScaleForImageBufferSize(bufferSize)
        layout.isEmpty = false
        layout.bufferSize = bufferSize.scaled(clampingScale.width(), clampingScale.height())
        layout.clampingScale = clampingScale
        // 'rect' is mapped to a rectangle inside expandedScaledRect.
        let location = expandedScaledRect.location()
        layout.translates = true
        layout.translation = WebCore.FloatSize(Swift.Float(0 &- location.x()), Swift.Float(0 &- location.y()))
        // The size of this rectangle is not necessarily equal to expandedScaledRect.size(). So use 'scale' not
        // 'expandedScaledRect.size() / rect.size()'.
        layout.contentScale = scale
        return layout
    }

    /// Maps the layout's size or rect onto a buffer made for it.
    @cxx
    @implementation
    public static func applyScaledImageBufferLayout(
        _ imageBuffer: WebCore.ImageBuffer,
        _ layout: WebCore.ScaledImageBufferLayout
    ) {
        let context = WebCore.ImageBufferDrawing(imageBuffer).context()
        context.scale(layout.clampingScale)
        if layout.translates {
            context.translate(layout.translation)
        }
        context.scale(layout.contentScale)
    }
}

extension WebCore {
    /// The color space a freeform gradient is drawn in, in a context of the color space: the context's own if it can be
    /// output and is RGB, and the fallback otherwise.
    @cxx
    @implementation
    public static func freeformGradientImageColorSpace(_ contextColorSpace: WebCore.ColorSpace) -> WebCore.ColorSpace {
        if contextColorSpace.supportsOutput() && contextColorSpace.usesRGBColorModel() {
            return contextColorSpace
        }
        return WebCore.freeformGradientFallbackColorSpace()
    }

    /// The format a freeform gradient is rendered in, for a destination of the color space: 16-bit float where the color
    /// space has an extended range, and 8-bit otherwise.
    @cxx
    @implementation
    public static func freeformGradientRenderingFormat(_ colorSpace: WebCore.ColorSpace) -> WebCore.PixelBufferFormat {
        if Optional(fromCxx: WebCore.FreeformGradient.renderingColorSpace(colorSpace)) == nil {
            #if ENABLE_PIXEL_FORMAT_RGBA16F && ENABLE_DESTINATION_COLOR_SPACE_EXTENDED_SRGB
            return WebCore.PixelBufferFormat(
                alphaFormat: .Premultiplied,
                pixelFormat: .RGBA16F,
                colorSpace: WebCore.freeformGradientFallbackColorSpace()
            )
            #else
            return WebCore.PixelBufferFormat(
                alphaFormat: .Premultiplied,
                pixelFormat: .RGBA8,
                colorSpace: WebCore.freeformGradientFallbackColorSpace()
            )
            #endif
        }
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        if colorSpace.usesExtendedRange() {
            return WebCore.PixelBufferFormat(alphaFormat: .Premultiplied, pixelFormat: .RGBA16F, colorSpace: colorSpace)
        }
        #endif
        return WebCore.PixelBufferFormat(alphaFormat: .Premultiplied, pixelFormat: .RGBA8, colorSpace: colorSpace)
    }

    /// The pixel format of the image buffer a freeform gradient is drawn into, for the color space.
    @cxx
    @implementation
    public static func freeformGradientImageBufferPixelFormat(_ colorSpace: WebCore.ColorSpace) -> WebCore.PixelFormat {
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        if colorSpace.usesExtendedRange() {
            return .RGBA16F
        }
        #endif
        return .BGRA8
    }
}

#endif // ENABLE_WEBCORE_SWIFT
