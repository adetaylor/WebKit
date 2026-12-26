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
#include "CGUtilities.h"
#include "DisplayListRecorder.h"
#include "FloatConversion.h"
#include "Font.h"
#include "FontCascade.h"
#include "FreeformGradientRendererCPU.h"
#include "Gradient.h"
#include "ImageBuffer.h"
#include "ImageOrientation.h"
#include "Logging.h"
#include "MeshGradientRendererCPU.h"
#include "NativeImage.h"
#include "Path.h"
#include "PathCG.h"
#include "Pattern.h"
#include "Timer.h"
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <pal/spi/cg/ImageIOSPI.h>
#include <wtf/MathExtras.h>
#include <wtf/RuntimeApplicationChecks.h>
#include <wtf/RetainPtr.h>
#include <wtf/Scope.h>
#include <wtf/SetForScope.h>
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

// The one place that reaches the renderer, which is stored in place. Lent, it is a Swift receiver's until the lend ends
// (SwiftRendererLend). Busy for the length of each call, so that a renderer call nested in another, whose exclusive
// access to the renderer it would overlap, traps as one made while it is lent does.
template<typename Function> decltype(auto) GraphicsContextCG::withSwiftRenderer(Function&& function) const
{
    RELEASE_ASSERT(m_swiftRendererState == SwiftRendererState::InPlace);
    SetForScope busy { m_swiftRendererState, SwiftRendererState::InPlaceBusy, SwiftRendererState::InPlace };
    return function(*std::launder(reinterpret_cast<CGRendererCore*>(m_swiftRendererStorage)));
}

#if ASSERT_ENABLED
// GraphicsContextCGCapture's scope for the rest of a call it may record, nested calls included: it records only the
// outermost. A context lent to a Swift receiver has no scope, nor has one without a capture. The first
// statement of such a call, CAPTURE(), is given the call's own arguments, before any state update, adjustment or early
// return. A call that reaches the renderer directly is recorded by its Swift entry.
#define CAPTURE_SCOPE() \
    bool captureEntered = m_swiftRendererState == SwiftRendererState::InPlace && SWIFT_RENDERER(enterCapture()); \
    auto captureExit = makeScopeExit([&] { \
        if (captureEntered) \
            SWIFT_RENDERER(exitCapture()); \
    })
#define CAPTURE(call) \
    CAPTURE_SCOPE(); \
    if (captureEntered) \
        SWIFT_RENDERER(call)

void GraphicsContextCG::setSwiftRendererLentForCapture(bool isLent)
{
    SWIFT_RENDERER(setCaptureLent(isLent));
}
#else
#define CAPTURE(call)
#endif

GraphicsContextCG::GraphicsContextCG(CGContextRef cgContext, CGContextSource source, std::optional<RenderingMode> knownRenderingMode, AllowsShadowBlur allowsShadowBlur)
    : GraphicsContext(isDeferredForCGContext(cgContext) ? IsDeferred::Yes : IsDeferred::No, GraphicsContextState::basicChangeFlags, coreInterpolationQuality(cgContext))
    , m_cgContext(cgContext)
    , m_renderingMode(knownRenderingMode.value_or(renderingModeForCGContext(cgContext, source == GraphicsContextCG::CGContextFromCALayer)))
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
    SWIFT_RENDERER(createCapture(m_renderingMode, m_isLayerCGContext));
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
    giveSwiftRendererColorSpaces();
}

// The renderer works the color spaces out from its own context; the first call of colorSpace() marks the context drawn
// (contextForDraw()), as the draws that ask for them always have.
void GraphicsContextCG::giveSwiftRendererColorSpaces()
{
    colorSpace();
    SWIFT_RENDERER(ensureColorSpaces());
}

bool GraphicsContextCG::applyReceiverMessageForTesting(const CGRendererReceiverTestMessage& message, const Path* path, CGImageRef image)
{
    // What a lender's registration gives the renderer (addSwiftRendererLender()).
    giveSwiftRendererColorSpaces();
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

void GraphicsContextCG::callInRendererCallForTesting(const Function<void()>& function) const
{
    withSwiftRenderer([&](auto&) {
        function();
    });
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

bool GraphicsContextCG::canLendSwiftRenderer() const
{
    return true;
}

void GraphicsContextCG::releaseAssertNotInSwiftRendererCall() const
{
    RELEASE_ASSERT(m_swiftRendererState != SwiftRendererState::InPlaceBusy);
}

const RetainPtr<CGContextRef>& GraphicsContextCG::contextForState() const
{
    ASSERT(m_cgContext);
    return m_cgContext;
}

const ColorSpace& GraphicsContextCG::colorSpace() const
{
    if (!m_colorSpace)
        m_colorSpace = CGRendererContextColorSpace(contextForDraw().get());
    return *m_colorSpace;
}

// The renderer's top saved level (CGRendererCore::savedLevelKind()).
enum class SwiftRendererSavedLevel : uint8_t { None, Save, TransparencyLayer, ReceiverSave, ReceiverTransparencyLayer, Transform, ReceiverTransform };

static bool isReceiverLevel(SwiftRendererSavedLevel level)
{
    return level == SwiftRendererSavedLevel::ReceiverSave || level == SwiftRendererSavedLevel::ReceiverTransparencyLayer || level == SwiftRendererSavedLevel::ReceiverTransform;
}

void GraphicsContextCG::save(GraphicsContextState::Purpose purpose)
{
    CAPTURE(captureSave(static_cast<uint8_t>(purpose)));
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
    CAPTURE(captureRestore(static_cast<uint8_t>(purpose)));
    ensureStateIsCurrent();
    // A level that only a Swift receiver saved is the renderer's alone.
    auto level = static_cast<SwiftRendererSavedLevel>(SWIFT_RENDERER(savedLevelKind()));
    if (isReceiverLevel(level)) {
        if (purpose != static_cast<GraphicsContextState::Purpose>(SWIFT_RENDERER(savedLevelPurpose())))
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
    ensureStateIsCurrent();
    GraphicsContext::save(GraphicsContextState::Purpose::Transform);
    SWIFT_RENDERER(saveTransform());
}

// The renderer restores the CTM, which GraphicsContext's state doesn't hold for a platform context.
bool GraphicsContextCG::restoreTransform()
{
    CAPTURE(captureUnsupported(CGRendererCaptureUnsupported::RestoreTransform));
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
    // Levels that C++ saved and a Swift receiver has restored in the renderer.
    for (auto restores = SWIFT_RENDERER(takePendingCxxRestores()); restores && stackSize(); --restores)
        GraphicsContext::restore(m_state.purpose());
    SWIFT_RENDERER(takeStaleStateForCxx(m_state));
}

void GraphicsContextCG::drawNativeImage(const NativeImage& nativeImage, const FloatRect& destRect, const FloatRect& srcRect, RasterDrawingOptions options)
{
    CAPTURE(captureDrawNativeImage(nativeImage.platformImage().get(), destRect, srcRect, CGRendererImageOptionsFor(options)));
    updatePlatformContextStateIfNeeded();
    auto imageSize = nativeImage.size();
    CGRendererImageFacts facts { };
    facts.width = imageSize.width();
    facts.height = imageSize.height();
    facts.headroom = nativeImage.headroom();
    facts.resolutionScale = 1;
    facts.found = true;
    facts = CGRendererInvertedImageFacts(nativeImage, srcRect, options, facts);
    SWIFT_RENDERER(drawNativeImage(nativeImage.platformImage().get(), facts, destRect, srcRect, CGRendererImageOptionsFor(options)));
}

} // namespace WebCore

CGRendererGradientColorSpace::CGRendererGradientColorSpace(WebCore::ColorSpace contextColorSpace)
    : m_colorSpace(WebCore::Gradient::nonLinearColorSpace(WTF::move(contextColorSpace)))
{
}

CGColorRef CGRendererCopyCGColorForData(const CGRendererColorData& data, const CGRendererDestinationColorSpace& colorSpace)
{
    return WebCore::cachedCGColorInDestinationStandardRange(WebCore::colorFromData(data), colorSpace.colorSpace().value_or(WebCore::ColorSpace::SRGB())).leakRef();
}

CGColorRef CGRendererCopyCGColorForColor(const WebCore::Color& color, const CGRendererDestinationColorSpace& colorSpace)
{
    return WebCore::cachedCGColorInDestinationStandardRange(color, colorSpace.colorSpace().value_or(WebCore::ColorSpace::SRGB())).leakRef();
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
        .textMatrix = computeTextMatrix(font),
        .verticalTranslationMatrix = verticalTranslationMatrix,
        .fontSize = platformData.size(),
        .syntheticBoldOffset = font.syntheticBoldOffset(),
        .ascentDelta = isVertical ? font.fontMetrics().ascent(FontBaseline::Ideographic) - font.fontMetrics().ascent() : 0,
        .isVertical = isVertical,
        .isColorBitmapFont = platformData.isColorBitmapFont(),
        .allowsAntialiasing = font.allowsAntialiasing(),
        .hasComplexColorFormatTables = isInGPUProcess() && font.hasComplexColorFormatGlyphTables(),
        .draws = platformData.size() > 0,
    };
#if ASSERT_ENABLED
    // Only GraphicsContextCGCapture reads these, so a Release build leaves them zero.
    facts.platformSize = platformData.size();
    facts.captureFlags = static_cast<uint8_t>((platformData.syntheticBold() ? 1 : 0) | (platformData.syntheticOblique() ? 2 : 0) | (isVertical ? 4 : 0) | (font.isTextOrientationFallback() ? 8 : 0));
#endif
    return ctFont;
}

WebCore::GraphicsDropShadow CGRendererDropShadowFromValues(const CGRendererShadowValues& values, const CGRendererColorData& color)
{
    return { { values.width, values.height }, values.radius, WebCore::colorFromData(color), values.legacyRadius ? WebCore::ShadowRadiusMode::Legacy : WebCore::ShadowRadiusMode::Default, values.opacity };
}

void CGRendererSetStateDropShadow(WebCore::GraphicsContextState& state, bool hasDropShadow, const WebCore::GraphicsDropShadow& dropShadow)
{
    state.setDropShadow(hasDropShadow ? std::optional { dropShadow } : std::nullopt);
}

void CGRendererSetStateStyle(WebCore::GraphicsContextState& state, WebCore::StyleKind styleKind, const WebCore::GraphicsDropShadow& dropShadow, const WebCore::FloatSize& blurRadius)
{
#if !HAVE(CGSTYLE_COLORMATRIX_BLUR)
    UNUSED_PARAM(blurRadius);
#endif
    if (styleKind == WebCore::StyleKind::DropShadow)
        state.setStyle(WebCore::GraphicsStyle { dropShadow });
#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
    else if (styleKind == WebCore::StyleKind::GaussianBlur)
        state.setStyle(WebCore::GraphicsStyle { WebCore::GraphicsGaussianBlur { blurRadius } });
#endif
    else
        state.setStyle(std::nullopt);
}

#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
void CGRendererSetStateColorMatrixStyle(WebCore::GraphicsContextState& state, const CGRendererColorMatrix& matrix)
{
    WebCore::GraphicsColorMatrix colorMatrix;
    for (auto [destination, source] : zippedRange(colorMatrix.values, matrix.values))
        destination = source;
    state.setStyle(WebCore::GraphicsStyle { colorMatrix });
}
#endif

#if ASSERT_ENABLED
CTFontRef CGRendererCopyGlyphRunFont(const CGRendererGlyphRun& run)
{
    return static_cast<CTFontRef>(CFRetain(run.font()));
}

CGRendererCapturePath::CGRendererCapturePath(const WebCore::Path& path)
{
    if (auto line = path.singleDataLine()) {
        m_elements.append(CGRendererPathSegmentValues(WebCore::PathSegment { *line }));
        return;
    }
    path.applyElements([&](const WebCore::PathElement& element) {
        CGRendererPathSegment segment { };
        unsigned points = 0;
        switch (element.type) {
        case WebCore::PathElement::Type::MoveToPoint:
            segment.kind = CGRendererPathSegmentKind::MoveTo;
            points = 1;
            break;
        case WebCore::PathElement::Type::AddLineToPoint:
            segment.kind = CGRendererPathSegmentKind::LineTo;
            points = 1;
            break;
        case WebCore::PathElement::Type::AddQuadCurveToPoint:
            segment.kind = CGRendererPathSegmentKind::QuadCurveTo;
            points = 2;
            break;
        case WebCore::PathElement::Type::AddCurveToPoint:
            segment.kind = CGRendererPathSegmentKind::BezierCurveTo;
            points = 3;
            break;
        case WebCore::PathElement::Type::CloseSubpath:
            segment.kind = CGRendererPathSegmentKind::CloseSubpath;
            break;
        }
        if (points > 0) {
            segment.values[0] = element.points.at(0).x();
            segment.values[1] = element.points.at(0).y();
        }
        if (points > 1) {
            segment.values[2] = element.points.at(1).x();
            segment.values[3] = element.points.at(1).y();
        }
        if (points > 2) {
            segment.values[4] = element.points.at(2).x();
            segment.values[5] = element.points.at(2).y();
        }
        m_elements.append(segment);
    });
}

uint32_t CGRendererGradientInterpolationMethod(const WebCore::Gradient& gradient)
{
    auto method = gradient.colorInterpolationMethod();
    uint8_t hue = WTF::switchOn(method.colorSpace, [](const auto& colorSpace) -> uint8_t {
        if constexpr (requires { colorSpace.hueInterpolationMethod; })
            return static_cast<uint8_t>(colorSpace.hueInterpolationMethod);
        else
            return 0;
    });
    return static_cast<uint32_t>(method.colorSpace.index()) | (static_cast<uint32_t>(hue) << 8) | (static_cast<uint32_t>(method.alphaPremultiplication) << 16);
}
#endif // ASSERT_ENABLED

#if HAVE(CGSTYLE_COLORMATRIX_BLUR)
CGRendererOptionalColorMatrix CGRendererAXInvertColorMatrix(const WebCore::NativeImage& nativeImage, const WebCore::FloatRect& sourceRect, WebCore::RasterDrawingOptions options)
{
#if ENABLE(AX_CUSTOM_COLOR_MODE)
    auto invertContent = options.invertContent();
    if (invertContent != WebCore::InvertContent::Yes && invertContent != WebCore::InvertContent::Forced)
        return std::nullopt;
    auto colorMatrix = [&] -> std::optional<WebCore::GraphicsColorMatrix> {
        if (invertContent == WebCore::InvertContent::Forced)
            return WebCore::AXCustomColorModeController::colorPreservingInvertMatrix();
        auto normalizedSourceRect = options.orientation() == WebCore::ImageOrientation::Orientation::None ? std::optional { WebCore::normalizeRect(sourceRect) } : std::nullopt;
        return WebCore::AXCustomColorModeController::colorMatrixForImageInversion(nativeImage.paintTimeTransformation(normalizedSourceRect));
    }();
    if (!colorMatrix)
        return std::nullopt;
    CGRendererColorMatrix matrix;
    for (auto [destination, source] : zippedRange(matrix.values, colorMatrix->values))
        destination = source;
    return matrix;
#else
    UNUSED_PARAM(nativeImage);
    UNUSED_PARAM(sourceRect);
    UNUSED_PARAM(options);
    return std::nullopt;
#endif
}
#endif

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
    facts = CGRendererInvertedImageFacts(*image, scaledSourceRect, options, facts);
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
RefPtr<WebCore::NativeImage> CGRendererVideoFrameNativeImage(CVPixelBufferRef pixelBuffer, const MediaTime& presentationTime, bool isMirrored, WebCore::VideoFrameRotation rotation, const WebCore::PlatformVideoColorSpace& colorSpace, bool ignoresAlpha)
{
    return WebCore::VideoFrameCV::create(presentationTime, isMirrored, rotation, RetainPtr { pixelBuffer }, WebCore::PlatformVideoColorSpace { colorSpace }, ignoresAlpha ? WebCore::VideoFrameCV::ShouldIgnoreAlpha::Yes : WebCore::VideoFrameCV::ShouldIgnoreAlpha::No)->copyNativeImage();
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

CGRendererBrushSource::CGRendererBrushSource(Ref<const WebCore::Pattern>&& pattern)
    : m_gradientSpaceTransform(CGAffineTransformIdentity)
    , m_pattern(WTF::move(pattern))
{
}

CGRendererBrushSource CGRendererNativeImagePatternBrushSource(WebCore::NativeImage& tileImage, const WebCore::PatternParameters& parameters)
{
    return CGRendererBrushSource { WebCore::Pattern::create({ Ref { tileImage } }, parameters) };
}

CGRendererBrushSource CGRendererImageBufferPatternBrushSource(WebCore::ImageBuffer& tileImageBuffer, const WebCore::PatternParameters& parameters)
{
    return CGRendererBrushSource { WebCore::Pattern::create({ Ref { tileImageBuffer } }, parameters) };
}

CGImageRef CGRendererCopyPatternTileImage(const WebCore::Pattern& pattern)
{
    RefPtr nativeImage = pattern.tileNativeImage();
    if (!nativeImage)
        return nullptr;
    return RetainPtr { nativeImage->platformImage() }.leakRef();
}

CFURLRef CGRendererCopyURL(const URL& link)
{
    return link.createCFURL().leakRef();
}

WebCore::FloatRect CGRendererRectOfRoundedRect(const WebCore::FloatRoundedRect& rect)
{
    return rect.rect();
}

CGGradientRef CGRendererCopyBrushGradient(const CGRendererBrushSource& source, const CGRendererGradientColorSpace& colorSpace)
{
    RefPtr gradient = source.gradient();
    if (!gradient)
        return nullptr;
    return RetainPtr { gradient->platformGradient(colorSpace.m_colorSpace) }.leakRef();
}

void CGRendererSetContextPath(CGContextRef context, const WebCore::Path& path)
{
    CGContextBeginPath(context);
    WebCore::addToCGContextPath(context, path);
}

WebCore::Path CGRendererPathOfSegment(CGRendererPathSegment segment)
{
    return WebCore::Path { CGRendererPathSegmentFromValues(segment) };
}

CGColorRef CGRendererCopyCachedColor(uint32_t packedColor)
{
    return WebCore::cachedCGColor(WebCore::Color { WebCore::asSRGBA(WebCore::PackedColor::RGBA { packedColor }) }).leakRef();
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

void CGRendererClipOutToPathImpl(CGContextRef context, const WebCore::PathImpl& impl)
{
    CGContextBeginPath(context);
    CGContextAddRect(context, CGContextGetClipBoundingBox(context));
    WebCore::addToCGContextPath(context, impl);
    CGContextEOClip(context);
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
    CAPTURE(captureDrawPattern(nativeImage.platformImage().get(), destRect, tileRect, patternTransform, phase.x(), phase.y(), spacing.width(), spacing.height(), options.compositeOperator(), options.blendMode(), options.interpolationQuality()));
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

    auto imageSize = nativeImage.size();
    SWIFT_RENDERER(drawPattern(nativeImage.platformImage().get(), imageSize.width(), imageSize.height(), destRect.x(), destRect.y(), destRect.width(), destRect.height(), tileRect.x(), tileRect.y(), tileRect.width(), tileRect.height(), patternTransform.a(), patternTransform.d(), phase.x(), phase.y(), spacing.width(), spacing.height(), options.compositeOperator(), options.blendMode(), options.interpolationQuality()));
}

// Draws a filled rectangle with a stroked border.
void GraphicsContextCG::drawRect(const FloatRect& rect, float borderThickness)
{
    CAPTURE(captureDrawRect(rect, borderThickness));
    updatePlatformContextStateIfNeeded();
    // FIXME: this function does not handle patterns and gradients like drawPath does, it probably should.
    ASSERT(!rect.isEmpty());
    // Read before the renderer is: a read of a stale state brings it up to date from the renderer (updateStaleState()).
    bool fillIsNotStrokeColor = fillColor() != strokeColor();
    SWIFT_RENDERER(drawRect(rect, borderThickness, fillIsNotStrokeColor));
}

// This is only used to draw borders.
void GraphicsContextCG::drawLine(const FloatPoint& point1, const FloatPoint& point2)
{
    CAPTURE(captureDrawLine(point1.x(), point1.y(), point2.x(), point2.y()));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(drawLine(point1.x(), point1.y(), point2.x(), point2.y()));
}

void GraphicsContextCG::drawGlyphsImmediate(const FontBase& font, std::span<const GlyphBufferGlyph> glyphs, std::span<const GlyphBufferAdvance> advances, const FloatPoint& point, FontSmoothingMode smoothingMode)
{
#if ASSERT_ENABLED
    CAPTURE_SCOPE();
#endif
    updatePlatformContextStateIfNeeded();
    CGRendererGlyphFontFacts facts;
    CTFontRef ctFont = CGRendererGlyphFontFactsOf(font, facts);
#if ASSERT_ENABLED
    // The call's own arguments, before the early returns: a font without a CTFont ends the stream.
    if (captureEntered) {
        if (ctFont)
            SWIFT_RENDERER(captureDrawGlyphs(CGRendererGlyphRun { ctFont, glyphs, advances }, facts, point.x(), point.y(), static_cast<uint8_t>(smoothingMode)));
        else
            SWIFT_RENDERER(captureFontUnavailable());
    }
#endif
    if (!ctFont || !facts.draws)
        return;
    // A shadow with no blur may be drawn as glyphs in its color, which the renderer makes in the context's color space.
    if (auto shadow = dropShadow(); shadow && shadow->color.isValid() && !shadow->radius)
        giveSwiftRendererColorSpaces();
    bool isInAnyTransparencyLayer = isInTransparencyLayer() || SWIFT_RENDERER(hasReceiverTransparencyLayer());
    bool inGPUProcessComplexGlyphs = isInGPUProcess() && facts.hasComplexColorFormatTables && font.hasAnyComplexColorFormatGlyphs(glyphs);
    SWIFT_RENDERER(drawGlyphs(CGRendererGlyphRun { ctFont, glyphs, advances }, facts, static_cast<uint8_t>(smoothingMode), inGPUProcessComplexGlyphs, isInAnyTransparencyLayer, point.x(), point.y()));
}

void GraphicsContextCG::drawEllipse(const FloatRect& rect)
{
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(drawEllipse(rect));
}

void GraphicsContextCG::drawPath(const Path& path)
{
    CAPTURE(captureDrawPath(CGRendererCapturePath(path)));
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
    CAPTURE(captureFillPath(CGRendererCapturePath(path)));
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
    SWIFT_RENDERER(fillPathWithGradient(path));
}

void GraphicsContextCG::strokePath(const Path& path)
{
    CAPTURE(captureStrokePath(CGRendererCapturePath(path)));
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

    // A gradient strokes in the clip of the path's own stroked segments, as fillPath() fills.
    SWIFT_RENDERER(strokePathWithGradient(path));
}

void GraphicsContextCG::fillRect(const FloatRect& rect, RequiresClipToRect requiresClipToRect)
{
    CAPTURE(captureFillRect(rect, requiresClipToRect == RequiresClipToRect::Yes));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(fillRect(rect, requiresClipToRect == RequiresClipToRect::Yes));
}

void GraphicsContextCG::fillRect(const FloatRect& rect, const Gradient& gradient, const AffineTransform& gradientSpaceTransform, RequiresClipToRect requiresClipToRect)
{
    CAPTURE(captureFillRectWithGradient(rect, CGRendererGradientBrushSource(gradient, gradientSpaceTransform), requiresClipToRect == RequiresClipToRect::Yes));
    // The draw observes the current state, as paintGradientInClip()'s contextForDraw() applied it.
    updatePlatformContextStateIfNeeded();
    // The gradient is the fill brush's or one of its own, so the brush's gradient colors don't cover it.
    giveSwiftRendererColorSpaces();
    SWIFT_RENDERER(fillRect(rect, CGRendererGradientBrushSource(gradient, gradientSpaceTransform), requiresClipToRect == RequiresClipToRect::Yes));
}

void GraphicsContextCG::fillRect(const FloatRect& rect, const Color& color)
{
    CAPTURE(captureFillRectWithColor(rect, colorData(color)));
    updatePlatformContextStateIfNeeded();
    // A color that isn't sRGBA8 inline is converted in the context's color space, which the renderer is given once. A
    // packed color doesn't ask for it, as colorSpace() needs the context and marks it drawn (contextForDraw()).
    if (!color.tryGetAsPackedInline())
        giveSwiftRendererColorSpaces();
    // Read before the renderer is, as drawRect()'s.
    bool changesFillColor = fillColor() != color;
    SWIFT_RENDERER(fillRect(rect, color, changesFillColor));
}

void GraphicsContextCG::fillRoundedRectImpl(const FloatRoundedRect& rect, const Color& color)
{
    CAPTURE(captureFillRoundedRect(CGRendererRoundedRectOf(rect), colorData(color)));
    updatePlatformContextStateIfNeeded();
    if (!color.tryGetAsPackedInline())
        giveSwiftRendererColorSpaces();
    bool changesFillColor = fillColor() != color;
    SWIFT_RENDERER(fillRoundedRect(rect, color, changesFillColor));
}

void GraphicsContextCG::fillRectWithRoundedHole(const FloatRect& rect, const FloatRoundedRect& roundedHoleRect, const Color& color)
{
    CAPTURE(captureFillRectWithRoundedHole(rect, CGRendererRoundedRectOf(roundedHoleRect), colorData(color)));
    // The edges of the rect are assumed to be clipped out, so only the shadow cast inside the hole is drawn.
    updatePlatformContextStateIfNeeded();
    if (!color.tryGetAsPackedInline())
        giveSwiftRendererColorSpaces();
    bool changesFillColor = fillColor() != color;
    SWIFT_RENDERER(fillRectWithRoundedHole(rect, roundedHoleRect, color, changesFillColor));
}

void GraphicsContextCG::resetClip()
{
    SWIFT_RENDERER(resetClip());
}

void GraphicsContextCG::clip(const FloatRect& rect)
{
    SWIFT_RENDERER(clip(rect));
}

void GraphicsContextCG::clipOut(const FloatRect& rect)
{
    SWIFT_RENDERER(clipOut(rect));
}

// The CGPath a clip adds of a Path, made without giving the caller's Path one (Path::platformPath() would): none for a Path
// without segments, a CGPath of the single segment, or the CGPath of its PathStream's segments or its PathCG.
static RetainPtr<CGPathRef> platformPathForClip(const Path& path)
{
    if (path.isEmpty())
        return nullptr;
    if (auto* segment = path.singleSegmentIfExists())
        return RetainPtr<CGPathRef> { Path { PathSegment { *segment } }.platformPath() };
    return adoptCF(CGRendererCopyPlatformPath(*path.asImpl()));
}

void GraphicsContextCG::clipOut(const Path& path)
{
    CAPTURE(captureClipOutPath(CGRendererCapturePath(path)));
    // The clip's bounds, even-odd with the Path's own segments, which PathCG adds to the context's path one by one under the
    // context's transform: a CGPath of them placed by the transform differs for a non-finite rect. The pending state is
    // applied first, and the context is marked drawn, by contextForDraw().
    CGContextRef context = contextForDraw().get();
    CGContextBeginPath(context);
    CGContextAddRect(context, CGContextGetClipBoundingBox(context));
    if (!path.isEmpty())
        addToCGContextPath(context, path);
    CGContextEOClip(context);
}

void GraphicsContextCG::clipPath(const Path& path, WindRule clipRule)
{
    CAPTURE(captureClipPath(CGRendererCapturePath(path), clipRule == WindRule::EvenOdd));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(clipToPath(platformPathForClip(path).get(), clipRule == WindRule::EvenOdd));
}

void GraphicsContextCG::clipTransformedPath(const AffineTransform& pathTransform, const Path& path, WindRule clipRule)
{
    updatePlatformContextStateIfNeeded();
    RetainPtr platformPath = platformPathForClip(path);
    if (!platformPath) {
        SWIFT_RENDERER(clipToPath(nullptr, false));
        return;
    }
    SWIFT_RENDERER(clipTransformedPath(pathTransform, platformPath.get(), clipRule == WindRule::EvenOdd));
}

void GraphicsContextCG::clipToNativeImage(const NativeImage& nativeImage, const FloatRect& destRect)
{
    CAPTURE(captureUnsupported(CGRendererCaptureUnsupported::ClipToImageBuffer));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(clipToMask(nativeImage.platformImage().get(), destRect));
}

IntRect GraphicsContextCG::clipBounds() const
{
    m_hasDrawn = true;
    return enclosingIntRect(SWIFT_RENDERER(clipBoundingBox()));
}

void GraphicsContextCG::beginTransparencyLayer(float opacity)
{
    CAPTURE(captureBeginTransparencyLayer(opacity));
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
    CAPTURE(captureBeginTransparencyLayerWithCompositeMode(compositeOperator, blendMode));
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
    CAPTURE(captureEndTransparencyLayer());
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

CGRendererColorData colorData(const Color& color)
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

Color colorFromData(const CGRendererColorData& values)
{
    if (!values.form || values.form > 2 || values.colorSpace > static_cast<uint8_t>(ColorSpaceName::XYZ_D65))
        return { };
    Variant<PackedColor::RGBA, OutOfLineColorDataForIPC> data = PackedColor::RGBA { values.packedColor };
    if (values.form == 2)
        data = OutOfLineColorDataForIPC { static_cast<ColorSpaceName>(values.colorSpace), values.c1, values.c2, values.c3, values.alpha };
    return Color { std::optional { ColorDataForIPC { values.isSemantic, values.usesFunctionSerialization, WTF::move(data) } } };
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

    // A fill or stroke brush's color that isn't sRGBA8 inline is converted in the context's color space, whose first call
    // (colorSpace()) marks the context drawn. The renderer works the spaces out from its own context when a change asks.
    if ((changes.contains(GraphicsContextState::Change::FillBrush) && !m_state.fillBrush().color().tryGetAsPackedInline())
        || (changes.contains(GraphicsContextState::Change::StrokeBrush) && !m_state.strokeBrush().color().tryGetAsPackedInline()))
        colorSpace();

    SWIFT_RENDERER(applyStateChanges(m_state, changes.toRaw()));
    if (changes.contains(GraphicsContextState::Change::FillBrush))
        SWIFT_RENDERER(setCxxBrush(m_state.fillBrush(), m_state.fillBrush().color(), true));
    if (changes.contains(GraphicsContextState::Change::StrokeBrush))
        SWIFT_RENDERER(setCxxBrush(m_state.strokeBrush(), m_state.strokeBrush().color(), false));
}

void GraphicsContextCG::updatePlatformContextStateIfNeeded() const
{
    if (m_state.changes())
        const_cast<GraphicsContextCG&>(*this).updatePlatformContextState();
}

void GraphicsContextCG::updatePlatformContextState()
{
#if ASSERT_ENABLED
    // Recorded as the state the update brings the renderer to, only where the update isn't inside a recorded call: the
    // changes are the state's own, before didUpdateStateForSwiftRenderer() adds to them.
    auto changes = m_state.changes();
#endif
    didUpdateStateForSwiftRenderer();
#if ASSERT_ENABLED
    SWIFT_RENDERER(captureStateUpdate(changes.toRaw()));
#endif
}

void GraphicsContextCG::setMiterLimit(float limit)
{
    SWIFT_RENDERER(setMiterLimit(limit));
}

void GraphicsContextCG::clearRect(const FloatRect& r)
{
    CAPTURE(captureClearRect(r));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(clearRect(r));
}

void GraphicsContextCG::strokeRect(const FloatRect& rect, float lineWidth)
{
    CAPTURE(captureStrokeRect(rect, lineWidth));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(strokeRect(rect, lineWidth));
}

void GraphicsContextCG::strokeArc(const PathArc& arc)
{
    CAPTURE(captureStrokeArc(arc.center.x(), arc.center.y(), arc.radius, arc.startAngle, arc.endAngle, arc.direction == RotationDirection::Counterclockwise));
    updatePlatformContextStateIfNeeded();
    if (!SWIFT_RENDERER(strokeArc(arc.center.x(), arc.center.y(), arc.radius, arc.startAngle, arc.endAngle, arc.direction == RotationDirection::Counterclockwise)))
        GraphicsContext::strokeArc(arc);
}

void GraphicsContextCG::strokeLine(const PathDataLine& line)
{
    CAPTURE(captureStrokeLine(line.start().x(), line.start().y(), line.end().x(), line.end().y()));
    updatePlatformContextStateIfNeeded();
    // Gradient stroking requires building a stroked path and clipping to it: strokePath() via the base class.
    if (!SWIFT_RENDERER(strokeLine(line.start().x(), line.start().y(), line.end().x(), line.end().y())))
        GraphicsContext::strokeLine(line);
}

void GraphicsContextCG::setLineCap(LineCap cap)
{
    SWIFT_RENDERER(setLineCap(cap));
}

void GraphicsContextCG::setLineDash(const DashArray& dashes, float dashOffset)
{
    withSwiftRenderer([&](auto& renderer) {
        CGRendererSetLineDash(renderer, CGRendererDashes { dashes.span() }, dashOffset);
    });
}

void GraphicsContextCG::setLineJoin(LineJoin join)
{
    SWIFT_RENDERER(setLineJoin(join));
}

// The transform functions below apply the pending state to the platform context even though they
// do not draw. Shadows and styles are converted to device space using the user to base transform,
// so a pending shadow or style has to reach the context while the transform it was set under is
// still current. The same applies to the base transform change in applyDeviceScaleFactor().

void GraphicsContextCG::scale(const FloatSize& size)
{
    SWIFT_RENDERER(scale(size.width(), size.height()));
}

void GraphicsContextCG::rotate(float angle)
{
    SWIFT_RENDERER(rotate(angle));
}

void GraphicsContextCG::translate(float x, float y)
{
    SWIFT_RENDERER(translate(x, y));
}

void GraphicsContextCG::concatCTM(const AffineTransform& transform)
{
    SWIFT_RENDERER(concatCTM(transform));
}

void GraphicsContextCG::setCTM(const AffineTransform& transform)
{
    SWIFT_RENDERER(setCTM(transform));
}

AffineTransform GraphicsContextCG::getCTM(IncludeDeviceScale includeScale) const
{
    m_hasDrawn = true;
    return SWIFT_RENDERER(ctm(includeScale == DefinitelyIncludeDeviceScale));
}

FloatRect GraphicsContextCG::roundToDevicePixels(const FloatRect& rect) const
{
    return SWIFT_RENDERER(roundToDevicePixels(rect));
}

void GraphicsContextCG::drawLinesForText(const FloatPoint& origin, float thickness, std::span<const FloatSegment> lineSegments, bool isPrinting, bool doubleLines, StrokeStyle strokeStyle)
{
    CAPTURE(captureDrawLinesForText(CGRendererSegments { lineSegments }, origin.x(), origin.y(), thickness, isPrinting, doubleLines, static_cast<uint8_t>(strokeStyle)));
    updatePlatformContextStateIfNeeded();
    auto [rects, color] = computeRectsAndStrokeColorForLinesForText(origin, thickness, lineSegments, isPrinting, doubleLines, strokeStyle);
    if (rects.isEmpty())
        return;
    if (!color.tryGetAsPackedInline())
        giveSwiftRendererColorSpaces();
    bool changesFillColor = fillColor() != color;
    SWIFT_RENDERER(fillRects(CGRendererRects { rects.span() }, color, changesFillColor));
}

void GraphicsContextCG::drawFocusRing(const Path& path, float, const Color& color, float zoomFactor)
{
    CAPTURE(captureUnsupported(CGRendererCaptureUnsupported::DrawFocusRing));
    updatePlatformContextStateIfNeeded();
    if (path.isEmpty())
        return;
    SWIFT_RENDERER(drawFocusRing(protect(path.platformPath()).get(), cachedCGColor(color).get(), zoomFactor));
}

void GraphicsContextCG::drawDotsForDocumentMarker(const FloatRect& rect, DocumentMarkerLineStyle style)
{
    CAPTURE(captureDrawDotsForDocumentMarker(rect, static_cast<uint8_t>(style.mode), colorData(style.color)));
    updatePlatformContextStateIfNeeded();
    SWIFT_RENDERER(drawDotsForDocumentMarker(rect, style.mode, cachedCGColor(style.color).get()));
}

void GraphicsContextCG::drawSystemImage(SystemImage& systemImage, const FloatRect& destinationRect)
{
    CAPTURE(captureUnsupported(CGRendererCaptureUnsupported::DrawSystemImage));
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
    SWIFT_RENDERER(setURLForRect(link.createCFURL().get(), destRect));
}

bool GraphicsContextCG::isCALayerContext() const
{
    return m_isLayerCGContext;
}

bool GraphicsContextCG::knownToHaveFloatBasedBacking() const
{
    // As contextForDraw() does, this applies the pending state; the renderer's entry marks the context drawn.
    updatePlatformContextStateIfNeeded();
    return SWIFT_RENDERER(knownToHaveFloatBasedBacking());
}

RenderingMode GraphicsContextCG::renderingMode() const
{
    return m_renderingMode;
}

void GraphicsContextCG::applyDeviceScaleFactor(float deviceScaleFactor)
{
    CAPTURE(captureApplyDeviceScaleFactor(deviceScaleFactor));
    GraphicsContext::applyDeviceScaleFactor(deviceScaleFactor);
    // CoreGraphics expects the base CTM of a HiDPI context to have the scale factor applied to it. Failing to change the
    // base level CTM will cause certain CG features, such as focus rings, to draw with a scale factor of 1 rather than the
    // actual scale factor.
    SWIFT_RENDERER(applyDeviceScaleFactorToBaseCTM(deviceScaleFactor));
}

void GraphicsContextCG::fillEllipse(const FloatRect& ellipse)
{
    CAPTURE(captureFillEllipse(ellipse));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(fillEllipse(ellipse)))
        return;
    // CGContextFillEllipseInRect only supports solid colors.
    fillEllipseAsPath(ellipse);
}

void GraphicsContextCG::strokeEllipse(const FloatRect& ellipse)
{
    CAPTURE(captureStrokeEllipse(ellipse));
    updatePlatformContextStateIfNeeded();
    if (SWIFT_RENDERER(strokeEllipse(ellipse)))
        return;
    // CGContextStrokeEllipseInRect only supports solid colors.
    strokeEllipseAsPath(ellipse);
}

void GraphicsContextCG::beginPage(const FloatRect& pageRect)
{
    CAPTURE(captureUnsupported(CGRendererCaptureUnsupported::BeginPage));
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
    if (!SWIFT_RENDERER(endPDFPage()))
        ASSERT_NOT_REACHED();
}

bool GraphicsContextCG::supportsInternalLinks() const
{
    return true;
}

void GraphicsContextCG::setDestinationForRect(const String& name, const FloatRect& destRect)
{
    SWIFT_RENDERER(setDestinationForRect(name.createCFString().get(), destRect));
}

void GraphicsContextCG::addDestinationAtPoint(const String& name, const FloatPoint& position)
{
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
    SWIFT_RENDERER(setMaxEDRHeadroom(headroom.value_or(0), !!headroom));
}
#endif


}

#undef SWIFT_RENDERER

#if USE(APPLE_INTERNAL_SDK) && __has_include(<WebKitAdditions/IOSurfaceAdditionsAfter.mm>)
#include <WebKitAdditions/IOSurfaceAdditionsAfter.mm>
#endif

#endif
