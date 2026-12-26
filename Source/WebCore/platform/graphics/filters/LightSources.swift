// Copyright (C) 2004, 2005, 2006, 2007 Nikolas Zimmermann <zimmermann@kde.org>
// Copyright (C) 2004, 2005 Rob Buis <buis@kde.org>
// Copyright (C) 2005 Eric Seidel <eric@webkit.org>
// Copyright (C) 2010 Zoltan Herczeg <zherczeg@webkit.org>
// Copyright (C) 2011 University of Szeged
// Copyright (C) 2011 Renata Hodovan <reni@webkit.org>
// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY UNIVERSITY OF SZEGED ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL UNIVERSITY OF SZEGED OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.DistantLightSource
import WebCore_Private.Core.FloatPoint3D
import WebCore_Private.Core.PointLightSource
import WebCore_Private.Core.SpotLightSource

// The setters of the light sources: each stores a changed value and reports whether it changed. A FloatPoint3D field
// is replaced by a new FloatPoint3D with the one coordinate changed, which is one store: the FloatPoint3D setters
// are not called, since Swift retains self and checks exclusivity dynamically around that call.

extension WebCore.PointLightSource {
    /// PointLightSource::hasEqualParameters(): the fields equal.
    ///
    /// Each field is compared as the C++ operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.PointLightSource) -> Bool {
        m_position.x() == other.m_position.x() && m_position.y() == other.m_position.y() && m_position.z() == other.m_position.z()
    }

    /// PointLightSource::setX(): stores the position's x if it differs.
    @cxx
    @implementation
    override func setX(_ x: Swift.Float) -> Bool {
        if m_position.x() == x { return false }
        m_position = WebCore.FloatPoint3D(x, m_position.y(), m_position.z())
        return true
    }

    /// PointLightSource::setY(): stores the position's y if it differs.
    @cxx
    @implementation
    override func setY(_ y: Swift.Float) -> Bool {
        if m_position.y() == y { return false }
        m_position = WebCore.FloatPoint3D(m_position.x(), y, m_position.z())
        return true
    }

    /// PointLightSource::setZ(): stores the position's z if it differs.
    @cxx
    @implementation
    override func setZ(_ z: Swift.Float) -> Bool {
        if m_position.z() == z { return false }
        m_position = WebCore.FloatPoint3D(m_position.x(), m_position.y(), z)
        return true
    }
}

extension WebCore.DistantLightSource {
    /// DistantLightSource::hasEqualParameters(): the fields equal.
    ///
    /// Each field is compared as the C++ operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.DistantLightSource) -> Bool {
        m_azimuth == other.m_azimuth
            && m_elevation == other.m_elevation
    }

    /// DistantLightSource::setAzimuth(): stores the azimuth if it differs.
    @cxx
    @implementation
    override func setAzimuth(_ azimuth: Swift.Float) -> Bool {
        if m_azimuth == azimuth { return false }
        m_azimuth = azimuth
        return true
    }

    /// DistantLightSource::setElevation(): stores the elevation if it differs.
    @cxx
    @implementation
    override func setElevation(_ elevation: Swift.Float) -> Bool {
        if m_elevation == elevation { return false }
        m_elevation = elevation
        return true
    }
}

extension WebCore.SpotLightSource {
    /// SpotLightSource::hasEqualParameters(): the fields equal.
    ///
    /// Each field is compared as the C++ operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.SpotLightSource) -> Bool {
        m_position.x() == other.m_position.x() && m_position.y() == other.m_position.y() && m_position.z() == other.m_position.z()
            && m_pointsAt.x() == other.m_pointsAt.x() && m_pointsAt.y() == other.m_pointsAt.y() && m_pointsAt.z() == other.m_pointsAt.z()
            && m_specularExponent == other.m_specularExponent
            && m_limitingConeAngle == other.m_limitingConeAngle
    }

    /// SpotLightSource::setX(): stores the position's x if it differs.
    @cxx
    @implementation
    override func setX(_ x: Swift.Float) -> Bool {
        if m_position.x() == x { return false }
        m_position = WebCore.FloatPoint3D(x, m_position.y(), m_position.z())
        return true
    }

    /// SpotLightSource::setY(): stores the position's y if it differs.
    @cxx
    @implementation
    override func setY(_ y: Swift.Float) -> Bool {
        if m_position.y() == y { return false }
        m_position = WebCore.FloatPoint3D(m_position.x(), y, m_position.z())
        return true
    }

    /// SpotLightSource::setZ(): stores the position's z if it differs.
    @cxx
    @implementation
    override func setZ(_ z: Swift.Float) -> Bool {
        if m_position.z() == z { return false }
        m_position = WebCore.FloatPoint3D(m_position.x(), m_position.y(), z)
        return true
    }

    /// SpotLightSource::setPointsAtX(): stores the direction's x if it differs.
    @cxx
    @implementation
    override func setPointsAtX(_ x: Swift.Float) -> Bool {
        if m_pointsAt.x() == x { return false }
        m_pointsAt = WebCore.FloatPoint3D(x, m_pointsAt.y(), m_pointsAt.z())
        return true
    }

    /// SpotLightSource::setPointsAtY(): stores the direction's y if it differs.
    @cxx
    @implementation
    override func setPointsAtY(_ y: Swift.Float) -> Bool {
        if m_pointsAt.y() == y { return false }
        m_pointsAt = WebCore.FloatPoint3D(m_pointsAt.x(), y, m_pointsAt.z())
        return true
    }

    /// SpotLightSource::setPointsAtZ(): stores the direction's z if it differs.
    @cxx
    @implementation
    override func setPointsAtZ(_ z: Swift.Float) -> Bool {
        if m_pointsAt.z() == z { return false }
        m_pointsAt = WebCore.FloatPoint3D(m_pointsAt.x(), m_pointsAt.y(), z)
        return true
    }
    /// SpotLightSource::setSpecularExponent(): clamps to [1, 128], then stores it if it differs.
    @cxx
    @implementation
    override func setSpecularExponent(_ specularExponent: Swift.Float) -> Bool {
        let clamped = Swift.min(Swift.max(specularExponent, 1), 128)
        if m_specularExponent == clamped { return false }
        m_specularExponent = clamped
        return true
    }

    /// SpotLightSource::setLimitingConeAngle(): stores the angle if it differs.
    @cxx
    @implementation
    override func setLimitingConeAngle(_ limitingConeAngle: Swift.Float) -> Bool {
        if m_limitingConeAngle == limitingConeAngle { return false }
        m_limitingConeAngle = limitingConeAngle
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
