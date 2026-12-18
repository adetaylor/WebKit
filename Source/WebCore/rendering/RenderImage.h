/*
 * Copyright (C) 1999 Lars Knoll (knoll@kde.org)
 *           (C) 1999 Antti Koivisto (koivisto@kde.org)
 *           (C) 2006 Allan Sandfeld Jensen (kde@carewolf.com) 
 *           (C) 2006 Samuel Weinig (sam.weinig@gmail.com)
 * Copyright (C) 2004, 2005, 2006, 2007, 2009, 2010, 2011 Apple Inc. All rights reserved.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 *
 */

#pragma once

#include <WebCore/RenderImageResource.h>
#include <WebCore/RenderReplaced.h>
#include <wtf/Platform.h>

namespace WebCore {

class HTMLAreaElement;
class HTMLImageElement;
class HTMLInputElement;
class HTMLMapElement;
class ConcreteObjectSize;
class GraphicsContext;
class ImageBuffer;
class NativeImage;
class ShareableBitmap;

enum ImageSizeChangeType {
    ImageSizeChangeNone,
    ImageSizeChangeForAltText
};

struct CreateShareableBitmapFromImageOptions {
    enum class AllowAnimatedImages : bool { No, Yes };
    enum class UseSnapshotForTransparentImages : bool { No, Yes };
    enum class ResultColorSpace : bool { Screen, FromImage };

    std::optional<FloatSize> screenSizeInPixels;
    AllowAnimatedImages allowAnimatedImages { AllowAnimatedImages::Yes };
    UseSnapshotForTransparentImages useSnapshotForTransparentImages { UseSnapshotForTransparentImages::No };
    ResultColorSpace resultColorSpace { ResultColorSpace::Screen };
};

class RenderImage : public RenderReplaced {
    WTF_MAKE_TZONE_ALLOCATED(RenderImage);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(RenderImage);
public:
    SWIFT_UNAVAILABLE_IN_SWIFT RenderImage(Type, Element&, UniqueRef<Style::ComputedStyle>&&, Style::Image* = nullptr, float currentPixelDensity = 1);
    SWIFT_UNAVAILABLE_IN_SWIFT RenderImage(Type, Document&, UniqueRef<Style::ComputedStyle>&&, Style::Image* = nullptr);
    virtual ~RenderImage();

    // FIXME: Remove these aliases once Swift can spell an unspecialized std::optional, RefPtr or Ref.
    using OptionalFloatSize = std::optional<FloatSize>;
    using OptionalIntRect = std::optional<IntRect>;
    using OptionalLayoutRect = std::optional<LayoutRect>;
    using ShareableBitmapRefPtr = RefPtr<ShareableBitmap>;
    using ShareableBitmapPromiseRef = Ref<NativePromise<Ref<ShareableBitmap>, void>>;
    using HTMLMapElementRefPtr = RefPtr<HTMLMapElement>;

    RenderImageResource& imageResource() LIFETIME_BOUND { return *m_imageResource; }
    const RenderImageResource& imageResource() const LIFETIME_BOUND { return *m_imageResource; }
    CachedImage* cachedImage() const { return imageResource().cachedImage(); }

    // FIXME: Remove these once Swift reaches a base class's protected members and RenderImageResource; public for RenderVideo's Swift.
    void renderBoxIncrementVisuallyNonEmptyPixelCountIfNeeded(IntSize size) { incrementVisuallyNonEmptyPixelCountIfNeeded(size); }
    // protect() keeps the resource alive across the read.
    bool imageResourceErrorOccurred() const { return protect(imageResource())->errorOccurred(); }
    bool imageResourceHasStyleImage() const { return imageResource().hasStyleImage(); }

    ImageSizeChangeType setImageSizeForAltText(CachedImage* newImage = nullptr);

    void updateAltText();

    RefPtr<HTMLMapElement> imageMap() const;
    void areaElementFocusChanged(HTMLAreaElement*);
    
    void collectSelectionGeometries(Vector<SelectionGeometry>&, unsigned, unsigned) override;

    void setIsGeneratedContent(bool generated = true) { m_isGeneratedContent = generated; }

    bool isGeneratedContent() const { return m_isGeneratedContent; }

    WEBCORE_EXPORT String altText() const;

    // https://html.spec.whatwg.org/multipage/images.html#current-pixel-density
    float currentPixelDensity() const { return m_currentPixelDensity; }
    void setCurrentPixelDensity(float);

    void setHasShadowControls(bool hasShadowControls) { m_hasShadowControls = hasShadowControls; }
    void setHasImageOverlay() { m_hasImageOverlay = true; }
    
    bool isShowingMissingOrImageError() const;
    bool isShowingAltText() const;

    virtual bool shouldDisplayBrokenImageIcon() const;

    String accessibilityDescription() const;

#if ENABLE(MULTI_REPRESENTATION_HEIC)
    bool isMultiRepresentationHEIC() const;
#endif

    WEBCORE_EXPORT OptionalFloatSize usedImageSize() const final;

    // FIXME: Condense these into fewer concrete categories of sizing algorithms once we know all the different sizing rules needed.
    ConcreteObjectSize concreteObjectSizeForPainting() const;
    static ConcreteObjectSize concreteObjectSizeForPainting(LayoutRect replacedContentRect);
    ConcreteObjectSize concreteObjectSizeForInteractionRegion() const;
    WEBCORE_EXPORT ConcreteObjectSize concreteObjectSizeForPasteboard() const;
    ConcreteObjectSize concreteObjectSizeForAccessibility() const;
    ConcreteObjectSize concreteObjectSizeForImageAnalysis() const;
    ConcreteObjectSize concreteObjectSizeForDragImageOriginalSizeComparison() const;
    WEBCORE_EXPORT ConcreteObjectSize concreteObjectSizeForPositionInformation() const;
    WEBCORE_EXPORT ConcreteObjectSize concreteObjectSizeForElementImage() const;

    // FIXME: Condense these into fewer concrete categories of bitmap extraction once we know all the different behaviors needed.
    WEBCORE_EXPORT RefPtr<ShareableBitmap> createShareableBitmapForHitTestResult() const;
    WEBCORE_EXPORT RefPtr<ShareableBitmap> createShareableBitmapForPositionInformation(FloatSize screenSizeInPixels) const;
    WEBCORE_EXPORT RefPtr<ShareableBitmap> createShareableBitmapForImageBitmapRequest() const;
    WEBCORE_EXPORT RefPtr<ShareableBitmap> createShareableBitmapForFullScreen() const;
    WEBCORE_EXPORT RefPtr<ShareableBitmap> createShareableBitmapForImageServices() const;
    WEBCORE_EXPORT Ref<NativePromise<Ref<ShareableBitmap>, void>> createShareableBitmapAsyncForImageAnalysis(CreateShareableBitmapFromImageOptions::UseSnapshotForTransparentImages) const;

    // Returns an image as `paint()` would draw it. Sized and placed respecting 'object-fit', 'object-position', 'object-view-box', and orientation, and clipped to the content box.
    RefPtr<NativeImage> createNativeImageAsPainted(float deviceScaleFactor, const FloatSize& maximumSize);

    FloatSize preferredAspectRatioAsSize() const final;

protected:
    RenderImage(Type, Element&, UniqueRef<Style::ComputedStyle>&&, OptionSet<ReplacedFlag>, Style::Image* = nullptr, float currentPixelDensity = 1);
    void willBeDestroyed() override;

#if ENABLE(SMART_IMAGE_RESIZER)
    void insertedIntoTree() override;
#endif

    bool shouldInvalidateContentWidths() const final;
    RenderReplaced* embeddedSVGRoot() const final;
    bool foregroundIsKnownToBeOpaqueInRect(const LayoutRect& localRect, unsigned maxDepthToTest) const override;

    void styleWillChange(Style::Difference, const Style::ComputedStyle& newStyle) override;
    void styleDidChange(Style::Difference, const Style::ComputedStyle*) override;

    void imageChanged(const Style::Image&, const IntRect* = nullptr) override;
    void forEachStyleImage(NOESCAPE const ScopedLambda<void(Style::Image&)>&) override final;

    ImageDrawResult paintIntoRect(PaintInfo&, const FloatRect&);
    ImageDrawResult paintIntoRect(PaintInfo&, const FloatRect&, const ConcreteObjectSize&);
    void paint(PaintInfo&, const LayoutPoint&) final;
    void layout() override;
    void layoutBody();

    void intrinsicSizeChanged() override;

    NaturalDimensions zoomedNaturalDimensions() const override;

    ConcreteObjectSize defaultConcreteObjectSize() const;
    ConcreteObjectSize defaultConcreteObjectSize(NaturalDimensions) const;

    virtual RefPtr<ShareableBitmap> createShareableBitmap(CreateShareableBitmapFromImageOptions = { }) const;
    virtual Ref<NativePromise<Ref<ShareableBitmap>, void>> createShareableBitmapAsync(CreateShareableBitmapFromImageOptions = { }) const;

private:
    ASCIILiteral renderName() const override { return "RenderImage"_s; }

    bool canHaveChildren() const override;

    bool isImage() const override { return true; }

    void paintReplaced(PaintInfo&, const LayoutPoint&) override;
    void paintIncompleteImageOutline(PaintInfo&, LayoutPoint, LayoutUnit) const;
    void paintMissingImageState(PaintInfo&, const LayoutPoint&) const;

    bool computeBackgroundIsKnownToBeObscured(const LayoutPoint& paintOffset) final;

    LayoutUnit minimumReplacedHeight() const override;

    void imageFinishedLoading(const Style::Image&) override final;
    bool nodeAtPoint(const HitTestRequest&, HitTestResult&, const HitTestLocation& locationInContainer, const LayoutPoint& accumulatedOffset, HitTestAction) final;

    IntSize imageSizeForError(CachedImage*) const;
    void repaintOrMarkForLayout(ImageSizeChangeType, OptionalIntRect = std::nullopt);
    void updateIntrinsicSizeIfNeeded(LayoutSize);
    // Update the size of the image to be rendered. Object-fit may cause this to be different from the CSS box's content rect.
    IntSize imageContainerSize() const;

    void paintAreaElementFocusRing(PaintInfo&, const LayoutPoint& paintOffset);

    bool hasShadowContent() const { return m_hasShadowControls || m_hasImageOverlay; }

    bool imageRepresentsNothing() const;

    // FIXME: Move styleDidChange, imageChanged and imageFinishedLoading to Swift when an @implementation can take a raw pointer or a reference to a C++ value; these are their bodies.
    void updateForStyleChange();
    void updateForImageChange(bool isStyleImage, OptionalIntRect);
    bool updateForImageFinishedLoading(bool isStyleImage);
    // FIXME: Move foregroundIsKnownToBeOpaqueInRect and computeBackgroundIsKnownToBeObscured to Swift when an @implementation can take a reference to a C++ value; these are their bodies.
    bool foregroundIsKnownToBeOpaque(LayoutRect) const;
    bool uncachedBackgroundIsKnownToBeObscured(LayoutPoint);

    // FIXME: Remove explicit base-call wrappers once Swift supports qualified C++ base-class calls on foreign references.
    void renderReplacedWillBeDestroyed() { RenderReplaced::willBeDestroyed(); }
    void renderReplacedLayout() { RenderReplaced::layout(); }
    FloatSize renderReplacedPreferredAspectRatioAsSize() const { return RenderReplaced::preferredAspectRatioAsSize(); }
    bool renderReplacedShouldInvalidateContentWidths() const { return RenderReplaced::shouldInvalidateContentWidths(); }

    // FIXME: Remove this wrapper once Swift can call a base class's protected members.
    OptionalLayoutRect backgroundPaintedExtent(LayoutPoint paintOffset) const
    {
        LayoutRect paintedExtent;
        if (!getBackgroundPaintedExtent(paintOffset, paintedExtent))
            return std::nullopt;
        return paintedExtent;
    }

    // FIXME: Remove these forwarders once Swift imports RenderImageResource and Style::Image.
    bool imageResourceHasDecodedImage() const { return imageResource().hasDecodedImage(); }
    NaturalDimensions imageResourceNaturalDimensions() const { return imageResource().naturalDimensions(); }
    OptionalFloatSize imageResourceUsedImageSize(FloatSize containerSize) const { return imageResource().usedImageSize(containerSize); }
    LayoutSize imageResourceIntrinsicSize(float multiplier) const { return imageResource().intrinsicSize(multiplier); }
    void imageResourceWillBeDestroyed() { imageResource().willBeDestroyed(); }
    bool styleImageChanged();
    LayoutRect styleImageRepaintRect(LayoutRect repaintRect, IntRect changedRect);

    // FIXME: Remove these once Swift imports the ComputedStyle getters they read.
    IntSize altTextPaddedSize(const String&) const;
    bool backgroundShowsOutsideContentBox() const;
    bool hasInitialObjectPosition() const;
    bool styleAspectRatioIsRatio() const;
    bool styleAspectRatioHasRatio() const;
    bool styleAspectRatioIsAutoAndRatio() const;
    bool styleDisplayIsInlineFlow() const;
    static String styleContentAltText(const RenderElement&);

    // FIXME: Move these to Swift once Swift can downcast elements, read an AtomString reference, and reach Styleable, AXObjectCache and the SMART_IMAGE_RESIZER feature.
    HTMLImageElement* htmlImageElement() const;
    HTMLInputElement* htmlInputElement() const;
    String htmlImageElementAltText() const;
    bool htmlImageElementHasAltAttribute() const;
    void didLoadImageForStyleable(CachedImage&);
    void deferRecomputeIsIgnoredIfNeeded();
    void unregisterImageForSmartImageResizer();
#if ENABLE(SMART_IMAGE_RESIZER)
    void smartImageResizerNeedsUpdate();
#else
    void smartImageResizerNeedsUpdate() { }
#endif

    // The alt text of the element; 'content'-derived alt lives in style data.
    String m_altText;
    const std::unique_ptr<RenderImageResource> m_imageResource;
    bool m_needsToSetSizeForAltText { false };
    bool m_isGeneratedContent { false };
    bool m_hasShadowControls { false };
    bool m_hasImageOverlay { false };
    float m_currentPixelDensity { 1 };

    friend class RenderImageScaleObserver;
} SWIFT_PRIVATE_FILEID("WebCore/RenderImage.swift");

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_RENDER_OBJECT(RenderImage, isRenderImage())
