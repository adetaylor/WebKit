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

import WebCore_Private.Core.FilterEffect
import WebCore_Private.Core.FilterFunction
import WebCore_Private.Core.ScrollingCoordinatorTypes
internal import wtf

/// The formatting flags of a TextStream, which an effect's text is written with.
typealias FilterTextStreamFlags = WebCore.TextStreamFormattingFlags

extension WTF.TextStream {
    /// `ts << "text"_s`, which Swift cannot write: it has no ASCIILiteral literal.
    mutating func write(_ text: Swift.String) {
        appendUTF8(text.utf8.span)
    }
}

extension WebCore.FilterEffect {
    /// A stream that writes what the caller's would, started with an effect's indent and name, and with what
    /// FilterEffect::externalRepresentation() writes, which the effects' text overrides cannot call as they cannot call super.
    func makeExternalRepresentationStream(
        _ name: Swift.String,
        _ indent: Int32,
        _ formattingFlags: FilterTextStreamFlags,
        _ containerSizeLimit: UInt32,
        _ representation: WebCore.FilterRepresentation
    ) -> WTF.TextStream {
        var ts = WTF.TextStream(.MultipleLine, formattingFlags, containerSizeLimit)
        ts.setIndent(indent)
        ts.writeIndent()
        ts.write(name)

        // FIXME: We should dump the subRegions of the filter primitives here later. This isn't
        // possible at the moment, because we need more detailed informations from the target object.
        if representation == .Debugging {
            ts.increaseIndent(1)
            ts.startGroup()
            ts.write("operating colorspace ")
            ts.append(operatingColorSpaceValue())
            ts.endGroup()
            ts.decreaseIndent(1)
        }
        return ts
    }
}

#endif // ENABLE_WEBCORE_SWIFT
