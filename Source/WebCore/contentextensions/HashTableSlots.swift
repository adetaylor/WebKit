// Copyright (C) 2015-2023 Apple Inc. All rights reserved.
// Copyright (C) 2005-2024 Apple Inc. All rights reserved.
// Copyright (C) 2010 Patrick Gansterer <paroga@paroga.com>
// Copyright (C) 2008 David Levin <levin@chromium.org>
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

/// The slots of a WTF::HashMap whose keys hash and compare with functions of their own.
///
/// The keys and values stay with the caller, in arrays indexed by entry: a slot holds the index of its entry.
/// `forEachEntryInIterationOrder` visits the entries in the order the HashMap iterates them. This has the operations
/// the maps it models use: lookup with insertion, and iteration.
struct HashTableSlots: ~Copyable {
    private static var emptySlot: UInt32 { .max }

    private var slots = UInt32Vector()
    private var hashes = UInt32Vector()

    var count: Int {
        hashes.count
    }

    /// Returns the entry whose key `isEqualToEntry` matches, or else adds an entry with index `count` for the key.
    mutating func findOrInsert(hash: UInt32, isEqualToEntry: (Int) -> Bool) -> (entry: Int, isNewEntry: Bool) {
        if slots.count == 0 {
            rehash(tableSize: HashTableCapacity.minimumTableSize)
        }
        let mask = slots.count - 1
        var index = Int(hash) & mask
        do {
            let slots = slots.span
            var probeCount = 0
            while slots[index] != Self.emptySlot {
                let entry = Int(slots[index])
                if isEqualToEntry(entry) {
                    return (entry, false)
                }
                index = HashTableHashing.nextProbeIndex(index, probeCount: &probeCount, mask: mask)
            }
        }

        let entry = hashes.count
        slots[index] = UInt32(entry)
        hashes.append(hash)
        if HashTableCapacity.shouldExpand(keyCount: count, tableSize: slots.count) {
            rehash(tableSize: HashTableCapacity.expandedTableSize(keyCount: count, tableSize: slots.count))
        }
        return (entry, true)
    }

    func forEachEntryInIterationOrder(_ body: (Int) -> Void) {
        let slots = slots.span
        for index in slots.indices where slots[index] != Self.emptySlot {
            body(Int(slots[index]))
        }
    }

    private mutating func rehash(tableSize: Int) {
        var oldSlots = UInt32Vector(repeating: Self.emptySlot, count: tableSize)
        swap(&oldSlots, &slots)
        let mask = tableSize - 1
        let hashes = hashes.span
        let old = oldSlots.span
        var newSlots = slots.mutableSpan
        for oldIndex in old.indices where old[oldIndex] != Self.emptySlot {
            let entry = old[oldIndex]
            var index = Int(hashes[Int(entry)]) & mask
            var probeCount = 0
            while newSlots[index] != Self.emptySlot {
                index = HashTableHashing.nextProbeIndex(index, probeCount: &probeCount, mask: mask)
            }
            newSlots[index] = entry
        }
    }
}

/// The sizes of a WTF::HashTable: its minimum, when it expands, what it expands into, and its best size for a count.
enum HashTableCapacity {
    static var minimumTableSize: Int { 8 }

    static func shouldExpand(keyCount: Int, tableSize: Int) -> Bool {
        if tableSize <= 1024 {
            return keyCount * 4 >= tableSize * 3
        }
        return keyCount * 2 >= tableSize
    }

    /// The size a table that should expand rehashes into: its own size when its keys fill under a third of it, the
    /// rest of its load being deleted slots, or else double it.
    static func expandedTableSize(keyCount: Int, tableSize: Int) -> Int {
        keyCount * 6 < tableSize * 2 ? tableSize : tableSize * 2
    }

    /// HashTable::computeBestTableSize.
    static func bestTableSize(keyCount: Int) -> Int {
        var bestSize = keyCount <= 1 ? 1 : 1 << (Int.bitWidth - (keyCount - 1).leadingZeroBitCount)
        if shouldExpand(keyCount: keyCount, tableSize: bestSize) {
            bestSize *= 2
        }
        let maximumLoadRatio = bestSize <= 1024 ? 3.0 / 4.0 : 1.0 / 2.0
        if isAboveThreshold(keyCount: keyCount, tableSize: bestSize, maximumLoadRatio: maximumLoadRatio) {
            bestSize *= 2
        }
        return Swift.max(bestSize, minimumTableSize)
    }

    /// Whether `keyCount` is past halfway from the average load ratio to `maximumLoadRatio` of `tableSize`.
    private static func isAboveThreshold(keyCount: Int, tableSize: Int, maximumLoadRatio: Double) -> Bool {
        let minimumLoadRatio = 1.0 / 6.0
        let average = (minimumLoadRatio + maximumLoadRatio) / 2
        let halfWay = (average + maximumLoadRatio) / 2
        return Double(keyCount) >= Double(tableSize) * halfWay
    }
}

/// The WTF hash functions whose values decide the order of the compiler's hash tables.
enum HashTableHashing {
    /// Advances a WTF triangular probe of a power-of-two table: `index = (index + ++probeCount) & mask`.
    ///
    /// Neither sum can wrap: every table keeps an empty slot, and a triangular probe of a power-of-two table reaches
    /// every slot within the table's size, so `probeCount` and `index` both stay below that size.
    @inline(always)
    static func nextProbeIndex(_ index: Int, probeCount: inout Int, mask: Int) -> Int {
        probeCount &+= 1
        return (index &+ probeCount) & mask
    }

    /// WTF::intHash(uint64_t); intHash(uint32_t) widens its key to 64 bits first.
    static func intHash(_ key: UInt64) -> UInt32 {
        let product = (key ^ 0x2d35_8dcc_aa6c_78a5).multipliedFullWidth(by: key ^ 0x8bb8_4b93_962e_acc9)
        return UInt32(truncatingIfNeeded: product.low ^ product.high)
    }

    /// WTF::SuperFastHash::computeHash over the `char16_t`s that hold `values`, four little-endian halves each.
    static func superFastHash(_ values: some Sequence<UInt64>) -> UInt32 {
        var hash = superFastHashSeed
        for value in values {
            hash = superFastHashStep(hash, value)
        }
        return superFastHashEnd(hash)
    }

    /// `superFastHash(_:)` over the values of a span.
    static func superFastHash(_ values: Span<UInt64>) -> UInt32 {
        var hash = superFastHashSeed
        for index in values.indices {
            hash = superFastHashStep(hash, values[index])
        }
        return superFastHashEnd(hash)
    }

    static var superFastHashSeed: UInt32 { 0x9E37_79B9 }

    private static func superFastHashStep(_ start: UInt32, _ value: UInt64) -> UInt32 {
        let hash = superFastHashStep(start, pair: UInt32(truncatingIfNeeded: value))
        return superFastHashStep(hash, pair: UInt32(truncatingIfNeeded: value >> 32))
    }

    /// One SuperFastHash step over two `char16_t`s, the first in the low half of `pair`.
    @inline(always)
    static func superFastHashStep(_ start: UInt32, pair: UInt32) -> UInt32 {
        var hash = start
        hash &+= pair & 0xFFFF
        hash = (hash << 16) ^ (((pair >> 16) << 11) ^ hash)
        hash &+= hash >> 11
        return hash
    }

    /// SuperFastHash's avalanche, which never gives 0.
    static func superFastHashEnd(_ start: UInt32) -> UInt32 {
        var hash = start
        hash ^= hash << 3
        hash &+= hash >> 5
        hash ^= hash << 2
        hash &+= hash >> 15
        hash ^= hash << 10
        return hash == 0 ? 0x80_0000 : hash
    }
}

/// WTF::Hasher: SuperFastHash over the `char16_t` pairs of each value added, as `add(Hasher&, ...)` adds them.
struct SuperFastHasher {
    private var state = HashTableHashing.superFastHashSeed

    mutating func add(_ value: UInt32) {
        state = HashTableHashing.superFastHashStep(state, pair: value)
    }

    mutating func add(_ value: Bool) {
        add(value ? 1 : 0)
    }

    /// Adds a string's UTF-16 code units two at a time, the first in the high half, then any last one alone.
    mutating func add(codeUnits: some Sequence<UInt16>) {
        var pending: UInt16?
        for codeUnit in codeUnits {
            if let first = pending.take() {
                add(UInt32(first) << 16 | UInt32(codeUnit))
            } else {
                pending = codeUnit
            }
        }
        if let last = pending {
            add(UInt32(last))
        }
    }

    var hash: UInt32 {
        HashTableHashing.superFastHashEnd(state)
    }
}
