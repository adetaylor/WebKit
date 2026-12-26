// Copyright (C) 2009 Dirk Schulze <krit@webkit.org>
// Copyright (C) Research In Motion Limited 2010. All rights reserved.
// Copyright (C) 2013 Google Inc. All rights reserved.
// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.BoxExtents
import WebCore_Private.Core.Color
import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.Filter
import WebCore_Private.Core.FilterEffectGeometry
import WebCore_Private.Core.FilterEffectView
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.ImageBuffer
import WebCore_Private.Core.ShadowBlur

extension WebCore.Filter {
    /// Filter::scaledByFilterScale(): the rect scaled by the filter scale.
    @cxx
    @implementation
    func scaledByFilterScale(_ rect: WebCore.FloatRect) -> WebCore.FloatRect {
        var scaledRect = rect
        scaledRect.scale(m_geometry.scale)
        return scaledRect
    }

    /// Filter::clampFilterRegionIfNeeded(): scales the filter down when its scaled region is too large for an image buffer.
    @cxx
    @implementation
    func clampFilterRegionIfNeeded() -> Bool {
        let scaledFilterRegion = scaledByFilterScale(m_geometry.filterRegion)
        let clamping = WebCore.ImageBuffer.sizeNeedsClamping(scaledFilterRegion.size(), WebCore.FloatSize(1, 1))
        guard let clampingScale = Optional(fromCxx: clamping) else {
            return false
        }
        let scale = m_geometry.scale
        let width = scale.width() * clampingScale.width()
        let height = scale.height() * clampingScale.height()
        m_geometry.scale = WebCore.FloatSize(width, height)
        return true
    }

    /// Filter::setFilterRenderingModes(): the supported modes of the preferred ones, with Software added.
    @cxx
    @implementation
    public func setFilterRenderingModes(_ preferredFilterRenderingModes: WebCore.FilterRenderingModes) {
        let modes = supportedFilterRenderingModes(preferredFilterRenderingModes)
        let rawModes = filterRenderingModesIncludingSoftware(modes.toRaw())
        m_filterRenderingModes = WebCore.FilterRenderingModes.fromRaw(rawModes)
    }

    /// Filter::renderingMode(): Accelerated when the filter's modes contain it, Unaccelerated otherwise.
    ///
    /// The C++ ASSERT that the modes then contain Software is a precondition under ASSERT_ENABLED, since Swift's assert()
    /// is not compiled in an optimized build.
    @cxx
    @implementation
    func renderingMode() -> WebCore.RenderingMode {
        if (m_filterRenderingModes.toRaw() & WebCore.FilterRenderingMode.Accelerated.rawValue) != 0 {
            return .Accelerated
        }
        #if ASSERT_ENABLED
        precondition((m_filterRenderingModes.toRaw() & WebCore.FilterRenderingMode.Software.rawValue) != 0)
        #endif
        return .Unaccelerated
    }
}

extension WebCore.FilterOutsets {
    /// FilterOutsets::intOutsets(), which C++ hides from Swift: the four edges as an IntOutsets.
    func intOutsets() -> WebCore.IntOutsets {
        var result = WebCore.IntOutsets()
        result.setTop(top)
        result.setRight(right)
        result.setBottom(bottom)
        result.setLeft(left)
        return result
    }
}

extension WebCore {
    /// filterColorComponents(): a color's components in an effect's operating color space.
    @cxx
    @implementation
    public static func filterColorComponents(_ color: WebCore.Color, _ colorSpace: WebCore.ColorSpace) -> WebCore.FilterColorComponents {
        let components = color.toResolvedColorComponentsInColorSpace(colorSpace)
        return WebCore.FilterColorComponents(red: components[0], green: components[1], blue: components[2], alpha: components[3])
    }

    /// filterEffectGeometryValues(): the x, y, width and height a primitive sets, 0 for those it doesn't.
    @cxx
    @implementation
    public static func filterEffectGeometryValues(_ geometry: WebCore.OptionalFilterEffectGeometry) -> WebCore.FilterEffectGeometryValues {
        var values = WebCore.FilterEffectGeometryValues()
        guard let geometry = Optional(fromCxx: geometry) else {
            return values
        }
        let x = Optional(fromCxx: geometry.x())
        let y = Optional(fromCxx: geometry.y())
        let width = Optional(fromCxx: geometry.width())
        let height = Optional(fromCxx: geometry.height())
        values.boundaries = WebCore.FloatRect(x ?? 0, y ?? 0, width ?? 0, height ?? 0)
        values.hasGeometry = true
        values.hasX = x != nil
        values.hasY = y != nil
        values.hasWidth = width != nil
        values.hasHeight = height != nil
        return values
    }

    /// shadowBlurSize(): a size as ShadowBlur's Swift takes it.
    @cxx
    @implementation
    public static func shadowBlurSize(_ size: WebCore.FloatSize) -> WebCore.ShadowBlurSize {
        WebCore.ShadowBlurSize(width: size.width(), height: size.height())
    }

    /// shadowBlurRect(): a rect as ShadowBlur's Swift takes it.
    @cxx
    @implementation
    public static func shadowBlurRect(_ rect: WebCore.FloatRect) -> WebCore.ShadowBlurRect {
        WebCore.ShadowBlurRect(x: rect.x(), y: rect.y(), width: rect.width(), height: rect.height())
    }
}

extension WebCore {
    /// filterRendererParameters(): a filter's scale, regions, mode and options, as the renderers read them.
    @cxx
    @implementation
    public static func filterRendererParameters(_ filter: borrowing WebCore.Filter) -> WebCore.FilterRendererParameters {
        let options = filter.renderingOptions()
        #if USE_CORE_IMAGE
        let enclosingFilterRegion = filter.enclosingFilterRegion()
        #else
        let enclosingFilterRegion = filter.filterRegion()
        #endif
        return WebCore.FilterRendererParameters(
            filterScale: filter.filterScale(),
            filterRegion: filter.filterRegion(),
            referenceBox: filter.referenceBox(),
            enclosingFilterRegion: enclosingFilterRegion,
            renderingMode: filter.renderingMode(),
            primitiveUnitsAreObjectBoundingBox: filter.primitiveUnitsAreObjectBoundingBox(),
            accelerated: filter.filterRenderingModes().contains(.Accelerated),
            fastAndLowQuality: options.contains(.FastAndLowQuality),
            showDebugOverlay: options.contains(.ShowDebugOverlay)
        )
    }
}

#endif // ENABLE_WEBCORE_SWIFT
