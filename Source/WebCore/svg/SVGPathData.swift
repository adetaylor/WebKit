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

// The safe Span overloads Swift synthesizes for the C++ span parameters call Cxx's Span(_unsafeCxxSpan:), which Xcode
// builds don't find unless this file imports Cxx.
private import Cxx
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.PathElement
import WebCore_Private.Core.PathTraversalState
import WebCore_Private.Core.SVGPathData

// What this file replaces: SVGPathStringViewSource and the parts of SVGPathParser and SVGParserUtilities that parse path
// text (genericParseNumber, parseArcFlag, parseFloatPoint) into the consumer calls of SVGPathParser's Normalized and
// Unaltered modes. The parse is a pure function of the text, so it runs ahead of the consumer: each call parses commands
// until it holds svgPathChunkRecordLimit records, and SVGPathUtilities.cpp replays them into the SVGPathConsumer, which
// may stop the parse after any command (continueConsuming()). The parser's state is carried between calls in a span of
// UInt32 the caller owns, so a call never re-parses text a previous call consumed.
//
// Floating point: clang contracts a*b + c into a fused multiply-add within one expression
// (-ffp-contract=on); the sites that clang fuses are written with addingProduct and marked FUSED below.
//
// The values below repeat those in SVGPathData.h; keep the two in step.
private let chunkRecordLimit = 64
private let recordCapacity = 72
private let stateSize = 16
private let invalidBuffers: UInt32 = 0xFFFF_FFFF

private let phaseStart: UInt32 = 0
private let phaseRunning: UInt32 = 1
private let phaseDone: UInt32 = 2
private let phaseFailed: UInt32 = 3

private let flagClosed: UInt8 = 1 << 0
private let flagLargeArc: UInt8 = 1 << 1
private let flagSweep: UInt8 = 1 << 2
private let flagIncrement: UInt8 = 1 << 6
private let flagEnd: UInt8 = 1 << 7

// SVGPathSegType.
private let segUnknown: UInt8 = 0
private let segClosePath: UInt8 = 1
private let segMoveToAbs: UInt8 = 2
private let segMoveToRel: UInt8 = 3
private let segLineToAbs: UInt8 = 4
private let segLineToRel: UInt8 = 5
private let segCubicAbs: UInt8 = 6
private let segCubicRel: UInt8 = 7
private let segQuadraticAbs: UInt8 = 8
private let segQuadraticRel: UInt8 = 9
private let segArcAbs: UInt8 = 10
private let segArcRel: UInt8 = 11
private let segHorizontalAbs: UInt8 = 12
private let segHorizontalRel: UInt8 = 13
private let segVerticalAbs: UInt8 = 14
private let segVerticalRel: UInt8 = 15
private let segCubicSmoothAbs: UInt8 = 16
private let segCubicSmoothRel: UInt8 = 17
private let segQuadraticSmoothAbs: UInt8 = 18
private let segQuadraticSmoothRel: UInt8 = 19

private let gOneOverThree: Float = 1 / 3

private protocol SVGPathCodeUnit: UnsignedInteger, FixedWidthInteger {}
extension UInt8: SVGPathCodeUnit {}
extension UInt16: SVGPathCodeUnit {}

@inline(always)
private func code<CodeUnit: SVGPathCodeUnit>(_ unit: CodeUnit) -> UInt32 {
    UInt32(truncatingIfNeeded: unit)
}

@inline(always)
private func isDigit(_ c: UInt32) -> Bool { c >= 0x30 && c <= 0x39 }

// WTF::isASCIIWhitespace: space, \t, \n, \f, \r.
@inline(always)
private func isWhitespace(_ c: UInt32) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D }

private struct Point {
    var x: Float
    var y: Float

    static var zero: Point { Point(x: 0, y: 0) }
}

private func isValidRange(_ x: Float) -> Bool {
    x >= -Float.greatestFiniteMagnitude && x <= Float.greatestFiniteMagnitude
}

private func skipSpaces<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) -> Bool {
    while position < text.count && isWhitespace(code(text[position])) {
        position += 1
    }
    return position < text.count
}

// skipOptionalSVGSpacesOrDelimiter() with the delimiter ','.
private func skipSpacesOrComma<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) {
    if position >= text.count {
        return
    }
    let c = code(text[position])
    if !isWhitespace(c) && c != 0x2C {
        return
    }
    if !skipSpaces(text, &position) {
        return
    }
    if code(text[position]) != 0x2C {
        return
    }
    position += 1
    _ = skipSpaces(text, &position)
}

// genericParseNumber<Float>() with SuffixSkippingPolicy::Skip.
private func parseNumber<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) -> Float? {
    let end = text.count
    var sign: Float = 1
    if position < end && code(text[position]) == 0x2B {
        position += 1
    } else if position < end && code(text[position]) == 0x2D {
        position += 1
        sign = -1
    }

    if position >= end || (!isDigit(code(text[position])) && code(text[position]) != 0x2E) {
        return nil
    }

    // The integer part, built right to left.
    let digitsStart = position
    while position < end && isDigit(code(text[position])) {
        position += 1
    }

    var integer: Float = 0
    if position > digitsStart {
        var multiplier: Float = 1
        var index = position
        while index > digitsStart {
            // FUSED: integer += multiplier * digit.
            integer = integer.addingProduct(multiplier, Float(code(text[index - 1]) - 0x30))
            multiplier *= 10
            index -= 1
        }
        if !isValidRange(integer) {
            return nil
        }
    }

    var decimal: Float = 0
    if position < end && code(text[position]) == 0x2E {
        position += 1
        if position >= end || !isDigit(code(text[position])) {
            return nil
        }
        var frac: Float = 1
        while position < end && isDigit(code(text[position])) {
            frac *= Float(0.1)
            // FUSED: decimal += digit * frac.
            decimal = decimal.addingProduct(Float(code(text[position]) - 0x30), frac)
            position += 1
        }
    }

    var number = integer + decimal
    number *= sign

    // The exponent: needs a following character, and is not the start of an "ex" or "em" unit.
    if end - position > 1 {
        let e = code(text[position])
        let next = code(text[position + 1])
        if (e == 0x65 || e == 0x45) && next != 0x78 && next != 0x6D {
            position += 1
            var exponentIsNegative = false
            if code(text[position]) == 0x2B {
                position += 1
            } else if code(text[position]) == 0x2D {
                position += 1
                exponentIsNegative = true
            }

            if position >= end || !isDigit(code(text[position])) {
                return nil
            }

            var exponent: Float = 0
            while position < end && isDigit(code(text[position])) {
                exponent *= 10
                exponent += Float(code(text[position]) - 0x30)
                position += 1
            }

            if exponentIsNegative {
                exponent = -exponent
            }
            // numeric_limits<float>::max_exponent10.
            if exponent > 38 {
                return nil
            }
            if exponent != 0 {
                number *= Float(pow(10.0, Double(exponent)))
            }
        }
    }

    if !isValidRange(number) {
        return nil
    }

    skipSpacesOrComma(text, &position)
    return number
}

private func parsePoint<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) -> Point? {
    guard let x = parseNumber(text, &position) else {
        return nil
    }
    guard let y = parseNumber(text, &position) else {
        return nil
    }
    return Point(x: x, y: y)
}

private func parseArcFlag<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) -> Bool? {
    if position >= text.count {
        return nil
    }
    let c = code(text[position])
    position += 1
    let flag: Bool
    if c == 0x30 {
        flag = false
    } else if c == 0x31 {
        flag = true
    } else {
        return nil
    }
    skipSpacesOrComma(text, &position)
    return flag
}

// SVGPathStringViewSource::parseSVGSegmentType(): consumes one character. The caller has checked one remains.
private func parseSegmentType<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int) -> UInt8 {
    let c = code(text[position])
    position += 1
    switch c {
    case 0x5A, 0x7A: return segClosePath // Z z
    case 0x4D: return segMoveToAbs // M
    case 0x6D: return segMoveToRel // m
    case 0x4C: return segLineToAbs // L
    case 0x6C: return segLineToRel // l
    case 0x43: return segCubicAbs // C
    case 0x63: return segCubicRel // c
    case 0x51: return segQuadraticAbs // Q
    case 0x71: return segQuadraticRel // q
    case 0x41: return segArcAbs // A
    case 0x61: return segArcRel // a
    case 0x48: return segHorizontalAbs // H
    case 0x68: return segHorizontalRel // h
    case 0x56: return segVerticalAbs // V
    case 0x76: return segVerticalRel // v
    case 0x53: return segCubicSmoothAbs // S
    case 0x73: return segCubicSmoothRel // s
    case 0x54: return segQuadraticSmoothAbs // T
    case 0x74: return segQuadraticSmoothRel // t
    default: return segUnknown
    }
}

// SVGPathStringViewSource::nextCommand(): the caller has checked a character remains.
private func nextCommand<CodeUnit: SVGPathCodeUnit>(_ text: Span<CodeUnit>, _ position: inout Int, _ previous: UInt8) -> UInt8 {
    let c = code(text[position])
    if (c == 0x2B || c == 0x2D || c == 0x2E || isDigit(c)) && previous != segClosePath {
        if previous == segMoveToAbs {
            return segLineToAbs
        }
        if previous == segMoveToRel {
            return segLineToRel
        }
        return previous
    }
    return parseSegmentType(text, &position)
}

#if !_endian(little)
#error("The path byte stream holds floats in native byte order, which this file reads as little-endian.")
#endif

// Where the parser reads its commands from: path text, or the bytes of an SVGPathByteStream. A Span cannot be a stored
// property of the parser, so each call gets the text and the position.
private protocol PathInput {
    associatedtype Unit: SVGPathCodeUnit

    // SVGPathSource::moveToNextToken(). Returns false when no text remains.
    static func skip(_ text: Span<Unit>, _ position: inout Int) -> Bool
    static func number(_ text: Span<Unit>, _ position: inout Int) -> Float?
    static func point(_ text: Span<Unit>, _ position: inout Int) -> Point?
    static func flag(_ text: Span<Unit>, _ position: inout Int) -> Bool?
    static func segmentType(_ text: Span<Unit>, _ position: inout Int) -> UInt8?
    // SVGPathSource::nextCommand(): the caller has checked something remains.
    static func next(_ text: Span<Unit>, _ position: inout Int, _ previous: UInt8) -> UInt8
}

private enum TextInput<CodeUnit: SVGPathCodeUnit>: PathInput {
    static func skip(_ text: Span<CodeUnit>, _ position: inout Int) -> Bool {
        skipSpaces(text, &position)
    }

    static func number(_ text: Span<CodeUnit>, _ position: inout Int) -> Float? {
        parseNumber(text, &position)
    }

    static func point(_ text: Span<CodeUnit>, _ position: inout Int) -> Point? {
        parsePoint(text, &position)
    }

    static func flag(_ text: Span<CodeUnit>, _ position: inout Int) -> Bool? {
        parseArcFlag(text, &position)
    }

    static func segmentType(_ text: Span<CodeUnit>, _ position: inout Int) -> UInt8? {
        parseSegmentType(text, &position)
    }

    static func next(_ text: Span<CodeUnit>, _ position: inout Int, _ previous: UInt8) -> UInt8 {
        nextCommand(text, &position, previous)
    }
}

// SVGPathByteStreamSource: reads the bytes SVGPathByteStreamBuilder wrote. Where that reads past the end of the bytes, a
// read here fails.
private func readByte(_ bytes: Span<UInt8>, _ position: inout Int) -> UInt8? {
    if position >= bytes.count {
        return nil
    }
    let byte = bytes[position]
    position += 1
    return byte
}

private func readFloat(_ bytes: Span<UInt8>, _ position: inout Int) -> Float? {
    if bytes.count - position < 4 {
        return nil
    }
    var bits: UInt32 = 0
    for offset in 0..<4 {
        bits |= UInt32(bytes[position + offset]) << UInt32(8 * offset)
    }
    position += 4
    return Float(bitPattern: bits)
}

private func readPoint(_ bytes: Span<UInt8>, _ position: inout Int) -> Point? {
    guard let x = readFloat(bytes, &position), let y = readFloat(bytes, &position) else {
        return nil
    }
    return Point(x: x, y: y)
}

private enum StreamInput: PathInput {
    static func skip(_ text: Span<UInt8>, _ position: inout Int) -> Bool {
        true
    }

    static func number(_ text: Span<UInt8>, _ position: inout Int) -> Float? {
        readFloat(text, &position)
    }

    static func point(_ text: Span<UInt8>, _ position: inout Int) -> Point? {
        readPoint(text, &position)
    }

    // A flag is a byte. SVGPathByteStreamSource reads it as a bool, which is undefined for any byte but 0 and 1.
    static func flag(_ text: Span<UInt8>, _ position: inout Int) -> Bool? {
        guard let byte = readByte(text, &position) else {
            return nil
        }
        return byte != 0
    }

    static func segmentType(_ text: Span<UInt8>, _ position: inout Int) -> UInt8? {
        readByte(text, &position)
    }

    static func next(_ text: Span<UInt8>, _ position: inout Int, _ previous: UInt8) -> UInt8 {
        readByte(text, &position) ?? segUnknown
    }
}

private func isCubicCommand(_ command: UInt8) -> Bool {
    command == segCubicAbs || command == segCubicRel || command == segCubicSmoothAbs || command == segCubicSmoothRel
}

private func isQuadraticCommand(_ command: UInt8) -> Bool {
    command == segQuadraticAbs || command == segQuadraticRel || command == segQuadraticSmoothAbs || command == segQuadraticSmoothRel
}

// The AffineTransform operations SVGPathParser::decomposeArcToCubic() uses, in double. Each product-and-sum that clang
// fuses is written with addingProduct: for `a*b + c*d` clang emits fma(a, b, c*d), and `+ e` after it is a plain add.
private struct Transform {
    var m0 = 1.0
    var m1 = 0.0
    var m2 = 0.0
    var m3 = 1.0
    var m4 = 0.0
    var m5 = 0.0

    mutating func makeIdentity() {
        self = Transform()
    }

    // AffineTransform::multiply().
    mutating func multiply(_ o0: Double, _ o1: Double, _ o2: Double, _ o3: Double, _ o4: Double, _ o5: Double) {
        // FUSED (all six).
        let n0 = (o1 * m2).addingProduct(o0, m0)
        let n1 = (o1 * m3).addingProduct(o0, m1)
        let n2 = (o3 * m2).addingProduct(o2, m0)
        let n3 = (o3 * m3).addingProduct(o2, m1)
        let n4 = (o5 * m2).addingProduct(o4, m0) + m4
        let n5 = (o5 * m3).addingProduct(o4, m1) + m5
        m0 = n0
        m1 = n1
        m2 = n2
        m3 = n3
        m4 = n4
        m5 = n5
    }

    // AffineTransform::rotate(): the angle is in degrees.
    mutating func rotate(_ degrees: Double) {
        let radians = degrees * (Double.pi / 180.0)
        let cosAngle = cos(radians)
        let sinAngle = sin(radians)
        multiply(cosAngle, sinAngle, -sinAngle, cosAngle, 0, 0)
    }

    mutating func scale(_ sx: Double, _ sy: Double) {
        m0 *= sx
        m1 *= sx
        m2 *= sy
        m3 *= sy
    }

    // AffineTransform::mapPoint(FloatPoint).
    func map(_ point: Point) -> Point {
        let x = Double(point.x)
        let y = Double(point.y)
        // FUSED: m0 * x + m2 * y + m4.
        let x2 = (m2 * y).addingProduct(m0, x) + m4
        let y2 = (m3 * y).addingProduct(m1, x) + m5
        return Point(x: Float(x2), y: Float(y2))
    }
}

// The records of a chunk, written where they are kept: the caller's buffers for a chunk parsed for C++, or storage on the
// stack for one parsed here. Either way a chunk allocates nothing, copies no record, and an append has no capacity or
// uniqueness check to make. A chunk holds at most recordCapacity records (chunkRecordLimit, and a command that starts
// below it ends at most svgPathMaximumRecordsPerCommand (8) above it), so the storage is sized for those: 2 type bytes and 6
// coordinates for each of recordCapacity (72) records. A record past the storage is counted and not stored, which
// parseChunk() reports as invalidBuffers as it did when the records were arrays.
private struct Records: ~Copyable, ~Escapable {
    private var types: MutableSpan<UInt8>
    private var coordinates: MutableSpan<Float>
    private(set) var count = 0

    @_lifetime(copy types, copy coordinates)
    init(types: consuming MutableSpan<UInt8>, coordinates: consuming MutableSpan<Float>) {
        self.types = types
        self.coordinates = coordinates
    }

    mutating func append(_ type: UInt8, _ flags: UInt8, _ a: Point, _ b: Point, _ c: Point) {
        if count < recordCapacity {
            let typeBase = count * 2
            let base = count * 6
            types[typeBase] = type
            types[typeBase + 1] = flags
            coordinates[base] = a.x
            coordinates[base + 1] = a.y
            coordinates[base + 2] = b.x
            coordinates[base + 3] = b.y
            coordinates[base + 4] = c.x
            coordinates[base + 5] = c.y
        }
        count += 1
    }

    mutating func append(_ type: UInt8, _ flags: UInt8, _ a: Point) {
        append(type, flags, a, Point(x: 0, y: 0), Point(x: 0, y: 0))
    }

    mutating func orFlagsOfLast(_ flags: UInt8) {
        if count <= recordCapacity {
            types[count * 2 - 1] |= flags
        }
    }

    mutating func removeAll() {
        count = 0
    }

    // The consumer call a record stands for: its type, flags and the points of the call.
    func record(_ index: Int) -> (type: UInt8, flags: UInt8, a: Point, b: Point, c: Point) {
        let base = index * 6
        return (
            types[index * 2],
            types[index * 2 + 1],
            Point(x: coordinates[base], y: coordinates[base + 1]),
            Point(x: coordinates[base + 2], y: coordinates[base + 3]),
            Point(x: coordinates[base + 4], y: coordinates[base + 5])
        )
    }
}

private struct Parser {
    var phase: UInt32 = phaseStart
    var position = 0
    var command = segUnknown
    var lastCommand = segUnknown
    var closePath = true
    var control = Point(x: 0, y: 0)
    var current = Point(x: 0, y: 0)
    var subPath = Point(x: 0, y: 0)
    var unaltered = false
    var checkForInitialMoveTo = true

    init(options: UInt32) {
        unaltered = options & 1 != 0
        checkForInitialMoveTo = options & 2 != 0
    }

    // The state span: phase, position, command, lastCommand, closePath, then the control, current and sub-path points.
    init(options: UInt32, state: Span<UInt32>) {
        self.init(options: options)
        phase = state[0]
        position = Int(state[1])
        command = UInt8(truncatingIfNeeded: state[2])
        lastCommand = UInt8(truncatingIfNeeded: state[3])
        // Stored inverted: the zeroed state of a new parse has m_closePath true, as SVGPathParser's does.
        closePath = state[4] == 0
        control = Point(x: Float(bitPattern: state[5]), y: Float(bitPattern: state[6]))
        current = Point(x: Float(bitPattern: state[7]), y: Float(bitPattern: state[8]))
        subPath = Point(x: Float(bitPattern: state[9]), y: Float(bitPattern: state[10]))
    }

    func store(_ state: inout MutableSpan<UInt32>) {
        state[0] = phase
        state[1] = UInt32(truncatingIfNeeded: position)
        state[2] = UInt32(command)
        state[3] = UInt32(lastCommand)
        state[4] = closePath ? 0 : 1
        state[5] = control.x.bitPattern
        state[6] = control.y.bitPattern
        state[7] = current.x.bitPattern
        state[8] = current.y.bitPattern
        state[9] = subPath.x.bitPattern
        state[10] = subPath.y.bitPattern
    }

    mutating func fail() {
        phase = phaseFailed
    }

    mutating func run<Input: PathInput>(_ input: Input.Type, _ text: Span<Input.Unit>, _ records: inout Records) {
        if phase == phaseStart {
            // Skip any leading spaces.
            if !Input.skip(text, &position) {
                phase = phaseDone
                return
            }
            guard let first = Input.segmentType(text, &position) else {
                fail()
                return
            }
            // Path must start with moveto.
            if checkForInitialMoveTo && first != segMoveToAbs && first != segMoveToRel {
                fail()
                return
            }
            command = first
            phase = phaseRunning
        }

        while phase == phaseRunning && records.count < chunkRecordLimit {
            step(input, text, &records)
        }
    }

    // One pass of SVGPathParser::parsePathData()'s loop.
    mutating func step<Input: PathInput>(_ input: Input.Type, _ text: Span<Input.Unit>, _ records: inout Records) {
        // Skip spaces between command and first coordinate.
        _ = Input.skip(text, &position)
        let firstRecord = records.count
        let relative = command >= segMoveToAbs && command & 1 == 1

        switch command {
        case segClosePath:
            if !unaltered {
                current = subPath
            }
            closePath = true
            records.append(segClosePath, 0, Point(x: 0, y: 0))
        case segMoveToAbs, segMoveToRel:
            guard let target = Input.point(text, &position) else {
                return fail()
            }
            let closedFlag: UInt8 = closePath ? flagClosed : 0
            if !unaltered {
                if relative {
                    current = Point(x: current.x + target.x, y: current.y + target.y)
                } else {
                    current = target
                }
                subPath = current
                records.append(segMoveToAbs, closedFlag, current)
            } else {
                records.append(command, closedFlag, target)
            }
            closePath = false
        case segLineToAbs, segLineToRel:
            guard let target = Input.point(text, &position) else {
                return fail()
            }
            if !unaltered {
                current = relative ? Point(x: current.x + target.x, y: current.y + target.y) : target
                records.append(segLineToAbs, 0, current)
            } else {
                records.append(command, 0, target)
            }
        case segHorizontalAbs, segHorizontalRel:
            guard let x = Input.number(text, &position) else {
                return fail()
            }
            if !unaltered {
                // C++ moves the point by (x, 0) when relative, so a current y of -0 becomes +0; absolute sets x only.
                if relative {
                    current = Point(x: current.x + x, y: current.y + 0)
                } else {
                    current.x = x
                }
                records.append(segLineToAbs, 0, current)
            } else {
                records.append(command, 0, Point(x: x, y: 0))
            }
        case segVerticalAbs, segVerticalRel:
            guard let y = Input.number(text, &position) else {
                return fail()
            }
            if !unaltered {
                if relative {
                    current = Point(x: current.x + 0, y: current.y + y)
                } else {
                    current.y = y
                }
                records.append(segLineToAbs, 0, current)
            } else {
                records.append(command, 0, Point(x: y, y: 0))
            }
        case segCubicAbs, segCubicRel:
            guard var point1 = Input.point(text, &position),
                var point2 = Input.point(text, &position),
                var target = Input.point(text, &position)
            else {
                return fail()
            }
            if !unaltered {
                if relative {
                    point1 = Point(x: point1.x + current.x, y: point1.y + current.y)
                    point2 = Point(x: point2.x + current.x, y: point2.y + current.y)
                    target = Point(x: target.x + current.x, y: target.y + current.y)
                }
                records.append(segCubicAbs, 0, point1, point2, target)
                control = point2
                current = target
            } else {
                records.append(command, 0, point1, point2, target)
            }
        case segCubicSmoothAbs, segCubicSmoothRel:
            guard var point2 = Input.point(text, &position),
                var target = Input.point(text, &position)
            else {
                return fail()
            }
            if !isCubicCommand(lastCommand) {
                control = current
            }
            if !unaltered {
                // FUSED: reflectedPoint()'s 2 * center - point, one expression in C++.
                let point1 = Point(
                    x: (-control.x).addingProduct(2, current.x),
                    y: (-control.y).addingProduct(2, current.y)
                )
                if relative {
                    point2 = Point(x: point2.x + current.x, y: point2.y + current.y)
                    target = Point(x: target.x + current.x, y: target.y + current.y)
                }
                records.append(segCubicAbs, 0, point1, point2, target)
                control = point2
                current = target
            } else {
                records.append(command, 0, point2, target, Point(x: 0, y: 0))
            }
        case segQuadraticAbs, segQuadraticRel:
            guard let point1 = Input.point(text, &position),
                var target = Input.point(text, &position)
            else {
                return fail()
            }
            if !unaltered {
                control = point1
                var cubic1 = Point(x: current.x + 2 * control.x, y: current.y + 2 * control.y)
                // cubic1 is current.move(2 * control) in C++: a call, so the product rounds first. cubic2 is one
                // expression, FUSED: target + 2 * control.
                var cubic2 = Point(x: target.x.addingProduct(2, control.x), y: target.y.addingProduct(2, control.y))
                if relative {
                    cubic1 = Point(x: cubic1.x + 2 * current.x, y: cubic1.y + 2 * current.y)
                    cubic2 = Point(x: cubic2.x + 3 * current.x, y: cubic2.y + 3 * current.y)
                    target = Point(x: target.x + current.x, y: target.y + current.y)
                }
                cubic1 = Point(x: cubic1.x * gOneOverThree, y: cubic1.y * gOneOverThree)
                cubic2 = Point(x: cubic2.x * gOneOverThree, y: cubic2.y * gOneOverThree)
                records.append(segCubicAbs, 0, cubic1, cubic2, target)
                if relative {
                    control = Point(x: control.x + current.x, y: control.y + current.y)
                }
                current = target
            } else {
                records.append(command, 0, point1, target, Point(x: 0, y: 0))
            }
        case segQuadraticSmoothAbs, segQuadraticSmoothRel:
            guard var target = Input.point(text, &position) else {
                return fail()
            }
            if !isQuadraticCommand(lastCommand) {
                control = current
            }
            if !unaltered {
                // FUSED: each of these is one expression in C++.
                let reflected = Point(
                    x: (-control.x).addingProduct(2, current.x),
                    y: (-control.y).addingProduct(2, current.y)
                )
                var cubic1 = Point(
                    x: current.x.addingProduct(2, reflected.x),
                    y: current.y.addingProduct(2, reflected.y)
                )
                var cubic2 = Point(
                    x: target.x.addingProduct(2, reflected.x),
                    y: target.y.addingProduct(2, reflected.y)
                )
                if relative {
                    cubic2 = Point(x: cubic2.x + current.x, y: cubic2.y + current.y)
                    target = Point(x: target.x + current.x, y: target.y + current.y)
                }
                cubic1 = Point(x: cubic1.x * gOneOverThree, y: cubic1.y * gOneOverThree)
                cubic2 = Point(x: cubic2.x * gOneOverThree, y: cubic2.y * gOneOverThree)
                records.append(segCubicAbs, 0, cubic1, cubic2, target)
                control = reflected
                current = target
            } else {
                records.append(command, 0, target)
            }
        case segArcAbs, segArcRel:
            guard var rx = Input.number(text, &position),
                var ry = Input.number(text, &position),
                let angle = Input.number(text, &position),
                let largeArc = Input.flag(text, &position),
                let sweep = Input.flag(text, &position),
                var target = Input.point(text, &position)
            else {
                return fail()
            }
            if unaltered {
                let flags = (largeArc ? flagLargeArc : 0) | (sweep ? flagSweep : 0)
                records.append(command, flags, Point(x: rx, y: ry), Point(x: angle, y: 0), target)
                break
            }
            // An arc with a zero radius or no length is a line.
            rx = abs(rx)
            ry = abs(ry)
            let arcIsZeroLength = relative ? (target.x == 0 && target.y == 0) : (target.x == current.x && target.y == current.y)
            if rx == 0 || ry == 0 || arcIsZeroLength {
                current = relative ? Point(x: current.x + target.x, y: current.y + target.y) : target
                records.append(segLineToAbs, 0, current)
                break
            }
            let start = current
            if relative {
                target = Point(x: target.x + current.x, y: target.y + current.y)
            }
            current = target
            if !decomposeArcToCubic(&records, angle, rx, ry, start, target, largeArc, sweep) {
                return fail()
            }
        default:
            return fail()
        }

        // The end of the command: continueConsuming(), then the next command.
        if records.count == firstRecord {
            records.append(segUnknown, 0, Point(x: 0, y: 0))
        }
        records.orFlagsOfLast(flagEnd)

        lastCommand = command
        if position >= text.count {
            phase = phaseDone
            return
        }
        command = Input.next(text, &position, command)
        if !isCubicCommand(lastCommand) && !isQuadraticCommand(lastCommand) {
            control = current
        }
        records.orFlagsOfLast(flagIncrement)
    }

    // SVGPathParser::decomposeArcToCubic(). Returns false where it does.
    func decomposeArcToCubic(
        _ records: inout Records,
        _ angle: Float,
        _ radiusX: Float,
        _ radiusY: Float,
        _ start: Point,
        _ end: Point,
        _ largeArcFlag: Bool,
        _ sweepFlag: Bool
    ) -> Bool {
        var rx = radiusX
        var ry = radiusY
        var midX = start.x - end.x
        var midY = start.y - end.y
        midX *= 0.5
        midY *= 0.5

        var pointTransform = Transform()
        pointTransform.rotate(Double(-angle))

        let transformedMidPoint = pointTransform.map(Point(x: midX, y: midY))

        // Scale the radii up if they are too small to draw the arc.
        let radiiScale = hypot(Double(transformedMidPoint.x) / Double(rx), Double(transformedMidPoint.y) / Double(ry))
        if radiiScale > 1 {
            rx = Float(Double(rx) * radiiScale)
            ry = Float(Double(ry) * radiiScale)
        }

        if !rx.isFinite || !ry.isFinite {
            records.append(segLineToAbs, 0, end)
            return true
        }

        pointTransform.makeIdentity()
        pointTransform.scale(Double(1 / rx), Double(1 / ry))
        pointTransform.rotate(Double(-angle))

        let point1 = pointTransform.map(start)
        let point2 = pointTransform.map(end)
        var deltaWidth = point2.x - point1.x
        var deltaHeight = point2.y - point1.y

        // FUSED: deltaWidth * deltaWidth + deltaHeight * deltaHeight.
        let d = (deltaHeight * deltaHeight).addingProduct(deltaWidth, deltaWidth)
        let scaleFactorSquared = stdMax(1 / d - 0.25, 0)

        var scaleFactor = scaleFactorSquared.squareRoot()
        if sweepFlag == largeArcFlag {
            scaleFactor = -scaleFactor
        }

        deltaWidth *= scaleFactor
        deltaHeight *= scaleFactor
        var centerX = point1.x + point2.x
        var centerY = point1.y + point2.y
        centerX *= 0.5
        centerY *= 0.5
        centerX += -deltaHeight
        centerY += deltaWidth

        let theta1 = atan2(point1.y - centerY, point1.x - centerX)
        let theta2 = atan2(point2.y - centerY, point2.x - centerX)

        // 2 * std::numbers::pi_v<float>: pi rounded to nearest (0x40490fdb). Swift's Float.pi is rounded toward zero
        // (0x40490fda in a Debug build), which moves a whole arc's angle by an ulp.
        let twoPi = 2 * Float(Double.pi)
        var thetaArc = theta2 - theta1
        if thetaArc < 0 && sweepFlag {
            thetaArc += twoPi
        } else if thetaArc > 0 && !sweepFlag {
            thetaArc -= twoPi
        }

        if !thetaArc.isFinite {
            records.append(segLineToAbs, 0, end)
            return true
        }

        pointTransform.makeIdentity()
        pointTransform.rotate(Double(angle))
        pointTransform.scale(Double(rx), Double(ry))

        // atan2 on some platforms is not exact enough, so a little is added to keep the count of segments right.
        let segments = Int(((thetaArc / (Float(Double.pi / 2) + 0.001)).magnitude).rounded(.up))
        var i = 0
        while i < segments {
            let startTheta = theta1 + Float(i) * thetaArc / Float(segments)
            let endTheta = theta1 + Float(i + 1) * thetaArc / Float(segments)

            let t = (8 / 6 as Float) * tan(0.25 * (endTheta - startTheta))
            if !t.isFinite {
                return false
            }
            let sinStartTheta = sin(startTheta)
            let cosStartTheta = cos(startTheta)
            let sinEndTheta = sin(endTheta)
            let cosEndTheta = cos(endTheta)

            // FUSED: cos - t * sin, and sin + t * cos.
            var control1 = Point(
                x: cosStartTheta.addingProduct(-t, sinStartTheta),
                y: sinStartTheta.addingProduct(t, cosStartTheta)
            )
            control1 = Point(x: control1.x + centerX, y: control1.y + centerY)
            let targetPoint = Point(x: cosEndTheta + centerX, y: sinEndTheta + centerY)
            let dx = t * sinEndTheta
            let dy = -t * cosEndTheta
            let control2 = Point(x: targetPoint.x + dx, y: targetPoint.y + dy)

            records.append(
                segCubicAbs,
                0,
                pointTransform.map(control1),
                pointTransform.map(control2),
                pointTransform.map(targetPoint)
            )
            i += 1
        }
        return true
    }
}

private func parseChunk<Input: PathInput>(
    _ input: Input.Type,
    _ text: Span<Input.Unit>,
    _ options: UInt32,
    _ state: inout MutableSpan<UInt32>,
    _ types: consuming MutableSpan<UInt8>,
    _ coordinates: consuming MutableSpan<Float>
) -> UInt32 {
    if state.count < stateSize || types.count < recordCapacity * 2 || coordinates.count < recordCapacity * 6 {
        return invalidBuffers
    }

    var parser = Parser(options: options, state: state.span)
    // Only this function writes the state, so the position is one it stored; the caller zeroes it before the first call.
    if parser.position > text.count || text.count > Int(UInt32.max) || options > 3 {
        parser.fail()
        parser.store(&state)
        return 0
    }

    // The records are written into the caller's buffers as they are parsed.
    var records = Records(types: types, coordinates: coordinates)
    parser.run(input, text, &records)
    parser.store(&state)

    let count = records.count
    if count > recordCapacity {
        parser.fail()
        parser.store(&state)
        return invalidBuffers
    }
    return UInt32(truncatingIfNeeded: count)
}

/// Parses the next commands of a Latin-1 SVG path into command records.
///
/// `state` holds the parser between calls: zeroed before the first, then written by each. The C++ caller replays the `count` records returned, in `types` (the
/// consumer call's SVGPathSegType, then its flags, per record) and `coordinates` (six floats per record), into an
/// SVGPathConsumer, and calls again until state[0] is no longer svgPathPhaseRunning. Returns svgPathInvalidBuffers if a
/// span is smaller than SVGPathData.h's capacities.
///
/// Safety contract of the four spans, which the `// Safety:` comment below relies on. Owner: the C++ caller, parseSVGPathChunks()
/// in SVGPathUtilities.cpp, which owns the text (a StringView over a live String) and the three buffers (a stack
/// array each, SVGPathData.h's capacities). Nothing else writes them: the call is synchronous, makes no call back into
/// C++, and the caller touches none of them until it returns; the text is never written at all. No overlap: the text and
/// the three buffers are distinct objects, so the three MutableSpans do not alias each other or the text. Valid elements:
/// the text is UInt8 or UInt16 characters, the buffers UInt32, UInt8 and Float, for which every bit pattern is a value.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func parseSVGPathChunk8(
    _ text: WebCore.SVGPathLatin1Span,
    _ options: UInt32,
    _ state: WebCore.SVGPathStateSpan,
    _ types: WebCore.SVGPathRecordTypeSpan,
    _ coordinates: WebCore.SVGPathRecordCoordinateSpan
) -> UInt32 {
    // Safety: the caller keeps the text allocated and unwritten for the call, and gives the other three spans for its
    // own use only, none overlapping another, as the doc comment states; every value in them is valid.
    let characters = unsafe Span<UInt8>(_unsafeCxxSpan: text)
    var stateSpan = unsafe MutableSpan<UInt32>(_unsafeCxxSpan: state)
    let typeSpan = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: types)
    let coordinateSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: coordinates)
    return parseChunk(TextInput<UInt8>.self, characters, options, &stateSpan, typeSpan, coordinateSpan)
}

/// parseSVGPathChunk8() for 16-bit characters, which hold for the call in the same way.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func parseSVGPathChunk16(
    _ text: WebCore.SVGPathUTF16Span,
    _ options: UInt32,
    _ state: WebCore.SVGPathStateSpan,
    _ types: WebCore.SVGPathRecordTypeSpan,
    _ coordinates: WebCore.SVGPathRecordCoordinateSpan
) -> UInt32 {
    // Safety: as parseSVGPathChunk8().
    let characters = unsafe Span<UInt16>(_unsafeCxxSpan: text)
    var stateSpan = unsafe MutableSpan<UInt32>(_unsafeCxxSpan: state)
    let typeSpan = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: types)
    let coordinateSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: coordinates)
    return parseChunk(TextInput<UInt16>.self, characters, options, &stateSpan, typeSpan, coordinateSpan)
}

// What SVGPathByteStreamBuilder writes for a consumer call: the segment type, then the call's operands in order. Each float
// is its four bytes, each flag one byte and each point two floats.
private struct ByteWriter {
    var bytes: [UInt8] = []

    mutating func append(_ value: UInt8) {
        bytes.append(value)
    }

    mutating func append(_ value: Float) {
        let bits = value.bitPattern
        bytes.append(UInt8(truncatingIfNeeded: bits))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 8))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 16))
        bytes.append(UInt8(truncatingIfNeeded: bits >> 24))
    }

    mutating func append(_ value: Point) {
        append(value.x)
        append(value.y)
    }

    // Returns false for a type the builder has no call for. Unknown is no call at all.
    mutating func append(type: UInt8, flags: UInt8, _ a: Point, _ b: Point, _ c: Point) -> Bool {
        switch type {
        case segUnknown:
            return true
        case segClosePath:
            append(type)
        case segMoveToAbs, segMoveToRel, segLineToAbs, segLineToRel, segQuadraticSmoothAbs, segQuadraticSmoothRel:
            append(type)
            append(a)
        case segHorizontalAbs, segHorizontalRel, segVerticalAbs, segVerticalRel:
            append(type)
            append(a.x)
        case segCubicAbs, segCubicRel:
            append(type)
            append(a)
            append(b)
            append(c)
        case segCubicSmoothAbs, segCubicSmoothRel, segQuadraticAbs, segQuadraticRel:
            append(type)
            append(a)
            append(b)
        case segArcAbs, segArcRel:
            append(type)
            append(a)
            append(b.x)
            append(UInt8(flags & flagLargeArc != 0 ? 1 : 0))
            append(UInt8(flags & flagSweep != 0 ? 1 : 0))
            append(c)
        default:
            return false
        }
        return true
    }
}

// Copies what a ByteWriter holds into the caller's bytes. Returns the count, or nil if they do not fit.
private func copyOut(_ writer: ByteWriter, _ output: inout MutableSpan<UInt8>) -> Int? {
    let count = writer.bytes.count
    if count > output.count || count >= Int(Int32.max) {
        return nil
    }
    var index = 0
    while index < count {
        output[index] = writer.bytes[index]
        index += 1
    }
    return count
}

// A segment's operands in the slots of a record.
private struct Segment {
    var a = Point.zero
    var b = Point.zero
    var c = Point.zero
    var largeArc = false
    var sweep = false
}

// A segment type's absolute form. A relative type is the next number after its absolute one; ClosePath has only the one.
private func absoluteForm(_ type: UInt8) -> UInt8 {
    type >= segMoveToAbs ? type & ~1 : type
}

// SVGPathBlender's coordinateModeOfCommand().
private func isRelative(_ type: UInt8) -> Bool {
    type >= segMoveToAbs && type & 1 == 1
}

// SVGPathByteStreamSource's parse*Segment() for the segment type `base`, which is an absolute form.
private func readSegment(_ base: UInt8, _ bytes: Span<UInt8>, _ position: inout Int) -> Segment? {
    var segment = Segment()
    switch base {
    case segMoveToAbs, segLineToAbs, segQuadraticSmoothAbs:
        guard let a = readPoint(bytes, &position) else {
            return nil
        }
        segment.a = a
    case segHorizontalAbs, segVerticalAbs:
        guard let value = readFloat(bytes, &position) else {
            return nil
        }
        segment.a.x = value
    case segCubicAbs:
        guard let a = readPoint(bytes, &position),
            let b = readPoint(bytes, &position),
            let c = readPoint(bytes, &position)
        else {
            return nil
        }
        segment.a = a
        segment.b = b
        segment.c = c
    case segCubicSmoothAbs, segQuadraticAbs:
        guard let a = readPoint(bytes, &position), let b = readPoint(bytes, &position) else {
            return nil
        }
        segment.a = a
        segment.b = b
    case segArcAbs:
        guard let radiusX = readFloat(bytes, &position),
            let radiusY = readFloat(bytes, &position),
            let angle = readFloat(bytes, &position),
            let largeArc = readByte(bytes, &position),
            let sweep = readByte(bytes, &position),
            let target = readPoint(bytes, &position)
        else {
            return nil
        }
        segment.a = Point(x: radiusX, y: radiusY)
        segment.b = Point(x: angle, y: 0)
        segment.largeArc = largeArc != 0
        segment.sweep = sweep != 0
        segment.c = target
    default:
        return nil
    }
    return segment
}

// The point a segment ends at.
private func targetPoint(_ base: UInt8, _ segment: Segment) -> Point {
    switch base {
    case segCubicAbs, segArcAbs:
        return segment.c
    case segCubicSmoothAbs, segQuadraticAbs:
        return segment.b
    default:
        return segment.a
    }
}

private func offset(_ current: Point, _ relative: Bool, _ point: Point) -> Point {
    relative ? Point(x: current.x + point.x, y: current.y + point.y) : point
}

// blend(float, float, BlendingContext), whose progress is a double.
private func blend(_ from: Float, _ to: Float, _ progress: Float) -> Float {
    // FUSED: from + (to - from) * progress, the product and the sum in double.
    Float(Double(from).addingProduct(Double(to - from), Double(progress)))
}

private func blendPoint(_ from: Point, _ to: Point, _ progress: Float) -> Point {
    Point(x: blend(from.x, to.x, progress), y: blend(from.y, to.y, progress))
}

private func isSegmentEqual(_ fromType: UInt8, _ toType: UInt8, _ fromRelative: Bool, _ toRelative: Bool) -> Bool {
    if fromType == toType && (fromType == segUnknown || fromType == segClosePath) {
        return true
    }
    let from = Int(fromType)
    let to = Int(toType)
    if fromRelative == toRelative {
        return from == to
    }
    if !fromRelative {
        return from == to - 1
    }
    return to == from - 1
}

private let blendModeCanBlend: UInt32 = 0
private let blendModeInterpolate: UInt32 = 1
private let blendModeAdd: UInt32 = 2

// SVGPathBlender. It reads both streams in step and, unless it only asks whether they blend, writes the result as
// SVGPathByteStreamBuilder would.
private struct Blender {
    var emit: Bool
    var addCount: UInt32 = 0
    var isInFirstHalf = false
    var fromRelative = false
    var toRelative = false
    var fromCurrent = Point.zero
    var toCurrent = Point.zero
    var fromSubpath = Point.zero
    var toSubpath = Point.zero

    // blendAnimatedDimensonalFloat().
    func dimension(_ from: Float, _ to: Float, horizontal: Bool, _ progress: Float) -> Float {
        if addCount != 0 {
            // FUSED: from + to * count.
            return from.addingProduct(to, Float(addCount))
        }
        if fromRelative == toRelative {
            return blend(from, to, progress)
        }

        let fromValue = horizontal ? fromCurrent.x : fromCurrent.y
        let toValue = horizontal ? toCurrent.x : toCurrent.y
        // Transform the to value to the coordinate mode of the from value.
        let animated = blend(from, fromRelative ? to - toValue : to + toValue, progress)
        if isInFirstHalf {
            return animated
        }
        // Transform the animated value to the coordinate mode needed for the current progress.
        let current = blend(fromValue, toValue, progress)
        // Adds the (negated) current to the animated value, current first, so two NaNs give the current's sign: a
        // NaN progress makes a negative NaN here when relative.
        return (toRelative ? -current : current) + animated
    }

    // blendAnimatedFloatPointSameCoordinates().
    func sameCoordinates(_ from: Point, _ to: Point, _ progress: Float) -> Point {
        if addCount != 0 {
            // Not fused: SVGPathBlender scales the repeated point in a statement of its own.
            let count = Float(addCount)
            let repeated = Point(x: to.x * count, y: to.y * count)
            return Point(x: from.x + repeated.x, y: from.y + repeated.y)
        }
        return blendPoint(from, to, progress)
    }

    // blendAnimatedAngle().
    func angle(_ from: Float, _ to: Float, _ progress: Float) -> Float {
        if addCount != 0 {
            // FUSED: from + to * count.
            return from.addingProduct(to, Float(addCount))
        }
        return blend(from, to, progress)
    }

    // blendAnimatedFloatPoint().
    func point(_ from: Point, _ to: Point, _ progress: Float) -> Point {
        if fromRelative == toRelative {
            return sameCoordinates(from, to, progress)
        }

        // Transform the to point to the coordinate mode of the from point.
        var animated =
            fromRelative
            ? Point(x: to.x - toCurrent.x, y: to.y - toCurrent.y)
            : Point(x: to.x + toCurrent.x, y: to.y + toCurrent.y)
        animated = blendPoint(from, animated, progress)
        if isInFirstHalf {
            return animated
        }

        // Transform the animated point to the coordinate mode needed for the current progress.
        let current = blendPoint(fromCurrent, toCurrent, progress)
        if !toRelative {
            return Point(x: animated.x + current.x, y: animated.y + current.y)
        }
        return Point(x: animated.x - current.x, y: animated.y - current.y)
    }

    // pullFromSources() and the blend*Segment() of SVGPathBlender: one segment of the type `base` from each stream, where
    // a stream with no data left gives zeros.
    mutating func segment(
        _ base: UInt8,
        _ from: Span<UInt8>,
        _ fromPosition: inout Int,
        _ to: Span<UInt8>,
        _ toPosition: inout Int,
        _ progress: Float,
        _ writer: inout ByteWriter
    ) -> Bool {
        var fromSegment = Segment()
        if fromPosition < from.count {
            guard let parsed = readSegment(base, from, &fromPosition) else {
                return false
            }
            fromSegment = parsed
        }
        guard let toSegment = readSegment(base, to, &toPosition) else {
            return false
        }
        if !emit {
            return true
        }

        var blended = Segment()
        switch base {
        case segMoveToAbs, segLineToAbs, segQuadraticSmoothAbs:
            blended.a = point(fromSegment.a, toSegment.a, progress)
        case segHorizontalAbs:
            blended.a.x = dimension(fromSegment.a.x, toSegment.a.x, horizontal: true, progress)
        case segVerticalAbs:
            blended.a.x = dimension(fromSegment.a.x, toSegment.a.x, horizontal: false, progress)
        case segCubicAbs:
            blended.a = point(fromSegment.a, toSegment.a, progress)
            blended.b = point(fromSegment.b, toSegment.b, progress)
            blended.c = point(fromSegment.c, toSegment.c, progress)
        case segCubicSmoothAbs, segQuadraticAbs:
            blended.a = point(fromSegment.a, toSegment.a, progress)
            blended.b = point(fromSegment.b, toSegment.b, progress)
        default:
            blended.a = sameCoordinates(fromSegment.a, toSegment.a, progress)
            blended.b.x = angle(fromSegment.b.x, toSegment.b.x, progress)
            if addCount != 0 {
                blended.largeArc = fromSegment.largeArc || toSegment.largeArc
                blended.sweep = fromSegment.sweep || toSegment.sweep
            } else {
                // Per spec, the arc flags interpolate as numbers (with progress clamped to [0, 1]) and any non-zero result is
                // a set flag. clampTo<float>() passes a NaN through, which is non-zero.
                let flagProgress = progress >= 1 ? 1 : (progress <= 0 ? 0 : progress)
                blended.largeArc = blend(fromSegment.largeArc ? 1 : 0, toSegment.largeArc ? 1 : 0, flagProgress) != 0
                blended.sweep = blend(fromSegment.sweep ? 1 : 0, toSegment.sweep ? 1 : 0, flagProgress) != 0
            }
            blended.c = point(fromSegment.c, toSegment.c, progress)
        }

        let relative = isInFirstHalf ? fromRelative : toRelative
        let flags = (blended.largeArc ? flagLargeArc : 0) | (blended.sweep ? flagSweep : 0)
        if !writer.append(type: base + (relative ? 1 : 0), flags: flags, blended.a, blended.b, blended.c) {
            return false
        }

        switch base {
        case segHorizontalAbs:
            fromCurrent.x = fromRelative ? fromCurrent.x + fromSegment.a.x : fromSegment.a.x
            toCurrent.x = toRelative ? toCurrent.x + toSegment.a.x : toSegment.a.x
        case segVerticalAbs:
            fromCurrent.y = fromRelative ? fromCurrent.y + fromSegment.a.x : fromSegment.a.x
            toCurrent.y = toRelative ? toCurrent.y + toSegment.a.x : toSegment.a.x
        default:
            fromCurrent = offset(fromCurrent, fromRelative, targetPoint(base, fromSegment))
            toCurrent = offset(toCurrent, toRelative, targetPoint(base, toSegment))
            if base == segMoveToAbs {
                fromSubpath = fromCurrent
                toSubpath = toCurrent
            }
        }
        return true
    }
}

// SVGPathBlender::canBlendPaths(), blendAnimatedPath() and addAnimatedPath(), by mode.
private func blendPaths(
    _ from: Span<UInt8>,
    _ to: Span<UInt8>,
    _ mode: UInt32,
    _ requestedProgress: Float,
    _ repeatCount: UInt32,
    _ writer: inout ByteWriter
) -> Bool {
    var blender = Blender(emit: mode != blendModeCanBlend)
    var progress = requestedProgress
    if mode == blendModeCanBlend {
        progress = 0.5
    } else if mode == blendModeAdd {
        progress = 0
        blender.addCount = repeatCount
    }
    blender.isInFirstHalf = progress < 0.5

    var fromPosition = 0
    var toPosition = 0
    let fromHadData = !from.isEmpty
    while toPosition < to.count {
        var fromCommand = segUnknown
        if fromHadData {
            guard let command = readByte(from, &fromPosition) else {
                return false
            }
            fromCommand = command
        }
        guard let toCommand = readByte(to, &toPosition) else {
            return false
        }

        blender.toRelative = isRelative(toCommand)
        blender.fromRelative = fromHadData ? isRelative(fromCommand) : blender.toRelative
        if blender.fromRelative != blender.toRelative && blender.addCount != 0 {
            return false
        }
        if fromHadData && !isSegmentEqual(fromCommand, toCommand, blender.fromRelative, blender.toRelative) {
            return false
        }

        switch toCommand {
        case segClosePath:
            if blender.emit {
                writer.append(segClosePath)
                blender.fromCurrent = blender.fromSubpath
                blender.toCurrent = blender.toSubpath
            }
        case segMoveToAbs...segQuadraticSmoothRel:
            if !blender.segment(absoluteForm(toCommand), from, &fromPosition, to, &toPosition, progress, &writer) {
                return false
            }
        case segUnknown:
            return false
        default:
            // A byte past the last segment type: SVGPathBlender's switch has no case for it and skips the segment.
            break
        }

        if !fromHadData {
            continue
        }
        let fromHasMore = fromPosition < from.count
        if fromHasMore != (toPosition < to.count) {
            return false
        }
        if !fromHasMore {
            return true
        }
    }
    return true
}

/// Blends two SVG path byte streams as SVGPathBlender does, or asks whether they can be blended.
///
/// `mode` is svgPathBlendModeCanBlend (`output` stays empty), svgPathBlendModeInterpolate (at `progress`) or
/// svgPathBlendModeAdd (`to` added `repeatCount` times to `from`). Returns the count of bytes written to `output`, which
/// is at most the size of `to`, in the low 32 bits, and 1 << svgPathBlendSucceededShift if the blend succeeded. The bytes
/// of a blend that failed are those it had written when it did, as SVGPathBlender leaves them.
///
/// Safety contract of the three spans, which the `// Safety:` comment below relies on. Owner: the C++ caller, whose
/// `from` and `to` are live SVGPathByteStreams (their bytes) and whose `output` is a Vector it sized to `to` (empty when
/// only asked whether the streams can be blended), all owned by
/// it. Nothing else writes them: the call is synchronous, makes no call back into C++, and the caller touches none of
/// them until it returns; the two streams are never written at all. No overlap: `output` is a Vector of its own, apart
/// from both streams (`from` and `to` may be one stream: both are read only). Valid elements: UInt8, for which every bit
/// pattern is a value.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func blendSVGPathBytes(
    _ from: WebCore.SVGPathStreamSpan,
    _ to: WebCore.SVGPathStreamSpan,
    _ output: WebCore.SVGPathOutputSpan,
    _ mode: UInt32,
    _ progress: Float,
    _ repeatCount: UInt32
) -> UInt64 {
    if mode > blendModeAdd {
        return 0
    }
    // Safety: the caller keeps both streams allocated and unwritten, and `output` for this call's use only, as the doc
    // comment states, none overlapping another; every value in them is valid.
    let fromBytes = unsafe Span<UInt8>(_unsafeCxxSpan: from)
    let toBytes = unsafe Span<UInt8>(_unsafeCxxSpan: to)
    var outputBytes = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: output)

    var writer = ByteWriter()
    writer.bytes.reserveCapacity(toBytes.count)
    let succeeded = blendPaths(fromBytes, toBytes, mode, progress, repeatCount, &writer)
    guard let count = copyOut(writer, &outputBytes) else {
        return 0
    }
    return (succeeded ? UInt64(1) << 32 : 0) | UInt64(count)
}

// SVGPathParser's options, as parseSVGPathChunk8() takes them.
private let optionUnaltered: UInt32 = 1
private let optionCheckForInitialMoveTo: UInt32 = 2

// SVGPathAbsoluteConverter: each segment with its coordinates made absolute, the current point and the sub-path start
// followed as the parse goes.
private struct AbsoluteConverter {
    var current = Point.zero
    var subpath = Point.zero

    mutating func convert(_ record: (type: UInt8, flags: UInt8, a: Point, b: Point, c: Point), _ writer: inout ByteWriter) -> Bool {
        let base = absoluteForm(record.type)
        let relative = isRelative(record.type)
        var a = record.a
        var b = record.b
        var c = record.c
        switch base {
        case segUnknown:
            return true
        case segClosePath:
            current = subpath
        case segMoveToAbs:
            a = offset(current, relative, a)
            current = a
            subpath = current
        case segLineToAbs, segQuadraticSmoothAbs:
            a = offset(current, relative, a)
            current = a
        case segHorizontalAbs:
            a.x = relative ? current.x + a.x : a.x
            current.x = a.x
        case segVerticalAbs:
            a.x = relative ? current.y + a.x : a.x
            current.y = a.x
        case segCubicAbs:
            a = offset(current, relative, a)
            b = offset(current, relative, b)
            c = offset(current, relative, c)
            current = c
        case segCubicSmoothAbs, segQuadraticAbs:
            a = offset(current, relative, a)
            b = offset(current, relative, b)
            current = b
        case segArcAbs:
            c = offset(current, relative, c)
            current = c
        default:
            return false
        }
        return writer.append(type: base, flags: record.flags, a, b, c)
    }
}

// Parses a byte stream unaltered and writes it again with every segment absolute. False if the stream is not a whole,
// valid one.
private func convertToAbsolute(_ bytes: Span<UInt8>, _ writer: inout ByteWriter) -> Bool {
    var parser = Parser(options: optionUnaltered)
    var typeStorage = InlineArray<144, UInt8>(repeating: 0)
    var coordinateStorage = InlineArray<432, Float>(repeating: 0)
    var records = Records(types: typeStorage.mutableSpan, coordinates: coordinateStorage.mutableSpan)
    var converter = AbsoluteConverter()
    while true {
        records.removeAll()
        let before = parser.position
        parser.run(StreamInput.self, bytes, &records)
        var index = 0
        while index < records.count {
            if !converter.convert(records.record(index), &writer) {
                return false
            }
            index += 1
        }
        if parser.phase == phaseDone {
            return true
        }
        // A chunk that consumed nothing and is not done would not end.
        if parser.phase != phaseRunning || (records.count == 0 && parser.position == before) {
            return false
        }
    }
}

/// Converts an SVG path byte stream to absolute coordinates as SVGPathAbsoluteConverter does.
///
/// Returns the count of bytes written to `output`, which is at most the size of `input`, or svgPathInvalidBuffers if the
/// stream is not a whole, valid one or `output` is too small. An empty stream converts to an empty one.
///
/// Safety contract of the two spans, which the `// Safety:` comment below relies on. Owner: the C++ caller, whose `input`
/// is a live SVGPathByteStream's bytes and whose `output` is a Vector it sized to `input`, both owned by it. Nothing else
/// writes them: the call is synchronous, makes no call back into C++, and the caller touches neither until it returns;
/// the stream is never written at all. No overlap: `output` is a Vector of its own, apart from the stream. Valid
/// elements: UInt8, for which every bit pattern is a value.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func convertSVGPathBytesToAbsolute(
    _ input: WebCore.SVGPathStreamSpan,
    _ output: WebCore.SVGPathOutputSpan
) -> UInt32 {
    // Safety: the caller keeps the stream allocated and unwritten, and `output` for this call's use only, as the doc
    // comment states, neither overlapping the other; every value in them is valid.
    let inputBytes = unsafe Span<UInt8>(_unsafeCxxSpan: input)
    var outputBytes = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: output)

    if inputBytes.isEmpty {
        return 0
    }
    var writer = ByteWriter()
    writer.bytes.reserveCapacity(inputBytes.count)
    if !convertToAbsolute(inputBytes, &writer) {
        return invalidBuffers
    }
    guard let count = copyOut(writer, &outputBytes) else {
        return invalidBuffers
    }
    return UInt32(truncatingIfNeeded: count)
}

private func floatPoint(_ point: Point) -> WebCore.FloatPoint {
    WebCore.FloatPoint(point.x, point.y)
}

// SVGPathTraversalStateBuilder driven by SVGPathParser::parse() over a byte stream: the records of each chunk are
// processed into `state` until it has succeeded. Returns SVGPathTraversalStateBuilder::pathSegmentIndex().
private func traversePath(_ bytes: Span<UInt8>, _ state: inout WebCore.PathTraversalState) -> UInt32 {
    var parser = Parser(options: optionCheckForInitialMoveTo)
    var typeStorage = InlineArray<144, UInt8>(repeating: 0)
    var coordinateStorage = InlineArray<432, Float>(repeating: 0)
    var records = Records(types: typeStorage.mutableSpan, coordinates: coordinateStorage.mutableSpan)
    var segmentIndex: UInt32 = 0
    let none = WebCore.FloatPoint()
    while true {
        records.removeAll()
        let before = parser.position
        parser.run(StreamInput.self, bytes, &records)
        var index = 0
        while index < records.count {
            let record = records.record(index)
            index += 1
            // The normalized parse has only these four calls, and the other builders' calls do nothing here.
            switch record.type {
            case segClosePath:
                _ = state.processPathElement(.CloseSubpath, none, none, none)
            case segMoveToAbs:
                _ = state.processPathElement(.MoveToPoint, floatPoint(record.a), none, none)
            case segLineToAbs:
                _ = state.processPathElement(.AddLineToPoint, floatPoint(record.a), none, none)
            case segCubicAbs:
                _ = state.processPathElement(
                    .AddCurveToPoint,
                    floatPoint(record.a),
                    floatPoint(record.b),
                    floatPoint(record.c)
                )
            default:
                break
            }
            if record.flags & flagEnd != 0 && state.success() {
                return segmentIndex
            }
            if record.flags & flagIncrement != 0 {
                segmentIndex += 1
            }
        }
        // A parse that fails, or that consumed nothing, ends as the C++ loop over the chunks does.
        if parser.phase != phaseRunning || (records.count == 0 && parser.position == before) {
            return segmentIndex
        }
    }
}

// The three length entries differ in what the state is asked to find and which of its outputs they return.
private func traverse(
    _ bytes: Span<UInt8>,
    _ action: WebCore.PathTraversalState.Action,
    _ length: Float
) -> (state: WebCore.PathTraversalState, segmentIndex: UInt32) {
    var state = WebCore.PathTraversalState(action, length)
    if bytes.isEmpty {
        return (state, 0)
    }
    let segmentIndex = traversePath(bytes, &state)
    return (state, segmentIndex)
}

/// getSVGPathSegAtLengthFromSVGPathByteStream(): the index of the segment of a path byte stream that `length` falls in.
///
/// An empty stream has none: 0. The stream is one SVGPathByteStream holds, and stays allocated and unwritten for the call.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func segmentAtLengthOfSVGPathBytes(_ stream: WebCore.SVGPathStreamSpan, _ length: Float) -> UInt32 {
    // Safety: the caller keeps the stream allocated and unwritten for the call; every value in it is valid.
    let bytes = unsafe Span<UInt8>(_unsafeCxxSpan: stream)
    return traverse(bytes, .SegmentAtLength, length).segmentIndex
}

/// getTotalLengthOfSVGPathByteStream(), for a stream that stays allocated and unwritten for the call.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func totalLengthOfSVGPathBytes(_ stream: WebCore.SVGPathStreamSpan) -> Float {
    // Safety: the caller keeps the stream allocated and unwritten for the call; every value in it is valid.
    let bytes = unsafe Span<UInt8>(_unsafeCxxSpan: stream)
    return traverse(bytes, .TotalLength, 0).state.totalLength()
}

/// getPointAtLengthOfSVGPathByteStream(), for a stream that stays allocated and unwritten for the call.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func pointAtLengthOfSVGPathBytes(_ stream: WebCore.SVGPathStreamSpan, _ length: Float) -> WebCore.FloatPoint {
    // Safety: the caller keeps the stream allocated and unwritten for the call; every value in it is valid.
    let bytes = unsafe Span<UInt8>(_unsafeCxxSpan: stream)
    return traverse(bytes, .VectorAtLength, length).state.current()
}

private let knownFlags: UInt8 = flagClosed | flagLargeArc | flagSweep | flagIncrement | flagEnd
private let maximumBytesPerRecord = 25

// The bytes of the records a parse of path text produced, as SVGPathByteStreamBuilder wrote them for the consumer calls the
// records stand for. False for a record that is not one the builder has a call for.
private func encodeRecords(
    _ types: Span<UInt8>,
    _ coordinates: Span<Float>,
    _ count: Int,
    _ writer: inout ByteWriter
) -> Bool {
    var index = 0
    while index < count {
        let type = types[index * 2]
        let flags = types[index * 2 + 1]
        if type > segQuadraticSmoothRel || flags & ~knownFlags != 0 {
            return false
        }
        let base = index * 6
        let a = Point(x: coordinates[base], y: coordinates[base + 1])
        let b = Point(x: coordinates[base + 2], y: coordinates[base + 3])
        let c = Point(x: coordinates[base + 4], y: coordinates[base + 5])
        if !writer.append(type: type, flags: flags, a, b, c) {
            return false
        }
        index += 1
    }
    return true
}

/// Writes the bytes of an SVGPathByteStream for the command records parseSVGPathChunk8() or parseSVGPathChunk16() returned,
/// as SVGPathByteStreamBuilder would for the consumer calls they stand for.
///
/// `count` is that call's return value, `types` and `coordinates` its buffers, and `output` has room for
/// svgPathMaximumBytesPerRecord bytes per record. Returns the count of bytes written to `output`, or
/// svgPathInvalidBuffers if a span is smaller than the records need or a record is not one the builder writes.
///
/// Safety contract of the three spans, which the `// Safety:` comment below relies on. Owner: the C++ caller,
/// buildSVGPathByteStreamFromString() in SVGPathUtilities.cpp, whose `types` and `coordinates` are the stack arrays
/// parseSVGPathChunks() just filled, passed to its handler, and whose `output` is a stack array of
/// svgPathMaximumBytesPerRecord bytes per record capacity of its own, all outliving the call. Nothing else writes them:
/// the call is synchronous, makes no call back into C++, and the caller touches none of them until it returns; `types`
/// and `coordinates` are const spans, which this function only reads. No overlap: three distinct
/// arrays. Valid elements: UInt8 and Float, for which every bit pattern is a value (a Float record coordinate may be
/// any value the parser produced, including a non-finite one, and is copied as it is).
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
func encodeSVGPathRecords(
    _ types: WebCore.SVGPathConstRecordTypeSpan,
    _ coordinates: WebCore.SVGPathConstRecordCoordinateSpan,
    _ count: UInt32,
    _ output: WebCore.SVGPathOutputSpan
) -> UInt32 {
    // Safety: the caller keeps the three spans allocated for this call's use only, none overlapping another, as the doc
    // comment states; every value in them is valid.
    let typeSpan = unsafe Span<UInt8>(_unsafeCxxSpan: types)
    let coordinateSpan = unsafe Span<Float>(_unsafeCxxSpan: coordinates)
    var outputBytes = unsafe MutableSpan<UInt8>(_unsafeCxxSpan: output)

    let recordCount = Int(count)
    if recordCount > recordCapacity || typeSpan.count < recordCount * 2 || coordinateSpan.count < recordCount * 6 {
        return invalidBuffers
    }
    var writer = ByteWriter()
    writer.bytes.reserveCapacity(recordCount * maximumBytesPerRecord)
    if !encodeRecords(typeSpan, coordinateSpan, recordCount, &writer) {
        return invalidBuffers
    }
    guard let size = copyOut(writer, &outputBytes) else {
        return invalidBuffers
    }
    return UInt32(truncatingIfNeeded: size)
}

#endif // ENABLE_WEBCORE_SWIFT
