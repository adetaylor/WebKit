// Copyright (C) 2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.FETurbulence
import WebCore_Private.Core.FETurbulenceParameters

extension WebCore.FETurbulence {
    /// FETurbulence::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FETurbulence) -> Bool {
        m_parameters.type == other.m_parameters.type
            && m_parameters.baseFrequencyX == other.m_parameters.baseFrequencyX
            && m_parameters.baseFrequencyY == other.m_parameters.baseFrequencyY
            && m_parameters.numOctaves == other.m_parameters.numOctaves
            && m_parameters.seed == other.m_parameters.seed
            && m_parameters.stitchTiles == other.m_parameters.stitchTiles
    }

    /// FETurbulence::setType(): whether the type changed.
    @cxx
    @implementation
    public func setType(_ type: WebCore.TurbulenceType) -> Bool {
        if m_parameters.type == type {
            return false
        }
        m_parameters.type = type
        return true
    }

    /// FETurbulence::setBaseFrequencyX(): whether the frequency changed.
    @cxx
    @implementation
    public func setBaseFrequencyX(_ baseFrequencyX: Float) -> Bool {
        if m_parameters.baseFrequencyX == baseFrequencyX {
            return false
        }
        m_parameters.baseFrequencyX = baseFrequencyX
        return true
    }

    /// FETurbulence::setBaseFrequencyY(): whether the frequency changed.
    @cxx
    @implementation
    public func setBaseFrequencyY(_ baseFrequencyY: Float) -> Bool {
        if m_parameters.baseFrequencyY == baseFrequencyY {
            return false
        }
        m_parameters.baseFrequencyY = baseFrequencyY
        return true
    }

    /// FETurbulence::setSeed(): whether the seed changed.
    @cxx
    @implementation
    public func setSeed(_ seed: Float) -> Bool {
        if m_parameters.seed == seed {
            return false
        }
        m_parameters.seed = seed
        return true
    }

    /// FETurbulence::setNumOctaves(): whether the octave count changed.
    @cxx
    @implementation
    public func setNumOctaves(_ numOctaves: Int32) -> Bool {
        if m_parameters.numOctaves == numOctaves {
            return false
        }
        m_parameters.numOctaves = numOctaves
        return true
    }

    /// FETurbulence::setStitchTiles(): whether the stitching changed.
    @cxx
    @implementation
    public func setStitchTiles(_ stitch: Bool) -> Bool {
        if m_parameters.stitchTiles == stitch {
            return false
        }
        m_parameters.stitchTiles = stitch
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
