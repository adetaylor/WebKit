/*
 * Copyright (C) 2013-2017 Apple Inc. All rights reserved.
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

#import "config.h"
#import "WebCoreCALayerExtras.h"

#import "DynamicContentScalingTypes.h"
#import "TransformationMatrix.h"
#import <pal/spi/cocoa/QuartzCoreSPI.h>

@implementation CALayer (WebCoreCALayerSPIExtras)

+ (CALayer *)_web_renderLayerWithContextID:(uint32_t)contextID shouldPreserveFlip:(BOOL)preservesFlip
{
    CALayerHost *layerHost = [CALayerHost layer];
#ifndef NDEBUG
    [layerHost setName:@"Hosting layer"];
#endif
    layerHost.contextId = contextID;
    layerHost.preservesFlip = preservesFlip;
    return layerHost;
}

- (void)_web_setHidesFromScreenCapture:(BOOL)hides
{
    CADisableUpdateMask screenCaptureMask = kCALayerDisableUpdateCloned | kCALayerDisableUpdateSnapshot;
    if (hides)
        self.disableUpdateMask |= screenCaptureMask;
    else
        self.disableUpdateMask &= ~screenCaptureMask;
}

- (void)_web_clearContents
{
    self.contents = nil;
    self.contentsOpaque = NO;

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    [self _web_clearDynamicContentScalingDisplayListIfNeeded];
#endif

#if HAVE(SUPPORT_HDR_DISPLAY_APIS)
    self.contentsHeadroom = 0;
#endif
}

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
- (void)_web_clearDynamicContentScalingDisplayListIfNeeded
{
    if (![self valueForKeyPath:WKDynamicContentScalingContentsKey])
        return;
    [self setValue:nil forKeyPath:WKDynamicContentScalingContentsKey];
    [self setValue:nil forKeyPath:WKDynamicContentScalingPortsKey];
    [self setValue:@NO forKeyPath:WKDynamicContentScalingEnabledKey];
    [self setValue:@NO forKeyPath:WKDynamicContentScalingBifurcationEnabledKey];
}
#endif

@end

namespace WebCore {

void collectDescendantLayersAtPoint(Vector<LayerAndPoint, 16>& layersAtPoint, CALayer *parent, CGPoint point, NOESCAPE const std::function<bool(CALayer *, CGPoint)>& pointInLayerFunction)
{
    if (parent.masksToBounds && ![parent containsPoint:point])
        return;

    if (parent.mask && ![parent _web_maskContainsPoint:point])
        return;

    RetainPtr sublayers = adoptNS([[parent sublayers] copy]);
    for (CALayer* layer : sublayers.get()) {
        RetainPtr layerWithResolvedAnimations = layer;

        if ([[layer animationKeys] count])
            layerWithResolvedAnimations = [layer presentationLayer];

        auto transform = TransformationMatrix { [layerWithResolvedAnimations transform] };
        if (!transform.isInvertible())
            continue;

        CGPoint subviewPoint = [layerWithResolvedAnimations convertPoint:point fromLayer:parent];

        auto handlesEvent = [&] {
            if (CGRectIsEmpty([layerWithResolvedAnimations frame]))
                return false;

            if (![layerWithResolvedAnimations containsPoint:subviewPoint])
                return false;

            if (pointInLayerFunction)
                return pointInLayerFunction(layer, subviewPoint);

            return true;
        }();

        if (handlesEvent)
            layersAtPoint.append({ layer, subviewPoint });

        if ([layer sublayers])
            collectDescendantLayersAtPoint(layersAtPoint, layer, subviewPoint, pointInLayerFunction);
    };
}

Vector<LayerAndPoint, 16> layersAtPointToCheckForScrolling(std::function<bool(CALayer*, CGPoint)> layerEventRegionContainsPoint, std::function<std::optional<ScrollingNodeID>(CALayer*)> scrollingNodeIDForLayer, CALayer* layer, const FloatPoint& point, bool& hasAnyNonInteractiveScrollingLayers)
{
    Vector<LayerAndPoint, 16> layersAtPoint;
    collectDescendantLayersAtPoint(layersAtPoint, layer, point, [&] (auto layer, auto point) {
        if (layerEventRegionContainsPoint(layer, point))
            return true;
        if (scrollingNodeIDForLayer(layer)) {
            hasAnyNonInteractiveScrollingLayers = true;
            return true;
        }
        return false;
    });
    // Hit-test front to back.
    layersAtPoint.reverse();
    return layersAtPoint;
}

} // namespace WebCore
