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
import WebCore_Private.Core.Color
import WebCore_Private.Core.FEDropShadow
import WebCore_Private.Core.FEDropShadowParameters
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatSize

extension WebCore.FEDropShadow {
    /// FEDropShadow::setStdDeviationX(): whether the deviation changed.
    @cxx
    @implementation
    public func setStdDeviationX(_ stdX: Float) -> Bool {
        if m_parameters.stdDeviationX == stdX {
            return false
        }
        m_parameters.stdDeviationX = stdX
        return true
    }

    /// FEDropShadow::setStdDeviationY(): whether the deviation changed.
    @cxx
    @implementation
    public func setStdDeviationY(_ stdY: Float) -> Bool {
        if m_parameters.stdDeviationY == stdY {
            return false
        }
        m_parameters.stdDeviationY = stdY
        return true
    }

    /// FEDropShadow::setDx(): whether the offset changed.
    @cxx
    @implementation
    public func setDx(_ dx: Float) -> Bool {
        if m_parameters.dx == dx {
            return false
        }
        m_parameters.dx = dx
        return true
    }

    /// FEDropShadow::setDy(): whether the offset changed.
    @cxx
    @implementation
    public func setDy(_ dy: Float) -> Bool {
        if m_parameters.dy == dy {
            return false
        }
        m_parameters.dy = dy
        return true
    }

    /// FEDropShadow::setShadowColor(): whether the color changed.
    @cxx
    @implementation
    public func setShadowColor(_ shadowColor: WebCore.Color) -> Bool {
        if m_parameters.shadowColor == shadowColor {
            return false
        }
        m_parameters.shadowColor = shadowColor
        return true
    }

    /// FEDropShadow::setShadowOpacity(): whether the opacity changed.
    @cxx
    @implementation
    public func setShadowOpacity(_ shadowOpacity: Float) -> Bool {
        if m_parameters.shadowOpacity == shadowOpacity {
            return false
        }
        m_parameters.shadowOpacity = shadowOpacity
        return true
    }

    /// FEDropShadow::calculateOutsets(): the outsets of the offset and deviation, which feDropShadowOutsets() computes.
    @cxx
    @implementation
    public static func calculateOutsets(_ offset: WebCore.FloatSize, _ stdDeviation: WebCore.FloatSize) -> WebCore.IntOutsets {
        feDropShadowOutsets(offset, stdDeviation).intOutsets()
    }

    /// FEDropShadow::supportedFilterRenderingModes().
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        #if USE_CORE_IMAGE || USE_SKIA
        let accelerated = true
        #else
        let accelerated = false
        #endif
        var graphicsContext = false
        #if USE_CG && HAVE_CGSTYLE_FIXES_DROP_SHADOW_BLUR
        graphicsContext = m_parameters.stdDeviationX == m_parameters.stdDeviationY
        #endif
        return supportedModes(preferred, accelerated: accelerated, graphicsContext: graphicsContext)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
