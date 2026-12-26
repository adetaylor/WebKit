// Copyright (C) 2020-2025 Apple Inc. All rights reserved.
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
//
// Copyright (C) 2003, 2006 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.ColorSpaceCG
import WebCore_Private.Core.ColorSpaceName
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.FloatSegment
import WebCore_Private.Core.GraphicsContextSwiftBridge
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.IntRect
import pal.spi.cg.CoreGraphicsSPI
#if WTF_PLATFORM_MAC
import pal.spi.mac.NSGraphicsSPI
#else
import WebCore_Private.Core.CGRendererSPI
#endif

// MARK: Color spaces

// First test for the four most common spaces, sRGB, Extended sRGB, DisplayP3 and Linear sRGB, and then test
// the rest in alphabetical order.
// FIXME: Consider using a HashMap (with CFHash based keys) rather than the linear set of tests.
// The singletons are ColorSpaceCG.cpp's, which C++ returns unretained; the table holds one reference to each.
let colorSpaceNames: [(colorSpace: CGColorSpace, name: WebCore.ColorSpaceName)] = [
    (WebCore.sRGBColorSpaceSingleton(), .SRGB),
    (WebCore.extendedSRGBColorSpaceSingleton(), .ExtendedSRGB),
    (WebCore.displayP3ColorSpaceSingleton(), .DisplayP3),
    (WebCore.linearSRGBColorSpaceSingleton(), .LinearSRGB),
    (WebCore.adobeRGB1998ColorSpaceSingleton(), .A98RGB),
    (WebCore.extendedAdobeRGB1998ColorSpaceSingleton(), .ExtendedA98RGB),
    (WebCore.extendedDisplayP3ColorSpaceSingleton(), .ExtendedDisplayP3),
    (WebCore.extendedLinearDisplayP3ColorSpaceSingleton(), .ExtendedLinearDisplayP3),
    (WebCore.extendedLinearSRGBColorSpaceSingleton(), .ExtendedLinearSRGB),
    (WebCore.extendedITUR_2020ColorSpaceSingleton(), .ExtendedRec2020),
    (WebCore.extendedROMMRGBColorSpaceSingleton(), .ExtendedProPhotoRGB),
    (WebCore.ITUR_2020ColorSpaceSingleton(), .Rec2020),
    (WebCore.linearDisplayP3ColorSpaceSingleton(), .LinearDisplayP3),
    (WebCore.ROMMRGBColorSpaceSingleton(), .ProPhotoRGB),
    (WebCore.xyzD50ColorSpaceSingleton(), .XYZ_D50),
]

extension WebCore {
    /// The name of the color space WebCore models, if the CGColorSpace is one of them.
    @cxx
    @implementation
    public static func colorSpaceForCGColorSpace(_ colorSpace: CGColorSpace?) -> WebCore.CGColorSpaceOptionalColorSpaceName {
        guard let entry = colorSpaceNames.first(where: { CGColorSpaceEqualToColorSpace(colorSpace, $0.colorSpace) }) else {
            // FIXME: Add support for remaining color spaces to support more direct conversions.
            return .init()
        }
        return .init(entry.name)
    }
}

// MARK: Rects

// C++'s float to int conversion where it's undefined, as the processor does it: arm64 saturates and gives 0 for NaN, x86
// gives INT_MIN.
private func cxxIntConversion(_ value: Float) -> Int32 {
    if value.isNaN || value >= 2_147_483_648 || value < -2_147_483_648 {
        #if arch(arm64)
        return value.isNaN ? 0 : (value < 0 ? .min : .max)
        #else
        return .min
        #endif
    }
    return Int32(value)
}

extension WebCore {
    /// The smallest IntRect that contains the CGRect.
    @cxx
    @implementation
    public static func enclosingIntRect(_ rect: CGRect) -> WebCore.IntRect {
        let left = cxxIntConversion(Swift.Float(rect.origin.x).rounded(.down))
        let top = cxxIntConversion(Swift.Float(rect.origin.y).rounded(.down))
        let right = cxxIntConversion(Swift.Float(rect.maxX).rounded(.up))
        let bottom = cxxIntConversion(Swift.Float(rect.maxY).rounded(.up))
        // The C++ wraps here, as an IntRect from saturated edges does: a rect wider than Int32 gets a wrong size.
        return WebCore.IntRect(left, top, right &- left, bottom &- top)
    }
}

// MARK: Transforms

// AffineTransform's operator CGAffineTransform(), which TransformationMatrix's forwards to with its affine part.
// swift-format-ignore: AlwaysUseLowerCamelCase
@cxx
@implementation
func CGRendererAffineTransformOf(_ transform: WebCore.AffineTransform) -> CGAffineTransform {
    CGAffineTransform(
        a: CGFloat(transform.a()),
        b: CGFloat(transform.b()),
        c: CGFloat(transform.c()),
        d: CGFloat(transform.d()),
        tx: CGFloat(transform.e()),
        ty: CGFloat(transform.f())
    )
}

// MARK: Lines for text

// WTF::truncateDoubleToInt32(), which converts as the processor does where the value is out of range.
private func cxxTruncateDoubleToInt32(_ value: Double) -> Int32 {
    if value.isNaN || value >= 2_147_483_648 || value <= -2_147_483_649 {
        #if arch(arm64)
        return value.isNaN ? 0 : (value < 0 ? .min : .max)
        #else
        return .min
        #endif
    }
    return Int32(value)
}

// The rect of a line for text, snapped to device pixels away from the text unless printing; a context that scales the
// text down also gets its color's alpha multiplied, which keeps the line from overwhelming the text.
private func lineBoundsAndAntialiasingModeForText(
    _ transform: WebCore.AffineTransform,
    _ rect: borrowing WebCore.FloatRect,
    _ printing: Bool,
    _ color: inout WebCore.Color
) -> WebCore.FloatRect {
    var origin = rect.location()
    let thickness = rect.height() < 0.5 ? Swift.Float(0.5) : rect.height()
    if printing {
        return WebCore.FloatRect(origin, WebCore.FloatSize(rect.width(), thickness))
    }

    // Just compute scale in x dimension, assuming x and y scales are equal.
    let scale = Swift.Float(transform.b() != 0 ? hypot(transform.a(), transform.b()) : transform.a())
    if scale < 1.0 {
        // This code always draws a line that is at least one-pixel line high, which tends to visually overwhelm text at
        // small scales. To counter this effect, an alpha is applied to the underline color when text is at small scales.
        let minimumUnderlineAlpha: Swift.Float = 0.4
        let shade = scale > minimumUnderlineAlpha ? scale : minimumUnderlineAlpha
        color = color.colorWithAlphaMultipliedBy(shade)
    }

    let devicePoint = transform.mapPoint(rect.location())
    // Visual overflow might occur here due to integral roundf/floorf/ceilf. visualOverflowForDecorations adjusts the
    // overflow value for underline decoration.
    if let inverse = transform.inverse().value {
        // Snap away from the decorated text (toward increasing local y).
        let snappedDeviceY = transform.d() < 0 ? devicePoint.y().rounded(.down) : devicePoint.y().rounded(.up)
        origin = inverse.mapPoint(
            WebCore.FloatPoint(devicePoint.x().rounded(.toNearestOrAwayFromZero), snappedDeviceY)
        )
    }
    return WebCore.FloatRect(origin, WebCore.FloatSize(rect.width(), thickness))
}

extension WebCore {
    /// GraphicsContext::computeLineBoundsAndAntialiasingModeForText(): the line's rect, and the color adjusted for it.
    @cxx
    @implementation
    public static func computeLineBoundsAndAntialiasingModeForText(
        _ transform: WebCore.AffineTransform,
        _ rect: WebCore.FloatRect,
        _ printing: Bool,
        _ color: WebCore.Color
    ) -> WebCore.LineBoundsAndColor {
        var adjusted = color
        let bounds = lineBoundsAndAntialiasingModeForText(transform, rect, printing, &adjusted)
        var result = WebCore.LineBoundsAndColor()
        result.bounds = bounds
        result.color = adjusted
        return result
    }
}

/// GraphicsContext::computeRectsAndStrokeColorForLinesForText(): the rects of the lines for the segments.
///
/// Solid, or dashes the line's height (dotted) or twice it (dashed), and a second row below them for double lines; the
/// context's stroke color adjusted for the lines. No rects for no segments or an empty line.
private func rectsAndStrokeColorForLinesForText(
    _ transform: WebCore.AffineTransform,
    _ strokeColor: WebCore.Color,
    _ point: WebCore.FloatPoint,
    _ thickness: Swift.Float,
    _ lineSegments: borrowing Span<WebCore.FloatSegment>,
    _ isPrinting: Bool,
    _ doubleLines: Bool,
    _ strokeStyle: WebCore.StrokeStyle
) -> WebCore.RectsAndStrokeColor {
    var result = WebCore.RectsAndStrokeColor()
    if lineSegments.isEmpty {
        return result
    }
    result.strokeColor = strokeColor
    let bounds = lineBoundsAndAntialiasingModeForText(
        transform,
        WebCore.FloatRect(point, WebCore.FloatSize(lineSegments[lineSegments.count - 1].end, thickness)),
        isPrinting,
        &result.strokeColor
    )
    if bounds.isEmpty() {
        return result
    }

    result.rects.reserveInitialCapacity((doubleLines ? 2 : 1) * lineSegments.count)

    func makeRect(_ x: Swift.Float, _ y: Swift.Float, _ width: Swift.Float, _ height: Swift.Float) -> CGRect {
        CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
    }

    var dashWidth: Swift.Float = 0
    switch strokeStyle {
    case .DottedStroke:
        dashWidth = bounds.height()
    case .DashedStroke:
        dashWidth = 2 * bounds.height()
    default:
        break
    }

    if dashWidth != 0 {
        for index in lineSegments.indices {
            let left = lineSegments[index].begin
            let width = lineSegments[index].end - left
            let doubleWidth = 2 * dashWidth
            let quotient = cxxTruncateDoubleToInt32(Double(left / doubleWidth))
            let startOffset = left - Swift.Float(quotient) * doubleWidth
            let effectiveLeft = left + startOffset
            let startParticle = cxxTruncateDoubleToInt32(Double((effectiveLeft / doubleWidth).rounded(.down)))
            let endParticle = cxxTruncateDoubleToInt32(Double(((left + width) / doubleWidth).rounded(.up)))

            var j = startParticle
            while j < endParticle {
                var actualDashWidth = dashWidth
                var dashStart = bounds.x() + Swift.Float(j) * doubleWidth

                if j == startParticle && startOffset > 0 && startOffset < dashWidth {
                    actualDashWidth -= startOffset
                    dashStart += startOffset
                }

                if j == endParticle &- 1 {
                    let remainingWidth = left + width - (Swift.Float(j) * doubleWidth)
                    if remainingWidth < dashWidth {
                        actualDashWidth = remainingWidth
                    }
                }

                result.rects.append(consuming: makeRect(dashStart, bounds.y(), actualDashWidth, bounds.height()))
                j += 1
            }
        }
    } else {
        for index in lineSegments.indices {
            let segment = lineSegments[index]
            result.rects.append(
                consuming: makeRect(bounds.x() + segment.begin, bounds.y(), segment.end - segment.begin, bounds.height())
            )
        }
    }
    if doubleLines {
        // The space between double underlines is equal to the height of the underline.
        let y = bounds.y() + 2 * bounds.height()
        for index in lineSegments.indices {
            let segment = lineSegments[index]
            result.rects.append(
                consuming: makeRect(bounds.x() + segment.begin, y, segment.end - segment.begin, bounds.height())
            )
        }
    }
    return result
}

// swift-format-ignore
/// GraphicsContext::computeRectsAndStrokeColorForLinesForText(), for C++: the segments come in as the caller's span.
///
/// `segments` is the caller's `std::span` of the line's segments. The caller owns it and keeps it allocated, at its
/// length, for the call. Nothing else writes it while the span exists, from any thread or code path, and the C++ this
/// calls (the context's transform and stroke color) doesn't touch it. Its elements are `FloatSegment`s of two floats,
/// which have no invalid bit patterns. It is converted once, at entry, and not stored or returned.
///
/// `strokeColor` is borrowed. It is the Color that GraphicsContext::computeRectsAndStrokeColorForLinesForText()
/// holds as a stack local and passes by const reference, so it lives, unchanged, until the call returns. The Swift only copies
/// it into the result and calls no C++ that could reach it, the caller's stack local, from any other thread or code path.
///
/// FIXME: Receive the span safely once Swift can (rdar://186723514).
@_expose(Cxx)
internal func computeRectsAndStrokeColorForLinesForText(
    _ transform: WebCore.AffineTransform,
    _ strokeColor: WebCore.Color,
    _ point: WebCore.FloatPoint,
    _ thickness: Swift.Float,
    _ segments: WebCore.LineSegmentSpan,
    _ isPrinting: Bool,
    _ doubleLines: Bool,
    _ strokeStyle: WebCore.StrokeStyle
) -> WebCore.RectsAndStrokeColor {
    rectsAndStrokeColorForLinesForText(
        transform,
        strokeColor,
        point,
        thickness,
        unsafe Span<WebCore.FloatSegment>(_unsafeCxxSpan: segments),
        isPrinting,
        doubleLines,
        strokeStyle
    )
}

// MARK: Focus rings

// GraphicsContextCG::drawFocusRing()'s style: the platform's focus ring in the color, its radius scaled, accumulating so
// that it doesn't overpaint a focus ring already drawn.
// swift-format-ignore: AlwaysUseLowerCamelCase
func CGRendererCreateFocusRingStyle(_ color: CGColor?, _ radiusScale: CGFloat) -> CGStyle? {
    var style = platformFocusRingStyle()
    // radiusScale covers CSS zoom / page zoom (Cmd+/-), and page scale (pinch-to-zoom), canvas transforms and so on.
    style.radius *= radiusScale

    // We want to respect the CGContext clipping and also not overpaint any existing focus ring. The way to do this is set
    // accumulate to -1. According to CoreGraphics, the reasoning for this behavior has been lost in time.
    style.accumulate = -1
    return createFocusRingStyle(style, color)
}

private func platformFocusRingStyle() -> CGFocusRingStyle {
    #if WTF_PLATFORM_MAC
    var style = CGFocusRingStyle()
    // The call fills the style, a local that the pointer is valid for during the call, and keeps no pointer.
    _ = unsafe NSInitializeCGFocusRingStyleForTime(.only, &style, Double.greatestFiniteMagnitude)
    return style
    #else
    // UIKit is soft linked, which C++ keeps.
    return CGRendererPlatformFocusRingStyle()
    #endif
}

private func createFocusRingStyle(_ style: CGFocusRingStyle, _ color: CGColor?) -> CGStyle? {
    var style = style
    // CGStyleCreateFocusRingWithColor reads the local style during the call and keeps no pointer to it.
    return unsafe CGStyleCreateFocusRingWithColor(&style, color)
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
