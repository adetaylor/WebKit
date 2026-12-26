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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import WebCore_Private.Core.AlphaPremultiplication
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.GradientColorStops
import WebCore_Private.Core.Gradient
import WebCore_Private.Core.GraphicsContext
import WebCore_Private.Core.PredefinedColorSpace
import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.ColorSpaceCG
import WebCore_Private.Core.ColorSpaceName
import WebCore_Private.Core.Color
import WebCore_Private.Core.PixelBufferSwiftBridge

extension WebCore.Gradient {
    /// The color space, or none for a linear one, in which CG does not interpolate.
    @cxx
    @implementation
    public static func nonLinearColorSpace(_ colorSpace: WebCore.ColorSpace) -> WebCore.Gradient.OptionalColorSpace {
        guard let predefined = Optional(fromCxx: WebCore.toPredefinedColorSpace(colorSpace)) else {
            return WebCore.Gradient.OptionalColorSpace(colorSpace)
        }
        switch predefined {
        case .SRGBLinear:
            return WebCore.Gradient.OptionalColorSpace()
        #if ENABLE_PREDEFINED_COLOR_SPACE_DISPLAY_P3
        case .DisplayP3Linear:
            return WebCore.Gradient.OptionalColorSpace()
        #endif
        default:
            return WebCore.Gradient.OptionalColorSpace(colorSpace)
        }
    }

    /// The color space a gradient paints in, in the context.
    @cxx
    @implementation
    public static func paintColorSpace(_ context: WebCore.LentGraphicsContext) -> WebCore.Gradient.OptionalColorSpace {
        nonLinearColorSpace(context.colorSpace())
    }

    /// Gradient::fill(): the gradient fills the rect.
    ///
    /// The rect is clipped to, then the gradient paints in the platform context that the context has after the clip, as the C++ it
    /// replaces fetched it.
    @cxx
    @implementation
    public func fill(_ context: WebCore.LentGraphicsContext, _ rect: WebCore.FloatRect) {
        context.clip(rect)
        WebCore.Gradient.paintGradient(self, context, context.platformContext())
    }

    /// Gradient::paint(): the gradient paints in the context, in the color space that the context has.
    @cxx
    @implementation
    public func paint(_ context: WebCore.LentGraphicsContext, _ platformContext: CGContext!) {
        WebCore.Gradient.paintGradient(self, context, platformContext)
    }

    private static func paintGradient(
        _ gradient: borrowing WebCore.Gradient,
        _ context: WebCore.LentGraphicsContext,
        _ platformContext: CGContext!
    ) {
        guard let cgGradient = CGRendererCopyPlatformGradient(gradient, nonLinearColorSpace(context.colorSpace())) else {
            return
        }
        CGRendererCore.paintGradient(platformContext, cgGradient, gradient.geometry())
    }

    /// The values of the gradient's kind that CGRendererCore paints with.
    func geometry() -> CGRendererGradientGeometry {
        var geometry = CGRendererGradientGeometry()
        geometry.spreadMethod = UInt8(spreadMethod().rawValue)
        if let data = Optional(fromCxx: linearData()) {
            geometry.kind = 0
            geometry.x0 = data.point0.x()
            geometry.y0 = data.point0.y()
            geometry.x1 = data.point1.x()
            geometry.y1 = data.point1.y()
        } else if let data = Optional(fromCxx: radialData()) {
            geometry.kind = 1
            geometry.x0 = data.point0.x()
            geometry.y0 = data.point0.y()
            geometry.x1 = data.point1.x()
            geometry.y1 = data.point1.y()
            geometry.startRadius = data.startRadius
            geometry.endRadius = data.endRadius
            geometry.aspectRatio = data.aspectRatio
        } else if let data = Optional(fromCxx: conicData()) {
            geometry.kind = 2
            geometry.x0 = data.point0.x()
            geometry.y0 = data.point0.y()
            geometry.angleRadians = data.angleRadians
        }
        return geometry
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The options a CGGradient is made with: none when its colors interpolate unpremultiplied.
@cxx
@implementation
func CGRendererCopyGradientOptions(_ alphaPremultiplication: WebCore.AlphaPremultiplication) -> CFDictionary? {
    alphaPremultiplication == .Premultiplied ? [kCGGradientInterpolatesPremultiplied: kCFBooleanTrue!] as CFDictionary : nil
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// Whether a stop's color has a 'none' component.
@_expose(Cxx)
func CGRendererAnyGradientStopColorIsNone(_ stops: consuming WebCore.GradientColorStops) -> Bool {
    for stop in copy stops where stop.color.anyComponentIsNone() {
        return true
    }
    return false
}

private func copyGradient(
    _ colorSpace: CGColorSpace,
    _ components: [Double],
    _ locations: [Double],
    _ alphaPremultiplication: WebCore.AlphaPremultiplication
) -> CGGradient? {
    var gradient = CGRendererGradientComponents()
    for component in components {
        gradient.appendComponent(component)
    }
    for location in locations {
        gradient.appendLocation(location)
    }
    return CGRendererCopyGradientOfComponents(colorSpace, gradient, alphaPremultiplication)
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The CGGradient of stops that need no sampling, in the gradient's color space, or sRGB, or extended sRGB where a stop is
/// outside sRGB: GradientRendererCG's makeGradient() past its fall back on sampling.
///
/// The gradient's color space is given as a ColorSpace and whether there is one, not as a std::optional<ColorSpace>:
/// Optional(fromCxx:) of a consumed std::optional<ColorSpace> moves the ColorSpace out of it and binds a null one.
@_expose(Cxx)
func CGRendererCopyDirectGradient(
    _ alphaPremultiplication: WebCore.AlphaPremultiplication,
    _ stops: consuming WebCore.GradientColorStops,
    _ colorSpace: consuming WebCore.ColorSpace,
    _ hasColorSpace: Bool
) -> CGGradient? {
    var locations: [Double] = []
    var components: [Double] = []
    func append(_ stopComponents: CGRendererFloatColorComponents, _ offset: Float) {
        for index in 0..<4 {
            components.append(Double(stopComponents[index]))
        }
        locations.append(Double(offset))
    }

    let cgColorSpace: CGColorSpace
    if hasColorSpace {
        for stop in copy stops {
            append(stop.color.toResolvedColorComponentsInColorSpace(colorSpace), stop.offset)
        }
        cgColorSpace = WebCore.platformColorSpace(colorSpace)
    } else {
        // FIXME: Now that we only ever use CGGradientCreateWithColorComponents, we should investigate if there is any real
        // benefit to using sRGB when all the stops are bounded vs just using extended sRGB for all gradients.
        var hasOnlyBoundedSRGBColorStops = true
        for stop in copy stops where stop.color.colorSpace() != .SRGB {
            hasOnlyBoundedSRGBColorStops = false
            break
        }
        let outputColorSpace: WebCore.ColorSpaceName = hasOnlyBoundedSRGBColorStops ? .SRGB : .ExtendedSRGB
        for stop in copy stops {
            append(stop.color.toResolvedColorComponentsInColorSpace(outputColorSpace), stop.offset)
        }
        cgColorSpace = hasOnlyBoundedSRGBColorStops ? WebCore.sRGBColorSpaceSingleton() : WebCore.extendedSRGBColorSpaceSingleton()
    }

    // CoreGraphics has a bug where if the last two stops are at 1, it fails to extend the last stop's color. This can be visible
    // in radial gradients. Replicate the last color stop.
    let numberOfStops = locations.count
    if numberOfStops >= 2 && locations[numberOfStops - 2] == 1 && locations[numberOfStops - 1] == 1 {
        locations.append(1)
        components.append(contentsOf: components[(4 * (numberOfStops - 1))...])
    }

    return copyGradient(cgColorSpace, components, locations, alphaPremultiplication)
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The CGGradient of sampled stops, in extended sRGB, converted to the color space it is for, when there is one (see
/// CGRendererCopyDirectGradient()).
@_expose(Cxx)
func CGRendererCopySampledGradient(
    _ sampled: CGRendererSampledGradientStops,
    _ alphaPremultiplication: WebCore.AlphaPremultiplication,
    _ destinationColorSpace: consuming WebCore.ColorSpace,
    _ hasDestinationColorSpace: Bool
) -> CGGradient? {
    let sampledLocations: Span<Float> = sampled.locations()
    let sampledComponents: Span<Float> = sampled.colorComponents()
    let locations = (0..<sampledLocations.count).map { Double(sampledLocations[$0]) }
    var components: [Double] = []
    components.reserveCapacity(sampledComponents.count)

    let cgColorSpace: CGColorSpace
    if hasDestinationColorSpace {
        for i in 0..<locations.count {
            var input = CGRendererFloatColorComponents()
            for j in 0..<4 {
                input[j] = sampledComponents[i * 4 + j]
            }
            let converted = WebCore.convertAndResolveColorComponents(.ExtendedSRGB, input, destinationColorSpace)
            components.append(contentsOf: [Double(converted[0]), Double(converted[1]), Double(converted[2]), Double(converted[3])])
        }
        cgColorSpace = WebCore.platformColorSpace(destinationColorSpace)
    } else {
        for i in 0..<sampledComponents.count {
            components.append(Double(sampledComponents[i]))
        }
        cgColorSpace = WebCore.extendedSRGBColorSpaceSingleton()
    }

    return copyGradient(cgColorSpace, components, locations, alphaPremultiplication)
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
