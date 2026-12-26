/*
 * Copyright (C) 2021-2025 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 * 1.  Redistributions of source code must retain the above copyright
 *     notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *     notice, this list of conditions and the following disclaimer in the
 *     documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "GradientRendererCG.h"

#include "CGRendererSwiftBridge.h"
#include "ColorConversion.h"
#include "ColorHash.h"
#include "ColorSpace.h"
#include "ColorSpaceCG.h"
#include "GradientColorStops.h"
#include "SampledGradientBuilder.h"
#include "WebCore-Swift.h"
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/HashMap.h>
#include <wtf/ThreadSpecific.h>
#include <wtf/TinyLRUCache.h>

namespace WTF {
using namespace WebCore;

struct SampledGradientCacheKey {
    ColorInterpolationMethod interpolationMethod;
    GradientColorStops::StopVector colorStops;
    std::optional<ColorSpace> destinationColorSpace;

    friend bool operator==(const SampledGradientCacheKey&, const SampledGradientCacheKey&) = default;
};

template<>
NODELETE bool TinyLRUCachePolicy<SampledGradientCacheKey, RetainPtr<CGGradientRef>>::isKeyNull(const SampledGradientCacheKey& key)
{
    return key.colorStops.isEmpty();
}

template<>
RetainPtr<CGGradientRef> TinyLRUCachePolicy<SampledGradientCacheKey, RetainPtr<CGGradientRef>>::createValueForKey(const SampledGradientCacheKey& params)
{
    return WebCore::GradientRendererCG::createGradientBySampling(params.interpolationMethod, params.colorStops, params.destinationColorSpace);
}

} // namespace WTF

CGGradientRef CGRendererCopyGradientOfComponents(CGColorSpaceRef colorSpace, const CGRendererGradientComponents& gradient, WebCore::AlphaPremultiplication alphaPremultiplication)
{
    // CGGradientCreateWithColorComponentsAndOptions() reads one more component than the color space has at each location.
    if (!colorSpace || CGColorSpaceGetNumberOfComponents(colorSpace) != 3 || gradient.components().size() != 4 * gradient.locations().size())
        return nullptr;
    return CGGradientCreateWithColorComponentsAndOptions(colorSpace, gradient.components().data(), gradient.locations().data(), gradient.locations().size(), adoptCF(CGRendererCopyGradientOptions(alphaPremultiplication)).get());
}

namespace WebCore {

// MARK: - Constructor.

GradientRendererCG::GradientRendererCG(ColorInterpolationMethod colorInterpolationMethod, const GradientColorStops& stops, std::optional<ColorSpace> colorSpace)
    : m_colorSpace { WTF::move(colorSpace) }
    , m_gradient { makeGradient(colorInterpolationMethod, stops) }
{
}

// MARK: - Direct CGGradient strategy (sRGB only).

GradientRendererCG::Gradient GradientRendererCG::makeGradient(ColorInterpolationMethod colorInterpolationMethod, const GradientColorStops& stops) const
{
    // For non-sRGB color spaces, or sRGB with 'none' components, fall back to sampling.
    bool needsSampling = WTF::switchOn(colorInterpolationMethod.colorSpace,
        [&] (const ColorInterpolationMethod::SRGB&) {
            // FIXME: As an optimization we can precompute 'none' replacements and create a transformed stop list rather than falling back on gradient sampling.
            return CGRendererAnyGradientStopColorIsNone(stops);
        },
        [&] (const auto&) {
            return true;
        }
    );

    if (needsSampling)
        return makeGradientBySampling(colorInterpolationMethod, stops);

    return Gradient { adoptCF(CGRendererCopyDirectGradient(colorInterpolationMethod.alphaPremultiplication, stops, m_colorSpace.value_or(ColorSpace::SRGB()), m_colorSpace.has_value())) };
}

// MARK: - Gradient-by-sampling strategy.

GradientRendererCG::Gradient GradientRendererCG::makeGradientBySampling(ColorInterpolationMethod colorInterpolationMethod, const GradientColorStops& stops) const
{
    auto colorStops = stops.stops();
    static NeverDestroyed<ThreadSpecific<TinyLRUCache<WTF::SampledGradientCacheKey, RetainPtr<CGGradientRef>, 8>>> cache;
    RetainPtr gradient = cache.get()->get({ colorInterpolationMethod, colorStops, m_colorSpace });
    return Gradient { WTF::move(gradient) };
}

RetainPtr<CGGradientRef> GradientRendererCG::createGradientBySampling(ColorInterpolationMethod colorInterpolationMethod, const GradientColorStops::StopVector& stops, const std::optional<ColorSpace>& destinationColorSpace)
{
    static_assert(HasCGColorSpaceMapping<ColorSpaceName::ExtendedSRGB>, "Sampled gradients are converted from extended sRGB.");
    auto sampled = sampleGradientStops<ExtendedSRGBA<float>>(colorInterpolationMethod, stops);
    return adoptCF(CGRendererCopySampledGradient(CGRendererSampledGradientStops { WTF::move(sampled.locations), WTF::move(sampled.colorComponents) }, colorInterpolationMethod.alphaPremultiplication, destinationColorSpace.value_or(ColorSpace::SRGB()), destinationColorSpace.has_value()));
}

// MARK: - Drawing functions.

void GradientRendererCG::drawLinearGradient(CGContextRef platformContext, CGPoint startPoint, CGPoint endPoint, CGGradientDrawingOptions options)
{
    CGContextDrawLinearGradient(platformContext, m_gradient.get(), startPoint, endPoint, options);
}

void GradientRendererCG::drawRadialGradient(CGContextRef platformContext, CGPoint startCenter, CGFloat startRadius, CGPoint endCenter, CGFloat endRadius, CGGradientDrawingOptions options)
{
    CGContextDrawRadialGradient(platformContext, m_gradient.get(), startCenter, startRadius, endCenter, endRadius, options);
}

void GradientRendererCG::drawConicGradient(CGContextRef platformContext, CGPoint center, CGFloat angle)
{
    CGContextDrawConicGradient(platformContext, m_gradient.get(), center, angle);
}

}
