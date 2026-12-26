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

import WebCore_Private.Core.FEConvolveMatrix
import WebCore_Private.Core.FEConvolveMatrixParameters
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.IntPoint
import WebCore_Private.Core.IntSize
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.EdgeModeType {
    /// The name FEConvolveMatrix's externalRepresentation() gives the edge mode.
    fileprivate var dumpName: Swift.String {
        switch self {
        case .Unknown: "UNKNOWN"
        case .Duplicate: "DUPLICATE"
        case .Wrap: "WRAP"
        case .None: "NONE"
        @unknown default: ""
        }
    }
}

extension WebCore.FEConvolveMatrix {
    /// FEConvolveMatrix::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feConvolveMatrix", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" order=\"")
        ts.append(m_parameters.kernelSize)
        ts.write("\"")
        ts.write(" kernelMatrix=\"")
        ts.append(m_parameters.kernel)
        ts.write("\"")
        ts.write(" divisor=\"")
        ts.append(m_parameters.divisor)
        ts.write("\"")
        ts.write(" bias=\"")
        ts.append(m_parameters.bias)
        ts.write("\"")
        ts.write(" target=\"")
        ts.append(m_parameters.targetOffset)
        ts.write("\"")
        ts.write(" edgeMode=\"")
        ts.write(m_parameters.edgeMode.dumpName)
        ts.write("\"")
        ts.write(" kernelUnitLength=\"")
        ts.append(m_parameters.kernelUnitLength)
        ts.write("\"")
        ts.write(" preserveAlpha=\"")
        ts.append(m_parameters.preserveAlpha)
        ts.write("\"")
        ts.write("]\n")
        return ts.release()
    }

    /// FEConvolveMatrix::setKernel().
    @cxx
    @implementation
    public func setKernel(_ kernel: WebCore.ConvolveMatrixKernel) {
        m_parameters.kernel = kernel
    }

    /// FEConvolveMatrix::setKernelSize().
    @cxx
    @implementation
    public func setKernelSize(_ kernelSize: WebCore.IntSize) {
        #if ASSERT_ENABLED
        precondition(kernelSize.width() > 0)
        precondition(kernelSize.height() > 0)
        #endif
        m_parameters.kernelSize = kernelSize
    }

    /// FEConvolveMatrix::setDivisor(): whether the divisor changed.
    @cxx
    @implementation
    public func setDivisor(_ divisor: Float) -> Bool {
        #if ASSERT_ENABLED
        precondition(divisor != 0)
        #endif
        if m_parameters.divisor == divisor {
            return false
        }
        m_parameters.divisor = divisor
        return true
    }

    /// FEConvolveMatrix::setBias(): whether the bias changed.
    @cxx
    @implementation
    public func setBias(_ bias: Float) -> Bool {
        if m_parameters.bias == bias {
            return false
        }
        m_parameters.bias = bias
        return true
    }

    /// FEConvolveMatrix::setTargetOffset(): whether the offset changed, the offset inside the kernel.
    @cxx
    @implementation
    public func setTargetOffset(_ targetOffset: WebCore.IntPoint) -> Bool {
        // IntRect(IntPoint::zero(), kernelSize).contains(targetOffset): half-open, so an empty
        // kernel contains nothing.
        #if ASSERT_ENABLED
        precondition(targetOffset.x() >= 0 && targetOffset.x() < m_parameters.kernelSize.width())
        precondition(targetOffset.y() >= 0 && targetOffset.y() < m_parameters.kernelSize.height())
        #endif
        let current = m_parameters.targetOffset
        if current.x() == targetOffset.x() && current.y() == targetOffset.y() {
            return false
        }
        m_parameters.targetOffset = targetOffset
        return true
    }

    /// FEConvolveMatrix::setEdgeMode(): whether the edge mode changed.
    @cxx
    @implementation
    public func setEdgeMode(_ edgeMode: WebCore.EdgeModeType) -> Bool {
        if m_parameters.edgeMode == edgeMode {
            return false
        }
        m_parameters.edgeMode = edgeMode
        return true
    }

    /// FEConvolveMatrix::setKernelUnitLength(): whether the length changed.
    @cxx
    @implementation
    public func setKernelUnitLength(_ kernelUnitLength: WebCore.FloatPoint) -> Bool {
        #if ASSERT_ENABLED
        precondition(kernelUnitLength.x() > 0)
        precondition(kernelUnitLength.y() > 0)
        #endif
        let current = m_parameters.kernelUnitLength
        if current.x() == kernelUnitLength.x() && current.y() == kernelUnitLength.y() {
            return false
        }
        m_parameters.kernelUnitLength = kernelUnitLength
        return true
    }

    /// FEConvolveMatrix::setPreserveAlpha(): whether the flag changed.
    @cxx
    @implementation
    public func setPreserveAlpha(_ preserveAlpha: Bool) -> Bool {
        if m_parameters.preserveAlpha == preserveAlpha {
            return false
        }
        m_parameters.preserveAlpha = preserveAlpha
        return true
    }

    /// FEConvolveMatrix::supportedFilterRenderingModes(): Core Image applies it for no edge mode.
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        var accelerated = false
        #if USE_CORE_IMAGE
        accelerated = m_parameters.edgeMode == .None
        #endif
        return supportedModes(preferred, accelerated: accelerated)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
