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

import WebCore_Private.Core.BoxExtents
import WebCore_Private.Core.FEDisplacementMap
import WebCore_Private.Core.FEDisplacementMapParameters
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatSize

extension WebCore.FEDisplacementMap {
    /// FEDisplacementMap::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEDisplacementMap) -> Bool {
        m_parameters.xChannelSelector == other.m_parameters.xChannelSelector
            && m_parameters.yChannelSelector == other.m_parameters.yChannelSelector
            && m_parameters.scale == other.m_parameters.scale
            && m_parameters.in2IsTainted == other.m_parameters.in2IsTainted
    }

    /// FEDisplacementMap::setXChannelSelector(): whether the selector changed.
    @cxx
    @implementation
    public func setXChannelSelector(_ xChannelSelector: WebCore.ChannelSelectorType) -> Bool {
        if m_parameters.xChannelSelector == xChannelSelector {
            return false
        }
        m_parameters.xChannelSelector = xChannelSelector
        return true
    }

    /// FEDisplacementMap::setYChannelSelector(): whether the selector changed.
    @cxx
    @implementation
    public func setYChannelSelector(_ yChannelSelector: WebCore.ChannelSelectorType) -> Bool {
        if m_parameters.yChannelSelector == yChannelSelector {
            return false
        }
        m_parameters.yChannelSelector = yChannelSelector
        return true
    }

    /// FEDisplacementMap::setScale(): whether the scale changed.
    @cxx
    @implementation
    public func setScale(_ scale: Float) -> Bool {
        if m_parameters.scale == scale {
            return false
        }
        m_parameters.scale = scale
        return true
    }

    /// FEDisplacementMap::calculateOutsets(): the outsets of the maximum displacement, which feDisplacementMapOutsets() computes.
    @cxx
    @implementation
    public static func calculateOutsets(_ maxDisplacement: WebCore.FloatSize) -> WebCore.IntOutsets {
        feDisplacementMapOutsets(maxDisplacement).intOutsets()
    }
}

#endif // ENABLE_WEBCORE_SWIFT
