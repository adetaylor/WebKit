// Copyright (C) 2021 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private

extension WebCore.ModelPlayerProvider {
    /// Returns true: the default provider can always create a player.
    @cxx
    @implementation
    public func isAvailable() -> Bool {
        true
    }
}

extension WebCore.ModelPlayer {
    /// Returns false: only PlaceholderModelPlayer is a placeholder.
    @cxx
    @implementation
    public func isPlaceholder() -> Bool {
        false
    }

    /// Returns false: only WebModelPlayer is one.
    @cxx
    @implementation
    public func isWebModelPlayerInstance() -> Bool {
        false
    }

    /// Returns no animation state by default.
    @cxx
    @implementation
    public func currentAnimationState(_ nodeID: WebCore.NodeIdentifier) -> WebCore.ModelPlayerOptionalAnimationState {
        .init()
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func unload(_ nodeID: WebCore.NodeIdentifier) {
    }

    /// Does nothing by default: only a player that has a contents display delegate adopts one.
    @cxx
    @implementation
    public func adoptContentsDisplayDelegateFrom(_ other: WebCore.ModelPlayer) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func visibilityStateDidChange() {
    }

    /// Returns no snapshot by default.
    @cxx
    @implementation
    public func snapshotCurrentFrame(_ deviceSize: WebCore.FloatSize, _ colorSpace: WebCore.ColorSpace) -> WebCore.ModelPlayerImageBuffer {
        .init()
    }

    /// Returns false: by default a player takes no mouse events.
    @cxx
    @implementation
    public func supportsMouseInteraction() -> Bool {
        false
    }

    /// Returns true: by default a player can be dragged.
    @cxx
    @implementation
    public func supportsDragging() -> Bool {
        true
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setInteractionEnabled(_ enabled: Bool) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func handleMouseDown(_ point: WebCore.LayoutPoint, _ timestamp: WTF.MonotonicTime) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func handleMouseMove(_ point: WebCore.LayoutPoint, _ timestamp: WTF.MonotonicTime) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func handleMouseUp(_ point: WebCore.LayoutPoint, _ timestamp: WTF.MonotonicTime) {
    }

    /// Reports no camera by default.
    @cxx
    @implementation
    public func getCamera(_ handler: WebCore.ModelPlayerCameraHandler) {
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func setCamera(_ camera: WebCore.HTMLModelElementCamera, _ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    /// Reports that no animation is playing by default.
    @cxx
    @implementation
    public func isPlayingAnimation(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(.init(false))
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func setAnimationIsPlaying(_ nodeID: WebCore.NodeIdentifier, _ isPlaying: Bool, _ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    /// Reports no looping state by default.
    @cxx
    @implementation
    public func isLoopingAnimation(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func setIsLoopingAnimation(_ nodeID: WebCore.NodeIdentifier, _ isLooping: Bool, _ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    /// Reports no animation duration by default.
    @cxx
    @implementation
    public func animationDuration(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalSecondsHandler) {
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Reports no animation time by default.
    @cxx
    @implementation
    public func animationCurrentTime(_ nodeID: WebCore.NodeIdentifier, _ handler: WebCore.ModelPlayerOptionalSecondsHandler) {
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func setAnimationCurrentTime(
        _ nodeID: WebCore.NodeIdentifier,
        _ currentTime: WTF.Seconds,
        _ handler: WebCore.ModelPlayerBoolHandler
    ) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    // FIXME: Move to ENABLE_MODEL_ELEMENT_ENTITY_TRANSFORM when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    /// Returns no entity transform by default.
    @cxx
    @implementation
    public func entityTransform(_ nodeID: WebCore.NodeIdentifier) -> WebCore.ModelPlayerOptionalTransformationMatrix {
        .init()
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setEntityTransform(_ nodeID: WebCore.NodeIdentifier, _ transform: WebCore.TransformationMatrix) {
    }

    /// Returns false: by default a player supports no entity transform.
    @cxx
    @implementation
    public func supportsTransform(_ transform: WebCore.TransformationMatrix) -> Bool {
        false
    }
    #endif

    // FIXME: Move to ENABLE_MODEL_ELEMENT_ANIMATIONS_CONTROL when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    /// Does nothing by default.
    @cxx
    @implementation
    public func setAutoplay(_ nodeID: WebCore.NodeIdentifier, _ autoplay: Bool) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setLoop(_ nodeID: WebCore.NodeIdentifier, _ loop: Bool) {
    }

    /// Reports a playback rate of 1 by default.
    @cxx
    @implementation
    public func setPlaybackRate(_ nodeID: WebCore.NodeIdentifier, _ rate: Double, _ handler: WebCore.ModelPlayerDoubleHandler) {
        var completionHandler = handler.take()
        completionHandler(1.0)
    }

    /// Returns 0 by default.
    @cxx
    @implementation
    public func duration(_ nodeID: WebCore.NodeIdentifier) -> Double {
        0
    }

    /// Returns true: by default a player is paused.
    @cxx
    @implementation
    public func paused(_ nodeID: WebCore.NodeIdentifier) -> Bool {
        true
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func setPaused(_ nodeID: WebCore.NodeIdentifier, _ paused: Bool, _ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    /// Returns 0 by default.
    @cxx
    @implementation
    public func currentTime(_ nodeID: WebCore.NodeIdentifier) -> WTF.Seconds {
        WTF.Seconds(0)
    }

    /// Calls the handler and changes nothing by default.
    @cxx
    @implementation
    public func setCurrentTime(_ nodeID: WebCore.NodeIdentifier, _ time: WTF.Seconds, _ handler: WebCore.ModelPlayerVoidHandler) {
        var completionHandler = handler.take()
        completionHandler()
    }
    #endif

    // FIXME: Move to ENABLE_MODEL_ELEMENT_ENVIRONMENT_MAP when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    /// Does nothing by default.
    @cxx
    @implementation
    public func setEnvironmentMap(_ data: WebCore.ModelPlayerSharedBuffer, _ sourceURL: WTF.URL) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func disableEnvironmentMap() {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func enableSystemEnvironmentMap() {
    }

    /// Returns "auto" by default.
    @cxx
    @implementation
    public func environmentMapForTesting() -> WTF.String {
        WTF.String("auto")
    }
    #endif

    #if ENABLE_MODEL_ELEMENT_PORTAL
    /// Does nothing by default.
    @cxx
    @implementation
    public func setHasPortal(_ hasPortal: Bool) {
    }
    #endif

    #if ENABLE_SPATIAL_PORTAL
    /// Does nothing by default.
    @cxx
    @implementation
    public func setPortalTransform(_ transform: WebCore.UsedPortalTransform) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setPortalAction(_ action: WebCore.PortalActionKind) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setAnchor(
        _ nodeID: WebCore.NodeIdentifier,
        _ anchorNode: WebCore.ModelPlayerOptionalNodeIdentifier,
        _ placement: WTF.String
    ) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setPortalPromotedChildren(_ children: WebCore.ModelPlayerPortalPromotedChildVector) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func portalPromotedChildDidPaint() {
    }

    #if ENABLE_INTERACTION_REGIONS_IN_EVENT_REGION
    /// Does nothing by default.
    @cxx
    @implementation
    public func portalPromotedChildEventRegionDidChange() {
    }
    #endif

    /// Returns false by default.
    @cxx
    @implementation
    public func hostsPortalPromotedChild(_ nodeID: WebCore.NodeIdentifier) -> Bool {
        false
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func setPromotedChildAnchor(
        _ rootNodeID: WebCore.NodeIdentifier,
        _ anchorNode: WebCore.ModelPlayerOptionalNodeIdentifier,
        _ placement: WTF.String
    ) {
    }

    /// Returns no transform by default.
    @cxx
    @implementation
    public func anchoredPromotedChildTransform(_ rootNodeID: WebCore.NodeIdentifier) -> WebCore.ModelPlayerOptionalTransformationMatrix {
        .init()
    }
    #endif

    // FIXME: Move to ENABLE_MODEL_ELEMENT_STAGE_MODE when generate-platform-args passes expressions.
    #if ENABLE_MODEL_PROCESS || ENABLE_GPU_PROCESS_MODEL
    /// Does nothing by default.
    @cxx
    @implementation
    public func setStageMode(_ operation: WebCore.StageModeOperation) {
    }
    #endif

    #if ENABLE_MODEL_ELEMENT_STAGE_MODE_INTERACTION
    /// Does nothing by default.
    @cxx
    @implementation
    public func beginStageModeTransform(_ transform: WebCore.TransformationMatrix) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func updateStageModeTransform(_ transform: WebCore.TransformationMatrix) {
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func endStageModeInteraction() {
    }

    /// Reports failure by default.
    @cxx
    @implementation
    public func animateModelToFitPortal(_ handler: WebCore.ModelPlayerBoolHandler) {
        var completionHandler = handler.take()
        completionHandler(false)
    }

    /// Does nothing by default.
    @cxx
    @implementation
    public func resetModelTransformAfterDrag() {
    }
    #endif

    #if ENABLE_MODEL_ELEMENT_IMMERSIVE
    /// Asserts and reports no layer hosting context by default: only a model process player provides one.
    @cxx
    @implementation
    public func ensureImmersivePresentation(_ handler: WebCore.ModelPlayerLayerHostingContextHandler) {
        assertionFailure("ModelPlayer cannot provide a layer context identifier")
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Asserts and calls the handler by default: only a model process player presents immersively.
    @cxx
    @implementation
    public func exitImmersivePresentation(_ handler: WebCore.ModelPlayerVoidHandler) {
        assertionFailure("ModelPlayer cannot exit an immersive presentation")
        var completionHandler = handler.take()
        completionHandler()
    }
    #endif

    #if ENABLE_CONNECTED_VOLUMETRIC_SCENE
    /// Asserts and reports no layer hosting context by default: only a model process player provides one.
    @cxx
    @implementation
    public func enterVolumetricPresentation(_ handler: WebCore.ModelPlayerLayerHostingContextHandler) {
        assertionFailure("ModelPlayer cannot provide a layer context identifier")
        var completionHandler = handler.take()
        completionHandler(.init())
    }

    /// Asserts by default: only a model process player presents in a volumetric scene.
    @cxx
    @implementation
    public func exitVolumetricPresentation() {
        assertionFailure("ModelPlayer cannot exit a volumetric presentation")
    }

    /// Asserts by default: only a model process player presents in a volumetric scene.
    @cxx
    @implementation
    public func updateVolumetricPresentationSize(_ size: WebCore.FloatSize) {
        assertionFailure("ModelPlayer cannot be presented in a volumetric scene")
    }
    #endif

    #if HAVE_SUPPORT_HDR_DISPLAY && ENABLE_PIXEL_FORMAT_RGBA16F
    /// Does nothing by default.
    @cxx
    @implementation
    public func setDynamicRangeLimit(_ limit: WebCore.PlatformDynamicRangeLimit, _ currentEDRHeadroom: Float, _ suppressEDR: Bool) {
    }

    /// Returns no value by default.
    @cxx
    @implementation
    public func getEffectiveDynamicRangeLimitValue() -> WebCore.ModelPlayerOptionalDouble {
        .init()
    }
    #endif

    #if ENABLE_MODEL_PROCESS
    /// Reports an empty string by default.
    @cxx
    @implementation
    public func sceneGraphAsTextForTesting(
        _ rootNode: WebCore.ModelPlayerOptionalNodeIdentifier,
        _ modelLabels: WebCore.ModelPlayerNodeLabelVector,
        _ options: WebCore.ModelSceneGraphAsTextOptions,
        _ handler: WebCore.ModelPlayerStringHandler
    ) {
        var completionHandler = handler.take()
        completionHandler(consuming: WTF.String())
    }
    #endif
}
