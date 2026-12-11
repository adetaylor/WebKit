// Copyright (C) 2020 Apple Inc. All rights reserved.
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

/// The pointers of a CJK index by code point: for each code point, the first pointer whose index entry is that code point.
///
/// The characters of the Basic Multilingual Plane are in a page for each high byte, for the high bytes the index has
/// any in; the characters above it, which only Big5 has, are in a sorted list. A map is built on its first use and kept.
struct CJKEncodeMap {
    private static let noPointer: UInt16 = 0xFFFF

    /// For each high byte of a code point, the number of its page in `pages`, counting from 0, or `noPointer`.
    private let pageNumbers: [UInt16]
    /// The pages, of 256 pointers each: the pointer of each code point, or `noPointer`.
    private let pages: [UInt16]
    /// The code points above U+FFFF that the index has, in ascending order.
    private let astralCodePoints: [UInt32]
    /// The pointer of each of `astralCodePoints`.
    private let astralPointers: [UInt16]

    /// The map of `index`, whose entry for a pointer is a code point, or 0 for a pointer with none.
    ///
    /// The pointers read are those from `firstPointer` and not in `excludedPointers`. Where several pointers have one
    /// code point, the first has it, except for a code point in `lastPointerCodePoints`, which has the last.
    init<Entry: FixedWidthInteger & UnsignedInteger>(
        index: [Entry],
        firstPointer: Int = 0,
        excludedPointers: ClosedRange<Int>? = nil,
        lastPointerCodePoints: [UInt32] = []
    ) {
        var numbers = [UInt16](repeating: Self.noPointer, count: 256)
        var pages: [UInt16] = []
        var astral: [(codePoint: UInt32, pointer: UInt16)] = []
        for pointer in firstPointer..<index.count {
            let codePoint = UInt32(index[pointer])
            if codePoint == 0 || excludedPointers?.contains(pointer) == true {
                continue
            }
            guard codePoint <= 0xFFFF else {
                astral.append((codePoint, UInt16(pointer)))
                continue
            }

            let high = Int(codePoint >> 8)
            if numbers[high] == Self.noPointer {
                numbers[high] = UInt16(pages.count / 256)
                pages.append(contentsOf: repeatElement(Self.noPointer, count: 256))
            }
            let slot = Int(numbers[high]) * 256 + Int(codePoint & 0xFF)
            if pages[slot] == Self.noPointer || lastPointerCodePoints.contains(codePoint) {
                pages[slot] = UInt16(pointer)
            }
        }

        // Ties sort by pointer, so each code point's first pointer comes first.
        astral.sort { $0.codePoint < $1.codePoint || ($0.codePoint == $1.codePoint && $0.pointer < $1.pointer) }
        var astralCodePoints: [UInt32] = []
        var astralPointers: [UInt16] = []
        for entry in astral where astralCodePoints.last != entry.codePoint {
            astralCodePoints.append(entry.codePoint)
            astralPointers.append(entry.pointer)
        }

        pageNumbers = numbers
        self.pages = pages
        self.astralCodePoints = astralCodePoints
        self.astralPointers = astralPointers
    }

    /// The pointer of `codePoint`, if the index has one.
    @inline(always)
    func pointer(for codePoint: UInt32) -> Int? {
        guard codePoint <= 0xFFFF else {
            return astralPointer(for: codePoint)
        }
        let number = Int(pageNumbers[Int(codePoint >> 8)])
        guard number != Int(Self.noPointer) else {
            return nil
        }
        let pointer = pages[(number &* 256) &+ Int(codePoint & 0xFF)]
        return pointer == Self.noPointer ? nil : Int(pointer)
    }

    private func astralPointer(for codePoint: UInt32) -> Int? {
        var low = 0
        var high = astralCodePoints.count
        while low < high {
            let middle = low + (high - low) / 2
            if astralCodePoints[middle] < codePoint {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low < astralCodePoints.count, astralCodePoints[low] == codePoint else {
            return nil
        }
        return Int(astralPointers[low])
    }
}

/// EUC-JP and ISO-2022-JP: all of the JIS X 0208 index.
let jis0208EncodeMap = CJKEncodeMap(index: jis0208Index)

/// Shift_JIS: the JIS X 0208 index without the entries at pointers 8272 to 8835.
let shiftJISEncodeMap = CJKEncodeMap(index: jis0208Index, excludedPointers: 8272...8835)

let eucKREncodeMap = CJKEncodeMap(index: eucKRIndex)

/// Big5: the index from pointer 5024, where lead byte 0xA1 starts.
///
/// The Encoding Standard gives six code points their last pointer there, not the first.
let big5EncodeMap = CJKEncodeMap(
    index: big5Index,
    firstPointer: 5024,
    lastPointerCodePoints: [0x2550, 0x255E, 0x2561, 0x256A, 0x5341, 0x5345]
)

/// GBK and gb18030.
let gb18030EncodeMap = CJKEncodeMap(index: gb18030Index)
