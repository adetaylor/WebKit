// Copyright (C) 2015 Apple Inc. All rights reserved.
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

/// The data of a `MutableRangeList` range, copied where a range is split.
protocol MutableRangeData: ~Copyable {
    /// Storage that dropped data leaves for new data to reuse.
    associatedtype SpareStorage: ~Copyable = Void

    /// A copy as WTF's copy constructors make it, which for a hash set can change its iteration order.
    func copy(reusing spareStorage: inout SpareStorage) -> Self

    /// Drops the data, keeping its storage in `spareStorage`.
    consuming func discard(into spareStorage: inout SpareStorage)
}

extension MutableRangeData where Self: ~Copyable, SpareStorage == Void {
    consuming func discard(into spareStorage: inout Void) {
    }
}

extension OrderedUInt32Set: MutableRangeData {
    func copy(reusing spareTables: inout SpareTables) -> Self {
        copy(reusingTablesOf: &spareTables)
    }

    consuming func discard(into spareTables: inout SpareTables) {
        spareTables.reclaim(self)
    }
}

extension UInt64: MutableRangeData {
    func copy(reusing spareStorage: inout Void) -> Self {
        self
    }
}

// FIXME: Use one generic type when Swift specializes a generic type's metadata at compile time rather than making it at run time on first use.
/// Character ranges with their data, kept sorted: the ranges are not sorted in the vector, but each range's
/// `nextRangeIndex` leads to the next range up from the first, which is always at index 0.
///
/// MutableUInt32SetRangeList and MutableUInt64RangeList store it for each data type.
protocol MutableRangeList: ~Copyable {
    associatedtype Data: MutableRangeData & ~Copyable
    associatedtype Range: MutableRangeListRange & ~Copyable where Range.Data == Data

    /// The ranges in the order they were added, linked in sorted order by their `nextRangeIndex`.
    var ranges: UniqueArray<Range> { get set }
}

/// A range of a `MutableRangeList`.
protocol MutableRangeListRange: ~Copyable {
    associatedtype Data: ~Copyable

    /// A range of `first...last`, which must not be empty.
    static func make(data: consuming Data, nextRangeIndex: UInt32, first: UInt8, last: UInt8) -> Self

    var data: Data { get set }

    /// The range's data, which the range gives up.
    consuming func takeData() -> Data

    // We use a funny convention: if there are no nextRange, the nextRangeIndex is zero.
    // This is faster to check than a special value in many cases.
    // We can use zero because ranges can only form a chain, and the first range is always zero by convention.
    // When we insert something in from of the first range, we swap the values.
    var nextRangeIndex: UInt32 { get set }
    var first: UInt8 { get set }
    var last: UInt8 { get set }
}

/// A `MutableRangeList` of node sets: the NFA's targets.
struct MutableUInt32SetRangeList: MutableRangeList, ~Copyable {
    typealias Data = OrderedUInt32Set

    struct Range: MutableRangeListRange, ~Copyable {
        var data: Data
        var nextRangeIndex: UInt32
        var first: UInt8
        var last: UInt8

        static func make(data: consuming Data, nextRangeIndex: UInt32, first: UInt8, last: UInt8) -> Self {
            assert(first <= last)
            return Self(data: data, nextRangeIndex: nextRangeIndex, first: first, last: last)
        }

        consuming func takeData() -> Data {
            data
        }
    }

    var ranges = UniqueArray<Range>()
}

/// A `MutableRangeList` of UInt64 data: the DFA's transitions.
struct MutableUInt64RangeList: MutableRangeList, ~Copyable {
    typealias Data = UInt64

    struct Range: MutableRangeListRange {
        var data: Data
        var nextRangeIndex: UInt32
        var first: UInt8
        var last: UInt8

        static func make(data: consuming Data, nextRangeIndex: UInt32, first: UInt8, last: UInt8) -> Self {
            assert(first <= last)
            return Self(data: data, nextRangeIndex: nextRangeIndex, first: first, last: last)
        }

        func takeData() -> Data {
            data
        }
    }

    var ranges = UniqueArray<Range>()
}

extension MutableRangeList where Self: ~Copyable {
    mutating func reserveCapacity(_ minimumCapacity: Int) {
        ranges.reserveCapacity(minimumCapacity)
    }

    /// The index in `ranges` of the lowest range, nil when there is none.
    var firstRangeIndex: Int? {
        ranges.isEmpty ? nil : 0
    }

    /// The index in `ranges` of the range after the one at `rangeIndex` in sorted order, nil after the last.
    func rangeIndex(after rangeIndex: Int) -> Int? {
        let nextRangeIndex = ranges[rangeIndex].nextRangeIndex
        return nextRangeIndex == 0 ? nil : Int(nextRangeIndex)
    }

    var count: Int {
        ranges.count
    }

    var isEmpty: Bool {
        ranges.isEmpty
    }

    mutating func removeAll() {
        ranges.removeAll()
    }

    /// `removeAll()`, keeping the ranges' storage in `spareStorage`.
    mutating func removeAll(reusing spareStorage: inout Data.SpareStorage) {
        while let range = ranges.popLast() {
            range.takeData().discard(into: &spareStorage)
        }
    }

    @discardableResult
    mutating func appendRange(
        after lastRangeIndex: UInt32,
        first: UInt8,
        last: UInt8,
        data: consuming Data,
        reusing spareStorage: inout Data.SpareStorage
    ) -> UInt32 {
        let newRangeIndex = UInt32(ranges.count)
        ranges.append(Range.make(data: data.copy(reusing: &spareStorage), nextRangeIndex: 0, first: first, last: last))
        data.discard(into: &spareStorage)
        if newRangeIndex == 0 {
            return 0
        }

        assert(ranges[Int(lastRangeIndex)].nextRangeIndex == 0)
        assert(ranges[Int(lastRangeIndex)].last < first)

        ranges[Int(lastRangeIndex)].nextRangeIndex = newRangeIndex
        return newRangeIndex
    }

    mutating func extend<OtherData>(
        _ otherRanges: some Sequence<(first: UInt8, last: UInt8, data: OtherData)>,
        convert: (OtherData) -> Data,
        merge: (inout Data, OtherData) -> Void
    ) where Data.SpareStorage == Void {
        var spareStorage: Void = ()
        extend(otherRanges, reusing: &spareStorage) { otherData, _ in
            convert(otherData)
        } merge: { data, otherData, _ in
            merge(&data, otherData)
        }
    }

    /// `extend(_:convert:merge:)`, building new data from the storage in `spareStorage` and keeping there the storage
    /// of the data it drops.
    mutating func extend<OtherData>(
        _ otherRanges: some Sequence<(first: UInt8, last: UInt8, data: OtherData)>,
        reusing spareStorage: inout Data.SpareStorage,
        convert: (OtherData, inout Data.SpareStorage) -> Data,
        merge: (inout Data, OtherData, inout Data.SpareStorage) -> Void
    ) {
        var otherIterator = otherRanges.makeIterator()
        extend(next: { otherIterator.next() }, reusing: &spareStorage, convert: convert, merge: merge)
    }

    /// `extend(_:convert:merge:)` over the ranges `next` returns in order until it returns nil, for ranges read in
    /// place from a table no sequence can hold, such as a DFA's.
    mutating func extend<OtherData>(
        next nextOther: () -> (first: UInt8, last: UInt8, data: OtherData)?,
        convert: (OtherData) -> Data,
        merge: (inout Data, OtherData) -> Void
    ) where Data.SpareStorage == Void {
        var spareStorage: Void = ()
        extend(next: nextOther, reusing: &spareStorage) { otherData, _ in
            convert(otherData)
        } merge: { data, otherData, _ in
            merge(&data, otherData)
        }
    }

    private mutating func extend<OtherData>(
        next nextOther: () -> (first: UInt8, last: UInt8, data: OtherData)?,
        reusing spareStorage: inout Data.SpareStorage,
        convert: (OtherData, inout Data.SpareStorage) -> Data,
        merge: (inout Data, OtherData, inout Data.SpareStorage) -> Void
    ) {
        guard var other = nextOther() else {
            return
        }

        if ranges.isEmpty {
            var nextRangeIndex: UInt32 = 0
            while true {
                nextRangeIndex += 1
                ranges.append(
                    Range.make(
                        data: convert(other.data, &spareStorage),
                        nextRangeIndex: nextRangeIndex,
                        first: other.first,
                        last: other.last
                    )
                )
                guard let next = nextOther() else {
                    break
                }
                other = next
            }
            ranges[ranges.count - 1].nextRangeIndex = 0
            return
        }

        var reachedOtherEnd = false
        func advanceOther() {
            if let next = nextOther() {
                other = next
            } else {
                reachedOtherEnd = true
            }
        }

        // The character arithmetic below cannot wrap, so it is written unchecked: `otherRangeOffset` keeps
        // `other.first + otherRangeOffset` at most `other.last`, and each `- 1`, `+ 1` or difference is taken where
        // a comparison just before has shown that it stays inside 0...255.
        var reachedSelfEnd = false
        var lastSelfRangeIndex: UInt32 = 0
        var selfRangeIndex: UInt32 = 0
        var otherRangeOffset: UInt8 = 0

        repeat {
            var activeSelfRange = Int(selfRangeIndex)

            // First, we move forward until we find something interesting.
            if ranges[activeSelfRange].last < other.first &+ otherRangeOffset {
                lastSelfRangeIndex = selfRangeIndex
                selfRangeIndex = ranges[activeSelfRange].nextRangeIndex
                reachedSelfEnd = selfRangeIndex == 0
                continue
            }
            if other.last < ranges[activeSelfRange].first {
                insertBetween(
                    &lastSelfRangeIndex,
                    &selfRangeIndex,
                    first: other.first &+ otherRangeOffset,
                    last: other.last,
                    data: convert(other.data, &spareStorage)
                )

                advanceOther()
                otherRangeOffset = 0
                continue
            }

            // If we reached here, we have:
            // 1) ranges[activeSelfRange].last >= other.first + otherRangeOffset.
            // 2) ranges[activeSelfRange].first <= other.last.
            // But we don't know how they collide.

            // Do we have a part on the left? Create a new range for it.
            if ranges[activeSelfRange].first < other.first &+ otherRangeOffset {
                let copiedData = ranges[activeSelfRange].data.copy(reusing: &spareStorage)
                let newRangeFirstCharacter = ranges[activeSelfRange].first
                ranges[activeSelfRange].first = other.first &+ otherRangeOffset
                insertBetween(
                    &lastSelfRangeIndex,
                    &selfRangeIndex,
                    first: newRangeFirstCharacter,
                    last: other.first &+ otherRangeOffset &- 1,
                    data: copiedData
                )
                activeSelfRange = Int(selfRangeIndex)
            } else if other.first &+ otherRangeOffset < ranges[activeSelfRange].first {
                insertBetween(
                    &lastSelfRangeIndex,
                    &selfRangeIndex,
                    first: other.first &+ otherRangeOffset,
                    last: ranges[activeSelfRange].first &- 1,
                    data: convert(other.data, &spareStorage)
                )

                activeSelfRange = Int(selfRangeIndex)
                assert(
                    otherRangeOffset < ranges[activeSelfRange].first &- other.first,
                    "The offset must move forward or we could get stuck on this operation."
                )
                otherRangeOffset = ranges[activeSelfRange].first &- other.first
            }

            // Here, we know both ranges start at the same point, we need to create the part that intersect
            // and merge the data.

            if ranges[activeSelfRange].last == other.last {
                // If they finish together, things are really easy: we just add B to A.
                merge(&ranges[activeSelfRange].data, other.data, &spareStorage)

                lastSelfRangeIndex = selfRangeIndex
                selfRangeIndex = ranges[activeSelfRange].nextRangeIndex
                reachedSelfEnd = selfRangeIndex == 0

                advanceOther()
                otherRangeOffset = 0
                continue
            }

            if ranges[activeSelfRange].last > other.last {
                // If A is bigger than B, we add a merged version and move A to the right.

                let combinedPartStart = ranges[activeSelfRange].first
                ranges[activeSelfRange].first = other.last &+ 1

                var combinedData = ranges[activeSelfRange].data.copy(reusing: &spareStorage)
                merge(&combinedData, other.data, &spareStorage)
                insertBetween(&lastSelfRangeIndex, &selfRangeIndex, first: combinedPartStart, last: other.last, data: combinedData)

                advanceOther()
                otherRangeOffset = 0
                continue
            }

            // If we reached here, B ends after A. We merge the intersection and move on.
            assert(other.last > ranges[activeSelfRange].last)
            merge(&ranges[activeSelfRange].data, other.data, &spareStorage)

            otherRangeOffset = ranges[activeSelfRange].last &- other.first &+ 1
            lastSelfRangeIndex = selfRangeIndex
            selfRangeIndex = ranges[activeSelfRange].nextRangeIndex
            reachedSelfEnd = selfRangeIndex == 0
        } while !reachedSelfEnd && !reachedOtherEnd

        while !reachedOtherEnd {
            lastSelfRangeIndex = appendRange(
                after: lastSelfRangeIndex,
                first: other.first &+ otherRangeOffset,
                last: other.last,
                data: convert(other.data, &spareStorage),
                reusing: &spareStorage
            )
            otherRangeOffset = 0
            advanceOther()
        }
    }

    private mutating func insertBetween(
        _ leftRangeIndex: inout UInt32,
        _ rightRangeIndex: inout UInt32,
        first: UInt8,
        last: UInt8,
        data: consuming Data
    ) {
        assert(ranges[Int(rightRangeIndex)].first > last)

        if rightRangeIndex == 0 {
            // This is a special case. We always keep the first range as the first element in the vector.
            let movedRangeIndex = UInt32(ranges.count)
            ranges.append(Range.make(data: data, nextRangeIndex: movedRangeIndex, first: first, last: last))
            ranges.swapAt(0, Int(movedRangeIndex))
            leftRangeIndex = 0
            rightRangeIndex = movedRangeIndex
            return
        }

        assert(ranges[Int(leftRangeIndex)].nextRangeIndex == rightRangeIndex)
        assert(ranges[Int(leftRangeIndex)].last < first)

        let newRangeIndex = UInt32(ranges.count)
        ranges.append(Range.make(data: data, nextRangeIndex: rightRangeIndex, first: first, last: last))
        ranges[Int(leftRangeIndex)].nextRangeIndex = newRangeIndex
        leftRangeIndex = newRangeIndex
    }
}
