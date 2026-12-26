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
import WebCore_Private.Core.FEOffset
import WebCore_Private.Core.FEOffsetParameters
import WebCore_Private.Core.FilterSwiftBridge
import WebCore_Private.Core.FloatSize
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.FEOffset {
    /// FEOffset::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEOffset) -> Bool {
        m_parameters.dx == other.m_parameters.dx
            && m_parameters.dy == other.m_parameters.dy
    }

    /// FEOffset::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feOffset", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" dx=\"")
        ts.append(m_parameters.dx)
        ts.write("\" dy=\"")
        ts.append(m_parameters.dy)
        ts.write("\"")
        ts.write("]\n")
        return ts.release()
    }

    /// FEOffset::setDx(): whether the offset changed.
    @cxx
    @implementation
    public func setDx(_ dx: Float) -> Bool {
        if m_parameters.dx == dx {
            return false
        }
        m_parameters.dx = dx
        return true
    }

    /// FEOffset::setDy(): whether the offset changed.
    @cxx
    @implementation
    public func setDy(_ dy: Float) -> Bool {
        if m_parameters.dy == dy {
            return false
        }
        m_parameters.dy = dy
        return true
    }

    /// FEOffset::calculateOutsets(): the outsets of the offset, which feOffsetOutsets() computes.
    @cxx
    @implementation
    public static func calculateOutsets(_ offset: WebCore.FloatSize) -> WebCore.IntOutsets {
        feOffsetOutsets(offset).intOutsets()
    }
}

#endif // ENABLE_WEBCORE_SWIFT
