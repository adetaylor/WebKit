// Copyright (C) 2020-2025 Apple Inc. All rights reserved.
// Copyright (C) 2025 Samuel Weinig <sam@webkit.org>
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private

extension WebCore.HTMLModelElement {
    // FIXME: Read through the handle's get() because the handle's truthiness does not import.
    private var hasResource: Bool {
        m_resource.get() != nil
    }

    // FIXME: Assigned through the default constructor because the handle's nullptr assignment does not import.
    private func cancelLoadModelTimer() {
        m_loadModelTimer = .init()
    }

    // MARK: ActiveDOMObject

    @cxx
    @implementation
    func virtualHasPendingActivity() -> Bool {
        // We need to ensure the JS wrapper is kept alive if a load is in progress and we may yet dispatch
        // "load" or "error" events, ie. as long as we have a resource, meaning we are in the process of loading.
        #if ENABLE_GPU_PROCESS_MODEL
        // Also keep alive while a pending model player is loading: the network resource may have completed
        // but the player can still resolve or reject the ready promise / fire its first frame.
        return hasResource || m_pendingModelPlayer.get() != nil
        #else
        return hasResource
        #endif
    }

    // MARK: Source URL

    @cxx
    @implementation
    func sourcesChanged() {
        setSourceURL(selectModelSource())
    }

    @cxx
    @implementation
    func setSourceURL(_ url: WTF.URL) {
        if isSourceURL(url) {
            return
        }

        let rendersFallbackContentBefore = rendersFallbackContent()
        resetSourceData(url)

        detachResourceClient()

        #if ENABLE_GPU_PROCESS_MODEL
        deletePendingModelPlayer()
        if url.isEmpty() {
            deleteModelPlayer()
        }
        #else
        deleteModelPlayer()
        #endif

        // FIXME: Move to ENABLE_MODEL_ELEMENT_ENTITY_TRANSFORM and ENABLE_MODEL_ELEMENT_BOUNDING_BOX when
        // generate-platform-args passes expressions.
        #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
        resetEntityTransformAndBoundingBox()
        #endif

        rejectReadyPromiseIfPending(.AbortError)
        failModelPlayerCreationCallbacks(.AbortError, WTF.String("The model URL was updated"))
        resetReadyPromise()
        clearShouldCreateModelPlayerUponRendererAttachment()

        if rendersFallbackContent() != rendersFallbackContentBefore {
            invalidateStyleAndRenderersForSubtree()
        }

        #if ENABLE_SPATIAL_PORTAL
        if let controller = findPortalController() {
            controller.childModelDidChange(self)
        }
        #endif

        if url.isEmpty() {
            queueErrorEvent()
            reportExtraMemoryCost()
            return
        }

        if shouldDeferLoading() {
            return
        }

        sourceRequestResource()
    }

    // MARK: Visibility

    private func notifyVisibilityChanged() {
        #if ENABLE_CONNECTED_VOLUMETRIC_SCENE
        WebCore.ElementVolumetricScene.documentVisibilityDidChange(self)
        #endif

        updatePlayerVisibility()
    }

    @cxx
    @implementation
    func visibilityStateChanged() {
        notifyVisibilityChanged()
    }

    @cxx
    @implementation
    func updatePlayerVisibility() {
        #if ENABLE_SPATIAL_PORTAL
        if let controller = m_lastRegisteredPortalController.get() {
            controller.childVisibilityStateChanged(self)

            if !self.isVisible() {
                cancelLoadModelTimer()
                return
            }

            if isModelDeferred() {
                startLoadModelTimer()
            }
            return
        }
        #endif

        let modelPlayer = m_modelPlayer.get()
        modelPlayer?.visibilityStateDidChange()

        if !self.isVisible() {
            cancelLoadModelTimer()
            return
        }

        if let modelPlayer, !modelPlayer.isPlaceholder() {
            return
        }

        startLoadModelTimer()
    }

    @cxx
    @implementation
    func isVisible() -> Bool {
        #if ENABLE_SPATIAL_PORTAL
        if let portal = findPortalAncestor() {
            if let controller = portal.spatialPortalController() {
                return controller.isPortalVisible()
            }
            return !document().hidden()
        }
        #endif

        let isVisibleInline = !document().hidden() && m_isIntersectingViewport
        #if ENABLE_MODEL_ELEMENT_IMMERSIVE || ENABLE_CONNECTED_VOLUMETRIC_SCENE
        return isVisibleInline || m_presentationMode != .Inline
        #else
        return isVisibleInline
        #endif
    }

    @cxx
    @implementation
    func lazyLoadIntersectionCallbackInvoked(_ isIntersecting: Bool) {
        if isIntersecting == m_isIntersectingViewport {
            return
        }

        m_isIntersectingViewport = isIntersecting

        notifyVisibilityChanged()
    }

    #if ENABLE_MODEL_ELEMENT_IMMERSIVE || ENABLE_CONNECTED_VOLUMETRIC_SCENE
    @cxx
    @implementation
    func setPresentationMode(_ mode: WebCore.ModelPresentationMode) {
        #if ENABLE_MODEL_ELEMENT_IMMERSIVE
        // Bumped before the early return below, and even when the mode is unchanged: exitImmersivePresentation()
        // leaves the mode Immersive until its completion runs, so a re-armed request has to invalidate an exit that
        // is already in flight.
        if mode == .Immersive {
            m_immersiveDetachGeneration += 1
        }
        #endif

        if m_presentationMode == mode {
            return
        }

        m_presentationMode = mode

        // Skips visibilityStateChanged() so that a mode change cannot itself start a volumetric scene exit.
        updatePlayerVisibility()

        // Re-running layer configuration is what moves the content between the page and its new host.
        invalidateStyleAndLayerComposition()
        renderer()?.updateFromElement()
    }
    #endif

    // MARK: Renderers

    @cxx
    @implementation
    func didAttachRenderers() {
        #if ENABLE_MODEL_PROCESS
        if let page = document().page() {
            page.incrementModelElementCount()
            m_didIncrementModelElementCount = true
        }
        #endif

        if !m_shouldCreateModelPlayerUponRendererAttachment {
            return
        }

        m_shouldCreateModelPlayerUponRendererAttachment = false
        createModelPlayer()
    }

    @cxx
    @implementation
    func willDetachRenderers() {
        #if ENABLE_MODEL_PROCESS
        if let page = document().page(), m_didIncrementModelElementCount {
            page.decrementModelElementCount()
        }
        m_didIncrementModelElementCount = false
        #endif
    }

    @cxx
    @implementation
    func sizeMayHaveChanged() {
        if let modelPlayer = m_modelPlayer.get() {
            modelPlayer.sizeDidChange(contentSize())
        } else {
            createModelPlayer()
        }
    }

    @cxx
    @implementation
    func modelContainerSizeIsEmpty() -> Bool {
        #if ENABLE_MODEL_ELEMENT_IMMERSIVE || ENABLE_CONNECTED_VOLUMETRIC_SCENE
        return contentSize().isEmpty() && m_presentationMode == .Inline
        #else
        return contentSize().isEmpty()
        #endif
    }

    // MARK: Accessibility

    #if ENABLE_MODEL_ELEMENT_ACCESSIBILITY
    @cxx
    @implementation
    func accessibilityChildren() -> WebCore.ModelPlayerAccessibilityChildren {
        guard let modelPlayer = m_modelPlayer.get() else {
            return .init()
        }
        return modelPlayer.accessibilityChildren()
    }
    #endif

    // MARK: Loading state

    @cxx
    @implementation
    func isModelDeferred() -> Bool {
        m_model.get() == nil && !hasResource
    }

    @cxx
    @implementation
    func hasLiveModelPlayer() -> Bool {
        #if ENABLE_SPATIAL_PORTAL
        if let controller = m_lastRegisteredPortalController.get() {
            return controller.childIsLoaded(nodeIdentifier())
        }
        #endif
        if let modelPlayer = m_modelPlayer.get() {
            return !modelPlayer.isPlaceholder()
        }
        return false
    }

    @cxx
    @implementation
    func isModelLoading() -> Bool {
        if !self.isVisible() {
            return false
        }

        if m_model.get() == nil {
            return hasResource
        }

        return !hasLiveModelPlayer()
    }

    @cxx
    @implementation
    func isModelLoaded() -> Bool {
        self.isVisible() && hasLiveModelPlayer()
    }

    @cxx
    @implementation
    func isModelUnloading() -> Bool {
        !self.isVisible() && hasLiveModelPlayer()
    }

    @cxx
    @implementation
    func isModelUnloaded() -> Bool {
        !self.isVisible() && m_model.get() != nil && !hasLiveModelPlayer()
    }

    /// Names the element's load state for tests.
    @cxx
    @implementation
    public func modelElementStateForTesting() -> WTF.String {
        if isModelDeferred() {
            return WTF.String("Deferred")
        }
        if isModelLoading() {
            return WTF.String("Loading")
        }
        if isModelLoaded() {
            return WTF.String("Loaded")
        }
        if isModelUnloading() {
            return WTF.String("Unloading")
        }
        if isModelUnloaded() {
            return WTF.String("Unloaded")
        }

        assertionFailure()
        return WTF.String("Unknown")
    }

    // MARK: Player creation

    @cxx
    @implementation
    func modelDidChange() {
        guard document().page() != nil else {
            rejectReadyPromiseIfPending(.AbortError)
            failModelPlayerCreationCallbacks(.AbortError, WTF.String("Model not associated with a page"))
            return
        }

        #if ENABLE_SPATIAL_PORTAL
        if isInsidePortal() {
            if let controller = findPortalController() {
                controller.childModelDidChange(self)
            }
            return
        }
        #endif

        #if ENABLE_MODEL_ELEMENT_IMMERSIVE || ENABLE_CONNECTED_VOLUMETRIC_SCENE
        let hasRenderer = renderer() != nil || m_presentationMode != .Inline
        #else
        let hasRenderer = renderer() != nil
        #endif
        if !hasRenderer {
            m_shouldCreateModelPlayerUponRendererAttachment = true
            failModelPlayerCreationCallbacks(.AbortError, WTF.String("Model cannot be rendered"))
            return
        }

        createModelPlayer()
    }

    @cxx
    @implementation
    func deletePendingModelPlayer() {
        #if ENABLE_GPU_PROCESS_MODEL
        guard let pendingPlayer = m_pendingModelPlayer.get() else {
            return
        }
        m_pendingModelPlayer = .init()
        m_modelPlayerProvider.get()?.deleteModelPlayer(pendingPlayer)
        #endif
    }

    // MARK: ModelPlayerClient overrides

    // FIXME: (rdar://130765784) Compare the players with === when Swift can compare foreign references for identity;
    // until then they are compared by their identifiers, which are unique per player.
    private func isLiveModelPlayer(_ modelPlayer: WebCore.ModelPlayer) -> Bool {
        guard let live = m_modelPlayer.get() else {
            return false
        }
        return live.identifier().toUInt64() == modelPlayer.identifier().toUInt64()
    }

    private func isPendingModelPlayer(_ modelPlayer: WebCore.ModelPlayer) -> Bool {
        guard let pending = m_pendingModelPlayer.get() else {
            return false
        }
        return pending.identifier().toUInt64() == modelPlayer.identifier().toUInt64()
    }

    // FIXME: NodeIdentifier does not import with operator!=, so the raw values are compared.
    private func isOwnNodeIdentifier(_ nodeID: WebCore.NodeIdentifier) -> Bool {
        nodeID.toUInt64() == nodeIdentifier().toUInt64()
    }

    @cxx
    @implementation
    func didFinishLoading(_ modelPlayer: WebCore.ModelPlayer, _ nodeID: WebCore.NodeIdentifier) {
        if !isOwnNodeIdentifier(nodeID) {
            assertionFailure()
            return
        }

        #if ENABLE_GPU_PROCESS_MODEL
        if isPendingModelPlayer(modelPlayer) {
            // The pending player has finished loading. Promote it to live and
            // tear down the previous one. Re-run configureGraphicsLayer with the
            // new player BEFORE destroying the old one so the layer's contents
            // are atomically re-pointed to the new model surface.
            let oldPlayer = m_modelPlayer.get()
            m_modelPlayer = m_pendingModelPlayer
            m_pendingModelPlayer = .init()

            renderer()?.updateFromElement()

            if let oldPlayer {
                m_modelPlayerProvider.get()?.deleteModelPlayer(oldPlayer)
            }

            reportExtraMemoryCost()
            resolveReadyPromiseIfPending()
            succeedModelPlayerCreationCallbacks(m_modelPlayer)
            return
        }
        #else
        assert(isLiveModelPlayer(modelPlayer))
        #endif

        reportExtraMemoryCost()

        renderer()?.updateFromElement()
        resolveReadyPromiseIfPending()

        #if ENABLE_CONNECTED_VOLUMETRIC_SCENE
        if m_presentationMode == .Volumetric {
            document().page()?.chrome().client().reconnectVolumetricSceneForElement(self)
        }
        #endif
    }

    @cxx
    @implementation
    func didFailLoading(_ modelPlayer: WebCore.ModelPlayer, _ nodeID: WebCore.NodeIdentifier, _ error: WebCore.ResourceError) {
        if !isOwnNodeIdentifier(nodeID) {
            assertionFailure()
            return
        }

        #if ENABLE_GPU_PROCESS_MODEL
        if isPendingModelPlayer(modelPlayer) {
            // The pending reload failed. Tear down only the pending player and
            // keep the existing live player on screen.
            deletePendingModelPlayer()
            rejectReadyPromiseIfPending(.AbortError)
            reportExtraMemoryCost()
            return
        }
        #else
        assert(isLiveModelPlayer(modelPlayer))
        #endif

        rejectReadyPromiseIfPending(.AbortError)

        deleteModelPlayer()

        setDataMemoryCost(0)
        reportExtraMemoryCost()
    }

    @cxx
    @implementation
    func didUnload(_ modelPlayer: WebCore.ModelPlayer) {
        guard isLiveModelPlayer(modelPlayer) else {
            return
        }

        unloadModelPlayer(false)

        if !self.isVisible() {
            return
        }

        // FIXME: rdar://148027600 Prevent infinite reloading of model.
        startLoadModelTimer()
    }

    @cxx
    @implementation
    func didUpdate(_ modelPlayer: WebCore.ModelPlayer) {
        #if ENABLE_GPU_PROCESS_MODEL
        // Pending-player updates do not yet contribute to the rendered layer;
        // ignore them until the swap in didFinishLoading().
        if !isLiveModelPlayer(modelPlayer) {
            return
        }
        #else
        assert(isLiveModelPlayer(modelPlayer))
        #endif

        renderer()?.updateFromElement()
    }

    @cxx
    @implementation
    func logWarning(_ modelPlayer: WebCore.ModelPlayer, _ warningMessage: WTF.String) {
        #if ENABLE_GPU_PROCESS_MODEL
        if !isLiveModelPlayer(modelPlayer) && !isPendingModelPlayer(modelPlayer) {
            return
        }
        #else
        assert(isLiveModelPlayer(modelPlayer))
        #endif

        document().addConsoleMessage(.Rendering, .Warning, warningMessage, 0)
    }

    // FIXME: Move to ENABLE_MODEL_ELEMENT_ENVIRONMENT_MAP when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    @cxx
    @implementation
    func didFinishEnvironmentMapLoading(_ modelPlayer: WebCore.ModelPlayer, _ succeeded: Bool) {
        if m_environmentMapKind == .Custom && !environmentMapReadyIsFulfilled() {
            if succeeded {
                resolveEnvironmentMapPromiseIfPending()
            } else {
                rejectEnvironmentMapPromiseIfPending(.AbortError)
                setEnvironmentMapDataMemoryCost(0)
            }
            reportExtraMemoryCost()
        }
    }
    #endif

    // MARK: Volumetric presentation

    #if ENABLE_CONNECTED_VOLUMETRIC_SCENE
    @cxx
    @implementation
    func liveModelPlayer()
        -> WTF.RefPtr<WebCore.ModelPlayer, WTF.RawPtrTraits<WebCore.ModelPlayer>, WTF.DefaultRefDerefTraits<WebCore.ModelPlayer>>
    {
        guard let modelPlayer = m_modelPlayer.get(), !modelPlayer.isPlaceholder() else {
            return .init()
        }
        return .init(modelPlayer)
    }

    @cxx
    @implementation
    func exitVolumetricPresentation() {
        m_modelPlayer.get()?.exitVolumetricPresentation()
    }
    #endif

    // MARK: HDR

    #if HAVE_SUPPORT_HDR_DISPLAY && ENABLE_PIXEL_FORMAT_RGBA16F
    @cxx
    @implementation
    func dynamicRangeLimitDidChange(_ limit: WebCore.PlatformDynamicRangeLimit) {
        if m_dynamicRangeLimit == limit {
            return
        }

        m_dynamicRangeLimit = limit
        m_modelPlayer.get()?.setDynamicRangeLimit(m_dynamicRangeLimit, m_currentEDRHeadroom, m_suppressEDR)
    }

    @cxx
    @implementation
    func updateScreenHeadroom(_ currentEDRHeadroom: Float, _ suppressEDR: Bool) {
        if m_suppressEDR == suppressEDR && m_currentEDRHeadroom == currentEDRHeadroom {
            return
        }

        m_currentEDRHeadroom = currentEDRHeadroom
        m_suppressEDR = suppressEDR

        m_modelPlayer.get()?.setDynamicRangeLimit(m_dynamicRangeLimit, m_currentEDRHeadroom, m_suppressEDR)
    }
    #endif
}

// MARK: - Promises

extension WebCore.HTMLModelElement {
    // MARK: Camera

    @cxx
    @implementation
    func getCamera(_ promise: WebCore.HTMLModelElement.CameraPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.rejectCameraPromise(promise, .AbortError)
            return
        }

        modelPlayer.getCamera(
            .init(
                consuming: .init { camera in
                    WebCore.HTMLModelElement.settle(promise, Optional(fromCxx: camera))
                }
            )
        )
    }

    @cxx
    @implementation
    func setCamera(_ camera: WebCore.HTMLModelElementCamera, _ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.rejectVoidPromise(promise, .AbortError)
            return
        }

        modelPlayer.setCamera(
            camera,
            .init(
                consuming: .init { success in
                    WebCore.HTMLModelElement.settle(promise, success)
                }
            )
        )
    }

    // MARK: Animations

    @cxx
    @implementation
    func isPlayingAnimation(_ promise: WebCore.HTMLModelElement.BooleanPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, nil)
            return
        }

        modelPlayer.isPlayingAnimation(
            nodeIdentifier(),
            .init(
                consuming: .init { isPlaying in
                    WebCore.HTMLModelElement.settle(promise, Optional(fromCxx: isPlaying))
                }
            )
        )
    }

    @cxx
    @implementation
    func setAnimationIsPlaying(_ isPlaying: Bool, _ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, false)
            return
        }

        modelPlayer.setAnimationIsPlaying(
            nodeIdentifier(),
            isPlaying,
            .init(
                consuming: .init { success in
                    WebCore.HTMLModelElement.settle(promise, success)
                }
            )
        )
    }

    @cxx
    @implementation
    func playAnimation(_ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        setAnimationIsPlaying(true, promise)
    }

    @cxx
    @implementation
    func pauseAnimation(_ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        setAnimationIsPlaying(false, promise)
    }

    @cxx
    @implementation
    func isLoopingAnimation(_ promise: WebCore.HTMLModelElement.BooleanPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, nil)
            return
        }

        modelPlayer.isLoopingAnimation(
            nodeIdentifier(),
            .init(
                consuming: .init { isLooping in
                    WebCore.HTMLModelElement.settle(promise, Optional(fromCxx: isLooping))
                }
            )
        )
    }

    @cxx
    @implementation
    func setIsLoopingAnimation(_ isLooping: Bool, _ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, false)
            return
        }

        modelPlayer.setIsLoopingAnimation(
            nodeIdentifier(),
            isLooping,
            .init(
                consuming: .init { success in
                    WebCore.HTMLModelElement.settle(promise, success)
                }
            )
        )
    }

    @cxx
    @implementation
    func animationDuration(_ promise: WebCore.HTMLModelElement.DoublePromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, nil)
            return
        }

        modelPlayer.animationDuration(
            nodeIdentifier(),
            .init(
                consuming: .init { duration in
                    WebCore.HTMLModelElement.settle(promise, Optional(fromCxx: duration)?.seconds())
                }
            )
        )
    }

    @cxx
    @implementation
    func animationCurrentTime(_ promise: WebCore.HTMLModelElement.DoublePromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, nil)
            return
        }

        modelPlayer.animationCurrentTime(
            nodeIdentifier(),
            .init(
                consuming: .init { currentTime in
                    WebCore.HTMLModelElement.settle(promise, Optional(fromCxx: currentTime)?.seconds())
                }
            )
        )
    }

    @cxx
    @implementation
    func setAnimationCurrentTime(_ currentTime: Double, _ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        guard let modelPlayer = m_modelPlayer.get() else {
            WebCore.HTMLModelElement.settle(promise, false)
            return
        }

        modelPlayer.setAnimationCurrentTime(
            nodeIdentifier(),
            WTF.Seconds(currentTime),
            .init(
                consuming: .init { success in
                    WebCore.HTMLModelElement.settle(promise, success)
                }
            )
        )
    }

    // MARK: Fullscreen and dragging

    @cxx
    @implementation
    func enterFullscreen() {
        m_modelPlayer.get()?.enterFullscreen()
    }

    /// Whether the element's player lets the page drag the model, true while there is no player.
    @cxx
    @implementation
    public func supportsDragging() -> Bool {
        guard let modelPlayer = m_modelPlayer.get() else {
            return true
        }

        return modelPlayer.supportsDragging()
    }

    @cxx
    @implementation
    func isDraggableIgnoringAttributes() -> Bool {
        supportsDragging()
    }

    // MARK: Settling a promise

    private static func settle(_ promise: WebCore.HTMLModelElement.VoidPromiseArgument, _ success: Bool) {
        var deferred = promise.take()
        if success {
            deferred.resolve()
        } else {
            deferred.reject(.No)
        }
    }

    private static func settle(
        _ promise: WebCore.HTMLModelElement.CameraPromiseArgument,
        _ camera: WebCore.HTMLModelElementCamera?
    ) {
        if let camera {
            WebCore.HTMLModelElement.resolveCameraPromise(promise, camera)
        } else {
            var deferred = promise.take()
            deferred.reject(.No)
        }
    }

    private static func settle(_ promise: WebCore.HTMLModelElement.BooleanPromiseArgument, _ value: Bool?) {
        var deferred = promise.take()
        if let value {
            deferred.resolve(value)
        } else {
            deferred.reject(.No)
        }
    }

    private static func settle(_ promise: WebCore.HTMLModelElement.DoublePromiseArgument, _ value: Double?) {
        var deferred = promise.take()
        if let value {
            deferred.resolve(value)
        } else {
            deferred.reject(.No)
        }
    }
}

// MARK: - Animations control

// FIXME: Move to ENABLE_MODEL_ELEMENT_ANIMATIONS_CONTROL when generate-platform-args passes expressions.
#if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL

extension WebCore.HTMLModelElement {
    @cxx
    @implementation
    func applyInitialAnimationState(_ modelPlayer: WebCore.ModelPlayer) {
        let nodeID = nodeIdentifier()
        modelPlayer.setAutoplay(nodeID, autoplay())
        modelPlayer.setLoop(nodeID, loop())
        let ignoreActualRate: WebCore.ModelPlayerDoubleHandler = .init(consuming: .init { _ in })
        modelPlayer.setPlaybackRate(nodeID, m_playbackRate, ignoreActualRate)
    }

    @cxx
    @implementation
    func setPlaybackRate(_ playbackRate: Double) {
        if m_playbackRate == playbackRate {
            return
        }

        m_playbackRate = playbackRate

        guard let modelPlayer = effectiveModelPlayer() else {
            return
        }
        let ignoreActualRate: WebCore.ModelPlayerDoubleHandler = .init(consuming: .init { _ in })
        modelPlayer.setPlaybackRate(nodeIdentifier(), playbackRate, ignoreActualRate)
    }

    @cxx
    @implementation
    func duration() -> Double {
        guard let modelPlayer = effectiveModelPlayer() else {
            return 0
        }

        return modelPlayer.duration(nodeIdentifier())
    }

    @cxx
    @implementation
    func paused() -> Bool {
        guard let modelPlayer = effectiveModelPlayer() else {
            return true
        }

        return modelPlayer.paused(nodeIdentifier())
    }

    @cxx
    @implementation
    func play(_ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        setPaused(false, promise)
    }

    @cxx
    @implementation
    func pause(_ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        setPaused(true, promise)
    }

    @cxx
    @implementation
    func setPaused(_ paused: Bool, _ promise: WebCore.HTMLModelElement.VoidPromiseArgument) {
        guard let modelPlayer = effectiveModelPlayer() else {
            WebCore.HTMLModelElement.settle(promise, false)
            return
        }

        modelPlayer.setPaused(
            nodeIdentifier(),
            paused,
            .init(
                consuming: .init { succeeded in
                    WebCore.HTMLModelElement.settle(promise, succeeded)
                }
            )
        )
    }

    @cxx
    @implementation
    func updateAutoplay() {
        effectiveModelPlayer()?.setAutoplay(nodeIdentifier(), autoplay())
    }

    @cxx
    @implementation
    func updateLoop() {
        effectiveModelPlayer()?.setLoop(nodeIdentifier(), loop())
    }

    @cxx
    @implementation
    func currentTime() -> Double {
        guard let modelPlayer = effectiveModelPlayer() else {
            return 0
        }

        return modelPlayer.currentTime(nodeIdentifier()).seconds()
    }

    @cxx
    @implementation
    func setCurrentTime(_ currentTime: Double) {
        // Build the handler only when a player will consume it: a CompletionHandler destroyed uncalled asserts in Debug.
        guard let modelPlayer = effectiveModelPlayer() else {
            return
        }
        let ignoreCompletion: WebCore.ModelPlayerVoidHandler = .init(consuming: .init {})
        modelPlayer.setCurrentTime(nodeIdentifier(), WTF.Seconds(currentTime), ignoreCompletion)
    }
}

#endif // ENABLE_MODEL_ELEMENT_ANIMATIONS_CONTROL

// MARK: - Stage mode

// FIXME: Move to ENABLE_MODEL_ELEMENT_STAGE_MODE when generate-platform-args passes expressions.
#if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL

extension WebCore.HTMLModelElement {
    @cxx
    @implementation
    func canSetEntityTransform() -> Bool {
        stageMode() != .None
    }
}

#endif // ENABLE_MODEL_ELEMENT_STAGE_MODE

#if ENABLE_MODEL_ELEMENT_STAGE_MODE_INTERACTION

extension WebCore.HTMLModelElement {
    /// Whether stage mode interaction applies: not while presented immersively, and only if the entity transform can be set.
    @cxx
    @implementation
    public func supportsStageModeInteraction() -> Bool {
        #if ENABLE_MODEL_ELEMENT_IMMERSIVE
        if m_presentationMode == .Immersive {
            return false
        }
        #endif
        // Volumetric content is still interactive, in the volume. Callers exclude hit-tests over its blank inline box.
        return canSetEntityTransform()
    }

    /// Starts a stage mode transform on the player and logs the interaction.
    @cxx
    @implementation
    public func beginStageModeTransform(_ transform: WebCore.TransformationMatrix) {
        m_modelPlayer.get()?.beginStageModeTransform(transform)

        logInteractionDiagnostic()
    }

    /// Passes the updated stage mode transform to the player.
    @cxx
    @implementation
    public func updateStageModeTransform(_ transform: WebCore.TransformationMatrix) {
        m_modelPlayer.get()?.updateStageModeTransform(transform)
    }

    /// Ends the player's stage mode interaction.
    @cxx
    @implementation
    public func endStageModeInteraction() {
        m_modelPlayer.get()?.endStageModeInteraction()
    }

    /// Resets the player's model transform after a drag, for an element inside a portal.
    @cxx
    @implementation
    public func resetModelTransformAfterDrag() {
        if hasPortal() {
            m_modelPlayer.get()?.resetModelTransformAfterDrag()
        }
    }
}

#endif // ENABLE_MODEL_ELEMENT_STAGE_MODE_INTERACTION

// MARK: - Portal

#if ENABLE_MODEL_ELEMENT_PORTAL

extension WebCore.HTMLModelElement {
    @cxx
    @implementation
    func updateHasPortal() {
        renderer()?.updateFromElement()

        m_modelPlayer.get()?.setHasPortal(hasPortal())
    }
}

#endif // ENABLE_MODEL_ELEMENT_PORTAL

// MARK: - Environment map

// FIXME: Move to ENABLE_MODEL_ELEMENT_ENVIRONMENT_MAP when generate-platform-args passes expressions.
#if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL

extension WebCore.HTMLModelElement {
    @cxx
    @implementation
    func setEffectiveEnvironmentMap(_ kind: WebCore.EnvironmentMapKind, _ url: WTF.URL) {
        if isEffectiveEnvironmentMap(kind, url) {
            return
        }

        resetEffectiveEnvironmentMap(kind, url)

        environmentMapResetAndReject(.AbortError)
        resetEnvironmentMapPromise()

        let modelPlayer = m_modelPlayer.get()

        switch kind {
        case .None:
            modelPlayer?.disableEnvironmentMap()
            reportExtraMemoryCost()
        case .Default:
            modelPlayer?.enableSystemEnvironmentMap()
            reportExtraMemoryCost()
        case .Custom:
            environmentMapRequestResource()
        @unknown default:
            // FIXME: Required because a switch over an imported C++ enum must handle values outside its cases.
            assertionFailure()
        }
    }

    /// The environment map the player reports, or "no player", for tests.
    @cxx
    @implementation
    public func effectiveEnvironmentMapForTesting() -> WTF.String {
        if let modelPlayer = m_modelPlayer.get() {
            return modelPlayer.environmentMapForTesting()
        }

        return WTF.String("no player")
    }

    @cxx
    @implementation
    func environmentMapResetAndReject(_ code: WebCore.ExceptionCode) {
        m_environmentMapData = .init()

        m_environmentMapLoader.get()?.cancel()

        rejectEnvironmentMapPromiseIfPending(code)
    }
}

#endif // ENABLE_MODEL_ELEMENT_ENVIRONMENT_MAP
