/*
 * Copyright (C) 2008 Alex Mathews <possessedpenguinbob@gmail.com>
 * Copyright (C) 2004, 2005, 2006, 2007 Nikolas Zimmermann <zimmermann@kde.org>
 * Copyright (C) 2004, 2005 Rob Buis <buis@kde.org>
 * Copyright (C) 2005 Eric Seidel <eric@webkit.org>
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include <WebCore/LightSource.h>
#include <wtf/ArgumentCoder.h>
#include <wtf/Ref.h>
#include <wtf/SwiftBridging.h>

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebCore/LightSources.swift") DistantLightSource : public LightSource {
    friend struct IPC::ArgumentCoder<DistantLightSource>;

public:
    // Declared first and defined in the .cpp: the first out-of-line virtual is the class's key function, which makes
    // this file emit the vtable, the destructor and the inline members the vtable needs. The setters below are
    // defined in Swift, which does not emit them.
    ~DistantLightSource() override;

    NODELETE WEBCORE_EXPORT static Ref<DistantLightSource> create(float azimuth, float elevation);

    bool operator==(const DistantLightSource& other) const { return LightSource::operator==(other) && hasEqualParameters(other); }
    NODELETE bool hasEqualParameters(const DistantLightSource&) const;

    // These are in degrees.
    float azimuth() const { return m_azimuth; }
    float elevation() const { return m_elevation; }

    LightSourceParameters parameters() const override { return { .type = LightType::Distant, .azimuth = m_azimuth, .elevation = m_elevation }; }

    bool setAzimuth(float) override;
    bool setElevation(float) override;

    WTF::TextStream& externalRepresentation(WTF::TextStream&) const override;

private:
    DistantLightSource(float azimuth, float elevation);

    bool operator==(const LightSource& other) const override { return areEqual<DistantLightSource>(*this, other); }

    float m_azimuth;
    float m_elevation;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_LIGHTSOURCE(DistantLightSource, LightType::Distant)
