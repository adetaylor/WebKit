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

import WebCore_Private.Core.FEBlend
import WebCore_Private.Core.FEComponentTransfer
import WebCore_Private.Core.FEComposite
import WebCore_Private.Core.FEDisplacementMap
import WebCore_Private.Core.FEFlood
import WebCore_Private.Core.FEImage
import WebCore_Private.Core.FELighting
import WebCore_Private.Core.FEMerge
import WebCore_Private.Core.FEMorphology
import WebCore_Private.Core.FEOffset
import WebCore_Private.Core.FETile
import WebCore_Private.Core.FETurbulence
import WebCore_Private.Core.SourceAlpha
import WebCore_Private.Core.SourceGraphic
import WebCore_Private.Core.FilterFunction
import WebCore_Private.Core.FilterRenderingMode
internal import wtf

// FilterFunction::supportedFilterRenderingModes() of the filter effects: Software, plus the modes the platform and the
// effect's parameters allow, masked by the preferred modes. The modes are kept as the raw bits of FilterRenderingMode.

func supportedModes(
    _ preferred: WebCore.FilterRenderingModes,
    accelerated: Bool,
    graphicsContext: Bool = false
) -> WebCore.FilterRenderingModes {
    var raw = WebCore.FilterRenderingMode.Software.rawValue
    if accelerated { raw |= WebCore.FilterRenderingMode.Accelerated.rawValue }
    if graphicsContext { raw |= WebCore.FilterRenderingMode.GraphicsContext.rawValue }
    return WebCore.FilterRenderingModes.fromRaw(raw & preferred.toRaw())
}

#if USE_CORE_IMAGE
private let coreImage = true
#else
private let coreImage = false
#endif

extension WebCore.FEBlend {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEComposite {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEDisplacementMap {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEFlood {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEImage {
    /// FEImage::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feImage", indent, formattingFlags, containerSizeLimit, representation)
        let sourceImageRect = sourceImageRect()
        if !sourceImageRect.isEmpty() {
            ts.write(" image-size=\"")
            ts.append(sourceImageRect.width())
            ts.write("x")
            ts.append(sourceImageRect.height())
            ts.write("\"")
        }

        // FIXME: should this dump also object returned by FEImage::image() ?

        ts.write("]\n")
        return ts.release()
    }

    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FELighting {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEMerge {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEMorphology {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FEOffset {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FETile {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.FETurbulence {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.SourceAlpha {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        supportedModes(preferred, accelerated: coreImage)
    }
}

extension WebCore.SourceGraphic {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        #if USE_CORE_IMAGE || USE_SKIA
        let accelerated = true
        #else
        let accelerated = false
        #endif
        #if USE_GRAPHICS_CONTEXT_FILTERS
        let graphicsContext = true
        #else
        let graphicsContext = false
        #endif
        return supportedModes(preferred, accelerated: accelerated, graphicsContext: graphicsContext)
    }
}

extension WebCore.FEComponentTransfer {
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        #if USE_CORE_IMAGE || USE_SKIA
        let accelerated = true
        #else
        let accelerated = false
        #endif
        return supportedModes(preferred, accelerated: accelerated)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
