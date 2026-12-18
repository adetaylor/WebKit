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

#pragma once

#include <WebCore/ColorSpace.h>
#include <WebCore/FloatPoint3D.h>
#include <WebCore/FloatSize.h>
#include <WebCore/HTMLModelElementCamera.h>
#include <WebCore/LayerHostingContextIdentifier.h>
#include <WebCore/LayoutPoint.h>
#include <WebCore/LayoutSize.h>
#include <WebCore/ModelPlayerAccessibilityChildren.h>
#include <WebCore/ModelPlayerIdentifier.h>
#include <WebCore/ModelPlayerTransformState.h>
#include <WebCore/NodeIdentifier.h>
#include <WebCore/SharedBuffer.h>
#include <WebCore/TransformationMatrix.h>
#include <optional>
#include <wtf/CompletionHandler.h>
#include <wtf/Forward.h>
#include <wtf/MonotonicTime.h>
#include <wtf/Platform.h>
#include <wtf/RefCountable.h>
#include <wtf/Seconds.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/URL.h>

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
#include <WebCore/StageModeOperations.h>
#endif

#if ENABLE(SPATIAL_PORTAL)
#include <WebCore/PortalAction.h>
#include <WebCore/PortalTransform.h>
#endif

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
#include <WebCore/PlatformDynamicRangeLimit.h>
#endif

namespace WebCore {

class GraphicsLayer;
class ImageBuffer;
class Model;
class ModelPlayerAnimationState;

struct ModelPlayerGraphicsLayerConfiguration;

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
enum class EnvironmentMapKind : uint8_t { None, Default, Custom };
#endif

#if ENABLE(MODEL_PROCESS)
struct ModelSceneGraphAsTextOptions {
    bool includeAssetEntities { false };
};
#endif

// The completion handlers of ModelPlayer's virtuals, boxed so that Swift can implement them; a C++ caller passes the
// CompletionHandler or lambda it passed before, and an implementation calls take() once. The other aliases name the
// virtuals' other template types.
// FIXME: (rdar://170854276) Spell these types in place when Swift can name a class template's specialization.
using ModelPlayerBoolHandler = WTF::MoveOnlyArgument<CompletionHandler<void(bool)>>;
using ModelPlayerCameraHandler = WTF::MoveOnlyArgument<CompletionHandler<void(std::optional<HTMLModelElementCamera>)>>;
using ModelPlayerOptionalBoolHandler = WTF::MoveOnlyArgument<CompletionHandler<void(std::optional<bool>)>>;
using ModelPlayerOptionalSecondsHandler = WTF::MoveOnlyArgument<CompletionHandler<void(std::optional<Seconds>)>>;
using ModelPlayerDoubleHandler = WTF::MoveOnlyArgument<CompletionHandler<void(double)>>;
using ModelPlayerVoidHandler = WTF::MoveOnlyArgument<CompletionHandler<void()>>;
using ModelPlayerLayerHostingContextHandler = WTF::MoveOnlyArgument<CompletionHandler<void(std::optional<LayerHostingContextIdentifier>)>>;
using ModelPlayerStringHandler = WTF::MoveOnlyArgument<CompletionHandler<void(String&&)>>;
using ModelPlayerOptionalAnimationState = std::optional<ModelPlayerAnimationState>;
using ModelPlayerOptionalTransformationMatrix = std::optional<TransformationMatrix>;
using ModelPlayerOptionalNodeIdentifier = std::optional<NodeIdentifier>;
using ModelPlayerOptionalDouble = std::optional<double>;
using ModelPlayerImageBuffer = RefPtr<ImageBuffer>;
using ModelPlayerSharedBuffer = Ref<SharedBuffer>;
#if ENABLE(SPATIAL_PORTAL)
using ModelPlayerPortalPromotedChildVector = Vector<PortalPromotedChild>;
#endif

class WEBCORE_EXPORT ModelPlayer : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<ModelPlayer, WTF::DestructionThread::Main> {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(ModelPlayer, WEBCORE_EXPORT);
public:
    virtual ~ModelPlayer();

    // Identifiers are unique per player (ModelPlayerIdentifier::generate()), so HTMLModelElement compares them to tell whether a player is the one it holds.
    virtual ModelPlayerIdentifier identifier() const = 0;
    NODELETE virtual bool isPlaceholder() const;
    NODELETE virtual bool isWebModelPlayerInstance() const;

    // Loading.
    virtual void load(NodeIdentifier, Model&, LayoutSize, bool) = 0;
    virtual void unload(NodeIdentifier);
    // FIXME: (rdar://192229333) Move reload to Swift when an @implementation can take a reference to a C++ value and a std::unique_ptr&&.
    NODELETE virtual void reload(NodeIdentifier, Model&, LayoutSize, ModelPlayerAnimationState&, std::unique_ptr<ModelPlayerTransformState>&&);

    // Graphics.
    virtual void configureGraphicsLayer(GraphicsLayer&, ModelPlayerGraphicsLayerConfiguration&&) = 0;
    NODELETE virtual void adoptContentsDisplayDelegateFrom(ModelPlayer&);

    virtual RefPtr<ImageBuffer> snapshotCurrentFrame(FloatSize deviceSize, ColorSpace);

    // State changes.
    NODELETE virtual void visibilityStateDidChange();
    virtual void sizeDidChange(LayoutSize) = 0;

    // State accessors.
    virtual std::optional<ModelPlayerAnimationState> currentAnimationState(NodeIdentifier) const;
    // FIXME: (rdar://192678485) Move currentTransformState to Swift when Swift can return a std::unique_ptr.
    virtual std::optional<std::unique_ptr<ModelPlayerTransformState>> currentTransformState(NodeIdentifier) const;

#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)
    // FIXME: (rdar://192728798) Move boundingBoxCenter and boundingBoxExtents to Swift when a 12-byte optional return keeps its engaged flag.
    virtual std::optional<FloatPoint3D> boundingBoxCenter(NodeIdentifier) const;
    virtual std::optional<FloatPoint3D> boundingBoxExtents(NodeIdentifier) const;
#endif

#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)
    virtual std::optional<TransformationMatrix> entityTransform(NodeIdentifier) const;
    virtual void setEntityTransform(NodeIdentifier, TransformationMatrix);
    virtual bool supportsTransform(TransformationMatrix);
#endif

    // Fullscreen.
    virtual void enterFullscreen() = 0;

    // Interaction.
    NODELETE virtual bool supportsMouseInteraction();
    NODELETE virtual bool supportsDragging();
    NODELETE virtual void setInteractionEnabled(bool);
    NODELETE virtual void handleMouseDown(LayoutPoint, MonotonicTime);
    NODELETE virtual void handleMouseMove(LayoutPoint, MonotonicTime);
    NODELETE virtual void handleMouseUp(LayoutPoint, MonotonicTime);
#if ENABLE(MODEL_ELEMENT_STAGE_MODE_INTERACTION)
    virtual void beginStageModeTransform(TransformationMatrix);
    virtual void updateStageModeTransform(TransformationMatrix);
    virtual void endStageModeInteraction();
    virtual void animateModelToFitPortal(ModelPlayerBoolHandler);
    virtual void resetModelTransformAfterDrag();
#endif

    virtual void getCamera(ModelPlayerCameraHandler);
    virtual void setCamera(HTMLModelElementCamera, ModelPlayerBoolHandler);
    virtual void isPlayingAnimation(NodeIdentifier, ModelPlayerOptionalBoolHandler);
    virtual void setAnimationIsPlaying(NodeIdentifier, bool, ModelPlayerBoolHandler);
    virtual void isLoopingAnimation(NodeIdentifier, ModelPlayerOptionalBoolHandler);
    virtual void setIsLoopingAnimation(NodeIdentifier, bool, ModelPlayerBoolHandler);
    virtual void animationDuration(NodeIdentifier, ModelPlayerOptionalSecondsHandler);
    virtual void animationCurrentTime(NodeIdentifier, ModelPlayerOptionalSecondsHandler);
    virtual void setAnimationCurrentTime(NodeIdentifier, Seconds, ModelPlayerBoolHandler);

#if ENABLE(MODEL_ELEMENT_ACCESSIBILITY)
    virtual ModelPlayerAccessibilityChildren accessibilityChildren() = 0;
#endif

#if ENABLE(MODEL_ELEMENT_ANIMATIONS_CONTROL)
    virtual void setAutoplay(NodeIdentifier, bool);
    virtual void setLoop(NodeIdentifier, bool);
    virtual void setPlaybackRate(NodeIdentifier, double, ModelPlayerDoubleHandler);
    virtual double duration(NodeIdentifier) const;
    virtual bool paused(NodeIdentifier) const;
    virtual void setPaused(NodeIdentifier, bool, ModelPlayerBoolHandler);
    virtual Seconds currentTime(NodeIdentifier) const;
    virtual void setCurrentTime(NodeIdentifier, Seconds, ModelPlayerVoidHandler);
#endif

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    virtual void setEnvironmentMap(Ref<SharedBuffer> data, URL sourceURL);
    virtual void disableEnvironmentMap();
    virtual void enableSystemEnvironmentMap();
    virtual String environmentMapForTesting() const;
#endif

#if ENABLE(MODEL_ELEMENT_PORTAL)
    virtual void setHasPortal(bool);
#endif

#if ENABLE(SPATIAL_PORTAL)
    virtual void setPortalTransform(UsedPortalTransform);
    virtual void setPortalAction(PortalActionKind);
    virtual void setAnchor(NodeIdentifier, std::optional<NodeIdentifier> anchorNode, String placement);
    virtual void setPortalPromotedChildren(Vector<PortalPromotedChild>);
    virtual void portalPromotedChildDidPaint();
#if ENABLE(INTERACTION_REGIONS_IN_EVENT_REGION)
    virtual void portalPromotedChildEventRegionDidChange();
#endif
    virtual bool hostsPortalPromotedChild(NodeIdentifier) const;
    virtual void setPromotedChildAnchor(NodeIdentifier rootNodeID, std::optional<NodeIdentifier> anchorNode, String placement);
    virtual std::optional<TransformationMatrix> anchoredPromotedChildTransform(NodeIdentifier rootNodeID) const;
#endif

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    virtual void setStageMode(StageModeOperation);
#endif

#if ENABLE(MODEL_ELEMENT_IMMERSIVE)
    virtual void ensureImmersivePresentation(ModelPlayerLayerHostingContextHandler);
    virtual void exitImmersivePresentation(ModelPlayerVoidHandler);
#endif

#if ENABLE(CONNECTED_VOLUMETRIC_SCENE)
    virtual void enterVolumetricPresentation(ModelPlayerLayerHostingContextHandler);
    virtual void exitVolumetricPresentation();
    virtual void updateVolumetricPresentationSize(FloatSize);
#endif

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    virtual void setDynamicRangeLimit(PlatformDynamicRangeLimit, float, bool);
    virtual std::optional<double> getEffectiveDynamicRangeLimitValue() const;
#endif

#if ENABLE(MODEL_PROCESS)
    virtual void sceneGraphAsTextForTesting(std::optional<NodeIdentifier> rootNode, Vector<std::pair<NodeIdentifier, String>> modelLabels, ModelSceneGraphAsTextOptions, ModelPlayerStringHandler);
#endif
};

} // namespace WebCore
