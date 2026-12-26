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

import WebCore_Private.Core.FEColorMatrix
import WebCore_Private.Core.FEColorMatrixParameters
import WebCore_Private.Core.FilterRenderingMode
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.ColorMatrixType {
    /// The name FEColorMatrix's externalRepresentation() gives the type.
    fileprivate var dumpName: Swift.String {
        switch self {
        case .FECOLORMATRIX_TYPE_UNKNOWN: "UNKNOWN"
        case .FECOLORMATRIX_TYPE_MATRIX: "MATRIX"
        case .FECOLORMATRIX_TYPE_SATURATE: "SATURATE"
        case .FECOLORMATRIX_TYPE_HUEROTATE: "HUEROTATE"
        case .FECOLORMATRIX_TYPE_LUMINANCETOALPHA: "LUMINANCETOALPHA"
        @unknown default: ""
        }
    }
}

extension WebCore.FEColorMatrix {
    /// FEColorMatrix::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feColorMatrix", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" type=\"")
        ts.write(m_parameters.type.dumpName)
        ts.write("\"")
        let count = Int(m_parameters.values.size())
        if count > 0 {
            ts.write(" values=\"")
            for index in 0..<count {
                if index > 0 {
                    ts.write(" ")
                }
                ts.append(m_parameters.values[index])
            }
            ts.write("\"")
        }
        ts.write("]\n")
        return ts.release()
    }

    /// FEColorMatrix::setType(): whether the type changed.
    @cxx
    @implementation
    public func setType(_ type: WebCore.ColorMatrixType) -> Bool {
        if m_parameters.type == type {
            return false
        }
        m_parameters.type = type
        return true
    }

    /// FEColorMatrix::setValues(): whether the values changed.
    @cxx
    @implementation
    public func setValues(_ values: WebCore.ColorMatrixValues) -> Bool {
        if floatVectorsAreEqual(m_parameters.values, values) {
            return false
        }
        m_parameters.values = values
        return true
    }

    /// FEColorMatrix::areValuesValidForType(): whether the count of values is the one the type reads.
    @cxx
    @implementation
    public static func areValuesValidForType(_ type: WebCore.ColorMatrixType, _ values: WebCore.ColorMatrixValues) -> Bool {
        switch type {
        case .FECOLORMATRIX_TYPE_MATRIX:
            return values.size() == 20
        case .FECOLORMATRIX_TYPE_SATURATE, .FECOLORMATRIX_TYPE_HUEROTATE:
            return values.size() == 1
        case .FECOLORMATRIX_TYPE_LUMINANCETOALPHA:
            return true
        case .FECOLORMATRIX_TYPE_UNKNOWN:
            return false
        @unknown default:
            return false
        }
    }

    /// FEColorMatrix::supportedFilterRenderingModes().
    @cxx
    @implementation
    override func supportedFilterRenderingModes(_ preferred: WebCore.FilterRenderingModes) -> WebCore.FilterRenderingModes {
        var accelerated = false
        #if USE_CORE_IMAGE
        if m_parameters.type != .FECOLORMATRIX_TYPE_UNKNOWN { accelerated = true }
        #endif
        #if USE_SKIA
        accelerated = true
        #endif
        var graphicsContext = false
        #if HAVE_CGSTYLE_COLORMATRIX_BLUR
        let type = m_parameters.type
        if type == .FECOLORMATRIX_TYPE_MATRIX || type == .FECOLORMATRIX_TYPE_SATURATE || type == .FECOLORMATRIX_TYPE_HUEROTATE {
            graphicsContext = true
        }
        #endif
        return supportedModes(preferred, accelerated: accelerated, graphicsContext: graphicsContext)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
