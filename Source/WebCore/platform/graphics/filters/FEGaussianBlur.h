/*
 * Copyright (C) 2004, 2005, 2006, 2007 Nikolas Zimmermann <zimmermann@kde.org>
 * Copyright (C) 2004, 2005 Rob Buis <buis@kde.org>
 * Copyright (C) 2005 Eric Seidel <eric@webkit.org>
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 */

#pragma once

#include <WebCore/FEGaussianBlurParameters.h>
#include <WebCore/FilterEffect.h>

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebCore/FEGaussianBlur.swift") FEGaussianBlur final : public FilterEffect {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(FEGaussianBlur);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(FEGaussianBlur);
public:
    WEBCORE_EXPORT static Ref<FEGaussianBlur> create(float x, float y, EdgeModeType, ColorSpace = ColorSpace::SRGB());

    bool operator==(const FEGaussianBlur& other) const { return FilterEffect::operator==(other) && hasEqualParameters(other); }
    NODELETE bool hasEqualParameters(const FEGaussianBlur&) const;

    float stdDeviationX() const { return m_parameters.stdDeviationX; }
    NODELETE bool setStdDeviationX(float);

    float stdDeviationY() const { return m_parameters.stdDeviationY; }
    NODELETE bool setStdDeviationY(float);

    EdgeModeType edgeMode() const { return m_parameters.edgeMode; }
    NODELETE bool setEdgeMode(EdgeModeType);

    static IntSize calculateUnscaledKernelSize(FloatSize stdDeviation);
    static IntSize calculateOutsetSize(FloatSize stdDeviation);

    WEBCORE_EXPORT static IntOutsets calculateOutsets(FloatSize stdDeviation);

    const FEGaussianBlurParameters& parameters() const LIFETIME_BOUND { return m_parameters; }

private:
    FEGaussianBlur(float x, float y, EdgeModeType, ColorSpace);

    bool operator==(const FilterEffect& other) const override { return areEqual<FEGaussianBlur>(*this, other); }


    std::optional<GraphicsStyle> createGraphicsStyle(GraphicsContext&, const Filter&) const override;

    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const override;
    OptionSet<FilterRenderingMode> supportedFilterRenderingModes(OptionSet<FilterRenderingMode> preferredFilterRenderingModes) const override;

    FEGaussianBlurParameters m_parameters;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_FILTER_FUNCTION(FEGaussianBlur)
