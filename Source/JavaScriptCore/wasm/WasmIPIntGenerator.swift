// Copyright (C) 2019-2026 Apple Inc. All rights reserved.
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
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if _pointerBitWidth(_64)

internal import JSCSwiftBoundary

// WebAssembly in-place interpreter metadata generator
//
// docs by Daniel Liu <daniel_liu4@apple.com / danlliu@umich.edu>; 2023 intern project
//
// 1. Why Metadata?
// ----------------
//
// WebAssembly's bytecode format isn't always the easiest to interpret by itself: jumps would require parsing
// through many bytes to find their target, constants are stored in LEB128, and a myriad of other reasons.
// For IPInt, we design metadata to act as "supporting information" for the interpreter, allowing it to quickly
// find important values such as constants, indices, and branch targets.
//
// FIXME: We should consider not aligning on Apple ARM64 cores since they don't typically have a penatly for unaligned loads/stores.
//
// 2. Metadata Structure
// ---------------------
//
// Metadata is kept in a vector of UInt8 (bytes). We handle metadata in "metadata entries", which are groups of
// 8 metadata bytes. We keep metadata aligned to 8B to improve access times. Sometimes, this results in higher
// memory overhead; however, these cases are relatively sparse. Each instruction pushes a certain number of
// entries to the metadata vector.
//
// 3. Metadata for Instructions
// ----------------------------
//
// block (0x02):            1 entry; 8B PC of next instruction
// loop (0x03):             1 entry; 8B PC of next instruction
// if (0x04):               2 entries; 4B new PC, 4B new MC for `else`, 8B new PC for `if`
// else (0x05):             1 entry; 4B new PC, 4B new MC for `end`
// end (0x0b):              If exiting the function: ceil((# return values + 2) / 8) entries; 2B for total entry size, 1B / value returned
// br (0x0c):               2 entries; 4B new PC, 4B new MC, 2B number of values to pop, 2B arity, 4B PC after br
// br_if (0x0d):            2 entries; same as br
// br_table (0x0e):         1 + 2n entries for n branches: 8B number of targets; n br metadata entries
// local.get (0x20):        1 entry; 4B index of local, 4B size of instruction
// local.set (0x21):        1 entry; 4B index of local, 4B size of instruction
// local.tee (0x22):        2 entries because of how WasmFunctionParser works
// global.get (0x23):       1 entry; 4B index of global, 4B size of instruction
// global.set (0x24):       1 entry; 4B index of global, 4B size of instruction
// table.get (0x23):        1 entry; 4B index of table, 4B size of instruction
// table.set (0x24):        1 entry; 4B index of table, 4B size of instruction
// mem load (0x28 - 0x35):  1 entry; 4B memarg, 4B size of instruction
// mem store (0x28 - 0x35): 1 entry; 4B memarg, 4B size of instruction
// i32.const (0x41):        1 entry; 4B value, 4B size of instruction
// i64.const (0x42):        2 entries; 8B value, 8B size of instruction
//
// i32, i64, f32, and f64 operations (besides the ones shown above) do not require metadata

// MARK: - C++ Entry Points

/// Parses, validates, and compiles a WebAssembly function body directly into IPInt metadata,
/// committing the result once via `sink`.
///
/// The C++ caller (`parseAndCompileMetadata`) owns `bytes` and keeps it alive and immutable
/// for the duration of this synchronous call; `UInt8` has all valid bit patterns. `sink` is a
/// stack-local, noncopyable `WasmFunctionSinkState` passed exclusively `inout`.
// FIXME: (rdar://186723514) Receive bytes as a Span once Swift can take a std::span safely.
@_expose(Cxx)
internal func wasmParseAndCompileIPInt(
    _ bytes: JSC.Wasm.WasmFunctionByteSpan,
    _ contextInfo: JSC.Wasm.WasmFunctionContextInfo,
    _ argumentAndResultsStackSize: Int32,
    _ functionStartByteOffset: UInt32,
    _ gprArgCount: UInt8,
    _ fprArgCount: UInt8,
    _ sink: inout JSC.Wasm.WasmFunctionSinkFacade
) -> Bool {
    // Safety: parseAndCompileMetadata holds the immutable bytecode span alive for this call; UInt8 has all valid bit patterns.
    let span = unsafe Span<UInt8>(_unsafeCxxSpan: bytes)
    var consumer = WasmIPIntConsumer(
        argumentAndResultsStackSize: argumentAndResultsStackSize,
        functionStartByteOffset: functionStartByteOffset,
        gprArgCount: UInt32(gprArgCount),
        fprArgCount: UInt32(fprArgCount),
        sourceCount: span.count,
        debugMode: false
    )
    return WasmFunctionParser.run(source: span, contextInfo: contextInfo, consumer: &consumer, sink: &sink)
}

/// Parses and validates a WebAssembly function body to collect debugger instruction-start,
/// control-flow edge, and local-type metadata, committing the result once via `sink`.
///
/// The C++ caller (`parseForDebugInfo`) owns `bytes` and keeps it alive and immutable for
/// the duration of this synchronous call; `UInt8` has all valid bit patterns. `sink` is a
/// stack-local, noncopyable `WasmFunctionSinkState` passed exclusively `inout`.
// FIXME: (rdar://186723514) Receive bytes as a Span once Swift can take a std::span safely.
@_expose(Cxx)
internal func wasmParseForDebugInfo(
    _ bytes: JSC.Wasm.WasmFunctionByteSpan,
    _ contextInfo: JSC.Wasm.WasmFunctionContextInfo,
    _ argumentAndResultsStackSize: Int32,
    _ functionStartByteOffset: UInt32,
    _ gprArgCount: UInt8,
    _ fprArgCount: UInt8,
    _ sink: inout JSC.Wasm.WasmFunctionSinkFacade
) -> Bool {
    // Safety: parseForDebugInfo holds the immutable bytecode span alive for this call; UInt8 has all valid bit patterns.
    let span = unsafe Span<UInt8>(_unsafeCxxSpan: bytes)
    var consumer = WasmIPIntConsumer(
        argumentAndResultsStackSize: argumentAndResultsStackSize,
        functionStartByteOffset: functionStartByteOffset,
        gprArgCount: UInt32(gprArgCount),
        fprArgCount: UInt32(fprArgCount),
        sourceCount: span.count,
        debugMode: true
    )
    return WasmFunctionParser.run(source: span, contextInfo: contextInfo, consumer: &consumer, sink: &sink)
}

// MARK: - Supporting Types

private struct IPIntLocation {
    var pc: UInt32
    var mc: UInt32
}

private struct IPIntTryTableTarget {
    var catchOpcode: UInt8
    var tag: UInt32
    var controlIndex: UInt32
}

private struct AwaitingLocationNode {
    var location: IPIntLocation
    var next: Int32
}

private struct IPIntControlBlock {
    var signature: WasmBlockSignature
    var blockType: WasmBlockKind
    var pendingOffset: UInt32 = UInt32.max

    var index: UInt32 = 0
    var pc: UInt32 = 0
    var mc: UInt32 = 0
    var pcEnd: UInt32 = 0

    var stackSize: UInt32
    var tryDepth: UInt32 = 0

    var catchesHead: Int32 = -1
    var catchesTail: Int32 = -1
    var tryTableStart: Int32 = 0
    var tryTableCount: Int32 = 0

    @inline(always)
    init(signature: WasmBlockSignature, stackSize: UInt32, blockType: WasmBlockKind) {
        self.signature = signature
        self.blockType = blockType
        self.stackSize = stackSize
    }

    private init(zeroPlaceholder: ()) {
        self.signature = .zeroPlaceholder
        self.blockType = .if
        self.pendingOffset = 0
        self.index = 0
        self.pc = 0
        self.mc = 0
        self.pcEnd = 0
        self.stackSize = 0
        self.tryDepth = 0
        self.catchesHead = 0
        self.catchesTail = 0
        self.tryTableStart = 0
        self.tryTableCount = 0
    }

    static let zeroPlaceholder = IPIntControlBlock(zeroPlaceholder: ())

    @inline(always)
    var hasPendingOffset: Bool { pendingOffset != UInt32.max }

    @inline(always)
    var branchTargetArity: UInt32 {
        blockType == .loop ? signature.argumentCount : signature.returnCount
    }

    @inline(always)
    var isIf: Bool { blockType == .if }
    @inline(always)
    var isElse: Bool { blockType == .else }
    @inline(always)
    var isTry: Bool { blockType == .try }
    @inline(always)
    var isTryTable: Bool { blockType == .tryTable }
    @inline(always)
    var isAnyCatch: Bool { blockType == .catch || blockType == .catchAll }
    @inline(always)
    var isTopLevel: Bool { blockType == .topLevel }
    @inline(always)
    var isLoop: Bool { blockType == .loop }
    @inline(always)
    var isBlock: Bool { blockType == .block }
}

private struct ControlStructureAwaitingCoalescing {
    var awaitingEntryHead: Int32 = -1
    var awaitingEntryTail: Int32 = -1
    var awaitingBranchHead: Int32 = -1
    var awaitingBranchTail: Int32 = -1

    var entryTarget = IPIntLocation(pc: 0, mc: 0)
    var exitTarget = IPIntLocation(pc: 0, mc: 0)

    var startPC: UInt32 = 0
    var isLoop = false
    var entryResolved = false
    var exitResolved = false
}

private struct QueuedCoalesceRequest {
    var index: Int32
    var isEntry: Bool
}

// MARK: - Inline Small Buffers

// Metadata byte buffer with 64-byte inline storage; byte counts are bounded by maxFunctionSize,
// so index additions (`&+`) within capacity checks cannot overflow Int.
private struct MetadataByteBuffer: ~Copyable {
    private var inline: InlineArray<64, UInt8>
    private var spill: UniqueArray<UInt8>
    private(set) var count: Int
    private var usingSpill: Bool
    private let sourceCountHint: Int

    @inline(always)
    init(sourceCountHint: Int) {
        self.inline = InlineArray(repeating: 0)
        self.spill = UniqueArray()
        self.count = 0
        self.usingSpill = false
        self.sourceCountHint = sourceCountHint
    }

    @inline(never)
    private mutating func spillToHeap(minCapacity: Int) {
        let hintCap = sourceCountHint &>> 1
        var cap = hintCap > 256 ? hintCap : 256
        if cap < minCapacity {
            cap = minCapacity
        }
        var buf = UniqueArray<UInt8>(repeating: 0, count: cap)
        var dst = buf.mutableSpan
        let n = count
        var i = 0
        while i < n {
            dst[i] = inline[i]
            // Loop invariant: i < n <= 64.
            i &+= 1
        }
        spill = consume buf
        usingSpill = true
    }

    @inline(never)
    private mutating func growSpill(minCapacity: Int) {
        // spill.count is bounded by maxFunctionSize metadata; clamp to minCapacity if doubled < minCapacity.
        var newCap = spill.count &* 2
        if newCap < minCapacity {
            newCap = minCapacity
        }
        var buf = UniqueArray<UInt8>(repeating: 0, count: newCap)
        do {
            var dst = buf.mutableSpan
            let src = spill.span
            let n = count
            var i = 0
            while i < n {
                dst[i] = src[i]
                // Loop invariant: i < n <= spill.count.
                i &+= 1
            }
        }
        spill = consume buf
    }

    @inline(always)
    mutating func appendUInt8(_ value: UInt8) {
        let c = count
        // Metadata size is bounded by maxFunctionSize, well below Int.max.
        let next = c &+ 1
        if !usingSpill {
            if next <= 64 {
                inline[c] = value
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        spill[c] = value
        count = next
    }

    @inline(always)
    mutating func appendUInt16LE(_ value: UInt16) {
        let c = count
        // Metadata size is bounded by maxFunctionSize; next <= capacity guarantees c + 1 is in bounds.
        let next = c &+ 2
        let b0 = UInt8(truncatingIfNeeded: value)
        let b1 = UInt8(truncatingIfNeeded: value &>> 8)
        if !usingSpill {
            if next <= 64 {
                inline[c] = b0
                inline[c &+ 1] = b1
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        var s = spill.mutableSpan
        s[c] = b0
        s[c &+ 1] = b1
        count = next
    }

    @inline(always)
    mutating func appendUInt32LE(_ value: UInt32) {
        let c = count
        // Metadata size is bounded by maxFunctionSize; next <= capacity guarantees c + 1..3 are in bounds.
        let next = c &+ 4
        let b0 = UInt8(truncatingIfNeeded: value)
        let b1 = UInt8(truncatingIfNeeded: value &>> 8)
        let b2 = UInt8(truncatingIfNeeded: value &>> 16)
        let b3 = UInt8(truncatingIfNeeded: value &>> 24)
        if !usingSpill {
            if next <= 64 {
                inline[c] = b0
                inline[c &+ 1] = b1
                inline[c &+ 2] = b2
                inline[c &+ 3] = b3
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        var s = spill.mutableSpan
        s[c] = b0
        s[c &+ 1] = b1
        s[c &+ 2] = b2
        s[c &+ 3] = b3
        count = next
    }

    @inline(always)
    mutating func appendUInt64LE(_ value: UInt64) {
        let c = count
        // Metadata size is bounded by maxFunctionSize; next <= capacity guarantees c + 1..7 are in bounds.
        let next = c &+ 8
        if !usingSpill {
            if next <= 64 {
                inline[c] = UInt8(truncatingIfNeeded: value)
                inline[c &+ 1] = UInt8(truncatingIfNeeded: value &>> 8)
                inline[c &+ 2] = UInt8(truncatingIfNeeded: value &>> 16)
                inline[c &+ 3] = UInt8(truncatingIfNeeded: value &>> 24)
                inline[c &+ 4] = UInt8(truncatingIfNeeded: value &>> 32)
                inline[c &+ 5] = UInt8(truncatingIfNeeded: value &>> 40)
                inline[c &+ 6] = UInt8(truncatingIfNeeded: value &>> 48)
                inline[c &+ 7] = UInt8(truncatingIfNeeded: value &>> 56)
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        var s = spill.mutableSpan
        s[c] = UInt8(truncatingIfNeeded: value)
        s[c &+ 1] = UInt8(truncatingIfNeeded: value &>> 8)
        s[c &+ 2] = UInt8(truncatingIfNeeded: value &>> 16)
        s[c &+ 3] = UInt8(truncatingIfNeeded: value &>> 24)
        s[c &+ 4] = UInt8(truncatingIfNeeded: value &>> 32)
        s[c &+ 5] = UInt8(truncatingIfNeeded: value &>> 40)
        s[c &+ 6] = UInt8(truncatingIfNeeded: value &>> 48)
        s[c &+ 7] = UInt8(truncatingIfNeeded: value &>> 56)
        count = next
    }

    @inline(always)
    mutating func appendBranchTargetMetadata(placeholder: UInt32, toPop: UInt16, toKeep: UInt16) {
        let c = count
        // Metadata size is bounded by maxFunctionSize; next <= capacity guarantees c + 1..11 are in bounds.
        let next = c &+ 12
        let p0 = UInt8(truncatingIfNeeded: placeholder)
        let p1 = UInt8(truncatingIfNeeded: placeholder &>> 8)
        let p2 = UInt8(truncatingIfNeeded: placeholder &>> 16)
        let p3 = UInt8(truncatingIfNeeded: placeholder &>> 24)
        let pop0 = UInt8(truncatingIfNeeded: toPop)
        let pop1 = UInt8(truncatingIfNeeded: toPop &>> 8)
        let keep0 = UInt8(truncatingIfNeeded: toKeep)
        let keep1 = UInt8(truncatingIfNeeded: toKeep &>> 8)
        if !usingSpill {
            if next <= 64 {
                inline[c] = p0
                inline[c &+ 1] = p1
                inline[c &+ 2] = p2
                inline[c &+ 3] = p3
                inline[c &+ 4] = p0
                inline[c &+ 5] = p1
                inline[c &+ 6] = p2
                inline[c &+ 7] = p3
                inline[c &+ 8] = pop0
                inline[c &+ 9] = pop1
                inline[c &+ 10] = keep0
                inline[c &+ 11] = keep1
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        var s = spill.mutableSpan
        s[c] = p0
        s[c &+ 1] = p1
        s[c &+ 2] = p2
        s[c &+ 3] = p3
        s[c &+ 4] = p0
        s[c &+ 5] = p1
        s[c &+ 6] = p2
        s[c &+ 7] = p3
        s[c &+ 8] = pop0
        s[c &+ 9] = pop1
        s[c &+ 10] = keep0
        s[c &+ 11] = keep1
        count = next
    }

    @inline(always)
    mutating func appendBlankBytes(_ n: Int) {
        let c = count
        // n is a small metadata struct size (<= 16); c + n cannot overflow Int.
        let next = c &+ n
        if !usingSpill {
            if next <= 64 {
                count = next
                return
            }
            spillToHeap(minCapacity: next)
        }
        if next > spill.count {
            growSpill(minCapacity: next)
        }
        count = next
    }

    @inline(always)
    mutating func writeUInt32LE(_ value: UInt32, at offset: Int) {
        let b0 = UInt8(truncatingIfNeeded: value)
        let b1 = UInt8(truncatingIfNeeded: value &>> 8)
        let b2 = UInt8(truncatingIfNeeded: value &>> 16)
        let b3 = UInt8(truncatingIfNeeded: value &>> 24)
        // Callers reserve 4+ bytes at offset, so offset + 1..3 are in bounds and cannot overflow Int.
        if !usingSpill {
            inline[offset] = b0
            inline[offset &+ 1] = b1
            inline[offset &+ 2] = b2
            inline[offset &+ 3] = b3
        } else {
            var s = spill.mutableSpan
            s[offset] = b0
            s[offset &+ 1] = b1
            s[offset &+ 2] = b2
            s[offset &+ 3] = b3
        }
    }

    @inline(always)
    mutating func writeBlockMetadata(deltaPC: UInt32, deltaMC: UInt32, at offset: Int) {
        let a0 = UInt8(truncatingIfNeeded: deltaPC)
        let a1 = UInt8(truncatingIfNeeded: deltaPC &>> 8)
        let a2 = UInt8(truncatingIfNeeded: deltaPC &>> 16)
        let a3 = UInt8(truncatingIfNeeded: deltaPC &>> 24)
        let b0 = UInt8(truncatingIfNeeded: deltaMC)
        let b1 = UInt8(truncatingIfNeeded: deltaMC &>> 8)
        let b2 = UInt8(truncatingIfNeeded: deltaMC &>> 16)
        let b3 = UInt8(truncatingIfNeeded: deltaMC &>> 24)
        // Callers reserve 8 bytes at offset, so offset + 1..7 are in bounds and cannot overflow Int.
        if !usingSpill {
            inline[offset] = a0
            inline[offset &+ 1] = a1
            inline[offset &+ 2] = a2
            inline[offset &+ 3] = a3
            inline[offset &+ 4] = b0
            inline[offset &+ 5] = b1
            inline[offset &+ 6] = b2
            inline[offset &+ 7] = b3
        } else {
            var s = spill.mutableSpan
            s[offset] = a0
            s[offset &+ 1] = a1
            s[offset &+ 2] = a2
            s[offset &+ 3] = a3
            s[offset &+ 4] = b0
            s[offset &+ 5] = b1
            s[offset &+ 6] = b2
            s[offset &+ 7] = b3
        }
    }

    @inline(always)
    mutating func withSpan<R>(_ body: (Span<UInt8>) -> R) -> R {
        if usingSpill {
            return body(spill.span.extracting(first: count))
        }
        return body(inline.span.extracting(first: count))
    }
}

// Local-init byte buffer with 16-byte inline storage; counts are bounded by maxFunctionLocals,
// so index additions (`&+`) within capacity checks cannot overflow Int.
private struct LocalInitByteBuffer: ~Copyable {
    private var inline: InlineArray<16, UInt8>
    private var spill: UniqueArray<UInt8>
    private(set) var count: Int
    private var usingSpill: Bool

    @inline(always)
    init() {
        self.inline = InlineArray(repeating: 0)
        self.spill = UniqueArray()
        self.count = 0
        self.usingSpill = false
    }

    @inline(always)
    var isEmpty: Bool { count == 0 }

    @inline(never)
    private mutating func spillToHeap(minCapacity: Int) {
        let cap = minCapacity > 32 ? minCapacity : 32
        spill.reserveCapacity(atLeast: cap)
        let n = count
        var i = 0
        while i < n {
            spill.append(inline[i])
            // Loop invariant: i < n <= 16.
            i &+= 1
        }
        usingSpill = true
    }

    @inline(never)
    private mutating func appendSpill(repeating value: UInt8, count addCount: Int) {
        // Local count is bounded by maxFunctionLocals, well below Int.max.
        let next = count &+ addCount
        if !usingSpill {
            spillToHeap(minCapacity: next)
        } else {
            spill.reserveCapacity(atLeast: next)
        }
        var i = 0
        while i < addCount {
            spill.append(value)
            // Loop invariant: i < addCount <= maxFunctionLocals.
            i &+= 1
        }
        count = next
    }

    @inline(always)
    mutating func append(_ value: UInt8) {
        let c = count
        // Local count is bounded by maxFunctionLocals, well below Int.max.
        let next = c &+ 1
        if !usingSpill && next <= 16 {
            inline[c] = value
            count = next
            return
        }
        appendSpill(repeating: value, count: 1)
    }

    @inline(always)
    mutating func append(repeating value: UInt8, count addCount: Int) {
        let c = count
        // Local count is bounded by maxFunctionLocals, well below Int.max.
        let next = c &+ addCount
        if !usingSpill && next <= 16 {
            var i = c
            while i < next {
                inline[i] = value
                // Loop invariant: i < next <= 16.
                i &+= 1
            }
            count = next
            return
        }
        appendSpill(repeating: value, count: addCount)
    }

    @inline(always)
    mutating func withSpan<R>(_ body: (Span<UInt8>) -> R) -> R {
        if usingSpill {
            return body(spill.span.extracting(first: count))
        }
        return body(inline.span.extracting(first: count))
    }
}

extension UniqueArray where Element: ~Copyable {
    @inline(always)
    mutating func reserveCapacity(atLeast minCapacity: Int) {
        if minCapacity > capacity {
            // If capacity >= Int.max / 2, doubled wraps negative and minCapacity > doubled selects minCapacity.
            let doubled = capacity &* 2
            reserveCapacity(minCapacity > doubled ? minCapacity : doubled)
        }
    }
}

private struct InlineControlBlockStack: ~Copyable {
    private var inline: InlineArray<2, IPIntControlBlock>
    private var spill: UniqueArray<IPIntControlBlock>
    var count: Int

    @inline(always)
    init() {
        self.inline = InlineArray(repeating: .zeroPlaceholder)
        self.spill = UniqueArray()
        self.count = 0
    }

    @inline(never)
    private mutating func appendSpill(_ value: IPIntControlBlock) {
        spill.append(value)
    }

    @inline(never)
    private mutating func removeLastSpill() -> IPIntControlBlock {
        spill.removeLast()
    }

    @inline(always)
    mutating func append(_ value: IPIntControlBlock) {
        let index = count
        if index < 2 {
            inline[index] = value
        } else {
            appendSpill(value)
        }
        // Control nesting depth is bounded by function size, well below Int.max.
        count = index &+ 1
    }

    @inline(always)
    mutating func removeLast() -> IPIntControlBlock {
        // Callers only pop non-empty control stack (count >= 1).
        let newCount = count &- 1
        count = newCount
        if newCount < 2 {
            return inline[newCount]
        }
        return removeLastSpill()
    }

    @inline(always)
    mutating func readAt(_ index: Int) -> IPIntControlBlock {
        // index >= 2 in the spill branch, so subtraction cannot underflow.
        index < 2 ? inline[index] : spill[index &- 2]
    }

    @inline(always)
    mutating func withBlock<R>(at index: Int, _ body: (inout IPIntControlBlock) -> R) -> R {
        if index < 2 {
            return body(&inline[index])
        }
        // index >= 2 in the spill branch, so subtraction cannot underflow.
        return body(&spill[index &- 2])
    }
}

// MARK: - WasmIPIntConsumer

/// Single-pass WebAssembly in-place interpreter metadata generator.
struct WasmIPIntConsumer: WasmFunctionConsumer, ~Copyable {
    // Pinned by static_assert in WasmIPIntGenerator.cpp.
    private static let numTrackedHotLocals = 6
    private static let noHotLocal: UInt32 = UInt32.max
    private static let minimumHotLocalScore: Int32 = 4
    private static let stackAlignmentBytes: UInt32 = 16
    private static let callerFrameAndPCSize: UInt32 = 16
    private static let callerHeaderIncludingThisSizeInBytes: UInt32 = 32
    private static let blockMetadataSize: UInt32 = 8
    private static let catchMetadataSize: UInt32 = 4
    private static let placeholderDelta: Int32 = 0xbeef
    private static let placeholderUnsignedDelta: UInt32 = 0xbeef

    private enum HandlerTypeCode {
        static let `catch`: UInt8 = 0
        static let catchAll: UInt8 = 1
        static let delegate: UInt8 = 2
        static let tryTableCatchBase: UInt8 = 3
    }

    private var stackSize: UInt32 = 0
    private var maxStackSize: UInt32 = 0
    private var tryDepth: UInt32 = 0
    private var maxTryDepth: UInt32 = 0

    private var metadata: MetadataByteBuffer
    private var bytecodeOffset: UInt32 = 0
    private var bytecodeSize: UInt32 = 0
    private var maxCalleeStackSize: UInt32 = 0
    private var numLocals: UInt32 = 0
    private var numAlignedRethrowSlots: UInt32 = 0

    private var callTargets = UniqueArray<UInt32>()
    private var localInitBytecode = LocalInitByteBuffer()
    private var localScores = UniqueArray<Int32>()
    private var loopDepth: UInt32 = 0

    private var rttFixups = UniqueArray<JSC.Wasm.WasmIPIntRTTFixup>()
    private var osrEntries = UniqueArray<JSC.Wasm.WasmIPIntOSREntry>()
    private var exceptionHandlers = UniqueArray<JSC.Wasm.WasmIPIntExceptionHandler>()

    private var controlBlocks = InlineControlBlockStack()
    private var controlStructuresAwaitingCoalescing = UniqueArray<ControlStructureAwaitingCoalescing>()
    private var coalesceQueue = UniqueArray<QueuedCoalesceRequest>()
    private var awaitingLocationPool = UniqueArray<AwaitingLocationNode>()
    private var catchFixupPool = UniqueArray<AwaitingLocationNode>()
    private var tryTableTargetsPool = UniqueArray<IPIntTryTableTarget>()
    private var coalesceDebt: UInt32 = 0
    private var exitHandlersAwaitingCoalescing = UniqueArray<IPIntLocation>()
    // all jumps that go to the top level and return
    private var jumpLocationsAwaitingEnd = UniqueArray<IPIntLocation>()

    private let argumentAndResultsStackSize: Int32
    private let functionStartByteOffset: UInt32
    private let gprArgCount: UInt32
    private let fprArgCount: UInt32
    private let debugMode: Bool

    private var usesRethrow = false
    private var usesSIMD = false

    private var debugInstructionStarts = UniqueArray<UInt32>()
    private var debugNextInstructionPairs = UniqueArray<UInt64>()
    private var debugLocalTypes = UniqueArray<WasmTypeInfo>()

    init(
        argumentAndResultsStackSize: Int32,
        functionStartByteOffset: UInt32,
        gprArgCount: UInt32,
        fprArgCount: UInt32,
        sourceCount: Int,
        debugMode: Bool
    ) {
        self.argumentAndResultsStackSize = argumentAndResultsStackSize
        self.functionStartByteOffset = functionStartByteOffset
        self.gprArgCount = gprArgCount
        self.fprArgCount = fprArgCount
        self.debugMode = debugMode
        self.metadata = MetadataByteBuffer(sourceCountHint: sourceCount)
    }

    // MARK: - Metadata Byte Writer

    @inline(always)
    private mutating func appendUInt8(_ value: UInt8) {
        metadata.appendUInt8(value)
    }

    @inline(always)
    private mutating func appendUInt16LE(_ value: UInt16) {
        metadata.appendUInt16LE(value)
    }

    @inline(always)
    private mutating func appendUInt32LE(_ value: UInt32) {
        metadata.appendUInt32LE(value)
    }

    @inline(always)
    private mutating func appendInt32LE(_ value: Int32) {
        metadata.appendUInt32LE(UInt32(bitPattern: value))
    }

    @inline(always)
    private mutating func appendUInt64LE(_ value: UInt64) {
        metadata.appendUInt64LE(value)
    }

    @inline(always)
    private mutating func appendBlankBytes(_ count: Int) {
        metadata.appendBlankBytes(count)
    }

    @inline(always)
    private mutating func writeUInt32LE(_ value: UInt32, at offset: Int) {
        metadata.writeUInt32LE(value, at: offset)
    }

    @inline(always)
    private mutating func writeBlockMetadata(deltaPC: Int32, deltaMC: Int32, at offset: Int) {
        metadata.writeBlockMetadata(
            deltaPC: UInt32(bitPattern: deltaPC),
            deltaMC: UInt32(bitPattern: deltaMC),
            at: offset
        )
    }

    @inline(always)
    private mutating func appendRTTPlaceholder(rttHandle: UInt32) {
        let offset = curMC()
        rttFixups.append(JSC.Wasm.WasmIPIntRTTFixup(metadataOffset: offset, rttHandle: rttHandle))
        appendUInt64LE(0)
    }

    @inline(always)
    private mutating func appendInstructionLength(startOffset: Int, endOffset: Int) {
        appendUInt8(Self.instructionLength(startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    private mutating func appendIndexAndLength(_ index: UInt32, startOffset: Int, endOffset: Int) {
        appendUInt32LE(index)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    private mutating func appendMemoryIndexAndLength(_ memoryIndex: UInt8, startOffset: Int, endOffset: Int) {
        appendUInt8(memoryIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    private mutating func appendAtomicMemoryAccess(memoryIndex: UInt8, offset: UInt64, startOffset: Int, endOffset: Int) {
        appendUInt8(memoryIndex)
        appendUInt64LE(offset)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    private mutating func appendBranchTargetMetadata(toPop: UInt16, toKeep: UInt16) {
        metadata.appendBranchTargetMetadata(
            placeholder: Self.placeholderUnsignedDelta,
            toPop: toPop,
            toKeep: toKeep
        )
    }

    @inline(always)
    private mutating func appendCallSignatureMetadata(
        rttHandle: UInt32,
        stackFrameSize: UInt32,
        argumentCount: UInt32,
        returnCount: UInt32
    ) {
        appendRTTPlaceholder(rttHandle: rttHandle)
        appendUInt32LE(stackFrameSize)
        // Guarded by returnCount > argumentCount, so subtraction cannot underflow.
        let extraResults: UInt16 = returnCount > argumentCount ? UInt16(truncatingIfNeeded: returnCount &- argumentCount) : 0
        appendUInt16LE(extraResults)
        appendUInt16LE(UInt16(truncatingIfNeeded: argumentCount))
    }

    // MARK: - Arithmetic, Stack, and Score Helpers

    @inline(always)
    private static func instructionLength(startOffset: Int, endOffset: Int) -> UInt8 {
        // Parser guarantees endOffset >= startOffset within the function body.
        UInt8(truncatingIfNeeded: endOffset &- startOffset)
    }

    @inline(always)
    private static func roundUpToMultipleOf2(_ value: UInt32) -> UInt32 {
        // Local/rethrow slot counts are bounded by Wasm limits, well below UInt32.max.
        (value &+ 1) & ~1
    }

    @inline(always)
    private static func roundUpToMultipleOf16(_ value: UInt32) -> UInt32 {
        // Stack byte counts are bounded by Wasm limits, well below UInt32.max - 15.
        (value &+ 15) & ~15
    }

    @inline(always)
    private func curPC(_ startOffset: Int) -> UInt32 {
        // Parser guarantees startOffset >= bytecodeOffset.
        UInt32(truncatingIfNeeded: startOffset) &- bytecodeOffset
    }

    @inline(always)
    private func nextPC(_ endOffset: Int) -> UInt32 {
        // Parser guarantees endOffset >= bytecodeOffset.
        UInt32(truncatingIfNeeded: endOffset) &- bytecodeOffset
    }

    @inline(always)
    private func curMC() -> UInt32 {
        UInt32(truncatingIfNeeded: metadata.count)
    }

    @inline(always)
    private static func checkedDelta(to: IPIntLocation, from: IPIntLocation) -> (Int32, Int32) {
        // Intentional two's-complement wrap for signed backward deltas (e.g., loops).
        let deltaPC = Int32(bitPattern: to.pc &- from.pc)
        let deltaMC = Int32(bitPattern: to.mc &- from.mc)
        return (deltaPC, deltaMC)
    }

    @inline(always)
    private mutating func changeStackSize(_ delta: Int32) {
        // Intentional two's-complement add for signed stack deltas; validated bytecode keeps stackSize >= 0.
        stackSize = stackSize &+ UInt32(bitPattern: delta)
        if delta > 0 && stackSize > maxStackSize {
            maxStackSize = stackSize
        }
    }

    @inline(always)
    private mutating func addCallTarget(callProfileIndex: UInt32, target: UInt32) {
        let idx = Int(callProfileIndex)
        if idx == callTargets.count {
            callTargets.append(target)
            return
        }
        if idx > callTargets.count {
            callTargets.reserveCapacity(atLeast: idx + 1)
            while callTargets.count < idx {
                callTargets.append(UInt32.max)
            }
            callTargets.append(target)
            return
        }
        callTargets[idx] = target
    }

    // Both a pinned local and a cached one store through to the slot. Pinning still costs
    // a move on a write from a temp, because that temp's register cannot be stolen. A
    // non-pinned local can take the temp's register.
    @inline(always)
    private mutating func adjustLocalScore(_ index: UInt32, delta: Int32) {
        if loopDepth == 0 {
            return
        }
        let idx = Int(index)
        if idx >= localScores.count {
            localScores.reserveCapacity(atLeast: idx + 1)
            while localScores.count <= idx {
                localScores.append(0)
            }
        }
        // Score changes are bounded by function instruction count; wrapping matches C++ int32_t +=.
        localScores[idx] &+= delta
    }

    private func computeHotLocals() -> (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) {
        var result: InlineArray<6, UInt32> = InlineArray(repeating: Self.noHotLocal)

        var index = 0
        while index < localScores.count {
            let count = localScores[index]
            if count < Self.minimumHotLocalScore {
                index += 1
                continue
            }

            // An existing entry with an equal score has a lower index, and >= keeps it ahead, so ties
            // resolve towards the lower index.
            var slot = 0
            while slot < Self.numTrackedHotLocals {
                let existing = result[slot]
                if existing != Self.noHotLocal && localScores[Int(existing)] >= count {
                    slot += 1
                    continue
                }
                var shift = Self.numTrackedHotLocals - 1
                while shift > slot {
                    result[shift] = result[shift - 1]
                    shift -= 1
                }
                result[slot] = UInt32(index)
                break
            }
            index += 1
        }

        return (result[0], result[1], result[2], result[3], result[4], result[5])
    }

    // MARK: - Debug Info Helpers

    @inline(always)
    private mutating func recordNextInstruction(fromPC: UInt32, toPC: UInt32) {
        if debugMode {
            let base = bytecodeOffset + functionStartByteOffset
            let fromOffset = fromPC + base
            let toOffset = toPC + base
            debugNextInstructionPairs.append((UInt64(fromOffset) << 32) | UInt64(toOffset))
        }
    }

    @inline(always)
    private static func isControlFlowInstructionWithExtGC(_ opcode: UInt8, extOpcode: UInt32) -> Bool {
        switch opcode {
        case 0x00...0x0F, 0x18...0x1C, 0x1F, 0xD5, 0xD6:
            return true
        case WasmOpcode.extGC:
            return extOpcode == 0x18 || extOpcode == 0x19
        default:
            return false
        }
    }

    // MARK: - Control Flow Coalescing

    private mutating func coalesceControlFlow(force: Bool, startOffset: Int, endOffset: Int, nextByte: UInt8?) {
        let here: IPIntLocation
        if !force {
            guard let nextOpcode = nextByte else {
                return
            }
            if nextOpcode == WasmOpcode.block || nextOpcode == WasmOpcode.end {
                return
            }
            here = IPIntLocation(pc: nextPC(endOffset), mc: curMC())
        } else {
            here = IPIntLocation(pc: curPC(startOffset), mc: curMC())
        }

        var i = 0
        while i < coalesceQueue.count {
            let entry = coalesceQueue[i]
            if entry.isEntry {
                resolveEntryTarget(index: Int(entry.index), location: here)
            } else {
                resolveExitTarget(index: Int(entry.index), location: here)
            }
            i += 1
        }
        coalesceQueue.removeAll()

        if coalesceDebt == 0 {
            controlStructuresAwaitingCoalescing.removeAll()
            awaitingLocationPool.removeAll()
        }

        var j = 0
        while j < exitHandlersAwaitingCoalescing.count {
            let src = exitHandlersAwaitingCoalescing[j]
            let (deltaPC, deltaMC) = Self.checkedDelta(to: here, from: src)
            writeBlockMetadata(deltaPC: deltaPC, deltaMC: deltaMC, at: Int(src.mc))
            recordNextInstruction(fromPC: src.pc, toPC: here.pc)
            j += 1
        }
        exitHandlersAwaitingCoalescing.removeAll()
    }

    private mutating func resolveEntryTarget(index: Int, location: IPIntLocation) {
        assert(!controlStructuresAwaitingCoalescing[index].entryResolved)
        var entryNode = controlStructuresAwaitingCoalescing[index].awaitingEntryHead
        while entryNode >= 0 {
            let node = awaitingLocationPool[Int(entryNode)]
            let (deltaPC, deltaMC) = Self.checkedDelta(to: location, from: node.location)
            writeBlockMetadata(deltaPC: deltaPC, deltaMC: deltaMC, at: Int(node.location.mc))
            // FIXME: coalescing sequential blocks - should update instead of adding
            recordNextInstruction(fromPC: node.location.pc, toPC: location.pc)
            entryNode = node.next
        }
        if controlStructuresAwaitingCoalescing[index].isLoop {
            var branchNode = controlStructuresAwaitingCoalescing[index].awaitingBranchHead
            while branchNode >= 0 {
                let node = awaitingLocationPool[Int(branchNode)]
                let (deltaPC, deltaMC) = Self.checkedDelta(to: location, from: node.location)
                writeBlockMetadata(deltaPC: deltaPC, deltaMC: deltaMC, at: Int(node.location.mc))
                recordNextInstruction(fromPC: node.location.pc, toPC: location.pc)
                branchNode = node.next
            }
            controlStructuresAwaitingCoalescing[index].awaitingBranchHead = -1
            controlStructuresAwaitingCoalescing[index].awaitingBranchTail = -1
        }
        controlStructuresAwaitingCoalescing[index].awaitingEntryHead = -1
        controlStructuresAwaitingCoalescing[index].awaitingEntryTail = -1
        controlStructuresAwaitingCoalescing[index].entryResolved = true
        controlStructuresAwaitingCoalescing[index].entryTarget = location
    }

    private mutating func resolveExitTarget(index: Int, location: IPIntLocation) {
        assert(!controlStructuresAwaitingCoalescing[index].exitResolved)
        if !controlStructuresAwaitingCoalescing[index].isLoop {
            var branchNode = controlStructuresAwaitingCoalescing[index].awaitingBranchHead
            while branchNode >= 0 {
                let node = awaitingLocationPool[Int(branchNode)]
                let (deltaPC, deltaMC) = Self.checkedDelta(to: location, from: node.location)
                writeBlockMetadata(deltaPC: deltaPC, deltaMC: deltaMC, at: Int(node.location.mc))
                recordNextInstruction(fromPC: node.location.pc, toPC: location.pc)
                branchNode = node.next
            }
            controlStructuresAwaitingCoalescing[index].awaitingBranchHead = -1
            controlStructuresAwaitingCoalescing[index].awaitingBranchTail = -1
        }
        controlStructuresAwaitingCoalescing[index].exitResolved = true
        controlStructuresAwaitingCoalescing[index].exitTarget = location
    }

    @inline(always)
    private mutating func tryToResolveEntryTarget(index: UInt32, location: IPIntLocation) {
        let idx = Int(index)
        let nodeIndex = Int32(truncatingIfNeeded: awaitingLocationPool.count)
        awaitingLocationPool.append(AwaitingLocationNode(location: location, next: -1))
        let tail = controlStructuresAwaitingCoalescing[idx].awaitingEntryTail
        if tail < 0 {
            controlStructuresAwaitingCoalescing[idx].awaitingEntryHead = nodeIndex
        } else {
            awaitingLocationPool[Int(tail)].next = nodeIndex
        }
        controlStructuresAwaitingCoalescing[idx].awaitingEntryTail = nodeIndex
    }

    @inline(always)
    private mutating func tryToResolveBranchTarget(targetControlIndex: Int, location: IPIntLocation) {
        let targetBlock = controlBlocks.readAt(targetControlIndex)
        if targetBlock.isTopLevel {
            jumpLocationsAwaitingEnd.append(location)
            return
        }
        let idx = Int(targetBlock.index)
        if controlStructuresAwaitingCoalescing[idx].isLoop {
            assert(controlStructuresAwaitingCoalescing[idx].entryResolved)
            let entryTarget = controlStructuresAwaitingCoalescing[idx].entryTarget
            let (deltaPC, deltaMC) = Self.checkedDelta(to: entryTarget, from: location)
            writeBlockMetadata(deltaPC: deltaPC, deltaMC: deltaMC, at: Int(location.mc))
            recordNextInstruction(fromPC: location.pc, toPC: entryTarget.pc)
        } else {
            assert(!controlStructuresAwaitingCoalescing[idx].exitResolved)
            let nodeIndex = Int32(truncatingIfNeeded: awaitingLocationPool.count)
            awaitingLocationPool.append(AwaitingLocationNode(location: location, next: -1))
            let tail = controlStructuresAwaitingCoalescing[idx].awaitingBranchTail
            if tail < 0 {
                controlStructuresAwaitingCoalescing[idx].awaitingBranchHead = nodeIndex
            } else {
                awaitingLocationPool[Int(tail)].next = nodeIndex
            }
            controlStructuresAwaitingCoalescing[idx].awaitingBranchTail = nodeIndex
        }
    }

    @inline(always)
    private mutating func appendCatchFixup(to block: inout IPIntControlBlock, location: IPIntLocation) {
        let nodeIndex = Int32(truncatingIfNeeded: catchFixupPool.count)
        catchFixupPool.append(AwaitingLocationNode(location: location, next: -1))
        let tail = block.catchesTail
        if tail < 0 {
            block.catchesHead = nodeIndex
        } else {
            catchFixupPool[Int(tail)].next = nodeIndex
        }
        block.catchesTail = nodeIndex
    }

    // MARK: - Setup & Lifecycle

    @inline(always)
    mutating func onNotifyUsesSIMD() throws(WasmFunctionParseError) {
        usesSIMD = true
    }

    mutating func onAddArguments(argumentCount: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
        numLocals += argumentCount

        if debugMode {
            debugLocalTypes.reserveCapacity(Int(argumentCount))
            var i: UInt32 = 0
            while i < argumentCount {
                debugLocalTypes.append(sink.functionSignatureArgumentType(i))
                i += 1
            }
        }
    }

    mutating func onAddLocal(type: WasmTypeInfo, count: UInt32) throws(WasmFunctionParseError) {
        let initByte: UInt8 = type.isRefType ? 0xFF : 0x00
        localInitBytecode.append(repeating: initByte, count: Int(count))
        numLocals += count

        if debugMode {
            debugLocalTypes.reserveCapacity(atLeast: debugLocalTypes.count + Int(count))
            var j: UInt32 = 0
            while j < count {
                debugLocalTypes.append(type)
                j += 1
            }
        }
    }

    @inline(always)
    mutating func onDidFinishParsingLocals(totalNonDefaultableLocals: UInt32, bytecodeOffset: Int) throws(WasmFunctionParseError) {
        self.bytecodeOffset = UInt32(bytecodeOffset)
    }

    @inline(always)
    mutating func onAddTopLevel(signature: WasmBlockSignature) throws(WasmFunctionParseError) {
        controlBlocks.append(IPIntControlBlock(signature: signature, stackSize: 0, blockType: .topLevel))
    }

    mutating func onEndTopLevel(
        endOffset: Int,
        numCallProfiles: UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if debugMode {
            commitDebugInfo(sink: &sink)
            return
        }

        assert(loopDepth == 0)

        if usesRethrow {
            numAlignedRethrowSlots = Self.roundUpToMultipleOf2(maxTryDepth)
        }

        if (numLocals & 1) != 0 {
            localInitBytecode.append(0)
        }

        let maxFrameSizeInV128 = numLocals + numAlignedRethrowSlots + maxStackSize
        if callTargets.count < Int(numCallProfiles) {
            callTargets.reserveCapacity(Int(numCallProfiles))
            while callTargets.count < Int(numCallProfiles) {
                callTargets.append(UInt32.max)
            }
        }

        let hot = computeHotLocals()
        let header = JSC.Wasm.WasmIPIntMetadataHeader(
            bytecodeSize: bytecodeSize,
            bytecodeOffset: bytecodeOffset,
            maxFrameSizeInV128: maxFrameSizeInV128,
            maxCalleeStackSize: maxCalleeStackSize,
            numLocals: numLocals,
            numAlignedRethrowSlots: numAlignedRethrowSlots,
            usesSIMD: usesSIMD ? 1 : 0,
            reserved: (0, 0, 0),
            hotLocals: hot
        )

        Self.commitMetadata(
            header: header,
            metadata: &metadata,
            localInitBytecode: &localInitBytecode,
            callTargets: callTargets,
            rttFixups: rttFixups,
            osrEntries: osrEntries,
            exceptionHandlers: exceptionHandlers,
            sink: &sink
        )
    }

    // FIXME: Pass empty Span directly once empty Span bridges to std::span with a non-null pointer (rdar://191125558).
    private static func commitMetadata(
        header: JSC.Wasm.WasmIPIntMetadataHeader,
        metadata: inout MetadataByteBuffer,
        localInitBytecode: inout LocalInitByteBuffer,
        callTargets: borrowing UniqueArray<UInt32>,
        rttFixups: borrowing UniqueArray<JSC.Wasm.WasmIPIntRTTFixup>,
        osrEntries: borrowing UniqueArray<JSC.Wasm.WasmIPIntOSREntry>,
        exceptionHandlers: borrowing UniqueArray<JSC.Wasm.WasmIPIntExceptionHandler>,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) {
        let emptyByte: InlineArray<1, UInt8> = [0]
        let emptyU32: InlineArray<1, UInt32> = [0]
        let emptyFixup: InlineArray<1, JSC.Wasm.WasmIPIntRTTFixup> = [
            JSC.Wasm.WasmIPIntRTTFixup(metadataOffset: 0, rttHandle: 0)
        ]
        let emptyOSR: InlineArray<1, JSC.Wasm.WasmIPIntOSREntry> = [
            JSC.Wasm.WasmIPIntOSREntry(pcKey: 0, loopIndex: 0, numberOfStackValues: 0, tryDepth: 0)
        ]
        let emptyHandler: InlineArray<1, JSC.Wasm.WasmIPIntExceptionHandler> = [
            JSC.Wasm.WasmIPIntExceptionHandler(
                type: 0,
                pad: (0, 0, 0),
                start: 0,
                end: 0,
                target: 0,
                targetMetadata: 0,
                tryDepth: 0,
                exceptionIndexOrDelegateTarget: 0
            )
        ]

        metadata.withSpan { metadataSpan in
            localInitBytecode.withSpan { rawLocalInitSpan in
                let localInitSpan = rawLocalInitSpan.isEmpty ? emptyByte.span.extracting(first: 0) : rawLocalInitSpan
                let callTargetsSpan = callTargets.isEmpty ? emptyU32.span.extracting(first: 0) : callTargets.span
                let fixupsSpan = rttFixups.isEmpty ? emptyFixup.span.extracting(first: 0) : rttFixups.span
                let osrSpan = osrEntries.isEmpty ? emptyOSR.span.extracting(first: 0) : osrEntries.span
                let handlersSpan = exceptionHandlers.isEmpty ? emptyHandler.span.extracting(first: 0) : exceptionHandlers.span
                // Safety: header and all metadata spans were produced by WasmIPIntConsumer from validated bytecode over source, and commitIPIntMetadata is single-shot.
                // C++: Source/JavaScriptCore/wasm/WasmIPIntGenerator.cpp:2756
                unsafe sink.commitIPIntMetadata(header, metadataSpan, localInitSpan, callTargetsSpan, fixupsSpan, osrSpan, handlersSpan)
            }
        }
    }

    // FIXME: Pass empty Span directly once empty Span bridges to std::span with a non-null pointer (rdar://191125558).
    private func commitDebugInfo(sink: inout JSC.Wasm.WasmFunctionSinkFacade) {
        let emptyU32: InlineArray<1, UInt32> = [0]
        let emptyU64: InlineArray<1, UInt64> = [0]
        let emptyType: InlineArray<1, WasmTypeInfo> = [.void]

        let startsSpan = debugInstructionStarts.isEmpty ? emptyU32.span.extracting(first: 0) : debugInstructionStarts.span
        let nextPairsSpan = debugNextInstructionPairs.isEmpty ? emptyU64.span.extracting(first: 0) : debugNextInstructionPairs.span
        let localsSpan = debugLocalTypes.isEmpty ? emptyType.span.extracting(first: 0) : debugLocalTypes.span

        sink.commitDebugInfo(startsSpan, nextPairsSpan, localsSpan)
    }

    @inline(always)
    mutating func onDidParseOpcode(
        opcode: UInt8,
        extOpcode: UInt32,
        startOffset: Int,
        endOffset: Int,
        isReachable: Bool,
        stackHeight: Int
    ) {
        if debugMode {
            debugInstructionStarts.append(UInt32(startOffset) + functionStartByteOffset)
        }
        if isReachable {
            assert(UInt32(stackHeight) == stackSize)
            if debugMode {
                let isControlFlow = Self.isControlFlowInstructionWithExtGC(opcode, extOpcode: extOpcode)
                if !isControlFlow || opcode == WasmOpcode.annotatedSelect {
                    recordNextInstruction(fromPC: curPC(startOffset), toPC: nextPC(endOffset))
                }
            }
        }
    }

    @inline(always)
    mutating func flushIfNeeded(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func finish(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func flushBeforeError(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool {
        true
    }

    // MARK: - Scalar, Constants, and Stack Ops

    @inline(always)
    mutating func onUnaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onBinaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onFusedUnaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        preconditionFailure("shouldFuseBranchCompare is false for IPInt")
    }

    @inline(always)
    mutating func onFusedUnaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        preconditionFailure("shouldFuseBranchCompare is false for IPInt")
    }

    @inline(always)
    mutating func onFusedBinaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        branchStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        preconditionFailure("shouldFuseBranchCompare is false for IPInt")
    }

    @inline(always)
    mutating func onFusedBinaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        ifStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        preconditionFailure("shouldFuseBranchCompare is false for IPInt")
    }

    @inline(always)
    mutating func onConst(opcode: UInt8, rawBits: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
    }

    @inline(always)
    mutating func onSelect(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-2)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onAnnotatedSelect(
        opcode: UInt8,
        targetType: WasmTypeInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-2)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onDrop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onNop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    // MARK: - Locals and Globals

    @inline(always)
    mutating func onGetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        // Local indices are usually very small, so we decode them on the fly
        // instead of generating metadata.
        adjustLocalScore(index, delta: 1)
        changeStackSize(1)
    }

    @inline(always)
    mutating func onSetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        // Local indices are usually very small, so we decode them on the fly
        // instead of generating metadata.
        adjustLocalScore(index, delta: -1)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onTeeLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        adjustLocalScore(index, delta: 1)
        adjustLocalScore(index, delta: -1)
    }

    @inline(always)
    mutating func onGetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(1)
        appendUInt32LE(index)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt8(globalInfo.bindingMode)
        appendUInt8(globalInfo.type.isRefType ? 1 : 0)
    }

    @inline(always)
    mutating func onSetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-1)
        appendUInt32LE(index)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt8(globalInfo.bindingMode)
        appendUInt8(globalInfo.type.isRefType ? 1 : 0)
    }

    // MARK: - Memory, Bulk Memory, and 0xFC Ops

    @inline(always)
    mutating func onLoad(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onStore(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-2)
    }

    @inline(always)
    mutating func onGrowMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendMemoryIndexAndLength(memoryIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onCurrentMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
        appendMemoryIndexAndLength(memoryIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onMemoryFill(extOp: UInt32, memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendMemoryIndexAndLength(memoryIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onMemoryCopy(
        extOp: UInt32,
        dstMemoryIndex: UInt8,
        srcMemoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendUInt8(dstMemoryIndex)
        appendUInt8(srcMemoryIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onMemoryInit(
        extOp: UInt32,
        dataIndex: UInt32,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendUInt8(memoryIndex)
        appendUInt32LE(dataIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onDataDrop(extOp: UInt32, dataIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(dataIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTruncSaturated(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onWideArithmetic(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        if extOp == WasmExt1Opcode.i64Add128 || extOp == WasmExt1Opcode.i64Sub128 {
            changeStackSize(-2)
        }
    }

    // MARK: - Tables

    @inline(always)
    mutating func onTableGet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(tableIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableSet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-2)
        appendIndexAndLength(tableIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableInit(
        extOp: UInt32,
        elementIndex: UInt32,
        tableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendUInt32LE(elementIndex)
        appendUInt32LE(tableIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onElemDrop(extOp: UInt32, elementIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(elementIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableSize(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
        appendIndexAndLength(tableIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableGrow(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
        appendIndexAndLength(tableIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableFill(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendIndexAndLength(tableIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onTableCopy(
        extOp: UInt32,
        dstTableIndex: UInt32,
        srcTableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-3)
        appendUInt32LE(dstTableIndex)
        appendUInt32LE(srcTableIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    // MARK: - Reference Ops

    @inline(always)
    mutating func onRefNull(nullType: WasmTypeInfo, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
    }

    @inline(always)
    mutating func onRefIsNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onRefFunc(functionIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
        appendIndexAndLength(functionIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onRefAsNonNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onBrOnNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emitBranchNull(targetDepth: targetDepth, shouldNegate: false, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onBrOnNonNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emitBranchNull(targetDepth: targetDepth, shouldNegate: true, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onRefEq(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    // MARK: - Calls and Tail Calls

    private mutating func addTailCallCommonData(headerAndArgumentStackSizeInBytes: UInt32) {
        let tailCallFrameSize = Self.roundUpToMultipleOf16(headerAndArgumentStackSizeInBytes + Self.callerFrameAndPCSize)
        if tailCallFrameSize > maxCalleeStackSize {
            maxCalleeStackSize = tailCallFrameSize
        }

        let stackArgumentsAndResultsInBytes = headerAndArgumentStackSizeInBytes - Self.callerHeaderIncludingThisSizeInBytes
        // The WASM stack slots are always 16-bytes.
        let extraWasmStackSlots = Self.roundUpToMultipleOf16(stackArgumentsAndResultsInBytes) / 16
        let candidateMax = stackSize + extraWasmStackSlots
        if candidateMax > maxStackSize {
            maxStackSize = candidateMax
        }
        assert((stackArgumentsAndResultsInBytes & 15) == 0)
    }

    private func callerHeaderAndArgStackSize(
        signatureIndex: UInt32,
        argumentCount: UInt32,
        returnCount: UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) -> UInt32 {
        // Matches WasmCallingConvention::headerAndArgumentStackSizeInBytes(signature, CallRole::Caller),
        // with headerIncludingThisSizeInBytes(Caller) == 32, sizeof(Register) == 8, and stackAlignmentBytes() == 16
        // verified by static_assert in WasmIPIntGenerator.cpp.
        let headerSize: UInt32 = 32
        let minRegArgs = min(gprArgCount, fprArgCount)
        if argumentCount <= minRegArgs && returnCount <= minRegArgs {
            return headerSize
        }

        var argStackOffset = headerSize
        if argumentCount > minRegArgs {
            var gpCount: UInt32 = 0
            var fpCount: UInt32 = 0
            var i: UInt32 = 0
            while i < argumentCount {
                let type = sink.rttArgumentType(signatureIndex, i)
                if type.isF32 || type.isF64 || type.isV128 {
                    if fpCount >= fprArgCount {
                        argStackOffset += type.isV128 ? 16 : 8
                    }
                    fpCount += 1
                } else {
                    if gpCount >= gprArgCount {
                        argStackOffset += 8
                    }
                    gpCount += 1
                }
                i += 1
            }
        }

        var resultStackOffset = headerSize
        if returnCount > minRegArgs {
            var gpCount: UInt32 = 0
            var fpCount: UInt32 = 0
            var i: UInt32 = 0
            while i < returnCount {
                let type = sink.rttReturnType(signatureIndex, i)
                if type.isF32 || type.isF64 || type.isV128 {
                    if fpCount >= fprArgCount {
                        resultStackOffset += type.isV128 ? 16 : 8
                    }
                    fpCount += 1
                } else {
                    if gpCount >= gprArgCount {
                        resultStackOffset += 8
                    }
                    gpCount += 1
                }
                i += 1
            }
        }

        return Self.roundUpToMultipleOf16(max(argStackOffset, resultStackOffset))
    }

    mutating func onCall(
        callProfileIndex: UInt32,
        functionIndex: UInt32,
        signatureIndex: UInt32,
        rttHandle: UInt32,
        argumentCount: UInt32,
        returnCount: UInt32,
        isTailCall: Bool,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        addCallTarget(callProfileIndex: callProfileIndex, target: functionIndex)
        let headerAndArgBytes = callerHeaderAndArgStackSize(
            signatureIndex: signatureIndex,
            argumentCount: argumentCount,
            returnCount: returnCount,
            sink: &sink
        )

        if isTailCall {
            // on a tail call, we need to:
            // roll back to old SP, shift SP to accommodate arguments
            // put arguments into registers / sp (reutilize mINT)
            // jump to entrypoint
            changeStackSize(-Int32(argumentCount))
            appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
            appendUInt32LE(callProfileIndex)
            appendUInt32LE(functionIndex)
            appendRTTPlaceholder(rttHandle: rttHandle)
            appendInt32LE(argumentAndResultsStackSize)
            addTailCallCommonData(headerAndArgumentStackSizeInBytes: headerAndArgBytes)
            return
        }

        changeStackSize(Int32(returnCount) - Int32(argumentCount))
        let frameSize = Self.roundUpToMultipleOf16(headerAndArgBytes)
        if frameSize > maxCalleeStackSize {
            maxCalleeStackSize = frameSize
        }

        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt32LE(callProfileIndex)
        appendUInt32LE(functionIndex)
        appendCallSignatureMetadata(
            rttHandle: rttHandle,
            stackFrameSize: frameSize,
            argumentCount: argumentCount,
            returnCount: returnCount
        )
    }

    mutating func onCallIndirect(
        callProfileIndex: UInt32,
        signatureIndex: UInt32,
        tableIndex: UInt32,
        rttHandle: UInt32,
        argumentCount: UInt32,
        returnCount: UInt32,
        isTailCall: Bool,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        addCallTarget(callProfileIndex: callProfileIndex, target: UInt32.max)
        let headerAndArgBytes = callerHeaderAndArgStackSize(
            signatureIndex: signatureIndex,
            argumentCount: argumentCount,
            returnCount: returnCount,
            sink: &sink
        )

        if isTailCall {
            changeStackSize(-Int32(argumentCount) - 1)
            appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
            appendUInt32LE(callProfileIndex)
            appendUInt32LE(tableIndex)
            appendRTTPlaceholder(rttHandle: rttHandle)
            appendInt32LE(argumentAndResultsStackSize)
            addTailCallCommonData(headerAndArgumentStackSizeInBytes: headerAndArgBytes)
            return
        }

        changeStackSize(Int32(returnCount) - Int32(argumentCount) - 1)
        let frameSize = Self.roundUpToMultipleOf16(headerAndArgBytes)
        if frameSize > maxCalleeStackSize {
            maxCalleeStackSize = frameSize
        }

        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt32LE(callProfileIndex)
        appendUInt32LE(tableIndex)
        appendCallSignatureMetadata(
            rttHandle: rttHandle,
            stackFrameSize: frameSize,
            argumentCount: argumentCount,
            returnCount: returnCount
        )
    }

    mutating func onCallRef(
        callProfileIndex: UInt32,
        signatureIndex: UInt32,
        rttHandle: UInt32,
        argumentCount: UInt32,
        returnCount: UInt32,
        isTailCall: Bool,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        addCallTarget(callProfileIndex: callProfileIndex, target: UInt32.max)
        let headerAndArgBytes = callerHeaderAndArgStackSize(
            signatureIndex: signatureIndex,
            argumentCount: argumentCount,
            returnCount: returnCount,
            sink: &sink
        )

        if isTailCall {
            changeStackSize(-Int32(argumentCount) - 1)
            appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
            appendUInt32LE(callProfileIndex)
            appendRTTPlaceholder(rttHandle: rttHandle)
            appendInt32LE(argumentAndResultsStackSize)
            addTailCallCommonData(headerAndArgumentStackSizeInBytes: headerAndArgBytes)
            return
        }

        changeStackSize(Int32(returnCount) - Int32(argumentCount) - 1)
        let frameSize = Self.roundUpToMultipleOf16(headerAndArgBytes)
        if frameSize > maxCalleeStackSize {
            maxCalleeStackSize = frameSize
        }

        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt32LE(callProfileIndex)
        appendCallSignatureMetadata(
            rttHandle: rttHandle,
            stackFrameSize: frameSize,
            argumentCount: argumentCount,
            returnCount: returnCount
        )
    }

    // MARK: - Structured Control Flow and Exceptions

    mutating func onBlock(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        var block = IPIntControlBlock(
            signature: signature,
            stackSize: stackSize - signature.argumentCount,
            blockType: .block
        )
        let coalesceIndex = controlStructuresAwaitingCoalescing.count
        let pc = curPC(startOffset)
        let mc = curMC()
        block.index = UInt32(coalesceIndex)
        block.pc = pc
        block.mc = mc
        block.pendingOffset = mc
        recordNextInstruction(fromPC: pc, toPC: nextPC(endOffset))

        coalesceQueue.append(QueuedCoalesceRequest(index: Int32(truncatingIfNeeded: coalesceIndex), isEntry: true))
        controlStructuresAwaitingCoalescing.append(ControlStructureAwaitingCoalescing(startPC: pc, isLoop: false))
        coalesceDebt += 1

        let here = IPIntLocation(pc: pc, mc: mc)
        appendBlankBytes(Int(Self.blockMetadataSize))
        tryToResolveEntryTarget(index: block.index, location: here)
        controlBlocks.append(block)

        coalesceControlFlow(force: false, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    mutating func onLoop(
        signature: WasmBlockSignature,
        loopIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        var block = IPIntControlBlock(
            signature: signature,
            stackSize: stackSize - signature.argumentCount,
            blockType: .loop
        )
        loopDepth += 1
        let coalesceIndex = controlStructuresAwaitingCoalescing.count
        let pc = curPC(startOffset)
        let mc = curMC()
        block.index = UInt32(truncatingIfNeeded: coalesceIndex)
        block.pendingOffset = UInt32.max
        block.pc = pc
        recordNextInstruction(fromPC: pc, toPC: nextPC(endOffset))

        var coalescing = ControlStructureAwaitingCoalescing(startPC: pc, isLoop: true)
        coalescing.entryTarget = IPIntLocation(pc: pc, mc: mc)
        coalescing.entryResolved = true
        controlStructuresAwaitingCoalescing.append(coalescing)
        coalesceDebt += 1

        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        controlBlocks.append(block)

        // Note the +1: we do this to avoid having 0 as a key in the map, since the current map can't handle 0 as a key
        osrEntries.append(
            JSC.Wasm.WasmIPIntOSREntry(
                pcKey: pc + 1,
                loopIndex: loopIndex,
                numberOfStackValues: stackSize,
                tryDepth: tryDepth
            )
        )
    }

    mutating func onIf(signature: WasmBlockSignature, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
        var block = IPIntControlBlock(
            signature: signature,
            stackSize: stackSize - signature.argumentCount,
            blockType: .if
        )
        let coalesceIndex = controlStructuresAwaitingCoalescing.count
        let pc = curPC(startOffset)
        let mc = curMC()
        block.index = UInt32(truncatingIfNeeded: coalesceIndex)
        block.pc = pc
        block.mc = mc
        block.pendingOffset = mc
        recordNextInstruction(fromPC: pc, toPC: nextPC(endOffset))

        coalesceQueue.append(QueuedCoalesceRequest(index: Int32(truncatingIfNeeded: coalesceIndex), isEntry: true))
        controlStructuresAwaitingCoalescing.append(ControlStructureAwaitingCoalescing(startPC: pc, isLoop: false))
        coalesceDebt += 1

        appendUInt32LE(Self.placeholderUnsignedDelta)
        appendUInt32LE(Self.placeholderUnsignedDelta)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        controlBlocks.append(block)
    }

    private mutating func handleElse(
        _ block: IPIntControlBlock,
        isImplicitEnd: Bool,
        startOffset: Int,
        endOffset: Int
    ) -> IPIntControlBlock {
        stackSize = block.stackSize
        changeStackSize(Int32(bitPattern: block.signature.argumentCount))
        let ifIndex = block.index
        let ifOffset = Int(block.pendingOffset)

        let elseDeltaPC = nextPC(endOffset) - block.pc
        writeUInt32LE(elseDeltaPC, at: ifOffset)
        recordNextInstruction(fromPC: block.pc, toPC: block.pc + elseDeltaPC)

        if isImplicitEnd {
            let elseDeltaMC = curMC() - block.mc
            writeUInt32LE(elseDeltaMC, at: ifOffset + 4)
            var elseBlock = IPIntControlBlock(signature: block.signature, stackSize: block.stackSize, blockType: .else)
            elseBlock.index = ifIndex
            elseBlock.pendingOffset = UInt32.max
            return elseBlock
        }

        let elseDeltaMC = (curMC() + Self.blockMetadataSize) - block.mc
        writeUInt32LE(elseDeltaMC, at: ifOffset + 4)
        var elseBlock = IPIntControlBlock(signature: block.signature, stackSize: block.stackSize, blockType: .else)
        elseBlock.index = ifIndex
        elseBlock.pc = curPC(startOffset)
        elseBlock.mc = curMC()
        elseBlock.pendingOffset = elseBlock.mc

        appendBlankBytes(Int(Self.blockMetadataSize))
        return elseBlock
    }

    @inline(always)
    mutating func onElse(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        let topIndex = controlBlocks.count - 1
        let block = controlBlocks.readAt(topIndex)
        let updated = handleElse(block, isImplicitEnd: false, startOffset: startOffset, endOffset: endOffset)
        controlBlocks.withBlock(at: topIndex) { $0 = updated }
    }

    @inline(always)
    mutating func onElseToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        let topIndex = controlBlocks.count - 1
        let block = controlBlocks.readAt(topIndex)
        let updated = handleElse(block, isImplicitEnd: false, startOffset: startOffset, endOffset: endOffset)
        controlBlocks.withBlock(at: topIndex) { $0 = updated }
    }

    private mutating func finishEndBlock(
        _ block: IPIntControlBlock,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) {
        stackSize = block.stackSize
        changeStackSize(Int32(block.signature.returnCount))

        if block.isLoop {
            assert(loopDepth > 0)
            loopDepth -= 1
        }

        if block.isTry || block.isAnyCatch {
            tryDepth -= 1
            var nodeIdx = block.catchesHead
            while nodeIdx >= 0 {
                let node = catchFixupPool[Int(nodeIdx)]
                exitHandlersAwaitingCoalescing.append(node.location)
                nodeIdx = node.next
            }
        }

        if block.isTryTable {
            endTryTable(block, startOffset: startOffset)
        }

        if block.isTopLevel {
            if !jumpLocationsAwaitingEnd.isEmpty {
                exitHandlersAwaitingCoalescing.reserveCapacity(
                    atLeast: exitHandlersAwaitingCoalescing.count + jumpLocationsAwaitingEnd.count
                )
                var k = 0
                while k < jumpLocationsAwaitingEnd.count {
                    exitHandlersAwaitingCoalescing.append(jumpLocationsAwaitingEnd[k])
                    k += 1
                }
            }
            coalesceControlFlow(force: true, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
            bytecodeSize = UInt32(truncatingIfNeeded: endOffset)
            return
        }

        assert(!block.isIf)
        if block.isElse {
            if block.hasPendingOffset {
                exitHandlersAwaitingCoalescing.append(IPIntLocation(pc: block.pc, mc: block.mc))
            }
            coalesceQueue.append(QueuedCoalesceRequest(index: Int32(bitPattern: block.index), isEntry: false))
            coalesceDebt -= 1
        } else if block.isBlock || block.isLoop || block.isTryTable || block.isTry || block.isAnyCatch {
            coalesceQueue.append(QueuedCoalesceRequest(index: Int32(bitPattern: block.index), isEntry: false))
            coalesceDebt -= 1
        }

        coalesceControlFlow(force: false, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    mutating func onEnd(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError) {
        var block = controlBlocks.removeLast()
        if block.isIf {
            block = handleElse(block, isImplicitEnd: true, startOffset: startOffset, endOffset: endOffset)
        }
        finishEndBlock(block, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    mutating func onEndToUnreachable(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError) {
        var block = controlBlocks.removeLast()
        if block.isIf {
            block = handleElse(block, isImplicitEnd: true, startOffset: startOffset, endOffset: endOffset)
        }
        finishEndBlock(block, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    private mutating func emitBranch(targetDepth: UInt32, isBrIf: Bool, startOffset: Int, endOffset: Int) {
        if isBrIf {
            changeStackSize(-1)
        }

        let here = IPIntLocation(pc: curPC(startOffset), mc: curMC())
        if isBrIf {
            recordNextInstruction(fromPC: here.pc, toPC: nextPC(endOffset))
        }

        let targetControlIndex = controlBlocks.count - 1 - Int(targetDepth)
        let targetBlock = controlBlocks.readAt(targetControlIndex)
        let arity = targetBlock.branchTargetArity
        let toPop = UInt16(stackSize - targetBlock.stackSize - arity)
        let toKeep = UInt16(arity)

        appendBranchTargetMetadata(toPop: toPop, toKeep: toKeep)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        tryToResolveBranchTarget(targetControlIndex: targetControlIndex, location: here)
    }

    @inline(always)
    mutating func onBr(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emitBranch(targetDepth: targetDepth, isBrIf: false, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onBrIf(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emitBranch(targetDepth: targetDepth, isBrIf: true, startOffset: startOffset, endOffset: endOffset)
    }

    private mutating func emitBranchNull(targetDepth: UInt32, shouldNegate: Bool, startOffset: Int, endOffset: Int) {
        let here = IPIntLocation(pc: curPC(startOffset), mc: curMC())
        recordNextInstruction(fromPC: here.pc, toPC: nextPC(endOffset))

        let targetControlIndex = controlBlocks.count - 1 - Int(targetDepth)
        let targetBlock = controlBlocks.readAt(targetControlIndex)
        let arity = targetBlock.branchTargetArity
        var toPop = stackSize - targetBlock.stackSize - arity
        // if we branch_on_null, we'll pop the null first
        if !shouldNegate {
            toPop -= 1
        }

        appendBranchTargetMetadata(toPop: UInt16(toPop), toKeep: UInt16(arity))
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        tryToResolveBranchTarget(targetControlIndex: targetControlIndex, location: here)
    }

    mutating func onBrTable(
        defaultTargetDepth: UInt32,
        targets: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        changeStackSize(-1)
        let pc = curPC(startOffset)
        appendUInt32LE(UInt32(truncatingIfNeeded: targets.count) + 1)

        var i = 0
        while i < targets.count {
            let targetControlIndex = controlBlocks.count - 1 - Int(targets[i])
            let targetBlock = controlBlocks.readAt(targetControlIndex)
            let arity = targetBlock.branchTargetArity
            let toPop = UInt16(stackSize - targetBlock.stackSize - arity)
            let here = IPIntLocation(pc: pc, mc: curMC())
            appendBranchTargetMetadata(toPop: toPop, toKeep: UInt16(arity))
            tryToResolveBranchTarget(targetControlIndex: targetControlIndex, location: here)
            i += 1
        }

        let defaultControlIndex = controlBlocks.count - 1 - Int(defaultTargetDepth)
        let defaultBlock = controlBlocks.readAt(defaultControlIndex)
        let defaultArity = defaultBlock.branchTargetArity
        let defaultToPop = UInt16(stackSize - defaultBlock.stackSize - defaultArity)
        let here = IPIntLocation(pc: pc, mc: curMC())
        appendBranchTargetMetadata(toPop: defaultToPop, toKeep: UInt16(defaultArity))
        tryToResolveBranchTarget(targetControlIndex: defaultControlIndex, location: here)
    }

    @inline(always)
    mutating func onReturn(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    mutating func onTry(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        tryDepth += 1
        if tryDepth > maxTryDepth {
            maxTryDepth = tryDepth
        }

        var block = IPIntControlBlock(
            signature: signature,
            stackSize: stackSize - signature.argumentCount,
            blockType: .try
        )
        let coalesceIndex = controlStructuresAwaitingCoalescing.count
        let pc = curPC(startOffset)
        let mc = curMC()
        block.index = UInt32(coalesceIndex)
        block.tryDepth = tryDepth
        block.pc = pc
        block.mc = mc
        recordNextInstruction(fromPC: pc, toPC: nextPC(endOffset))

        coalesceQueue.append(QueuedCoalesceRequest(index: Int32(truncatingIfNeeded: coalesceIndex), isEntry: true))
        controlStructuresAwaitingCoalescing.append(ControlStructureAwaitingCoalescing(startPC: pc, isLoop: false))
        coalesceDebt += 1

        // FIXME: Should this participate the same skipping that block does?
        // The upside is that we skip a bunch of sequential try/block instructions.
        // The downside is that try needs more metadata.
        // It's not clear that code would want to have many nested try blocks
        // though.
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        controlBlocks.append(block)

        coalesceControlFlow(force: false, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    private mutating func convertTryToCatch(at index: Int, kind: WasmBlockKind, startOffset: Int) {
        let block = controlBlocks.readAt(index)
        assert(block.isTry)
        var catchBlock = IPIntControlBlock(signature: block.signature, stackSize: block.stackSize, blockType: kind)
        catchBlock.pc = block.pc
        catchBlock.pcEnd = curPC(startOffset)
        catchBlock.tryDepth = block.tryDepth
        catchBlock.index = block.index
        catchBlock.mc = block.mc
        controlBlocks.withBlock(at: index) { $0 = catchBlock }
    }

    private mutating func handleCatch(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) {
        let topIndex = controlBlocks.count - 1
        if controlBlocks.readAt(topIndex).isTry {
            convertTryToCatch(at: topIndex, kind: .catch, startOffset: startOffset)
        }

        var block = controlBlocks.readAt(topIndex)
        stackSize = block.stackSize
        changeStackSize(Int32(bitPattern: exceptionArgumentCount))

        // FIXME: If this is actually unreachable we shouldn't need metadata.
        appendCatchFixup(to: &block, location: IPIntLocation(pc: curPC(startOffset), mc: curMC()))
        controlBlocks.withBlock(at: topIndex) { $0 = block }
        appendBlankBytes(Int(Self.blockMetadataSize))

        exceptionHandlers.append(
            JSC.Wasm.WasmIPIntExceptionHandler(
                type: HandlerTypeCode.catch,
                pad: (0, 0, 0),
                start: block.pc,
                end: block.pcEnd + 1,
                target: nextPC(endOffset),
                targetMetadata: curMC(),
                tryDepth: tryDepth,
                exceptionIndexOrDelegateTarget: exceptionIndex
            )
        )

        let stackSizeInV128 = stackSize + Self.roundUpToMultipleOf2(numLocals)
        appendUInt32LE(stackSizeInV128)
    }

    @inline(always)
    mutating func onCatch(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        handleCatch(
            exceptionIndex: exceptionIndex,
            exceptionArgumentCount: exceptionArgumentCount,
            startOffset: startOffset,
            endOffset: endOffset
        )
    }

    @inline(always)
    mutating func onCatchToUnreachable(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        handleCatch(
            exceptionIndex: exceptionIndex,
            exceptionArgumentCount: exceptionArgumentCount,
            startOffset: startOffset,
            endOffset: endOffset
        )
    }

    private mutating func handleCatchAll(startOffset: Int, endOffset: Int) {
        let topIndex = controlBlocks.count - 1
        if controlBlocks.readAt(topIndex).isTry {
            convertTryToCatch(at: topIndex, kind: .catchAll, startOffset: startOffset)
        } else {
            controlBlocks.withBlock(at: topIndex) { $0.blockType = .catchAll }
        }

        var block = controlBlocks.readAt(topIndex)
        stackSize = block.stackSize

        // FIXME: If this is actually unreachable we shouldn't need metadata.
        appendCatchFixup(to: &block, location: IPIntLocation(pc: curPC(startOffset), mc: curMC()))
        controlBlocks.withBlock(at: topIndex) { $0 = block }
        appendBlankBytes(Int(Self.blockMetadataSize))

        exceptionHandlers.append(
            JSC.Wasm.WasmIPIntExceptionHandler(
                type: HandlerTypeCode.catchAll,
                pad: (0, 0, 0),
                start: block.pc,
                end: block.pcEnd + 1,
                target: nextPC(endOffset),
                targetMetadata: curMC(),
                tryDepth: tryDepth,
                exceptionIndexOrDelegateTarget: 0
            )
        )

        let stackSizeInV128 = stackSize + Self.roundUpToMultipleOf2(numLocals)
        appendUInt32LE(stackSizeInV128)
    }

    @inline(always)
    mutating func onCatchAll(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        handleCatchAll(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onCatchAllToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        handleCatchAll(startOffset: startOffset, endOffset: endOffset)
    }

    mutating func onTryTable(
        signature: WasmBlockSignature,
        catches: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        var block = IPIntControlBlock(
            signature: signature,
            stackSize: stackSize - signature.argumentCount,
            blockType: .tryTable
        )
        let numberOfCatches = catches.count / 3
        let targetsStart = Int32(truncatingIfNeeded: tryTableTargetsPool.count)
        block.tryTableStart = targetsStart
        block.tryTableCount = Int32(truncatingIfNeeded: numberOfCatches)
        tryTableTargetsPool.reserveCapacity(atLeast: tryTableTargetsPool.count + numberOfCatches)

        let coalesceIndex = controlStructuresAwaitingCoalescing.count
        let pc = curPC(startOffset)
        let mc = curMC()
        block.index = UInt32(truncatingIfNeeded: coalesceIndex)
        block.pc = pc
        block.mc = mc
        block.pendingOffset = mc
        recordNextInstruction(fromPC: pc, toPC: nextPC(endOffset))

        coalesceQueue.append(QueuedCoalesceRequest(index: Int32(truncatingIfNeeded: coalesceIndex), isEntry: true))
        controlStructuresAwaitingCoalescing.append(ControlStructureAwaitingCoalescing(startPC: pc, isLoop: false))
        coalesceDebt += 1

        let here = IPIntLocation(pc: pc, mc: mc)
        appendBlankBytes(Int(Self.blockMetadataSize))
        tryToResolveEntryTarget(index: block.index, location: here)

        let roundedLocals = Self.roundUpToMultipleOf2(numLocals)
        var i = 0
        while i < numberOfCatches {
            let base = i * 3
            let catchOpcode = UInt8(truncatingIfNeeded: catches[base])
            let tag = catches[base + 1]
            let controlIndex = catches[base + 2]
            tryTableTargetsPool.append(IPIntTryTableTarget(catchOpcode: catchOpcode, tag: tag, controlIndex: controlIndex))

            let targetEntry = controlBlocks.readAt(Int(controlIndex))
            // stack size at destination is (locals) + (everything below target) + (things we push)
            appendUInt32LE(targetEntry.stackSize + targetEntry.branchTargetArity + roundedLocals)

            let branchLoc = IPIntLocation(pc: pc, mc: curMC())
            appendInt32LE(Self.placeholderDelta)
            appendInt32LE(Self.placeholderDelta)
            tryToResolveBranchTarget(targetControlIndex: Int(controlIndex), location: branchLoc)
            i += 1
        }

        controlBlocks.append(block)
        coalesceControlFlow(force: false, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    private mutating func endTryTable(_ block: IPIntControlBlock, startOffset: Int) {
        let endPC = curPC(startOffset) + 1
        let stride = Self.catchMetadataSize + Self.blockMetadataSize
        let base = Int(block.tryTableStart)
        let count = Int(block.tryTableCount)
        if count > 0 {
            exceptionHandlers.reserveCapacity(atLeast: exceptionHandlers.count + count)
        }
        var i = 0
        while i < count {
            let target = tryTableTargetsPool[base + i]
            exceptionHandlers.append(
                JSC.Wasm.WasmIPIntExceptionHandler(
                    type: HandlerTypeCode.tryTableCatchBase + target.catchOpcode,
                    pad: (0, 0, 0),
                    start: block.pc,
                    end: endPC,
                    target: block.pc,
                    targetMetadata: block.mc + Self.blockMetadataSize + UInt32(truncatingIfNeeded: i) * stride,
                    tryDepth: tryDepth,
                    exceptionIndexOrDelegateTarget: target.tag
                )
            )
            i += 1
        }
    }

    private mutating func handleDelegate(targetDepth: UInt32, startOffset: Int, endOffset: Int, nextByte: UInt8?) {
        var block = controlBlocks.removeLast()
        let pc = curPC(startOffset)
        let mc = curMC()
        block.pcEnd = pc

        // FIXME: If this is actually unreachable we shouldn't need metadata.
        appendCatchFixup(to: &block, location: IPIntLocation(pc: pc, mc: mc))
        appendBlankBytes(Int(Self.blockMetadataSize))

        let targetControl = controlBlocks.readAt(controlBlocks.count - 1 - Int(targetDepth))
        assert(targetControl.isTry || targetControl.isTopLevel)
        let targetDepthValue = targetControl.isTry ? targetControl.tryDepth : 0

        exceptionHandlers.append(
            JSC.Wasm.WasmIPIntExceptionHandler(
                type: HandlerTypeCode.delegate,
                pad: (0, 0, 0),
                start: block.pc,
                end: block.pcEnd + 1,
                target: pc,
                targetMetadata: curMC(),
                tryDepth: tryDepth,
                exceptionIndexOrDelegateTarget: targetDepthValue
            )
        )

        finishEndBlock(block, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    @inline(always)
    mutating func onDelegate(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        handleDelegate(targetDepth: targetDepth, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    @inline(always)
    mutating func onDelegateToUnreachable(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        handleDelegate(targetDepth: targetDepth, startOffset: startOffset, endOffset: endOffset, nextByte: nextByte)
    }

    mutating func onThrow(
        exceptionIndex: UInt32,
        throwStackSlots: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        // IPInt reads throw arguments directly from the operand stack, but BBQ copies
        // them to a separate callee stack area. Track the size BBQ will need.
        let throwCalleeStackSize = Self.roundUpToMultipleOf16(throwStackSlots * 8)
        if throwCalleeStackSize > maxCalleeStackSize {
            maxCalleeStackSize = throwCalleeStackSize
        }
        appendUInt32LE(exceptionIndex)
    }

    @inline(always)
    mutating func onThrowRef(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    mutating func onRethrow(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        usesRethrow = true
        let catchBlock = controlBlocks.readAt(controlBlocks.count - 1 - Int(targetDepth))
        appendUInt32LE(catchBlock.tryDepth)
    }

    // MARK: - Unreachable No-Op

    @inline(always)
    mutating func onUnreachableNoOp(
        opcode: UInt8,
        extOpcode: UInt32,
        isExtended: Bool,
        unreachableBlocks: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
    }

    // MARK: - Atomics (0xFE)

    @inline(always)
    mutating func onAtomicLoad(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
    }

    @inline(always)
    mutating func onAtomicStore(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-2)
    }

    @inline(always)
    mutating func onAtomicBinaryRMW(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onAtomicCompareExchange(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-2)
    }

    @inline(always)
    mutating func onAtomicWait(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-2)
        appendAtomicMemoryAccess(memoryIndex: memoryIndex, offset: offset, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onAtomicNotify(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-1)
        appendAtomicMemoryAccess(memoryIndex: memoryIndex, offset: offset, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onAtomicFence(extOp: UInt32, flags: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
    }

    // MARK: - SIMD (0xFD)

    @inline(always)
    mutating func onSIMDConst(extOp: UInt32, low: UInt64, high: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(1)
    }

    @inline(always)
    mutating func onSIMDShuffle(
        extOp: UInt32,
        low: UInt64,
        high: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onSIMDOp(
        extOp: UInt32,
        stackDelta: Int32,
        imm1: UInt64,
        imm3: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        if stackDelta != 0 {
            changeStackSize(stackDelta)
        }
    }

    // MARK: - GC (0xFB)

    @inline(always)
    mutating func onRefI31(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onI31Get(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayNew(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(typeIndex, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onArrayNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(typeIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayNewFixed(
        extOp: UInt32,
        typeIndex: UInt32,
        elementCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendUInt32LE(typeIndex)
        appendUInt32LE(elementCount)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-Int32(elementCount) + 1)
    }

    @inline(always)
    mutating func onArrayNewData(
        extOp: UInt32,
        typeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendUInt32LE(typeIndex)
        appendUInt32LE(dataIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onArrayNewElem(
        extOp: UInt32,
        typeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendUInt32LE(typeIndex)
        appendUInt32LE(elemIndex)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onArrayGet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(typeIndex, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-1)
    }

    @inline(always)
    mutating func onArraySet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(typeIndex, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-3)
    }

    @inline(always)
    mutating func onArrayLen(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayFill(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        changeStackSize(-4)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayCopy(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        srcTypeIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-5)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayInitElem(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-4)
        appendIndexAndLength(elemIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onArrayInitData(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        changeStackSize(-4)
        appendIndexAndLength(dataIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onStructNew(
        extOp: UInt32,
        typeIndex: UInt32,
        fieldCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendUInt32LE(typeIndex)
        appendUInt16LE(UInt16(truncatingIfNeeded: fieldCount))
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-Int32(fieldCount) + 1)
    }

    @inline(always)
    mutating func onStructNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendIndexAndLength(typeIndex, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(1)
    }

    @inline(always)
    mutating func onStructGet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendIndexAndLength(fieldIndex, startOffset: startOffset, endOffset: endOffset)
    }

    @inline(always)
    mutating func onStructSet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendIndexAndLength(fieldIndex, startOffset: startOffset, endOffset: endOffset)
        changeStackSize(-2)
    }

    @inline(always)
    mutating func onRefTestOrCast(
        extOp: UInt32,
        allowNull: Bool,
        heapType: Int32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendInt32LE(heapType)
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        appendUInt8(allowNull ? 1 : 0)
    }

    mutating func onBrOnCast(
        extOp: UInt32,
        targetDepth: UInt32,
        hasNull1: Bool,
        hasNull2: Bool,
        heapType1: Int32,
        heapType2: Int32,
        isFail: Bool,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        appendInt32LE(heapType2)
        appendUInt8(0)
        appendUInt8(hasNull2 ? 1 : 0)

        let here = IPIntLocation(pc: curPC(startOffset), mc: curMC())
        recordNextInstruction(fromPC: here.pc, toPC: nextPC(endOffset))

        let targetControlIndex = controlBlocks.count - 1 - Int(targetDepth)
        let targetBlock = controlBlocks.readAt(targetControlIndex)
        let arity = targetBlock.branchTargetArity
        let toPop = UInt16(stackSize - targetBlock.stackSize - arity)

        appendBranchTargetMetadata(toPop: toPop, toKeep: UInt16(arity))
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
        tryToResolveBranchTarget(targetControlIndex: targetControlIndex, location: here)
    }

    @inline(always)
    mutating func onConvertExternAny(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        appendInstructionLength(startOffset: startOffset, endOffset: endOffset)
    }
}

#endif // _pointerBitWidth(_64)
