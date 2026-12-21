/*
 * Copyright (C) 2026 Samuel Weinig <sam@webkit.org>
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
#import "MetalColorConversion.h"

#import "ColorConversion.h"
#import "ColorSpace.h"
#import "ColorSpaceName.h"
#import "ColorTransferFunctions.h"
#import "ColorTypes.h"

namespace WebCore {

// Matches the constants in the shader.
static constexpr uint32_t colorModelRGB = 0;
static constexpr uint32_t colorModelLab = 1;
static constexpr uint32_t colorModelLCH = 2;
static constexpr uint32_t colorModelOKLab = 3;
static constexpr uint32_t colorModelOKLCH = 4;
static constexpr uint32_t colorModelHSL = 5;
static constexpr uint32_t colorModelHWB = 6;

static constexpr auto infinity = std::numeric_limits<float>::infinity();
static constexpr MetalTransferFunction linearTransferFunction { infinity, infinity, 1, 1, 0, 1 };

static constexpr MetalTransferFunction toMetal(const ParametricTransferFunction<float>& function)
{
    return { function.threshold, function.linearThreshold, function.slope, function.scale, function.offset, function.exponent };
}

static simd_float3x3 toMetal(const ColorMatrix<3, 3>& matrix)
{
    return simd_matrix_from_rows(
        simd_float3 { matrix.at(0, 0), matrix.at(0, 1), matrix.at(0, 2) },
        simd_float3 { matrix.at(1, 0), matrix.at(1, 1), matrix.at(1, 2) },
        simd_float3 { matrix.at(2, 0), matrix.at(2, 1), matrix.at(2, 2) });
}

static simd_float3x3 toXYZD65(WhitePoint whitePoint)
{
    if (whitePoint == WhitePoint::D50)
        return toMetal(ChromaticAdaptation<WhitePoint::D50, WhitePoint::D65>::matrix);
    return matrix_identity_float3x3;
}

struct MetalColorSource {
    uint32_t model;
    simd_float3x3 toXYZD65;
    MetalTransferFunction transferFunction;
};

template<typename ColorType> static MetalColorSource metalColorSource()
{
    if constexpr (RGBColorType<ColorType>) {
        auto matrix = simd_mul(toXYZD65(ColorType::whitePoint), toMetal(ColorType::Descriptor::linearToXYZ));
        if constexpr (RGBGammaEncodedColorType<ColorType>)
            return { colorModelRGB, matrix, toMetal(ColorType::TransferFunction::parametric) };
        else
            return { colorModelRGB, matrix, linearTransferFunction };
    } else if constexpr (std::same_as<ColorType, HSLA<float>> || std::same_as<ColorType, HWBA<float>>) {
        auto model = std::same_as<ColorType, HSLA<float>> ? colorModelHSL : colorModelHWB;
        return { model, toMetal(SRGBADescriptor::linearToXYZ), toMetal(SRGBA<float>::TransferFunction::parametric) };
    } else if constexpr (std::same_as<ColorType, Lab<float>> || std::same_as<ColorType, LCHA<float>>) {
        auto model = std::same_as<ColorType, Lab<float>> ? colorModelLab : colorModelLCH;
        return { model, toXYZD65(WhitePoint::D50), linearTransferFunction };
    } else if constexpr (std::same_as<ColorType, OKLab<float>> || std::same_as<ColorType, OKLCHA<float>>) {
        auto model = std::same_as<ColorType, OKLab<float>> ? colorModelOKLab : colorModelOKLCH;
        return { model, toMetal(OKLabConstants::linearLMSToXYZD65), linearTransferFunction };
    } else {
        static_assert(std::same_as<ColorType, XYZA<float, WhitePoint::D50>> || std::same_as<ColorType, XYZA<float, WhitePoint::D65>>);
        return { colorModelRGB, toXYZD65(ColorType::whitePoint), linearTransferFunction };
    }
}

struct MetalColorDestination {
    simd_float3x3 fromXYZD65;
    MetalTransferFunction transferFunction;
};

template<RGBColorType T> static MetalColorDestination metalColorDestination()
{
    auto matrix = toMetal(T::Descriptor::xyzToLinear);
    if constexpr (RGBGammaEncodedColorType<T>)
        return { matrix, toMetal(T::TransferFunction::parametric) };
    else
        return { matrix, linearTransferFunction };
}

static std::optional<MetalColorDestination> metalColorDestination(const ColorSpace& colorSpace)
{
    if (colorSpace == ColorSpace::SRGB() || colorSpace == ColorSpace::ExtendedSRGB())
        return metalColorDestination<SRGBA<float>>();
    if (colorSpace == ColorSpace::LinearSRGB() || colorSpace == ColorSpace::ExtendedLinearSRGB())
        return metalColorDestination<LinearSRGBA<float>>();
    if (colorSpace == ColorSpace::DisplayP3() || colorSpace == ColorSpace::ExtendedDisplayP3())
        return metalColorDestination<DisplayP3<float>>();
    if (colorSpace == ColorSpace::LinearDisplayP3() || colorSpace == ColorSpace::ExtendedLinearDisplayP3())
        return metalColorDestination<LinearDisplayP3<float>>();
    return std::nullopt;
}

std::optional<MetalColorConversionUniforms> makeMetalColorConversionUniforms(ColorSpaceName sourceColorSpace, const ColorSpace& destinationColorSpace)
{
    auto destination = metalColorDestination(destinationColorSpace);
    if (!destination)
        return std::nullopt;

    return callWithColorType<float>(sourceColorSpace, [&]<typename ColorType> -> MetalColorConversionUniforms {
        auto source = metalColorSource<ColorType>();
        constexpr auto componentInfo = ColorType::Model::componentInfo;

        int32_t hueIndex = -1;
        for (int32_t i = 0; i < 3; ++i) {
            if (componentInfo[i].type == ColorComponentType::Angle)
                hueIndex = i;
        }

        return {
            source.toXYZD65,
            destination->fromXYZD65,
            toMetal(OKLabConstants::okLabToNonLinearLMS),
            { componentInfo[0].min, componentInfo[1].min, componentInfo[2].min },
            { componentInfo[0].max, componentInfo[1].max, componentInfo[2].max },
            { D50WhitePoint[0], D50WhitePoint[1], D50WhitePoint[2] },
            source.transferFunction,
            destination->transferFunction,
            LabConstants::epsilon,
            LabConstants::kappa,
            hueIndex,
            source.model,
        };
    });
}

} // namespace WebCore
