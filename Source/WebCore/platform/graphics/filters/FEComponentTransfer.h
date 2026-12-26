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

#include <WebCore/FEComponentTransferParameters.h>
#include <WebCore/FilterEffect.h>
#include <wtf/EnumeratedArray.h>
#include <wtf/Vector.h>

namespace WebCore {

using ComponentTransferFunctions = EnumeratedArray<ComponentTransferChannel, ComponentTransferFunction, ComponentTransferChannel::Alpha>;
using ComponentTransferTableValues = Vector<float>;

class SWIFT_PRIVATE_FILEID("WebCore/FEComponentTransfer.swift") FEComponentTransfer final : public FilterEffect {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(FEComponentTransfer);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(FEComponentTransfer);
public:
    WEBCORE_EXPORT static Ref<FEComponentTransfer> create(const ComponentTransferFunction& redFunc, const ComponentTransferFunction& greenFunc, const ComponentTransferFunction& blueFunc, const ComponentTransferFunction& alphaFunc, ColorSpace = ColorSpace::SRGB());
    NODELETE static Ref<FEComponentTransfer> create(ComponentTransferFunctions&&);

    bool operator==(const FEComponentTransfer& other) const { return FilterEffect::operator==(other) && hasEqualParameters(other); }
    NODELETE bool hasEqualParameters(const FEComponentTransfer&) const;

    ComponentTransferFunction redFunction() const { return m_parameters.red; }
    ComponentTransferFunction greenFunction() const { return m_parameters.green; }
    ComponentTransferFunction blueFunction() const { return m_parameters.blue; }
    ComponentTransferFunction alphaFunction() const { return m_parameters.alpha; }

    NODELETE bool setType(ComponentTransferChannel, ComponentTransferType);
    NODELETE bool setSlope(ComponentTransferChannel, float);
    NODELETE bool setIntercept(ComponentTransferChannel, float);
    NODELETE bool setAmplitude(ComponentTransferChannel, float);
    NODELETE bool setExponent(ComponentTransferChannel, float);
    NODELETE bool setOffset(ComponentTransferChannel, float);
    bool setTableValues(ComponentTransferChannel, ComponentTransferTableValues);

    const FEComponentTransferParameters& parameters() const LIFETIME_BOUND { return m_parameters; }

private:
    FEComponentTransfer(const ComponentTransferFunction& redFunc, const ComponentTransferFunction& greenFunc, const ComponentTransferFunction& blueFunc, const ComponentTransferFunction& alphaFunc, ColorSpace);
    FEComponentTransfer(ComponentTransferFunctions&&);

    bool operator==(const FilterEffect& other) const override { return areEqual<FEComponentTransfer>(*this, other); }

    WTF::TextStream& externalRepresentation(WTF::TextStream&, FilterRepresentation) const override;
    String externalRepresentationText(int indent, OptionSet<WTF::TextStream::Formatting>, unsigned containerSizeLimit, FilterRepresentation) const;
    OptionSet<FilterRenderingMode> supportedFilterRenderingModes(OptionSet<FilterRenderingMode> preferredFilterRenderingModes) const override;

    FEComponentTransferParameters m_parameters;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_FILTER_FUNCTION(FEComponentTransfer)
