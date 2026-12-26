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

#include "config.h"
#include "MeshGradient.h"

#include "ColorConversion.h"
#include "ColorInterpolation.h"
#include "ColorSpace.h"
#include "ColorTypes.h"
#include "ColorUtilities.h"
#include "NativeImage.h"
#include "WebCore-Swift.h"
#include <wtf/CheckedArithmetic.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/TextStream.h>

namespace WebCore {

// MARK: - Color conversion

static ColorComponents<float, 4> toInterpolationComponents(const ColorInterpolationMethod& method, const Color& color)
{
    return WTF::switchOn(method.colorSpace, [&]<typename MethodColorSpace>(const MethodColorSpace&) {
        return asColorComponents(color.toColorTypeLossyCarryingForwardMissing<typename MethodColorSpace::ColorType>().unresolved());
    });
}

static ResolvedPremultiplied<ColorComponents<float, 4>> premultipliedComponents(const ColorComponents<float, 4>& components, ColorSpaceName colorSpace)
{
    // Multiplying a hue by alpha would be wrong, but the renderers only convert to RGB color spaces.
    ASSERT_UNUSED(colorSpace, callWithColorType<float>(colorSpace, []<typename ColorType> {
        return UsesRGBModel<ColorType>;
    }));

    auto [red, green, blue, alpha] = components;
    return Premultiplied { resolvedColor(ColorComponents<float, 4> { red * alpha, green * alpha, blue * alpha, alpha }) };
}

// MARK: - MeshGradient

WTF_MAKE_TZONE_ALLOCATED_IMPL(MeshGradient);

static bool isValidGrid(unsigned rows, unsigned columns, size_t numberOfPoints)
{
    if (rows < 2 || columns < 2)
        return false;

    CheckedSize expectedNumberOfPoints = rows;
    expectedNumberOfPoints *= columns;
    return !expectedNumberOfPoints.hasOverflowed() && expectedNumberOfPoints.value() == numberOfPoints;
}

Ref<MeshGradient> MeshGradient::create(ColorInterpolationMethod colorInterpolationMethod, unsigned rows, unsigned columns, Vector<Point>&& points, const Color& backgroundColor)
{
    return adoptRef(*new MeshGradient(colorInterpolationMethod, rows, columns, WTF::move(points), backgroundColor));
}

std::optional<Ref<MeshGradient>> MeshGradient::tryCreate(ColorInterpolationMethod colorInterpolationMethod, unsigned rows, unsigned columns, Vector<Point>&& points, Color&& backgroundColor)
{
    if (!isValidGrid(rows, columns, points.size()))
        return std::nullopt;

    for (auto& point : points) {
        if (!point.position.isFinite() || !std::ranges::all_of(allBoxSides, [&](auto side) { return point.controlPoints[side].isFinite(); }))
            return std::nullopt;
    }

    return create(colorInterpolationMethod, rows, columns, WTF::move(points), backgroundColor);
}

MeshGradient::MeshGradient(ColorInterpolationMethod colorInterpolationMethod, unsigned rows, unsigned columns, Vector<Point>&& points, const Color& backgroundColor)
    : m_colorInterpolationMethod { colorInterpolationMethod }
    , m_rows { rows }
    , m_columns { columns }
    , m_points { WTF::move(points) }
    , m_backgroundColor { backgroundColor }
{
    RELEASE_ASSERT(isValidGrid(m_rows, m_columns, m_points.size()));

    auto colors = m_points.map([&](auto& point) {
        return toInterpolationComponents(m_colorInterpolationMethod, point.color);
    });

    auto facts = interpolationFacts(m_colorInterpolationMethod);

    // Hues are angles, so moving one by whole turns doesn't change its color. Before interpolating, move each hue so
    // that going from one point to the next takes the arc the hue interpolation method asks for. Missing hues are
    // skipped, so each hue is moved relative to the last one that isn't missing.
    // FIXME: In two dimensions, this cannot be done consistently for every pair of neighbors. For now each hue is
    // moved relative to the one before it in its row, and the first in each row relative to the first in the row above.
    if (facts.hasHue) {
        std::optional<float> firstHueOfPreviousRow;
        for (unsigned row = 0; row < m_rows; ++row) {
            auto referenceHue = firstHueOfPreviousRow;
            std::optional<float> firstHueOfRow;
            for (unsigned column = 0; column < m_columns; ++column) {
                auto& hue = colors[index(row, column)][facts.hueComponentIndex];
                if (std::isnan(hue))
                    continue;
                if (referenceHue) {
                    auto [fixedReferenceHue, fixedHue] = fixupHueComponentsPriorToInterpolation(facts.hueInterpolationMethod, *referenceHue, hue);
                    hue = fixedHue - (fixedReferenceHue - *referenceHue);
                }
                if (!firstHueOfRow)
                    firstHueOfRow = hue;
                referenceHue = hue;
            }
            if (firstHueOfRow)
                firstHueOfPreviousRow = firstHueOfRow;
        }
    }

    bool isPremultiplied = m_colorInterpolationMethod.alphaPremultiplication == AlphaPremultiplication::Premultiplied;
    bool hasPointsMissingAlpha = false;
    Vector<WeightedColor> weightedColors(colors.size());
    Vector<WeightedColor> weightedColorsMissingAlpha(colors.size());
    for (size_t point = 0; point < colors.size(); ++point) {
        auto& color = colors[point];
        float alpha = color[3];
        for (size_t component = 0; component < 4; ++component) {
            float value = color[component];
            if (std::isnan(value))
                continue;

            if (!isPremultiplied || component == 3 || (facts.hasHue && component == facts.hueComponentIndex)) {
                weightedColors[point].weightedValues[component] = value;
                weightedColors[point].weights[component] = 1;
            } else if (!std::isnan(alpha)) {
                weightedColors[point].weightedValues[component] = value * alpha;
                weightedColors[point].weights[component] = alpha;
            } else {
                weightedColorsMissingAlpha[point].weightedValues[component] = value;
                weightedColorsMissingAlpha[point].weights[component] = 1;
                hasPointsMissingAlpha = true;
            }
        }
    }

    // Each point's position, then the control points of its top, right, bottom and left.
    Vector<FloatPoint> positions;
    positions.reserveInitialCapacity(m_points.size() * 5);
    for (auto& point : m_points) {
        positions.append(point.position);
        positions.append(point.controlPoints.top());
        positions.append(point.controlPoints.right());
        positions.append(point.controlPoints.bottom());
        positions.append(point.controlPoints.left());
    }

    for (unsigned row = 0; row + 1 < m_rows; ++row) {
        for (unsigned column = 0; column + 1 < m_columns; ++column) {
            m_positionPatches.constructAndAppend();
            m_colorPatches.constructAndAppend();
            meshFillPatches(m_rows, m_columns, row, column, positions.span(), weightedColors.span(), m_positionPatches.last().controlValues, m_colorPatches.last().controlValues);
            if (hasPointsMissingAlpha) {
                // With no positions, the position patch is left as it is.
                m_colorPatchesMissingAlpha.constructAndAppend();
                meshFillPatches(m_rows, m_columns, row, column, ConstFloatPointSpan { }, weightedColorsMissingAlpha.span(), m_positionPatches.last().controlValues, m_colorPatchesMissingAlpha.last().controlValues);
            }
        }
    }
}

MeshGradient::~MeshGradient()
{
    for (CheckedRef observer : m_observers)
        observer->willDestroyMeshGradient(*this);
}

std::optional<ColorSpaceName> MeshGradient::renderingColorSpace(const ColorSpace& colorSpace)
{
    if (colorSpace == ColorSpace::SRGB())
        return ColorSpaceName::SRGB;
    if (colorSpace == ColorSpace::LinearSRGB())
        return ColorSpaceName::LinearSRGB;
#if ENABLE(DESTINATION_COLOR_SPACE_EXTENDED_SRGB)
    if (colorSpace == ColorSpace::ExtendedSRGB())
        return ColorSpaceName::ExtendedSRGB;
    if (colorSpace == ColorSpace::ExtendedLinearSRGB())
        return ColorSpaceName::ExtendedLinearSRGB;
#endif
#if ENABLE(DESTINATION_COLOR_SPACE_DISPLAY_P3)
    if (colorSpace == ColorSpace::DisplayP3())
        return ColorSpaceName::DisplayP3;
    if (colorSpace == ColorSpace::LinearDisplayP3())
        return ColorSpaceName::LinearDisplayP3;
    if (colorSpace == ColorSpace::ExtendedDisplayP3())
        return ColorSpaceName::ExtendedDisplayP3;
    if (colorSpace == ColorSpace::ExtendedLinearDisplayP3())
        return ColorSpaceName::ExtendedLinearDisplayP3;
#endif
    return std::nullopt;
}

ResolvedPremultiplied<ColorComponents<float, 4>> MeshGradient::premultipliedBackgroundColor(ColorSpaceName colorSpace) const
{
    return premultipliedComponents(m_backgroundColor.toResolvedColorComponentsInColorSpace(colorSpace), colorSpace);
}

RefPtr<NativeImage> MeshGradient::renderedImage(const IntSize& pixelSize, float scale, const ColorSpace& colorSpace) const
{
    Locker locker { m_renderedImageLock };
    RefPtr renderedImage = m_renderedImage;
    if (!renderedImage || m_renderedImagePixelSize != pixelSize || m_renderedImageScale != scale || renderedImage->colorSpace() != colorSpace)
        return nullptr;
    return renderedImage;
}

void MeshGradient::setRenderedImage(const IntSize& pixelSize, float scale, Ref<NativeImage>&& image) const
{
    Locker locker { m_renderedImageLock };
    m_renderedImagePixelSize = pixelSize;
    m_renderedImageScale = scale;
    m_renderedImage = WTF::move(image);
}

ResolvedPremultiplied<ColorComponents<float, 4>> MeshGradient::premultipliedColor(uint32_t patchIndex, float u, float v, ColorSpaceName colorSpace) const
{
    ConstWeightedColorSpan missingAlphaPatch;
    if (!m_colorPatchesMissingAlpha.isEmpty())
        missingAlphaPatch = m_colorPatchesMissingAlpha[patchIndex].controlValues;
    return premultipliedComponents(meshConvertedColor(m_colorPatches[patchIndex].controlValues, missingAlphaPatch, interpolationFacts(m_colorInterpolationMethod), u, v, colorSpace), colorSpace);
}

TextStream& operator<<(TextStream& ts, const MeshGradient::Point& point)
{
    return ts << point.color << " at "_s << point.position << " with "_s << point.controlPoints;
}

TextStream& operator<<(TextStream& ts, const MeshGradient& gradient)
{
    ts.dumpProperty("color-interpolation-method"_s, gradient.colorInterpolationMethod());
    ts.dumpProperty("rows"_s, gradient.rows());
    ts.dumpProperty("columns"_s, gradient.columns());
    ts.dumpProperty("points"_s, gradient.points());
    ts.dumpProperty("background-color"_s, gradient.backgroundColor());
    return ts;
}

} // namespace WebCore
