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

import WebCore_Private.Core.Color
import WebCore_Private.Core.FEDiffuseLighting
import WebCore_Private.Core.FELighting
import WebCore_Private.Core.FELightingParameters
import WebCore_Private.Core.FESpecularLighting
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.FELighting {
    /// FELighting::setSurfaceScale(): whether the scale changed.
    @cxx
    @implementation
    public func setSurfaceScale(_ surfaceScale: Float) -> Bool {
        if m_parameters.surfaceScale == surfaceScale {
            return false
        }
        m_parameters.surfaceScale = surfaceScale
        return true
    }

    /// FELighting::setKernelUnitLengthX(): whether the length changed.
    @cxx
    @implementation
    public func setKernelUnitLengthX(_ kernelUnitLengthX: Float) -> Bool {
        if m_parameters.kernelUnitLengthX == kernelUnitLengthX {
            return false
        }
        m_parameters.kernelUnitLengthX = kernelUnitLengthX
        return true
    }

    /// FELighting::setKernelUnitLengthY(): whether the length changed.
    @cxx
    @implementation
    public func setKernelUnitLengthY(_ kernelUnitLengthY: Float) -> Bool {
        if m_parameters.kernelUnitLengthY == kernelUnitLengthY {
            return false
        }
        m_parameters.kernelUnitLengthY = kernelUnitLengthY
        return true
    }

    /// FELighting::setLightingColor(): whether the color changed.
    @cxx
    @implementation
    public func setLightingColor(_ lightingColor: WebCore.Color) -> Bool {
        if m_lightingColor == lightingColor {
            return false
        }
        m_lightingColor = lightingColor
        return true
    }

    // Changes m_parameters in place for FEDiffuseLighting and FESpecularLighting, which have no Swift file of their own
    // and cannot reach the inherited field.
    fileprivate func updateParameters(_ change: (inout WebCore.FELightingParameters) -> Bool) -> Bool {
        change(&m_parameters)
    }
}

extension WebCore.FEDiffuseLighting {
    /// FEDiffuseLighting::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feDiffuseLighting", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" surfaceScale=\"")
        ts.append(surfaceScale())
        ts.write("\"")
        ts.write(" diffuseConstant=\"")
        ts.append(diffuseConstant())
        ts.write("\"")
        ts.write(" kernelUnitLength=\"")
        ts.append(kernelUnitLengthX())
        ts.write(", ")
        ts.append(kernelUnitLengthY())
        ts.write("\"")
        ts.write("]\n")
        return ts.release()
    }

    /// FEDiffuseLighting::setDiffuseConstant(): whether the constant, raised to zero, changed.
    @cxx
    @implementation
    public func setDiffuseConstant(_ diffuseConstant: Float) -> Bool {
        let constant = max(diffuseConstant, 0)
        return updateParameters { parameters in
            if parameters.diffuseConstant == constant {
                return false
            }
            parameters.diffuseConstant = constant
            return true
        }
    }
}

extension WebCore.FESpecularLighting {
    /// FESpecularLighting::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feSpecularLighting", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" surfaceScale=\"")
        ts.append(surfaceScale())
        ts.write("\"")
        ts.write(" specularConstant=\"")
        ts.append(specularConstant())
        ts.write("\"")
        ts.write(" specularExponent=\"")
        ts.append(specularExponent())
        ts.write("\"")
        ts.write("]\n")
        return ts.release()
    }

    /// FESpecularLighting::setSpecularConstant(): whether the constant, raised to zero, changed.
    @cxx
    @implementation
    public func setSpecularConstant(_ specularConstant: Float) -> Bool {
        let constant = max(specularConstant, 0)
        return updateParameters { parameters in
            if parameters.specularConstant == constant {
                return false
            }
            parameters.specularConstant = constant
            return true
        }
    }

    /// FESpecularLighting::setSpecularExponent(): whether the exponent, clamped to 1...128, changed.
    ///
    /// A NaN stays NaN, as clampTo<float> leaves it.
    @cxx
    @implementation
    public func setSpecularExponent(_ specularExponent: Float) -> Bool {
        let exponent: Float = specularExponent >= 128 ? 128 : (specularExponent <= 1 ? 1 : specularExponent)
        return updateParameters { parameters in
            if parameters.specularExponent == exponent {
                return false
            }
            parameters.specularExponent = exponent
            return true
        }
    }
}

#endif // ENABLE_WEBCORE_SWIFT
