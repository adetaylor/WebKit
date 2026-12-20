/*
 * Copyright (C) 2012, 2026 Apple Inc. All rights reserved.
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

#include "FloatPoint.h"
#include "FloatQuad.h"
#include "LayoutSize.h"
#include "RenderCoreSwiftViews.h"
#include "RenderObject.h"
#include "TransformationMatrix.h"
#include <wtf/SwiftBridging.h>

namespace WebCore {

class RenderElement;
class RenderFragmentedFlow;
class RenderLayer;
class RenderLayerModelObject;
class RenderView;
class TransformState;

// Private bridge class imported only by RenderGeometryMap.swift for cold SVG / fragmented-flow callbacks.
class RenderGeometryMapBridge {
    friend class RenderGeometryMap;
    RenderGeometryMapBridge() = delete;

public:
    enum class CapturedStepKind : uint8_t {
        None = 0,
        Offset = 1,
        Transform = 2,
        View = 3,
        FragmentedFlow = 4,
    };

    struct CapturedStepData {
        LayoutSize offset;
        TransformationMatrix transform;
        CapturedStepKind kind { CapturedStepKind::None };
        bool hasStepRenderer { false };
        bool isRenderView { false };
        bool accumulatingTransform { false };
        bool isNonUniform { false };
        bool isFixedPosition { false };
        bool hasTransform { false };
    };

private:
    static const RenderElement* callPushMappingToContainer(const RenderElement&, const RenderLayerModelObject* ancestorRenderer, uint8_t rawFlags, CapturedStepData&);
    static void mapRendererLocalToContainer(const RenderObject&, const RenderLayerModelObject* container, NOESCAPE TransformStateView, uint8_t rawFlags);
} SWIFT_PRIVATE_FILEID("WebCore/RenderGeometryMap.swift");

// Stack-only C++ sink used when RenderElement::pushMappingToContainer runs on an SVG or fragmented-flow renderer.
class RenderGeometryMap {
    WTF_MAKE_NONCOPYABLE(RenderGeometryMap);
public:
    OptionSet<MapCoordinatesMode> mapCoordinatesFlags() const
    {
        return OptionSet<MapCoordinatesMode>::fromRaw(m_rawFlags);
    }

    FloatQuad mapToContainer(const FloatRect&, const RenderLayerModelObject*) const;

    // Push geometry info between this renderer and some ancestor. The ancestor must be its container() or some
    // stacking context between the renderer and its container.
    void push(const RenderObject*, const LayoutSize&, bool accumulatingTransform = false, bool isNonUniform = false, bool isFixedPosition = false, bool hasTransform = false);
    void push(const RenderObject*, const TransformationMatrix&, bool accumulatingTransform = false, bool isNonUniform = false, bool isFixedPosition = false, bool hasTransform = false);

    // RenderView gets special treatment, because it applies the scroll offset only for elements inside in fixed position.
    void pushView(const RenderView*, const LayoutSize& scrollOffset, const TransformationMatrix* = nullptr);
    void pushRenderFragmentedFlow(const RenderFragmentedFlow*);

private:
    friend class RenderGeometryMapBridge;
    explicit RenderGeometryMap(uint8_t rawFlags)
        : m_rawFlags(rawFlags)
    {
    }

    RenderGeometryMapBridge::CapturedStepData m_captured;
    uint8_t m_rawFlags { 0 };
};

} // namespace WebCore
