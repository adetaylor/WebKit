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

import WebCore_Private.Core.FEComponentTransfer
import WebCore_Private.Core.FEComponentTransferParameters
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.ComponentTransferType {
    /// The name FEComponentTransfer's externalRepresentation() gives the type.
    fileprivate var dumpName: Swift.String {
        switch self {
        case .FECOMPONENTTRANSFER_TYPE_UNKNOWN: "UNKNOWN"
        case .FECOMPONENTTRANSFER_TYPE_IDENTITY: "IDENTITY"
        case .FECOMPONENTTRANSFER_TYPE_TABLE: "TABLE"
        case .FECOMPONENTTRANSFER_TYPE_DISCRETE: "DISCRETE"
        case .FECOMPONENTTRANSFER_TYPE_LINEAR: "LINEAR"
        case .FECOMPONENTTRANSFER_TYPE_GAMMA: "GAMMA"
        @unknown default: ""
        }
    }
}

extension WTF.TextStream {
    /// operator<<(TextStream&, const ComponentTransferFunction&): the type, then the values it reads.
    fileprivate mutating func writeComponentTransferFunction(_ function: inout WebCore.ComponentTransferFunction) {
        write("type=\"")
        write(function.type.dumpName)
        switch function.type {
        case .FECOMPONENTTRANSFER_TYPE_UNKNOWN, .FECOMPONENTTRANSFER_TYPE_IDENTITY:
            break
        case .FECOMPONENTTRANSFER_TYPE_TABLE, .FECOMPONENTTRANSFER_TYPE_DISCRETE:
            write(" ")
            append(function.tableValues)
        case .FECOMPONENTTRANSFER_TYPE_LINEAR:
            write("\" slope=\"")
            append(function.slope)
            write("\" intercept=\"")
            append(function.intercept)
            write("\"")
        case .FECOMPONENTTRANSFER_TYPE_GAMMA:
            write("\" amplitude=\"")
            append(function.amplitude)
            write("\" exponent=\"")
            append(function.exponent)
            write("\" offset=\"")
            append(function.offset)
            write("\"")
        @unknown default:
            break
        }
    }
}

extension WebCore.FEComponentTransfer {
    /// FEComponentTransfer::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feComponentTransfer", indent, formattingFlags, containerSizeLimit, representation)

        ts.write("\n")
        ts.increaseIndent(2)
        ts.writeIndent()
        ts.write("{red: ")
        ts.writeComponentTransferFunction(&m_parameters.red)
        ts.write("}\n")
        ts.writeIndent()
        ts.write("{green: ")
        ts.writeComponentTransferFunction(&m_parameters.green)
        ts.write("}\n")
        ts.writeIndent()
        ts.write("{blue: ")
        ts.writeComponentTransferFunction(&m_parameters.blue)
        ts.write("}\n")
        ts.writeIndent()
        ts.write("{alpha: ")
        ts.writeComponentTransferFunction(&m_parameters.alpha)
        ts.write("}")
        ts.decreaseIndent(2)
        ts.write("]\n")
        return ts.release()
    }

    /// FEComponentTransfer::setType(): whether the type changed.
    @cxx
    @implementation
    public func setType(_ channel: WebCore.ComponentTransferChannel, _ type: WebCore.ComponentTransferType) -> Bool {
        update(channel) { function in
            if function.type == type {
                return false
            }
            function.type = type
            return true
        }
    }

    /// FEComponentTransfer::setSlope(): whether the slope changed.
    @cxx
    @implementation
    public func setSlope(_ channel: WebCore.ComponentTransferChannel, _ value: Float) -> Bool {
        update(channel) { function in
            if function.slope == value {
                return false
            }
            function.slope = value
            return true
        }
    }

    /// FEComponentTransfer::setIntercept(): whether the intercept changed.
    @cxx
    @implementation
    public func setIntercept(_ channel: WebCore.ComponentTransferChannel, _ value: Float) -> Bool {
        update(channel) { function in
            if function.intercept == value {
                return false
            }
            function.intercept = value
            return true
        }
    }

    /// FEComponentTransfer::setAmplitude(): whether the amplitude changed.
    @cxx
    @implementation
    public func setAmplitude(_ channel: WebCore.ComponentTransferChannel, _ value: Float) -> Bool {
        update(channel) { function in
            if function.amplitude == value {
                return false
            }
            function.amplitude = value
            return true
        }
    }

    /// FEComponentTransfer::setExponent(): whether the exponent changed.
    @cxx
    @implementation
    public func setExponent(_ channel: WebCore.ComponentTransferChannel, _ value: Float) -> Bool {
        update(channel) { function in
            if function.exponent == value {
                return false
            }
            function.exponent = value
            return true
        }
    }

    /// FEComponentTransfer::setOffset(): whether the offset changed.
    @cxx
    @implementation
    public func setOffset(_ channel: WebCore.ComponentTransferChannel, _ value: Float) -> Bool {
        update(channel) { function in
            if function.offset == value {
                return false
            }
            function.offset = value
            return true
        }
    }

    /// Sets a channel's table values and returns whether they changed.
    ///
    /// FEComponentTransfer::setTableValues() compared them value by value, as Vector's operator== compares floats.
    @cxx
    @implementation
    public func setTableValues(_ channel: WebCore.ComponentTransferChannel, _ values: WebCore.ComponentTransferTableValues) -> Bool {
        update(channel) { function in
            if floatVectorsAreEqual(function.tableValues, values) {
                return false
            }
            function.tableValues = values
            return true
        }
    }

    /// FEComponentTransfer::hasEqualParameters(): the four functions equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal). The fields are read through self
    /// and other, since a function passed as a borrowed parameter cannot be read without a copy of its Vector.
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEComponentTransfer) -> Bool {
        m_parameters.red.type == other.m_parameters.red.type
            && m_parameters.red.slope == other.m_parameters.red.slope
            && m_parameters.red.intercept == other.m_parameters.red.intercept
            && m_parameters.red.amplitude == other.m_parameters.red.amplitude
            && m_parameters.red.exponent == other.m_parameters.red.exponent
            && m_parameters.red.offset == other.m_parameters.red.offset
            && floatVectorsAreEqual(m_parameters.red.tableValues, other.m_parameters.red.tableValues)
            && m_parameters.green.type == other.m_parameters.green.type
            && m_parameters.green.slope == other.m_parameters.green.slope
            && m_parameters.green.intercept == other.m_parameters.green.intercept
            && m_parameters.green.amplitude == other.m_parameters.green.amplitude
            && m_parameters.green.exponent == other.m_parameters.green.exponent
            && m_parameters.green.offset == other.m_parameters.green.offset
            && floatVectorsAreEqual(m_parameters.green.tableValues, other.m_parameters.green.tableValues)
            && m_parameters.blue.type == other.m_parameters.blue.type
            && m_parameters.blue.slope == other.m_parameters.blue.slope
            && m_parameters.blue.intercept == other.m_parameters.blue.intercept
            && m_parameters.blue.amplitude == other.m_parameters.blue.amplitude
            && m_parameters.blue.exponent == other.m_parameters.blue.exponent
            && m_parameters.blue.offset == other.m_parameters.blue.offset
            && floatVectorsAreEqual(m_parameters.blue.tableValues, other.m_parameters.blue.tableValues)
            && m_parameters.alpha.type == other.m_parameters.alpha.type
            && m_parameters.alpha.slope == other.m_parameters.alpha.slope
            && m_parameters.alpha.intercept == other.m_parameters.alpha.intercept
            && m_parameters.alpha.amplitude == other.m_parameters.alpha.amplitude
            && m_parameters.alpha.exponent == other.m_parameters.alpha.exponent
            && m_parameters.alpha.offset == other.m_parameters.alpha.offset
            && floatVectorsAreEqual(m_parameters.alpha.tableValues, other.m_parameters.alpha.tableValues)
    }

    // The function of a channel, to change in place. A channel outside the four traps, as RELEASE_ASSERT_NOT_REACHED() did.
    private func update(
        _ channel: WebCore.ComponentTransferChannel,
        _ change: (inout WebCore.ComponentTransferFunction) -> Bool
    ) -> Bool {
        switch channel {
        case .Red:
            return change(&m_parameters.red)
        case .Green:
            return change(&m_parameters.green)
        case .Blue:
            return change(&m_parameters.blue)
        case .Alpha:
            return change(&m_parameters.alpha)
        @unknown default:
            preconditionFailure("a component transfer channel is one of four")
        }
    }
}

// Vector<float>'s operator==: the same count, and each pair of floats equal (so NaN is never equal, and -0 equals 0).
// FEColorMatrix's setValues() compares its values the same way.
func floatVectorsAreEqual(
    _ a: borrowing WebCore.ComponentTransferTableValues,
    _ b: borrowing WebCore.ComponentTransferTableValues
) -> Bool {
    let count = Int(a.size())
    if count != Int(b.size()) {
        return false
    }
    for index in 0..<count where a[index] != b[index] {
        return false
    }
    return true
}

#endif // ENABLE_WEBCORE_SWIFT
