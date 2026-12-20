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

#include "config.h"
#include "RenderGeometryMap.h"

#include "RenderElement.h"
#include "RenderFragmentedFlow.h"
#include "RenderView.h"
#include "TransformState.h"

namespace WebCore {

FloatQuad RenderGeometryMap::mapToContainer(const FloatRect&, const RenderLayerModelObject*) const
{
    RELEASE_ASSERT_NOT_REACHED();
    return { };
}

void RenderGeometryMap::push(const RenderObject* renderer, const LayoutSize& offsetFromContainer, bool accumulatingTransform, bool isNonUniform, bool isFixedPosition, bool hasTransform)
{
    RELEASE_ASSERT(m_captured.kind == RenderGeometryMapBridge::CapturedStepKind::None);
    m_captured.hasStepRenderer = renderer != nullptr;
    m_captured.offset = offsetFromContainer;
    m_captured.kind = RenderGeometryMapBridge::CapturedStepKind::Offset;
    m_captured.isRenderView = renderer && renderer->isRenderView();
    m_captured.accumulatingTransform = accumulatingTransform;
    m_captured.isNonUniform = isNonUniform;
    m_captured.isFixedPosition = isFixedPosition;
    m_captured.hasTransform = hasTransform;
}

void RenderGeometryMap::push(const RenderObject* renderer, const TransformationMatrix& t, bool accumulatingTransform, bool isNonUniform, bool isFixedPosition, bool hasTransform)
{
    RELEASE_ASSERT(m_captured.kind == RenderGeometryMapBridge::CapturedStepKind::None);
    m_captured.hasStepRenderer = renderer != nullptr;
    m_captured.transform = t;
    m_captured.kind = RenderGeometryMapBridge::CapturedStepKind::Transform;
    m_captured.isRenderView = renderer && renderer->isRenderView();
    m_captured.accumulatingTransform = accumulatingTransform;
    m_captured.isNonUniform = isNonUniform;
    m_captured.isFixedPosition = isFixedPosition;
    m_captured.hasTransform = hasTransform;
}

void RenderGeometryMap::pushView(const RenderView* view, const LayoutSize& scrollOffset, const TransformationMatrix* t)
{
    RELEASE_ASSERT(m_captured.kind == RenderGeometryMapBridge::CapturedStepKind::None);
    m_captured.hasStepRenderer = view != nullptr;
    m_captured.offset = scrollOffset;
    if (t)
        m_captured.transform = *t;
    m_captured.kind = RenderGeometryMapBridge::CapturedStepKind::View;
    m_captured.isRenderView = view != nullptr;
    m_captured.hasTransform = t != nullptr;
}

void RenderGeometryMap::pushRenderFragmentedFlow(const RenderFragmentedFlow* fragmentedFlow)
{
    RELEASE_ASSERT(m_captured.kind == RenderGeometryMapBridge::CapturedStepKind::None);
    m_captured.hasStepRenderer = fragmentedFlow != nullptr;
    m_captured.kind = RenderGeometryMapBridge::CapturedStepKind::FragmentedFlow;
    m_captured.isRenderView = fragmentedFlow && fragmentedFlow->isRenderView();
}

const RenderElement* RenderGeometryMapBridge::callPushMappingToContainer(const RenderElement& renderer, const RenderLayerModelObject* ancestorRenderer, uint8_t rawFlags, CapturedStepData& stepOut)
{
    RenderGeometryMap map(rawFlags);
    // CheckedPtr::get() is LIFETIME_BOUND; only POD CapturedStepData is copied before returning `next`.
    SUPPRESS_UNCHECKED_LOCAL const auto* next = renderer.pushMappingToContainer(ancestorRenderer, map);
    RELEASE_ASSERT(map.m_captured.kind == CapturedStepKind::None || map.m_captured.hasStepRenderer);
    stepOut = map.m_captured;
    return next;
}

void RenderGeometryMapBridge::mapRendererLocalToContainer(const RenderObject& renderer, const RenderLayerModelObject* container, NOESCAPE TransformStateView transformState, uint8_t rawFlags)
{
    renderer.mapLocalToContainer(container, *transformState, OptionSet<MapCoordinatesMode>::fromRaw(rawFlags));
}

} // namespace WebCore
