// Copyright (C) 2010 Apple Inc. All rights reserved.
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2010 Mozilla Corporation. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL

import WebCore_Private.Core.GraphicsContextGL

#if _endian(big)
#error("The four-pixel loops of the pack kernels load RGBA8 pixels in the host's byte order, red in the low byte")
#endif

// The frame that converts the rows of a source image, the checks on the formats, the kernel lookup for packing and
// pack to RGBA8 with premultiplication. The other row kernels are in FormatConverterUnpack.swift and
// FormatConverterPack*.swift.

typealias DataFormat = WebCore.GraphicsContextGL.DataFormat

// A row kernel converts one row of `width` pixels, reading the source from a byte offset and writing the destination
// from a byte offset. Kernels are plain functions, chosen once per call; none captures anything.
typealias RowKernel = (Span<UInt8>, Int, inout MutableSpan<UInt8>, Int, Int) -> Void

// Converts the pixels of a WebGL image source into the destination format, the rows of the source sub-rectangle image by
// image, and returns false when there is no conversion between the two formats. It is what packPixels in
// GraphicsContextGL.swift calls. The offsets wrap as Int32 arithmetic and are widened afterwards.
func convertPixels(
    sourceDataSubRectangle: WebCore.IntRect,
    depth: Int32,
    unpackImageHeight: Int32,
    source: Span<UInt8>,
    destination: inout MutableSpan<UInt8>,
    destinationCursorOffset: Int,
    srcStride: Int32,
    srcRowOffset: Int32,
    dstStride: Int32,
    from sourceFormat: DataFormat,
    to destinationFormat: DataFormat,
    alphaOp: WebCore.GraphicsContextGL.AlphaOp
) -> Bool {
    let width = sourceDataSubRectangle.width()
    let height = sourceDataSubRectangle.height()

    // The intermediate row is sized from the width on every path, so a negative width traps here.
    precondition(width >= 0, "negative width")

    guard let operation = AlphaOperation(alphaOp), isSupportedSource(sourceFormat),
        isSupportedDestination(destinationFormat), isConvertible(from: sourceFormat, to: destinationFormat, operation)
    else {
        assertionFailure("no conversion between these formats")
        return false
    }

    let intermediate = intermediateFormat(for: destinationFormat)
    let trivialUnpack = sourceFormat == intermediate
    let trivialPack = destinationFormat == intermediate && operation == .doNothing

    let sourceElementSize = elementSize(of: sourceFormat)
    let destinationElementSize = elementSize(of: destinationFormat)
    // Stride here could be negative.
    let srcStrideInElements = strideInElements(srcStride, elementSize: sourceElementSize)
    let dstStrideInElements = strideInElements(dstStride, elementSize: destinationElementSize)

    // The source's subspan and its reinterpretation as elements.
    precondition(source.count % sourceElementSize == 0, "source size not a multiple of its element")
    let rowStartOffset = Int(srcStride &* sourceDataSubRectangle.y() &+ srcRowOffset)
    precondition(rowStartOffset >= 0 && rowStartOffset <= source.count, "source row start out of bounds")
    precondition((source.count - rowStartOffset) % sourceElementSize == 0, "source row start not on an element")
    var sourceCursor = RowCursor(
        element: rowStartOffset / sourceElementSize,
        elementCount: source.count / sourceElementSize,
        elementSize: sourceElementSize,
        rowAdvance: srcStrideInElements
    )

    // If packing multiple images into a 3D texture, and flipY is true, then the sub-rectangle is pointing at the start of
    // the "bottommost" of those images. Since the source pointer strides in the positive direction, we need to back it up
    // to point at the last, or "topmost", of these images.
    if dstStride < 0 && depth > 1 {
        sourceCursor.move(by: Int((0 &- (depth &- 1)) &* srcStrideInElements &* unpackImageHeight))
    }

    // The destination's cursor and element checks. packPixels derives the cursor from the destination, so the cursor is
    // within it; this checks it.
    precondition(destination.count % destinationElementSize == 0, "destination size not a multiple of its element")
    precondition(destinationCursorOffset >= 0 && destinationCursorOffset <= destination.count, "destination cursor out of bounds")
    precondition((destination.count - destinationCursorOffset) % destinationElementSize == 0, "destination cursor not on an element")
    var destinationCursor = RowCursor(
        element: destinationCursorOffset / destinationElementSize,
        elementCount: destination.count / destinationElementSize,
        elementSize: destinationElementSize,
        rowAdvance: dstStrideInElements
    )

    // A trivial side needs no kernel of its own: the other side's does the whole conversion.
    let unpack: RowKernel = trivialUnpack ? skipRow : unpackKernel(from: sourceFormat, into: intermediate)
    let pack: RowKernel = trivialPack ? skipRow : packKernel(to: destinationFormat, operation)

    let pixelsPerRow = Int(width)
    let imageAdvance = Int(srcStrideInElements &* (unpackImageHeight &- height))
    let packsRGBA8Premultiply = destinationFormat == .RGBA8 && operation == .doPremultiply

    if trivialUnpack || trivialPack {
        if packsRGBA8Premultiply {
            if let pixelCount = pixelCountOfAdjacentRGBA8Rows(
                width: pixelsPerRow,
                height: height,
                depth: depth,
                imageAdvance: imageAdvance,
                srcStride: srcStride,
                dstStride: dstStride,
                sourceCount: source.count,
                sourceOffset: sourceCursor.byteOffset,
                destinationCount: destination.count,
                destinationOffset: destinationCursor.byteOffset
            ) {
                packRGBA8Premultiply(source, sourceCursor.byteOffset, &destination, destinationCursor.byteOffset, pixelCount)
                return true
            }
            forEachRow(depth, height, imageAdvance, &sourceCursor, &destinationCursor) { sourceOffset, destinationOffset in
                packRGBA8Premultiply(source, sourceOffset, &destination, destinationOffset, pixelsPerRow)
            }
            return true
        }
        let kernel = trivialUnpack ? pack : unpack
        forEachRow(depth, height, imageAdvance, &sourceCursor, &destinationCursor) { sourceOffset, destinationOffset in
            kernel(source, sourceOffset, &destination, destinationOffset, pixelsPerRow)
        }
        return true
    }

    // The two-stage path, through a row of whole pixels of the intermediate format, four components each, which starts
    // zeroed.
    var intermediateRow = UniqueArray<UInt8>(repeating: 0, count: pixelsPerRow * 4 * elementSize(of: intermediate))
    if packsRGBA8Premultiply {
        forEachRow(depth, height, imageAdvance, &sourceCursor, &destinationCursor) { sourceOffset, destinationOffset in
            do {
                var unpacked = intermediateRow.mutableSpan
                unpack(source, sourceOffset, &unpacked, 0, pixelsPerRow)
            }
            packRGBA8Premultiply(intermediateRow.span, 0, &destination, destinationOffset, pixelsPerRow)
        }
        return true
    }
    forEachRow(depth, height, imageAdvance, &sourceCursor, &destinationCursor) { sourceOffset, destinationOffset in
        do {
            var unpacked = intermediateRow.mutableSpan
            unpack(source, sourceOffset, &unpacked, 0, pixelsPerRow)
        }
        pack(intermediateRow.span, 0, &destination, destinationOffset, pixelsPerRow)
    }
    return true
}

// Calls convertRow with the source and destination byte offsets of each row, image by image.
@inline(always)
private func forEachRow(
    _ depth: Int32,
    _ height: Int32,
    _ imageAdvance: Int,
    _ sourceCursor: inout RowCursor,
    _ destinationCursor: inout RowCursor,
    _ convertRow: (_ sourceOffset: Int, _ destinationOffset: Int) -> Void
) {
    if depth == 1 && height == 1 {
        convertRow(sourceCursor.byteOffset, destinationCursor.byteOffset)
        return
    }
    var image: Int32 = 0
    while image < depth {
        var row: Int32 = 0
        while row < height {
            convertRow(sourceCursor.byteOffset, destinationCursor.byteOffset)
            sourceCursor.moveToNextRow()
            destinationCursor.moveToNextRow()
            row += 1
        }
        sourceCursor.move(by: imageAdvance)
        image += 1
    }
}

// The pixel count of all the rows of an RGBA8 to RGBA8 call when they lie end to end inside both spans, so that one
// kernel call converts them all, or nil.
@inline(always)
private func pixelCountOfAdjacentRGBA8Rows(
    width: Int,
    height: Int32,
    depth: Int32,
    imageAdvance: Int,
    srcStride: Int32,
    dstStride: Int32,
    sourceCount: Int,
    sourceOffset: Int,
    destinationCount: Int,
    destinationOffset: Int
) -> Int? {
    // Wrapping arithmetic: the width is at most Int32.max, so four bytes for each of its pixels are within Int.
    let rowBytes = width &* 4
    guard Int(srcStride) == rowBytes, Int(dstStride) == rowBytes, height > 0, depth > 0, depth == 1 || imageAdvance == 0,
        sourceCount <= Int32.max, destinationCount <= Int32.max
    else {
        return nil
    }
    // Wrapping arithmetic: the height and the depth are positive Int32s, so their product is within Int.
    let rows = Int(height) &* Int(depth)
    let (byteCount, overflow) = rowBytes.multipliedReportingOverflow(by: rows)
    // Wrapping arithmetic: each offset is within its span, by the frame's preconditions, so neither difference
    // overflows.
    guard !overflow, byteCount <= sourceCount &- sourceOffset, byteCount <= destinationCount &- destinationOffset else {
        return nil
    }
    // Wrapping arithmetic: the product is a quarter of byteCount, which did not overflow.
    return width &* rows
}

// An element index into one of the frame's spans, moved as WTF's clampedMoveCursorWithinSpan moves it: std::clamp<int>
// of the index plus the delta, which narrows the 64-bit sum to int, between 0 and the element count.
private struct RowCursor {
    private(set) var element: Int
    private let elementSize: Int
    private let upperBound: Int32
    private let rowAdvance: Int

    init(element: Int, elementCount: Int, elementSize: Int, rowAdvance: Int32) {
        self.element = element
        self.elementSize = elementSize
        upperBound = Int32(truncatingIfNeeded: elementCount)
        self.rowAdvance = Int(rowAdvance)
    }

    // Wrapping arithmetic: the element is at most the span's element count before the first move and an Int32
    // after it, so its product with an element size of at most 8 is within Int.
    var byteOffset: Int {
        element &* elementSize
    }

    mutating func moveToNextRow() {
        move(by: rowAdvance)
    }

    mutating func move(by delta: Int) {
        let target = Int32(truncatingIfNeeded: element &+ delta)
        element = Int(target < 0 ? 0 : (upperBound < target ? upperBound : target))
    }
}

// The stride divided by the element size, as the int stride converted to size_t, divided, and narrowed back to int.
@inline(always)
private func strideInElements(_ stride: Int32, elementSize: Int) -> Int32 {
    Int32(truncatingIfNeeded: UInt(bitPattern: Int(stride)) / UInt(elementSize))
}

// MARK: - The alpha operation and the format traits

enum AlphaOperation {
    case doNothing
    case doPremultiply
    case doUnmultiply

    init?(_ alphaOp: WebCore.GraphicsContextGL.AlphaOp) {
        switch alphaOp {
        case WebCore.GraphicsContextGL.DoNothing:
            self = .doNothing
        case WebCore.GraphicsContextGL.DoPremultiply:
            self = .doPremultiply
        case WebCore.GraphicsContextGL.DoUnmultiply:
            self = .doUnmultiply
        default:
            return nil
        }
    }
}

// The formats a source can be in.
private func isSupportedSource(_ format: DataFormat) -> Bool {
    switch format {
    // These are all of the input formats that potentially have to apply a non-trivial AlphaOp.
    case .RA8, .RA32F, .RGBA8, .RGBA16, .ARGB8, .ABGR8, .AR8, .BGRA8, .RGBA5551, .RGBA4444, .RGBA32F, .RGBA2_10_10_10,
        // Additional input formats needed by various WebKit ports.
        .R8, .A8, .R32F, .A32F, .RGB8, .BGR8, .RGB565, .RGB32F:
        true
    default:
        false
    }
}

// The formats a destination can be in.
private func isSupportedDestination(_ format: DataFormat) -> Bool {
    switch format {
    case .R8, .R16F, .R32F, .A8, .A16F, .A32F, .RA8, .RA16F, .RA32F, .RGB8, .RGB565, .RGB16F, .RGB32F, .RGBA8, .RGBA5551,
        .RGBA4444, .RGBA16F, .RGBA32F, .RGBA8_S, .RGBA16, .RGBA16_S, .RGBA32, .RGBA32_S, .RGBA2_10_10_10, .RG8, .RG16F,
        .RG32F:
        true
    default:
        false
    }
}

// Whether there is a conversion between the two formats with this alpha operation. The combinations without one are
// the callers' mistakes.
private func isConvertible(from sourceFormat: DataFormat, to destinationFormat: DataFormat, _ operation: AlphaOperation) -> Bool {
    if sourceFormat == destinationFormat && operation == .doNothing {
        return false
    }
    if !isFloat(destinationFormat) && isFloat(sourceFormat) {
        return false
    }
    // Only textures uploaded from DOM elements or ImageData can allow DstFormat != SrcFormat.
    let fromDOMElementOrImageData = WebCore.GraphicsContextGL.srcFormatComesFromDOMElementOrImageData(sourceFormat)
    if !fromDOMElementOrImageData && sourceFormat != destinationFormat {
        return false
    }
    // Likewise, only textures uploaded from DOM elements or ImageData can possibly have to be unpremultiplied.
    if !fromDOMElementOrImageData && operation == .doUnmultiply {
        return false
    }
    if fromDOMElementOrImageData && operation == .doUnmultiply && !supportsConversionFromDOMElements(destinationFormat) {
        return false
    }
    if (!WebCore.GraphicsContextGL.hasAlpha(sourceFormat) || !WebCore.GraphicsContextGL.hasColor(sourceFormat)
        || !WebCore.GraphicsContextGL.hasColor(destinationFormat)) && operation != .doNothing
    {
        return false
    }
    // If converting DOM element data to UNSIGNED_INT_5_9_9_9_REV or UNSIGNED_INT_10F_11F_11F_REV, we should always
    // switch to FLOAT instead to avoid unpacking/packing these two types.
    if fromDOMElementOrImageData && sourceFormat != destinationFormat
        && (destinationFormat == .RGB5999 || destinationFormat == .RGB10F11F11F)
    {
        return false
    }
    return true
}

// Whether the format is one of 32-bit floats.
private func isFloat(_ format: DataFormat) -> Bool {
    switch format {
    case .RGBA32F, .RGB32F, .RA32F, .R32F, .A32F, .RG32F:
        true
    default:
        false
    }
}

// Whether a source from a DOM element or ImageData can be converted to the format with an unpremultiply.
private func supportsConversionFromDOMElements(_ format: DataFormat) -> Bool {
    switch format {
    case .RGBA8, .RGB8, .RG8, .RA8, .R8, .RGBA32F, .RGB32F, .RG32F, .RA32F, .R32F, .RGBA16F, .RGB16F, .RG16F, .RA16F,
        .R16F, .RGBA5551, .RGBA4444, .RGB565, .RGBA2_10_10_10:
        true
    default:
        false
    }
}

// The size in bytes of one element of the format: the unit of its stride.
private func elementSize(of format: DataFormat) -> Int {
    switch format {
    case .RGBA8_S, .RGB8_S, .RG8_S, .R8_S, .RGBA8, .RGB8, .RG8, .R8, .BGRA8, .BGR8, .ARGB8, .ABGR8, .RA8, .AR8, .A8:
        1
    case .RGBA16_S, .RGB16_S, .RG16_S, .R16_S, .RGBA16, .RGB16, .RG16, .R16, .RGBA16F, .RGB16F, .RA16F, .R16F, .A16F,
        .RG16F, .RGBA5551, .RGBA4444, .RGB565:
        2
    case .RGBA32_S, .RGB32_S, .RG32_S, .R32_S, .RGBA32, .RGB32, .RG32, .R32, .RGBA32F, .RGB32F, .RA32F, .R32F, .A32F,
        .RG32F, .RGBA2_10_10_10, .RGB5999, .RGB10F11F11F:
        4
    default:
        8
    }
}

// The format of the row that unpacking produces and packing consumes, with four components a pixel.
private func intermediateFormat(for format: DataFormat) -> DataFormat {
    switch format {
    case .RGBA32F, .RGB32F, .RA32F, .R32F, .A32F, .RG32F, .RGBA16F, .RGB16F, .RA16F, .R16F, .A16F, .RG16F,
        .RGBA2_10_10_10, .RGB10F11F11F, .RGB5999:
        .RGBA32F
    case .RGBA32_S, .RGB32_S, .RG32_S, .R32_S:
        .RGBA32_S
    case .RGBA32, .RGB32, .RG32, .R32:
        .RGBA32
    case .RGBA16_S, .RGB16_S, .RG16_S, .R16_S:
        .RGBA16_S
    case .RGBA16, .RGB16, .RG16, .R16:
        .RGBA16
    case .RGBA8_S, .RGB8_S, .RG8_S, .R8_S:
        .RGBA8_S
    default:
        .RGBA8
    }
}

// MARK: - The kernel lookup

// The kernel packing a row of the intermediate format into `format`. The destination format picks the file whose kernels
// pack to it; that file's lookup holds the pairs of format and operation it has kernels for, and gives skipRow for the
// others. unpackKernel(from:into:), in FormatConverterUnpack.swift, is the lookup for the unpacking kernels.
private func packKernel(to format: DataFormat, _ operation: AlphaOperation) -> RowKernel {
    switch format {
    case .RGBA8:
        operation == .doPremultiply ? packRGBA8Premultiply : pack8BitKernel(to: format, operation)
    case .A8, .R8, .RA8, .RGB8:
        pack8BitKernel(to: format, operation)
    case .RGBA4444, .RGBA5551, .RGB565:
        pack16BitKernel(to: format, operation)
    case .RGB32F, .RGBA32F, .A32F, .R32F, .RA32F:
        packFloatKernel(to: format, operation)
    case .RGBA16F, .RGB16F, .RA16F, .R16F, .A16F, .RG16F:
        packHalfFloatKernel(to: format, operation)
    case .RGBA8_S, .RGBA16, .RGBA16_S, .RGBA32, .RGBA32_S, .RGBA2_10_10_10, .RG8, .RG32F:
        packOtherKernel(to: format, operation)
    default:
        skipRow
    }
}

// MARK: - The helpers

func clampMin(_ value: Int8) -> Int8 {
    value < Int8.min + 1 ? Int8.min + 1 : value
}

func clampMin(_ value: Int16) -> Int16 {
    value < Int16.min + 1 ? Int16.min + 1 : value
}

func clampMin(_ value: Int32) -> Int32 {
    value < Int32.min + 1 ? Int32.min + 1 : value
}

// Premultiplied sources may hold color components greater than alpha, so clamp the unpremultiplied component to the
// representable range.
@inline(always)
func unpremultiply(_ component: UInt8, _ scaleFactor: Float) -> UInt8 {
    let value = Float(component) * scaleFactor
    return truncatingToByte(value > 255 ? 255 : value)
}

// unpremultiply for four components at once, each lane as the scalar's: the result lanes are in 0...255.
@inline(always)
func unpremultiply(_ components: SIMD4<UInt32>, _ scaleFactor: SIMD4<Float>) -> SIMD4<UInt32> {
    let value = SIMD4<Float>(components) * scaleFactor
    return truncatingToByte(value.replacing(with: 255, where: value .> 255))
}

func unpremultiply(_ component: Float, _ scaleFactor: Float) -> Float {
    let value = component * scaleFactor
    return value > 1 ? 1 : value
}

// The truncation of a float of at most 255 to a byte, with no trap: a NaN or a negative value gives 0, as arm64's
// conversion does. Adding 2^23 puts the integer part of a value below 256 in the low byte of its bit pattern.
@inline(always)
func truncatingToByte(_ value: Float) -> UInt8 {
    let shifted = value.rounded(.towardZero) + 8_388_608
    return value.bitPattern < 0x4380_0000 ? UInt8(truncatingIfNeeded: shifted.bitPattern) : 0
}

// truncatingToByte for four values at once: each lane of the result is truncatingToByte of the lane, in 0...255.
@inline(always)
func truncatingToByte(_ value: SIMD4<Float>) -> SIMD4<UInt32> {
    let inRange = bitCast(value, to: SIMD4<UInt32>.self) .< 0x4380_0000
    let shifted = bitCast(value.rounded(.towardZero) + 8_388_608, to: SIMD4<UInt32>.self) & 0xFF
    return shifted.replacing(with: 0, where: .!inRange)
}

// MARK: - Component access

// The row kernels load and store the rows' components through these, in the host's byte order: the bytes, the byte
// offset, and then the value stored.
@inline(always)
func load16(_ bytes: RawSpan, _ offset: Int) -> UInt16 {
    bytes.load(fromByteOffset: offset, as: UInt16.self)
}

@inline(always)
func load32(_ bytes: RawSpan, _ offset: Int) -> UInt32 {
    bytes.load(fromByteOffset: offset, as: UInt32.self)
}

@inline(always)
func load64(_ bytes: RawSpan, _ offset: Int) -> UInt64 {
    bytes.load(fromByteOffset: offset, as: UInt64.self)
}

@inline(always)
func loadFloat(_ bytes: RawSpan, _ offset: Int) -> Float {
    bytes.load(fromByteOffset: offset, as: Float.self)
}

@inline(always)
func store16(_ bytes: inout MutableRawSpan, _ offset: Int, _ value: UInt16) {
    bytes.storeBytes(of: value, toByteOffset: offset, as: UInt16.self)
}

@inline(always)
func store32(_ bytes: inout MutableRawSpan, _ offset: Int, _ value: UInt32) {
    bytes.storeBytes(of: value, toByteOffset: offset, as: UInt32.self)
}

@inline(always)
func store64(_ bytes: inout MutableRawSpan, _ offset: Int, _ value: UInt64) {
    bytes.storeBytes(of: value, toByteOffset: offset, as: UInt64.self)
}

// The float's bit pattern, so a NaN is stored as it is.
@inline(always)
func storeFloat(_ bytes: inout MutableRawSpan, _ offset: Int, _ value: Float) {
    store32(&bytes, offset, value.bitPattern)
}

// The bytes of one pixel of the RGBA32F intermediate row: four floats.
let rgba32FPixelBytes = 16

// Traps unless the destination holds byteCount bytes from offset; each kernel checks its row here, once before its loop.
@inline(always)
func checkDestinationRow(_ destination: borrowing MutableSpan<UInt8>, from offset: Int, byteCount: Int) {
    // offset >= 0 is checked first, so subtracting it from the count cannot overflow.
    precondition(offset >= 0 && byteCount <= destination.count &- offset, "destination row out of bounds")
}

// MARK: - The row kernels

// The kernel of a conversion that has none: nothing is written.
func skipRow(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    assertionFailure("no row kernel for this conversion")
}

// Packs RGBA8 pixels to RGBA8, each color component times alpha / 255; the product is at most 255, as the factor is at
// most 1.
private func packRGBA8Premultiply(
    _ source: Span<UInt8>,
    _ sourceOffset: Int,
    _ destination: inout MutableSpan<UInt8>,
    _ destinationOffset: Int,
    _ width: Int
) {
    let rowBytes = width * 4
    guard rowBytes > 0 else {
        return
    }
    // The row's bytes are checked once here, where the first out-of-range access of the row would have trapped.
    let sourceRow = source.extracting(sourceOffset..<sourceOffset + rowBytes).bytes
    checkDestinationRow(destination, from: destinationOffset, byteCount: rowBytes)
    var destinationBytes = destination.mutableBytes
    let byteCount = UInt(rowBytes)
    var index: UInt = 0
    // Wrapping arithmetic in both loops: index stays within byteCount, which is at most Int.max, and destinationOffset
    // plus a byte offset of the row is within the destination, by the check above.
    //
    // Four pixels a step, each lane as premultipliedPixel; red is each lane's low byte.
    if width >= 4 {
        let blockBytes = byteCount & ~15
        while index < blockBytes {
            let byteOffset = Int(bitPattern: index)
            let pixels = sourceRow.load(fromByteOffset: byteOffset, as: SIMD4<UInt32>.self)
            let scaleFactor = SIMD4<Float>(pixels &>> 24) / 255
            let red = truncatingToByte(SIMD4<Float>(pixels & 0xFF) * scaleFactor)
            let green = truncatingToByte(SIMD4<Float>((pixels &>> 8) & 0xFF) * scaleFactor)
            let blue = truncatingToByte(SIMD4<Float>((pixels &>> 16) & 0xFF) * scaleFactor)
            destinationBytes.storeBytes(
                of: red | green &<< 8 | blue &<< 16 | pixels & 0xFF00_0000,
                toByteOffset: destinationOffset &+ byteOffset,
                as: SIMD4<UInt32>.self
            )
            index &+= 16
        }
    }
    while index < byteCount {
        let byteOffset = Int(bitPattern: index)
        let pixel = sourceRow.load(fromByteOffset: byteOffset, as: UInt32.self, .littleEndian)
        destinationBytes.storeBytes(
            of: premultipliedPixel(pixel),
            toByteOffset: destinationOffset &+ byteOffset,
            as: UInt32.self,
            .littleEndian
        )
        index &+= 4
    }
}

// One RGBA8 pixel, red in the low byte, premultiplied by its alpha.
@inline(always)
private func premultipliedPixel(_ pixel: UInt32) -> UInt32 {
    let scaleFactor = Float(UInt8(truncatingIfNeeded: pixel >> 24)) / 255
    let red = truncatingToByte(Float(UInt8(truncatingIfNeeded: pixel)) * scaleFactor)
    let green = truncatingToByte(Float(UInt8(truncatingIfNeeded: pixel >> 8)) * scaleFactor)
    let blue = truncatingToByte(Float(UInt8(truncatingIfNeeded: pixel >> 16)) * scaleFactor)
    return UInt32(red) | UInt32(green) << 8 | UInt32(blue) << 16 | pixel & 0xFF00_0000
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_WEBGL
