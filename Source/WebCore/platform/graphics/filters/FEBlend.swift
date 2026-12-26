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

import WebCore_Private.Core.FEBlend
import WebCore_Private.Core.FEBlendParameters
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.FilterFunction
internal import wtf

extension WebCore.FEBlend {
    /// FEBlend::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEBlend) -> Bool {
        m_parameters.mode == other.m_parameters.mode
    }

    /// FEBlend::externalRepresentation(), as the text the stream of its caller gets.
    @cxx
    @implementation
    func externalRepresentationText(
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.String {
        var ts = makeExternalRepresentationStream("[feBlend", indent, formattingFlags, containerSizeLimit, representation)
        ts.write(" mode=\"")
        if m_parameters.mode == .Normal {
            ts.write("normal")
        } else {
            ts.append(WebCore.compositeOperatorName(.SourceOver, m_parameters.mode))
        }
        ts.write("\"]\n")
        return ts.release()
    }

    /// FEBlend::setBlendMode(): whether the mode changed.
    @cxx
    @implementation
    public func setBlendMode(_ mode: WebCore.BlendMode) -> Bool {
        if m_parameters.mode == mode {
            return false
        }
        m_parameters.mode = mode
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
