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
import WebCore_Private.Core.OpenTypeCPAL
#if ENABLE_MATHML
import WebCore_Private.Core.OpenTypeMathData
#endif

// The readers of the OpenType 'MATH' and 'CPAL' tables. Both tables are big-endian, and every offset and count in them
// comes from the font, so each read is checked against the table's length first. An empty table, which is what the C++
// caller passes when a font has none, reads as no data.
//
// The functions that start with openType are the entries that take a std::span. Each has its own safety contract in its
// doc comment, which the `// Safety:` comment at its Span(_unsafeCxxSpan:) call relies on. Each views its spans once, at
// entry, and does not keep them. The table is a font's bytes, so every bit pattern of a UInt8 is valid.

private func fits(_ table: Span<UInt8>, _ offset: Int, _ length: Int) -> Bool {
    offset >= 0 && length >= 0 && offset <= table.count && length <= table.count - offset
}

private func uint8(_ table: Span<UInt8>, _ offset: Int) -> Int {
    guard fits(table, offset, 1) else { return 0 }
    return Int(table[offset])
}

private func uint16(_ table: Span<UInt8>, _ offset: Int) -> Int {
    // A read of two bytes inside the table takes one check. Near its end, the bytes outside the table read as 0.
    guard fits(table, offset, 2) else { return uint8(table, offset) << 8 | uint8(table, offset + 1) }
    return Int(table[offset]) << 8 | Int(table[offset + 1])
}

private func int16(_ table: Span<UInt8>, _ offset: Int) -> Int {
    Int(Int16(truncatingIfNeeded: uint16(table, offset)))
}

private func uint32(_ table: Span<UInt8>, _ offset: Int) -> Int {
    uint16(table, offset) << 16 | uint16(table, offset + 2)
}

/// `position` when `size` bytes from there lie inside the table.
private func validated(_ table: Span<UInt8>, _ position: Int, _ size: Int) -> Int? {
    fits(table, position, size) ? position : nil
}

/// The structure the non-zero 16-bit offset at `base + field` points to, validated for `size` bytes.
///
/// Offsets are relative to the structure that contains them.
private func subtable(_ table: Span<UInt8>, _ base: Int, _ field: Int, _ size: Int) -> Int? {
    let offset = uint16(table, base + field)
    return offset == 0 ? nil : validated(table, base + offset, size)
}

// MARK: - MATH

// The 'MATH' readers are compiled when MathML is enabled, as OpenTypeMathData.cpp is.
#if ENABLE_MATHML

private let mathHeaderSize = 10
private let mathConstantsSize = 214
private let mathVariantsSize = 12
private let mathGlyphInfoSize = 8
private let mathItalicsCorrectionInfoSize = 8
private let mathGlyphConstructionSize = 8
private let glyphAssemblySize = 16
private let coverageTableSize = 2

private let mathConstantsOffsetField = 4
private let mathGlyphInfoOffsetField = 6
private let mathVariantsOffsetField = 8

// The indices of these constants in the MathConstants table, which OpenTypeMathData.cpp asserts against
// OpenTypeMathData::MathConstant.
private let scriptPercentScaleDown = 0
private let scriptScriptPercentScaleDown = 1
private let delimitedSubFormulaMinHeight = 2
private let displayOperatorMinHeight = 3
private let mathLeading = 4
private let radicalKernAfterDegree = 54
private let radicalDegreeBottomRaisePercent = 55

/// The index of `glyph` in the coverage table at `coverage`.
private func coverageIndex(_ table: Span<UInt8>, _ coverage: Int, _ glyph: Int) -> Int? {
    switch uint16(table, coverage) {
    case 1:
        guard fits(table, coverage, 6) else { return nil }
        let count = uint16(table, coverage + 2)
        guard fits(table, coverage + 4, 2 * count) else { return nil }
        var low = 0
        var high = count
        while low < high {
            let middle = low + (high - low) / 2
            let candidate = uint16(table, coverage + 4 + 2 * middle)
            if candidate == glyph {
                return middle
            }
            if candidate < glyph {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return nil
    case 2:
        guard fits(table, coverage, 10) else { return nil }
        let count = uint16(table, coverage + 2)
        guard fits(table, coverage + 4, 6 * count) else { return nil }
        var low = 0
        var high = count
        while low < high {
            let middle = low + (high - low) / 2
            let range = coverage + 4 + 6 * middle
            let start = uint16(table, range)
            if uint16(table, range + 2) < glyph {
                low = middle + 1
            } else if glyph < start {
                high = middle
            } else {
                return uint16(table, range + 4) + glyph - start
            }
        }
        return nil
    default:
        return nil
    }
}

private func mathTableIsValid(_ table: Span<UInt8>) -> Bool {
    fits(table, 0, mathHeaderSize)
        && subtable(table, 0, mathConstantsOffsetField, mathConstantsSize) != nil
        && subtable(table, 0, mathVariantsOffsetField, mathVariantsSize) != nil
}

private func mathConstant(_ table: Span<UInt8>, _ constant: Int, _ sizePerUnit: Float) -> Float {
    guard fits(table, 0, mathHeaderSize),
        let constants = subtable(table, 0, mathConstantsOffsetField, mathConstantsSize)
    else { return 0 }

    var value = 0
    switch constant {
    case scriptPercentScaleDown...scriptScriptPercentScaleDown:
        value = int16(table, constants + constant * 2)
    case delimitedSubFormulaMinHeight...displayOperatorMinHeight:
        value = uint16(table, constants + 4 + (constant - delimitedSubFormulaMinHeight) * 2)
    case mathLeading...radicalKernAfterDegree:
        value = int16(table, constants + 8 + (constant - mathLeading) * 4)
    case radicalDegreeBottomRaisePercent:
        value = uint16(table, constants + 212)
    default:
        break
    }

    if constant == scriptPercentScaleDown || constant == scriptScriptPercentScaleDown
        || constant == radicalDegreeBottomRaisePercent
    {
        return Float(Double(value) / 100.0)
    }
    return Float(value) * sizePerUnit
}

private func mathItalicCorrection(_ table: Span<UInt8>, _ glyph: Int, _ sizePerUnit: Float) -> Float {
    guard fits(table, 0, mathHeaderSize),
        let glyphInfo = subtable(table, 0, mathGlyphInfoOffsetField, mathGlyphInfoSize),
        let info = subtable(table, glyphInfo, 0, mathItalicsCorrectionInfoSize)
    else { return 0 }

    let count = uint16(table, info + 2)
    var units = 0
    if fits(table, info + 4, 4 * count),
        let coverage = subtable(table, info, 0, coverageTableSize),
        let index = coverageIndex(table, coverage, glyph),
        index < count
    {
        units = int16(table, info + 4 + 4 * index)
    }
    return Float(units) * sizePerUnit
}

/// The construction that `glyph` has for the direction, if the table gives it one.
private func mathGlyphConstruction(_ table: Span<UInt8>, _ glyph: Int, _ isVertical: Bool) -> Int? {
    guard fits(table, 0, mathHeaderSize),
        let variants = subtable(table, 0, mathVariantsOffsetField, mathVariantsSize)
    else { return nil }

    let verticalCount = uint16(table, variants + 6)
    let horizontalCount = uint16(table, variants + 8)
    guard fits(table, variants + 10, 2 * (verticalCount + horizontalCount)),
        let coverage = subtable(table, variants, isVertical ? 2 : 4, coverageTableSize),
        var index = coverageIndex(table, coverage, glyph),
        index < (isVertical ? verticalCount : horizontalCount)
    else { return nil }

    if !isVertical {
        index += verticalCount
    }
    return validated(table, variants + uint16(table, variants + 10 + 2 * index), mathGlyphConstructionSize)
}

/// Writes the size variants and assembly parts of a construction to `output`, if all of them fit.
///
/// Each size variant is its glyph, then comes a (glyph, is extender) pair for each assembly part. Returns the number of
/// size variants and the number of assembly parts.
private func writeMathVariants(
    _ table: Span<UInt8>,
    _ glyph: Int,
    _ isVertical: Bool,
    _ output: inout MutableSpan<UInt16>
) -> WebCore.OpenTypeMathVariantCounts {
    guard let construction = mathGlyphConstruction(table, glyph, isVertical) else { return .init() }

    let variantRecords = construction + 4
    var variantCount = uint16(table, construction + 2)
    if !fits(table, variantRecords, 4 * variantCount) {
        variantCount = 0
    }

    var partCount = 0
    var partRecords = 0
    if let assembly = validated(table, construction + uint16(table, construction), glyphAssemblySize) {
        partRecords = assembly + 6
        partCount = uint16(table, assembly + 4)
        if !fits(table, partRecords, 10 * partCount) {
            partCount = 0
        }
    }

    if variantCount + 2 * partCount <= output.count {
        for variant in 0..<variantCount {
            output[variant] = UInt16(truncatingIfNeeded: uint16(table, variantRecords + 4 * variant))
        }
        for part in 0..<partCount {
            let record = partRecords + 10 * part
            output[variantCount + 2 * part] = UInt16(truncatingIfNeeded: uint16(table, record))
            output[variantCount + 2 * part + 1] = UInt16(truncatingIfNeeded: uint16(table, record + 8) & 1)
        }
    }
    return WebCore.OpenTypeMathVariantCounts(
        variantCount: UInt16(truncatingIfNeeded: variantCount),
        partCount: UInt16(truncatingIfNeeded: partCount)
    )
}

/// Whether `tableBytes` is a 'MATH' table with the constants and variants that the other entries read.
///
/// Safety contract of `tableBytes`. Owner: the C++ caller, whose font data it views. Nothing else writes it: the call
/// is synchronous, makes no call back into C++, and the caller touches the data only after it returns; it is only read
/// here. No overlap needed: it is the one span the call takes. Valid elements: UInt8, with no invalid bit pattern.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeMathTableIsValid(_ tableBytes: WebCore.OpenTypeMathTableSpan) -> Bool {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    return mathTableIsValid(table)
}

/// The value of the 'MATH' constant with the index `constant`: a fraction for the percent constants, otherwise
/// design units scaled by `sizePerUnit`. 0 without the constant.
///
/// Safety contract of `tableBytes`. Owner: the C++ caller, whose font data it views. Nothing else writes it: the call
/// is synchronous, makes no call back into C++, and the caller touches the data only after it returns; it is only read
/// here. No overlap needed: it is the one span the call takes. Valid elements: UInt8, with no invalid bit pattern.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeMathConstant(
    _ tableBytes: WebCore.OpenTypeMathTableSpan,
    _ constant: UInt8,
    _ sizePerUnit: Float
) -> Float {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    return mathConstant(table, Int(constant), sizePerUnit)
}

/// The italic correction of `glyph`, scaled by `sizePerUnit`. 0 without one.
///
/// Safety contract of `tableBytes`. Owner: the C++ caller, whose font data it views. Nothing else writes it: the call
/// is synchronous, makes no call back into C++, and the caller touches the data only after it returns; it is only read
/// here. No overlap needed: it is the one span the call takes. Valid elements: UInt8, with no invalid bit pattern.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeMathItalicCorrection(
    _ tableBytes: WebCore.OpenTypeMathTableSpan,
    _ glyph: UInt16,
    _ sizePerUnit: Float
) -> Float {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    return mathItalicCorrection(table, Int(glyph), sizePerUnit)
}

/// Writes the size variants and assembly parts of `glyph` to `output` if there is room for all of them.
///
/// Each size variant is one glyph, and each part a glyph followed by 1 if it is an extender, else 0. Returns the number
/// of size variants and the number of assembly parts, whether or not they fit.
///
/// Safety contract of the two spans. Owner: the C++ caller, whose font data `tableBytes` views and whose Vector of
/// 16-bit values `outputBytes` views. Nothing else reads or writes them: the call is synchronous, makes no call back
/// into C++, and the caller touches neither until it returns; `tableBytes` is only read. No overlap: `outputBytes` is a
/// Vector of its own, apart from the font data, as it must be, since `output` is written while `table` is read. Valid
/// elements: UInt8 and UInt16, with no invalid bit pattern.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeMathVariantsInto(
    _ tableBytes: WebCore.OpenTypeMathTableSpan,
    _ glyph: UInt16,
    _ isVertical: Bool,
    _ outputBytes: WebCore.OpenTypeMathOutputSpan
) -> WebCore.OpenTypeMathVariantCounts {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    // Safety: the caller owns `outputBytes` for the call, nothing else reads or writes it meanwhile, and it does not
    // overlap `tableBytes`.
    var output = unsafe MutableSpan<UInt16>(_unsafeCxxSpan: outputBytes)
    return writeMathVariants(table, Int(glyph), isVertical, &output)
}

#endif // ENABLE_MATHML

// MARK: - CPAL

private struct CPALLayout {
    var numberOfEntries = 0
    var numberOfPalettes = 0
    var colorRecordsOffset = 0
    var paletteTypesOffset = 0
}

private let cpalHeaderSize = 12
private let cpalNoPalette = 0xFFFF

/// The layout `table`'s header gives, and its number of color records, if the header and the arrays it points at fit in the
/// table. The palettes' own color record indices are not looked at.
private func cpalHeaderLayout(_ table: Span<UInt8>) -> (layout: CPALLayout, numberOfColorRecords: Int)? {
    guard fits(table, 0, cpalHeaderSize) else { return nil }

    var layout = CPALLayout()
    layout.numberOfEntries = uint16(table, 2)
    layout.numberOfPalettes = uint16(table, 4)
    let numberOfColorRecords = uint16(table, 6)
    layout.colorRecordsOffset = uint32(table, 8)

    guard layout.numberOfPalettes != 0,
        (table.count - cpalHeaderSize) / 2 >= layout.numberOfPalettes,
        layout.colorRecordsOffset <= table.count,
        (table.count - layout.colorRecordsOffset) / 4 >= numberOfColorRecords
    else { return nil }
    return (layout, numberOfColorRecords)
}

private func cpalLayout(_ table: Span<UInt8>) -> CPALLayout? {
    guard let (headerLayout, numberOfColorRecords) = cpalHeaderLayout(table) else { return nil }

    var layout = headerLayout
    let afterIndices = cpalHeaderSize + 2 * layout.numberOfPalettes
    if uint16(table, 0) >= 1 && table.count - afterIndices >= 4 {
        let offset = uint32(table, afterIndices)
        if offset != 0 && offset <= table.count && (table.count - offset) / 4 >= layout.numberOfPalettes {
            layout.paletteTypesOffset = offset
        }
    }

    for palette in 0..<layout.numberOfPalettes
    where uint16(table, cpalHeaderSize + 2 * palette) + layout.numberOfEntries > numberOfColorRecords {
        return nil
    }
    return layout
}

/// A summary of the 'CPAL' table.
///
/// It holds the number of palettes, the number of entries per palette, and the first palette for a light background and
/// the first for a dark background (0xFFFF if none). The number of palettes is 0 if `table` is not a usable one.
private func cpalSummary(_ table: Span<UInt8>) -> WebCore.OpenTypeCPALSummary {
    guard let layout = cpalLayout(table) else { return .init() }

    var light = cpalNoPalette
    var dark = cpalNoPalette
    if layout.paletteTypesOffset != 0 {
        for palette in 0..<layout.numberOfPalettes {
            let type = uint32(table, layout.paletteTypesOffset + 4 * palette)
            if type & 1 != 0 && light == cpalNoPalette {
                light = palette
            }
            if type & 2 != 0 && dark == cpalNoPalette {
                dark = palette
            }
        }
    }
    return WebCore.OpenTypeCPALSummary(
        numberOfPalettes: UInt16(layout.numberOfPalettes),
        numberOfEntries: UInt16(layout.numberOfEntries),
        firstPaletteForLightBackground: UInt16(light),
        firstPaletteForDarkBackground: UInt16(dark)
    )
}

/// The offset in `table` of the color records of palette `paletteIndex`, or -1 if the table does not hold them in full.
///
/// The C++ caller has parsed `table` with openTypeCPALSummary(), which checked every palette, so this checks the
/// header and just this palette: checking all of them for each palette would make reading every palette quadratic in
/// their number. When it returns an offset, the palette's `numberOfEntries` records of 4 bytes each (blue, green, red,
/// alpha) are inside the table, as the header's check of the color records and the palette's check say.
private func cpalPaletteOffset(_ table: Span<UInt8>, _ paletteIndex: Int) -> Int {
    guard let (layout, numberOfColorRecords) = cpalHeaderLayout(table), paletteIndex >= 0,
        paletteIndex < layout.numberOfPalettes
    else { return -1 }

    let first = uint16(table, cpalHeaderSize + 2 * paletteIndex)
    guard first + layout.numberOfEntries <= numberOfColorRecords else { return -1 }
    return layout.colorRecordsOffset + 4 * first
}

/// See `cpalSummary`.
///
/// Safety contract of `tableBytes`. Owner: the C++ caller, whose font data it views. Nothing else writes it: the call
/// is synchronous, makes no call back into C++, and the caller touches the data only after it returns; it is only read
/// here. No overlap needed: it is the one span the call takes. Valid elements: UInt8, with no invalid bit pattern.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeCPALSummary(_ tableBytes: WebCore.OpenTypeCPALTableSpan) -> WebCore.OpenTypeCPALSummary {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    return cpalSummary(table)
}

/// The offset in `tableBytes` of the color records of palette `paletteIndex`, or -1; see `cpalPaletteOffset`.
///
/// The C++ caller reads the palette's records from that offset, in one pass, into its Vector of colors.
///
/// Safety contract of `tableBytes`. Owner: the C++ caller, whose font data it views. Nothing else writes it: the call
/// is synchronous, makes no call back into C++, and the caller touches the data only after it returns; it is only read
/// here. No overlap needed: it is the one span the call takes. Valid elements: UInt8, with no invalid bit pattern.
///
/// FIXME: Take the span as a Span when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func openTypeCPALPaletteOffset(_ tableBytes: WebCore.OpenTypeCPALTableSpan, _ paletteIndex: Int) -> Int {
    // Safety: the caller owns `tableBytes` for the call and nothing else writes it meanwhile.
    let table = unsafe Span<UInt8>(_unsafeCxxSpan: tableBytes)
    return cpalPaletteOffset(table, paletteIndex)
}

#endif
