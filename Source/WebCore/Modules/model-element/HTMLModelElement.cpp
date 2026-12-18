/*
 * Copyright (C) 2020-2025 Apple Inc. All rights reserved.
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

#include "config.h"
#include "HTMLModelElement.h"

#if ENABLE(MODEL_ELEMENT)

#include "ARKitBadgeSystemImage.h"
#include "AbortSignal.h"
#include "CommonAtomStrings.h"
#include "ContainerNodeInlines.h"
#include "DOMMatrixReadOnly.h"
#include "DOMPointReadOnly.h"
#include "DOMPromiseProxy.h"
#include "DiagnosticLoggingClient.h"
#include "DocumentEventLoop.h"
#include "DocumentPage.h"
#include "DocumentQuirks.h"
#include "DocumentResourceLoader.h"
#include "DocumentView.h"
#include "ElementChildIteratorInlines.h"
#include "ElementInlines.h"
#include "EventHandler.h"
#include "EventNames.h"
#include "Exception.h"
#include "FloatPoint3D.h"
#include "FloatRect.h"
#include "FrameDestructionObserverInlines.h"
#include "GraphicsContext.h"
#include "GraphicsLayer.h"
#include "HTMLAnchorElement.h"
#include "HTMLModelElementCamera.h"
#include "HTMLNames.h"
#include "HTMLParserIdioms.h"
#include "HTMLSourceElement.h"
#include "ImageBuffer.h"
#include "JSDOMConvertBoolean.h"
#include "JSDOMConvertNumbers.h"
#include "JSDOMPromiseDeferred.h"
#include "JSEventTarget.h"
#include "JSHTMLModelElement.h"
#include "JSHTMLModelElementCamera.h"
#include "LayoutRect.h"
#include "LayoutSize.h"
#include "LazyLoadElementObserver.h"
#include "LegacySchemeRegistry.h"
#include "Logging.h"
#include "MIMESniffer.h"
#include "MIMETypeRegistry.h"
#include "MediaQueryEvaluator.h"
#include "Model.h"
#include "ModelPlayer.h"
#include "ModelPlayerAnimationState.h"
#include "ModelPlayerGraphicsLayerConfiguration.h"
#include "ModelPlayerProvider.h"
#include "ModelPlayerTransformState.h"
#include "MouseEvent.h"
#include "Page.h"
#include "PlaceholderModelPlayer.h"
#include "PlatformScreen.h"
#include "Quirks.h"
#include "RenderBoxInlines.h"
#include "RenderLayer.h"
#include "RenderLayerBacking.h"
#include "RenderLayerModelObject.h"
#include "RenderModel.h"
#include "RenderReplaced.h"
#include "ScreenProperties.h"
#include "ScriptController.h"
#include "Settings.h"
#include <JavaScriptCore/ConsoleTypes.h>
#include <JavaScriptCore/HeapInlines.h>
#include <WebCore/HTTPStatusCodes.h>
#include <wtf/Seconds.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/URL.h>
#include <wtf/text/MakeString.h>

#if ENABLE(MODEL_CONTEXT)
#include "ModelContext.h"
#endif

#if ENABLE(MODEL_ELEMENT_IMMERSIVE)
#include "DocumentImmersive.h"
#endif

#if ENABLE(CONNECTED_VOLUMETRIC_SCENE)
#include "Chrome.h"
#include "ChromeClient.h"
#include "ElementVolumetricScene.h"
#endif

#if ENABLE(SPATIAL_PORTAL)
#include "ElementAncestorIteratorInlines.h"
#include "SpatialPortalController.h"
#include "StyleEnvironmentMap.h"
#include "StyleTransformResolver.h"
#include "TransformOperationData.h"
#endif

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
#include "EnvironmentMapLoader.h"
#endif

namespace WebCore {

using namespace HTMLNames;

WTF_MAKE_TZONE_ALLOCATED_IMPL(HTMLModelElement);

static const Seconds reloadModelDelay { 1_s };

#if ENABLE(TOUCH_EVENTS)
class HTMLModelElementEventListener final : public EventListener {
public:
    static Ref<HTMLModelElementEventListener> create()
    {
        return adoptRef(*new HTMLModelElementEventListener());
    }

    void handleEvent(ScriptExecutionContext&, Event&) override { }

private:
    explicit HTMLModelElementEventListener()
        : EventListener(EventListener::CPPEventListenerType)
    { }
};
#endif

HTMLModelElement::HTMLModelElement(const QualifiedName& tagName, Document& document)
    : HTMLElement(tagName, document, { TypeFlag::HasCustomStyleResolveCallbacks, TypeFlag::HasDidMoveToNewDocument })
    , ActiveDOMObject(document)
    , m_readyPromise { makeUniqueRef<ReadyPromise>(*this, &HTMLModelElement::readyPromiseResolve) }
#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)
    , m_entityTransform(DOMMatrixReadOnly::create(TransformationMatrix::identity, DOMMatrixReadOnly::Is2D::No))
#endif
#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)
    , m_boundingBoxCenter(DOMPointReadOnly::create({ }))
    , m_boundingBoxExtents(DOMPointReadOnly::create({ }))
#endif
#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    , m_environmentMapReadyPromise(makeUniqueRef<EnvironmentMapPromise>())
#endif
#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    , m_screenPropertiesChangedObserver(ScreenPropertiesChangedObserver::create([weakThis = WeakPtr { *this }](PlatformDisplayID displayID) {
        RefPtr protectedThis { weakThis };
        if (!protectedThis)
            return;
        auto platformScreen = PlatformScreen::singleton();
        if (auto* data = platformScreen->screenData(displayID))
            protectedThis->updateScreenHeadroom(data->currentEDRHeadroom, data->suppressEDR);
    }))
#endif
{
    m_hasFallbackContentQuirk = document.quirks().shouldRenderModelElementFallbackContentQuirk();

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    if (RefPtr screenPropertiesChangedObserver = m_screenPropertiesChangedObserver)
        document.addScreenPropertiesChangedObserver(*screenPropertiesChangedObserver);
#endif
}

HTMLModelElement::~HTMLModelElement()
{
    if (RefPtr resource = std::exchange(m_resource, nullptr))
        resource->removeClient(*this);

    LazyLoadElementObserver::unobserve(*this, protect(document()));

    m_loadModelTimer = nullptr;

#if ENABLE(GPU_PROCESS_MODEL)
    // Not deletePendingModelPlayer(): a Swift member called here would retain this object while its reference count is 0.
    RefPtr pendingPlayer = std::exchange(m_pendingModelPlayer, nullptr);
    if (pendingPlayer) {
        if (RefPtr provider = m_modelPlayerProvider)
            provider->deleteModelPlayer(*pendingPlayer);
    }
#endif
    deleteModelPlayer();
}

Ref<HTMLModelElement> HTMLModelElement::create(const QualifiedName& tagName, Document& document)
{
    auto model = adoptRef(*new HTMLModelElement(tagName, document));
    model->suspendIfNeeded();
    return model;
}

void HTMLModelElement::suspend(ReasonForSuspension reasonForSuspension)
{
    RELEASE_LOG(ModelElement, "%p - HTMLModelElement::suspend(): %d", this, static_cast<int>(reasonForSuspension));

    if (reasonForSuspension != ReasonForSuspension::BackForwardCache)
        return;

#if ENABLE(SPATIAL_PORTAL)
    if (CheckedPtr controller = m_lastRegisteredPortalController.get()) {
        controller->childWasSuspended(*this);
        return;
    }
#endif

    unloadModelPlayer(true);
}

void HTMLModelElement::resume()
{
    RELEASE_LOG(ModelElement, "%p - HTMLModelElement::resume()", this);

#if ENABLE(SPATIAL_PORTAL)
    if (CheckedPtr controller = m_lastRegisteredPortalController.get()) {
        controller->childVisibilityStateChanged(*this);
        return;
    }
#endif

    startLoadModelTimer();
}

RefPtr<Model> HTMLModelElement::model() const
{
    if (!m_dataComplete)
        return nullptr;

    return m_model;
}

NODELETE static bool isSupportedModelType(const AtomString& type)
{
    return type.isEmpty() || MIMETypeRegistry::isSupportedModelMIMEType(type);
}

URL HTMLModelElement::selectModelSource() const
{
    // FIXME: This should probably work more like media element resource
    // selection, where if a <source> element fails to load, an error event
    // is dispatched to it, and we continue to try subsequent <source>s.

    if (!document().hasBrowsingContext())
        return { };

    if (auto src = getNonEmptyURLAttribute(srcAttr); src.isValid())
        return src;

    Ref document = this->document();
    for (Ref element : childrenOfType<HTMLSourceElement>(*this)) {
        auto& type = element->attributeWithoutSynchronization(typeAttr);
        if (!isSupportedModelType(type))
            continue;

        if (MIMETypeRegistry::isSTLMIMEType(type) && !document->settings().modelElementSTLEnabled())
            continue;

        auto& queries = element->parsedMediaAttribute(document);
        if (!queries.isEmpty() && !MQ::MediaQueryEvaluator { screenAtom(), document }.evaluate(queries))
            continue;

        if (auto src = element->getNonEmptyURLAttribute(srcAttr); src.isValid())
            return src;
    }

    return { };
}

CachedResourceRequest HTMLModelElement::createResourceRequest(const URL& resourceURL, FetchOptions::Destination destination)
{
    ResourceLoaderOptions options = CachedResourceLoader::defaultCachedResourceOptions();
    options.destination = destination;
    options.sameOriginDataURLFlag = SameOriginDataURLFlag::Set;

    auto crossOriginAttribute = parseCORSSettingsAttribute(attributeWithoutSynchronization(HTMLNames::crossoriginAttr));
    // Make sure CORS is always enabled by passing a non-null cross origin attribute
    Ref document = this->document();
    if (crossOriginAttribute.isNull()) {
        Ref documentOrigin = document->securityOrigin();
        if (LegacySchemeRegistry::shouldTreatURLSchemeAsCORSEnabled(documentOrigin->protocol()) || documentOrigin->protocol() != resourceURL.protocol())
            crossOriginAttribute = "anonymous"_s;
    }
    auto request = createPotentialAccessControlRequest(ResourceRequest { URL { resourceURL } }, WTF::move(options), document, crossOriginAttribute);
    request.setInitiator(*this);

    return request;
}

HTMLModelElement& HTMLModelElement::readyPromiseResolve()
{
    return *this;
}

// MARK: - DOM overrides.

void HTMLModelElement::didMoveToNewDocument(Document& oldDocument, Document& newDocument)
{
    ActiveDOMObject::didMoveToNewDocument(newDocument);
    HTMLElement::didMoveToNewDocument(oldDocument, newDocument);
    m_hasFallbackContentQuirk = newDocument.quirks().shouldRenderModelElementFallbackContentQuirk();
    sourcesChanged();
}

// MARK: - Rendering overrides.

RenderPtr<RenderElement> HTMLModelElement::createElementRenderer(UniqueRef<Style::ComputedStyle>&& style, const RenderTreePosition& position)
{
#if ENABLE(SPATIAL_PORTAL)
    if (isInsidePortal())
        return nullptr;
#endif

    if (rendersFallbackContent())
        return HTMLElement::createElementRenderer(WTF::move(style), position);

    if (RefPtr page = document().page()) {
        if (RefPtr provider = page->modelPlayerProvider(); provider && !provider->isAvailable())
            return HTMLElement::createElementRenderer(WTF::move(style), position);
    }
    return createRenderer<RenderModel>(*this, WTF::move(style));
}

bool HTMLModelElement::isReplaced(const Style::ComputedStyle*) const
{
    return !rendersFallbackContent();
}

bool HTMLModelElement::rendererIsNeeded(const Style::ComputedStyle& style)
{
#if ENABLE(SPATIAL_PORTAL)
    if (isInsidePortal())
        return false;
#endif
    return HTMLElement::rendererIsNeeded(style);
}

ModelPlayer* HTMLModelElement::effectiveModelPlayer() const
{
    if (m_modelPlayer)
        return m_modelPlayer.get();

#if ENABLE(SPATIAL_PORTAL)
    if (CheckedPtr controller = m_lastRegisteredPortalController.get())
        return controller->playerForChild(nodeIdentifier());
#endif

    return nullptr;
}

#if ENABLE(SPATIAL_PORTAL)
RefPtr<const Element> HTMLModelElement::findPortalAncestor() const
{
    if (!document().settings().spatialPortalEnabled())
        return nullptr;

    for (Ref ancestor : ancestorsOfType<Element>(*this)) {
        if (ancestor->establishesSpatialPortal())
            return ancestor.ptr();
    }

    return nullptr;
}

bool HTMLModelElement::isInsidePortal() const
{
    return !!findPortalAncestor();
}

SpatialPortalController* HTMLModelElement::findPortalController() const
{
    RefPtr ancestor = findPortalAncestor();
    return ancestor ? ancestor->spatialPortalController() : nullptr;
}

SpatialPortalController* HTMLModelElement::lastRegisteredPortalController() const
{
    return m_lastRegisteredPortalController.get();
}

void HTMLModelElement::updateEntityTransformFromCSS()
{
    CheckedPtr controller = findPortalController();
    if (!controller)
        return;

    CheckedPtr style = computedStyle();
    if (!style)
        return;

    using TransformOption = Style::TransformResolver::Option;
    auto transform = Style::TransformResolver::computeTransform(*style, TransformOperationData(FloatRect { }), { TransformOption::Translate, TransformOption::Rotate, TransformOption::Scale });

    controller->childTransformDidChange(*this, transform);
}

void HTMLModelElement::updateAnchorFromCSS()
{
    if (CheckedPtr controller = findPortalController())
        controller->scheduleAnchorUpdate();
}

void HTMLModelElement::updateSpatialPortalController()
{
    CheckedPtr controller = findPortalController();

    if (CheckedPtr previous = m_lastRegisteredPortalController.get(); previous && previous.get() != controller.get())
        previous->unregisterChildModel(*this);

    if (controller) {
        m_lastRegisteredPortalController = *controller;
        controller->registerChildModel(*this);
    } else
        m_lastRegisteredPortalController = nullptr;
}

void HTMLModelElement::didFinishLoadingInsidePortal()
{
    reportExtraMemoryCost();
    if (!m_readyPromise->isFulfilled())
        m_readyPromise->resolve(*this);
}

void HTMLModelElement::didFailLoadingInsidePortal(const ResourceError&)
{
    if (!m_readyPromise->isFulfilled())
        m_readyPromise->reject(Exception { ExceptionCode::AbortError });

    m_dataMemoryCost.store(0, std::memory_order_relaxed);
    reportExtraMemoryCost();
}

void HTMLModelElement::didUpdateEntityTransformInsidePortal(const TransformationMatrix& transform)
{
    m_entityTransform = DOMMatrixReadOnly::create(transform, DOMMatrixReadOnly::Is2D::No);
}

void HTMLModelElement::spatialPortalContextDidChange()
{
    updateSpatialPortalController();

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    updateStageMode();
#endif

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP) && ENABLE(SPATIAL_PORTAL)
    environmentMapStyleDidChange();
#endif

    queueTaskKeepingObjectAlive(*this, TaskSource::DOMManipulation, [](auto& element) {
        element.deletePendingModelPlayer();
        element.deleteModelPlayer();
        element.m_shouldCreateModelPlayerUponRendererAttachment = true;
        element.invalidateStyleAndRenderersForSubtree();

        if (CheckedPtr controller = element.findPortalController())
            controller->childModelDidChange(element);
    });
}
#endif

// MARK: - CachedRawResourceClient overrides.

void HTMLModelElement::dataReceived(CachedResource& resource, const SharedBuffer& buffer)
{
    if (&resource == m_resource)
        m_data.append(buffer);
    else
        ASSERT_NOT_REACHED();
}

void HTMLModelElement::notifyFinished(CachedResource& resource, const NetworkLoadMetrics&, LoadWillContinueInAnotherProcess)
{
    if (&resource == m_resource)
        modelResourceFinished();
}

// MARK: - ModelPlayerClient overrides.

#if ENABLE(MODEL_PROCESS)

void HTMLModelElement::didConvertModelData(ModelPlayer& modelPlayer, Ref<SharedBuffer>&& convertedData, const String& convertedMIMEType)
{
#if ENABLE(GPU_PROCESS_MODEL)
    if (&modelPlayer != m_modelPlayer && &modelPlayer != m_pendingModelPlayer)
        return;
#else
    ASSERT_UNUSED(modelPlayer, &modelPlayer == m_modelPlayer);
#endif
    ASSERT(m_dataComplete);

    RELEASE_LOG(ModelElement, "%p - HTMLModelElement::didConvertModelData: Received converted model data, size=%zu mimeType=%s", this, convertedData->size(), makeUTF8CString(convertedMIMEType));

    m_model = Model::create(WTF::move(convertedData), String { convertedMIMEType }, m_sourceURL, true /* isConverted */);
    m_dataMemoryCost.store(m_model->data()->size(), std::memory_order_relaxed);
    reportExtraMemoryCost();
}

#endif

#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)

void HTMLModelElement::didUpdateEntityTransform(ModelPlayer&, NodeIdentifier nodeID, TransformationMatrix transform)
{
    if (nodeID != nodeIdentifier()) {
        ASSERT_NOT_REACHED();
        return;
    }

    m_entityTransform = DOMMatrixReadOnly::create(transform, DOMMatrixReadOnly::Is2D::No);
}

#endif

#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)

void HTMLModelElement::didUpdateBoundingBox(ModelPlayer&, NodeIdentifier nodeID, FloatPoint3D center, FloatPoint3D extents)
{
    if (nodeID != nodeIdentifier()) {
        ASSERT_NOT_REACHED();
        return;
    }

    m_boundingBoxCenter = DOMPointReadOnly::fromFloatPoint(center);
    m_boundingBoxExtents = DOMPointReadOnly::fromFloatPoint(extents);
}

#endif

RefPtr<GraphicsLayer> HTMLModelElement::graphicsLayer() const
{
    auto* page = document().page();
    if (!page)
        return nullptr;

    auto* renderLayerModelObject = dynamicDowncast<RenderLayerModelObject>(this->renderer());
    if (!renderLayerModelObject)
        return nullptr;

    if (!renderLayerModelObject->isComposited())
        return nullptr;

    return renderLayerModelObject->layer()->backing()->graphicsLayer();
}

// MARK: - ModelPlayer support

void HTMLModelElement::createModelPlayer()
{
    RefPtr model = m_model;
    if (!model)
        return;

#if ENABLE(SPATIAL_PORTAL)
    if (isInsidePortal())
        return triggerModelPlayerCreationCallbacksIfNeeded(Exception { ExceptionCode::AbortError, "Model is hosted by a spatial portal"_s });
#endif

    if (modelContainerSizeIsEmpty())
        return triggerModelPlayerCreationCallbacksIfNeeded(Exception { ExceptionCode::AbortError, "Model container size is empty"_s });

#if ENABLE(GPU_PROCESS_MODEL)
    // If a live player is already showing content, route the new player into
    // m_pendingModelPlayer so the existing compositing layer keeps rendering
    // until the new player has finished loading. The swap happens in
    // didFinishLoading().
    bool routingToPending = !!m_modelPlayer;
    if (routingToPending)
        deletePendingModelPlayer();
#else
    RefPtr modelPlayer = m_modelPlayer;
    if (modelPlayer)
        deleteModelPlayer();
#endif

    ASSERT(document().page());

#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)
    m_entityTransform = DOMMatrixReadOnly::create(TransformationMatrix::identity, DOMMatrixReadOnly::Is2D::No);
#endif

#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)
    m_boundingBoxCenter = DOMPointReadOnly::create({ });
    m_boundingBoxExtents = DOMPointReadOnly::create({ });
#endif

    if (!m_modelPlayerProvider)
        m_modelPlayerProvider = document().page()->modelPlayerProvider();

#if ENABLE(GPU_PROCESS_MODEL)
    RefPtr<ModelPlayer> modelPlayer;
#endif
    if (RefPtr modelPlayerProvider = m_modelPlayerProvider) {
        modelPlayer = modelPlayerProvider->createModelPlayer(*this);
#if ENABLE(GPU_PROCESS_MODEL)
        if (routingToPending)
            m_pendingModelPlayer = modelPlayer.copyRef();
        else
            m_modelPlayer = modelPlayer.copyRef();
#else
        m_modelPlayer = modelPlayer.copyRef();
#endif
    }
    if (!modelPlayer) {
        if (!m_readyPromise->isFulfilled())
            m_readyPromise->reject(Exception { ExceptionCode::AbortError });
        triggerModelPlayerCreationCallbacksIfNeeded(Exception { ExceptionCode::AbortError, "Model player creation failed"_s });
        return;
    }

    auto nodeID = nodeIdentifier();

#if ENABLE(MODEL_ELEMENT_ANIMATIONS_CONTROL)
    applyInitialAnimationState(*modelPlayer);
#endif

#if ENABLE(MODEL_ELEMENT_PORTAL)
    modelPlayer->setHasPortal(hasPortal());
#endif

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    modelPlayer->setStageMode(stageMode());
#endif

#if ENABLE(GPU_PROCESS_MODEL) && HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    modelPlayer->setDynamicRangeLimit(m_dynamicRangeLimit, m_currentEDRHeadroom, m_suppressEDR);
#endif

    // FIXME: We need to tell the player if the size changes as well, so passing this
    // in with load probably doesn't make sense.
    bool isForImmersive = false;
#if ENABLE(MODEL_ELEMENT_IMMERSIVE)
    isForImmersive = m_presentationMode == ModelPresentationMode::Immersive;
#endif
    modelPlayer->load(nodeID, *model, contentSize(), isForImmersive);

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    if (m_environmentMapKind == EnvironmentMapKind::None)
        modelPlayer->disableEnvironmentMap();
    if (RefPtr environmentMapData = std::exchange(m_environmentMapData, nullptr))
        modelPlayer->setEnvironmentMap(environmentMapData.releaseNonNull(), m_environmentMapURL);
    else if (!m_environmentMapURL.isEmpty())
        environmentMapRequestResource();
#endif

#if ENABLE(GPU_PROCESS_MODEL)
    if (!routingToPending)
        triggerModelPlayerCreationCallbacksIfNeeded(WTF::move(modelPlayer));
#else
    triggerModelPlayerCreationCallbacksIfNeeded(WTF::move(modelPlayer));
#endif
}

void HTMLModelElement::deleteModelPlayer()
{
    auto deleteModelPlayerBlock = [weakThis = WeakPtr { *this }, modelPlayerProvider = protect(m_modelPlayerProvider), modelPlayer = protect(m_modelPlayer)] {
        if (modelPlayerProvider && modelPlayer)
            modelPlayerProvider->deleteModelPlayer(*modelPlayer);

        RefPtr protectedThis { weakThis };
        if (protectedThis && protectedThis->m_modelPlayer == modelPlayer)
            protectedThis->m_modelPlayer = nullptr;
    };

#if ENABLE(MODEL_ELEMENT_IMMERSIVE)
    // Let the document trigger the model player deletion after transitioning out the immersive element if needed
    RefPtr documentImmersive = document().immersiveIfExists();
    if (m_presentationMode == ModelPresentationMode::Immersive && documentImmersive)
        return documentImmersive->exitRemovedImmersiveElementIfNeeded(this, WTF::move(deleteModelPlayerBlock));
#endif
    deleteModelPlayerBlock();
}

void HTMLModelElement::unloadModelPlayer(bool onSuspend)
{
    RefPtr modelPlayer = m_modelPlayer;
    if (!modelPlayer || modelPlayer->isPlaceholder())
        return;

    auto nodeID = nodeIdentifier();
    auto animationState = modelPlayer->currentAnimationState(nodeID);
    auto transformState = modelPlayer->currentTransformState(nodeID);
    if (!animationState || !transformState) {
        RELEASE_LOG(ModelElement, "%p - HTMLModelElement: Model player cannot handle temporary unload", this);
        deleteModelPlayer();
        return;
    }

    RELEASE_LOG(ModelElement, "%p - HTMLModelElement: Temporarily unload model player: %p", this, modelPlayer.get());
    deleteModelPlayer();

    m_modelPlayer = PlaceholderModelPlayer::create(onSuspend, *animationState, WTF::move(*transformState));
}

void HTMLModelElement::reloadModelPlayer()
{
    RefPtr modelPlayer = m_modelPlayer;
    if (!modelPlayer) {
        RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement::reloadModelPlayer: no model player", this);
        createModelPlayer();
        return;
    }

    if (!modelPlayer->isPlaceholder()) {
        RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement::reloadModelPlayer: no placeholder to reload", this);
        return;
    }

    RefPtr model = m_model;
    if (!model) {
        RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement::reloadModelPlayer: no model to reload", this);
        return;
    }

    if (modelContainerSizeIsEmpty()) {
        RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement::reloadModelPlayer: model container size is empty", this);
        return;
    }

    ASSERT(document().page());

    auto nodeID = nodeIdentifier();
    auto animationState = modelPlayer->currentAnimationState(nodeID);
    auto transformState = modelPlayer->currentTransformState(nodeID);
    ASSERT(animationState && transformState);

#if ENABLE(MODEL_PROCESS) || ENABLE(GPU_PROCESS_MODEL)
    if (!m_modelPlayerProvider)
        m_modelPlayerProvider = document().page()->modelPlayerProvider();
#if ENABLE(GPU_PROCESS_MODEL)
    RefPtr<ModelPlayer> previousPlayer = modelPlayer;
#endif
    if (RefPtr modelPlayerProvider = m_modelPlayerProvider) {
        modelPlayer = modelPlayerProvider->createModelPlayer(*this);
#if ENABLE(GPU_PROCESS_MODEL)
        if (modelPlayer && previousPlayer)
            modelPlayer->adoptContentsDisplayDelegateFrom(*previousPlayer);
#endif
        m_modelPlayer = modelPlayer.copyRef();
    }
    if (!modelPlayer) {
        RELEASE_LOG_ERROR(ModelElement, "%p - HTMLModelElement: Failed to create model player to reload with", this);
        return;
    }
#endif

    RELEASE_LOG(ModelElement, "%p - HTMLModelElement: Reloading previous states to new model player: %p", this, modelPlayer.get());

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
    modelPlayer->setDynamicRangeLimit(m_dynamicRangeLimit, m_currentEDRHeadroom, m_suppressEDR);
#endif

    modelPlayer->reload(nodeID, *model, contentSize(), *animationState, WTF::move(*transformState));

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    if (m_environmentMapKind == EnvironmentMapKind::None)
        modelPlayer->disableEnvironmentMap();
    if (RefPtr environmentMapData = std::exchange(m_environmentMapData, nullptr))
        modelPlayer->setEnvironmentMap(environmentMapData.releaseNonNull(), m_environmentMapURL);
    else if (!m_environmentMapURL.isEmpty())
        environmentMapRequestResource();
#endif
}

void HTMLModelElement::startLoadModelTimer()
{
    if (m_loadModelTimer)
        return;

    Ref document = this->document();
    Seconds delay = document->page() && document->page()->shouldDisableModelLoadDelaysForTesting() ? 0_s : reloadModelDelay;
    m_loadModelTimer = protect(document->eventLoop())->scheduleTask(delay, TaskSource::ModelElement, [weakThis = WeakPtr { *this }] {
        if (RefPtr protectedThis = weakThis)
            protectedThis->loadModelTimerFired();
    });
}

void HTMLModelElement::loadModelTimerFired()
{
    m_loadModelTimer = nullptr;

    if (!isVisible())
        return;

    RELEASE_LOG(ModelElement, "%p - HTMLModelElement: Timer fired for loading model", this);

    if (isModelDeferred()) {
        sourceRequestResource();
        return;
    }

    reloadModelPlayer();
}

void HTMLModelElement::paintCurrentFrameInContext(GraphicsContext& context, const FloatRect& destinationRect)
{
    if (destinationRect.isEmpty() || context.paintingDisabled())
        return;

    RefPtr modelPlayer { m_modelPlayer };
    if (!modelPlayer)
        return;

    if (RefPtr imageBuffer { modelPlayer->snapshotCurrentFrame(destinationRect.size().scaled(protect(document())->deviceScaleFactor()), context.colorSpace()) })
        context.drawImageBuffer(*imageBuffer, destinationRect);
}

void HTMLModelElement::configureGraphicsLayer(GraphicsLayer& graphicsLayer, Color backgroundColor)
{
    RefPtr modelPlayer = m_modelPlayer;
    if (!modelPlayer)
        return;

    modelPlayer->configureGraphicsLayer(graphicsLayer, {
        .model = model(),
        .contentSize = contentSize(),
        .contentOrigin = { },
        .backgroundColor = backgroundColor,
        .isInteractive = isInteractive(),
#if ENABLE(MODEL_ELEMENT_PORTAL)
        .hasPortal = hasPortal(),
#endif
#if ENABLE(MODEL_ELEMENT_IMMERSIVE) || ENABLE(CONNECTED_VOLUMETRIC_SCENE)
        .presentationMode = m_presentationMode,
#endif
    });
}

#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)

const DOMMatrixReadOnly& HTMLModelElement::entityTransform() const
{
    return m_entityTransform.get();
}

ExceptionOr<void> HTMLModelElement::setEntityTransform(const DOMMatrixReadOnly& transform)
{
#if ENABLE(SPATIAL_PORTAL)
    bool insidePortal = isInsidePortal();
#else
    constexpr bool insidePortal = false;
#endif

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    if (!insidePortal && canSetEntityTransform())
        return Exception { ExceptionCode::InvalidStateError, "Transform is read-only unless StageMode is set to 'none'"_s };
#endif

#if ENABLE(SPATIAL_PORTAL)
    if (insidePortal) {
        Ref document = this->document();
        document->updateStyleIfNeeded();

        CheckedPtr style = computedStyle();
        if (style && Style::TransformResolver::hasTransformRelatedProperty(*style))
            return Exception { ExceptionCode::InvalidStateError, "Transform is read-only while a CSS transform applies to a model inside a spatial portal"_s };
    }
#endif

    RefPtr player = effectiveModelPlayer();
    if (!player) {
#if ENABLE(SPATIAL_PORTAL)
        if (!insidePortal)
#endif
            ASSERT_NOT_REACHED();
        return Exception { ExceptionCode::UnknownError };
    }

    TransformationMatrix matrix = transform.transformationMatrix();

    if (!player->supportsTransform(matrix))
        return Exception { ExceptionCode::NotSupportedError };

    m_entityTransform = DOMMatrixReadOnly::create(matrix, DOMMatrixReadOnly::Is2D::No);
    player->setEntityTransform(nodeIdentifier(), matrix);

    return { };
}

#endif

#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)

const DOMPointReadOnly& HTMLModelElement::boundingBoxCenter() const
{
    return m_boundingBoxCenter;
}

const DOMPointReadOnly& HTMLModelElement::boundingBoxExtents() const
{
    return m_boundingBoxExtents;
}

#endif

#if ENABLE(MODEL_ELEMENT_STAGE_MODE_INTERACTION)

void HTMLModelElement::tryAnimateModelToFitPortal(bool handledDrag, CompletionHandler<void(bool)>&& completionHandler)
{
    if (hasPortal() && m_modelPlayer)
        return m_modelPlayer->animateModelToFitPortal(WTF::move(completionHandler));

    completionHandler(handledDrag);
}

#endif

// MARK: - Interaction support.

bool HTMLModelElement::isInteractive() const
{
#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    return canSetEntityTransform();
#else
    return hasAttributeWithoutSynchronization(HTMLNames::interactiveAttr);
#endif
}

void HTMLModelElement::attributeChanged(const QualifiedName& name, const AtomString& oldValue, const AtomString& newValue, AttributeModificationReason attributeModificationReason)
{
    if (name == srcAttr)
        sourcesChanged();
    else if (name == interactiveAttr) {
        if (auto* modelPlayer = m_modelPlayer.get())
            modelPlayer->setInteractionEnabled(isInteractive());
    }
#if ENABLE(MODEL_ELEMENT_ANIMATIONS_CONTROL)
    else if (name == autoplayAttr) {
        // FIXME: Tested here because Swift's updateAutoplay and updateLoop cost an out-of-line call and a retain of this even with no player.
        if (effectiveModelPlayer())
            updateAutoplay();
    } else if (name == loopAttr) {
        if (effectiveModelPlayer())
            updateLoop();
    }
#endif
#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    else if (name == environmentmapAttr)
        updateEnvironmentMap();
#endif
#if ENABLE(MODEL_ELEMENT_STAGE_MODE)
    else if (name == stagemodeAttr)
        updateStageMode();
#endif
#if ENABLE(MODEL_ELEMENT_PORTAL)
    else if (document().settings().modelNoPortalAttributeEnabled() && name == noportalAttr)
        updateHasPortal();
#endif
    else
        HTMLElement::attributeChanged(name, oldValue, newValue, attributeModificationReason);
}

void HTMLModelElement::defaultEventHandler(Event& event)
{
    HTMLElement::defaultEventHandler(event);

#if USE(SYSTEM_PREVIEW)
    // Swallow synthesized click events on the model body inside an <a rel="ar"> so they don't
    // bubble to the anchor and trigger AR Quick Look. Taps that land on the badge sub-rect ARE
    // allowed to reach the anchor (that's how AR is launched). We only intercept click here —
    // not touchstart/mousedown — so the visionOS gesture system still sees the initial touch
    // events and can drive stagemode="orbit" interaction. This must run BEFORE the
    // supportsMouseInteraction early-return below, because on visionOS ModelProcessModelPlayer
    // inherits supportsMouseInteraction() = false, which would otherwise skip all consumption.
    if (event.type() == eventNames().clickEvent) {
        if (RefPtr anchor = dynamicDowncast<HTMLAnchorElement>(parentElement()); anchor && anchor->isSystemPreviewLink()) {
            FloatPoint localPoint;
            if (auto* mouseEvent = dynamicDowncast<MouseEvent>(&event))
                localPoint = FloatPoint(mouseEvent->offsetX(), mouseEvent->offsetY());
            if (!isPointInSystemPreviewBadge(localPoint)) {
                event.preventDefault();
                event.setDefaultHandled();
                event.stopPropagation();
            }
        }
    }
#endif

    RefPtr modelPlayer = m_modelPlayer;
    if (!modelPlayer || !modelPlayer->supportsMouseInteraction())
        return;

    auto phase = m_interactionGesture.handleEvent(*this, *modelPlayer, event, [&](FloatPoint location) {
#if USE(SYSTEM_PREVIEW)
        if (isPointInSystemPreviewBadge(location))
            return false;
#else
        UNUSED_PARAM(location);
#endif
        return isInteractive();
    });

    if (phase == PortalInteractionGesture::Phase::Began)
        logInteractionDiagnostic();
}

#if USE(SYSTEM_PREVIEW)
bool HTMLModelElement::isPointInSystemPreviewBadge(const FloatPoint& localPoint) const
{
    if (!document().settings().systemPreviewEnabled())
        return false;

    RefPtr anchor = dynamicDowncast<HTMLAnchorElement>(parentElement());
    if (!anchor || !anchor->isSystemPreviewLink())
        return false;

    CheckedPtr renderModel = dynamicDowncast<RenderModel>(renderer());
    if (!renderModel)
        return false;

    using BadgeMetrics = ARKitBadgeSystemImage::BadgeMetrics;
    float width = renderModel->paddingBoxWidth();
    float height = renderModel->paddingBoxHeight();

    bool useSmallBadge = width < BadgeMetrics::minimumSizeForLarge || height < BadgeMetrics::minimumSizeForLarge;
    float badgeDimension = useSmallBadge ? BadgeMetrics::smallDimension : BadgeMetrics::largeDimension;
    float badgeOffset = useSmallBadge ? BadgeMetrics::smallOffset : BadgeMetrics::largeOffset;

    float minimumDimension = badgeDimension + 2 * badgeOffset;
    if (width < minimumDimension || height < minimumDimension)
        return false;

    FloatRect badgeRect { width - badgeDimension - badgeOffset, badgeOffset, badgeDimension, badgeDimension };
    return badgeRect.contains(localPoint);
}
#endif

void HTMLModelElement::logInteractionDiagnostic()
{
    RefPtr page = document().page();
    if (!page)
        return;

    // Models may be converted at runtime so we classify analytics based on the original resource MIME type
    // We log model type for analytics as:
    // Unknown = 0
    int64_t modelType = 0;
    // USD = 1
    if (MIMETypeRegistry::isUSDMIMEType(m_originalMIMEType))
        modelType = 1;
    // GLTF = 2
    else if (MIMETypeRegistry::isGLTFMIMEType(m_originalMIMEType))
        modelType = 2;

    DiagnosticLoggingClient::ValueDictionary dictionary;
    dictionary.set("type"_s, modelType);
    protect(page->diagnosticLoggingClient())->logDiagnosticMessageWithValueDictionary("ModelElementInteraction"_s, "Safari"_s, dictionary, ShouldSample::No);
}

std::optional<PlatformLayerIdentifier> HTMLModelElement::layerID() const
{
    auto graphicsLayer = this->graphicsLayer();
    if (!graphicsLayer)
        return std::nullopt;

    return graphicsLayer->primaryLayerID();
}

// MARK: - Animations support.

#if ENABLE(MODEL_ELEMENT_ANIMATIONS_CONTROL)

bool HTMLModelElement::autoplay() const
{
    return hasAttributeWithoutSynchronization(HTMLNames::autoplayAttr);
}

bool HTMLModelElement::loop() const
{
    return hasAttributeWithoutSynchronization(HTMLNames::loopAttr);
}

#endif

#if ENABLE(MODEL_ELEMENT_STAGE_MODE)

WebCore::StageModeOperation HTMLModelElement::stageMode() const
{
#if ENABLE(SPATIAL_PORTAL)
    if (isInsidePortal())
        return WebCore::StageModeOperation::None;
#endif

    String attr = attributeWithoutSynchronization(HTMLNames::stagemodeAttr);
    if (equalLettersIgnoringASCIICase(attr, "orbit"_s))
        return WebCore::StageModeOperation::Orbit;

    return WebCore::StageModeOperation::None;
}

void HTMLModelElement::updateStageMode()
{
    auto mode = stageMode();
    if (m_modelPlayer)
        m_modelPlayer->setStageMode(mode);

#if ENABLE(TOUCH_EVENTS)
    if (!m_eventListener)
        lazyInitialize(m_eventListener, HTMLModelElementEventListener::create());

    if (mode == WebCore::StageModeOperation::Orbit) {
        addEventListener(eventNames().touchstartEvent, *m_eventListener, { });
        addEventListener(eventNames().touchmoveEvent, *m_eventListener, { });
        addEventListener(eventNames().touchendEvent, *m_eventListener, { });
    } else {
        removeEventListener(eventNames().touchstartEvent, *m_eventListener, { });
        removeEventListener(eventNames().touchmoveEvent, *m_eventListener, { });
        removeEventListener(eventNames().touchendEvent, *m_eventListener, { });
    }

#endif
}

#endif

#if ENABLE(MODEL_ELEMENT_PORTAL)

bool HTMLModelElement::hasPortal() const
{
    return !(document().settings().modelNoPortalAttributeEnabled() && hasAttributeWithoutSynchronization(HTMLNames::noportalAttr));
}

#endif

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)

const URL& HTMLModelElement::environmentMap() const
{
    return m_environmentMapURL;
}

static EnvironmentMapKind environmentMapKindForURL(const URL& url)
{
    return url.isEmpty() ? EnvironmentMapKind::Default : EnvironmentMapKind::Custom;
}

void HTMLModelElement::updateEnvironmentMap()
{
#if ENABLE(SPATIAL_PORTAL)
    if (isInsidePortal()) {
        setEffectiveEnvironmentMap(EnvironmentMapKind::Default, URL { });
        return;
    }

    if (document().settings().spatialPortalEnabled()) {
        if (CheckedPtr style = existingComputedStyle()) {
            auto& environmentMap = style->environmentMap();
            if (environmentMap.isNone()) {
                setEffectiveEnvironmentMap(EnvironmentMapKind::None, URL { });
                return;
            }
            if (!environmentMap.isAuto()) {
                auto resolvedURL = resolvedEnvironmentMapURL(*this, environmentMap).value_or(URL { });
                setEffectiveEnvironmentMap(environmentMapKindForURL(resolvedURL), resolvedURL);
                return;
            }
        }
    }
#endif

    auto attributeURL = selectEnvironmentMapURL();
    setEffectiveEnvironmentMap(environmentMapKindForURL(attributeURL), attributeURL);
}

#if ENABLE(SPATIAL_PORTAL)

void HTMLModelElement::environmentMapStyleDidChange()
{
    queueTaskKeepingObjectAlive(*this, TaskSource::ModelElement, [](auto& element) {
        element.updateEnvironmentMap();
    });
}

#endif

URL HTMLModelElement::selectEnvironmentMapURL() const
{
    if (!document().hasBrowsingContext())
        return { };

    if (hasAttributeWithoutSynchronization(environmentmapAttr)) {
        const auto& attr = attributeWithoutSynchronization(environmentmapAttr).string().trim(isASCIIWhitespace);
        if (StringView(attr).containsOnly<isASCIIWhitespace<char16_t>>())
            return { };
        return getURLAttribute(environmentmapAttr);
    }

    return { };
}

void HTMLModelElement::environmentMapRequestResource()
{
    if (!m_environmentMapLoader)
        lazyInitialize(m_environmentMapLoader, EnvironmentMapLoader::create());

    RefPtr loader = m_environmentMapLoader;
    loader->load(*this, m_environmentMapURL, [weakThis = WeakPtr { *this }, url = m_environmentMapURL](RefPtr<SharedBuffer>&& data) {
        if (RefPtr element = weakThis.get())
            element->environmentMapDidLoad(url, WTF::move(data));
    });
}

void HTMLModelElement::environmentMapDidLoad(const URL& url, RefPtr<SharedBuffer>&& data)
{
    if (m_environmentMapURL != url)
        return;

    if (!data) {
        environmentMapResetAndReject(ExceptionCode::NetworkError);
        m_environmentMapFailed = true;

        if (RefPtr modelPlayer = m_modelPlayer)
            modelPlayer->enableSystemEnvironmentMap();
        return;
    }

    if (RefPtr modelPlayer = m_modelPlayer) {
        m_environmentMapDataMemoryCost.store(data->size(), std::memory_order_relaxed);
        modelPlayer->setEnvironmentMap(data.releaseNonNull(), m_environmentMapURL);
        return;
    }

    m_environmentMapData = WTF::move(data);
}

#endif

bool HTMLModelElement::shouldDeferLoading() const
{
    RefPtr frame = document().frame();
    if (!frame)
        return false;

    if (!protect(frame->script())->canExecuteScripts(ReasonForCallingCanExecuteScripts::NotAboutToExecuteScript))
        return false;

    return !isVisible() && isModelDeferred() && !document().page()->shouldDisableModelLoadDelaysForTesting();
}

static String modelMIMEType(const SharedBuffer& data, const String& contentType)
{
    auto mimeType = MIMESniffer::getModelMIMETypeFromContent(data.span());
    return mimeType.isNull() ? contentType : mimeType;
}

void HTMLModelElement::modelResourceFinished()
{
    auto invalidateResourceHandleAndUpdateRenderer = [&] {
        protect(m_resource)->removeClient(*this);
        m_resource = nullptr;

        if (CheckedPtr renderer = this->renderer())
            renderer->updateFromElement();
    };

    RefPtr resource = m_resource;

    auto failLoading = [&](ExceptionCode code, ASCIILiteral message) {
        m_data.reset();

        ActiveDOMObject::queueTaskToDispatchEvent(*this, TaskSource::DOMManipulation, Event::create(eventNames().errorEvent, Event::CanBubble::No, Event::IsCancelable::No));
        invalidateResourceHandleAndUpdateRenderer();

        if (!m_readyPromise->isFulfilled())
            m_readyPromise->reject(Exception { code });

        triggerModelPlayerCreationCallbacksIfNeeded(Exception { code, message });
    };

    int status = resource->response().httpStatusCode();
    if (resource->loadFailedOrCanceled() || (status && !isHttpOkStatus(status))) {
        failLoading(ExceptionCode::NetworkError, "The model resource failed to load"_s);
        return;
    }

    Ref data = m_data.takeBufferAsContiguous();
    auto mimeType = modelMIMEType(data, resource->mimeType());
    if (MIMETypeRegistry::isSTLMIMEType(mimeType) && !document().settings().modelElementSTLEnabled()) {
        failLoading(ExceptionCode::NotSupportedError, "STL models are not supported"_s);
        return;
    }

    m_dataComplete = true;
    m_dataMemoryCost.store(data->size(), std::memory_order_relaxed);
    m_originalMIMEType = resource->mimeType();
    m_model = Model::create(WTF::move(data), WTF::move(mimeType), resource->url());

    ActiveDOMObject::queueTaskToDispatchEvent(*this, TaskSource::DOMManipulation, Event::create(eventNames().loadEvent, Event::CanBubble::No, Event::IsCancelable::No));

    invalidateResourceHandleAndUpdateRenderer();

    modelDidChange();
}

#if ENABLE(MODEL_ELEMENT_IMMERSIVE)

bool HTMLModelElement::isImmersiveEnabled() const
{
    return document().settings().modelElementImmersiveEnabled();
}

void HTMLModelElement::requestImmersive(DOMPromiseDeferred<void>&& promise)
{
    protect(document().immersive())->requestImmersive(this, [promise = WTF::move(promise)](ExceptionOr<void> result) mutable {
        if (result.hasException()) {
            promise.reject(result.releaseException());
            return;
        }
        promise.resolve();
    });
}

void HTMLModelElement::prepareImmersivePresentation(CompletionHandler<void(ExceptionOr<void>)>&& completion)
{
#if ENABLE(CONNECTED_VOLUMETRIC_SCENE)
    if (m_presentationMode == ModelPresentationMode::Volumetric) {
        completion(Exception { ExceptionCode::InvalidStateError, "Model is presented in a volumetric scene"_s });
        return;
    }
#endif

    setPresentationMode(ModelPresentationMode::Immersive);
    ensureModelPlayer([weakThis = WeakPtr { *this }, completion = WTF::move(completion)](auto result) mutable {
        RefPtr protectedThis { weakThis };
        if (!protectedThis)
            return completion(Exception { ExceptionCode::AbortError });

        if (result.hasException()) {
            protectedThis->setPresentationMode(ModelPresentationMode::Inline);
            completion(result.releaseException());
            return;
        }

        RefPtr modelPlayer = result.releaseReturnValue();
        if (!modelPlayer) {
            protectedThis->setPresentationMode(ModelPresentationMode::Inline);
            completion(Exception { ExceptionCode::AbortError });
            return;
        }

        modelPlayer->ensureImmersivePresentation([weakThis, completion = WTF::move(completion)](auto contextID) mutable {
            RefPtr protectedThis { weakThis };
            if (!protectedThis)
                return completion(Exception { ExceptionCode::AbortError });

            if (!contextID.has_value()) {
                protectedThis->setPresentationMode(ModelPresentationMode::Inline);
                completion(Exception { ExceptionCode::TypeError, "Failed to decode model"_s });
                return;
            }

            protectedThis->m_immersiveContextID = contextID.value();
            completion({ });
        });
    });
}

void HTMLModelElement::exitImmersivePresentation(CompletionHandler<void()>&& completion)
{
    m_immersiveContextID = std::nullopt;

    RefPtr modelPlayer = m_modelPlayer;
    if (!modelPlayer) {
        setPresentationMode(ModelPresentationMode::Inline);
        completion();
        return;
    }

    auto generation = m_immersiveDetachGeneration;
    modelPlayer->exitImmersivePresentation([weakThis = WeakPtr { *this }, generation, completion = WTF::move(completion)] mutable {
        RefPtr protectedThis { weakThis };
        if (!protectedThis)
            return completion();

        // Only reset if no new request has re-armed the flag since this exit started.
        if (protectedThis->m_immersiveDetachGeneration == generation)
            protectedThis->setPresentationMode(ModelPresentationMode::Inline);
        completion();
    });
}

void HTMLModelElement::ensureModelPlayer(CompletionHandler<void(ExceptionOr<RefPtr<ModelPlayer>>)>&& completion)
{
    RefPtr modelPlayer = m_modelPlayer;
    if (modelPlayer && modelPlayer->isPlaceholder()) {
        reloadModelPlayer();
        modelPlayer = m_modelPlayer;
    }

    if (modelPlayer && !modelPlayer->isPlaceholder())
        return completion(protect(modelPlayer));

    RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement: Model Player creation request: STARTED", this);
    m_modelPlayerCreationCallbacks.append(WTF::move(completion));
    sourceRequestResource();
}

#endif

void HTMLModelElement::triggerModelPlayerCreationCallbacksIfNeeded(ExceptionOr<RefPtr<ModelPlayer>>&& result)
{
#if ENABLE(MODEL_ELEMENT_IMMERSIVE)
    if (m_modelPlayerCreationCallbacks.isEmpty())
        return;

    if (result.hasException())
        RELEASE_LOG_ERROR(ModelElement, "%p - HTMLModelElement: Model Player creation request: FAILED with error: %s", this, makeUTF8CString(result.exception().message()));
    else
        RELEASE_LOG_INFO(ModelElement, "%p - HTMLModelElement: Model Player creation request: SUCCEEDED", this);

    for (auto& callback : std::exchange(m_modelPlayerCreationCallbacks, { }))
        callback(result);
#else
    UNUSED_PARAM(result);
#endif
}

void HTMLModelElement::stop()
{
    RELEASE_LOG(ModelElement, "%p - HTMLModelElement::stop()", this);

    LazyLoadElementObserver::unobserve(*this, protect(document()));

    m_loadModelTimer = nullptr;

#if ENABLE(SPATIAL_PORTAL)
    if (CheckedPtr controller = m_lastRegisteredPortalController.get())
        controller->unregisterChildModel(*this);
    m_lastRegisteredPortalController = nullptr;
#endif

#if ENABLE(CONNECTED_VOLUMETRIC_SCENE)
    // Nothing else closes the volume once the element driving it is gone.
    ElementVolumetricScene::exitVolumetricScene(*this);
#endif

    // Once an active DOM object has been stopped it cannot be restarted,
    // so we can delete the model player now.
    deletePendingModelPlayer();
    deleteModelPlayer();
}

LayoutSize HTMLModelElement::contentSize() const
{
    if (CheckedPtr model = dynamicDowncast<RenderModel>(renderer()))
        return model->replacedContentRect().size();

    return LayoutSize();
}

void HTMLModelElement::collectPresentationalHintsForAttribute(const QualifiedName& name, const AtomString& value, MutableStyleProperties& style)
{
    if (name == widthAttr) {
        addHTMLLengthToStyle(style, CSSPropertyID::Width, value);
        applyAspectRatioFromWidthAndHeightAttributesToStyle(value, attributeWithoutSynchronization(heightAttr), style);
    } else if (name == heightAttr) {
        addHTMLLengthToStyle(style, CSSPropertyID::Height, value);
        applyAspectRatioFromWidthAndHeightAttributesToStyle(attributeWithoutSynchronization(widthAttr), value, style);
    } else
        HTMLElement::collectPresentationalHintsForAttribute(name, value, style);
}

bool HTMLModelElement::hasPresentationalHintsForAttribute(const QualifiedName& name) const
{
    if (name == widthAttr || name == heightAttr)
        return true;
    return HTMLElement::hasPresentationalHintsForAttribute(name);
}

bool HTMLModelElement::isURLAttribute(const Attribute& attribute) const
{
    return attribute.name() == srcAttr
#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
        || attribute.name() == environmentmapAttr
#endif
        || HTMLElement::isURLAttribute(attribute);
}

Node::NeedsPostConnectionSteps HTMLModelElement::insertionSteps(InsertionType insertionType, ContainerNode& parentOfInsertedTree)
{
    auto insertResult = HTMLElement::insertionSteps(insertionType, parentOfInsertedTree);

    if (insertionType.connectedToDocument) {
        Ref document = this->document();
        document->registerForVisibilityStateChangedCallbacks(*this);
        if (RefPtr page = document->page()) {
            m_modelPlayerProvider = page->modelPlayerProvider();
            LazyLoadElementObserver::observe(*this);
        }
#if ENABLE(SPATIAL_PORTAL)
        updateSpatialPortalController();
        if (isInsidePortal()) {
            queueTaskKeepingObjectAlive(*this, TaskSource::DOMManipulation, [](auto& element) {
                if (CheckedPtr controller = element.findPortalController())
                    controller->childModelDidChange(element);
            });
        }
#endif
    }

    return insertResult;
}

void HTMLModelElement::removingSteps(RemovalType removalType, ContainerNode& oldParentOfRemovedTree)
{
    HTMLElement::removingSteps(removalType, oldParentOfRemovedTree);

    if (removalType.disconnectedFromDocument) {
        Ref document = this->document();
        document->unregisterForVisibilityStateChangedCallbacks(*this);
        LazyLoadElementObserver::unobserve(*this, document);

        m_loadModelTimer = nullptr;

#if ENABLE(CONNECTED_VOLUMETRIC_SCENE)
        ElementVolumetricScene::exitVolumetricScene(*this);
#endif

        deletePendingModelPlayer();
        deleteModelPlayer();

#if ENABLE(SPATIAL_PORTAL)
        if (CheckedPtr controller = m_lastRegisteredPortalController.get())
            controller->unregisterChildModel(*this);
        m_lastRegisteredPortalController = nullptr;
#endif
    }
}

void HTMLModelElement::reportExtraMemoryCost()
{
    const size_t currentCost = memoryCost();
    if (m_reportedDataMemoryCost < currentCost) {
        RefPtr context = Node::scriptExecutionContext();
        if (!context)
            return;
        JSC::VM& vm = context->vm();
        JSC::JSLockHolder lock(vm);
        ASSERT_WITH_MESSAGE(vm.currentThreadIsHoldingAPILock(), "Extra memory reporting expects to happen from one thread");
        vm.heap.reportExtraMemoryAllocated(nullptr, currentCost - m_reportedDataMemoryCost);
        m_reportedDataMemoryCost = currentCost;
    }
}

size_t HTMLModelElement::memoryCost() const
{
    // May be called from GC threads.
    auto cost = m_dataMemoryCost.load(std::memory_order_relaxed);
#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)
    cost += m_environmentMapDataMemoryCost.load(std::memory_order_relaxed);
#endif
    return cost;
}

#if ENABLE(RESOURCE_USAGE)

size_t HTMLModelElement::externalMemoryCost() const
{
    // For the purposes of Web Inspector, external memory means memory reported as
    // 1) being traceable from JS objects, i.e. GC owned memory
    // 2) not allocated from "Page" category, e.g. from bmalloc.
    return memoryCost();
}

#endif

void HTMLModelElement::sourceRequestResource()
{
    if (m_sourceURL.isEmpty())
        return triggerModelPlayerCreationCallbacksIfNeeded(Exception { ExceptionCode::AbortError, "The source URL is empty"_s });

    auto request = createResourceRequest(m_sourceURL, FetchOptions::Destination::Model);
    auto resource = protect(protect(document())->cachedResourceLoader())->requestModelResource(WTF::move(request));
    if (!resource.has_value()) {
        ActiveDOMObject::queueTaskToDispatchEvent(*this, TaskSource::DOMManipulation, Event::create(eventNames().errorEvent, Event::CanBubble::No, Event::IsCancelable::No));
        if (!m_readyPromise->isFulfilled())
            m_readyPromise->reject(Exception { ExceptionCode::NetworkError });

        triggerModelPlayerCreationCallbacksIfNeeded(Exception { ExceptionCode::NetworkError, "The model resource cannot be created"_s });
        return;
    }

    m_data.empty();

    m_resource = resource.value();
    protect(m_resource)->addClient(*this);
}

#if ENABLE(MODEL_PROCESS)
void HTMLModelElement::sceneGraphAsTextForTesting(const ModelSceneGraphAsTextOptions& options, CompletionHandler<void(String&&)>&& completionHandler) const
{
    RefPtr modelPlayer = m_modelPlayer;
    if (modelPlayer) {
        modelPlayer->sceneGraphAsTextForTesting(std::nullopt, { { nodeIdentifier(), dumpLabelForTesting(1) } }, options, WTF::move(completionHandler));
        return;
    }

#if ENABLE(SPATIAL_PORTAL)
    CheckedPtr controller = m_lastRegisteredPortalController;
    if (controller) {
        controller->sceneGraphAsTextForTesting(nodeIdentifier(), options, WTF::move(completionHandler));
        return;
    }
#endif

    completionHandler({ });
}

String HTMLModelElement::dumpLabelForTesting(unsigned treeOrderPosition) const
{
    auto& id = getIdAttribute();
    if (!id.isEmpty())
        return makeString('#', id);
    return makeString(localName(), '[', treeOrderPosition, ']');
}
#endif

#if HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)
std::optional<double> HTMLModelElement::getEffectiveDynamicRangeLimitValue() const
{
    if (RefPtr modelPlayer = m_modelPlayer)
        return modelPlayer->getEffectiveDynamicRangeLimitValue();

    return std::nullopt;
}
#endif // HAVE(SUPPORT_HDR_DISPLAY) && ENABLE(PIXEL_FORMAT_RGBA16F)

void HTMLModelElement::rejectReadyPromiseIfPending(ExceptionCode code)
{
    if (!m_readyPromise->isFulfilled())
        m_readyPromise->reject(Exception { code });
}

void HTMLModelElement::resolveReadyPromiseIfPending()
{
    if (!m_readyPromise->isFulfilled())
        m_readyPromise->resolve(*this);
}

void HTMLModelElement::resetReadyPromise()
{
    m_readyPromise = makeUniqueRef<ReadyPromise>(*this, &HTMLModelElement::readyPromiseResolve);
}

void HTMLModelElement::queueErrorEvent()
{
    ActiveDOMObject::queueTaskToDispatchEvent(*this, TaskSource::DOMManipulation, Event::create(eventNames().errorEvent, Event::CanBubble::No, Event::IsCancelable::No));
}

void HTMLModelElement::setDataMemoryCost(size_t cost)
{
    m_dataMemoryCost.store(cost, std::memory_order_relaxed);
}

void HTMLModelElement::detachResourceClient()
{
    if (RefPtr resource = std::exchange(m_resource, nullptr))
        resource->removeClient(*this);
}

void HTMLModelElement::failModelPlayerCreationCallbacks(ExceptionCode code, String message)
{
    triggerModelPlayerCreationCallbacksIfNeeded(Exception { code, WTF::move(message) });
}

void HTMLModelElement::succeedModelPlayerCreationCallbacks(RefPtr<ModelPlayer> modelPlayer)
{
    triggerModelPlayerCreationCallbacksIfNeeded(WTF::move(modelPlayer));
}

void HTMLModelElement::resolveCameraPromise(CameraPromiseArgument promise, const HTMLModelElementCamera& camera)
{
    promise.take().resolve(camera);
}

void HTMLModelElement::rejectCameraPromise(CameraPromiseArgument promise, ExceptionCode code)
{
    promise.take().reject(code);
}

void HTMLModelElement::rejectVoidPromise(VoidPromiseArgument promise, ExceptionCode code)
{
    promise.take().reject(code);
}

#if ENABLE(MODEL_ELEMENT_ENVIRONMENT_MAP)

bool HTMLModelElement::environmentMapReadyIsFulfilled() const
{
    return m_environmentMapReadyPromise->isFulfilled();
}

void HTMLModelElement::resolveEnvironmentMapPromiseIfPending()
{
    if (!m_environmentMapReadyPromise->isFulfilled())
        m_environmentMapReadyPromise->resolve();
}

void HTMLModelElement::rejectEnvironmentMapPromiseIfPending(ExceptionCode code)
{
    if (!m_environmentMapReadyPromise->isFulfilled())
        m_environmentMapReadyPromise->reject(Exception { code });
}

void HTMLModelElement::resetEnvironmentMapPromise()
{
    m_environmentMapReadyPromise = makeUniqueRef<EnvironmentMapPromise>();
}

void HTMLModelElement::setEnvironmentMapDataMemoryCost(size_t cost)
{
    m_environmentMapDataMemoryCost.store(cost, std::memory_order_relaxed);
}

#endif

#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM) || ENABLE(MODEL_ELEMENT_BOUNDING_BOX)
void HTMLModelElement::resetEntityTransformAndBoundingBox()
{
#if ENABLE(MODEL_ELEMENT_ENTITY_TRANSFORM)
    m_entityTransform = DOMMatrixReadOnly::create(TransformationMatrix::identity, DOMMatrixReadOnly::Is2D::No);
#endif
#if ENABLE(MODEL_ELEMENT_BOUNDING_BOX)
    m_boundingBoxCenter = DOMPointReadOnly::create({ });
    m_boundingBoxExtents = DOMPointReadOnly::create({ });
#endif
}
#endif

} // namespace WebCore

#endif // ENABLE(MODEL_ELEMENT)
