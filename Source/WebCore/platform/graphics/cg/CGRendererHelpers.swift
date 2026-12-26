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

// Optional(fromCxx:) comes from Cxx.
private import Cxx
import CoreGraphics
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.FilterEffectView
import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.NativeImage
import WebCore_Private.Core.RenderingMode

// The context's interpolation quality, the default for no context.
@cxx
@implementation
func coreInterpolationQuality(_ context: CGContext?) -> WebCore.InterpolationQuality {
    guard let context else {
        return .Default
    }
    switch context.interpolationQuality {
    case .default:
        return .Default
    case .none:
        return .DoNotInterpolate
    case .low:
        return .Low
    case .medium:
        return .Medium
    case .high:
        return .High
    @unknown default:
        return .Default
    }
}

// The context's rendering mode: an IOSurface context, or a layer's context of unknown type, is accelerated.
@cxx
@implementation
func renderingModeForCGContext(_ context: CGContext?, _ isLayerContext: Bool) -> WebCore.RenderingMode {
    guard let context else {
        return .Unaccelerated
    }
    let type = CGContextGetType(context)
    if type == kCGContextTypeIOSurface || (isLayerContext && type == kCGContextTypeUnknown) {
        return .Accelerated
    }
    if type == kCGContextTypePDF {
        return .PDFDocument
    }
    return .Unaccelerated
}

// Safety: SRGB() returns a reference to a color space that lives for the process, which is copied out.
private func sRGBColorSpace() -> WebCore.ColorSpace {
    #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
    return unsafe WebCore.ColorSpace.SRGB().pointee
    #else
    return unsafe WebCore.ColorSpace.__SRGBUnsafe().pointee
    #endif
}

// Safety: CGIOSurfaceContextGetColorSpace() follows the Get rule: the context owns the color space, which this reference retains.
// It is called only on an IOSurface context, which the guard below ensures.
private func ioSurfaceColorSpace(of context: CGContext) -> CGColorSpace? {
    guard CGContextGetType(context) == kCGContextTypeIOSurface else {
        return nil
    }
    return unsafe CGIOSurfaceContextGetColorSpace(context)?.takeUnretainedValue()
}

// An IOSurface context's color space, read by the one member above; GraphicsContextCGCapture's stream header uses it too.
func cgRendererIOSurfaceColorSpace(of context: CGContext) -> CGColorSpace? {
    ioSurfaceColorSpace(of: context)
}

// The color space a context draws in, or sRGB where it has none; CG's SPI gives an IOSurface context's.
// swift-format-ignore: AlwaysUseLowerCamelCase
@cxx
@implementation
func CGRendererContextColorSpace(_ context: CGContext?) -> WebCore.ColorSpace {
    guard let context else {
        return sRGBColorSpace()
    }
    // FIXME: Need to handle kCGContextTypePDF.
    let colorSpace: CGColorSpace?
    switch CGContextGetType(context) {
    case kCGContextTypeIOSurface:
        colorSpace = ioSurfaceColorSpace(of: context)
    case kCGContextTypeBitmap:
        colorSpace = context.colorSpace
    default:
        colorSpace = context.colorSpace
    }
    guard let colorSpace else {
        return sRGBColorSpace()
    }
    return WebCore.filterEffectColorSpace(colorSpace)
}

// Whether drawing into the context may be deferred: not into a bitmap context, nor without a context.
@cxx
@implementation
func isDeferredForCGContext(_ context: CGContext?) -> Bool {
    guard let context, CGContextGetType(context) != kCGContextTypeBitmap else {
        return false
    }
    // Other CGContexts are deferred (iosurface, display list) or potentially deferred.
    return true
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The facts with the color matrix that inverts the image for an accessibility color mode.
///
/// The matrix is added where the options invert the image (GraphicsContextCG::drawNativeImage() and RemoteCGRenderer).
/// Public, as its C++ declaration is exported.
@cxx
@implementation
public func CGRendererInvertedImageFacts(
    _ nativeImage: borrowing WebCore.NativeImage,
    _ sourceRect: WebCore.FloatRect,
    _ options: WebCore.RasterDrawingOptions,
    _ facts: CGRendererImageFacts
) -> CGRendererImageFacts {
    #if HAVE_CGSTYLE_COLORMATRIX_BLUR
    var facts = facts
    facts.invertsContent = false
    if let matrix = Optional(fromCxx: CGRendererAXInvertColorMatrix(nativeImage, sourceRect, options)) {
        facts.invertsContent = true
        facts.invertColorMatrix = matrix
    }
    #endif
    return facts
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// What the renderer's drawNativeImage() takes of an image draw's options (GraphicsContextCG and RemoteCGRenderer): an
/// image that draws HDR content limits its dynamic range when the limit is standard.
///
/// Public, as its C++ declaration is exported.
@cxx
@implementation
public func CGRendererImageOptionsFor(_ options: WebCore.RasterDrawingOptions) -> CGRendererImageOptions {
    var imageOptions = CGRendererImageOptions()
    imageOptions.compositeOperator = options.compositeOperator()
    imageOptions.blendMode = options.blendMode()
    imageOptions.interpolationQuality = options.interpolationQuality()
    imageOptions.orientation = options.orientation().orientation().rawValue
    imageOptions.headroom = options.headroom().headroom
    let dynamicRangeLimit = options.dynamicRangeLimit().value()
    imageOptions.dynamicRangeLimit = dynamicRangeLimit
    #if HAVE_SUPPORT_HDR_DISPLAY_APIS
    imageOptions.limitsDynamicRange =
        dynamicRangeLimit == WebCore.PlatformDynamicRangeLimit.standard().value() && options.drawsHDRContent() == .Yes
    #endif
    #if ASSERT_ENABLED
    // Only GraphicsContextCGCapture reads it, so a Release build leaves it false.
    imageOptions.drawsHDRContent = options.drawsHDRContent() == .Yes
    #endif
    return imageOptions
}

extension WebCore {
    /// The context's CTM in base space.
    @cxx
    @implementation
    static func getUserToBaseCTM(_ context: CGContext?) -> CGAffineTransform {
        // swift-format-ignore: NeverForceUnwrap
        let context = context!
        return context.ctm.concatenating(CGContextGetBaseCTM(context).inverted())
    }

    /// The smallest or the largest singular value of the transform.
    @cxx
    @implementation
    static func singularValue(_ userToBaseCTM: CGAffineTransform, _ selection: WebCore.SingularValueSelection) -> CGFloat {
        let a = userToBaseCTM.a * userToBaseCTM.a + userToBaseCTM.b * userToBaseCTM.b
        let b = userToBaseCTM.a * userToBaseCTM.c + userToBaseCTM.b * userToBaseCTM.d
        let d = userToBaseCTM.c * userToBaseCTM.c + userToBaseCTM.d * userToBaseCTM.d
        var discriminant = (4 * b * b + (a - d) * (a - d)).squareRoot()
        if selection == .Smallest {
            discriminant = -discriminant
        }
        return (0.5 * ((a + d) + discriminant)).squareRoot()
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The raw value of the text drawing mode flags.
///
/// Public, as its C++ declaration is exported.
@cxx
@implementation
public func CGRendererTextDrawingModeValue(_ mode: WebCore.TextDrawingModeFlags) -> UInt8 {
    mode.toRaw()
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// GraphicsContextCG::boundsIncludingDropShadow() of a drop shadow of the offset and radius.
///
/// Public, as its C++ declaration is exported.
@cxx
@implementation
public func CGRendererBoundsIncludingDropShadow(
    _ context: CGContext,
    _ offsetWidth: Float,
    _ offsetHeight: Float,
    _ radius: Float,
    _ shadowsIgnoreTransforms: Bool,
    _ bounds: CGRect
) -> CGRect {
    let boundsRect = DropShadowRect(bounds)
    let ctm = WebCore.getUserToBaseCTM(context)
    let userToBaseCTM = DropShadowTransform(ctm)
    guard let baseToUserCTM = userToBaseCTM.inverse() else {
        return boundsRect.cgRect
    }

    let (offset, blurRadius) = baseSpaceDropShadow(
        offsetWidth,
        offsetHeight,
        radius,
        ctm,
        shadowsIgnoreTransforms
    )

    // CG blurs shadows with a standard deviation of half the blur radius, and bounds the
    // result at 2.8 standard deviations plus a pixel.
    let baseSpaceBounds = userToBaseCTM.mapRect(boundsRect)
    var shadowBounds = baseSpaceBounds
    shadowBounds.x += Float(offset.width)
    shadowBounds.y += Float(offset.height)
    shadowBounds.inflate(Float(1.4 * blurRadius + 1))
    return baseToUserCTM.mapRect(baseSpaceBounds.united(shadowBounds)).cgRect
}

private func scaledBlurRadius(_ blurRadius: CGFloat, _ userToBaseCTM: CGAffineTransform, _ shadowsIgnoreTransforms: Bool) -> CGFloat {
    var radius = blurRadius
    if !shadowsIgnoreTransforms {
        radius *= WebCore.singularValue(userToBaseCTM, .Smallest)
    }
    // Extreme "blur" values can make text drawing crash or take crazy long times, so clamp
    return 1000 < radius ? 1000 : radius
}

private func baseSpaceDropShadow(
    _ offsetWidth: Float,
    _ offsetHeight: Float,
    _ radius: Float,
    _ userToBaseCTM: CGAffineTransform,
    _ shadowsIgnoreTransforms: Bool
) -> (offset: CGSize, blurRadius: CGFloat) {
    var offset = CGSize(width: CGFloat(offsetWidth), height: CGFloat(offsetHeight))
    if !shadowsIgnoreTransforms {
        // CGSizeApplyAffineTransform(), in Swift's arithmetic.
        offset = CGSize(
            width: userToBaseCTM.a * offset.width + userToBaseCTM.c * offset.height,
            height: userToBaseCTM.b * offset.width + userToBaseCTM.d * offset.height
        )
    }
    return (offset, scaledBlurRadius(CGFloat(radius), userToBaseCTM, shadowsIgnoreTransforms))
}

// FloatRect, which narrows a CGRect to float.
private struct DropShadowRect {
    var x: Float
    var y: Float
    var width: Float
    var height: Float

    init(x: Float, y: Float, width: Float, height: Float) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    init(_ rect: CGRect) {
        self.init(x: Float(rect.origin.x), y: Float(rect.origin.y), width: Float(rect.size.width), height: Float(rect.size.height))
    }

    var cgRect: CGRect { CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height)) }
    var maxX: Float { x + width }
    var maxY: Float { y + height }
    var isEmpty: Bool { width <= 0 || height <= 0 }

    // FloatRect::inflate(float).
    mutating func inflate(_ delta: Float) {
        x -= delta
        width = width + delta + delta
        y -= delta
        height = height + delta + delta
    }

    // unionRect(): an empty rect does not extend the other.
    func united(_ other: DropShadowRect) -> DropShadowRect {
        if other.isEmpty {
            return self
        }
        if isEmpty {
            return other
        }
        let minX = other.x < x ? other.x : x
        let minY = other.y < y ? other.y : y
        let maxX = maxX < other.maxX ? other.maxX : maxX
        let maxY = maxY < other.maxY ? other.maxY : maxY
        return DropShadowRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// AffineTransform's arithmetic, in Double as the C++ does it.
private struct DropShadowTransform {
    var a: Double
    var b: Double
    var c: Double
    var d: Double
    var e: Double
    var f: Double

    init(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        (self.a, self.b, self.c, self.d, self.e, self.f) = (a, b, c, d, e, f)
    }

    init(_ t: CGAffineTransform) {
        self.init(Double(t.a), Double(t.b), Double(t.c), Double(t.d), Double(t.tx), Double(t.ty))
    }

    var isIdentityOrTranslation: Bool { a == 1 && b == 0 && c == 0 && d == 1 }

    func inverse() -> DropShadowTransform? {
        if isIdentityOrTranslation {
            return DropShadowTransform(1, 0, 0, 1, -e, -f)
        }
        let determinant = a * d - b * c
        if !determinant.isNormal {
            return nil
        }
        return DropShadowTransform(
            d / determinant,
            -b / determinant,
            -c / determinant,
            a / determinant,
            (c * f - d * e) / determinant,
            (b * e - a * f) / determinant
        )
    }

    // AffineTransform::mapRect(): the bounds of the mapped corners, each narrowed to float.
    func mapRect(_ rect: DropShadowRect) -> DropShadowRect {
        if isIdentityOrTranslation {
            return DropShadowRect(x: rect.x + Float(e), y: rect.y + Float(f), width: rect.width, height: rect.height)
        }
        let left = Double(rect.x)
        let top = Double(rect.y)
        let right = Double(rect.maxX)
        let bottom = Double(rect.maxY)
        let aLeft = a * left
        let aRight = a * right
        let bLeft = b * left
        let bRight = b * right
        let cTop = c * top
        let cBottom = c * bottom
        let dTop = d * top
        let dBottom = d * bottom
        let x1 = Float(aLeft + cTop + e)
        let y1 = Float(bLeft + dTop + f)
        let x2 = Float(aRight + cTop + e)
        let y2 = Float(bRight + dTop + f)
        let x3 = Float(aRight + cBottom + e)
        let y3 = Float(bRight + dBottom + f)
        let x4 = Float(aLeft + cBottom + e)
        let y4 = Float(bLeft + dBottom + f)
        let minX = Self.smaller(Self.smaller(x1, x2), Self.smaller(x3, x4))
        let minY = Self.smaller(Self.smaller(y1, y2), Self.smaller(y3, y4))
        let maxX = Self.larger(Self.larger(x1, x2), Self.larger(x3, x4))
        let maxY = Self.larger(Self.larger(y1, y2), Self.larger(y3, y4))
        return DropShadowRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // std::min() and std::max().
    private static func smaller(_ a: Float, _ b: Float) -> Float { b < a ? b : a }
    private static func larger(_ a: Float, _ b: Float) -> Float { a < b ? b : a }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
