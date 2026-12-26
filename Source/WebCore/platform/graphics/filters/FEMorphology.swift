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

import WebCore_Private.Core.FEMorphology
import WebCore_Private.Core.FEMorphologyParameters
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.MorphologyOperatorType {
    /// The name FEMorphology's externalRepresentation() gives the operator.
    fileprivate var dumpName: Swift.String {
        switch self {
        case .Unknown: "UNKNOWN"
        case .Erode: "ERODE"
        case .Dilate: "DILATE"
        @unknown default: ""
        }
    }
}

extension WebCore.FEMorphology {
    /// FEMorphology::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEMorphology) -> Bool {
        m_parameters.type == other.m_parameters.type
            && m_parameters.radiusX == other.m_parameters.radiusX
            && m_parameters.radiusY == other.m_parameters.radiusY
    }

    /// FEMorphology::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feMorphology", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" operator=\"")
        ts.write(m_parameters.type.dumpName)
        ts.write("\"")
        ts.write(" radius=\"")
        ts.append(m_parameters.radiusX)
        ts.write(", ")
        ts.append(m_parameters.radiusY)
        ts.write("\"")
        ts.write("]\n")
        return ts.release()
    }

    /// FEMorphology::setMorphologyOperator(): whether the operator changed.
    @cxx
    @implementation
    public func setMorphologyOperator(_ type: WebCore.MorphologyOperatorType) -> Bool {
        if m_parameters.type == type {
            return false
        }
        m_parameters.type = type
        return true
    }

    /// FEMorphology::setRadiusX(): whether the radius, clamped to at least 0, changed.
    @cxx
    @implementation
    public func setRadiusX(_ radiusX: Float) -> Bool {
        // std::max(0.0f, radiusX) is (0.0f < radiusX) ? radiusX : 0.0f: -0 and NaN give +0.
        let clamped: Float = (0 < radiusX) ? radiusX : 0
        if m_parameters.radiusX == clamped {
            return false
        }
        m_parameters.radiusX = clamped
        return true
    }

    /// FEMorphology::setRadiusY(): whether the radius, clamped to at least 0, changed.
    @cxx
    @implementation
    public func setRadiusY(_ radiusY: Float) -> Bool {
        // std::max(0.0f, radiusY) is (0.0f < radiusY) ? radiusY : 0.0f: -0 and NaN give +0.
        let clamped: Float = (0 < radiusY) ? radiusY : 0
        if m_parameters.radiusY == clamped {
            return false
        }
        m_parameters.radiusY = clamped
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
