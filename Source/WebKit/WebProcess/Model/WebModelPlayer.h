/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
 * Copyright (C) 2025 Samuel Weinig <sam@webkit.org>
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

#if ENABLE(GPU_PROCESS_MODEL) && ENABLE(GPU_PROCESS_WEBGPU_SWIFT)

#include "ModelProcessModelPlayerTransformState.h"
#include "ModelTypes.h"
#include <WebCore/Color.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/ContentsFormat.h>
#include <WebCore/FloatPoint3D.h>
#include <WebCore/FloatSize.h>
#include <WebCore/GraphicsLayer.h>
#include <WebCore/GraphicsLayerContentsDisplayDelegate.h>
#include <WebCore/GraphicsLayerEnums.h>
#include <WebCore/Model.h>
#include <WebCore/ModelPlayer.h>
#include <WebCore/ModelPlayerAnimationState.h>
#include <WebCore/ModelPlayerClient.h>
#include <WebCore/NodeIdentifier.h>
#include <WebCore/PlatformCALayer.h>
#include <WebCore/PlatformDynamicRangeLimit.h>
#include <WebCore/PlatformScreen.h>
#include <WebCore/StageModeOperations.h>
#include <wtf/Forward.h>
#include <wtf/HashMap.h>
#include <wtf/HashSet.h>
#include <wtf/MachSendRight.h>
#include <wtf/Observer.h>
#include <wtf/RetainPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TypeCasts.h>
#include <wtf/URL.h>

#include "Mesh.h"

OBJC_CLASS WKStageModeOrbitSimulator;

namespace WebModel {
struct ImageAsset;
}

namespace WebCore {
class GPU;
class GraphicsLayerContentsDisplayDelegate;
class ImageBuffer;
class ModelPlayerClient;
class Page;
}

namespace WebKit {
class ModelDisplayBufferDisplayDelegate;
}

namespace WebKit {

class SWIFT_PRIVATE_FILEID("WebKit/WebModelPlayer.swift") WebModelPlayer final : public WebCore::ModelPlayer {
public:
    static Ref<WebModelPlayer> create(WebCore::Page&, WebCore::ModelPlayerClient&);
    virtual ~WebModelPlayer();

    WebCore::ModelPlayerIdentifier identifier() const final;
    bool isPlaceholder() const final;
    bool isWebModelPlayerInstance() const final { return true; }
    void scheduleUpdateIfNeeded();
    void releaseModelResources();

    using OptionalBool = std::optional<bool>;
    using OptionalDouble = std::optional<double>;
    using RefPtrImageBuffer = RefPtr<WebCore::ImageBuffer>;
    using CenterAndExtents = std::pair<WebCore::FloatPoint3D, WebCore::FloatPoint3D>;
    using WeakPlayer = ThreadSafeWeakPtr<WebModelPlayer>;
    using OptionalTransformationMatrix = std::optional<WebCore::TransformationMatrix>;
    using OptionalModelPlayerAnimationState = std::optional<WebCore::ModelPlayerAnimationState>;
    using OptionalStageModeOperation = std::optional<WebCore::StageModeOperation>;
    using NodeIdentifierVector = Vector<WebCore::NodeIdentifier>;
    using RefPtrContentsDisplayDelegate = RefPtr<WebCore::GraphicsLayerContentsDisplayDelegate>;
    using RefSharedBuffer = Ref<WebCore::SharedBuffer>;
#if ENABLE(SPATIAL_PORTAL)
    using PortalPromotedChildVector = Vector<WebCore::PortalPromotedChild>;
    using OptionalNodeIdentifier = std::optional<WebCore::NodeIdentifier>;
    using PortalChildQuadVector = Vector<PortalChildQuad>;
#endif

    // A hosted model's resource IDs, in the order they are released in.
    struct ResourceIDMap {
        void track(const Vector<WebModel::TypedResourceId>& identifiers)
        {
            for (auto& identifier : identifiers)
                m_identifiers.add(identifier.value, identifier);
        }
        void forget(const Vector<WebModel::TypedResourceId>& removals)
        {
            for (auto& identifier : removals)
                m_identifiers.remove(identifier.value);
        }
        Vector<WebModel::TypedResourceId> take() { return copyToVector(std::exchange(m_identifiers, { }).values()); }
    private:
        HashMap<String, WebModel::TypedResourceId> m_identifiers;
    };

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    struct PendingReload {
        PendingReload(WebCore::NodeIdentifier nodeID, WebCore::Model& modelSource, WebCore::ModelPlayerAnimationState animationState)
            : nodeID(nodeID)
            , modelSource(modelSource)
            , animationState(WTF::move(animationState))
        {
        }
        WebCore::NodeIdentifier nodeID;
        Ref<WebCore::Model> modelSource;
        WebCore::ModelPlayerAnimationState animationState;
    };
    using PendingReloadVector = Vector<PendingReload>;
#endif

private:
    WebModelPlayer(WebCore::Page&, WebCore::ModelPlayerClient&);

    void createState();
    static void destroyState(WebCore::ModelPlayerIdentifier, NodeIdentifierVector);
    OptionalBool hostedModelIsLooping(WebCore::NodeIdentifier) const;
    void restoreAnimationState(WebCore::NodeIdentifier, WebCore::ModelPlayerAnimationState);
    // FIXME: Swift cannot call HashSet::add without unsafe.
    void addHostedModelKey(WebCore::NodeIdentifier nodeID) { m_hostedModelKeys.add(nodeID); }
    // FIXME: Swift imports a const String& return as an UnsafePointer.
    static String modelMIMEType(const WebCore::Model& model) { return model.mimeType(); }
    String environmentMapURLString() const { return m_environmentMapURL.string(); }

    void loadHostedModel(WebCore::NodeIdentifier, WebCore::Model&, WebCore::LayoutSize);

    // ModelPlayer finals.
    void load(WebCore::NodeIdentifier, WebCore::Model&, WebCore::LayoutSize, bool) final;
    void unload(WebCore::NodeIdentifier) final;
    void sizeDidChange(WebCore::LayoutSize) final;
    // FIXME: (rdar://192229333) Move configureGraphicsLayer to Swift when an @implementation can take an rvalue reference.
    void configureGraphicsLayer(WebCore::GraphicsLayer& graphicsLayer, WebCore::ModelPlayerGraphicsLayerConfiguration&& configuration) final
    {
        m_graphicsLayer = graphicsLayer;
        graphicsLayer.setContentsDisplayDelegate(contentsDisplayDelegate(), WebCore::GraphicsLayer::ContentsLayerPurpose::Canvas);
    }
    void adoptContentsDisplayDelegateFrom(WebCore::ModelPlayer&) final;
    RefPtrImageBuffer snapshotCurrentFrame(WebCore::FloatSize deviceSize, WebCore::ColorSpace) final;
    void enterFullscreen() final;
    void handleMouseDown(WebCore::LayoutPoint, MonotonicTime) final;
    void handleMouseMove(WebCore::LayoutPoint, MonotonicTime) final;
    void handleMouseUp(WebCore::LayoutPoint, MonotonicTime) final;
    void getCamera(WebCore::ModelPlayerCameraHandler) final;
    void setCamera(WebCore::HTMLModelElementCamera, WebCore::ModelPlayerBoolHandler) final;
    void isPlayingAnimation(WebCore::NodeIdentifier, WebCore::ModelPlayerOptionalBoolHandler) final;
    void setAnimationIsPlaying(WebCore::NodeIdentifier, bool, WebCore::ModelPlayerBoolHandler) final;
    void isLoopingAnimation(WebCore::NodeIdentifier, WebCore::ModelPlayerOptionalBoolHandler) final;
    void setIsLoopingAnimation(WebCore::NodeIdentifier, bool, WebCore::ModelPlayerBoolHandler) final;
    void animationDuration(WebCore::NodeIdentifier, WebCore::ModelPlayerOptionalSecondsHandler) final;
    void animationCurrentTime(WebCore::NodeIdentifier, WebCore::ModelPlayerOptionalSecondsHandler) final;
    void setAnimationCurrentTime(WebCore::NodeIdentifier, Seconds, WebCore::ModelPlayerBoolHandler) final;
    WebCore::ModelPlayerAccessibilityChildren accessibilityChildren() final;
#if PLATFORM(COCOA)
    OptionalTransformationMatrix entityTransform(WebCore::NodeIdentifier) const final;
#endif
    void setEntityTransform(WebCore::NodeIdentifier, WebCore::TransformationMatrix) final;
    bool supportsTransform(WebCore::TransformationMatrix) final;
    bool supportsMouseInteraction() final;
    void visibilityStateDidChange() final;
    // FIXME: (rdar://192229333) Move reload to Swift when an @implementation can take a reference to a C++ value and a std::unique_ptr&&.
    void reload(WebCore::NodeIdentifier nodeID, WebCore::Model& modelSource, WebCore::LayoutSize size, WebCore::ModelPlayerAnimationState& animationState, std::unique_ptr<WebCore::ModelPlayerTransformState>&& transformState) final
    {
        reloadHostedModel(nodeID, modelSource, size, animationState, transformState ? OptionalStageModeOperation { transformState->stageMode() } : std::nullopt, transformState ? transformState->entityTransform() : std::nullopt);
    }
    void reloadHostedModel(WebCore::NodeIdentifier, WebCore::Model&, WebCore::LayoutSize, WebCore::ModelPlayerAnimationState, OptionalStageModeOperation, OptionalTransformationMatrix);
    OptionalModelPlayerAnimationState currentAnimationState(WebCore::NodeIdentifier) const final;
    // FIXME: (rdar://192678485) Move currentTransformState to Swift when Swift can return a std::unique_ptr.
    std::optional<std::unique_ptr<WebCore::ModelPlayerTransformState>> currentTransformState(WebCore::NodeIdentifier nodeID) const final
    {
        if (!hasCurrentTransformState(nodeID))
            return std::nullopt;
        auto [center, extents] = boundingBoxCenterAndExtents(nodeID);
        return ModelProcessModelPlayerTransformState::create(entityTransform(nodeID), center, extents, false, m_stageMode);
    }
    bool hasCurrentTransformState(WebCore::NodeIdentifier) const;

    CenterAndExtents boundingBoxCenterAndExtents(WebCore::NodeIdentifier) const;

    // FIXME: Swift imports MachSendRight, whose copy constructor is explicit, as noncopyable; remove this when it can copy one.
    static MachSendRight copySendRight(const MachSendRight& sendRight) { return MachSendRight { sendRight }; }
    RefPtrContentsDisplayDelegate contentsDisplayDelegate();
    RefPtr<Mesh> createModelBacking(WebCore::GPU&, bool standardDynamicRange);
    void resizeModel(Mesh&, unsigned width, unsigned height);
    void resetForNewDisplayBuffers();
    // FIXME: Swift cannot pass the page's chrome as the ImageBuffer's GraphicsClient*.
    RefPtrImageBuffer createSnapshotImageBuffer(const WebCore::FloatSize&, const WebCore::ColorSpace&);
    // FIXME: m_orbitSimulator is const and set once by lazyInitialize, so its creation stays in C++.
    bool createOrbitSimulatorIfNeeded();
    static bool disableReloading();

    void setPlaybackRate(WebCore::NodeIdentifier, double, WebCore::ModelPlayerDoubleHandler) final;
    void setAutoplay(WebCore::NodeIdentifier, bool) final;
    void setLoop(WebCore::NodeIdentifier, bool) final;
    void setPaused(WebCore::NodeIdentifier, bool, WebCore::ModelPlayerBoolHandler) final;
    bool paused(WebCore::NodeIdentifier) const final;
    Seconds currentTime(WebCore::NodeIdentifier) const final;
    void setCurrentTime(WebCore::NodeIdentifier, Seconds, WebCore::ModelPlayerVoidHandler) final;
    double duration(WebCore::NodeIdentifier) const final;

    void startUpdateLoopIfNeeded();
    void update();
    void renderModel(uint32_t textureIndex);
    void didRender(bool result, uint32_t textureIndex);
    void presentDisplayBuffer();
    WeakPlayer weakPlayer() { return ThreadSafeWeakPtr { *this }; }

    void setStageMode(WebCore::StageModeOperation) final;
    void setEnvironmentMap(Ref<WebCore::SharedBuffer>, URL) final;
#if ENABLE(SPATIAL_PORTAL)
    void disableEnvironmentMap() final;
    void enableSystemEnvironmentMap() final;
#endif
    String environmentMapForTesting() const final;
    void pushEnvironmentMapToModel();
#if ENABLE(SPATIAL_PORTAL)
    struct PortalLayerBacking {
        ImageBufferSetIdentifier bufferSet;
        bool isOpaque { false };
    };

    void setPortalTransform(WebCore::UsedPortalTransform) final;
    void setPortalAction(WebCore::PortalActionKind) final;
    bool isSpatialPortal() const { return !!m_portalTransform; }
    void setPortalPromotedChildren(PortalPromotedChildVector) final;
    void portalPromotedChildDidPaint() final;
    bool hostsPortalPromotedChild(WebCore::NodeIdentifier) const final;
    bool hasPromotedDOMContent() const;
    using OptionalPortalLayerBacking = std::optional<PortalLayerBacking>;
    static OptionalPortalLayerBacking portalLayerBacking(WebCore::GraphicsLayer*);
    void setAnchor(WebCore::NodeIdentifier, OptionalNodeIdentifier anchorNode, String placement) final;
    // FIXME: Swift cannot take a foreign reference's address for the base's "%p" release log without unsafe; the log stays C++.
    void logAnchorChainCycle(WebCore::NodeIdentifier) const;
#else
    bool hasPromotedDOMContent() const { return false; }
#endif

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    void setDynamicRangeLimit(WebCore::PlatformDynamicRangeLimit, float currentEDRHeadroom, bool suppressEDR) final;
    OptionalDouble getEffectiveDynamicRangeLimitValue() const final;
    void updateScreenHeadroom(float currentEDRHeadroom, bool suppressEDR);
    void updateScreenHeadroomFromPage();
    void reloadForDynamicRange(PendingReloadVector&&);
#endif

    WeakPtr<WebCore::ModelPlayerClient> m_client;

    WebCore::ModelPlayerIdentifier m_id;
    // The hosted models are visited in this set's order.
    HashSet<WebCore::NodeIdentifier> m_hostedModelKeys;
    Vector<MachSendRight> m_displayBuffers;
    RefPtr<WebKit::Mesh> m_currentModel;
    WeakPtr<WebCore::Page> m_page;
    mutable RefPtr<ModelDisplayBufferDisplayDelegate> m_contentsDisplayDelegate;
    WeakPtr<WebCore::GraphicsLayer> m_graphicsLayer;
    uint32_t m_renderTextureIndex { 0 };
    uint32_t m_displayTextureIndex { 0 };
    bool m_hasRenderedFrame { false };
    WebCore::StageModeOperation m_stageMode { WebCore::StageModeOperation::None };
    WebCore::IntSize m_currentPixelSize;
    std::optional<WebCore::LayoutPoint> m_initialPoint;
    std::optional<Ref<WebCore::SharedBuffer>> m_environmentMap;
    URL m_environmentMapURL;
    WebCore::EnvironmentMapKind m_environmentMapKind { WebCore::EnvironmentMapKind::Default };
    bool m_environmentMapPushedToCurrentModel { false };
    const RetainPtr<WKStageModeOrbitSimulator> m_orbitSimulator;
    MonotonicTime m_lastUpdateTime;
#if ENABLE(SPATIAL_PORTAL)
    std::optional<WebCore::UsedPortalTransform> m_portalTransform;
    WebCore::PortalActionKind m_portalAction { WebCore::PortalActionKind::None };
    Vector<WebCore::PortalPromotedChild> m_portalPromotedChildren;
    Vector<PortalChildQuad> m_portalChildQuads;
    Vector<WebCore::NodeIdentifier> m_displayedPortalChildren;
    Vector<WebCore::NodeIdentifier> m_inFlightPortalChildren;
    std::optional<WebCore::LayoutSize> m_portalLayoutSize;
    unsigned m_portalContentBufferFrames { 0 };
    unsigned m_portalRenderRetries { 0 };
    bool m_portalPromotedChildrenNeedResolution { false };
#endif

    bool m_isUpdateLoopRunning { false };
    bool m_isUpdateScheduled { false };
    bool m_isUpdating { false };
    bool m_needsEntityTransformNotification { false };

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    using ScreenPropertiesChangedObserver = Observer<void(WebCore::PlatformDisplayID)>;
    const RefPtr<ScreenPropertiesChangedObserver> m_screenPropertiesChangedObserver;
    WebCore::LayoutSize m_lastLayoutSize;
    float m_currentEDRHeadroom { 1.f };
    float m_lastSentContentsHeadroom { -1.f };
    bool m_suppressEDR { false };
    WebCore::PlatformDynamicRangeLimit m_dynamicRangeLimit { WebCore::PlatformDynamicRangeLimit::standard() };
    bool m_usingStandardDynamicRange { false };
#endif
};

}

namespace WebKit {

class SWIFT_PRIVATE_FILEID("WebKit/WebModelPlayer.swift") ModelDisplayBufferDisplayDelegate final : public WebCore::GraphicsLayerContentsDisplayDelegate {
public:
    static Ref<ModelDisplayBufferDisplayDelegate> create(WebModelPlayer& modelPlayer, float contentsScale = 1)
    {
        return adoptRef(*new ModelDisplayBufferDisplayDelegate(modelPlayer, contentsScale));
    }
    // The first out-of-line virtual is the class's key function: the vtable and typeinfo are emitted where it is defined. The other
    // virtuals are Swift's, and Swift's objects are built with RTTI (WebCore's typeinfo for the base is not exported), so the
    // destructor, defined in the .mm, comes first.
    ~ModelDisplayBufferDisplayDelegate() final;
    // GraphicsLayerContentsDisplayDelegate overrides.
    void prepareToDelegateDisplay(WebCore::PlatformCALayer&) final;
    void display(WebCore::PlatformCALayer&) final;
    WebCore::GraphicsLayerCompositingCoordinatesOrientation orientation() const final;
    void setDisplayBuffer(const WTF::MachSendRight& displayBuffer)
    {
        if (!displayBuffer) {
            m_displayBuffer = { };
            return;
        }

        if (m_displayBuffer && displayBuffer.sendRight() == m_displayBuffer.sendRight())
            return;

        m_displayBuffer = MachSendRight { displayBuffer };
    }
    void setContentsFormat(WebCore::ContentsFormat);
    // FIXME: Swift cannot copy a MachSendRight, whose copy constructor is explicit.
    void setDelegatedContents(WebCore::PlatformCALayer&);
    void setModelPlayer(WebModelPlayer& modelPlayer) { m_modelPlayer = modelPlayer; }
private:
    ModelDisplayBufferDisplayDelegate(WebModelPlayer& modelPlayer, float contentsScale)
        : m_modelPlayer(modelPlayer)
        , m_contentsScale(contentsScale)
    {
    }

    ThreadSafeWeakPtr<WebModelPlayer> m_modelPlayer;
    WTF::MachSendRight m_displayBuffer;
    const float m_contentsScale;
#if ENABLE(PIXEL_FORMAT_RGBA16F)
    WebCore::ContentsFormat m_contentsFormat { WebCore::ContentsFormat::RGBA16F };
#else
    WebCore::ContentsFormat m_contentsFormat { WebCore::ContentsFormat::RGBA8 };
#endif
};

}

SPECIALIZE_TYPE_TRAITS_BEGIN(WebKit::WebModelPlayer)
static bool isType(const WebCore::ModelPlayer& player) { return player.isWebModelPlayerInstance(); }
SPECIALIZE_TYPE_TRAITS_END()

#endif
