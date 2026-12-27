// Copyright (C) 2006 Apple Inc. All rights reserved.
// Copyright (C) 2012 Rik Cabanier (cabanier@adobe.com)
// Copyright (C) 2014 Adobe Systems Incorporated. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.GraphicsTypes
import wtf.Core.text.WTFString

// The composite operators' names, in CompositeOperator's order.
private let compositeOperators: [(name: Swift.String, operation: WebCore.CompositeOperator)] = [
    ("clear", .Clear),
    ("copy", .Copy),
    ("source-over", .SourceOver),
    ("source-in", .SourceIn),
    ("source-out", .SourceOut),
    ("source-atop", .SourceAtop),
    ("destination-over", .DestinationOver),
    ("destination-in", .DestinationIn),
    ("destination-out", .DestinationOut),
    ("destination-atop", .DestinationAtop),
    ("xor", .XOR),
    ("darker", .PlusDarker),
    ("lighter", .PlusLighter),
    ("difference", .Difference),
]

// The blend modes' names, in BlendMode's order from BlendMode::Normal.
private let blendOperators: [(name: Swift.String, mode: WebCore.BlendMode)] = [
    ("normal", .Normal),
    ("multiply", .Multiply),
    ("screen", .Screen),
    ("darken", .Darken),
    ("lighten", .Lighten),
    ("overlay", .Overlay),
    ("color-dodge", .ColorDodge),
    ("color-burn", .ColorBurn),
    ("hard-light", .HardLight),
    ("soft-light", .SoftLight),
    ("difference", .Difference),
    ("exclusion", .Exclusion),
    ("hue", .Hue),
    ("saturation", .Saturation),
    ("color", .Color),
    ("luminosity", .Luminosity),
    ("plus-darker", .PlusDarker),
    ("plus-lighter", .PlusLighter),
]

// A String's == of an ASCII literal: the same code units, compared in place.
private func stringEqualsASCII(_ string: borrowing WTF.String, _ literal: Swift.String) -> Bool {
    let expected: Span<UInt8> = literal.utf8.span
    guard Int(string.length()) == expected.count else {
        return false
    }
    if string.is8Bit() {
        let characters: Span<WTF.Latin1Character> = string.span8()
        for index in expected.indices where characters[index].value != expected[index] {
            return false
        }
    } else {
        let characters: Span<UInt16> = string.checkedSpan16()
        for index in expected.indices where characters[index] != UInt16(expected[index]) {
            return false
        }
    }
    return true
}

extension WebCore {
    /// The blend mode named `s`, or none.
    @cxx
    @implementation
    public static func parseBlendMode(_ s: WTF.String) -> WebCore.OptionalBlendMode {
        for blendOperator in blendOperators where stringEqualsASCII(s, blendOperator.name) {
            return .init(blendOperator.mode)
        }
        return .init()
    }

    /// The composite operator named `s` with the normal blend mode, or source-over with the blend mode named `s`, or
    /// none.
    @cxx
    @implementation
    public static func parseCompositeAndBlendOperator(_ s: WTF.String) -> WebCore.OptionalCompositeAndBlendOperator {
        // "darker" is a legacy, non-standard name for PlusDarker and is not a valid <composite-mode>, so don't accept it.
        for compositeOperator in compositeOperators where compositeOperator.operation != .PlusDarker {
            if stringEqualsASCII(s, compositeOperator.name) {
                return .init(WebCore.CompositeMode(operation: compositeOperator.operation, blendMode: .Normal))
            }
        }

        if let blendMode = parseBlendMode(s).value {
            // For now, blending will always assume source-over. This will be fixed in the future
            return .init(WebCore.CompositeMode(operation: .SourceOver, blendMode: blendMode))
        }

        return .init()
    }
}

#endif // ENABLE_WEBCORE_SWIFT
