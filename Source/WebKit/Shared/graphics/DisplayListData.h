/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#if ENABLE(GPU_PROCESS)

#include "SharedFont.h"
#include <WebCore/DisplayList.h>
#include <WebCore/DisplayListItems.h>
#include <WebCore/FontCustomPlatformData.h>
#include <WebCore/ImageBufferParameters.h>
#include <WebCore/ShareableBitmap.h>
#include <wtf/ArgumentCoder.h>
#include <wtf/HashMap.h>
#include <wtf/HashSet.h>
#include <wtf/RefCountable.h>
#include <wtf/Vector.h>

namespace WebKit {

struct DisplayListDataFont {
    WebCore::FontInternalAttributes attributes;
    WebCore::FontPlatformDataAttributes platformData;
    std::optional<uint64_t> customFontIndex;
};

struct DisplayListDataNativeImage {
    WebCore::RenderingResourceIdentifier identifier;
    WebCore::ShareableBitmapHandle handle;
};

struct DisplayListDataImageBuffer {
    WebCore::RenderingResourceIdentifier identifier;
    WebCore::ShareableBitmapHandle handle;
    WebCore::ImageBufferParameters parameters;
};

struct DisplayListDataPDFDocument {
    WebCore::RenderingResourceIdentifier identifier;
    Ref<WebCore::SharedBuffer> data;
};

using DisplayListDataItem = Variant
    < WebCore::DisplayList::ApplyDeviceScaleFactor
    , WebCore::DisplayList::BeginTransparencyLayer
    , WebCore::DisplayList::BeginTransparencyLayerWithCompositeMode
    , WebCore::DisplayList::ClearRect
    , WebCore::DisplayList::Clip
    , WebCore::DisplayList::ClipRoundedRect
    , WebCore::DisplayList::ClipOut
    , WebCore::DisplayList::ClipOutRoundedRect
    , WebCore::DisplayList::ClipOutToPath
    , WebCore::DisplayList::ClipPath
    , WebCore::DisplayList::ClipTransformedPath
    , WebCore::DisplayList::ClipToNativeImage
    , WebCore::DisplayList::ConcatenateCTM
    , WebCore::DisplayList::DrawControlPart
    , WebCore::DisplayList::DrawDotsForDocumentMarker
    , WebCore::DisplayList::DrawEllipse
    , WebCore::DisplayList::DrawFilteredImageBuffer
    , WebCore::DisplayList::DrawFocusRingPath
    , WebCore::DisplayList::DrawFocusRingRects
    , WebCore::DisplayList::DrawFreeformGradient
    , WebCore::DisplayList::DrawGlyphs
    , WebCore::DisplayList::DrawDisplayList
    , WebCore::DisplayList::DrawImageBuffer
    , WebCore::DisplayList::DrawLine
    , WebCore::DisplayList::DrawLinesForText
    , WebCore::DisplayList::DrawMeshGradient
    , WebCore::DisplayList::DrawNativeImage
    , WebCore::DisplayList::DrawPDFPage
    , WebCore::DisplayList::DrawPath
    , WebCore::DisplayList::DrawPatternNativeImage
    , WebCore::DisplayList::DrawPatternImageBuffer
    , WebCore::DisplayList::DrawRect
    , WebCore::DisplayList::DrawSystemImage
    , WebCore::DisplayList::EndTransparencyLayer
    , WebCore::DisplayList::FillCompositedRect
    , WebCore::DisplayList::FillEllipse
    , WebCore::DisplayList::FillPath
    , WebCore::DisplayList::FillRect
    , WebCore::DisplayList::FillRectWithColor
    , WebCore::DisplayList::FillRectWithGradient
    , WebCore::DisplayList::FillRectWithGradientAndSpaceTransform
    , WebCore::DisplayList::FillRectWithRoundedHole
    , WebCore::DisplayList::FillRoundedRect
    , WebCore::DisplayList::ResetClip
    , WebCore::DisplayList::Restore
    , WebCore::DisplayList::RestoreTransform
    , WebCore::DisplayList::Rotate
    , WebCore::DisplayList::Save
    , WebCore::DisplayList::SaveTransform
    , WebCore::DisplayList::Scale
    , WebCore::DisplayList::SetCTM
    , WebCore::DisplayList::SetInlineFillColor
    , WebCore::DisplayList::SetInlineStroke
    , WebCore::DisplayList::SetLineCap
    , WebCore::DisplayList::SetLineDash
    , WebCore::DisplayList::SetLineJoin
    , WebCore::DisplayList::SetMiterLimit
    , WebCore::DisplayList::SetState
    , WebCore::DisplayList::StrokeEllipse
    , WebCore::DisplayList::StrokePath
    , WebCore::DisplayList::StrokeRect
    , WebCore::DisplayList::Translate
    , WebCore::DisplayList::BeginPage
    , WebCore::DisplayList::EndPage
    , WebCore::DisplayList::SetURLForRect
>;

class SharedFont;
using VectorFontCustomPlatformSerializedData = Vector<WebCore::FontCustomPlatformSerializedData>;
using VectorDisplayListDataFont = Vector<DisplayListDataFont>;
using RefSharedFont = Ref<SharedFont>;
using VectorRefSharedFont = Vector<RefSharedFont>;
using OptionalVectorRefSharedFont = std::optional<VectorRefSharedFont>;

// The fonts that serialized glyphs draw with, by index, with the data of their custom fonts.
class DisplayListDataFonts {
public:
    uint64_t index(const WebCore::FontBase&);
    Vector<WebCore::FontCustomPlatformSerializedData> takeCustomFonts() { return std::exchange(m_customFonts, { }); }
    Vector<DisplayListDataFont> takeFonts() { return std::exchange(m_fonts, { }); }

private:
    Vector<WebCore::FontCustomPlatformSerializedData> m_customFonts;
    Vector<DisplayListDataFont> m_fonts;
    HashMap<Ref<const WebCore::FontCustomPlatformData>, uint64_t> m_customFontIndices;
    HashMap<Ref<const WebCore::FontBase>, uint64_t> m_fontIndices;
};

// The fonts again, in the process that draws them.
OptionalVectorRefSharedFont createSharedFonts(VectorFontCustomPlatformSerializedData, VectorDisplayListDataFont, bool shouldUseLockdownFontParser);

// The native images and image buffers that serialized items draw, by their identifiers, with their pixels copied into shared
// memory once for each identifier: false where an image's pixels can't be copied.
class DisplayListDataImages {
public:
    bool add(const WebCore::NativeImage&);
    bool add(WebCore::ImageBuffer&);
    Vector<DisplayListDataNativeImage> takeNativeImages() { return std::exchange(m_nativeImages, { }); }
    Vector<DisplayListDataImageBuffer> takeImageBuffers() { return std::exchange(m_imageBuffers, { }); }

private:
    Vector<DisplayListDataNativeImage> m_nativeImages;
    Vector<DisplayListDataImageBuffer> m_imageBuffers;
    HashSet<WebCore::RenderingResourceIdentifier> m_identifiers;
};

// Names for Swift, which imports no template instance it does not find a name for.
using DisplayListDataImageBufferArgument = WTF::MoveOnlyArgument<DisplayListDataImageBuffer>;
using RefPtrDisplayListNativeImage = RefPtr<WebCore::NativeImage>;
using RefPtrDisplayListImageBuffer = RefPtr<WebCore::ImageBuffer>;
using RefConstFontBase = Ref<const WebCore::FontBase>;
using RefSharedFont = Ref<SharedFont>;
using RefPtrConstDisplayList = RefPtr<const WebCore::DisplayList::DisplayList>;
using VectorDisplayListItem = Vector<WebCore::DisplayList::Item>;
using VectorDisplayListItemArgument = WTF::MoveOnlyArgument<VectorDisplayListItem>;

// Ref<SharedFont> to Ref<const FontBase> is a template conversion, which Swift does not make.
inline RefConstFontBase asFontBase(RefSharedFont font)
{
    return RefConstFontBase { WTF::move(font) };
}

// A display list only draws display lists that come before it, and the last one is the root.
class DisplayListData {
public:
    // Placeholders are drawn into the result, so whatever they draw has to be ready.
    static std::optional<DisplayListData> create(const WebCore::DisplayList::DisplayList&);

    DisplayListData(Vector<WebCore::FontCustomPlatformSerializedData>&& customFonts, Vector<DisplayListDataFont>&&, Vector<DisplayListDataNativeImage>&&, Vector<DisplayListDataImageBuffer>&&, Vector<DisplayListDataPDFDocument>&&, Vector<Vector<DisplayListDataItem>>&& bottomUpDisplayLists);

    const Vector<WebCore::FontCustomPlatformSerializedData>& customFonts() const LIFETIME_BOUND { return m_customFonts; }
    const Vector<DisplayListDataFont>& fonts() const LIFETIME_BOUND { return m_fonts; }
    const Vector<DisplayListDataNativeImage>& nativeImages() const LIFETIME_BOUND { return m_nativeImages; }
    const Vector<DisplayListDataImageBuffer>& imageBuffers() const LIFETIME_BOUND { return m_imageBuffers; }
    const Vector<DisplayListDataPDFDocument>& pdfDocuments() const LIFETIME_BOUND { return m_pdfDocuments; }
    const Vector<Vector<DisplayListDataItem>>& bottomUpDisplayLists() const LIFETIME_BOUND { return m_bottomUpDisplayLists; }

    void setOwnershipOfMemory(const WebCore::ProcessIdentity&) const;

    // The GPU process must not parse PDF data, so only the print process passes a factory whose documents draw.
    using PDFDocumentFactory = Function<Ref<WebCore::SharedPDFDocument>(Ref<WebCore::SharedBuffer>&&)>;
    RefPtr<const WebCore::DisplayList::DisplayList> createDisplayList(bool shouldUseLockdownFontParser, NOESCAPE const PDFDocumentFactory&) &&;

private:
    friend struct IPC::ArgumentCoder<DisplayListData>;

    Vector<WebCore::FontCustomPlatformSerializedData> m_customFonts;
    Vector<DisplayListDataFont> m_fonts;
    Vector<DisplayListDataNativeImage> m_nativeImages;
    Vector<DisplayListDataImageBuffer> m_imageBuffers;
    Vector<DisplayListDataPDFDocument> m_pdfDocuments;
    Vector<Vector<DisplayListDataItem>> m_bottomUpDisplayLists;
};

} // namespace WebKit

// Declared outside namespace WebKit: Swift's @cxx @implementation of a free function matches only a global declaration.
// The images again, in the process that draws them: null where the pixels can't be mapped, or don't have the image buffer's
// size.
WebKit::RefPtrDisplayListNativeImage createDisplayListDataNativeImage(WebCore::ShareableBitmapHandleArgument);
WebKit::RefPtrDisplayListImageBuffer createDisplayListDataImageBuffer(WebKit::DisplayListDataImageBufferArgument);
// For Swift to define: a display list from one font, one image, one image buffer and the items, resolved through a resource
// cache of its own. No C++ code defines or calls it.
WebKit::RefPtrConstDisplayList resolveDisplayListData(WebKit::RefSharedFont, WebCore::RenderingResourceIdentifier, WebCore::ShareableBitmapHandleArgument, WebCore::RenderingResourceIdentifier, WebKit::DisplayListDataImageBufferArgument, WebKit::VectorDisplayListItemArgument);

#endif // ENABLE(GPU_PROCESS)
