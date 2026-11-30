/*
 * Copyright (C) 2003-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2008 Eric Seidel <eric@webkit.org>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "GraphicsContextCG.h"

#if USE(CG)

#include "AffineTransform.h"
#include "ARKitBadgeSystemImage.h"
#include "AppKitControlSystemImage.h"
#include "ApplePayLogoSystemImage.h"
#include "CGSubimageCacheWithTimer.h"
#include "CGUtilities.h"
#include "DisplayListRecorder.h"
#include "FloatConversion.h"
#include "Font.h"
#include "FontCascade.h"
#include "FreeformGradientRendererCPU.h"
#include "Gradient.h"
#include "GraphicsContextCGCapture.h"
#include "ImageBuffer.h"
#include "ImageOrientation.h"
#include "Logging.h"
#include "MeshGradientRendererCPU.h"
#include "NativeImage.h"
#include "Path.h"
#include "PathCG.h"
#include "Pattern.h"
#include "ShadowBlur.h"
#include "Timer.h"
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <pal/spi/cg/ImageIOSPI.h>
#include <wtf/MathExtras.h>
#include <wtf/RuntimeApplicationChecks.h>
#include <wtf/RetainPtr.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/URL.h>
#include <wtf/ZippedRange.h>
#include <wtf/text/TextStream.h>

#if ENABLE(VIDEO) && USE(AVFOUNDATION)
#include "VideoFrameCV.h"
#endif

#if ENABLE(AX_CUSTOM_COLOR_MODE)
#include <WebKitAdditions/AXCustomColorModeController.h>
#endif

#include "WebCore-Swift.h"

#include <pal/cg/CoreGraphicsSoftLink.h>

// A call to the renderer this context draws with, whichever way it's stored (GraphicsContextCG::withSwiftRenderer()).
#define SWIFT_RENDERER(call) withSwiftRenderer([&](auto& renderer) { return renderer.call; })

#if USE(APPLE_INTERNAL_SDK) && __has_include(<WebKitAdditions/IOSurfaceAdditionsBefore.mm>)
#include <WebKitAdditions/IOSurfaceAdditionsBefore.mm>
#endif

#ifndef CGIOSurfaceContextUsingWebKitBehavior
static inline bool CGIOSurfaceContextUsingWebKitBehavior(CGContextRef)
{
    return false;
}
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(GraphicsContextCG);

#if ASSERT_ENABLED
#define CAPTURE(call) \
    GraphicsContextCGCapture::Scope captureScope(m_capture.get()); \
    if (auto* capture = captureScope.outermost()) \
        capture->call
#else
#define CAPTURE(call)
#endif

static void setCGFillColor(CGContextRef context, const Color& color, const ColorSpace& colorSpace)
{
    CGContextSetFillColorWithColor(context, cachedCGColorInDestinationStandardRange(color, colorSpace).get());
}

CGAffineTransform getUserToBaseCTM(CGContextRef context)
{
    return CGAffineTransformConcat(CGContextGetCTM(context), CGAffineTransformInvert(CGContextGetBaseCTM(context)));
}

CGFloat singularValue(const CGAffineTransform& userToBaseCTM, SingularValueSelection selection)
{
    CGFloat A = userToBaseCTM.a * userToBaseCTM.a + userToBaseCTM.b * userToBaseCTM.b;
    CGFloat B = userToBaseCTM.a * userToBaseCTM.c + userToBaseCTM.b * userToBaseCTM.d;
    CGFloat D = userToBaseCTM.c * userToBaseCTM.c + userToBaseCTM.d * userToBaseCTM.d;
    CGFloat discriminant = sqrt(4 * B * B + (A - D) * (A - D));
    if (selection == SingularValueSelection::Smallest)
        discriminant = -discriminant;
    return narrowPrecisionToCGFloat(sqrt(0.5 * ((A + D) + discriminant)));
}

static InterpolationQuality coreInterpolationQuality(CGContextRef context)
{
    switch (CGContextGetInterpolationQuality(context)) {
    case kCGInterpolationDefault:
        return InterpolationQuality::Default;
    case kCGInterpolationNone:
        return InterpolationQuality::DoNotInterpolate;
    case kCGInterpolationLow:
        return InterpolationQuality::Low;
    case kCGInterpolationMedium:
        return InterpolationQuality::Medium;
    case kCGInterpolationHigh:
        return InterpolationQuality::High;
    }
    return InterpolationQuality::Default;
}

static void setCGContextPath(CGContextRef context, const Path& path)
{
    CGContextBeginPath(context);
    addToCGContextPath(context, path);
}

static FloatRect strokedPathBoundingBox(CGContextRef context, NOESCAPE const Invocable<void()> auto& addPathAndStrokeStyle)
{
    CGContextStateSaver stateSaver(context);
    addPathAndStrokeStyle();
    CGContextReplacePathWithStrokedPath(context);
    FloatRect bounds = CGContextGetPathBoundingBox(context);
    CGContextBeginPath(context);
    return bounds;
}

static CGRendererGradientGeometry gradientGeometry(const Gradient& gradient)
{
    CGRendererGradientGeometry geometry { };
    geometry.spreadMethod = static_cast<uint8_t>(gradient.spreadMethod());
    WTF::switchOn(gradient.data(),
        [&](const Gradient::LinearData& data) {
            geometry.kind = 0;
            geometry.x0 = data.point0.x();
            geometry.y0 = data.point0.y();
            geometry.x1 = data.point1.x();
            geometry.y1 = data.point1.y();
        },
        [&](const Gradient::RadialData& data) {
            geometry.kind = 1;
            geometry.x0 = data.point0.x();
            geometry.y0 = data.point0.y();
            geometry.x1 = data.point1.x();
            geometry.y1 = data.point1.y();
            geometry.startRadius = data.startRadius;
            geometry.endRadius = data.endRadius;
            geometry.aspectRatio = data.aspectRatio;
        },
        [&](const Gradient::ConicData& data) {
            geometry.kind = 2;
            geometry.x0 = data.point0.x();
            geometry.y0 = data.point0.y();
            geometry.angleRadians = data.angleRadians;
        });
    return geometry;
}

#if !HAVE(CGSTYLE_FIXES_DROP_SHADOW_BLUR)
// Older transparency layers are bounded by the clip, so content outside of it would lose its shadow.
void GraphicsContextCG::paintGradientInCGLayer(const Gradient& gradient, const AffineTransform& gradientSpaceTransform, const FloatRect& contentBounds, NOESCAPE const Invocable<void(CGContextRef)> auto& clip)
{
    FloatRect layerBounds = enclosingIntRect(contentBounds);
    if (layerBounds.isEmpty())
        return;

    const RetainPtr<CGContextRef>& context = contextForDraw();
    FloatSize layerSize = getCTM().mapSize(layerBounds.size());
    RetainPtr layer = adoptCF(CGLayerCreateWithContext(context.get(), layerSize, 0));
    RetainPtr layerContext = CGLayerGetContext(layer.get());

    CGContextScaleCTM(layerContext.get(), layerSize.width() / layerBounds.width(), layerSize.height() / layerBounds.height());
    CGContextTranslateCTM(layerContext.get(), -layerBounds.x(), -layerBounds.y());
    clip(layerContext.get());
    CGContextConcatCTM(layerContext.get(), gradientSpaceTransform);
    if (RetainPtr platformGradient = gradient.platformGradient())
        CGRendererCore::paintGradient(layerContext.get(), platformGradient.get(), gradientGeometry(gradient));
    CGContextDrawLayerInRect(context.get(), layerBounds, layer.get());
}
#endif

void GraphicsContextCG::paintGradientInClip(const Gradient& gradient, const AffineTransform& gradientSpaceTransform, NOESCAPE const Invocable<FloatRect()> auto& computeContentBounds, NOESCAPE const Invocable<void(CGContextRef)> auto& clip)
{
    bool hasDropShadow = this->hasDropShadow();
#if !HAVE(CGSTYLE_FIXES_DROP_SHADOW_BLUR)
    if (hasDropShadow) {
        paintGradientInCGLayer(gradient, gradientSpaceTransform, computeContentBounds(), clip);
        return;
    }
#endif

    const RetainPtr<CGContextRef>& context = contextForDraw();

    if (hasDropShadow)
        CGRendererBeginGradientShadowLayer(context.get(), boundsIncludingDropShadow(computeContentBounds()));
    {
        CGContextStateSaver stateSaver(context.get());
        clip(context.get());
        CGContextConcatCTM(context.get(), gradientSpaceTransform);
        if (RetainPtr platformGradient = gradient.platformGradient(Gradient::paintColorSpace(*this)))
            CGRendererCore::paintGradient(context.get(), platformGradient.get(), gradientGeometry(gradient));
    }
    if (hasDropShadow)
        CGRendererEndGradientShadowLayer(context.get());
}

static void drawPathWithCGContext(CGContextRef context, CGPathDrawingMode drawingMode, const Path& path)
{
    CGContextDrawPathDirect(context, drawingMode, protect(path.platformPath()), nullptr);
}

static RenderingMode renderingModeForCGContext(CGContextRef cgContext, GraphicsContextCG::CGContextSource source)
{
    if (!cgContext)
        return RenderingMode::Unaccelerated;
    auto type = CGContextGetType(cgContext);
    if (type == kCGContextTypeIOSurface || (source == GraphicsContextCG::CGContextFromCALayer && type == kCGContextTypeUnknown))
        return RenderingMode::Accelerated;
    if (type == kCGContextTypePDF)
        return RenderingMode::PDFDocument;
    return RenderingMode::Unaccelerated;
}

static GraphicsContext::IsDeferred isDeferredForCGContext(CGContextRef cgContext)
{
    if (!cgContext || CGContextGetType(cgContext) == kCGContextTypeBitmap)
        return GraphicsContext::IsDeferred::No;
    // Other CGContexts are deferred (iosurface, display list) or potentially deferred.
    return GraphicsContext::IsDeferred::Yes;
}

// The one place that reaches the renderer, which is stored in place. Lent, it is a Swift receiver's until the lend ends
// (SwiftRendererLend).
template<typename Function> decltype(auto) GraphicsContextCG::withSwiftRenderer(Function&& function) const
{
    RELEASE_ASSERT(m_swiftRendererState == SwiftRendererState::InPlace);
    return function(*std::launder(reinterpret_cast<CGRendererCore*>(m_swiftRendererStorage)));
}

GraphicsContextCG::GraphicsContextCG(CGContextRef cgContext, CGContextSource source, std::optional<RenderingMode> knownRenderingMode, AllowsShadowBlur allowsShadowBlur)
    : GraphicsContext(isDeferredForCGContext(cgContext), GraphicsContextState::basicChangeFlags, coreInterpolationQuality(cgContext))
    , m_cgContext(cgContext)
    , m_renderingMode(knownRenderingMode.value_or(renderingModeForCGContext(cgContext, source)))
    , m_isLayerCGContext(source == GraphicsContextCG::CGContextFromCALayer)
    , m_allowsShadowBlur(allowsShadowBlur == AllowsShadowBlur::Yes)
    , m_swiftRendererState(SwiftRendererState::InPlace)
{
    // Exact where pointers are 8 bytes, so that the storage doesn't outgrow the struct; with 4-byte pointers the struct is smaller.
#if CPU(ADDRESS64)
    static_assert(sizeof(CGRendererCore) == swiftRendererSize);
#else
    static_assert(sizeof(CGRendererCore) <= swiftRendererSize);
#endif
    static_assert(alignof(CGRendererCore) <= 8);
    auto makeRenderer = [&](CGContextRef context, bool isUnaccelerated, bool isPDFContext, bool strokesArcsLikeFills) {
        new (m_swiftRendererStorage) CGRendererCore(CGRendererCore::init(context, isUnaccelerated, isPDFContext, strokesArcsLikeFills, m_allowsShadowBlur, imageInterpolationQuality()));
    };
    if (!cgContext) {
        // An invalid context draws nothing: its renderer draws into a stand-in.
        RetainPtr standIn = adoptCF(CGBitmapContextCreate(nullptr, 1, 1, 8, 4, sRGBColorSpaceSingleton(), static_cast<uint32_t>(kCGImageAlphaPremultipliedFirst) | static_cast<uint32_t>(kCGBitmapByteOrder32Little)));
        makeRenderer(standIn.get(), true, false, false);
        return;
    }
    makeRenderer(cgContext, m_renderingMode == RenderingMode::Unaccelerated, CGContextGetType(cgContext) == kCGContextTypePDF, CGIOSurfaceContextUsingWebKitBehavior(cgContext));
#if ASSERT_ENABLED
    m_capture = GraphicsContextCGCapture::createIfEnabled(cgContext, m_renderingMode, m_isLayerCGContext);
#endif
}

GraphicsContextCG::~GraphicsContextCG()
{
    RELEASE_ASSERT(!m_swiftRendererLenders);
    withSwiftRenderer([](auto& renderer) {
        std::destroy_at(&renderer);
    });
}

void GraphicsContextCG::addSwiftRendererLender()
{
    // WebKit's generated header passes the renderer to Swift with a stand-in for this helper
    // (WebKit/Shared/WebCoreSwiftForWebKit.h), which takes its storage to be the object itself.
    auto* core = std::launder(reinterpret_cast<CGRendererCore*>(m_swiftRendererStorage));
    RELEASE_ASSERT(_impl::_impl_CGRendererCore::getOpaquePointer(*core) == reinterpret_cast<char*>(core));
    ++m_swiftRendererLenders;
    SWIFT_RENDERER(setGradientColorSpace(CGRendererGradientColorSpace { Gradient::paintColorSpace(*this) }));
    SWIFT_RENDERER(setDestinationColorSpace(CGRendererDestinationColorSpace { colorSpace() }));
}

bool GraphicsContextCG::applyReceiverMessageForTesting(const CGRendererReceiverTestMessage& message, const Path* path, CGImageRef image)
{
    // What a lender's registration gives the renderer (addSwiftRendererLender()).
    SWIFT_RENDERER(setGradientColorSpace(CGRendererGradientColorSpace { Gradient::paintColorSpace(*this) }));
    SWIFT_RENDERER(setDestinationColorSpace(CGRendererDestinationColorSpace { colorSpace() }));
    RetainPtr<CGPathRef> platformPath = path ? path->platformPath() : nullptr;
    bool handled;
    {
        auto lend = lendSwiftRenderer(*this);
        handled = lend.state().applyReceiverMessageForTesting(message, platformPath.get(), image);
    }
    if (handled)
        return true;
    FloatRect rect { message.values[0], message.values[1], message.values[2], message.values[3] };
    switch (static_cast<ReceiverMessageForTesting>(message.message)) {
    case ReceiverMessageForTesting::FillRect:
        fillRect(rect, message.integers[0] ? RequiresClipToRect::Yes : RequiresClipToRect::No);
        break;
    case ReceiverMessageForTesting::FillEllipse:
        fillEllipse(rect);
        break;
    case ReceiverMessageForTesting::StrokeRect:
        strokeRect(rect, message.values[4]);
        break;
    case ReceiverMessageForTesting::StrokeEllipse:
        strokeEllipse(rect);
        break;
    default:
        return false;
    }
    return true;
}

RefPtr<NativeImage> GraphicsContextCG::nativeImageForSwiftReceiver(ImageBuffer& imageBuffer)
{
    return nativeImageForDrawing(imageBuffer);
}

static thread_local GraphicsContextCG* currentSwiftReplayContext;

GraphicsContextCG* GraphicsContextCG::exchangeSwiftReplayContext(GraphicsContextCG* context)
{
    return std::exchange(currentSwiftReplayContext, context);
}

GraphicsContextCG* GraphicsContextCG::swiftReplayContext()
{
    return currentSwiftReplayContext;
}

unsigned GraphicsContextCG::rendererSavedLevelCountForTesting() const
{
    return SWIFT_RENDERER(savedLevelCount());
}

void GraphicsContextCG::removeSwiftRendererLender()
{
    RELEASE_ASSERT(m_swiftRendererLenders);
    --m_swiftRendererLenders;
}

bool GraphicsContextCG::hasPlatformContext() const
{
    return true;
}

const RetainPtr<CGContextRef>& GraphicsContextCG::contextForState() const
{
    ASSERT(m_cgContext);
    return m_cgContext;
}

const ColorSpace& GraphicsContextCG::colorSpace() const
{
    if (m_colorSpace)
        return *m_colorSpace;

    const RetainPtr<CGContextRef>& context = contextForDraw();
    RetainPtr<CGColorSpaceRef> colorSpace;

    // FIXME: Need to handle kCGContextTypePDF.
    auto contextType = CGContextGetType(context);
    if (contextType == kCGContextTypeIOSurface)
        colorSpace = CGIOSurfaceContextGetColorSpace(context);
    else if (contextType == kCGContextTypeBitmap)
        colorSpace = CGBitmapContextGetColorSpace(context);
    else
        colorSpace = CGContextGetColorSpace(context);

    // FIXME: Need to ASSERT(colorSpace). For now fall back to sRGB if colorSpace is nil.
    m_colorSpace = colorSpace ? ColorSpace(colorSpace) : ColorSpace::SRGB();
    return *m_colorSpace;
}

// The renderer's top saved level (CGRendererCore::savedLevelKind()).
enum class SwiftRendererSavedLevel : uint8_t { None, Save, TransparencyLayer, ReceiverSave, ReceiverTransparencyLayer, Transform, ReceiverTransform };

static bool isReceiverLevel(SwiftRendererSavedLevel level)
{
    return level == SwiftRendererSavedLevel::ReceiverSave || level == SwiftRendererSavedLevel::ReceiverTransparencyLayer || level == SwiftRendererSavedLevel::ReceiverTransform;
}

static GraphicsContextState::Purpose purposeOfReceiverLevel(SwiftRendererSavedLevel level)
{
    switch (level) {
    case SwiftRendererSavedLevel::ReceiverTransparencyLayer:
        return GraphicsContextState::Purpose::TransparencyLayer;
    case SwiftRendererSavedLevel::ReceiverTransform:
        return GraphicsContextState::Purpose::Transform;
    default:
        return GraphicsContextState::Purpose::SaveRestore;
    }
}

void GraphicsContextCG::save(GraphicsContextState::Purpose purpose)
{
    CAPTURE(save(purpose));
    // Apply the state before saving, so that the state pushed on the stack describes the gstate
    // saved below. This has to happen before GraphicsContext::save(), because
    // Purpose::TransparencyLayer resets the properties CG resets for a layer without marking them
    // as changed, and a pending change to them would otherwise reach the context as the reset
    // value instead of the value the layer has to be composited with.
    updatePlatformContextStateIfNeeded();
    ensureStateIsCurrent();
    GraphicsContext::save(purpose);
    SWIFT_RENDERER(save(purpose == GraphicsContextState::Purpose::TransparencyLayer));
}

bool GraphicsContextCG::restore(GraphicsContextState::Purpose purpose)
{
    CAPTURE(restore(purpose));
    ensureStateIsCurrent();
    // A level that only a Swift receiver saved is the renderer's alone.
    auto level = static_cast<SwiftRendererSavedLevel>(SWIFT_RENDERER(savedLevelKind()));
    if (isReceiverLevel(level)) {
        if (purpose != purposeOfReceiverLevel(level))
            return false;
        if (purpose == GraphicsContextState::Purpose::Transform)
            return restoreTransform();
        if (purpose == GraphicsContextState::Purpose::SaveRestore)
            SWIFT_RENDERER(restore());
        else
            SWIFT_RENDERER(endTransparencyLayer());
        m_stateIsStale = true;
        // GraphicsContext's state may hold a gradient or pattern that the level had, which goes now, as with C++'s own levels.
        ensureStateIsCurrent();
        return true;
    }

    if (!canRestore(purpose))
        return false;

    if (purpose == GraphicsContextState::Purpose::Transform)
        return restoreTransform();

    GraphicsContext::restore(purpose);
    SWIFT_RENDERER(restore());
    return true;
}

void GraphicsContextCG::saveTransform()
{
    CAPTURE(unsupported("saveTransform"_s));
    ensureStateIsCurrent();
    GraphicsContext::save(GraphicsContextState::Purpose::Transform);
    SWIFT_RENDERER(saveTransform());
}

// The renderer restores the CTM, which GraphicsContext's state doesn't hold for a platform context.
bool GraphicsContextCG::restoreTransform()
{
    CAPTURE(unsupported("restoreTransform"_s));
    ensureStateIsCurrent();
    auto level = static_cast<SwiftRendererSavedLevel>(SWIFT_RENDERER(savedLevelKind()));
    if (level == SwiftRendererSavedLevel::ReceiverTransform) {
        SWIFT_RENDERER(restoreTransform());
        return true;
    }
    if (isReceiverLevel(level) || !canRestore(GraphicsContextState::Purpose::Transform))
        return false;
    GraphicsContext::restore(GraphicsContextState::Purpose::Transform);
    SWIFT_RENDERER(restoreTransform());
    return true;
}

void GraphicsContextCG::unwindStateStack()
{
    ensureStateIsCurrent();
    for (auto levels = SWIFT_RENDERER(savedLevelCount()); levels; --levels) {
        switch (static_cast<SwiftRendererSavedLevel>(SWIFT_RENDERER(savedLevelKind()))) {
        case SwiftRendererSavedLevel::None:
            break;
        case SwiftRendererSavedLevel::Save:
        case SwiftRendererSavedLevel::ReceiverSave:
            restore(GraphicsContextState::Purpose::SaveRestore);
            continue;
        case SwiftRendererSavedLevel::TransparencyLayer:
        case SwiftRendererSavedLevel::ReceiverTransparencyLayer:
            endTransparencyLayer();
            continue;
        case SwiftRendererSavedLevel::Transform:
        case SwiftRendererSavedLevel::ReceiverTransform:
            restoreTransform();
            continue;
        }
        break;
    }
    GraphicsContext::unwindStateStack();
}

void GraphicsContextCG::updateStaleState()
{
    m_stateIsStale = false;
    if (!SWIFT_RENDERER(hasStaleStateForCxx()))
        return;
    CGRendererStateSnapshot snapshot { };
    SWIFT_RENDERER(takeStaleStateForCxx(snapshot));
    // Levels that C++ saved and a Swift receiver has restored in the renderer.
    for (auto restores = snapshot.pendingCxxRestores; restores && stackSize(); --restores)
        GraphicsContext::restore(m_state.purpose());
    auto properties = GraphicsContextState::ChangeFlags::fromRaw(snapshot.staleProperties);
    if (properties)
        updateStateFromSwiftRenderer(snapshot, properties);
}

void GraphicsContextCG::drawNativeImage(const NativeImage& nativeImage, const FloatRect& destRect, const FloatRect& srcRect, RasterDrawingOptions options)
{
    CAPTURE(drawNativeImage(nativeImage, destRect, srcRect, options));
    updatePlatformContextStateIfNeeded();
    auto image = nativeImage.platformImage();
    if (!image)
        return;
    auto imageSize = nativeImage.size();
    CGRendererImageFacts facts { };
    facts.width = imageSize.width();
    facts.height = imageSize.height();
    facts.headroom = nativeImage.headroom();
    facts.resolutionScale = 1;
    facts.found = true;
    CGRendererSetInvertColorMatrix(nativeImage, srcRect, options, facts);
    SWIFT_RENDERER(drawNativeImage(image.get(), facts, destRect, srcRect, CGRendererImageOptionsFor(options)));
}

static CGRendererColorData colorData(const Color&);
static Color colorFromData(const CGRendererColorData&);
static FloatRect boundsIncludingDropShadowOf(CGContextRef, const GraphicsDropShadow&, bool shadowsIgnoreTransforms, const FloatRect&);

} // namespace WebCore

void CGRendererColorValueOf(const WebCore::Color& color, CGRendererColorValue& value)
{
    value = { };
    value.isVisible = color.isVisible();
    value.data = WebCore::colorData(color);
    if (auto packedColor = color.tryGetAsPackedInline()) {
        value.isPacked = true;
        value.packedColor = packedColor->value;
    }
}

CGColorRef CGRendererCopyCGColorForData(const CGRendererColorData& data, const CGRendererDestinationColorSpace& colorSpace)
{
    return WebCore::cachedCGColorInDestinationStandardRange(WebCore::colorFromData(data), colorSpace.colorSpace().value_or(WebCore::ColorSpace::SRGB())).leakRef();
}

CGColorRef CGRendererCopyCachedCGColorForData(const CGRendererColorData& data)
{
    return WebCore::cachedCGColor(WebCore::colorFromData(data)).leakRef();
}

CTFontRef CGRendererGlyphFontFactsOf(const WebCore::FontBase& font, CGRendererGlyphFontFacts& facts)
{
    using namespace WebCore;
    facts = { };
    const auto& platformData = font.platformData();
    CTFontRef ctFont = platformData.ctFont();
    if (!ctFont)
        return nullptr;
    static const CGAffineTransform verticalTranslationMatrix = computeBaseVerticalTextMatrix(computeBaseOverallTextMatrix(std::nullopt));
    bool isVertical = platformData.orientation() == FontOrientation::Vertical;
    facts = {
        computeTextMatrix(font), verticalTranslationMatrix, platformData.size(), font.syntheticBoldOffset(),
        isVertical ? font.fontMetrics().ascent(FontBaseline::Ideographic) - font.fontMetrics().ascent() : 0,
        isVertical, platformData.isColorBitmapFont(), font.allowsAntialiasing(), isInGPUProcess() && font.hasComplexColorFormatGlyphTables(),
        platformData.size() != 0
    };
    return ctFont;
}

CGColorRef CGRendererCopyGlyphShadowColor(const CGRendererColorValue& shadowColor, const CGRendererColorValue& fillColor, const CGRendererDestinationColorSpace& colorSpace)
{
    auto color = CGRendererColorFromValue(shadowColor).colorWithAlphaMultipliedBy(CGRendererColorFromValue(fillColor).alphaAsFloat());
    return WebCore::cachedCGColorInDestinationStandardRange(color, colorSpace.colorSpace().value_or(WebCore::ColorSpace::SRGB())).leakRef();
}

WebCore::Color CGRendererColorFromValue(const CGRendererColorValue& value)
{
    if (value.data.form)
        return WebCore::colorFromData(value.data);
    if (value.isPacked)
        return WebCore::Color { WebCore::asSRGBA(WebCore::PackedColor::RGBA { value.packedColor }) };
    return WebCore::colorFromData(value.data);
}

void CGRendererShadowValuesOf(const WebCore::GraphicsDropShadow& shadow, CGRendererShadowValues& values, CGRendererColorData& color)
{
    auto packedColor = shadow.color.tryGetAsPackedInline();
    values = {
        shadow.offset.width(), shadow.offset.height(), shadow.radius, shadow.opacity,
        packedColor ? packedColor->value : 0, shadow.color.isValid(), shadow.color.isVisible(), shadow.radiusMode == WebCore::ShadowRadiusMode::Legacy
    };
    color = WebCore::colorData(shadow.color);
}

WebCore::GraphicsDropShadow CGRendererDropShadowFromValues(const CGRendererShadowValues& values, const CGRendererColorData& color)
{
    return { { values.width, values.height }, values.radius, WebCore::colorFromData(color), values.legacyRadius ? WebCore::ShadowRadiusMode::Legacy : WebCore::ShadowRadiusMode::Default, values.opacity };
}

CGColorRef CGRendererCopyShadow(const WebCore::GraphicsContextCG& context, const WebCore::GraphicsDropShadow& shadow, CGRendererShadowValues& values, CGRendererColorData& color)
{
    CGRendererShadowValuesOf(shadow, values, color);
    if (color.form != 2) {
        color = { };
        return nullptr;
    }
    return WebCore::cachedCGColorInDestinationStandardRange(shadow.color, context.colorSpace()).leakRef();
}

CGRendererImageOptions CGRendererImageOptionsFor(WebCore::RasterDrawingOptions options)
{
#if HAVE(SUPPORT_HDR_DISPLAY_APIS)
    bool limitsDynamicRange = options.dynamicRangeLimit() == WebCore::PlatformDynamicRangeLimit::standard() && options.drawsHDRContent() == WebCore::DrawsHDRContent::Yes;
#else
    bool limitsDynamicRange = false;
#endif
    return { options.compositeOperator(), options.blendMode(), options.interpolationQuality(), static_cast<uint8_t>(options.orientation().orientation()), options.headroom(), options.dynamicRangeLimit().value(), limitsDynamicRange };
}

void CGRendererSetInvertColorMatrix(const WebCore::NativeImage& nativeImage, const WebCore::FloatRect& sourceRect, WebCore::RasterDrawingOptions options, CGRendererImageFacts& facts)
{
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
    facts.invertsContent = false;
#if ENABLE(AX_CUSTOM_COLOR_MODE)
    auto invertContent = options.invertContent();
    if (invertContent != WebCore::InvertContent::Yes && invertContent != WebCore::InvertContent::Forced)
        return;
    auto colorMatrix = [&] -> std::optional<WebCore::GraphicsColorMatrix> {
        if (invertContent == WebCore::InvertContent::Forced)
            return WebCore::AXCustomColorModeController::colorPreservingInvertMatrix();
        auto normalizedSourceRect = options.orientation() == WebCore::ImageOrientation::Orientation::None ? std::optional { WebCore::normalizeRect(sourceRect) } : std::nullopt;
        return WebCore::AXCustomColorModeController::colorMatrixForImageInversion(nativeImage.paintTimeTransformation(normalizedSourceRect));
    }();
    if (!colorMatrix)
        return;
    facts.invertsContent = true;
    for (auto [destination, source] : zippedRange(facts.invertColorMatrix.values, colorMatrix->values))
        destination = source;
#else
    UNUSED_PARAM(nativeImage);
    UNUSED_PARAM(sourceRect);
    UNUSED_PARAM(options);
#endif
#else
    UNUSED_PARAM(nativeImage);
    UNUSED_PARAM(sourceRect);
    UNUSED_PARAM(options);
    UNUSED_PARAM(facts);
#endif
}

static CGImageRef copyImage(const WebCore::NativeImage& image, CGRendererImageFacts& facts)
{
    auto size = image.size();
    facts.width = size.width();
    facts.height = size.height();
    facts.headroom = image.headroom();
    return image.platformImage().leakRef();
}

static WebCore::GraphicsContextCG& drawingContext(WebCore::ImageBuffer* target)
{
    if (!target) {
        auto* replayContext = WebCore::GraphicsContextCG::swiftReplayContext();
        RELEASE_ASSERT(replayContext);
        return *replayContext;
    }
    auto& context = target->context();
    // Only a GraphicsContextCG lends a Swift renderer.
    RELEASE_ASSERT(context.canLendSwiftRenderer());
    return static_cast<WebCore::GraphicsContextCG&>(context);
}

CGImageRef CGRendererCopyImageBufferImageForDrawing(WebCore::ImageBuffer* target, WebCore::ImageBuffer& imageBuffer, const WebCore::FloatRect& scaledSourceRect, WebCore::RasterDrawingOptions options, CGRendererImageFacts& facts)
{
    RefPtr image = drawingContext(target).nativeImageForSwiftReceiver(imageBuffer);
    if (!image)
        return nullptr;
    CGRendererSetInvertColorMatrix(*image, scaledSourceRect, options, facts);
    return copyImage(*image, facts);
}

CGImageRef CGRendererCopyFreeformGradientImage(const WebCore::FreeformGradient& gradient, CGAffineTransform deviceTransform, const CGRendererDestinationColorSpace& destinationColorSpace, CGSize destinationSize, CGRendererImageFacts& facts, CGRendererImageOptions& options)
{
    options = CGRendererImageOptionsFor({ });
    float scale;
    auto pixelSize = WebCore::FreeformGradientRenderer::pixelSize(WebCore::AffineTransform { deviceTransform }, WebCore::FloatSize { destinationSize }, scale);
    if (pixelSize.isEmpty())
        return nullptr;
    auto& contextColorSpace = destinationColorSpace.colorSpace() ? *destinationColorSpace.colorSpace() : WebCore::ColorSpace::SRGB();
    RefPtr image = WebCore::FreeformGradientRendererCPU { }.renderedImage(gradient, pixelSize, scale, contextColorSpace, [](const WebCore::IntSize& size, const WebCore::ColorSpace& colorSpace, WebCore::PixelFormat pixelFormat) {
        return WebCore::ImageBuffer::create(size, WebCore::RenderingMode::Unaccelerated, WebCore::RenderingPurpose::Unspecified, 1, colorSpace, WebCore::ImageBufferFormat { pixelFormat });
    });
    if (!image)
        return nullptr;
    return copyImage(*image, facts);
}

CGImageRef CGRendererCopyMeshGradientImage(const WebCore::MeshGradient& gradient, CGAffineTransform deviceTransform, const CGRendererDestinationColorSpace& destinationColorSpace, CGSize destinationSize, CGRendererImageFacts& facts, CGRendererImageOptions& options)
{
    options = CGRendererImageOptionsFor({ });
    float scale;
    auto pixelSize = WebCore::MeshGradientRenderer::pixelSize(WebCore::AffineTransform { deviceTransform }, WebCore::FloatSize { destinationSize }, scale);
    if (pixelSize.isEmpty())
        return nullptr;
    auto& contextColorSpace = destinationColorSpace.colorSpace() ? *destinationColorSpace.colorSpace() : WebCore::ColorSpace::SRGB();
    RefPtr image = WebCore::MeshGradientRendererCPU { }.renderedImage(gradient, pixelSize, scale, contextColorSpace, [](const WebCore::IntSize& size, const WebCore::ColorSpace& colorSpace, WebCore::PixelFormat pixelFormat) {
        return WebCore::ImageBuffer::create(size, WebCore::RenderingMode::Unaccelerated, WebCore::RenderingPurpose::Unspecified, 1, colorSpace, WebCore::ImageBufferFormat { pixelFormat });
    });
    if (!image)
        return nullptr;
    return copyImage(*image, facts);
}

#if ENABLE(VIDEO) && USE(AVFOUNDATION)
CGImageRef CGRendererCopyVideoFrameImage(CVPixelBufferRef pixelBuffer, const MediaTime& presentationTime, bool isMirrored, WebCore::VideoFrameRotation rotation, const WebCore::PlatformVideoColorSpace& colorSpace, bool ignoresAlpha, CGRendererImageFacts& facts, bool& hasAlpha)
{
    hasAlpha = false;
    Ref videoFrame = WebCore::VideoFrameCV::create(presentationTime, isMirrored, rotation, RetainPtr { pixelBuffer }, WebCore::PlatformVideoColorSpace { colorSpace }, ignoresAlpha ? WebCore::VideoFrameCV::ShouldIgnoreAlpha::Yes : WebCore::VideoFrameCV::ShouldIgnoreAlpha::No);
    RefPtr image = videoFrame->copyNativeImage();
    if (!image)
        return nullptr;
    hasAlpha = image->hasAlpha();
    return copyImage(*image, facts);
}
#endif

CGImageRef CGRendererCopyImageBufferImage(WebCore::ImageBuffer& imageBuffer, float& headroom)
{
    RefPtr nativeImage = imageBuffer.createNativeImageReference();
    if (!nativeImage)
        return nullptr;
    headroom = nativeImage->headroom();
    return RetainPtr { nativeImage->platformImage() }.leakRef();
}

CGRendererBrushSource::CGRendererBrushSource()
    : m_gradientSpaceTransform(CGAffineTransformIdentity)
{
}

CGRendererBrushSource::CGRendererBrushSource(const WebCore::SourceBrush& brush)
    : m_gradient(brush.gradient())
    , m_gradientSpaceTransform(brush.gradientSpaceTransform())
    , m_pattern(brush.pattern())
{
}

CGRendererBrushSource::CGRendererBrushSource(const CGRendererBrushSource&) = default;
CGRendererBrushSource& CGRendererBrushSource::operator=(const CGRendererBrushSource&) = default;
CGRendererBrushSource::~CGRendererBrushSource() = default;

CGRendererBrushSource::CGRendererBrushSource(Ref<const WebCore::Gradient>&& gradient, const WebCore::AffineTransform& spaceTransform)
    : m_gradient(WTF::move(gradient))
    , m_gradientSpaceTransform(spaceTransform)
{
}

CGRendererBrushSource::CGRendererBrushSource(Ref<const WebCore::Pattern>&& pattern)
    : m_gradientSpaceTransform(CGAffineTransformIdentity)
    , m_pattern(WTF::move(pattern))
{
}

CGRendererBrushSource CGRendererGradientBrushSource(const WebCore::Gradient& gradient, const WebCore::AffineTransform& spaceTransform)
{
    return { Ref { gradient }, spaceTransform };
}

CGRendererBrushSource CGRendererNativeImagePatternBrushSource(WebCore::NativeImage& tileImage, const WebCore::PatternParameters& parameters)
{
    return CGRendererBrushSource { WebCore::Pattern::create({ Ref { tileImage } }, parameters) };
}

CGRendererBrushSource CGRendererImageBufferPatternBrushSource(WebCore::ImageBuffer& tileImageBuffer, const WebCore::PatternParameters& parameters)
{
    return CGRendererBrushSource { WebCore::Pattern::create({ Ref { tileImageBuffer } }, parameters) };
}

CFURLRef CGRendererCopyURL(const URL& link)
{
    return link.createCFURL().leakRef();
}

WebCore::FloatRect CGRendererRectOfRoundedRect(const WebCore::FloatRoundedRect& rect)
{
    return rect.rect();
}

uint8_t CGRendererTextDrawingModeValue(WebCore::TextDrawingModeFlags mode)
{
    return mode.toRaw();
}

CGGradientRef CGRendererCopyBrushGradient(const CGRendererBrushSource& source, const CGRendererGradientColorSpace& colorSpace, CGRendererGradientGeometry& geometry, CGAffineTransform& spaceTransform)
{
    RefPtr gradient = source.m_gradient;
    if (!gradient)
        return nullptr;
    geometry = WebCore::gradientGeometry(*gradient);
    spaceTransform = source.m_gradientSpaceTransform;
    return RetainPtr { gradient->platformGradient(colorSpace.m_colorSpace) }.leakRef();
}

bool CGRendererPaintsGradientShadowsInLayer()
{
#if HAVE(CGSTYLE_FIXES_DROP_SHADOW_BLUR)
    return false;
#else
    return true;
#endif
}

CGRect CGRendererBoundsIncludingDropShadow(CGContextRef context, float offsetWidth, float offsetHeight, float radius, bool shadowsIgnoreTransforms, CGRect bounds)
{
    return WebCore::boundsIncludingDropShadowOf(context, WebCore::GraphicsDropShadow { { offsetWidth, offsetHeight }, radius, { } }, shadowsIgnoreTransforms, bounds);
}

void CGRendererBeginGradientShadowLayer(CGContextRef context, CGRect layerBounds)
{
    // The clip has to be applied inside the transparency layer, otherwise it would also clip away the shadow.
    // Passing the content bounds to CGContextBeginTransparencyLayerWithRect() would lose the shadow of content
    // outside the clip (rdar://190563103), so bound the layer with a clip covering the content and its shadow.
    CGContextSaveGState(context);
    CGContextClipToRect(context, layerBounds);
    CGContextBeginTransparencyLayer(context, nullptr);
#if !HAVE(FIX_FOR_RADAR_190563103)
    // FIXME: Remove this workaround once the system framework rdar://190563103 is fixed.
    CGContextClearRect(context, layerBounds);
#endif
}

void CGRendererEndGradientShadowLayer(CGContextRef context)
{
    CGContextEndTransparencyLayer(context);
    CGContextRestoreGState(context);
}

CGRect CGRendererStrokedPathBounds(CGContextRef context, const WebCore::Path& path)
{
    return WebCore::strokedPathBoundingBox(context, [&] {
        WebCore::setCGContextPath(context, path);
    });
}

void CGRendererClipToStrokedPath(CGContextRef context, const WebCore::Path& path, float thickness)
{
    CGContextSetLineWidth(context, thickness);
    WebCore::setCGContextPath(context, path);
    CGContextReplacePathWithStrokedPath(context);
    CGContextClip(context);
}

static WebCore::Path pathOfSegment(CGRendererPathSegment segment)
{
    return WebCore::Path { CGRendererPathSegmentFromValues(segment) };
}

CGRect CGRendererPathSegmentBounds(CGRendererPathSegment segment)
{
    return pathOfSegment(segment).fastBoundingRect();
}

void CGRendererClipToPathSegment(CGContextRef context, CGRendererPathSegment segment, WebCore::WindRule rule)
{
    CGRendererClipToPath(context, pathOfSegment(segment), rule);
}

CGRect CGRendererStrokedPathSegmentBounds(CGContextRef context, CGRendererPathSegment segment)
{
    return CGRendererStrokedPathBounds(context, pathOfSegment(segment));
}

void CGRendererClipToStrokedPathSegment(CGContextRef context, CGRendererPathSegment segment, float thickness)
{
    CGRendererClipToStrokedPath(context, pathOfSegment(segment), thickness);
}

CGRect CGRendererRoundedRectBounds(const WebCore::FloatRoundedRect& rect)
{
    WebCore::Path path;
    path.addRoundedRect(rect);
    return path.fastBoundingRect();
}

CGRect CGRendererStrokedRectBounds(CGContextRef context, CGRect rect, float lineWidth)
{
    return WebCore::strokedPathBoundingBox(context, [&] {
        CGContextSetLineWidth(context, std::max(lineWidth, 0.f));
        CGContextAddRect(context, rect);
    });
}

void CGRendererClipToStrokedRect(CGContextRef context, CGRect rect, float lineWidth)
{
    CGContextSetLineWidth(context, std::max(lineWidth, 0.f));
    CGContextAddRect(context, rect);
    CGContextReplacePathWithStrokedPath(context);
    CGContextClip(context);
}

void CGRendererBrushSource::applyTo(WebCore::SourceBrush& brush) const
{
    if (RefPtr gradient = m_gradient)
        brush.setGradient(gradient.releaseNonNull(), WebCore::AffineTransform(m_gradientSpaceTransform));
    else if (RefPtr pattern = m_pattern)
        brush.setPattern(pattern.releaseNonNull());
}

CGPatternRef CGRendererCreateBrushPattern(const CGRendererBrushSource& source, CGContextRef context)
{
    RefPtr pattern = source.m_pattern;
    if (!pattern)
        return nullptr;
    return pattern->createPlatformPattern(WebCore::AffineTransform(WebCore::getUserToBaseCTM(context))).leakRef();
}

CGColorRef CGRendererCopyCachedColor(uint32_t packedColor)
{
    return WebCore::cachedCGColor(WebCore::Color { WebCore::asSRGBA(WebCore::PackedColor::RGBA { packedColor }) }).leakRef();
}

void CGRendererClipToPath(CGContextRef context, const WebCore::Path& path, WebCore::WindRule clipRule)
{
    if (path.isEmpty())
        CGContextClipToRect(context, CGRectZero);
    else {
        WebCore::setCGContextPath(context, path);
        if (clipRule == WebCore::WindRule::EvenOdd)
            CGContextEOClip(context);
        else
            CGContextClip(context);
    }
}

void CGRendererClipToPathImpl(CGContextRef context, const WebCore::PathImpl& impl, WebCore::WindRule clipRule)
{
    CGContextBeginPath(context);
    WebCore::addToCGContextPath(context, impl);
    if (clipRule == WebCore::WindRule::EvenOdd)
        CGContextEOClip(context);
    else
        CGContextClip(context);
}

static WebCore::Path rectWithRoundedHolePath(const WebCore::FloatRect& rect, const WebCore::FloatRoundedRect& roundedHoleRect)
{
    WebCore::Path path;
    path.addRect(rect);
    if (!roundedHoleRect.radii().isZero())
        path.addRoundedRect(roundedHoleRect);
    else
        path.addRect(roundedHoleRect.rect());
    return path;
}

CGRendererRoundedRect CGRendererRoundedRectOf(WebCore::FloatRoundedRect roundedRect)
{
    auto size = [](const WebCore::FloatSize& size) {
        return WebCore::ShadowBlurSize { size.width(), size.height() };
    };
    const auto& rect = roundedRect.rect();
    const auto& radii = roundedRect.radii();
    return {
        { rect.x(), rect.y(), rect.width(), rect.height() },
        { size(radii.topLeft()), size(radii.topRight()), size(radii.bottomLeft()), size(radii.bottomRight()) }
    };
}

void CGRendererClipOutToPath(CGContextRef context, const WebCore::Path& path)
{
    CGContextBeginPath(context);
    CGContextAddRect(context, CGContextGetClipBoundingBox(context));
    if (!path.isEmpty())
        WebCore::addToCGContextPath(context, path);
    CGContextEOClip(context);
}

void CGRendererClipOutToPathImpl(CGContextRef context, const WebCore::PathImpl& impl)
{
    CGContextBeginPath(context);
    CGContextAddRect(context, CGContextGetClipBoundingBox(context));
    WebCore::addToCGContextPath(context, impl);
    CGContextEOClip(context);
}

void CGRendererClipOutToPlatformPath(CGContextRef context, CGPathRef path)
{
    CGContextBeginPath(context);
    CGContextAddRect(context, CGContextGetClipBoundingBox(context));
    auto ctm = CGContextGetCTM(context);
    RetainPtr transformedPath = adoptCF(CGPathCreateCopyByTransformingPath(path, &ctm));
    CGContextSetCTM(context, CGAffineTransformIdentity);
    CGContextAddPath(context, transformedPath.get());
    CGContextSetCTM(context, ctm);
    CGContextEOClip(context);
}

CGImageRef CGRendererCopySubimage(CGImageRef image, CGRect rect)
{
#if CACHE_SUBIMAGES
    if (!(CGImageGetCachingFlags(image) & kCGImageCachingTransient))
        return WebCore::CGSubimageCacheWithTimer::getSubimage(image, rect).leakRef();
#endif
    return CGImageCreateWithImageInRect(image, rect);
}

namespace WebCore {

static void drawPatternCallback(void* info, CGContextRef context)
{
    CGImageRef image = (CGImageRef)info;
    auto rect = cgRoundToDevicePixels(CGContextGetUserSpaceToDeviceSpaceTransform(context), cgImageRect(image));
    CGContextDrawImage(context, rect, image);
}

static void drawPatternReleaseCallback(void* info)
{
    // info is the image reference that drawPattern() transferred to the pattern.
    SUPPRESS_RETAINPTR_CTOR_ADOPT callOnMainThread([image = adoptCF(static_cast<CGImageRef>(info))] { });
}

} // namespace WebCore

CGPatternRef CGRendererCreateImagePattern(CGImageRef image, CGRect tileBounds, CGAffineTransform matrix, CGFloat xStep, CGFloat yStep)
{
#if HAVE(CGPATTERN_CREATE_WITH_IMAGE_TRANSFORM_STEP)
    if (PAL::canLoad_CoreGraphics_CGPatternCreateWithImageTransformStep())
        return PAL::softLink_CoreGraphics_CGPatternCreateWithImageTransformStep(image, matrix, xStep, yStep, kCGPatternTilingConstantSpacing);
#endif
    static const CGPatternCallbacks patternCallbacks = { 0, WebCore::drawPatternCallback, WebCore::drawPatternReleaseCallback };
    // The pattern takes this reference to the image, which drawPatternReleaseCallback() releases.
    // FIXME: If CGPatternCreate() returns NULL, drawPatternReleaseCallback() never runs and the image reference leaks.
    return CGPatternCreate(RetainPtr { image }.leakRef(), tileBounds, matrix, xStep, yStep, kCGPatternTilingConstantSpacing, true, &patternCallbacks);
}

namespace WebCore {

void GraphicsContextCG::drawPattern(const NativeImage& nativeImage, const FloatRect& destRect, const FloatRect& tileRect, const AffineTransform& patternTransform, const FloatPoint& phase, const FloatSize& spacing, RasterDrawingOptions options)
{
    CAPTURE(drawPattern(nativeImage, destRect, tileRect, patternTransform, phase, spacing, options));
    updatePlatformContextStateIfNeeded();
    if (!patternTransform.isInvertible())
        return;

#if ENABLE(AX_CUSTOM_COLOR_MODE) && HAVE(CGSTYLE_COLORMATRIX_BLUR)
    // Tiles are never classified, so only an unconditional inversion applies to them.
    if (options.invertContent() == InvertContent::Forced) {
        GraphicsContextStateSaver stateSaver(*this);
        clip(destRect);
        setStyle(AXCustomColorModeController::colorPreservingInvertMatrix());
        setCompositeOperation(options.compositeOperator(), options.blendMode());
        beginTransparencyLayer(options.compositeOperator(), options.blendMode());
        drawPattern(nativeImage, destRect, tileRect, patternTransform, phase, spacing, { options, InvertContent::No, CompositeOperator::SourceOver, BlendMode::Normal });
        endTransparencyLayer();
        return;
    }
#endif

    auto image = nativeImage.platformImage();
    if (!image)
        return;
    auto imageSize = nativeImage.size();
    SWIFT_RENDERER(drawPattern(image.get(), imageSize.width(), imageSize.height(), destRect.x(), destRect.y(), destRect.width(), destRect.height(), tileRect.x(), tileRect.y(), tileRect.width(), tileRect.height(), patternTransform.a(), patternTransform.d(), phase.x(), phase.y(), spacing.width(), spacing.height(), options.compositeOperator(), options.blendMode(), options.interpolationQuality()));
}

// Draws a filled rectangle with a stroked border.
void GraphicsContextCG::drawRect(const FloatRect& rect, float borderThickness)
{
    CAPTURE(drawRect(rect, borderThickness));
    updatePlatformContextStateIfNeeded();
    // FIXME: this function does not handle patterns and gradients like drawPath does, it probably should.
    ASSERT(!rect.isEmpty());
    SWIFT_RENDERER(drawRect(rect, borderThickness, fillColor() != strokeColor()));
}

// This is only used to draw borders.
void GraphicsContextCG::drawLine(const FloatPoint& point1, const FloatPoint& point2)
{
    CAPTURE(drawLine(point1, point2));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(drawLine(point1.x(), point1.y(), point2.x(), point2.y()));
}

void GraphicsContextCG::drawGlyphsImmediate(const FontBase& font, std::span<const GlyphBufferGlyph> glyphs, std::span<const GlyphBufferAdvance> advances, const FloatPoint& point, FontSmoothingMode smoothingMode)
{
    CAPTURE(drawGlyphs(font, glyphs, advances, point, smoothingMode));
    updatePlatformContextStateIfNeeded();
    CGRendererGlyphFontFacts facts;
    CTFontRef ctFont = CGRendererGlyphFontFactsOf(font, facts);
    if (!ctFont || !facts.draws)
        return;
    if (isInGPUProcess() && facts.hasComplexColorFormatTables && font.hasAnyComplexColorFormatGlyphs(glyphs)) {
        ASSERT_NOT_REACHED();
        return;
    }
    // A shadow with no blur may be drawn as glyphs in its color, whose alpha is multiplied by the fill color's.
    RetainPtr<CGColorRef> shadowFillColor;
    if (auto shadow = dropShadow(); shadow && shadow->color.isValid() && !shadow->radius)
        shadowFillColor = cachedCGColorInDestinationStandardRange(shadow->color.colorWithAlphaMultipliedBy(fillColor().alphaAsFloat()), colorSpace());
    bool isInAnyTransparencyLayer = isInTransparencyLayer() || SWIFT_RENDERER(hasReceiverTransparencyLayer());
    SWIFT_RENDERER(drawGlyphs(CGRendererGlyphRun { ctFont, glyphs, advances }, facts, static_cast<uint8_t>(smoothingMode), isInAnyTransparencyLayer, shadowFillColor.get(), point.x(), point.y()));
}

void GraphicsContextCG::drawEllipse(const FloatRect& rect)
{
    Path path;
    path.addEllipseInRect(rect);
    drawPath(path);
}

// Whether GraphicsContextState::setFillColor() of a shadow's color, as ShadowBlur sets it through a GraphicsContextView,
// would change the fill and so CG's fill color.
bool GraphicsContextCG::shadowColorChangesFill(const Color& shadowColor) const
{
    return !(fillBrush() == SourceBrush { shadowColor }) || m_state.indeterminateProperties().contains(GraphicsContextState::Change::FillBrush);
}

static uint8_t swiftBrushKind(const SourceBrush& brush)
{
    if (brush.gradient())
        return 1;
    return brush.pattern() ? 2 : 0;
}

void GraphicsContextCG::applyStrokePattern()
{
    CAPTURE(unsupported("applyStrokePattern"_s));
    SWIFT_RENDERER(applyStrokePattern());
}

void GraphicsContextCG::applyFillPattern()
{
    CAPTURE(unsupported("applyFillPattern"_s));
    SWIFT_RENDERER(applyFillPattern());
}

void GraphicsContextCG::drawPath(const Path& path)
{
    CAPTURE(drawPath(path));
    updatePlatformContextStateIfNeeded();
    if (path.isEmpty())
        return;

    m_hasDrawn = true;
    if (SWIFT_RENDERER(fillsWithoutGradient()) && SWIFT_RENDERER(strokesWithoutGradient())) {
        if (SWIFT_RENDERER(drawsPath()))
            SWIFT_RENDERER(drawPath(protect(path.platformPath()).get()));
        return;
    }

    // There's no way to fill and stroke a path with a gradient in one draw.
    fillPath(path);
    strokePath(path);
}

void GraphicsContextCG::fillPath(const Path& path)
{
    CAPTURE(fillPath(path));
    updatePlatformContextStateIfNeeded();
    if (path.isEmpty())
        return;

    if (SWIFT_RENDERER(fillsWithoutGradient())) {
#if HAVE(CGCONTEXT_STROKE_ARC)
        if (auto arc = path.pieWedgeArc(); arc && SWIFT_RENDERER(fillPieWedge(arc->center.x(), arc->center.y(), arc->radius, arc->startAngle, arc->endAngle, arc->direction == RotationDirection::Counterclockwise)))
            return;
#endif
        SWIFT_RENDERER(fillPath(protect(path.platformPath()).get()));
        return;
    }

    // A gradient fills the clip of the path's own segments: a CGPath of it would convert the Path in place.
    RefPtr fillGradient = this->fillGradient();
    paintGradientInClip(*fillGradient, fillGradientSpaceTransform(), [&] {
        return path.fastBoundingRect();
    }, [&](CGContextRef clipContext) {
        setCGContextPath(clipContext, path);
        if (fillRule() == WindRule::EvenOdd)
            CGContextEOClip(clipContext);
        else
            CGContextClip(clipContext);
    });
}

void GraphicsContextCG::strokePath(const Path& path)
{
    CAPTURE(strokePath(path));
    if (path.isEmpty())
        return;

    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(strokesWithoutGradient())) {
        if (auto line = path.singleDataLine())
            SWIFT_RENDERER(strokeLineSegment(line->start().x(), line->start().y(), line->end().x(), line->end().y()));
        else
            SWIFT_RENDERER(strokePath(protect(path.platformPath()).get()));
        return;
    }

    const RetainPtr<CGContextRef>& context = contextForDraw();
    RefPtr strokeGradient = this->strokeGradient();
    paintGradientInClip(*strokeGradient, strokeGradientSpaceTransform(), [&] {
        return FloatRect { CGRendererStrokedPathBounds(context.get(), path) };
    }, [&](CGContextRef clipContext) {
        CGRendererClipToStrokedPath(clipContext, path, strokeThickness());
    });
}

void GraphicsContextCG::fillRect(const FloatRect& rect, RequiresClipToRect requiresClipToRect)
{
    CAPTURE(fillRect(rect, requiresClipToRect));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(fillRect(rect)))
        return;

    if (RefPtr fillGradient = this->fillGradient()) {
        fillRect(rect, *fillGradient, fillGradientSpaceTransform(), requiresClipToRect);
        return;
    }

    // The renderer declines only gradients and blurred shadows, which ShadowBlur draws through it.
    ASSERT(canUseShadowBlur());
    auto shadow = dropShadow();
    SWIFT_RENDERER(fillRectWithShadowBlur(rect, shadow->color, shadowColorChangesFill(shadow->color)));
}

void GraphicsContextCG::fillRect(const FloatRect& rect, const Gradient& gradient, const AffineTransform& gradientSpaceTransform, RequiresClipToRect requiresClipToRect)
{
    CAPTURE(fillRect(rect, gradient, gradientSpaceTransform, requiresClipToRect));
    paintGradientInClip(gradient, gradientSpaceTransform, [&] {
        return rect;
    }, [&](CGContextRef clipContext) {
        if (requiresClipToRect == RequiresClipToRect::Yes || hasDropShadow())
            CGContextClipToRect(clipContext, rect);
    });
}

void GraphicsContextCG::fillRect(const FloatRect& rect, const Color& color)
{
    CAPTURE(fillRect(rect, color));
    updatePlatformContextStateIfNeeded();
    bool changesFillColor = fillColor() != color;
    auto packedColor = color.tryGetAsPackedInline();
    RetainPtr<CGColorRef> platformColor;
    if (packedColor) {
        if (SWIFT_RENDERER(fillRect(rect, packedColor->value, changesFillColor)))
            return;
    } else {
        platformColor = cachedCGColorInDestinationStandardRange(color, colorSpace());
        if (SWIFT_RENDERER(fillRect(rect, platformColor.get(), changesFillColor)))
            return;
    }

    // The renderer declines only blurred shadows, which ShadowBlur draws through it.
    ASSERT(canUseShadowBlur());
    auto shadow = dropShadow();
    if (packedColor)
        SWIFT_RENDERER(fillRectWithShadowBlur(rect, packedColor->value, changesFillColor, shadow->color, shadowColorChangesFill(shadow->color)));
    else
        SWIFT_RENDERER(fillRectWithShadowBlur(rect, platformColor.get(), changesFillColor, shadow->color, shadowColorChangesFill(shadow->color)));
}

void GraphicsContextCG::fillRoundedRectImpl(const FloatRoundedRect& rect, const Color& color)
{
    CAPTURE(fillRoundedRect(rect, color));
    const RetainPtr<CGContextRef>& context = contextForDraw();
    Color oldFillColor = fillColor();

    if (oldFillColor != color)
        setCGFillColor(context, color, colorSpace());

    bool drawOwnShadow = canUseShadowBlur();
    CGContextStateSaver stateSaver(context, drawOwnShadow);
    if (drawOwnShadow) {
        clearCGDropShadow();

        const auto shadow = dropShadow();
        ASSERT(shadow);

        ShadowBlur contextShadow(*shadow, shadowsIgnoreTransforms());
        contextShadow.drawRectShadow(*this, rect);
    }

    bool hasCustomFill = fillGradient() || fillPattern();
    if (!hasCustomFill && CGRendererCore::roundedRectIsEllipse(rect))
        CGContextFillEllipseInRect(context, rect.rect());
    else {
        Path path;
        path.addRoundedRect(rect);
        fillPath(path);
    }

    if (drawOwnShadow)
        stateSaver.restore();

    if (oldFillColor != color)
        setCGFillColor(context, oldFillColor, colorSpace());
}

void GraphicsContextCG::fillRectWithRoundedHole(const FloatRect& rect, const FloatRoundedRect& roundedHoleRect, const Color& color)
{
    CAPTURE(fillRectWithRoundedHole(rect, roundedHoleRect, color));
    const RetainPtr<CGContextRef>& context = contextForDraw();

    auto path = rectWithRoundedHolePath(rect, roundedHoleRect);

    Color oldFillColor = fillColor();

    if (oldFillColor != color)
        setCGFillColor(context, color, colorSpace());

    // fillRectWithRoundedHole() assumes that the edges of rect are clipped out, so we only care about shadows cast around inside the hole.
    bool drawOwnShadow = canUseShadowBlur();
    CGContextStateSaver stateSaver(context, drawOwnShadow);
    if (drawOwnShadow) {
        clearCGDropShadow();

        const auto shadow = dropShadow();
        ASSERT(shadow);

        ShadowBlur contextShadow(*shadow, shadowsIgnoreTransforms());
        contextShadow.drawInsetShadow(*this, rect, roundedHoleRect);
    }

    drawPathWithCGContext(context, kCGPathEOFill, path);

    if (drawOwnShadow)
        stateSaver.restore();

    if (oldFillColor != color)
        setCGFillColor(context, oldFillColor, colorSpace());
}

void GraphicsContextCG::resetClip()
{
    CAPTURE(resetClip());
    SWIFT_RENDERER(resetClip());
}

void GraphicsContextCG::clip(const FloatRect& rect)
{
    CAPTURE(clip(rect));
    SWIFT_RENDERER(clip(rect));
}

void GraphicsContextCG::clipOut(const FloatRect& rect)
{
    CAPTURE(clipOut(rect));
    SWIFT_RENDERER(clipOut(rect));
}

void GraphicsContextCG::clipOut(const Path& path)
{
    CAPTURE(clipOut(path));
    CGRendererClipOutToPath(contextForDraw().get(), path);
}

void GraphicsContextCG::clipPath(const Path& path, WindRule clipRule)
{
    CAPTURE(clipPath(path, clipRule));
    CGRendererClipToPath(contextForDraw().get(), path, clipRule);
}

void GraphicsContextCG::clipTransformedPath(const AffineTransform& pathTransform, const Path& path, WindRule clipRule)
{
    const RetainPtr<CGContextRef>& context = contextForDraw();
    if (path.isEmpty()) {
        CGContextClipToRect(context, CGRectZero);
        return;
    }
    // The clip is stored in device space, so the CTM can be restored afterwards without affecting it.
    auto ctm = CGContextGetCTM(context);
    CGContextConcatCTM(context, pathTransform);
    setCGContextPath(context, path);
    if (clipRule == WindRule::EvenOdd)
        CGContextEOClip(context);
    else
        CGContextClip(context);
    CGContextSetCTM(context, ctm);
}

void GraphicsContextCG::clipToNativeImage(const NativeImage& nativeImage, const FloatRect& destRect)
{
    CAPTURE(unsupported("clipToImageBuffer"_s));
    // FIXME: This image needs to be grayscale to be used as an alpha mask here.
    const RetainPtr<CGContextRef>& context = contextForDraw();
    CGContextTranslateCTM(context, destRect.x(), destRect.maxY());
    CGContextScaleCTM(context, 1, -1);
    CGContextClipToRect(context, { { }, destRect.size() });
    CGContextClipToMask(context, { { }, destRect.size() }, nativeImage.platformImage().get());
    CGContextScaleCTM(context, 1, -1);
    CGContextTranslateCTM(context, -destRect.x(), -destRect.maxY());
}

IntRect GraphicsContextCG::clipBounds() const
{
    m_hasDrawn = true;
    return enclosingIntRect(SWIFT_RENDERER(clipBoundingBox()));
}

void GraphicsContextCG::beginTransparencyLayer(float opacity)
{
    CAPTURE(beginTransparencyLayer(opacity));
    ensureStateIsCurrent();
    GraphicsContext::beginTransparencyLayer(opacity);
    // CG composites the layer using the alpha, style and blend mode that are in effect when the
    // layer begins, and resets them for the layer contents. Purpose::TransparencyLayer resets
    // them in our state to match, without marking them as changed, so any pending change to them
    // has to reach the context before that happens.
    updatePlatformContextStateIfNeeded();
    GraphicsContext::save(GraphicsContextState::Purpose::TransparencyLayer);
    SWIFT_RENDERER(beginTransparencyLayer(opacity));
}

void GraphicsContextCG::beginTransparencyLayer(CompositeOperator compositeOperator, BlendMode blendMode)
{
    CAPTURE(beginTransparencyLayer(compositeOperator, blendMode));
    UNUSED_PARAM(compositeOperator);
    UNUSED_PARAM(blendMode);
    ensureStateIsCurrent();
    // The layer keeps the current global alpha.
    GraphicsContext::beginTransparencyLayer(state().alpha());
    updatePlatformContextStateIfNeeded();
    GraphicsContext::save(GraphicsContextState::Purpose::TransparencyLayer);
    SWIFT_RENDERER(beginTransparencyLayerWithCurrentAlpha());
}

void GraphicsContextCG::endTransparencyLayer()
{
    CAPTURE(endTransparencyLayer());
    ensureStateIsCurrent();
    auto level = static_cast<SwiftRendererSavedLevel>(SWIFT_RENDERER(savedLevelKind()));
    if (level == SwiftRendererSavedLevel::ReceiverTransparencyLayer) {
        SWIFT_RENDERER(endTransparencyLayer());
        m_stateIsStale = true;
        return;
    }
    if (isReceiverLevel(level) || !canRestore(GraphicsContextState::Purpose::TransparencyLayer))
        return;
    GraphicsContext::endTransparencyLayer();
    SWIFT_RENDERER(endTransparencyLayer());
    GraphicsContext::restore(GraphicsContextState::Purpose::TransparencyLayer);
}

static CGFloat scaledBlurRadius(CGFloat blurRadius, const CGAffineTransform& userToBaseCTM, bool shadowsIgnoreTransforms)
{
    if (!shadowsIgnoreTransforms)
        blurRadius *= singularValue(userToBaseCTM, SingularValueSelection::Smallest);

    // Extreme "blur" values can make text drawing crash or take crazy long times, so clamp
    return std::min(blurRadius, narrowPrecisionToCGFloat(1000.0));
}

struct BaseSpaceDropShadow {
    CGSize offset;
    CGFloat blurRadius;
};

static BaseSpaceDropShadow baseSpaceDropShadow(const GraphicsDropShadow& shadow, const CGAffineTransform& userToBaseCTM, bool shadowsIgnoreTransforms)
{
    CGSize offset = shadow.offset;
    if (!shadowsIgnoreTransforms)
        offset = CGSizeApplyAffineTransform(offset, userToBaseCTM);
    return { offset, scaledBlurRadius(shadow.radius, userToBaseCTM, shadowsIgnoreTransforms) };
}



FloatRect GraphicsContextCG::boundsIncludingDropShadow(const FloatRect& bounds)
{
    auto shadow = dropShadow();
    ASSERT(shadow);
    return boundsIncludingDropShadowOf(contextForDraw().get(), *shadow, shadowsIgnoreTransforms(), bounds);
}

static FloatRect boundsIncludingDropShadowOf(CGContextRef context, const GraphicsDropShadow& shadow, bool shadowsIgnoreTransforms, const FloatRect& bounds)
{
    AffineTransform userToBaseCTM = getUserToBaseCTM(context);
    auto baseToUserCTM = userToBaseCTM.inverse();
    if (!baseToUserCTM)
        return bounds;

    auto [offset, blurRadius] = baseSpaceDropShadow(shadow, userToBaseCTM, shadowsIgnoreTransforms);

    // CG blurs shadows with a standard deviation of half the blur radius, and bounds the
    // result at 2.8 standard deviations plus a pixel.
    FloatRect baseSpaceBounds = userToBaseCTM.mapRect(bounds);
    FloatRect shadowBounds = baseSpaceBounds;
    shadowBounds.move(FloatSize(offset));
    shadowBounds.inflate(1.4 * blurRadius + 1);
    return baseToUserCTM->mapRect(unionRect(baseSpaceBounds, shadowBounds));
}

static CGRendererColorData colorData(const Color& color)
{
    CGRendererColorData values { };
    auto data = color.data();
    if (!data)
        return values;
    values.isSemantic = data->isSemantic;
    values.usesFunctionSerialization = data->usesFunctionSerialization;
    WTF::switchOn(data->data,
        [&](PackedColor::RGBA packedColor) {
            values.form = 1;
            values.packedColor = packedColor.value;
        },
        [&](const OutOfLineColorDataForIPC& components) {
            values.form = 2;
            values.colorSpace = static_cast<uint8_t>(components.colorSpace);
            values.c1 = components.c1;
            values.c2 = components.c2;
            values.c3 = components.c3;
            values.alpha = components.alpha;
        });
    return values;
}

static Color colorFromData(const CGRendererColorData& values)
{
    if (!values.form || values.form > 2 || values.colorSpace > static_cast<uint8_t>(ColorSpaceName::XYZ_D65))
        return { };
    Variant<PackedColor::RGBA, OutOfLineColorDataForIPC> data = PackedColor::RGBA { values.packedColor };
    if (values.form == 2)
        data = OutOfLineColorDataForIPC { static_cast<ColorSpaceName>(values.colorSpace), values.c1, values.c2, values.c3, values.alpha };
    return Color { std::optional { ColorDataForIPC { values.isSemantic, values.usesFunctionSerialization, WTF::move(data) } } };
}

void GraphicsContextCG::clearCGDropShadow()
{
    CGContextSetStyle(contextForDraw(), nullptr);
}

void GraphicsContextCG::setSwiftRendererShadow(const GraphicsDropShadow& shadow, bool isStyle)
{
    CGRendererShadowValues values;
    CGRendererColorData data;
    RetainPtr color = adoptCF(CGRendererCopyShadow(*this, shadow, values, data));
    if (!color) {
        if (isStyle)
            SWIFT_RENDERER(setDropShadowStyle(values));
        else
            SWIFT_RENDERER(setDropShadow(values));
        return;
    }
    if (isStyle)
        SWIFT_RENDERER(setDropShadowStyle(values, color.get(), data));
    else
        SWIFT_RENDERER(setDropShadow(values, color.get(), data));
}

void GraphicsContextCG::didUpdateStateForSwiftRenderer()
{
    auto changes = m_state.changes();
    if (!changes)
        return;

    // Consume the changes up front: applying them below must not recurse back here, either
    // via platformContext() or by re-entering through one of the appliers.
    m_state.didApplyChanges();

    if (changes.contains(GraphicsContextState::Change::ShadowsIgnoreTransforms)) {
        if (m_state.dropShadow())
            changes.add(GraphicsContextState::Change::DropShadow);
        if (m_state.style())
            changes.add(GraphicsContextState::Change::Style);
    }


    // The shadow and style below are converted with the new value, as C++'s state already has it.
    if (changes.contains(GraphicsContextState::Change::ShadowsIgnoreTransforms))
        SWIFT_RENDERER(setShadowsIgnoreTransforms(m_state.shadowsIgnoreTransforms()));

    for (auto change : changes) {
        switch (change) {
        case GraphicsContextState::Change::FillBrush: {
            auto& brush = m_state.fillBrush();
            if (auto packedColor = brush.color().tryGetAsPackedInline())
                SWIFT_RENDERER(setFillPackedColor(packedColor->value, swiftBrushKind(brush)));
            else
                SWIFT_RENDERER(setFillPlatformColor(cachedCGColorInDestinationStandardRange(brush.color(), colorSpace()).get(), colorData(brush.color()), swiftBrushKind(brush), brush.color().isVisible()));
            if (brush.hasPatternOrGradient())
                SWIFT_RENDERER(setFillSource(CGRendererBrushSource { brush }, swiftBrushKind(brush)));
            break;
        }

        case GraphicsContextState::Change::FillRule:
            SWIFT_RENDERER(setFillRule(static_cast<uint8_t>(m_state.fillRule())));
            break;

        case GraphicsContextState::Change::StrokeBrush: {
            auto& brush = m_state.strokeBrush();
            if (auto packedColor = brush.color().tryGetAsPackedInline())
                SWIFT_RENDERER(setStrokePackedColor(packedColor->value, swiftBrushKind(brush)));
            else
                SWIFT_RENDERER(setStrokePlatformColor(cachedCGColorInDestinationStandardRange(brush.color(), colorSpace()).get(), colorData(brush.color()), swiftBrushKind(brush), brush.color().isVisible()));
            if (brush.hasPatternOrGradient())
                SWIFT_RENDERER(setStrokeSource(CGRendererBrushSource { brush }, swiftBrushKind(brush)));
            break;
        }

        case GraphicsContextState::Change::StrokeThickness:
            SWIFT_RENDERER(setStrokeThickness(m_state.strokeThickness()));
            break;

        case GraphicsContextState::Change::StrokeStyle:
            SWIFT_RENDERER(setStrokeStyle(static_cast<uint8_t>(m_state.strokeStyle())));
            break;

        case GraphicsContextState::Change::CompositeMode:
            SWIFT_RENDERER(setCompositeMode(m_state.compositeMode().operation, m_state.compositeMode().blendMode));
            break;

        case GraphicsContextState::Change::DropShadow:
            if (auto& shadow = m_state.dropShadow())
                setSwiftRendererShadow(*shadow, false);
            else
                SWIFT_RENDERER(clearDropShadow());
            break;

        case GraphicsContextState::Change::Style:
            if (auto& style = m_state.style()) {
                WTF::switchOn(*style,
                    [&](const GraphicsDropShadow& shadow) {
                        setSwiftRendererShadow(shadow, true);
                    },
                    [&](const GraphicsGaussianBlur& gaussianBlur) {
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
                        ASSERT(gaussianBlur.radius.width() == gaussianBlur.radius.height());
                        SWIFT_RENDERER(setGaussianBlurStyle(gaussianBlur.radius.width(), gaussianBlur.radius.height()));
#else
                        UNUSED_PARAM(gaussianBlur);
#endif
                    },
                    [&](const GraphicsColorMatrix& colorMatrix) {
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
                        CGRendererColorMatrix values;
                        for (auto [destination, source] : zippedRange(values.values, colorMatrix.values))
                            destination = source;
                        SWIFT_RENDERER(setColorMatrixStyle(values));
#else
                        UNUSED_PARAM(colorMatrix);
#endif
                    });
            } else
                SWIFT_RENDERER(setNoStyle());
            break;

        case GraphicsContextState::Change::Alpha:
            SWIFT_RENDERER(setAlpha(m_state.alpha()));
            break;

        case GraphicsContextState::Change::ImageInterpolationQuality:
            SWIFT_RENDERER(setImageInterpolationQuality(m_state.imageInterpolationQuality()));
            break;

        case GraphicsContextState::Change::TextDrawingMode:
            SWIFT_RENDERER(setTextDrawingMode(m_state.textDrawingMode().toRaw()));
            break;

        case GraphicsContextState::Change::ShouldAntialias:
            SWIFT_RENDERER(setShouldAntialias(m_state.shouldAntialias()));
            break;

        case GraphicsContextState::Change::ShouldSmoothFonts:
            SWIFT_RENDERER(setShouldSmoothFonts(m_state.shouldSmoothFonts()));
            break;

        case GraphicsContextState::Change::ShouldSubpixelQuantizeFonts:
            SWIFT_RENDERER(setShouldSubpixelQuantizeFonts(m_state.shouldSubpixelQuantizeFonts()));
            break;

        case GraphicsContextState::Change::ShadowsIgnoreTransforms:
            break;
        }
    }
}

void GraphicsContextCG::updateStateFromSwiftRenderer()
{
    CGRendererStateSnapshot snapshot { };
    SWIFT_RENDERER(snapshotState(snapshot));
    updateStateFromSwiftRenderer(snapshot, GraphicsContextState::ChangeFlags::all());
}

void GraphicsContextCG::updateStateFromSwiftRenderer(const CGRendererStateSnapshot& snapshot, GraphicsContextState::ChangeFlags properties)
{
    using Change = GraphicsContextState::Change;

    auto color = [&](uint32_t packedColor, uint32_t platformColorSlot) {
        if (!platformColorSlot)
            return Color { asSRGBA(PackedColor::RGBA { packedColor }) };
        CGRendererColorData platformColor { };
        SWIFT_RENDERER(copyPlatformColor(platformColorSlot, platformColor));
        return colorFromData(platformColor);
    };
    auto brush = [&](const CGRendererBrushSnapshot& values) {
        SourceBrush sourceBrush { color(values.packedColor, values.platformColorSlot) };
        if (values.sourceSlot) {
            CGRendererBrushSource source;
            SWIFT_RENDERER(copyBrushSource(values.sourceSlot, source));
            source.applyTo(sourceBrush);
        }
        return sourceBrush;
    };
    auto dropShadow = [&](const CGRendererShadowSnapshot& shadow) {
        auto& values = shadow.values;
        return GraphicsDropShadow {
            { values.width, values.height }, values.radius, values.isValid ? color(values.packedColor, shadow.platformColorSlot) : Color { },
            values.legacyRadius ? ShadowRadiusMode::Legacy : ShadowRadiusMode::Default, values.opacity
        };
    };

    auto style = [&]() -> std::optional<GraphicsStyle> {
        switch (snapshot.style) {
        case 1:
            return dropShadow(snapshot.styleDropShadow);
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
        case 2:
            return GraphicsGaussianBlur { { snapshot.gaussianBlurWidth, snapshot.gaussianBlurHeight } };
        case 3: {
            CGRendererColorMatrix matrix { };
            SWIFT_RENDERER(copyColorMatrix(snapshot.colorMatrixSlot, matrix));
            GraphicsColorMatrix colorMatrix;
            for (auto [destination, source] : zippedRange(colorMatrix.values, matrix.values))
                destination = source;
            return colorMatrix;
        }
#endif
        default:
            return std::nullopt;
        }
    };

    if (properties.contains(Change::FillBrush))
        m_state.setFillBrush(brush(snapshot.fill));
    if (properties.contains(Change::FillRule))
        m_state.setFillRule(snapshot.fillRule ? WindRule::EvenOdd : WindRule::NonZero);
    if (properties.contains(Change::StrokeBrush))
        m_state.setStrokeBrush(brush(snapshot.stroke));
    if (properties.contains(Change::StrokeThickness))
        m_state.setStrokeThickness(snapshot.strokeThickness);
    if (properties.contains(Change::StrokeStyle))
        m_state.setStrokeStyle(static_cast<StrokeStyle>(snapshot.strokeStyle));
    if (properties.contains(Change::CompositeMode))
        m_state.setCompositeMode({ static_cast<CompositeOperator>(snapshot.compositeOperator), static_cast<BlendMode>(snapshot.blendMode) });
    if (properties.contains(Change::DropShadow))
        m_state.setDropShadow(snapshot.hasDropShadow ? std::optional { dropShadow(snapshot.dropShadow) } : std::nullopt);
    if (properties.contains(Change::Style))
        m_state.setStyle(style());
    if (properties.contains(Change::Alpha))
        m_state.setAlpha(snapshot.alpha);
    if (properties.contains(Change::TextDrawingMode))
        m_state.setTextDrawingMode(TextDrawingModeFlags::fromRaw(snapshot.textDrawingMode));
    if (properties.contains(Change::ImageInterpolationQuality))
        m_state.setImageInterpolationQuality(static_cast<InterpolationQuality>(snapshot.imageInterpolationQuality));
    if (properties.contains(Change::ShouldAntialias))
        m_state.setShouldAntialias(snapshot.shouldAntialias);
    if (properties.contains(Change::ShouldSmoothFonts))
        m_state.setShouldSmoothFonts(snapshot.shouldSmoothFonts);
    if (properties.contains(Change::ShouldSubpixelQuantizeFonts))
        m_state.setShouldSubpixelQuantizeFonts(snapshot.shouldSubpixelQuantizeFonts);
    if (properties.contains(Change::ShadowsIgnoreTransforms))
        m_state.setShadowsIgnoreTransforms(snapshot.shadowsIgnoreTransforms);
    // The renderer and the CGContext have these already.
    m_state.didApplyChanges();
#if HAVE(SUPPORT_HDR_DISPLAY)
    m_maxEDRHeadroom = snapshot.hasMaxEDRHeadroom ? std::optional { snapshot.maxEDRHeadroom } : std::nullopt;
#endif
}

void GraphicsContextCG::updatePlatformContextStateIfNeeded() const
{
    if (m_state.changes())
        const_cast<GraphicsContextCG&>(*this).updatePlatformContextState();
}

void GraphicsContextCG::updatePlatformContextState()
{
    CAPTURE(stateUpdate(m_state));
    didUpdateStateForSwiftRenderer();
}

void GraphicsContextCG::setMiterLimit(float limit)
{
    CAPTURE(setMiterLimit(limit));
    SWIFT_RENDERER(setMiterLimit(limit));
}

void GraphicsContextCG::clearRect(const FloatRect& r)
{
    CAPTURE(clearRect(r));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(clearRect(r));
}

void GraphicsContextCG::strokeRect(const FloatRect& rect, float lineWidth)
{
    CAPTURE(strokeRect(rect, lineWidth));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(strokeRect(rect, lineWidth)))
        return;

    // The renderer declines only gradients.
    const RetainPtr<CGContextRef>& context = contextForDraw();
    RefPtr strokeGradient = this->strokeGradient();
    paintGradientInClip(*strokeGradient, strokeGradientSpaceTransform(), [&] {
        return FloatRect { CGRendererStrokedRectBounds(context.get(), rect, lineWidth) };
    }, [&](CGContextRef clipContext) {
        CGRendererClipToStrokedRect(clipContext, rect, lineWidth);
    });
}

void GraphicsContextCG::strokeArc(const PathArc& arc)
{
    CAPTURE(strokeArc(arc));
#if HAVE(CGCONTEXT_STROKE_ARC)
    if (!strokeGradient()) {
        updatePlatformContextStateIfNeeded();
        if (strokePattern())
            applyStrokePattern();

        const RetainPtr<CGContextRef>& context = contextForDraw();
        CGContextStrokeArc(context, arc.center.x(), arc.center.y(), arc.radius, arc.startAngle, arc.endAngle, arc.direction == RotationDirection::Counterclockwise);
        return;
    }
#endif
    GraphicsContext::strokeArc(arc);
}

void GraphicsContextCG::strokeLine(const PathDataLine& line)
{
    CAPTURE(strokeLine(line));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(strokesWithoutGradient())) {
        SWIFT_RENDERER(strokeLineSegment(line.start().x(), line.start().y(), line.end().x(), line.end().y()));
        return;
    }
    // Gradient stroking requires building a stroked path and clipping to it: strokePath() via the base class.
    GraphicsContext::strokeLine(line);
}

void GraphicsContextCG::setLineCap(LineCap cap)
{
    CAPTURE(setLineCap(cap));
    SWIFT_RENDERER(setLineCap(cap));
}

void GraphicsContextCG::setLineDash(const DashArray& dashes, float dashOffset)
{
    CAPTURE(setLineDash(dashes, dashOffset));
    SWIFT_RENDERER(clearLineDash());
    for (auto dash : dashes)
        SWIFT_RENDERER(appendLineDash(dash));
    SWIFT_RENDERER(applyLineDash(dashOffset));
}

void GraphicsContextCG::setLineJoin(LineJoin join)
{
    CAPTURE(setLineJoin(join));
    SWIFT_RENDERER(setLineJoin(join));
}

// The transform functions below apply the pending state to the platform context even though they
// do not draw. Shadows and styles are converted to device space using the user to base transform,
// so a pending shadow or style has to reach the context while the transform it was set under is
// still current. The same applies to the base transform change in applyDeviceScaleFactor().

void GraphicsContextCG::scale(const FloatSize& size)
{
    CAPTURE(scale(size));
    SWIFT_RENDERER(scale(size.width(), size.height()));
}

void GraphicsContextCG::rotate(float angle)
{
    CAPTURE(rotate(angle));
    SWIFT_RENDERER(rotate(angle));
}

void GraphicsContextCG::translate(float x, float y)
{
    CAPTURE(translate(x, y));
    SWIFT_RENDERER(translate(x, y));
}

void GraphicsContextCG::concatCTM(const AffineTransform& transform)
{
    CAPTURE(concatCTM(transform));
    SWIFT_RENDERER(concatCTM(transform));
}

void GraphicsContextCG::setCTM(const AffineTransform& transform)
{
    CAPTURE(setCTM(transform));
    SWIFT_RENDERER(setCTM(transform));
}

AffineTransform GraphicsContextCG::getCTM(IncludeDeviceScale includeScale) const
{
    m_hasDrawn = true;
    return SWIFT_RENDERER(ctm(includeScale == DefinitelyIncludeDeviceScale));
}

FloatRect GraphicsContextCG::roundToDevicePixels(const FloatRect& rect) const
{
    if (SWIFT_RENDERER(isUserToDeviceTransformKnownToBeIdentity()))
        return roundedIntRect(rect);
    auto deviceMatrix = CGContextGetUserSpaceToDeviceSpaceTransform(contextForState());
    if (CGAffineTransformIsIdentity(deviceMatrix)) {
        SWIFT_RENDERER(setUserToDeviceTransformKnownToBeIdentity());
        return roundedIntRect(rect);
    }
    return cgRoundToDevicePixelsNonIdentity(deviceMatrix, rect);
}

void GraphicsContextCG::drawLinesForText(const FloatPoint& origin, float thickness, std::span<const FloatSegment> lineSegments, bool isPrinting, bool doubleLines, StrokeStyle strokeStyle)
{
    CAPTURE(drawLinesForText(origin, thickness, lineSegments, isPrinting, doubleLines, strokeStyle));
    updatePlatformContextStateIfNeeded();
    auto [rects, color] = computeRectsAndStrokeColorForLinesForText(origin, thickness, lineSegments, isPrinting, doubleLines, strokeStyle);
    if (rects.isEmpty())
        return;
    bool changeFillColor = fillColor() != color;
    CGRendererRects rectsView { rects.span() };
    if (auto packedColor = color.tryGetAsPackedInline())
        SWIFT_RENDERER(fillRectsInPackedColor(rectsView, packedColor->value, changeFillColor));
    else
        SWIFT_RENDERER(fillRectsInPlatformColor(rectsView, cachedCGColorInDestinationStandardRange(color, colorSpace()).get(), changeFillColor));
}

void GraphicsContextCG::drawFocusRing(const Path& path, float, const Color& color, float zoomFactor)
{
    CAPTURE(unsupported("drawFocusRing"_s));
    updatePlatformContextStateIfNeeded();
    if (path.isEmpty())
        return;
    SWIFT_RENDERER(drawFocusRing(protect(path.platformPath()).get(), cachedCGColor(color).get(), zoomFactor));
}

void GraphicsContextCG::drawDotsForDocumentMarker(const FloatRect& rect, DocumentMarkerLineStyle style)
{
    CAPTURE(drawDotsForDocumentMarker(rect, style));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(drawDotsForDocumentMarker(rect, style.mode, cachedCGColor(style.color).get()));
}

void GraphicsContextCG::drawSystemImage(SystemImage& systemImage, const FloatRect& destinationRect)
{
    CAPTURE(unsupported("drawSystemImage"_s));
    updatePlatformContextStateIfNeeded();
#if ENABLE(APPLE_PAY)
    if (RefPtr logo = dynamicDowncast<ApplePayLogoSystemImage>(systemImage)) {
        SWIFT_RENDERER(drawApplePayLogo(logo->applePayLogoStyle() == ApplePayLogoStyle::Black, destinationRect));
        return;
    }
#endif
#if USE(SYSTEM_PREVIEW)
    if (RefPtr badge = dynamicDowncast<ARKitBadgeSystemImage>(systemImage)) {
        RefPtr nativeImage = badge->nativeImage();
        RetainPtr image = nativeImage ? nativeImage->platformImage() : nullptr;
        SWIFT_RENDERER(drawARKitBadge(image.get(), destinationRect, isInGPUProcess()));
        return;
    }
#endif
#if USE(APPKIT)
    if (RefPtr controlImage = dynamicDowncast<AppKitControlSystemImage>(systemImage)) {
        if (controlImage->controlType() == AppKitControlSystemImageType::ScrollbarTrackCorner)
            SWIFT_RENDERER(drawScrollbarTrackCorner(destinationRect, controlImage->useDarkAppearance(), colorData(controlImage->tintColor())));
        return;
    }
#endif
    UNUSED_PARAM(systemImage);
    UNUSED_PARAM(destinationRect);
}

void GraphicsContextCG::setURLForRect(const URL& link, const FloatRect& destRect)
{
    CAPTURE(unsupported("setURLForRect"_s));
    RetainPtr<CFURLRef> urlRef = link.createCFURL();
    if (!urlRef)
        return;

    SWIFT_RENDERER(setURLForRect(urlRef.get(), destRect));
}

bool GraphicsContextCG::isCALayerContext() const
{
    return m_isLayerCGContext;
}

bool GraphicsContextCG::knownToHaveFloatBasedBacking() const
{
    const RetainPtr<CGContextRef>& context = contextForDraw();

    if (CGContextGetType(context) == kCGContextTypeIOSurface)
        return CGIOSurfaceContextGetBitmapInfo(context) & kCGBitmapFloatComponents;
    if (CGContextGetType(context) == kCGContextTypeBitmap)
        return CGBitmapContextGetBitmapInfo(context) & kCGBitmapFloatComponents;
    return false;
}

RenderingMode GraphicsContextCG::renderingMode() const
{
    return m_renderingMode;
}

void GraphicsContextCG::applyDeviceScaleFactor(float deviceScaleFactor)
{
    CAPTURE(applyDeviceScaleFactor(deviceScaleFactor));
    GraphicsContext::applyDeviceScaleFactor(deviceScaleFactor);
    // CoreGraphics expects the base CTM of a HiDPI context to have the scale factor applied to it. Failing to change the
    // base level CTM will cause certain CG features, such as focus rings, to draw with a scale factor of 1 rather than the
    // actual scale factor.
    SWIFT_RENDERER(applyDeviceScaleFactorToBaseCTM(deviceScaleFactor));
}

void GraphicsContextCG::fillEllipse(const FloatRect& ellipse)
{
    CAPTURE(fillEllipse(ellipse));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(fillEllipse(ellipse)))
        return;
    // CGContextFillEllipseInRect only supports solid colors.
    fillEllipseAsPath(ellipse);
}

void GraphicsContextCG::strokeEllipse(const FloatRect& ellipse)
{
    CAPTURE(strokeEllipse(ellipse));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(strokeEllipse(ellipse)))
        return;
    // CGContextStrokeEllipseInRect only supports solid colors.
    strokeEllipseAsPath(ellipse);
}

void GraphicsContextCG::beginPage(const FloatRect& pageRect)
{
    CAPTURE(unsupported("beginPage"_s));
    ensureStateIsCurrent();
    const RetainPtr<CGContextRef>& context = contextForDraw();
    if (!SWIFT_RENDERER(beginPDFPage(pageRect))) {
        ASSERT_NOT_REACHED();
        return;
    }

    ASSERT(!stackSize());
    m_state = GraphicsContextState { GraphicsContextState::basicChangeFlags, coreInterpolationQuality(context.get()) };
    SWIFT_RENDERER(resetState(m_state.imageInterpolationQuality()));
    didUpdateState(m_state);
}

void GraphicsContextCG::endPage()
{
    CAPTURE(unsupported("endPage"_s));
    if (!SWIFT_RENDERER(endPDFPage()))
        ASSERT_NOT_REACHED();
}

bool GraphicsContextCG::supportsInternalLinks() const
{
    return true;
}

void GraphicsContextCG::setDestinationForRect(const String& name, const FloatRect& destRect)
{
    CAPTURE(unsupported("setDestinationForRect"_s));
    SWIFT_RENDERER(setDestinationForRect(name.createCFString().get(), destRect));
}

void GraphicsContextCG::addDestinationAtPoint(const String& name, const FloatPoint& position)
{
    CAPTURE(unsupported("addDestinationAtPoint"_s));
    SWIFT_RENDERER(addDestinationAtPoint(name.createCFString().get(), position.x(), position.y()));
}

bool GraphicsContextCG::canUseShadowBlur() const
{
    return m_allowsShadowBlur && renderingMode() == RenderingMode::Unaccelerated && hasBlurredDropShadow() && !shadowsIgnoreTransforms();
}

bool GraphicsContextCG::consumeHasDrawn()
{
    bool hasDrawn = SWIFT_RENDERER(consumeHasDrawn()) || m_hasDrawn;
    m_hasDrawn = false;
    return hasDrawn;
}

#if HAVE(SUPPORT_HDR_DISPLAY)
void GraphicsContextCG::setMaxEDRHeadroom(std::optional<float> headroom)
{
    CAPTURE(setMaxEDRHeadroom(headroom));
    m_maxEDRHeadroom = headroom;
    SWIFT_RENDERER(setMaxEDRHeadroom(headroom.value_or(0), !!headroom));
}
#endif


}

#undef SWIFT_RENDERER

#if USE(APPLE_INTERNAL_SDK) && __has_include(<WebKitAdditions/IOSurfaceAdditionsAfter.mm>)
#include <WebKitAdditions/IOSurfaceAdditionsAfter.mm>
#endif

#endif
