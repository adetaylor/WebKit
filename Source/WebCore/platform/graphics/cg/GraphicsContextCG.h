/*
 * Copyright (C) 2006-2024 Apple Inc. All rights reserved.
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

#pragma once

#if USE(CG)

#include <WebCore/CGRendererSwiftBridge.h>
#include <WebCore/ColorSpaceCG.h>
#include <WebCore/GraphicsContext.h>
#include <wtf/ForbidHeapAllocation.h>
#include <wtf/Function.h>
#include <wtf/TZoneMalloc.h>

namespace WebCore {

class CGRendererCore;

class WEBCORE_EXPORT GraphicsContextCG : public GraphicsContext {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(GraphicsContextCG, WEBCORE_EXPORT);
public:
    enum CGContextSource {
        Unknown,
        CGContextFromCALayer
    };
    // Whether a blurred drop shadow may be drawn with ShadowBlur. A context that records its drawing passes No, so that CG
    // records the shadow.
    enum class AllowsShadowBlur : bool { No, Yes };
    GraphicsContextCG(CGContextRef, CGContextSource = CGContextSource::Unknown, std::optional<RenderingMode> knownRenderingMode = std::nullopt, AllowsShadowBlur = AllowsShadowBlur::Yes);

    ~GraphicsContextCG();

    bool hasPlatformContext() const final;

    // Returns the platform context for any purpose, including draws. Conservative estimate.
    CGContextRef platformContext() const final { return contextForDraw(); }

    const ColorSpace& colorSpace() const final;

    void save(GraphicsContextState::Purpose = GraphicsContextState::Purpose::SaveRestore) final;
    bool restore(GraphicsContextState::Purpose = GraphicsContextState::Purpose::SaveRestore) final;
    void saveTransform() final;
    bool restoreTransform() final;

    using GraphicsContext::drawNativeImage;
    void drawNativeImage(const NativeImage&, const FloatRect& destRect, const FloatRect& srcRect, RasterDrawingOptions = { }) final;
    void drawGlyphsImmediate(const FontBase&, std::span<const GlyphBufferGlyph>, std::span<const GlyphBufferAdvance>, const FloatPoint&, FontSmoothingMode) final;
    void drawRect(const FloatRect&, float borderThickness = 1) final;
    void drawLine(const FloatPoint&, const FloatPoint&) final;
    void drawEllipse(const FloatRect&) final;

    void drawPath(const Path&) final;
    void fillPath(const Path&) final;
    void strokePath(const Path&) final;

    void beginTransparencyLayer(float opacity) final;
    void beginTransparencyLayer(CompositeOperator, BlendMode) final;
    void endTransparencyLayer() final;

    void applyDeviceScaleFactor(float factor) final;

    using GraphicsContext::fillRect;
    void fillRect(const FloatRect&, RequiresClipToRect = RequiresClipToRect::Yes) final;
    void fillRect(const FloatRect&, const Color&) final;
    void fillRect(const FloatRect&, const Gradient&, const AffineTransform&, RequiresClipToRect = RequiresClipToRect::Yes) final;
    void fillRoundedRectImpl(const FloatRoundedRect&, const Color&) final;
    void fillRectWithRoundedHole(const FloatRect&, const FloatRoundedRect& roundedHoleRect, const Color&) final;
    void clearRect(const FloatRect&) final;
    void strokeRect(const FloatRect&, float lineWidth) final;
    void strokeArc(const PathArc&) final;
    void strokeLine(const PathDataLine&) final;

    void fillEllipse(const FloatRect& ellipse) final;
    void strokeEllipse(const FloatRect& ellipse) final;

    bool isCALayerContext() const final;
    bool knownToHaveFloatBasedBacking() const final;

    RenderingMode renderingMode() const final;

    void resetClip() final;
    void clip(const FloatRect&) final;
    void clipOut(const FloatRect&) final;

    void clipOut(const Path&) final;

    void clipPath(const Path&, WindRule = WindRule::EvenOdd) final;
    void clipTransformedPath(const AffineTransform&, const Path&, WindRule = WindRule::EvenOdd) final;

    void clipToNativeImage(const NativeImage&, const FloatRect&) final;

    IntRect clipBounds() const final;

    void setLineCap(LineCap) final;
    void setLineDash(const DashArray&, float dashOffset) final;
    void setLineJoin(LineJoin) final;
    void setMiterLimit(float) final;

    void drawPattern(const NativeImage&, const FloatRect& destRect, const FloatRect& tileRect, const AffineTransform& patternTransform, const FloatPoint& phase, const FloatSize& spacing, RasterDrawingOptions = { }) final;

    using GraphicsContext::scale;
    void scale(const FloatSize&) final;
    void rotate(float angleInRadians) final;
    void translate(float x, float y) final;

    void concatCTM(const AffineTransform&) final;
    void setCTM(const AffineTransform&) override;

    AffineTransform getCTM(IncludeDeviceScale = PossiblyIncludeDeviceScale) const override;

    void drawFocusRing(const Path&, float outlineWidth, const Color&, float zoomFactor) final;
    void drawFocusRing(const Vector<FloatRect>&, float outlineWidth, const Color&, float zoomFactor) final;

    void drawLinesForText(const FloatPoint&, float thickness, std::span<const FloatSegment>, bool isPrinting, bool doubleLines, StrokeStyle) final;

    void drawDotsForDocumentMarker(const FloatRect&, DocumentMarkerLineStyle) final;
    void drawSystemImage(SystemImage&, const FloatRect&) final;

    void beginPage(const FloatRect& pageRect) final;
    void unwindStateStack() final;
    void endPage() final;

    void setURLForRect(const URL&, const FloatRect&) final;

    void setDestinationForRect(const String& name, const FloatRect&) final;
    void addDestinationAtPoint(const String& name, const FloatPoint&) final;

    bool supportsInternalLinks() const final;

    bool canUseShadowBlur() const;

    FloatRect roundToDevicePixels(const FloatRect&) const;

    // Returns the platform context for draws. Any pending GraphicsContextState changes are
    // applied first, since a draw must observe the current state.
    const RetainPtr<CGContextRef>& contextForDraw() const LIFETIME_BOUND
    {
        ASSERT(m_cgContext);
        m_hasDrawn = true;
        // Applying the pending state does not change the observable state of the context.
        if (m_state.changes())
            const_cast<GraphicsContextCG&>(*this).updatePlatformContextState();
        return m_cgContext;
    }

    // Returns the platform context for purposes of context state change, not draws. Pending
    // GraphicsContextState changes are not applied, so this must not be used by anything that
    // observes the state.
    NODELETE const RetainPtr<CGContextRef>& contextForState() const;

    // Returns false if there has not been any potential draws since last call.
    // Returns true if there has been potential draws since last call.
    NODELETE bool consumeHasDrawn();

#if HAVE(SUPPORT_HDR_DISPLAY)
    void setMaxEDRHeadroom(std::optional<float>) final;
#endif

    bool canLendSwiftRenderer() const final;
    void releaseAssertNotInSwiftRendererCall() const final;

    class SwiftRendererLend;
    // Lends the context's renderer to a Swift receiver for one message: state() is the renderer, which the receiver's handler
    // takes inout. Until the lend ends, nothing else may use the renderer. A lender keeps a reference to the context and
    // registers for as long as it can lend (addSwiftRendererLender()); the context must have no lenders when destroyed. C++
    // only: Swift takes the state from the lend's C++ owner.
    static SwiftRendererLend lendSwiftRenderer(GraphicsContextCG&) __attribute__((availability(swift, unavailable)));

    // Testing only, for the differential harness: lends the renderer to what RemoteCGRenderer's handler for the message does,
    // then draws a rect or ellipse the handler declines as RemoteGraphicsContext's handler would. Returns false where the
    // handler declines a path segment, for the caller to draw it.
    enum class ReceiverMessageForTesting : uint8_t {
        Save, Restore, Translate, Rotate, Scale, SetCTM, ConcatCTM, SetFillPackedColor, SetStrokePackedColor,
        SetStrokePackedColorAndThickness, SetFillRule, SetStrokeThickness, SetStrokeStyle, SetCompositeMode, SetAlpha,
        SetImageInterpolationQuality, SetShouldAntialias, SetShouldSmoothFonts, SetShouldSubpixelQuantizeFonts, SetLineCap,
        SetLineJoin, SetMiterLimit, Clip, ClipOut, ResetClip, DrawLine, FillRect, FillEllipse, StrokeRect, StrokeEllipse,
        ClearRect, FillPathSegment, StrokePathSegment, DrawPathSegment, DrawRect, StrokeLinesWithColorAndThickness, FillPath,
        StrokePath, DrawPath, DrawNativeImage, DrawPattern, FillRoundedRect, FillRectWithRoundedHole, SaveTransform,
        RestoreTransform
    };
    // The path is FillPath's, StrokePath's or DrawPath's; the image DrawNativeImage's or DrawPattern's.
    WEBCORE_EXPORT bool applyReceiverMessageForTesting(const CGRendererReceiverTestMessage&, const Path* = nullptr, CGImageRef = nullptr) __attribute__((availability(swift, unavailable)));
    // The image of an image buffer that this draws (nativeImageForDrawing()), for a Swift receiver's draw of one.
    WEBCORE_EXPORT RefPtr<NativeImage> nativeImageForSwiftReceiver(ImageBuffer&) __attribute__((availability(swift, unavailable)));
    // Testing only: the renderer's saved levels, which include those only a Swift receiver saved.
    WEBCORE_EXPORT unsigned rendererSavedLevelCountForTesting() const __attribute__((availability(swift, unavailable)));
    // Testing only: calls the function as the context's own renderer call would, with the renderer busy, to reach what a call
    // that reached back into C++ would (a nested renderer call, a setter of the state the call borrows).
    WEBCORE_EXPORT void callInRendererCallForTesting(const Function<void()>&) const __attribute__((availability(swift, unavailable)));
    void addSwiftRendererLender() __attribute__((availability(swift, unavailable)));
    void removeSwiftRendererLender() __attribute__((availability(swift, unavailable)));
    // Lends the renderer, as a lender of its own, to a Swift replay into the context, which draws with it. Until the draw
    // returns, the context is this thread's replay context (swiftReplayContext()).
    template<typename Draw> static void lendSwiftRendererForReplay(GraphicsContextCG&, NOESCAPE const Draw&) __attribute__((availability(swift, unavailable)));
    // The context of the innermost Swift replay on this thread, if any.
    WEBCORE_EXPORT static GraphicsContextCG* swiftReplayContext() __attribute__((availability(swift, unavailable)));

private:
    WEBCORE_EXPORT static GraphicsContextCG* exchangeSwiftReplayContext(GraphicsContextCG*);

#if ASSERT_ENABLED
    // Tells GraphicsContextCGCapture whether the renderer is lent: nothing a Swift receiver does is recorded
    // (GraphicsContextCG.cpp's CAPTURE()).
    WEBCORE_EXPORT void setSwiftRendererLentForCapture(bool);
#endif

    // Has the renderer work out the color spaces it paints gradients and reads colors in, as the context has them (what a
    // lender's registration does, addSwiftRendererLender()), for the context's own draws that ask for them.
    void giveSwiftRendererColorSpaces();

    // Applying the pending state does not change the observable state of the context, so this is
    // usable from the const accessors.
    void updatePlatformContextStateIfNeeded() const;
    void updatePlatformContextState();

    // Whether the renderer, which this context keeps in place, is lent to a Swift receiver (SwiftRendererLend), or busy with
    // a call of the context's (withSwiftRenderer()).
    enum class SwiftRendererState : uint8_t { InPlace, InPlaceLent, InPlaceBusy };

    template<typename Function> decltype(auto) withSwiftRenderer(Function&&) const;
    void updateStaleState() final;
    void didUpdateStateForSwiftRenderer();

    const RetainPtr<CGContextRef> m_cgContext;
    // The CGRendererCore (CGRenderer.swift) this context draws with, built in place. GraphicsContextCG.cpp checks the size.
    // Where assertions are enabled the renderer also holds its GraphicsContextCGCapture's reference, 8 bytes.
#if ASSERT_ENABLED
    static constexpr size_t swiftRendererSize = 392 + 8;
#else
    static constexpr size_t swiftRendererSize = 392;
#endif
    alignas(8) mutable std::byte m_swiftRendererStorage[swiftRendererSize];
    mutable std::optional<ColorSpace> m_colorSpace;
    const RenderingMode m_renderingMode : 2; // NOLINT
    const bool m_isLayerCGContext : 1;
    const bool m_allowsShadowBlur : 1;
    // A byte of its own rather than a bitfield, so that lending and returning the renderer are single stores.
    mutable SwiftRendererState m_swiftRendererState;
    unsigned m_swiftRendererLenders { 0 };
    // Flag for pending draws. Start with true because we do not know what commands have been scheduled to the context.
    mutable bool m_hasDrawn : 1 { true };
};

class GraphicsContextCG::SwiftRendererLend {
    WTF_MAKE_NONCOPYABLE(SwiftRendererLend);
    WTF_FORBID_HEAP_ALLOCATION;
public:
    // The receiver may have changed the renderer's state: GraphicsContext's copy is brought up to date when next used.
    ~SwiftRendererLend()
    {
        if (m_context) {
            m_context->m_swiftRendererState = SwiftRendererState::InPlace;
            m_context->m_stateIsStale = true;
#if ASSERT_ENABLED
            m_context->setSwiftRendererLentForCapture(false);
#endif
        }
    }

    explicit operator bool() const { return m_context; }
    CGRendererCore& state() const { return *m_core; }

private:
    friend class GraphicsContextCG;

    SwiftRendererLend(GraphicsContextCG* context, CGRendererCore* core)
        : m_context(context)
        , m_core(core)
    {
    }

    GraphicsContextCG* const m_context;
    CGRendererCore* const m_core;
};

inline GraphicsContextCG::SwiftRendererLend GraphicsContextCG::lendSwiftRenderer(GraphicsContextCG& context)
{
    // Lent already means that something reached the renderer while a Swift receiver has it.
    RELEASE_ASSERT(context.m_swiftRendererState == SwiftRendererState::InPlace);
#if ASSERT_ENABLED
    context.setSwiftRendererLentForCapture(true);
#endif
    context.m_swiftRendererState = SwiftRendererState::InPlaceLent;
    // Only Swift reaches the renderer through this address.
    return SwiftRendererLend { &context, reinterpret_cast<CGRendererCore*>(context.m_swiftRendererStorage) };
}

template<typename Draw> void GraphicsContextCG::lendSwiftRendererForReplay(GraphicsContextCG& context, NOESCAPE const Draw& draw)
{
    context.addSwiftRendererLender();
    auto* outerReplayContext = exchangeSwiftReplayContext(&context);
    {
        auto lend = lendSwiftRenderer(context);
        draw(lend.state());
    }
    exchangeSwiftReplayContext(outerReplayContext);
    context.removeSwiftRendererLender();
}

CGAffineTransform getUserToBaseCTM(CGContextRef);

enum class SingularValueSelection : bool { Smallest, Largest };
CGFloat singularValue(CGAffineTransform userToBaseCTM, SingularValueSelection);

} // namespace WebCore

#include <WebCore/CGContextStateSaver.h>

#endif // USE(CG)
