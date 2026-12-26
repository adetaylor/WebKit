/*
 * Copyright (C) 2003-2021 Apple Inc. All rights reserved.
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

#include "config.h"
#include "Color.h"

#if USE(CG)

#include "CGRendererSPI.h"
#include "CGRendererSwiftBridge.h"
#include "ColorSpace.h"
#include "ColorSpaceCG.h"
#include "WebCore-Swift.h"
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/Assertions.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/RetainPtr.h>
#include <wtf/StdLibExtras.h>
#include <wtf/ThreadSpecific.h>

namespace WebCore {

// The components are read and clamped in Swift (ColorCG.swift).
std::optional<SRGBA<uint8_t>> roundAndClampToSRGBALossy(CGColorRef color)
{
    if (!color)
        return std::nullopt;

    return asSRGBA(PackedColor::RGBA { CGRendererRoundAndClampToSRGBALossy(color) });
}

Color Color::createAndLosslesslyConvertToSupportedColorSpace(CGColorRef color, OptionSet<Flags> flags)
{
    ASSERT(color);

    // The conversion is made in Swift (ColorCG.swift).
    auto converted = CGRendererLosslesslyConvertedColorComponentsOf(color);
    auto& components = converted.components;
    return Color(OutOfLineComponents::create({ components[0], components[1], components[2], components[3] }), *converted.colorSpace, flags);
}

Color Color::createAndPreserveColorSpace(CGColorRef color, OptionSet<Flags> flags)
{
    // The components and color space are read in Swift (ColorCG.swift); there is no color space when there is no color.
    auto preserved = CGRendererPreservedColorComponentsOf(color);
    if (!preserved.colorSpace)
        return Color();

    auto& components = preserved.components;
    return Color(OutOfLineComponents::create({ components[0], components[1], components[2], components[3] }), *preserved.colorSpace, flags);
}

RetainPtr<CGColorRef> cachedCGColor(Color color)
{
    // The cache of them is kept in Swift (ColorCG.swift).
    return adoptCF(CGRendererCopyCachedCGColor(WTF::move(color)));
}

RetainPtr<CGColorRef> cachedCGColorInDestinationStandardRange(Color color, ColorSpace colorSpace)
{
    return adoptCF(CGRendererCopyCachedCGColorInDestinationStandardRange(WTF::move(color), WTF::move(colorSpace)));
}

}

CGRendererTransformedColor CGRendererTransformColorToXYZD50(CGColorRef color)
{
    static NeverDestroyed<RetainPtr<CGColorTransformRef>> transform = adoptCF(CGColorTransformCreate(WebCore::cachedCGColorSpaceSingleton<WebCore::ColorSpaceName::XYZ_D50>(), nullptr));

    std::array<CGFloat, 3> destinationComponents { };
    auto result = CGColorTransformConvertColorComponents(transform->get(), CGColorGetColorSpace(color), kCGRenderingIntentDefault, CGColorGetComponents(color), destinationComponents.data());
    return { destinationComponents[0], destinationComponents[1], destinationComponents[2], result };
}

CGRendererFloatColorComponents CGRendererTransformColorComponents(CGColorSpaceRef source, CGColorSpaceRef destination, CGRendererFloatColorComponents components)
{
    // The transform reads and writes as many components as each color space has, and the arrays below have four. A pattern color
    // space has the components of its base color space, if any, and a pattern, which is no color to transform.
    auto cannotTransform = [](CGColorSpaceRef space) {
        return CGColorSpaceGetModel(space) == kCGColorSpaceModelPattern || CGColorSpaceGetNumberOfComponents(space) > 3;
    };
    if (!source || cannotTransform(source) || cannotTransform(destination))
        return components;

    auto [c1, c2, c3, c4] = components;
    std::array<CGFloat, 4> sourceComponents { c1, c2, c3, c4 };
    std::array<CGFloat, 4> destinationComponents { };

    static NeverDestroyed<ThreadSpecific<std::pair<RetainPtr<CGColorSpaceRef>, RetainPtr<CGColorTransformRef>>>> cachedTransform;
    auto& [cachedSpace, transform] = *cachedTransform.get();
    if (!transform || !CGColorSpaceEqualToColorSpace(cachedSpace.get(), destination)) {
        cachedSpace = destination;
        transform = adoptCF(CGColorTransformCreate(cachedSpace.get(), nullptr));
    }

    auto result = CGColorTransformConvertColorComponents(transform.get(), source, kCGRenderingIntentDefault, sourceComponents.data(), destinationComponents.data());
    ASSERT_UNUSED(result, result);
    // CGColorTransformConvertColorComponents doesn't copy over any alpha component.
    return { static_cast<float>(destinationComponents[0]), static_cast<float>(destinationComponents[1]), static_cast<float>(destinationComponents[2]), static_cast<float>(sourceComponents[3]) };
}

#endif // USE(CG)
