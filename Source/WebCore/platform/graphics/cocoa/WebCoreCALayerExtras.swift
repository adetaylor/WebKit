// Copyright (C) 2013-2017 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

internal import QuartzCore
internal import WebCore_Private.Core.Logging
public import WebCore_Private.Core.WebCoreCALayerExtras
internal import os
internal import wtf

private let disabledActionKeys = [
    "anchorPoint", "anchorPointZ", "backgroundColor", "borderColor", "borderWidth", "bounds", "contents", "contentsRect",
    "contentsScale", "cornerRadius", "opacity", "position", "shadowColor", "sublayerTransform", "sublayers", "transform",
    "zPosition",
]

@objc(WebCoreCALayerExtras)
@implementation
extension CALayer {
    @objc(web_disableAllActions)
    func disableAllActions() {
        let nullValue = NSNull()
        style = ["actions": Dictionary(uniqueKeysWithValues: disabledActionKeys.map { ($0, nullValue) })]
    }

    @objc(_web_setLayerBoundsOrigin:)
    func setLayerBoundsOrigin(_ origin: CGPoint) {
        var bounds = bounds
        bounds.origin = origin
        self.bounds = bounds
    }

    @objc(_web_setLayerTopLeftPosition:)
    func setLayerTopLeftPosition(_ position: CGPoint) {
        let layerSize = bounds.size
        let newPosition = CGPoint(
            x: position.x + anchorPoint.x * layerSize.width,
            y: position.y + anchorPoint.y * layerSize.height
        )
        if newPosition.x.isNaN || newPosition.y.isNaN {
            WebCore.LogChannel.Layers().releaseLog
                .log(
                    "Attempt to call [CALayer setPosition] with NaN: newPosition=(\(newPosition.x), \(newPosition.y)) position=(\(position.x), \(position.y)) anchorPoint=(\(self.anchorPoint.x), \(self.anchorPoint.y))"
                )
            assertionFailure()
            return
        }

        self.position = newPosition
    }

    @objc(_web_maskContainsPoint:)
    func maskContains(_ point: CGPoint) -> Bool {
        guard let mask else {
            return false
        }

        let pointInMask = mask.convert(point, from: self)
        if let shapeMask = mask as? CAShapeLayer {
            let isEvenOddFill = shapeMask.fillRule == .evenOdd
            return shapeMask.path?.contains(pointInMask, using: isEvenOddFill ? .evenOdd : .winding) ?? false
        }

        return mask.contains(pointInMask)
    }

    @objc(_web_maskMayIntersectRect:)
    func maskMayIntersect(_ rect: CGRect) -> Bool {
        guard let mask else {
            return false
        }

        let rectInMask = mask.convert(rect, from: self)
        if let shapeMask = mask as? CAShapeLayer {
            let pathBounds = shapeMask.path?.boundingBoxOfPath ?? .null
            return pathBounds.intersects(rectInMask)
        }

        return mask.bounds.intersects(rectInMask)
    }
}
