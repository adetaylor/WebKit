/*
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "RemoteMeshProxy.h"

#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "ModelConvertToBackingContext.h"
#include "RemoteMeshMessages.h"
#include <WebCore/CSSUnits.h>
#include <array>
#include <wtf/HexNumber.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/MakeString.h>

#if ENABLE(GPU_PROCESS_MODEL)
#include "Float3.h"
#include "Float4x4.h"
#include "ModelTypes.h"
#endif

namespace WebKit {

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteMeshProxy);

#if ENABLE(GPU_PROCESS_MODEL)
#if ENABLE(SPATIAL_PORTAL)
static constexpr float kCSSPixelsPerMeter = WebCore::CSS::pixelsPerCm * 100.f;

static void transformBoundingBox(simd_float3 extents, simd_float3 center, const simd_float4x4& matrix, simd_float3& minimum, simd_float3& maximum)
{
    simd_float3 halfExtents = extents / 2;

    for (int corner = 0; corner < 8; ++corner) {
        simd_float3 offset = simd_make_float3(
            (corner & 1) ? halfExtents.x : -halfExtents.x,
            (corner & 2) ? halfExtents.y : -halfExtents.y,
            (corner & 4) ? halfExtents.z : -halfExtents.z
        );
        simd_float3 point = simd_make_float3(simd_mul(matrix, simd_make_float4(center + offset, 1.0f)));

        minimum = corner ? simd_min(minimum, point) : point;
        maximum = corner ? simd_max(maximum, point) : point;
    }
}

static constexpr auto portalChildQuadGraphName = WKBridgePortalChildQuadGraphName ""_s;

enum class PortalChildQuadResource : uint8_t {
    Mesh = 1,
    Material = 2,
    Texture = 3,
};

static WebModel::TypedResourceId portalChildQuadResourceID(WebCore::NodeIdentifier nodeID, PortalChildQuadResource resource)
{
    uint64_t raw = nodeID.toUInt64();
    auto resourceValue = static_cast<uint64_t>(resource);

    return WebModel::TypedResourceId {
        makeString("50524C51-"_s, hex(resourceValue, 4), "-4000-"_s, hex(raw >> 48, 4), '-', hex(raw & 0xFFFFFFFFFFFF, 12)),
        makeString('/', portalChildQuadGraphName, '/', raw, '/', resourceValue),
        static_cast<int64_t>(0x50524C5100000000ULL ^ (raw * 4 + resourceValue))
    };
}

static Vector<uint8_t> portalChildQuadVertexData()
{
    static constexpr std::array<float, 32> vertices {
        -0.5f, -0.5f, 0.f, 0.f, 0.f, 1.f, 0.f, 1.f,
        0.5f, -0.5f, 0.f, 0.f, 0.f, 1.f, 1.f, 1.f,
        0.5f, 0.5f, 0.f, 0.f, 0.f, 1.f, 1.f, 0.f,
        -0.5f, 0.5f, 0.f, 0.f, 0.f, 1.f, 0.f, 0.f,
    };
    return Vector<uint8_t> { asByteSpan(vertices) };
}

static Vector<uint8_t> portalChildQuadIndexData()
{
    static constexpr std::array<uint16_t, 12> indices { 0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2 };
    return Vector<uint8_t> { asByteSpan(indices) };
}

static WebModel::MeshDescriptor portalChildQuadMeshDescriptor()
{
    return WebModel::MeshDescriptor {
        .vertexBufferCount = 1,
        .vertexCapacity = 4,
        .vertexAttributes = {
            WebModel::VertexAttributeFormat { WebModel::VertexSemantic::Position, ::WebGPU::VertexFormat::Float32x3, 0, 0 },
            WebModel::VertexAttributeFormat { WebModel::VertexSemantic::Normal, ::WebGPU::VertexFormat::Float32x3, 0, 12 },
            WebModel::VertexAttributeFormat { WebModel::VertexSemantic::UV0, ::WebGPU::VertexFormat::Float32x2, 0, 24 },
        },
        .vertexLayouts = {
            WebModel::VertexLayout { 0, 0, 32, WebModel::VertexStepFunction::PerVertex, 1 },
        },
        .indexCapacity = 12,
        .indexType = WebModel::IndexType::UInt16,
    };
}

static WebModel::UpdateMeshDescriptor portalChildQuadMeshUpdate(WebCore::NodeIdentifier nodeID)
{
    return WebModel::UpdateMeshDescriptor {
        .identifier = portalChildQuadResourceID(nodeID, PortalChildQuadResource::Mesh),
        .updateType = 0,
        .descriptor = portalChildQuadMeshDescriptor(),
        .parts = {
            WebModel::MeshPart {
                .indexOffset = 0,
                .indexCount = 12,
                .topology = ::WebGPU::PrimitiveTopology::TriangleList,
                .materialIndex = 0,
                .boundsMin = WebModel::Float3(-0.5f, -0.5f, -0.01f, 0.f),
                .boundsMax = WebModel::Float3(0.5f, 0.5f, 0.01f, 0.f),
            },
        },
        .indexData = portalChildQuadIndexData(),
        .vertexData = { portalChildQuadVertexData() },
        .transform = matrix_identity_float4x4,
        .instanceTransforms = { matrix_identity_float4x4 },
        .assignedMaterials = { portalChildQuadResourceID(nodeID, PortalChildQuadResource::Material) },
        .deformationData = std::nullopt,
    };
}
#endif
#endif

RemoteMeshProxy::RemoteMeshProxy(Ref<RemoteGPUProxy>&& root, ModelConvertToBackingContext& convertToBackingContext, WebModelIdentifier identifier)
    : m_backing(identifier)
    , m_convertToBackingContext(convertToBackingContext)
    , m_root(WTF::move(root))
{
}

RemoteMeshProxy::~RemoteMeshProxy()
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = send(Messages::RemoteMesh::Destruct());
    UNUSED_VARIABLE(sendResult);
#endif
}

void RemoteMeshProxy::render(uint32_t textureIndex, Function<void(bool)>&& completionHandler)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::Render(textureIndex), [completionHandler = WTF::move(completionHandler)](bool result) mutable {
        completionHandler(result);
    });
    UNUSED_PARAM(sendResult);
#endif
}

void RemoteMeshProxy::updateTexture(Vector<WebModel::UpdateTextureDescriptor>&& descriptor)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::UpdateTexture(WTF::move(descriptor)), [](auto) mutable {
    });
    UNUSED_VARIABLE(sendResult);
#else
    UNUSED_PARAM(descriptor);
#endif
}

void RemoteMeshProxy::updateMaterial(Vector<WebModel::UpdateMaterialDescriptor>&& descriptor)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::UpdateMaterial(WTF::move(descriptor)), [](auto) mutable {
    });
    UNUSED_VARIABLE(sendResult);
#else
    UNUSED_PARAM(descriptor);
#endif
}

#if PLATFORM(COCOA)
static std::pair<simd_float4, simd_float4> makeCenterAndExtents(simd_float4 minCorner, simd_float4 maxCorner)
{
    auto center = .5f * (minCorner + maxCorner);
    auto extents = maxCorner - minCorner;
    return std::make_pair(center, extents);
}

std::pair<simd_float4, simd_float4> RemoteMeshProxy::mergedCenterAndExtents() const
{
    ModelBounds merged;
    for (auto& bounds : m_modelBounds.values()) {
        merged.minCorner = simd_min(merged.minCorner, bounds.minCorner);
        merged.maxCorner = simd_max(merged.maxCorner, bounds.maxCorner);
    }

    if (merged.boundsAreEmpty())
        return { simd_make_float4(0.f), simd_make_float4(0.f) };

    return makeCenterAndExtents(merged.minCorner, merged.maxCorner);
}

#endif

void RemoteMeshProxy::setEnvironmentMap(WebModel::UpdateTextureDescriptor&& imageAsset)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = send(Messages::RemoteMesh::SetEnvironmentMap(WTF::move(imageAsset)));
    UNUSED_PARAM(sendResult);
#endif
}


#if PLATFORM(COCOA)
void RemoteMeshProxy::sizeDidChange(unsigned width, unsigned height, CompletionHandler<void(Vector<MachSendRight>&&)>&& callback)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::UpdateRenderBuffers(width, height), WTF::move(callback));
    UNUSED_PARAM(sendResult);
#else
    UNUSED_PARAM(width);
    UNUSED_PARAM(height);
    callback({ });
#endif
}

#endif

void RemoteMeshProxy::processRemovals(Vector<WebModel::TypedResourceId>&& meshRemovals, Vector<WebModel::TypedResourceId>&& materialRemovals, Vector<WebModel::TypedResourceId>&& textureRemovals, CompletionHandler<void(bool)>&& completion)
{
#if ENABLE(GPU_PROCESS_MODEL)
    auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::ProcessRemovals(WTF::move(meshRemovals), WTF::move(materialRemovals), WTF::move(textureRemovals)), [completion = WTF::move(completion)](bool success) mutable {
        completion(success);
    });
    UNUSED_VARIABLE(sendResult);
#else
    UNUSED_PARAM(meshRemovals);
    UNUSED_PARAM(materialRemovals);
    UNUSED_PARAM(textureRemovals);
    completion(false);
#endif
}


#if ENABLE(SPATIAL_PORTAL) && PLATFORM(COCOA)
void RemoteMeshProxy::setPortalChildQuads(Vector<PortalChildQuad>&& quads)
{
#if ENABLE(GPU_PROCESS_MODEL)
    m_portalChildQuads = WTF::move(quads);
    updatePortalChildQuads();
#else
    UNUSED_PARAM(quads);
#endif
}

#if ENABLE(GPU_PROCESS_MODEL)
std::optional<WebModel::Float4x4> RemoteMeshProxy::portalChildQuadTransform(const PortalChildQuad& quad) const
{
    if (!m_portalTransform || !m_sentEntityTransform || quad.quadRectInChildSpace.isEmpty() || m_viewportWidth <= 0 || m_viewportHeight <= 0)
        return std::nullopt;

    simd_float4x4 entityTransform = *m_sentEntityTransform;
    float determinant = simd_determinant(entityTransform);
    if (!std::isfinite(determinant) || std::abs(determinant) <= FLT_EPSILON * FLT_EPSILON * FLT_EPSILON)
        return std::nullopt;

    auto quadCenter = quad.quadRectInChildSpace.center();
    simd_float4x4 quadToChild = simd_matrix(
        simd_make_float4(quad.quadRectInChildSpace.width(), 0.f, 0.f, 0.f),
        simd_make_float4(0.f, -quad.quadRectInChildSpace.height(), 0.f, 0.f),
        simd_make_float4(0.f, 0.f, 1.f, 0.f),
        simd_make_float4(quadCenter.x(), quadCenter.y(), 0.f, 1.f));

    simd_float4x4 childTransform = static_cast<simd_float4x4>(quad.transform);

    simd_float4x4 childToPortalContent = matrix_identity_float4x4;
    childToPortalContent.columns[3] = simd_make_float4(quad.childOriginInPortal.x(), quad.childOriginInPortal.y(), 0.f, 1.f);

    constexpr float metersPerPixel = 1.f / kCSSPixelsPerMeter;
    simd_float4x4 portalContentToWorld = simd_matrix(
        simd_make_float4(metersPerPixel, 0.f, 0.f, 0.f),
        simd_make_float4(0.f, -metersPerPixel, 0.f, 0.f),
        simd_make_float4(0.f, 0.f, metersPerPixel, 0.f),
        simd_make_float4(-m_viewportWidth * metersPerPixel / 2.f, m_viewportHeight * metersPerPixel / 2.f, 0.f, 1.f));

    simd_float4x4 orbitRotation = matrix_identity_float4x4;
    if (m_transform) {
        simd_float4x4 orbit = *m_transform;
        orbitRotation = simd_matrix(
            simd_make_float4(simd_normalize(simd_make_float3(orbit.columns[0])), 0.f),
            simd_make_float4(simd_normalize(simd_make_float3(orbit.columns[1])), 0.f),
            simd_make_float4(simd_normalize(simd_make_float3(orbit.columns[2])), 0.f),
            simd_make_float4(0.f, 0.f, 0.f, 1.f));
    }

    simd_float4x4 afterAuto = static_cast<simd_float4x4>(m_portalTransform->transformAfterAuto);
    afterAuto.columns[3] = simd_make_float4(simd_make_float3(afterAuto.columns[3]) * metersPerPixel, afterAuto.columns[3].w);

    simd_float4x4 boxSpace = simd_mul(orbitRotation, afterAuto);
    simd_float4x4 quadToWorld = simd_mul(boxSpace, simd_mul(portalContentToWorld, simd_mul(childToPortalContent, simd_mul(childTransform, quadToChild))));

    return WebModel::Float4x4 { simd_mul(simd_inverse(entityTransform), quadToWorld) };
}

void RemoteMeshProxy::updatePortalChildQuads()
{
    Vector<WebModel::PortalContentSource> sources;
    Vector<WebModel::UpdateMaterialDescriptor> newMaterials;
    Vector<std::pair<WebCore::NodeIdentifier, WebModel::UpdateMeshDescriptor>> newMeshes;
    Vector<std::pair<WebCore::NodeIdentifier, WebModel::Float4x4>> changedTransforms;
    HashMap<WebCore::NodeIdentifier, WebModel::Float4x4> transforms;

    for (auto& quad : m_portalChildQuads) {
        auto transform = portalChildQuadTransform(quad);
        if (!transform)
            continue;

        auto textureID = portalChildQuadResourceID(quad.nodeID, PortalChildQuadResource::Texture);
        sources.append(WebModel::PortalContentSource { quad.bufferSet, textureID, quad.isOpaque });
        transforms.set(quad.nodeID, *transform);

        auto previous = m_sentPortalChildTransforms.find(quad.nodeID);
        bool isNew = previous == m_sentPortalChildTransforms.end();
        if (isNew) {
            newMaterials.append(WebModel::UpdateMaterialDescriptor {
                .materialGraph = WebModel::MaterialGraph { .graphName = portalChildQuadGraphName },
                .identifier = portalChildQuadResourceID(quad.nodeID, PortalChildQuadResource::Material),
                .portalContentTextureIdentifier = textureID,
            });
            newMeshes.append({ quad.nodeID, portalChildQuadMeshUpdate(quad.nodeID) });
        }

        if (isNew || !(previous->value == *transform))
            changedTransforms.append({ quad.nodeID, *transform });
    }

    Vector<WebCore::NodeIdentifier> removedNodes;
    Vector<WebModel::TypedResourceId> meshRemovals;
    Vector<WebModel::TypedResourceId> materialRemovals;
    Vector<WebModel::TypedResourceId> textureRemovals;
    for (auto nodeID : m_sentPortalChildTransforms.keys()) {
        if (transforms.contains(nodeID))
            continue;

        removedNodes.append(nodeID);
        meshRemovals.append(portalChildQuadResourceID(nodeID, PortalChildQuadResource::Mesh));
        materialRemovals.append(portalChildQuadResourceID(nodeID, PortalChildQuadResource::Material));
        textureRemovals.append(portalChildQuadResourceID(nodeID, PortalChildQuadResource::Texture));
    }

    m_sentPortalChildTransforms = WTF::move(transforms);

    if (!newMaterials.isEmpty())
        updateMaterial(WTF::move(newMaterials));

    for (auto& [nodeID, descriptor] : newMeshes) {
        auto sendResult = send(Messages::RemoteMesh::UpdateModel(nodeID, { WTF::move(descriptor) }));
        UNUSED_VARIABLE(sendResult);
    }

    for (auto& [nodeID, transform] : changedTransforms) {
        auto sendResult = send(Messages::RemoteMesh::UpdatePortalChildTransform(nodeID, transform));
        UNUSED_VARIABLE(sendResult);
    }

    if (sources != m_sentPortalContentSources) {
        m_sentPortalContentSources = sources;
        auto sendResult = sendWithAsyncReply(Messages::RemoteMesh::SetPortalContentSources(WTF::move(sources)), [](bool) { });
        UNUSED_VARIABLE(sendResult);
    }

    for (auto nodeID : removedNodes) {
        auto sendResult = send(Messages::RemoteMesh::RemoveModel(nodeID));
        UNUSED_VARIABLE(sendResult);
    }

    if (!meshRemovals.isEmpty())
        processRemovals(WTF::move(meshRemovals), WTF::move(materialRemovals), WTF::move(textureRemovals), [](bool) { });
}
#endif

#endif

#if ENABLE(SPATIAL_PORTAL) && ENABLE(GPU_PROCESS_MODEL)
std::pair<simd_float4, simd_float4> RemoteMeshProxy::portalContentCenterAndExtents(const simd_float4x4& transformBeforeAuto) const
{
    ModelBounds merged;
    for (auto& bounds : m_modelBounds.values()) {
        if (bounds.boundsAreEmpty())
            continue;

        simd_float3 minimum;
        simd_float3 maximum;
        transformBoundingBox(simd_make_float3(bounds.maxCorner - bounds.minCorner), simd_make_float3(.5f * (bounds.minCorner + bounds.maxCorner)), transformBeforeAuto, minimum, maximum);
        merged.minCorner = simd_min(merged.minCorner, simd_make_float4(minimum, 1.f));
        merged.maxCorner = simd_max(merged.maxCorner, simd_make_float4(maximum, 1.f));
    }

    if (merged.boundsAreEmpty())
        return { simd_make_float4(0.f), simd_make_float4(0.f) };

    return makeCenterAndExtents(merged.minCorner, merged.maxCorner);
}
#endif


}

#endif // ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
