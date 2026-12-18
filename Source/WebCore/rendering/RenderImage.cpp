/*
 * Copyright (C) 1999 Lars Knoll (knoll@kde.org)
 *           (C) 1999 Antti Koivisto (koivisto@kde.org)
 *           (C) 2000 Dirk Mueller (mueller@kde.org)
 *           (C) 2006 Allan Sandfeld Jensen (kde@carewolf.com)
 *           (C) 2006 Samuel Weinig (sam.weinig@gmail.com)
 * Copyright (C) 2003-2025 Apple Inc. All rights reserved.
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) Research In Motion Limited 2011-2012. All rights reserved.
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

#include "config.h"
#include "RenderImage.h"

#include "AXObjectCache.h"
#include "BitmapImage.h"
#include "CachedImage.h"
#include "DefaultSizing.h"
#include "DocumentView.h"
#include "FocusController.h"
#include "FontCache.h"
#include "FontCascadeInlines.h"
#include "FrameSelection.h"
#include "FrameSnapshotting.h"
#include "GeometryUtilities.h"
#include "GraphicsContext.h"
#include "HTMLAreaElement.h"
#include "HTMLImageElement.h"
#include "HTMLInputElement.h"
#include "HTMLMapElement.h"
#include "HTMLNames.h"
#include "HitTestResult.h"
#include "ImageBuffer.h"
#include "ImageOverlay.h"
#include "InlineIteratorBoxInlines.h"
#include "InlineIteratorInlineBox.h"
#include "InlineIteratorLineBox.h"
#include "LayoutIntegrationLineLayout.h"
#include "LocalFrame.h"
#include "LocalFrameView.h"
#include "NativeImage.h"
#include "NaturalDimensions.h"
#include "Page.h"
#include "PaintInfo.h"
#include "PlatformRenderTheme.h"
#include "PlatformScreen.h"
#include "RenderBlockInlines.h"
#include "RenderBoxInlines.h"
#include "RenderBoxModelObjectInlines.h"
#include "RenderChildIterator.h"
#include "RenderElementInlines.h"
#include "RenderElementStyleInlines.h"
#include "RenderFragmentedFlow.h"
#include "RenderImageResource.h"
#include "RenderObjectInlines.h"
#include "RenderTheme.h"
#include "RenderView.h"
#include "ReplacedElementIntrinsicSizing.h"
#include "SVGElementTypeHelpers.h"
#include "SVGImage.h"
#include "SelectionGeometry.h"
#include "Settings.h"
#include "ShareableBitmap.h"
#include "StyleComputedStyle+GettersInlines.h"
#include "StyleComputedStyle+InitialInlines.h"
#include "TextPainter.h"
#include <wtf/NativePromise.h>
#include <wtf/ScopedLambda.h>
#include <wtf/StackStats.h>
#include <wtf/TypeCasts.h>
#include <wtf/TZoneMallocInlines.h>

#if ENABLE(MULTI_REPRESENTATION_HEIC)
#include "MultiRepresentationHEICMetrics.h"
#endif

#if USE(CG)
#include "PDFDocumentImage.h"
#endif

#if ENABLE(SPATIAL_IMAGE_CONTROLS)
#include "SpatialImageControls.h"
#endif

#if ENABLE(SMART_IMAGE_RESIZER)
#include <WebKitAdditions/RenderImageAdditions.cpp>
#endif

#if ENABLE(AX_CUSTOM_COLOR_MODE)
#include <WebKitAdditions/AXCustomColorModeController.h>
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(RenderImage);

// FIXME: This doesn't behave correctly for floating or positioned images, but WebCore doesn't handle those well
// during selection creation yet anyway.
// FIXME: We can't tell whether or not we contain the start or end of the selected Range using only the offsets
// of the start and end, we need to know the whole Position.
void RenderImage::collectSelectionGeometries(Vector<SelectionGeometry>& geometries, unsigned, unsigned)
{
    CheckedPtr containingBlock = this->containingBlock();

    IntRect imageRect;
    // FIXME: It doesn't make sense to package line bounds into SelectionGeometry. We should find
    // the right and left extent of the selection once for the entire selected Range, perhaps
    // using the Range's common ancestor.
    IntRect lineExtentRect;
    bool isFirstOnLine = false;
    bool isLastOnLine = false;

    auto run = InlineIterator::boxFor(*this);
    if (!run) {
        // This is a block image.
        imageRect = IntRect(0, 0, borderBoxWidth(), borderBoxHeight());
        isFirstOnLine = true;
        isLastOnLine = true;
        lineExtentRect = imageRect;
        if (containingBlock->isHorizontalWritingMode()) {
            lineExtentRect.setX(containingBlock->x());
            lineExtentRect.setWidth(containingBlock->borderBoxWidth());
        } else {
            lineExtentRect.setY(containingBlock->y());
            lineExtentRect.setHeight(containingBlock->borderBoxHeight());
        }
    } else {
        auto lineRect = run->lineBox().contentAreaLogicalRectAdjustedForAdjacentLineBoxes();
        int selectionTop = !containingBlock->writingMode().isBlockFlipped() ? lineRect.y() - logicalTop() : logicalBottom() - lineRect.maxY();
        int selectionHeight = lineRect.height();
        imageRect = IntRect { 0,  selectionTop, logicalWidth(), selectionHeight };
        isFirstOnLine = !run->nextLineLeftwardOnLine();
        isLastOnLine = !run->nextLineRightwardOnLine();
        // An image on a line is laid out by the block that establishes its inline formatting context.
        CheckedRef formattingContextRoot = *LayoutIntegration::LineLayout::blockContainer(*this);
        LayoutUnit leftOffset = formattingContextRoot->logicalLeftOffsetForLine(LayoutUnit(run->logicalTop()));
        LayoutUnit rightOffset = formattingContextRoot->logicalRightOffsetForLine(LayoutUnit(run->logicalTop()));
        lineExtentRect = IntRect(leftOffset - logicalLeft(), imageRect.y(), rightOffset - leftOffset, imageRect.height());
        if (!run->isHorizontal()) {
            imageRect = imageRect.transposedRect();
            lineExtentRect = lineExtentRect.transposedRect();
        }
    }

    bool isFixed = false;
    auto absoluteQuad = localToAbsoluteQuad(FloatRect(imageRect), MapCoordinatesMode::UseTransforms, &isFixed);
    auto lineExtentBounds = localToAbsoluteQuad(FloatRect(lineExtentRect)).enclosingBoundingBox();
    if (!containingBlock->isHorizontalWritingMode())
        lineExtentBounds = lineExtentBounds.transposedRect();

    // FIXME: We should consider either making SelectionGeometry a struct or better organize its optional fields into
    // an auxiliary struct to simplify its initialization.
    geometries.append(SelectionGeometry(absoluteQuad, SelectionRenderingBehavior::CoalesceBoundingRects, containingBlock->writingMode().bidiDirection(), lineExtentBounds.x(), lineExtentBounds.maxX(), lineExtentBounds.maxY(), 0, false /* line break */, isFirstOnLine, isLastOnLine, false /* contains start */, false /* contains end */, containingBlock->writingMode().isHorizontal(), isFixed, view().pageNumberForBlockProgressionOffset(absoluteQuad.enclosingBoundingBox().x())));
}

using namespace HTMLNames;

RenderImage::RenderImage(Type type, Element& element, UniqueRef<Style::ComputedStyle>&& style, OptionSet<ReplacedFlag> flags, Style::Image* styleImage, float currentPixelDensity)
    : RenderReplaced(type, element, WTF::move(style), IntSize(), flags | ReplacedFlag::IsImage)
    , m_imageResource(makeUnique<RenderImageResource>(styleImage))
    , m_hasImageOverlay([&] {
        auto* htmlElement = dynamicDowncast<HTMLElement>(element);
        return htmlElement && ImageOverlay::hasOverlay(*htmlElement);
    }())
    , m_currentPixelDensity(currentPixelDensity)
{
    updateAltText();
#if ENABLE(SERVICE_CONTROLS)
    if (auto* image = dynamicDowncast<HTMLImageElement>(element))
        m_hasShadowControls = image->isImageMenuEnabled();
#endif
#if ENABLE(SPATIAL_IMAGE_CONTROLS)
    if (RefPtr image = dynamicDowncast<HTMLElement>(element))
        m_hasShadowControls = SpatialImageControls::hasSpatialImageControls(*image);
#endif
}

RenderImage::RenderImage(Type type, Element& element, UniqueRef<Style::ComputedStyle>&& style, Style::Image* styleImage, float currentPixelDensity)
    : RenderImage(type, element, WTF::move(style), ReplacedFlag::IsImage, styleImage, currentPixelDensity)
{
}

RenderImage::RenderImage(Type type, Document& document, UniqueRef<Style::ComputedStyle>&& style, Style::Image* styleImage)
    : RenderReplaced(type, document, WTF::move(style), IntSize(), ReplacedFlag::IsImage)
    , m_imageResource(makeUnique<RenderImageResource>(styleImage))
{
}

// Do not add any code in below destructor. Add it to willBeDestroyed() instead.
RenderImage::~RenderImage() = default;

// If we'll be displaying either alt text or an image, add some padding.
static const unsigned short paddingWidth = 4;
static const unsigned short paddingHeight = 4;
static_assert(paddingWidth == 4 && paddingHeight == 4, "RenderImage.swift uses these values");

// Alt text is restricted to this maximum size, in pixels.  These are
// signed integers because they are compared with other signed values.
static const float maxAltTextWidth = 1024;
static const int maxAltTextHeight = 256;

IntSize RenderImage::altTextPaddedSize(const String& alt) const
{
    CheckedRef style = this->style();
    CheckedRef font = style->fontCascade();
    return IntSize(paddingWidth + std::min(ceilf(font->width(RenderBlock::constructTextRun(alt, style))), maxAltTextWidth), paddingHeight + std::min(font->metricsOfPrimaryFont().intHeight(), maxAltTextHeight));
}

void RenderImage::styleWillChange(Style::Difference diff, const Style::ComputedStyle& newStyle)
{
    if (!hasInitializedStyle())
        imageResource().initialize(*this);
    RenderReplaced::styleWillChange(diff, newStyle);
}

void RenderImage::styleDidChange(Style::Difference diff, const Style::ComputedStyle* oldStyle)
{
    RenderReplaced::styleDidChange(diff, oldStyle);
    updateForStyleChange();

    if (oldStyle && diff == Style::DifferenceResult::Layout) {
        if (oldStyle->imageOrientation() != style().imageOrientation())
            return repaintOrMarkForLayout(ImageSizeChangeNone);

#if ENABLE(MULTI_REPRESENTATION_HEIC)
        if (isMultiRepresentationHEIC() && oldStyle->fontCascade() != style().fontCascade())
            return repaintOrMarkForLayout(ImageSizeChangeNone);
#endif
    }
}

bool RenderImage::htmlImageElementHasAltAttribute() const
{
    RefPtr imageElement = htmlImageElement();
    return imageElement && imageElement->hasAttribute(HTMLNames::altAttr);
}

void RenderImage::forEachStyleImage(NOESCAPE const ScopedLambda<void(Style::Image&)>& function)
{
    RenderReplaced::forEachStyleImage(function);
    if (RefPtr image = imageResource().styleImage())
        function(*image);
}

void RenderImage::imageChanged(const Style::Image& image, const IntRect* rect)
{
    if (renderTreeBeingDestroyed())
        return;

    if (hasVisibleBoxDecorations() || hasMask() || hasShapeOutside())
        RenderReplaced::imageChanged(image, rect);

    updateForImageChange(&image == imageResource().styleImage(), rect ? OptionalIntRect { *rect } : std::nullopt);
}

void RenderImage::layout()
{
    StackStats::LayoutCheckPoint layoutCheckPoint;
    layoutBody();
}

void RenderImage::didLoadImageForStyleable(CachedImage& cachedImage)
{
    if (auto styleable = Styleable::fromRenderer(*this))
        protect(document())->didLoadImage(styleable->element, &cachedImage);
}

void RenderImage::deferRecomputeIsIgnoredIfNeeded()
{
    if (CheckedPtr cache = document().existingAXObjectCache())
        cache->deferRecomputeIsIgnoredIfNeeded(protect(element()));
}

RefPtr<ShareableBitmap> RenderImage::createShareableBitmap(CreateShareableBitmapFromImageOptions options) const
{
    Ref frame = this->frame();
    auto colorSpaceForBitmap = screenColorSpace(protect(protect(frame->mainFrame())->virtualView()).get());
    if (!isRenderMedia() && !opacity() && options.useSnapshotForTransparentImages == CreateShareableBitmapFromImageOptions::UseSnapshotForTransparentImages::Yes) {
        auto snapshotRect = absoluteBoundingBoxRect();
        if (snapshotRect.isEmpty())
            return { };

        OptionSet<SnapshotFlags> snapshotFlags { SnapshotFlags::ExcludeSelectionHighlighting, SnapshotFlags::PaintEverythingExcludingSelection };
        // FIXME: Should this be using colorSpaceForBitmap? If not, document why specifying sRGB makes sense.
        auto imageBuffer = snapshotFrameRect(frame.get(), snapshotRect, { snapshotFlags, PixelFormat::BGRA8, ColorSpace::SRGB() });
        if (!imageBuffer)
            return { };

        auto snapshotImage = ImageBuffer::sinkIntoNativeImage(WTF::move(imageBuffer));
        if (!snapshotImage)
            return { };

        auto bitmap = ShareableBitmap::create({ snapshotImage->size(), WTF::move(colorSpaceForBitmap) });
        if (!bitmap)
            return { };

        auto context = bitmap->createGraphicsContext();
        if (!context)
            return { };
        FloatRect imageRect { { }, snapshotImage->size() };
        context->drawNativeImage(*snapshotImage, imageRect, imageRect);
        return bitmap;
    }

    RefPtr styleImage = imageResource().styleImage();
    if (!styleImage || styleImage->errorOccurred() || !styleImage->canDraw(*this))
        return { };

    if (options.allowAnimatedImages == CreateShareableBitmapFromImageOptions::AllowAnimatedImages::No && styleImage->isAnimated())
        return { };

    auto naturalDimensions = imageResource().naturalDimensions();
    if ((naturalDimensions.width && *naturalDimensions.width <= 1) || (naturalDimensions.height && *naturalDimensions.height <= 1))
        return { };

    auto concreteObjectSize = defaultConcreteObjectSize(naturalDimensions);
    auto bitmapSize = concreteObjectSize.size();
    if (bitmapSize.isEmpty())
        return { };

    if (options.screenSizeInPixels) {
        auto scaledSize = largestRectWithAspectRatioInsideRect(bitmapSize.width() / bitmapSize.height(), { FloatPoint(), *options.screenSizeInPixels }).size();
        bitmapSize = scaledSize.width() < bitmapSize.width() ? scaledSize : bitmapSize;
    }

    if (options.resultColorSpace == CreateShareableBitmapFromImageOptions::ResultColorSpace::FromImage)
        colorSpaceForBitmap = styleImage->colorSpace().asRGBModelMayBeExtended().value_or(ColorSpace::SRGB());

    // FIXME: Only select ExtendedColor on images known to need wide gamut.
    auto sharedBitmap = ShareableBitmap::create({ IntSize(bitmapSize), WTF::move(colorSpaceForBitmap) });
    if (!sharedBitmap)
        return { };

    auto graphicsContext = sharedBitmap->createGraphicsContext();
    if (!graphicsContext)
        return { };

    styleImage->draw(*graphicsContext, *this, ImageDrawDescriptor { concreteObjectSize, imageOrientation() }, FloatRect { { }, bitmapSize }, FloatRect { { }, concreteObjectSize.size() });
    return sharedBitmap;
}

Ref<NativePromise<Ref<ShareableBitmap>, void>> RenderImage::createShareableBitmapAsync(CreateShareableBitmapFromImageOptions options) const
{
    if (RefPtr shareableBitmap = createShareableBitmap(options))
        return NativePromise<Ref<ShareableBitmap>, void>::createAndResolve(shareableBitmap.releaseNonNull());
    return NativePromise<Ref<ShareableBitmap>, void>::createAndReject();
}

LayoutRect RenderImage::styleImageRepaintRect(LayoutRect repaintRect, IntRect changedRect)
{
    RefPtr styleImage = imageResource().styleImage();
    if (!styleImage)
        return repaintRect;
    auto concreteObjectSize = concreteObjectSizeForPainting();
    if (concreteObjectSize.isEmpty())
        return repaintRect;
    auto changedSourceRect = styleImage->mapChangedRectToSource(*this, concreteObjectSize, changedRect);
    repaintRect.intersect(enclosingIntRect(mapRect(changedSourceRect, FloatRect { { }, concreteObjectSize.size() }, replacedContentPaintRect())));
    return repaintRect;
}

void RenderImage::imageFinishedLoading(const Style::Image& image)
{
    if (updateForImageFinishedLoading(&image == imageResource().styleImage()))
        RenderReplaced::imageFinishedLoading(image);
}

bool RenderImage::styleImageChanged()
{
    RefPtr image = imageResource().styleImage();
    if (!image)
        return false;
    imageChanged(*image);
    return true;
}

String RenderImage::accessibilityDescription() const
{
    RefPtr styleImage = imageResource().styleImage();
    if (!styleImage)
        return { };
    return styleImage->accessibilityDescription();
}

#if ENABLE(MULTI_REPRESENTATION_HEIC)
bool RenderImage::isMultiRepresentationHEIC() const
{
    RefPtr imageElement = dynamicDowncast<HTMLImageElement>(element());
    if (!imageElement)
        return false;

    return imageElement->isMultiRepresentationHEIC();
}
#endif

void RenderImage::paintIncompleteImageOutline(PaintInfo& paintInfo, LayoutPoint paintOffset, LayoutUnit borderWidth) const
{
    auto contentSize = this->contentBoxSize();
    if (contentSize.width() <= 2 || contentSize.height() <= 2)
        return;

    auto borderWidths = this->borderWidths();
    auto padding = this->padding();

    // Draw an outline rect where the image should be.
    GraphicsContext& context = paintInfo.context();
    context.setStrokeStyle(StrokeStyle::SolidStroke);
    context.setStrokeColor(Color::lightGray);
    context.setFillColor(Color::transparentBlack);
    context.drawRect(snapRectToDevicePixels(LayoutRect({ paintOffset.x() + borderWidths.left() + padding.left(), paintOffset.y() + borderWidths.top() + padding.top() }, contentSize), document().deviceScaleFactor()), borderWidth);
}

NODELETE static bool isDeferredImage(Element* element)
{
    auto* image = dynamicDowncast<HTMLImageElement>(element);
    return image && image->isDeferred();
}

void RenderImage::paintMissingImageState(PaintInfo& paintInfo, const LayoutPoint& paintOffset) const
{
    if (paintInfo.phase == PaintPhase::Selection)
        return;

    if (paintInfo.phase == PaintPhase::Foreground)
        protect(page())->addRelevantUnpaintedObject(*this, visualOverflowRect());

    float deviceScaleFactor = document().deviceScaleFactor();
    LayoutUnit missingImageBorderWidth(1 / deviceScaleFactor);

    paintIncompleteImageOutline(paintInfo, paintOffset, missingImageBorderWidth);

    auto contentSize = this->contentBoxSize();
    if (contentSize.width() <= 2 || contentSize.height() <= 2)
        return;

    auto borderWidths = this->borderWidths();
    auto padding = this->padding();

    bool errorPictureDrawn = false;
    LayoutSize imageOffset;
    // When calculating the usable dimensions, exclude the pixels of
    // the outline rect so the error image/alt text doesn't draw on it.
    LayoutSize usableSize = contentSize - LayoutSize(2 * missingImageBorderWidth, 2 * missingImageBorderWidth);

    RefPtr cachedImage = this->cachedImage();
    auto& context = paintInfo.context();

    if (shouldDisplayBrokenImageIcon() && cachedImage && cachedImage->willPaintBrokenImage()) {
        auto [weakBrokenImage, brokenImageScaleFactor] = CachedImage::brokenImage(deviceScaleFactor);
        RefPtr brokenImage = weakBrokenImage.get();
        FloatSize imageSize = brokenImage->size();
        imageSize.scale(1 / brokenImageScaleFactor);

        if (usableSize.width() >= imageSize.width() && usableSize.height() >= imageSize.height()) {
            // Center the error image, accounting for border and padding.
            LayoutUnit centerX { (usableSize.width() - imageSize.width()) / 2 };
            LayoutUnit centerY { (usableSize.height() - imageSize.height()) / 2 };
            imageOffset = LayoutSize(borderWidths.left() + padding.left() + centerX + missingImageBorderWidth, borderWidths.top() + padding.top() + centerY + missingImageBorderWidth);

            brokenImage->draw(context, ImageDrawDescriptor { ConcreteObjectSize::fixed(brokenImage->size(imageOrientation())), imageOrientation() }, snapRectToDevicePixels(LayoutRect(paintOffset + imageOffset, imageSize), deviceScaleFactor));
            errorPictureDrawn = true;
        }
    }

    auto altText = this->altText();
    if (altText.isEmpty())
        return;

    CheckedRef style = this->style();
    CheckedRef fontCascade = style->fontCascade();
    auto& fontMetrics = fontCascade->metricsOfPrimaryFont();
    auto isHorizontal = writingMode().isHorizontal();
    auto encodedDisplayString = protect(document())->displayStringModifiedByEncoding(altText);
    auto textRun = RenderBlock::constructTextRun(encodedDisplayString, style, ExpansionBehavior::defaultBehavior(), RespectDirection | RespectDirectionOverride);
    auto textWidth = LayoutUnit { fontCascade->width(textRun) };

    auto hasRoomForAltText = [&] {
        // Only draw the alt text if it fits within the content box (content width) and above the error image (content height).
        // Error picture is always visually below the text regardless of writing direction.
        auto availableLogicalWidth = isHorizontal ? usableSize.width() : (errorPictureDrawn ? imageOffset.height() : usableSize.height());
        if (availableLogicalWidth < textWidth)
            return false;
        auto availableLogicalHeight = isHorizontal ? (errorPictureDrawn ? imageOffset.height() : usableSize.height()) : usableSize.width();
        return availableLogicalHeight >= fontMetrics.height();
    };

    if (!hasRoomForAltText())
        return;

    context.setFillColor(style->visitedDependentColorApplyingColorFilter());
    if (isHorizontal) {
        auto altTextLocation = [&]() -> LayoutPoint {
            auto contentHorizontalOffset = LayoutUnit { borderWidths.left() + padding.left() + (paddingWidth / 2) - missingImageBorderWidth };
            auto contentVerticalOffset = LayoutUnit { borderWidths.top() + padding.top() + fontMetrics.ascent() + (paddingHeight / 2) - missingImageBorderWidth };
            if (!style->writingMode().isInlineLeftToRight())
                contentHorizontalOffset += contentSize.width() - textWidth;
            return paintOffset + LayoutPoint { contentHorizontalOffset, contentVerticalOffset };
        };
        auto textOrigin = altTextLocation();
        textOrigin.setY(roundToDevicePixel(LayoutUnit { textOrigin.y() }, document().deviceScaleFactor()));
        context.drawBidiText(fontCascade, textRun, textOrigin);
    } else {
        // FIXME: TextBoxPainter has this logic already, maybe we should transition to some painter class.
        auto contentLogicalHeight = fontMetrics.height();
        auto adjustedPaintOffset = LayoutPoint { paintOffset.x(), paintOffset.y() - contentLogicalHeight };

        auto visualLeft = borderBoxSize().width() / 2 - contentLogicalHeight / 2;
        auto visualRight = visualLeft + contentLogicalHeight;
        if (writingMode().isBlockFlipped())
            visualLeft = borderBoxSize().width() - visualRight;
        visualLeft += adjustedPaintOffset.x();

        visualLeft = roundToDevicePixel(visualLeft, document().deviceScaleFactor());
        adjustedPaintOffset.setY(roundToDevicePixel(adjustedPaintOffset.y(), document().deviceScaleFactor()));

        auto rotationRect = LayoutRect { visualLeft, adjustedPaintOffset.y(), textWidth, contentLogicalHeight };
        context.concatCTM(Paint::rotation(rotationRect, RotationDirection::Clockwise));
        auto textOrigin = LayoutPoint { visualLeft, adjustedPaintOffset.y() + fontCascade->metricsOfPrimaryFont().ascent() };
        context.drawBidiText(fontCascade, textRun, roundPointToDevicePixels(textOrigin, document().deviceScaleFactor()));
        context.concatCTM(Paint::rotation(rotationRect, RotationDirection::Counterclockwise));
    }
}

void RenderImage::paintReplaced(PaintInfo& paintInfo, const LayoutPoint& paintOffset)
{
    ASSERT(!isSkippedContentRoot(*this));

    GraphicsContext& context = paintInfo.context();
    if (context.invalidatingImagesWithAsyncDecodes()) {
        if (RefPtr styleImage = imageResource().styleImage(); styleImage && styleImage->isClientWaitingForAsyncDecoding(protect(styleImageClient())))
            styleImage->removeAllClientsWaitingForAsyncDecoding();
        return;
    }

    auto contentBoxRect = this->contentBoxRect();
    float deviceScaleFactor = document().deviceScaleFactor();
    LayoutUnit missingImageBorderWidth(1 / deviceScaleFactor);

    if (isDeferredImage(element()))
        return;

    if (context.detectingContentfulPaint()) {
        if (!context.contentfulPaintDetected() && cachedImage() && protect(cachedImage())->canRender() && !contentBoxRect.isEmpty())
            context.setContentfulPaintDetected();
        return;
    }

    if (!imageResource().hasStyleImage() || shouldDisplayBrokenImageIcon()) {
        paintMissingImageState(paintInfo, paintOffset);
        return;
    }
    
    if (contentBoxRect.isEmpty())
        return;

    bool showBorderForIncompleteImage = settings().incompleteImageBorderEnabled();

    RefPtr styleImage = imageResource().styleImage();
    if (!styleImage || !styleImage->canDrawAtSize(*this, FloatSize { contentBoxRect.size() })) {
        if (showBorderForIncompleteImage)
            paintIncompleteImageOutline(paintInfo, paintOffset, missingImageBorderWidth);

        if (paintInfo.phase == PaintPhase::Foreground)
            protect(page())->addRelevantUnpaintedObject(*this, visualOverflowRect());
        return;
    }

    contentBoxRect.moveBy(paintOffset);

    auto naturalDimensions = zoomedNaturalDimensions();
    auto replacedContentRect = this->replacedContentRect(naturalDimensions);
    auto concreteObjectSize = concreteObjectSizeForPainting(replacedContentRect);
    auto paintRect = replacedContentPaintRect(replacedContentRect, naturalDimensions);

    replacedContentRect.moveBy(paintOffset);
    paintRect.moveBy(paintOffset);

    float snappingScaleFactor = document().pixelSnappingScaleFactor();
    bool clip = !contentBoxRect.contains(paintRect);
    GraphicsContextStateSaver stateSaver(context, clip);
    if (clip)
        context.clip(snapRectToDevicePixels(contentBoxRect, snappingScaleFactor));

    ImageDrawResult result = paintIntoRect(paintInfo, snapRectToDevicePixels(paintRect, snappingScaleFactor), concreteObjectSize);

    if (showBorderForIncompleteImage && (result != ImageDrawResult::DidDraw || (cachedImage() && cachedImage()->isLoading())))
        paintIncompleteImageOutline(paintInfo, paintOffset, missingImageBorderWidth);

    if (cachedImage() && paintInfo.phase == PaintPhase::Foreground && !context.paintingDisabled()) {
        // For now, count images as unpainted if they are still progressively loading. We may want
        // to refine this in the future to account for the portion of the image that has painted.
        LayoutRect visibleRect = intersection(replacedContentRect, contentBoxRect);
        if (cachedImage()->isLoading() || result == ImageDrawResult::DidRequestDecoding)
            protect(page())->addRelevantUnpaintedObject(*this, visibleRect);
        else
            protect(page())->addRelevantRepaintedObject(*this, visibleRect);

        if (protect(cachedImage())->currentFrameIsComplete()) {
            if (auto styleable = Styleable::fromRenderer(*this)) {
                auto localVisibleRect = visibleRect;
                localVisibleRect.moveBy(-paintOffset);
                protect(document())->didPaintImage(styleable->element, protect(cachedImage()), localVisibleRect);
            }
        }
    }
}

void RenderImage::paint(PaintInfo& paintInfo, const LayoutPoint& paintOffset)
{
    RenderReplaced::paint(paintInfo, paintOffset);

    if (paintInfo.phase == PaintPhase::Outline)
        paintAreaElementFocusRing(paintInfo, paintOffset);
}

void RenderImage::paintAreaElementFocusRing(PaintInfo& paintInfo, const LayoutPoint& paintOffset)
{
    RefPtr areaElement = dynamicDowncast<HTMLAreaElement>(document().focusedElement());
    if (!areaElement || areaElement->imageElement() != element())
        return;

    if (document().printing() || !frame().selection().isFocusedAndActive())
        return;

    if (paintInfo.context().paintingDisabled() && !paintInfo.context().performingPaintInvalidation())
        return;

    CheckedPtr areaElementStyle = areaElement->computedStyle();
    if (!areaElementStyle)
        return;

    auto outlineWidth = Style::evaluate<float>(Style::effectiveOutlineWidth(*areaElementStyle), areaElementStyle->usedZoomForLength(), areaElementStyle->deviceScaleFactor());
    if (!outlineWidth)
        return;

    // Even if the theme handles focus ring drawing for entire elements, it won't do it for
    // an area within an image, so we don't call RenderTheme::supportsFocusRing here.
    auto path = areaElement->computePathForFocusRing(borderBoxSize());
    if (path.isEmpty())
        return;

    AffineTransform zoomTransform;
    zoomTransform.scale(style().usedZoom());
    path.transform(zoomTransform);

    auto adjustedOffset = paintOffset;
    adjustedOffset.moveBy(location());
    path.translate(toFloatSize(adjustedOffset));

    auto styleOptions = styleColorOptions(StyleColorOptionsPurpose::Rendering);
    styleOptions.add(StyleColorOptions::UseSystemAppearance);
    paintInfo.context().drawFocusRing(path, outlineWidth, RenderTheme::singleton().focusRingColor(styleOptions), style().usedZoom());
}

void RenderImage::areaElementFocusChanged(HTMLAreaElement* element)
{
    ASSERT_UNUSED(element, element->imageElement() == this->element());

    // It would be more efficient to only repaint the focus ring rectangle
    // for the passed-in area element. That would require adding functions
    // to the area element class.
    repaint();
}

RefPtr<NativeImage> RenderImage::createNativeImageAsPainted(float deviceScaleFactor, const FloatSize& maximumSize)
{
    auto contentBoxRect = this->contentBoxRect();
    if (contentBoxRect.isEmpty())
        return nullptr;

    FloatSize contentBoxSize = contentBoxRect.size();
    auto scaleFactor = deviceScaleFactor * std::min({ 1.0f, maximumSize.width() / contentBoxSize.width(), maximumSize.height() / contentBoxSize.height() });

    // FIXME: <https://webkit.org/b/329173> We should not have to hardcode the sRGB colorspace here.
    RefPtr imageBuffer = ImageBuffer::create(contentBoxRect.size(), RenderingMode::Unaccelerated, RenderingPurpose::Snapshot, scaleFactor, ColorSpace::SRGB(), PixelFormat::BGRA8);
    if (!imageBuffer)
        return nullptr;

    auto& context = imageBuffer->context();
    context.translate(-contentBoxRect.x().toFloat(), -contentBoxRect.y().toFloat());

    auto paintRect = replacedContentPaintRect();
    if (!contentBoxRect.contains(paintRect))
        context.clip(snapRectToDevicePixels(contentBoxRect, scaleFactor));

    PaintInfo paintInfo(context, LayoutRect::infiniteRect(), PaintPhase::Foreground, PaintBehavior::Snapshotting);
    if (paintIntoRect(paintInfo, snapRectToDevicePixels(paintRect, scaleFactor)) != ImageDrawResult::DidDraw)
        return nullptr;

    return ImageBuffer::sinkIntoNativeImage(WTF::move(imageBuffer));
}

ImageDrawResult RenderImage::paintIntoRect(PaintInfo& paintInfo, const FloatRect& rect)
{
    return paintIntoRect(paintInfo, rect, concreteObjectSizeForPainting());
}

ImageDrawResult RenderImage::paintIntoRect(PaintInfo& paintInfo, const FloatRect& rect, const ConcreteObjectSize& concreteObjectSize)
{
    if (isShowingMissingOrImageError() || rect.width() <= 0 || rect.height() <= 0)
        return ImageDrawResult::DidNothing;

    RefPtr styleImage = imageResource().styleImage();
    if (!styleImage || !styleImage->canDrawAtSize(*this, rect.size()))
        return ImageDrawResult::DidNothing;

#if ENABLE(AX_CUSTOM_COLOR_MODE)
    auto invertContent = [&] {
        if (styleImage->drawsSVGImage())
            return AXCustomColorModeController::shouldInvertSVGImage(*this, *styleImage) ? InvertContent::Yes : InvertContent::No;

        if (AXCustomColorModeController::shouldForceInvertBitmapImage(*this, *styleImage))
            return InvertContent::Forced;

        return AXCustomColorModeController::shouldInvertContentImage(*this, rect.size()) ? InvertContent::Yes : InvertContent::No;
    };
#endif

    ImageDrawDescriptor descriptor {
        concreteObjectSize,
        CompositeOperator::SourceOver,
        styleImage->decodingModeForImageDraw(*this, paintInfo),
        imageOrientation(),
        styleImage->interpolationQualityForImageDraw(paintInfo.context(), *this, concreteObjectSize, styleImage.get(), LayoutSize(rect.size())),
        settings().imageSubsamplingEnabled() ? AllowImageSubsampling::Yes : AllowImageSubsampling::No,
        settings().showDebugBorders() ? ShowDebugBackground::Yes : ShowDebugBackground::No,
#if ENABLE(AX_CUSTOM_COLOR_MODE)
        invertContent(),
#endif
#if USE(SKIA)
        StrictImageClamping::No,
#endif
        paintInfo.paintBehavior.contains(PaintBehavior::DrawsHDRContent) ? DrawsHDRContent::Yes : DrawsHDRContent::No,
        settings().hdrAcceleratedApplyGainMapEnabled() ? AllowAcceleratedApplyGainMap::Yes : AllowAcceleratedApplyGainMap::No,
        style().dynamicRangeLimit().toPlatformDynamicRangeLimit()
    };

    auto drawResult = ImageDrawResult::DidNothing;
#if ENABLE(MULTI_REPRESENTATION_HEIC)
    if (RefPtr cachedImage = this->cachedImage(); cachedImage && isMultiRepresentationHEIC())
        drawResult = protect(cachedImage->image())->adapter().drawMultiRepresentationHEIC(paintInfo.context(), style().fontCascade().primaryFont(), rect, descriptor);
#endif

    if (drawResult == ImageDrawResult::DidNothing)
        drawResult = styleImage->draw(paintInfo.context(), *this, descriptor, rect, FloatRect { { }, concreteObjectSize.size() });

    if (drawResult == ImageDrawResult::DidRequestDecoding)
        protect(imageResource().styleImage())->addClientWaitingForAsyncDecoding(protect(styleImageClient()));

#if USE(SYSTEM_PREVIEW)
    RefPtr imageElement = dynamicDowncast<HTMLImageElement>(element());
    if (RefPtr cachedImage = this->cachedImage(); cachedImage && imageElement && imageElement->isSystemPreviewImage() && drawResult == ImageDrawResult::DidDraw && imageElement->document().settings().systemPreviewEnabled())
        theme().paintSystemPreviewBadge(protect(cachedImage->image())->nativeImage(ImageDrawDescriptor { concreteObjectSize }), paintInfo, rect);
#endif

    if (drawResult != ImageDrawResult::DidNothing && element() && !paintInfo.context().paintingDisabled())
        protect(element())->setHasEverPaintedImages(true);

    return drawResult;
}

bool RenderImage::foregroundIsKnownToBeOpaqueInRect(const LayoutRect& localRect, unsigned maxDepthToTest) const
{
    UNUSED_PARAM(maxDepthToTest);
    return foregroundIsKnownToBeOpaque(localRect);
}

bool RenderImage::computeBackgroundIsKnownToBeObscured(const LayoutPoint& paintOffset)
{
    return uncachedBackgroundIsKnownToBeObscured(paintOffset);
}

bool RenderImage::backgroundShowsOutsideContentBox() const
{
    auto backgroundClip = style().backgroundLayers().usedFirst().clip();
    // Background paints under borders.
    if (backgroundClip == FillBox::BorderBox && style().border().hasBorder() && !borderObscuresBackground())
        return true;
    // Background shows in padding area.
    return (backgroundClip == FillBox::BorderBox || backgroundClip == FillBox::PaddingBox) && !Style::isKnownZero(style().paddingBox());
}

bool RenderImage::hasInitialObjectPosition() const
{
    return style().objectPosition() == Style::ComputedStyle::initialObjectPosition();
}

bool RenderImage::nodeAtPoint(const HitTestRequest& request, HitTestResult& result, const HitTestLocation& locationInContainer, const LayoutPoint& accumulatedOffset, HitTestAction hitTestAction)
{
    HitTestResult tempResult(result.hitTestLocation());
    bool inside = RenderReplaced::nodeAtPoint(request, tempResult, locationInContainer, accumulatedOffset, hitTestAction);

    if (tempResult.innerNode() && element()) {
        if (RefPtr map = imageMap()) {
            LayoutRect contentBox = contentBoxRect();
            float scaleFactor = 1 / style().usedZoom();
            LayoutPoint mapLocation = locationInContainer.point() - toLayoutSize(accumulatedOffset) - locationOffset() - toLayoutSize(contentBox.location());
            mapLocation.scale(scaleFactor);

            if (map->mapMouseEvent(mapLocation, contentBox.size(), tempResult))
                tempResult.setInnerNonSharedNode(protect(element()));
        }
    }

    if (!inside && request.resultIsElementList())
        result.append(tempResult, request);
    if (inside)
        result = tempResult;
    return inside;
}

bool RenderImage::styleAspectRatioIsRatio() const
{
    return style().aspectRatio().isRatio();
}

bool RenderImage::styleAspectRatioHasRatio() const
{
    return style().aspectRatio().hasRatio();
}

bool RenderImage::styleAspectRatioIsAutoAndRatio() const
{
    return style().aspectRatio().isAutoAndRatio();
}

bool RenderImage::styleDisplayIsInlineFlow() const
{
    return style().display() == Style::DisplayType::InlineFlow;
}

String RenderImage::styleContentAltText(const RenderElement& renderer)
{
    return renderer.style().content().altText();
}

HTMLImageElement* RenderImage::htmlImageElement() const
{
    return dynamicDowncast<HTMLImageElement>(element());
}

HTMLInputElement* RenderImage::htmlInputElement() const
{
    return dynamicDowncast<HTMLInputElement>(element());
}

String RenderImage::htmlImageElementAltText() const
{
    RefPtr imageElement = htmlImageElement();
    return imageElement ? String { imageElement->altText() } : String { };
}

void RenderImage::unregisterImageForSmartImageResizer()
{
#if ENABLE(SMART_IMAGE_RESIZER)
    view().unregisterImageForSmartImageResizer(*this);
#endif
}

#if ENABLE(SMART_IMAGE_RESIZER)
void RenderImage::smartImageResizerNeedsUpdate()
{
    view().setSmartImageResizerNeedsUpdate();
}
#endif

RenderReplaced* RenderImage::embeddedSVGRoot() const
{
    if (RefPtr cachedImage = this->cachedImage()) {
        if (RefPtr image = dynamicDowncast<SVGImage>(cachedImage->image()))
            return image->defaultInstanceEmbeddedSVGRoot();
    }
    return nullptr;
}

} // namespace WebCore
