// Copyright (C) 2005 Frerich Raabe <raabe@kde.org>
// Copyright (C) 2006, 2009, 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
// IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
// OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
// IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
// INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
// NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.Node
internal import wtf.Core.text.WTFString

// WTF::deprecatedIsSpaceOrNewline: the Latin-1 ASCII white space, or any other code unit whose bidirectional class is
// white space neutral (U+1680, U+2000 to U+200A, U+2028, U+205F and U+3000). The inline function calls the ICU entry
// point u_charDirection, which the Swift importer does not resolve at link time, so it is spelled out here.
func isSpaceOrNewline(_ unit: UInt16) -> Bool {
    if unit < 0x100 {
        return unit == 0x20 || (unit >= 0x09 && unit <= 0x0D)
    }
    switch unit {
    case 0x1680, 0x2000...0x200A, 0x2028, 0x205F, 0x3000:
        return true
    default:
        return false
    }
}

// A decimal number of digits with at most one dot, read a code unit at a time. Up to 15 digits are an integer below
// 2^53 and a power of ten that are both exact doubles, so one division rounds the way the decimal text converts.
// Anything longer is converted from its text.
struct XPathDecimal {
    private static let minusSign: UInt16 = 0x2D
    private static let dot: UInt16 = 0x2E
    private static let digitZero: UInt16 = 0x30
    private static let digitNine: UInt16 = 0x39
    private static let maxExactDigits = 15

    private(set) var digitCount = 0
    private var fractionDigitCount = 0
    private var mantissa: UInt64 = 0
    private var sawDot = false

    // Whether the code unit is a digit or the first dot, and so part of the number.
    mutating func append(_ unit: UInt16) -> Bool {
        if unit >= Self.digitZero && unit <= Self.digitNine {
            digitCount += 1
            if sawDot {
                fractionDigitCount += 1
            }
            if digitCount <= Self.maxExactDigits {
                mantissa = mantissa * 10 + UInt64(unit - Self.digitZero)
            }
            return true
        }
        if unit == Self.dot && !sawDot {
            sawDot = true
            return true
        }
        return false
    }

    // The value, or nil when the number has more digits than an exact double holds.
    func exactValue() -> Double? {
        if digitCount > Self.maxExactDigits {
            return nil
        }
        var divisor = 1.0
        for _ in 0..<fractionDigitCount {
            divisor *= 10
        }
        return Double(mantissa) / divisor
    }

    // The value of the text of a number, which has the digits and the dot and no other code unit.
    static func value(ofText units: some Sequence<UInt16>, isNegative: Bool) -> Double? {
        var text = Swift.String()
        if isNegative {
            text.append("-")
        }
        for unit in units {
            text.unicodeScalars.append(Unicode.Scalar(UInt8(truncatingIfNeeded: unit)))
        }
        return Double(text)
    }

    // The value of a number token: digits with at most one dot.
    static func value(ofLiteral units: ArraySlice<UInt16>) -> Double {
        var decimal = XPathDecimal()
        guard units.allSatisfy({ decimal.append($0) }) else {
            return 0
        }
        if decimal.digitCount > 0, let exact = decimal.exactValue() {
            return exact
        }
        return value(ofText: units, isNegative: false) ?? 0
    }

    // Converts the text the way the XPath number() function does: optional whitespace around a decimal
    // number with an optional minus sign, and NaN for anything else.
    static func value(of string: WTF.String) -> Double {
        var start: UInt32 = 0
        var end = string.length()
        while start < end && isSpaceOrNewline(string[start]) {
            start += 1
        }
        while end > start && isSpaceOrNewline(string[end - 1]) {
            end -= 1
        }

        var index = start
        let isNegative = index < end && string[index] == Self.minusSign
        if isNegative {
            index += 1
        }

        var decimal = XPathDecimal()
        guard (index..<end).allSatisfy({ decimal.append(string[$0]) }) else {
            return .nan
        }
        if decimal.digitCount == 0 {
            return .nan
        }
        if let magnitude = decimal.exactValue() {
            return isNegative ? -magnitude : magnitude
        }
        return value(ofText: (index..<end).lazy.map { string[$0] }, isNegative: isNegative) ?? .nan
    }
}

extension XPathValue {
    func toBoolean() -> Bool {
        switch self {
        case .boolean(let value):
            value
        case .number(let value):
            value != 0 && !value.isNaN
        case .string(let value):
            !value.isEmpty()
        case .nodeSet(let value):
            !value.nodes.isEmpty
        }
    }

    func toNumber() -> Double {
        switch self {
        case .boolean(let value):
            value ? 1 : 0
        case .number(let value):
            value
        case .string(let value):
            XPathDecimal.value(of: value)
        case .nodeSet:
            XPathDecimal.value(of: toString())
        }
    }

    func toString() -> WTF.String {
        switch self {
        case .boolean(let value):
            return WTF.String(value ? "true" : "false")
        case .number(let value):
            if value.isNaN {
                return WTF.String("NaN")
            }
            if value == 0 {
                return WTF.String("0")
            }
            if value.isInfinite {
                return WTF.String(value < 0 ? "-Infinity" : "Infinity")
            }
            return WTF.String.number(value)
        case .string(let value):
            return value
        case .nodeSet(let value):
            guard let node = value.firstNode() else {
                return makeEmptyString()
            }
            return node.xpathStringValue
        }
    }
}
