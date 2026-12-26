/*
 * Copyright (C) 2016-2023 Apple Inc. All rights reserved.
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

#include <WebCore/DisplayList.h>
#include <WebCore/DisplayListItems.h>
#include <WebCore/GraphicsContext.h>
#include <WebCore/TextFlags.h>
#include <wtf/Noncopyable.h>
#include <wtf/TZoneMalloc.h>

#if USE(CORE_TEXT)
#include <WebCore/DrawGlyphsRecorder.h>
#endif

namespace WebCore {

class FloatPoint;
class FloatRect;
class Font;
class GlyphBuffer;
class Gradient;
class SourceImage;
class VideoFrame;

struct RasterDrawingOptions;

namespace DisplayList {

FloatRect inverseMappedRect(AffineTransform, FloatRect);

class Recorder : public GraphicsContext {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(Recorder, WEBCORE_EXPORT);
    WTF_MAKE_NONCOPYABLE(Recorder);
public:
    enum class DrawGlyphsMode {
        Normal,
        // Deconstruct different text layers into separate DrawGlyphs commands. Allows for doing the deconstruct work once during recording instead of
        // multiple times during multiple playbacks.
        Deconstruct,
#if USE(SKIA)
        TextBlob
#endif
    };

    Recorder(const GraphicsContextState& state, const FloatRect& initialClip, const AffineTransform& transform, const ColorSpace& colorSpace, DrawGlyphsMode drawGlyphsMode = DrawGlyphsMode::Normal)
        : Recorder(IsDeferred::Yes, state, initialClip, transform, colorSpace, drawGlyphsMode)
    {
    }
    WEBCORE_EXPORT virtual ~Recorder();

    WEBCORE_EXPORT void appendDisplayList(const DisplayList&);

    NODELETE WEBCORE_EXPORT FloatRect initialClip() const;

protected:
    WEBCORE_EXPORT Recorder(IsDeferred, const GraphicsContextState&, const FloatRect& initialClip, const AffineTransform&, const ColorSpace&, DrawGlyphsMode);

protected:
    WEBCORE_EXPORT void updateStateForSave(GraphicsContextState::Purpose);
    [[nodiscard]] WEBCORE_EXPORT bool updateStateForRestore(GraphicsContextState::Purpose);
    NODELETE [[nodiscard]] WEBCORE_EXPORT bool updateStateForTranslate(float x, float y);
    [[nodiscard]] WEBCORE_EXPORT bool updateStateForRotate(float angleInRadians);
    NODELETE [[nodiscard]] WEBCORE_EXPORT bool updateStateForScale(const FloatSize&);
    NODELETE [[nodiscard]] WEBCORE_EXPORT bool updateStateForConcatCTM(const AffineTransform&);
    NODELETE WEBCORE_EXPORT void updateStateForSetCTM(const AffineTransform&);
    WEBCORE_EXPORT void updateStateForSaveTransform();
    [[nodiscard]] WEBCORE_EXPORT bool updateStateForRestoreTransform();
    WEBCORE_EXPORT void updateStateForBeginTransparencyLayer(float opacity);
    WEBCORE_EXPORT void updateStateForBeginTransparencyLayer(CompositeOperator, BlendMode);
    [[nodiscard]] WEBCORE_EXPORT bool updateStateForEndTransparencyLayer();
    NODELETE WEBCORE_EXPORT void updateStateForResetClip();
    WEBCORE_EXPORT void updateStateForClip(const FloatRect&);
    WEBCORE_EXPORT void updateStateForClipRoundedRect(const FloatRoundedRect&);
    WEBCORE_EXPORT void updateStateForClipPath(const Path&);
    WEBCORE_EXPORT void updateStateForClipTransformedPath(const AffineTransform&, const Path&);
    WEBCORE_EXPORT void updateStateForClipOut(const FloatRect&);
    WEBCORE_EXPORT void updateStateForClipOut(const Path&);
    WEBCORE_EXPORT void updateStateForClipOutRoundedRect(const FloatRoundedRect&);
    WEBCORE_EXPORT void updateStateForClipToImage(const FloatRect&);
    NODELETE WEBCORE_EXPORT void updateStateForApplyDeviceScaleFactor(float);
    WEBCORE_EXPORT void updateStateForBeginPage();
    WEBCORE_EXPORT bool decomposeDrawGlyphsIfNeeded(const Font&, std::span<const GlyphBufferGlyph>, std::span<const GlyphBufferAdvance>, const FloatPoint& anchorPoint, FontSmoothingMode);
    DrawGlyphsMode drawGlyphsMode() const { return m_drawGlyphsMode; }

    // The state difference between set GraphicsContext state and
    // committed recording state.
    WEBCORE_EXPORT GraphicsContextState::ChangeFlags computeStateChanges();
    WEBCORE_EXPORT void commitStateChanges(GraphicsContextState::ChangeFlags);

    const ColorSpace& colorSpace() const LIFETIME_BOUND final { return m_colorSpace; }

private:
    bool hasPlatformContext() const final { return false; }
    PlatformGraphicsContext* platformContext() const final { ASSERT_NOT_REACHED(); return nullptr; }

#if USE(CG)
    bool isCALayerContext() const final { return false; }
#endif

    void fillRoundedRectImpl(const FloatRoundedRect&, const Color&) final { ASSERT_NOT_REACHED(); }

#if !USE(CG) && !USE(SKIA)
    // The recorder applies the state lazily, in appendStateChangeItemIfNecessary().
    WEBCORE_EXPORT void didUpdateState(GraphicsContextState&) final;
#endif

    WEBCORE_EXPORT void drawConsumingImageBuffer(RefPtr<ImageBuffer>, const FloatRect& destination, const FloatRect& source, RasterDrawingOptions) final;
    WEBCORE_EXPORT AffineTransform getCTM(GraphicsContext::IncludeDeviceScale = PossiblyIncludeDeviceScale) const final;
    WEBCORE_EXPORT IntRect clipBounds() const final;

    virtual void appendStateChangeItemIfNecessary() = 0;

    void pushStateForTransparencyLayer();

    NODELETE const AffineTransform& ctm() const;

    friend class LentRecorder;

    // The state the committed to the recording.
    GraphicsContextState m_committedState;
    const GraphicsContextState m_initialState;
    ColorSpace m_colorSpace;
    const AffineTransform m_initialCTM;
    const FloatRect m_initialClip;
    const DrawGlyphsMode m_drawGlyphsMode { DrawGlyphsMode::Normal };
#if USE(CORE_TEXT)
    const std::unique_ptr<DrawGlyphsRecorder> m_drawGlyphsRecorder;
    float m_initialScale { 1 };
#endif
};

// A Recorder lent to Swift for the duration of a call. Swift cannot import Recorder, whose base class has no copy or move
// constructor. Only a Recorder has this type: its save and restore of the state stack are the base class's, which its own
// updateStateFor...() functions call after recording, and no other context may call them that way.
class LentRecorder {
public:
    explicit LentRecorder(Recorder& recorder LIFETIME_BOUND)
        : m_context(recorder)
    {
    }

    LentGraphicsContext context() const LIFETIME_BOUND { return m_context; }
    // GraphicsContext::save() and restore(), not the Recorder's overrides, which record.
    void saveBase(GraphicsContextState::Purpose purpose) const { (*m_context).GraphicsContext::save(purpose); }
    bool restoreBase(GraphicsContextState::Purpose purpose) const { return (*m_context).GraphicsContext::restore(purpose); }
    // GraphicsContext::beginTransparencyLayer() and endTransparencyLayer(), likewise.
    void beginTransparencyLayerBase(float opacity) const { (*m_context).GraphicsContext::beginTransparencyLayer(opacity); }
    void beginTransparencyLayerBase(CompositeOperator compositeOperator, BlendMode blendMode) const { (*m_context).GraphicsContext::beginTransparencyLayer(compositeOperator, blendMode); }
    void endTransparencyLayerBase() const { (*m_context).GraphicsContext::endTransparencyLayer(); }
    bool canRestore(GraphicsContextState::Purpose purpose) const { return recorder().canRestore(purpose); }
    void appendStateChangeItemIfNecessary() const { forStateChange().appendStateChangeItemIfNecessary(); }
    void pushStateForTransparencyLayer() const { forStateChange().pushStateForTransparencyLayer(); }
    GraphicsContextState::ChangeFlags committedChanges() const { return recorder().m_state.committedChanges(); }
    void clearCommittedChanges() const { forStateChange().m_state.setCommittedChanges({ }); }
    // The committed state takes the properties that the changes name from the state, which a restore has just rolled back.
    void takeCommittedProperties(GraphicsContextState::ChangeFlags changes) const
    {
        auto& recorder = forStateChange();
        recorder.m_committedState.copyPropertiesFrom(recorder.m_state, changes);
        ASSERT(recorder.m_state.propertiesEqualIgnoring(recorder.m_committedState, recorder.m_state.indeterminateProperties()));
    }

private:
    Recorder& recorder() const LIFETIME_BOUND { return static_cast<Recorder&>(*m_context); }
    Recorder& forStateChange() const LIFETIME_BOUND
    {
        auto& recorder = this->recorder();
        recorder.releaseAssertNotInSwiftRendererCall();
        return recorder;
    }

    // Built from a Recorder only, so that saveBase() and restoreBase() are the Recorder's.
    LentGraphicsContext m_context;
} SWIFT_NONSENDABLE;

// Implemented in Swift, for the Recorder members each name says, which call LentRecorder's members.
void updateStateForSaveOfRecorder(LentRecorder, GraphicsContextState::Purpose);
bool updateStateForRestoreOfRecorder(LentRecorder, GraphicsContextState::Purpose);
bool updateStateForRestoreTransformOfRecorder(LentRecorder);
void updateStateForBeginTransparencyLayerOfRecorder(LentRecorder, float opacity);
void updateStateForBeginCompositedTransparencyLayerOfRecorder(LentRecorder, CompositeOperator, BlendMode);
bool updateStateForEndTransparencyLayerOfRecorder(LentRecorder);

} // namespace DisplayList
} // namespace WebCore
