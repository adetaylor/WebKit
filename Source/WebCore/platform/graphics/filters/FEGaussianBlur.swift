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
import WebCore_Private.Core.FEGaussianBlur
import WebCore_Private.Core.FEGaussianBlurParameters
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.IntSize

extension WebCore.FEGaussianBlur {
    /// FEGaussianBlur::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEGaussianBlur) -> Bool {
        m_parameters.stdDeviationX == other.m_parameters.stdDeviationX
            && m_parameters.stdDeviationY == other.m_parameters.stdDeviationY
            && m_parameters.edgeMode == other.m_parameters.edgeMode
    }

    /// FEGaussianBlur::setStdDeviationX(): whether the deviation changed.
    @cxx
    @implementation
    public func setStdDeviationX(_ stdX: Float) -> Bool {
        if m_parameters.stdDeviationX == stdX {
            return false
        }
        m_parameters.stdDeviationX = stdX
        return true
    }

    /// FEGaussianBlur::setStdDeviationY(): whether the deviation changed.
    @cxx
    @implementation
    public func setStdDeviationY(_ stdY: Float) -> Bool {
        if m_parameters.stdDeviationY == stdY {
            return false
        }
        m_parameters.stdDeviationY = stdY
        return true
    }

    /// FEGaussianBlur::setEdgeMode(): whether the edge mode changed.
    @cxx
    @implementation
    public func setEdgeMode(_ edgeMode: WebCore.EdgeModeType) -> Bool {
        if m_parameters.edgeMode == edgeMode {
            return false
        }
        m_parameters.edgeMode = edgeMode
        return true
    }

    /// FEGaussianBlur::calculateUnscaledKernelSize(): the box size of each nonzero deviation.
    @cxx
    @implementation
    public static func calculateUnscaledKernelSize(_ stdDeviation: WebCore.FloatSize) -> WebCore.IntSize {
        feGaussianBlurUnscaledKernelSize(stdDeviation)
    }

    /// FEGaussianBlur::calculateOutsetSize(): three times half the box size.
    @cxx
    @implementation
    public static func calculateOutsetSize(_ stdDeviation: WebCore.FloatSize) -> WebCore.IntSize {
        feGaussianBlurOutsetSize(stdDeviation)
    }

    /// FEGaussianBlur::calculateOutsets(): the outsets of the deviation, which feGaussianBlurOutsets() computes.
    @cxx
    @implementation
    public static func calculateOutsets(_ stdDeviation: WebCore.FloatSize) -> WebCore.IntOutsets {
        feGaussianBlurOutsets(stdDeviation).intOutsets()
    }

    /// FEGaussianBlur::supportedFilterRenderingModes().
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        var accelerated = false
        #if USE_CORE_IMAGE
        accelerated = true
        #elseif USE_SKIA
        accelerated = m_parameters.edgeMode == .None
        #endif
        var graphicsContext = false
        #if HAVE_CGSTYLE_COLORMATRIX_BLUR && HAVE_CGSTYLE_FIXES_DROP_SHADOW_BLUR
        graphicsContext = m_parameters.stdDeviationX == m_parameters.stdDeviationY && m_parameters.edgeMode == .None
        #endif
        return supportedModes(preferred, accelerated: accelerated, graphicsContext: graphicsContext)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
