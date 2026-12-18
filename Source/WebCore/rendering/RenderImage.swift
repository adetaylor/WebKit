// Copyright (C) 1999 Lars Knoll (knoll@kde.org)
//           (C) 1999 Antti Koivisto (koivisto@kde.org)
//           (C) 2000 Dirk Mueller (mueller@kde.org)
//           (C) 2006 Allan Sandfeld Jensen (kde@carewolf.com)
//           (C) 2006 Samuel Weinig (sam.weinig@gmail.com)
// Copyright (C) 2003-2025 Apple Inc. All rights reserved.
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) Research In Motion Limited 2011-2012. All rights reserved.
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.

internal import WebCore_Private

// If we'll be displaying either alt text or an image, add some padding.
private let paddingWidth: UInt16 = 4
private let paddingHeight: UInt16 = 4

extension WebCore.RenderImage {
    /// C++ `RenderImage::willBeDestroyed` implementation.
    @cxx
    @implementation
    public override func willBeDestroyed() {
        unregisterImageForSmartImageResizer()
        imageResourceWillBeDestroyed()
        renderReplacedWillBeDestroyed()
    }

    /// C++ `RenderImage::imageSizeForError` implementation.
    @cxx
    @implementation
    public func imageSizeForError(_ newImage: WebCore.CachedImage?) -> WebCore.IntSize {
        guard let newImage else {
            return WebCore.IntSize()
        }
        var imageSize = WebCore.FloatSize()
        if newImage.willPaintBrokenImage() {
            let brokenImageAndImageScaleFactor = WebCore.CachedImage.brokenImage(document().deviceScaleFactor())
            if let brokenImage = brokenImageAndImageScaleFactor.first.get() {
                imageSize = brokenImage.size()
            }
            imageSize.scale(1 / brokenImageAndImageScaleFactor.second)
        } else if newImage.hasImage(), let image = newImage.image() {
            let naturalDimensions = image.naturalDimensions(imageOrientation())
            if let width = naturalDimensions.width.value, let height = naturalDimensions.height.value {
                imageSize = WebCore.FloatSize(width, height)
            }
        }

        // imageSize() returns 0 for the error image. We need the true size of the
        // error image, so we have to get it by grabbing image() directly.
        let usedZoom = self[.Style].usedZoom()
        return WebCore.IntSize(
            truncatedSaturatingToInt32(Float(paddingWidth) + imageSize.width() * usedZoom),
            truncatedSaturatingToInt32(Float(paddingHeight) + imageSize.height() * usedZoom)
        )
    }

    // Sets the image height and width to fit the alt text.  Returns true if the
    // image size changed.
    /// C++ `RenderImage::setImageSizeForAltText` implementation.
    @cxx
    @implementation
    public func setImageSizeForAltText(_ newImage: WebCore.CachedImage?) -> WebCore.ImageSizeChangeType {
        var imageSize = WebCore.IntSize()
        // An img that represents nothing is a replaced element with natural dimensions of 0.
        // https://html.spec.whatwg.org/multipage/rendering.html#images-3
        if !imageRepresentsNothing() {
            if let newImage, newImage.image() != nil {
                imageSize = imageSizeForError(newImage)
            } else if !altText().isEmpty() || newImage != nil {
                // If we'll be displaying either text or an image, add a little padding.
                imageSize = WebCore.IntSize(Int32(paddingWidth), Int32(paddingHeight))
            }
        }

        // we have an alt and the user meant it (its not a text we invented)
        let alt = altText()
        if !alt.isEmpty() {
            imageSize = imageSize.expandedTo(altTextPaddedSize(alt))
        }

        if WebCore.LayoutSize(imageSize) == intrinsicSize() {
            return WebCore.ImageSizeChangeNone
        }

        renderReplacedSetIntrinsicSize(WebCore.LayoutSize(imageSize))
        return WebCore.ImageSizeChangeForAltText
    }

    /// C++ `RenderImage::updateForStyleChange` implementation.
    @cxx
    @implementation
    public func updateForStyleChange() {
        if !m_needsToSetSizeForAltText {
            return
        }
        if !altText().isEmpty() && setImageSizeForAltText(cachedImage()) != WebCore.ImageSizeChangeNone {
            repaintOrMarkForLayout(WebCore.ImageSizeChangeForAltText, .init())
        }
        m_needsToSetSizeForAltText = false
    }

    /// C++ `RenderImage::imageRepresentsNothing` implementation.
    @cxx
    @implementation
    public func imageRepresentsNothing() -> Bool {
        // Only an img can represent nothing. The alt attribute carries no meaning on the arbitrary
        // elements that CSS `content` can replace with an image, and images with no associated
        // element do not fall under the category of unwanted content.
        if !htmlImageElementHasAltAttribute() {
            return false
        }
        if !imageResourceErrorOccurred() || !altText().isEmpty() {
            return false
        }
        return document().inNoQuirksMode() || (stylePreferredSize(true, true).isAuto() && stylePreferredSize(true, false).isAuto())
    }

    /// C++ `RenderImage::updateForImageChange` implementation.
    @cxx
    @implementation
    public func updateForImageChange(_ isStyleImage: Bool, _ rect: WebCore.RenderImage.OptionalIntRect) {
        if imageRepresentsNothing() {
            // Image might need resizing when we are at the final state.
            setNeedsLayout()
        }

        if !isStyleImage {
            return
        }

        let paintedSize =
            imageResourceHasDecodedImage()
            ? WebCore.ReplacedElementIntrinsicSizing(1).resolve(imageResourceNaturalDimensions()).size()
            : WebCore.FloatSize()
        renderBoxIncrementVisuallyNonEmptyPixelCountIfNeeded(WebCore.flooredIntSize(paintedSize))

        var imageSizeChange = WebCore.ImageSizeChangeNone

        // Set image dimensions, taking into account the size of the alt text.
        if imageResourceErrorOccurred() {
            if let element = element(), !altText().isEmpty() && document().hasPendingStyleRecalc() {
                m_needsToSetSizeForAltText = true
                element.invalidateStyle()
                return
            }
            imageSizeChange = setImageSizeForAltText(cachedImage())
        }
        repaintOrMarkForLayout(imageSizeChange, rect)
        deferRecomputeIsIgnoredIfNeeded()

        if let cachedImage = cachedImage(), cachedImage.currentFrameIsComplete() {
            didLoadImageForStyleable(cachedImage)
        }
    }

    /// C++ `RenderImage::updateIntrinsicSizeIfNeeded` implementation.
    @cxx
    @implementation
    public func updateIntrinsicSizeIfNeeded(_ newSize: WebCore.LayoutSize) {
        if imageResourceErrorOccurred() || cachedImage() == nil {
            return
        }
        renderReplacedSetIntrinsicSize(newSize)
    }

    /// C++ `RenderImage::imageContainerSize` implementation.
    @cxx
    @implementation
    public func imageContainerSize() -> WebCore.IntSize {
        WebCore.flooredIntSize(replacedContentRect().size())
    }

    /// C++ `RenderImage::zoomedNaturalDimensions` implementation.
    @cxx
    @implementation
    public override func zoomedNaturalDimensions() -> WebCore.NaturalDimensions {
        imageResourceNaturalDimensions().zoomed(self[.Style].usedZoom())
    }

    /// C++ `RenderImage::usedImageSize` implementation.
    @cxx
    @implementation
    public override func usedImageSize() -> WebCore.RenderImage.OptionalFloatSize {
        imageResourceUsedImageSize(WebCore.FloatSize(imageContainerSize()))
    }

    /// C++ `RenderImage::concreteObjectSizeForPainting` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForPainting() -> WebCore.ConcreteObjectSize {
        WebCore.RenderImage.concreteObjectSizeForPainting(replacedContentRect())
    }

    /// C++ `RenderImage::concreteObjectSizeForPainting` implementation.
    @cxx
    @implementation
    public static func concreteObjectSizeForPainting(_ replacedContentRect: WebCore.LayoutRect) -> WebCore.ConcreteObjectSize {
        WebCore.ConcreteObjectSize.fixed(WebCore.FloatSize(WebCore.flooredIntSize(replacedContentRect.size())))
    }

    /// C++ `RenderImage::concreteObjectSizeForInteractionRegion` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForInteractionRegion() -> WebCore.ConcreteObjectSize {
        WebCore.ConcreteObjectSize.fixed(WebCore.FloatSize(imageContainerSize()))
    }

    /// C++ `RenderImage::concreteObjectSizeForPasteboard` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForPasteboard() -> WebCore.ConcreteObjectSize {
        let maximumLength: Float = 4096

        var size = defaultConcreteObjectSize().size()
        let scale = maximumLength / size.maxDimension()
        if scale < 1 {
            size.scale(scale)
        }
        return WebCore.ConcreteObjectSize.fixed(size)
    }

    /// C++ `RenderImage::concreteObjectSizeForAccessibility` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForAccessibility() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize()
    }

    /// C++ `RenderImage::concreteObjectSizeForImageAnalysis` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForImageAnalysis() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize()
    }

    /// C++ `RenderImage::concreteObjectSizeForDragImageOriginalSizeComparison` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForDragImageOriginalSizeComparison() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize()
    }

    /// C++ `RenderImage::concreteObjectSizeForPositionInformation` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForPositionInformation() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize()
    }

    /// C++ `RenderImage::concreteObjectSizeForElementImage` implementation.
    @cxx
    @implementation
    public func concreteObjectSizeForElementImage() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize()
    }

    /// C++ `RenderImage::defaultConcreteObjectSize` implementation.
    @cxx
    @implementation
    public func defaultConcreteObjectSize() -> WebCore.ConcreteObjectSize {
        defaultConcreteObjectSize(imageResourceNaturalDimensions())
    }

    /// C++ `RenderImage::defaultConcreteObjectSize` implementation.
    @cxx
    @implementation
    public func defaultConcreteObjectSize(_ naturalDimensions: WebCore.NaturalDimensions) -> WebCore.ConcreteObjectSize {
        var containerSize = WebCore.FloatSize(imageContainerSize())
        let usedZoom = self[.Style].usedZoom()
        if usedZoom != 1 {
            containerSize.scale(1 / usedZoom)
        }
        return WebCore.DefaultSizing(.init(containerSize), 1).resolve(naturalDimensions)
    }

    /// C++ `RenderImage::repaintOrMarkForLayout` implementation.
    @cxx
    @implementation
    public func repaintOrMarkForLayout(_ imageSizeChange: WebCore.ImageSizeChangeType, _ rect: WebCore.RenderImage.OptionalIntRect) {
        let newIntrinsicSize = imageResourceIntrinsicSize(self[.Style].usedZoom())
        let oldIntrinsicSize = intrinsicSize()

        updateIntrinsicSizeIfNeeded(newIntrinsicSize)

        // In the case of generated image content using :before/:after/content, we might not be
        // in the render tree yet. In that case, we just need to update our intrinsic size.
        // layout() will be called after we are inserted in the tree which will take care of
        // what we are doing here.
        if containingBlock() == nil {
            return
        }

        let imageSourceHasChangedSize = !(oldIntrinsicSize == newIntrinsicSize) || imageSizeChange != WebCore.ImageSizeChangeNone

        if imageSourceHasChangedSize && setNeedsLayoutIfNeededAfterIntrinsicSizeChange() {
            return
        }

        if (self as WebCore.RenderObject).parent() != nil {
            var repaintRect = contentBoxRect()
            if let rect = rect.value {
                repaintRect = styleImageRepaintRect(repaintRect, rect)
            }
            // FIXME: This needs to account for filter outsets: webkit.org/b/293553.
            repaintRectangle(repaintRect)
        }

        // Tell any potential compositing layers that the image needs updating.
        contentChanged(.Image)
    }

    /// C++ `RenderImage::updateForImageFinishedLoading` implementation.
    @cxx
    @implementation
    public func updateForImageFinishedLoading(_ isStyleImage: Bool) -> Bool {
        if renderTreeBeingDestroyed() {
            return false
        }

        invalidateBackgroundObscurationStatus()

        if isStyleImage {
            // tell any potential compositing layers
            // that the image is done and they can reference it directly.
            contentChanged(.Image)
        }

        if let imageElement = htmlImageElement() {
            page().didFinishLoadingImageForElement(imageElement)
        }
        return true
    }

    /// C++ `RenderImage::intrinsicSizeChanged` implementation.
    @cxx
    @implementation
    public override func intrinsicSizeChanged() {
        if styleImageChanged() {
            return
        }
        if !renderTreeBeingDestroyed() && imageRepresentsNothing() {
            setNeedsLayout()
        }
    }

    /// C++ `RenderImage::setCurrentPixelDensity` implementation.
    @cxx
    @implementation
    public func setCurrentPixelDensity(_ density: Float) {
        if m_currentPixelDensity == density {
            return
        }

        m_currentPixelDensity = density
        self.intrinsicSizeChanged()
    }

    /// C++ `RenderImage::isShowingMissingOrImageError` implementation.
    @cxx
    @implementation
    public func isShowingMissingOrImageError() -> Bool {
        !imageResourceHasStyleImage() || imageResourceErrorOccurred()
    }

    /// C++ `RenderImage::isShowingAltText` implementation.
    @cxx
    @implementation
    public func isShowingAltText() -> Bool {
        isShowingMissingOrImageError() && !altText().isEmpty()
    }

    /// C++ `RenderImage::shouldDisplayBrokenImageIcon` implementation.
    @cxx
    @implementation
    public func shouldDisplayBrokenImageIcon() -> Bool {
        imageResourceErrorOccurred()
    }

    /// C++ `RenderImage::foregroundIsKnownToBeOpaque` implementation.
    @cxx
    @implementation
    public func foregroundIsKnownToBeOpaque(_ localRect: WebCore.LayoutRect) -> Bool {
        if cachedImage() == nil || imageResourceErrorOccurred() {
            return false
        }
        if let cachedImage = cachedImage(), !cachedImage.isLoaded() {
            return false
        }
        if !contentBoxRect().contains(localRect) {
            return false
        }
        if backgroundShowsOutsideContentBox() {
            return false
        }
        // Object-fit may leave parts of the content box empty.
        let objectFit = self[.Style].objectFit()
        if objectFit != .Fill && objectFit != .Cover {
            return false
        }

        // object-view-box's inset() can be negative, making the view box a superset of the natural
        // size, in which case the painted image is smaller than replacedContentRect() and leaves gaps.
        if !objectViewBoxIsContainedWithinNaturalSize() {
            return false
        }

        if !hasInitialObjectPosition() {
            return false
        }

        // Check for image with alpha.
        guard let cachedImage = cachedImage() else {
            return false
        }
        return cachedImage.currentFrameKnownToBeOpaque()
    }

    /// C++ `RenderImage::uncachedBackgroundIsKnownToBeObscured` implementation.
    @cxx
    @implementation
    public func uncachedBackgroundIsKnownToBeObscured(_ paintOffset: WebCore.LayoutPoint) -> Bool {
        if !hasBackground() {
            return false
        }

        guard let paintedExtent = backgroundPaintedExtent(paintOffset).value else {
            return false
        }
        return self.foregroundIsKnownToBeOpaqueInRect(paintedExtent, 0)
    }

    /// C++ `RenderImage::minimumReplacedHeight` implementation.
    @cxx
    @implementation
    public override func minimumReplacedHeight() -> WebCore.LayoutUnit {
        imageResourceErrorOccurred() ? intrinsicSize().height() : WebCore.LayoutUnit()
    }

    /// C++ `RenderImage::updateAltText` implementation.
    @cxx
    @implementation
    public func updateAltText() {
        if element() == nil {
            return
        }

        if let input = htmlInputElement() {
            m_altText = input.altText()
        } else if htmlImageElement() != nil {
            m_altText = htmlImageElementAltText()
        }

        if m_altText.isNull() {
            // We check isNull() and not isEmpty() because we don't want to override empty-string
            // alt text provided by either of the above branches.
            m_altText = WebCore.RenderImage.styleContentAltText(self)
        }
    }

    /// C++ `RenderImage::altText` implementation.
    @cxx
    @implementation
    public func altText() -> WTF.String {
        if !(self as WebCore.RenderObject).isAnonymous() {
            return m_altText
        }

        var ancestor = (self as WebCore.RenderObject).parent()
        while let current = ancestor {
            if current[.Style].pseudoElementType().value != nil {
                return WebCore.RenderImage.styleContentAltText(current)
            }
            if !(current as WebCore.RenderObject).isAnonymous() {
                break
            }
            ancestor = (current as WebCore.RenderObject).parent()
        }
        return WTF.String()
    }

    /// C++ `RenderImage::canHaveChildren` implementation.
    @cxx
    @implementation
    public override func canHaveChildren() -> Bool {
        hasShadowContent()
    }

    /// C++ `RenderImage::layoutBody` implementation; `RenderImage::layout` holds the stack check point.
    @cxx
    @implementation
    public func layoutBody() {
        smartImageResizerNeedsUpdate()

        // Recomputing overflow is required only when child content is present.
        if needsSimplifiedNormalFlowLayoutOnly() && !hasShadowContent() {
            clearNeedsLayout()
            return
        }

        let oldSize = contentBoxRect().size()
        renderReplacedLayout()

        if hasShadowContent() {
            layoutShadowContent(oldSize)
        }

        if contentBoxRect().size().width() == oldSize.width() {
            return
        }

        // https://html.spec.whatwg.org/multipage/images.html#relevant-mutations
        // "If the element allows auto-sizes: ... its concrete object size width changes"
        if let imageElement = htmlImageElement(), imageElement.allowsAutoSizes() {
            imageElement.scheduleAutoSizesResolution()
        }
    }

    /// C++ `RenderImage::preferredAspectRatioAsSize` implementation.
    @cxx
    @implementation
    public override func preferredAspectRatioAsSize() -> WebCore.FloatSize {
        // Size containment suppresses intrinsic dimensions from content, but the
        // aspect ratio from the CSS aspect-ratio property is still available via the
        // base class (which doesn't query image data).
        if shouldApplySizeOrInlineSizeContainment() {
            return renderReplacedPreferredAspectRatioAsSize()
        }

        if self.shouldDisplayBrokenImageIcon() && !imageRepresentsNothing() {
            if isShowingAltText() {
                if styleAspectRatioIsRatio() && !styleDisplayIsInlineFlow() {
                    return ratioFromStyle()
                }
                return WebCore.FloatSize()
            }

            if styleAspectRatioHasRatio() {
                return ratioFromStyle()
            }

            return WebCore.FloatSize(1, 1)
        }

        if let svgRoot = self.embeddedSVGRoot() {
            var ratio = svgRoot.preferredAspectRatioAsSize()
            if !isHorizontalWritingMode() && !ratio.isEmpty() {
                ratio = ratio.transposedSize()
            }

            if styleAspectRatioIsRatio() || (styleAspectRatioIsAutoAndRatio() && ratio.isEmpty()) {
                ratio = ratioFromStyle()
            }

            return ratio
        }

        return renderReplacedPreferredAspectRatioAsSize()
    }

    private func ratioFromStyle() -> WebCore.FloatSize {
        // FIXME: Move styleAspectRatioLogicalSize to Swift when Style::Number's value can be spelled here without a SIL
        // collision with StyleTransformListSwift.swift's own use of it.
        styleAspectRatioLogicalSize()
    }

    /// C++ `RenderImage::shouldInvalidateContentWidths` implementation.
    @cxx
    @implementation
    public override func shouldInvalidateContentWidths() -> Bool {
        if renderReplacedShouldInvalidateContentWidths() {
            return true
        }
        return self.embeddedSVGRoot() != nil
    }

    /// C++ `RenderImage::createShareableBitmapForHitTestResult` implementation.
    @cxx
    @implementation
    public func createShareableBitmapForHitTestResult() -> WebCore.RenderImage.ShareableBitmapRefPtr {
        self.createShareableBitmap(WebCore.CreateShareableBitmapFromImageOptions())
    }

    /// C++ `RenderImage::createShareableBitmapForPositionInformation` implementation.
    @cxx
    @implementation
    public func createShareableBitmapForPositionInformation(
        _ screenSizeInPixels: WebCore.FloatSize
    ) -> WebCore.RenderImage.ShareableBitmapRefPtr {
        var options = WebCore.CreateShareableBitmapFromImageOptions()
        options.screenSizeInPixels = WebCore.RenderImage.OptionalFloatSize(screenSizeInPixels)
        options.allowAnimatedImages = .Yes
        options.useSnapshotForTransparentImages = .Yes
        return self.createShareableBitmap(options)
    }

    /// C++ `RenderImage::createShareableBitmapForImageBitmapRequest` implementation.
    @cxx
    @implementation
    public func createShareableBitmapForImageBitmapRequest() -> WebCore.RenderImage.ShareableBitmapRefPtr {
        self.createShareableBitmap(WebCore.CreateShareableBitmapFromImageOptions())
    }

    /// C++ `RenderImage::createShareableBitmapForFullScreen` implementation.
    @cxx
    @implementation
    public func createShareableBitmapForFullScreen() -> WebCore.RenderImage.ShareableBitmapRefPtr {
        var options = WebCore.CreateShareableBitmapFromImageOptions()
        options.resultColorSpace = .FromImage
        return self.createShareableBitmap(options)
    }

    /// C++ `RenderImage::createShareableBitmapForImageServices` implementation.
    @cxx
    @implementation
    public func createShareableBitmapForImageServices() -> WebCore.RenderImage.ShareableBitmapRefPtr {
        self.createShareableBitmap(WebCore.CreateShareableBitmapFromImageOptions())
    }

    /// C++ `RenderImage::createShareableBitmapAsyncForImageAnalysis` implementation.
    @cxx
    @implementation
    public func createShareableBitmapAsyncForImageAnalysis(
        _ useSnapshotForTransparentImages: WebCore.CreateShareableBitmapFromImageOptions.UseSnapshotForTransparentImages
    ) -> WebCore.RenderImage.ShareableBitmapPromiseRef {
        var options = WebCore.CreateShareableBitmapFromImageOptions()
        options.allowAnimatedImages = .No
        options.useSnapshotForTransparentImages = useSnapshotForTransparentImages
        return self.createShareableBitmapAsync(options)
    }

    /// C++ `RenderImage::imageMap` implementation.
    @cxx
    @implementation
    public func imageMap() -> WebCore.RenderImage.HTMLMapElementRefPtr {
        guard let imageElement = htmlImageElement() else {
            return WebCore.RenderImage.HTMLMapElementRefPtr()
        }
        return imageElement.associatedMapElement()
    }
}
