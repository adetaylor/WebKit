// Copyright (C) 2003-2021 Apple Inc. All rights reserved.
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

public import CoreGraphics
public import WebCore_Private.Core.CGRendererBoundaryTypes
import Synchronization
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.Color
import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.ColorSpaceCG
import WebCore_Private.Core.ColorSpaceName
import WebCore_Private.Core.PixelBufferSwiftBridge

private func componentsOf(_ color: CGColor) -> [CGFloat] {
    color.components ?? []
}

// SRGBA<float> to SRGBA<uint8_t>, after makeFromComponentsClamping(): std::clamp() to [0, 1], which keeps a NaN, then
// lround(value * 255), which gives 0 for a NaN.
private func clampedByte(_ component: Float) -> UInt32 {
    let clamped = component < 0 ? 0 : (1 < component ? 1 : component)
    let scaled = (clamped * 255).rounded(.toNearestOrAwayFromZero)
    return scaled.isNaN ? 0 : UInt32(scaled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The PackedColor::RGBA value of roundAndClampToSRGBALossy(color).
@_expose(Cxx)
public func CGRendererRoundAndClampToSRGBALossy(_ color: CGColor) -> UInt32 {
    // FIXME: Interpreting components of a color in an arbitrary color space
    // as sRGB could be wrong, not just lossy.

    let components = componentsOf(color)
    let red: Float
    let green: Float
    let blue: Float
    let alpha: Float
    switch components.count {
    case 2:
        let gray = Float(components[0])
        (red, green, blue, alpha) = (gray, gray, gray, Float(components[1]))
    case 4:
        red = Float(components[0])
        green = Float(components[1])
        blue = Float(components[2])
        alpha = Float(components[3])
    default:
        assertionFailure()
        (red, green, blue, alpha) = (0, 0, 0, 0)
    }

    return clampedByte(red) << 24 | clampedByte(green) << 16 | clampedByte(blue) << 8 | clampedByte(alpha)
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The components and color space Color::createAndLosslesslyConvertToSupportedColorSpace() makes a Color from, of a color that isn't null.
@_expose(Cxx)
public func CGRendererLosslesslyConvertedColorComponentsOf(_ color: CGColor) -> CGRendererColorComponents {
    // FIXME: This should probably use ExtendedSRGBA rather than XYZ_D50, as it is a more commonly used color space and just as expressive.
    let converted = CGRendererTransformColorToXYZD50(color)
    assert(converted.succeeded)

    return CGRendererColorComponents(
        components: (Float(converted.c1), Float(converted.c2), Float(converted.c3), Float(color.alpha)),
        colorSpace: .init(.XYZ_D50)
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// The components and color space Color::createAndPreserveColorSpace() makes a Color from.
///
/// The color space is none when there is no color. A color that doesn't have 4 components, or whose color space has no
/// ColorSpaceName, is converted.
@_expose(Cxx)
public func CGRendererPreservedColorComponentsOf(_ color: CGColor?) -> CGRendererColorComponents {
    guard let color else {
        return CGRendererColorComponents(components: (0, 0, 0, 0), colorSpace: .init())
    }

    let components = componentsOf(color)
    let colorSpace = WebCore.colorSpaceForCGColorSpace(color.colorSpace)
    guard components.count == 4, Optional(fromCxx: colorSpace) != nil else {
        return CGRendererLosslesslyConvertedColorComponentsOf(color)
    }

    return CGRendererColorComponents(
        components: (Float(components[0]), Float(components[1]), Float(components[2]), Float(components[3])),
        colorSpace: colorSpace
    )
}

// The fast path's color spaces, which the Cocoa platforms always enable DESTINATION_COLOR_SPACE_DISPLAY_P3 for.
private let fastPathColorSpaceNames: [WebCore.ColorSpaceName] = [.SRGB, .LinearSRGB, .DisplayP3, .LinearDisplayP3]

private func cgColorSpace(for name: WebCore.ColorSpaceName) -> CGColorSpace? {
    colorSpaceNames.first(where: { $0.name == name })?.colorSpace
}

private func convertToCGCompatibleComponents(
    _ colorSpace: WebCore.ColorSpaceName,
    _ components: CGRendererFloatColorComponents
) -> (CGColorSpace?, CGRendererFloatColorComponents) {
    // Some CG ports don't support all the color spaces required and return
    // nullptr for unsupported color spaces. In those cases, we eagerly convert
    // the color into either extended sRGB or normal sRGB, if extended sRGB is
    // not supported.

    if let cgColorSpace = cgColorSpace(for: colorSpace) {
        return (cgColorSpace, components)
    }

    let componentsConvertedToFallbackColorSpace = WebCore.convertAndResolveColorComponents(
        colorSpace,
        components,
        WebCore.ColorSpaceName.ExtendedSRGB
    )
    return (WebCore.extendedSRGBColorSpaceSingleton(), componentsConvertedToFallbackColorSpace)
}

private func createCGColor(_ color: WebCore.Color) -> CGColor? {
    let colorSpaceAndComponents = color.colorSpaceAndResolvedColorComponents()
    let (cgColorSpace, components) = convertToCGCompatibleComponents(
        colorSpaceAndComponents.first,
        colorSpaceAndComponents.second
    )

    return CGRendererCreateColor(cgColorSpace, components[0], components[1], components[2], components[3])
}

private func createCGColorInDestinationStandardRange(_ color: WebCore.Color, _ colorSpace: CGColorSpace) -> CGColor? {
    let clampingSpace: WebCore.ColorSpaceName = colorSpace.isWideGamutRGB ? .DisplayP3 : .SRGB
    let components = color.toResolvedColorComponentsInColorSpace(clampingSpace)

    return CGRendererCreateColor(cgColorSpace(for: clampingSpace), components[0], components[1], components[2], components[3])
}

extension WebCore {
    /// The components of a color in a color space, converted to another.
    @cxx
    @implementation
    public static func platformConvertColorComponents(
        _ inputColorSpace: WebCore.ColorSpaceName,
        _ inputColorComponents: CGRendererFloatColorComponents,
        _ outputColorSpace: WebCore.ColorSpace
    ) -> CGRendererFloatColorComponents {
        let (cgInputColorSpace, cgCompatibleComponents) = convertToCGCompatibleComponents(inputColorSpace, inputColorComponents)
        let cgOutputColorSpace: CGColorSpace = WebCore.platformColorSpace(outputColorSpace)
        if cgInputColorSpace === cgOutputColorSpace {
            return cgCompatibleComponents
        }

        // Fast path: use built-in conversion for well-known destination color spaces.
        for name in fastPathColorSpaceNames where CGColorSpaceEqualToColorSpace(cgOutputColorSpace, cgColorSpace(for: name)) {
            return WebCore.convertAndResolveColorComponents(inputColorSpace, inputColorComponents, name)
        }

        // Slow path: fall back to CoreGraphics caching the transform to avoid
        // recreating the CGColorTransform on every call.
        return CGRendererTransformColorComponents(cgInputColorSpace, cgOutputColorSpace, cgCompatibleComponents)
    }
}

/// The most recently used CGColors of at most 32, the least recently used first, as WTF::TinyLRUCache keeps them.
///
/// A color that can't be made isn't kept.
private struct CGColorLRUCache<Key> {
    private var entries: [(key: Key, color: CGColor)] = []

    mutating func color(for key: Key, isEqual: (Key, Key) -> Bool, create: () -> CGColor?) -> CGColor? {
        if let index = entries.firstIndex(where: { isEqual($0.key, key) }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.color
        }
        guard let color = create() else {
            return nil
        }
        if entries.count == 32 {
            entries.removeFirst()
        }
        entries.append((key: key, color: color))
        return color
    }
}

private struct CGColorInDestinationStandardRangeKey {
    let color: WebCore.Color
    let colorSpace: CGColorSpace
}

private let cachedCGColors = Mutex(CGColorLRUCache<WebCore.Color>())
private let cachedCGColorsInDestinationStandardRange = Mutex(CGColorLRUCache<CGColorInDestinationStandardRangeKey>())
// Black, white and transparent black are kept for good, as the most used colors.
private let pinnedCGColors = Mutex<[UInt32: CGColor]>([:])

// swift-format-ignore: AlwaysUseLowerCamelCase
/// cachedCGColor() of a color.
@_expose(Cxx)
func CGRendererCopyCachedCGColor(_ color: consuming WebCore.Color) -> CGColor? {
    let key = copy color
    if let packed = Optional(fromCxx: key.tryGetAsPackedInline())?.value,
        packed == 0 || packed == 0x0000_00FF || packed == 0xFFFF_FFFF
    {
        return pinnedCGColors.withLock { colors in
            if let pinned = colors[packed] {
                return pinned
            }
            let created = createCGColor(key)
            colors[packed] = created
            return created
        }
    }
    return cachedCGColors.withLock { cache in
        cache.color(for: key, isEqual: { $0 == $1 }, create: { createCGColor(key) })
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// cachedCGColorInDestinationStandardRange() of a color and the color space it is for.
@_expose(Cxx)
func CGRendererCopyCachedCGColorInDestinationStandardRange(
    _ color: consuming WebCore.Color,
    _ colorSpace: consuming WebCore.ColorSpace
) -> CGColor? {
    if Optional(fromCxx: color.tryGetAsPackedInline()) != nil {
        return CGRendererCopyCachedCGColor(copy color)
    }
    let key = CGColorInDestinationStandardRangeKey(
        color: copy color,
        colorSpace: WebCore.platformColorSpace(colorSpace)
    )
    return cachedCGColorsInDestinationStandardRange.withLock { cache in
        cache.color(
            for: key,
            isEqual: { $0.color == $1.color && $0.colorSpace == $1.colorSpace },
            create: { createCGColorInDestinationStandardRange(color, key.colorSpace) }
        )
    }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
