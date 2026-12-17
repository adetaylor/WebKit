// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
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

// MARK: - C++ Entry Point

/// Parses and validates a WebAssembly function body into batched events replayed through `sink`.
///
/// The C++ caller (`FunctionParser<Context>::parse`) owns `bytes` and keeps it alive and
/// immutable for the duration of the synchronous call. `UInt8` has no invalid bit patterns.
/// `sink` is a stack-local `WasmFunctionSinkState` unique to this call, preserving full
/// re-entrancy for nested inlinee parsing.
// FIXME: (rdar://186723514) Receive bytes as a Span once Swift can take a std::span safely.
@_expose(Cxx)
internal func wasmParseFunctionBody(
    _ bytes: JSC.Wasm.WasmFunctionByteSpan,
    _ contextInfo: JSC.Wasm.WasmFunctionContextInfo,
    _ sink: inout JSC.Wasm.WasmFunctionSinkFacade
) -> Bool {
    // Safety: FunctionParser<Context> holds the immutable bytecode span alive for this call; UInt8 has all valid bit patterns.
    let span = unsafe Span<UInt8>(_unsafeCxxSpan: bytes)
    var consumer = WasmEventSinkConsumer()
    return WasmFunctionParser.run(source: span, contextInfo: contextInfo, consumer: &consumer, sink: &sink)
}

extension WasmEventSinkConsumer {
    @inline(never)
    private mutating func flushPendingEvents(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool {
        guard eventCount > 0 else { return true }
        let hadAux = !auxU32.isEmpty
        if hadAux {
            sink.appendAuxU32(auxU32.span)
            auxU32.removeAll()
        }
        let chunkCount = eventCount
        eventCount = 0
        // Safety: Every event in eventBuffer[0..<chunkCount] and slice in sink.auxU32 has been validated against ModuleInformation over source.
        // C++: Source/JavaScriptCore/wasm/WasmFunctionParser.h:3247
        if !(unsafe sink.flushEvents(eventBuffer.span.extracting(0..<chunkCount))) {
            contextFailed = true
            if hadAux {
                sink.clearAux()
            }
            return false
        }
        if hadAux {
            sink.clearAux()
        }
        return true
    }

    @inline(never)
    mutating func flush(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
        if !flushPendingEvents(sink: &sink) {
            throw WasmFunctionParseError(message: "")
        }
    }

    @inline(always)
    mutating func flushIfNeeded(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
        if eventCount >= Self.flushThreshold {
            try flush(sink: &sink)
        }
    }

    @inline(always)
    mutating func finish(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
        try flush(sink: &sink)
    }

    @inline(always)
    mutating func flushBeforeError(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool {
        !contextFailed && flushPendingEvents(sink: &sink)
    }
}

// MARK: - Core Value Types & Constants

struct WasmFunctionParseError: Error {
    let message: Swift.String
}

typealias WasmTypeInfo = JSC.Wasm.WasmTypeInfo

extension WasmTypeInfo {
    static let zeroPlaceholder = WasmTypeInfo(kind: 0, heapKind: 0, reserved: 0, rttHandle: 0)
    static let void = WasmTypeInfo(primitive: WasmTypeKind.void.rawValue)
    static let i32 = WasmTypeInfo(primitive: WasmTypeKind.i32.rawValue)
    static let i64 = WasmTypeInfo(primitive: WasmTypeKind.i64.rawValue)
    static let f32 = WasmTypeInfo(primitive: WasmTypeKind.f32.rawValue)
    static let f64 = WasmTypeInfo(primitive: WasmTypeKind.f64.rawValue)
    static let v128 = WasmTypeInfo(primitive: WasmTypeKind.v128.rawValue)
    static let funcref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.funcref.rawValue)
    static let externref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.externref.rawValue)
    static let exnref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.exnref.rawValue)
    static let eqref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.eqref.rawValue)
    static let anyref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.anyref.rawValue)
    static let i31ref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.i31ref.rawValue)
    static let arrayref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.arrayref.rawValue)
    static let structref = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: WasmTypeKind.structref.rawValue)

    @inline(always)
    init(primitive kind: Int8) {
        self.init(kind: kind, heapKind: 0, reserved: 0, rttHandle: 0)
    }

    @inline(always)
    init(abstractRef kind: Int8, heapKind: Int8) {
        self.init(kind: kind, heapKind: heapKind, reserved: 0, rttHandle: 0)
    }

    @inline(always)
    init(concreteRef kind: Int8, rttHandle: UInt32) {
        self.init(kind: kind, heapKind: 0, reserved: 0, rttHandle: rttHandle)
    }

    @inline(always)
    static func == (lhs: WasmTypeInfo, rhs: WasmTypeInfo) -> Bool {
        lhs.kind == rhs.kind && lhs.heapKind == rhs.heapKind && lhs.rttHandle == rhs.rttHandle
    }

    @inline(always)
    static func != (lhs: WasmTypeInfo, rhs: WasmTypeInfo) -> Bool {
        !(lhs == rhs)
    }

    @inline(always)
    var isVoid: Bool { kind == WasmTypeKind.void.rawValue }
    @inline(always)
    var isI32: Bool { kind == WasmTypeKind.i32.rawValue }
    @inline(always)
    var isI64: Bool { kind == WasmTypeKind.i64.rawValue }
    @inline(always)
    var isF32: Bool { kind == WasmTypeKind.f32.rawValue }
    @inline(always)
    var isF64: Bool { kind == WasmTypeKind.f64.rawValue }
    @inline(always)
    var isV128: Bool { kind == WasmTypeKind.v128.rawValue }
    @inline(always)
    var isRefType: Bool { kind == WasmTypeKind.reference.rawValue || kind == WasmTypeKind.refNull.rawValue }
    @inline(always)
    var isNullable: Bool { kind == WasmTypeKind.refNull.rawValue }
    @inline(always)
    var isDefaultable: Bool { kind != WasmTypeKind.reference.rawValue }

    @inline(always)
    func nonNull() -> WasmTypeInfo {
        WasmTypeInfo(kind: WasmTypeKind.reference.rawValue, heapKind: heapKind, reserved: 0, rttHandle: rttHandle)
    }

    @inline(always)
    func packU64() -> UInt64 {
        UInt64(UInt8(bitPattern: kind))
            | (UInt64(UInt8(bitPattern: heapKind)) << 8)
            | (UInt64(rttHandle) << 32)
    }

    @inline(always)
    func isValueType(useSIMD: Bool) -> Bool {
        switch kind {
        case WasmTypeKind.i32.rawValue, WasmTypeKind.i64.rawValue, WasmTypeKind.f32.rawValue, WasmTypeKind.f64.rawValue:
            return true
        case WasmTypeKind.reference.rawValue, WasmTypeKind.refNull.rawValue:
            return rttHandle != 0 || wasmIsValidHeapTypeKind(Int32(heapKind))
        case WasmTypeKind.v128.rawValue:
            return useSIMD
        default:
            return false
        }
    }
}

struct WasmTypedExpr {
    static let zeroPlaceholder = WasmTypedExpr(type: .zeroPlaceholder)
    var type: WasmTypeInfo
}

enum WasmBlockKind: UInt8 {
    case `if`
    case `else`
    case block
    case loop
    case topLevel
    case `try`
    case tryTable
    case `catch`
    case catchAll
}

struct WasmBlockSignature {
    static let topLevelSignatureSentinel: UInt32 = UInt32.max

    var isTypeIndex: Bool
    var singleType: WasmTypeInfo
    var typeSignatureIndex: UInt32
    var argumentCount: UInt32
    var returnCount: UInt32
    var hasReturnedV128: Bool

    @inline(always)
    init(singleType: WasmTypeInfo) {
        self.isTypeIndex = false
        self.singleType = singleType
        self.typeSignatureIndex = 0
        self.argumentCount = 0
        self.returnCount = singleType.isVoid ? 0 : 1
        self.hasReturnedV128 = singleType.isV128
    }

    @inline(always)
    init(typeSignatureIndex: UInt32, argumentCount: UInt32, returnCount: UInt32, hasReturnedV128: Bool) {
        self.isTypeIndex = true
        self.singleType = .void
        self.typeSignatureIndex = typeSignatureIndex
        self.argumentCount = argumentCount
        self.returnCount = returnCount
        self.hasReturnedV128 = hasReturnedV128
    }

    private init(zeroPlaceholder: ()) {
        self.isTypeIndex = false
        self.singleType = .zeroPlaceholder
        self.typeSignatureIndex = 0
        self.argumentCount = 0
        self.returnCount = 0
        self.hasReturnedV128 = false
    }

    static let zeroPlaceholder = WasmBlockSignature(zeroPlaceholder: ())

    @inline(always)
    func argumentType(_ index: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmTypeInfo {
        if typeSignatureIndex == Self.topLevelSignatureSentinel {
            return sink.functionSignatureArgumentType(index)
        }
        return sink.rttArgumentType(typeSignatureIndex, index)
    }

    @inline(always)
    func returnType(_ index: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmTypeInfo {
        if !isTypeIndex {
            return singleType
        }
        if typeSignatureIndex == Self.topLevelSignatureSentinel {
            return sink.functionSignatureReturnType(index)
        }
        return sink.rttReturnType(typeSignatureIndex, index)
    }

    @inline(always)
    func packForEvent() -> (UInt32, UInt64) {
        if isTypeIndex {
            return (0x100, UInt64(typeSignatureIndex))
        }
        return (0, singleType.packU64())
    }
}

struct WasmControlEntry {
    static let zeroPlaceholder = WasmControlEntry(
        blockKind: .if,
        signature: .zeroPlaceholder,
        enclosedStackBegin: 0,
        localInitStackHeight: 0,
        elseSaveStart: 0,
        elseSaveCount: 0
    )

    var blockKind: WasmBlockKind
    var signature: WasmBlockSignature
    var enclosedStackBegin: Int
    var localInitStackHeight: Int
    var elseSaveStart: UInt32
    var elseSaveCount: UInt32

    @inline(always)
    var branchTargetArity: UInt32 {
        blockKind == .loop ? signature.argumentCount : signature.returnCount
    }

    @inline(always)
    func branchTargetType(_ index: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmTypeInfo {
        if blockKind == .loop {
            return signature.argumentType(index, sink: &sink)
        }
        return signature.returnType(index, sink: &sink)
    }

    @inline(always)
    var isIf: Bool { blockKind == .if }
    @inline(always)
    var isTry: Bool { blockKind == .try }
    @inline(always)
    var isCatch: Bool { blockKind == .catch }
    @inline(always)
    var isTryOrCatch: Bool { blockKind == .try || blockKind == .catch }
    @inline(always)
    var isAnyCatch: Bool { blockKind == .catch || blockKind == .catchAll }
    @inline(always)
    var isTopLevel: Bool { blockKind == .topLevel }
}

// MARK: - Opcode Constants

enum WasmOpcode {
    static let unreachable: UInt8 = 0x00
    static let nop: UInt8 = 0x01
    static let block: UInt8 = 0x02
    static let loop: UInt8 = 0x03
    static let `if`: UInt8 = 0x04
    static let `else`: UInt8 = 0x05
    static let `try`: UInt8 = 0x06
    static let `catch`: UInt8 = 0x07
    static let `throw`: UInt8 = 0x08
    static let rethrow: UInt8 = 0x09
    static let throwRef: UInt8 = 0x0A
    static let end: UInt8 = 0x0B
    static let br: UInt8 = 0x0C
    static let brIf: UInt8 = 0x0D
    static let brTable: UInt8 = 0x0E
    static let `return`: UInt8 = 0x0F
    static let call: UInt8 = 0x10
    static let callIndirect: UInt8 = 0x11
    static let tailCall: UInt8 = 0x12
    static let tailCallIndirect: UInt8 = 0x13
    static let callRef: UInt8 = 0x14
    static let tailCallRef: UInt8 = 0x15
    static let delegate: UInt8 = 0x18
    static let catchAll: UInt8 = 0x19
    static let drop: UInt8 = 0x1A
    static let select: UInt8 = 0x1B
    static let annotatedSelect: UInt8 = 0x1C
    static let tryTable: UInt8 = 0x1F
    static let getLocal: UInt8 = 0x20
    static let setLocal: UInt8 = 0x21
    static let teeLocal: UInt8 = 0x22
    static let getGlobal: UInt8 = 0x23
    static let setGlobal: UInt8 = 0x24
    static let tableGet: UInt8 = 0x25
    static let tableSet: UInt8 = 0x26
    static let currentMemory: UInt8 = 0x3F
    static let growMemory: UInt8 = 0x40
    static let i32Const: UInt8 = 0x41
    static let i64Const: UInt8 = 0x42
    static let f32Const: UInt8 = 0x43
    static let f64Const: UInt8 = 0x44
    static let refNull: UInt8 = 0xD0
    static let refIsNull: UInt8 = 0xD1
    static let refFunc: UInt8 = 0xD2
    static let refEq: UInt8 = 0xD3
    static let refAsNonNull: UInt8 = 0xD4
    static let brOnNull: UInt8 = 0xD5
    static let brOnNonNull: UInt8 = 0xD6
    static let extGC: UInt8 = 0xFB
    static let ext1: UInt8 = 0xFC
    static let extSIMD: UInt8 = 0xFD
    static let extAtomic: UInt8 = 0xFE

    @inline(always)
    static func isValid(_ op: UInt8) -> Bool {
        switch op {
        case 0x00...0x15, 0x18...0x1C, 0x1F...0x26, 0x28...0xC4, 0xD0...0xD6, 0xFB...0xFE:
            return true
        default:
            return false
        }
    }

    @inline(always)
    static func memoryLog2Alignment(_ op: UInt8) -> UInt32 {
        switch op {
        case 0x2C, 0x2D, 0x30, 0x31, 0x3A, 0x3C: return 0
        case 0x2E, 0x2F, 0x32, 0x33, 0x3B, 0x3D: return 1
        case 0x28, 0x2A, 0x34, 0x35, 0x36, 0x38, 0x3E: return 2
        case 0x29, 0x2B, 0x37, 0x39: return 3
        default: return 0
        }
    }
}

enum WasmExt1Opcode {
    static let i32TruncSatF32S: UInt32 = 0
    static let i32TruncSatF32U: UInt32 = 1
    static let i32TruncSatF64S: UInt32 = 2
    static let i32TruncSatF64U: UInt32 = 3
    static let i64TruncSatF32S: UInt32 = 4
    static let i64TruncSatF32U: UInt32 = 5
    static let i64TruncSatF64S: UInt32 = 6
    static let i64TruncSatF64U: UInt32 = 7
    static let memoryInit: UInt32 = 8
    static let dataDrop: UInt32 = 9
    static let memoryCopy: UInt32 = 10
    static let memoryFill: UInt32 = 11
    static let tableInit: UInt32 = 12
    static let elemDrop: UInt32 = 13
    static let tableCopy: UInt32 = 14
    static let tableGrow: UInt32 = 15
    static let tableSize: UInt32 = 16
    static let tableFill: UInt32 = 17
    static let i64Add128: UInt32 = 19
    static let i64Sub128: UInt32 = 20
    static let i64MulWideS: UInt32 = 21
    static let i64MulWideU: UInt32 = 22
}

// MARK: - Inline Expression, Control, and Local Stacks

struct InlineExprStack: ~Copyable {
    private var inline: InlineArray<16, WasmTypedExpr>
    private var spill: UniqueArray<WasmTypedExpr>
    var count: Int

    @inline(always)
    init() {
        self.inline = InlineArray(repeating: .zeroPlaceholder)
        self.spill = UniqueArray()
        self.count = 0
    }

    @inline(always)
    var isEmpty: Bool { count == 0 }

    @inline(always)
    mutating func reserveCapacity(_ total: Int) {
        if total > 16 {
            // total > 16 guarantees subtraction cannot underflow.
            spill.reserveCapacity(total &- 16)
        }
    }

    @inline(never)
    private mutating func appendSpill(_ value: WasmTypedExpr) {
        spill.append(value)
    }

    @inline(never)
    private mutating func removeLastSpill() -> WasmTypedExpr {
        spill.removeLast()
    }

    @inline(never)
    private mutating func removeLastDropSpill(_ oldCount: Int, _ newCount: Int) {
        // newCount > 16 in the non-zero branch, and spillKeep <= spill.count.
        let spillKeep = newCount > 16 ? (newCount &- 16) : 0
        let spillDrop = spill.count &- spillKeep
        if spillDrop > 0 {
            spill.removeLast(spillDrop)
        }
    }

    @inline(always)
    mutating func push(_ value: WasmTypedExpr) {
        let index = count
        if index < 16 {
            inline[index] = value
        } else {
            appendSpill(value)
        }
        // Expression stack height is bounded by function size, well below Int.max.
        count = index &+ 1
    }

    @inline(always)
    mutating func removeLast() -> WasmTypedExpr {
        // Callers only pop non-empty expression stack (count >= 1).
        let newCount = count &- 1
        count = newCount
        if newCount < 16 {
            return inline[newCount]
        }
        return removeLastSpill()
    }

    @inline(always)
    mutating func removeLast(_ k: Int) {
        if k <= 0 { return }
        let oldCount = count
        // Callers validate k <= count.
        let newCount = oldCount &- k
        if oldCount > 16 {
            removeLastDropSpill(oldCount, newCount)
        }
        count = newCount
    }

    @inline(always)
    mutating func removeSubrange(_ range: Range<Int>) {
        assert(range.upperBound == count)
        // range.lowerBound <= range.upperBound by Range invariant.
        let drop = range.upperBound &- range.lowerBound
        if drop > 0 {
            removeLast(drop)
        }
    }

    @inline(always)
    mutating func readAt(_ index: Int) -> WasmTypedExpr {
        // index >= 16 in the spill branch, so subtraction cannot underflow.
        index < 16 ? inline[index] : spill[index &- 16]
    }

    @inline(always)
    mutating func setTypeAt(_ index: Int, _ type: WasmTypeInfo) {
        if index < 16 {
            inline[index].type = type
        } else {
            // index >= 16 in the spill branch, so subtraction cannot underflow.
            spill[index &- 16].type = type
        }
    }
}

struct InlineControlStack: ~Copyable {
    private var inline: InlineArray<2, WasmControlEntry>
    private var spill: UniqueArray<WasmControlEntry>
    var count: Int

    @inline(always)
    init() {
        self.inline = InlineArray(repeating: .zeroPlaceholder)
        self.spill = UniqueArray()
        self.count = 0
    }

    @inline(always)
    var isEmpty: Bool { count == 0 }

    @inline(always)
    mutating func lastEntry() -> WasmControlEntry? {
        if count == 0 { return nil }
        // count >= 1, and idx >= 2 in the spill branch.
        let idx = count &- 1
        return idx < 2 ? inline[idx] : spill[idx &- 2]
    }

    @inline(never)
    private mutating func appendSpill(_ value: WasmControlEntry) {
        spill.append(value)
    }

    @inline(never)
    private mutating func removeLastSpill() -> WasmControlEntry {
        spill.removeLast()
    }

    @inline(always)
    mutating func push(_ value: WasmControlEntry) {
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
    mutating func removeLast() -> WasmControlEntry {
        // Callers only pop non-empty control stack (count >= 1).
        let newCount = count &- 1
        count = newCount
        if newCount < 2 {
            return inline[newCount]
        }
        return removeLastSpill()
    }

    @inline(always)
    mutating func readAt(_ index: Int) -> WasmControlEntry {
        // index >= 2 in the spill branch, so subtraction cannot underflow.
        index < 2 ? inline[index] : spill[index &- 2]
    }

    @inline(always)
    mutating func withEntry<R>(at index: Int, _ body: (inout WasmControlEntry) -> R) -> R {
        if index < 2 {
            return body(&inline[index])
        }
        // index >= 2 in the spill branch, so subtraction cannot underflow.
        return body(&spill[index &- 2])
    }
}

struct InlineLocalStack: ~Copyable {
    private var inline: InlineArray<8, WasmTypeInfo>
    private var spill: UniqueArray<WasmTypeInfo>
    var count: Int

    @inline(always)
    init() {
        self.inline = InlineArray(repeating: .zeroPlaceholder)
        self.spill = UniqueArray()
        self.count = 0
    }

    @inline(always)
    mutating func reserveCapacity(_ total: Int) {
        if total > 8 {
            // total > 8 guarantees subtraction cannot underflow.
            spill.reserveCapacity(total &- 8)
        }
    }

    @inline(never)
    private mutating func appendSpill(_ value: WasmTypeInfo) {
        spill.append(value)
    }

    @inline(always)
    mutating func push(_ value: WasmTypeInfo) {
        let index = count
        if index < 8 {
            inline[index] = value
        } else {
            appendSpill(value)
        }
        // Local count is bounded by maxFunctionLocals, well below Int.max.
        count = index &+ 1
    }

    @inline(always)
    mutating func readAt(_ index: Int) -> WasmTypeInfo {
        // index >= 8 in the spill branch, so subtraction cannot underflow.
        index < 8 ? inline[index] : spill[index &- 8]
    }
}

// MARK: - WasmFunctionParser

struct WasmFunctionParser<Consumer: WasmFunctionConsumer & ~Copyable>: ~Copyable, ~Escapable {
    var reader: WasmBinaryReader
    var expressionStack: InlineExprStack
    var currentStackBegin: Int
    var controlStack: InlineControlStack
    var locals: InlineLocalStack
    var localInitStack: UniqueArray<UInt32>
    var localInitFlagsInline: UInt64
    var localInitFlagsSpill: UniqueArray<UInt64>

    let contextInfo: JSC.Wasm.WasmFunctionContextInfo
    var functionSignature: WasmBlockSignature

    var currentOpcode: UInt8
    var currentExtOp: UInt32
    var currentOpcodeStartingOffset: Int
    var unreachableBlocks: UInt32
    var loopIndex: UInt32
    var callProfileIndex: UInt32
    var hasNotifiedUsesSIMD: Bool

    var elseSaveStack: UniqueArray<WasmTypedExpr>

    static func run(
        source: Span<UInt8>,
        contextInfo: JSC.Wasm.WasmFunctionContextInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) -> Bool {
        var parser = WasmFunctionParser(source: source, contextInfo: contextInfo)
        do {
            try parser.parse(consumer: &consumer, sink: &sink)
            try consumer.finish(sink: &sink)
            return true
        } catch {
            // Flush buffered events first so an earlier tier error takes precedence.
            if consumer.flushBeforeError(sink: &sink) {
                parser.reportSwiftError(error.message, sink: &sink)
            }
            return false
        }
    }

    @inline(always)
    @_lifetime(copy source)
    private init(source: Span<UInt8>, contextInfo: JSC.Wasm.WasmFunctionContextInfo) {
        self.reader = WasmBinaryReader(source: source)
        self.expressionStack = InlineExprStack()
        self.currentStackBegin = 0
        self.controlStack = InlineControlStack()
        self.locals = InlineLocalStack()
        self.localInitStack = UniqueArray()
        self.localInitFlagsInline = 0
        self.localInitFlagsSpill = UniqueArray()
        self.contextInfo = contextInfo
        self.functionSignature = WasmBlockSignature(singleType: .void)
        self.currentOpcode = 0
        self.currentExtOp = 0
        self.currentOpcodeStartingOffset = 0
        self.unreachableBlocks = 0
        self.loopIndex = 0
        self.callProfileIndex = 0
        self.hasNotifiedUsesSIMD = false
        self.elseSaveStack = UniqueArray()
    }

    // MARK: - Context Flag Helpers

    @inline(always)
    var shouldFuseBranchCompare: Bool {
        (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagShouldFuseBranchCompare.rawValue)) != 0
    }
    @inline(always)
    var validateFunctionBodySize: Bool {
        (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagValidateFunctionBodySize.rawValue)) != 0
    }
    @inline(always)
    var useWasmSIMD: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagUseWasmSIMD.rawValue)) != 0 }
    @inline(always)
    var useWasmRelaxedSIMD: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagUseWasmRelaxedSIMD.rawValue)) != 0 }
    @inline(always)
    var hasB3JIT: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagHasB3JIT.rawValue)) != 0 }
    @inline(always)
    var useWasmTailCalls: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagUseWasmTailCalls.rawValue)) != 0 }
    @inline(always)
    var useWasmWideArithmetic: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagUseWasmWideArithmetic.rawValue)) != 0 }
    @inline(always)
    var dumpOpcodeStatistics: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagDumpOpcodeStatistics.rawValue)) != 0 }
    @inline(always)
    var crashOnFailedValidate: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagCrashOnFailedValidate.rawValue)) != 0 }
    @inline(always)
    var memory0Is64: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagMemory0Is64.rawValue)) != 0 }
    @inline(always)
    var functionSignatureIsFunction: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagSigIsFunction.rawValue)) != 0 }
    @inline(always)
    var functionSignatureHasV128: Bool { (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagSigHasV128.rawValue)) != 0 }
    @inline(always)
    var functionSignatureHasReturnedV128: Bool {
        (contextInfo.flags & UInt32(JSC.Wasm.WasmFunctionContextFlagSigHasReturnedV128.rawValue)) != 0
    }

    @inline(always)
    mutating func memoryIs64(_ memoryIndex: UInt8, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool {
        memoryIndex == 0 ? memory0Is64 : (sink.indexSpaceQuery(3, UInt32(memoryIndex)) != 0)
    }

    @inline(always)
    mutating func notifyUsesSIMD(consumer: inout Consumer) throws(WasmFunctionParseError) {
        if !hasNotifiedUsesSIMD {
            hasNotifiedUsesSIMD = true
            try consumer.onNotifyUsesSIMD()
        }
    }

    private mutating func reportSwiftError(_ message: Swift.String, sink: inout JSC.Wasm.WasmFunctionSinkFacade) {
        let utf8 = Array(message.utf8)
        if !utf8.isEmpty {
            sink.setSwiftError(utf8.span)
        }
    }

    // MARK: - Expression Stack & Error Helpers

    @inline(always)
    var currentSliceCount: Int {
        // currentStackBegin <= expressionStack.count is maintained by all block transitions.
        expressionStack.count &- currentStackBegin
    }

    @inline(never)
    mutating func throwEmptyStack(_ what: StaticString) -> WasmFunctionParseError {
        fail("can't pop empty stack in \(what)")
    }

    @inline(never)
    mutating func throwEmptyStackString(_ what: Swift.String) -> WasmFunctionParseError {
        fail("can't pop empty stack in \(what)")
    }

    @inline(always)
    mutating func popExpr(_ what: StaticString = "") throws(WasmFunctionParseError) -> WasmTypedExpr {
        if expressionStack.count == currentStackBegin {
            throw throwEmptyStack(what)
        }
        return expressionStack.removeLast()
    }

    @inline(always)
    mutating func popExpr(_ what: Swift.String) throws(WasmFunctionParseError) -> WasmTypedExpr {
        if expressionStack.count == currentStackBegin {
            throw throwEmptyStackString(what)
        }
        return expressionStack.removeLast()
    }

    @inline(always)
    mutating func unify(_ expected: WasmTypeInfo) throws(WasmFunctionParseError) {
        let expr = try popExpr("unify")
        if expr.type != expected {
            throw fail("type mismatch")
        }
    }

    @inline(never)
    mutating func fail(_ message: Swift.String) -> WasmFunctionParseError {
        WasmFunctionParseError(message: "WebAssembly.Module doesn't parse at byte \(reader.offset): \(message)")
    }

    @inline(never)
    mutating func validationFail(_ message: Swift.String, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmFunctionParseError {
        if crashOnFailedValidate {
            sink.breakpointTrapIfValidateCrashEnabled()
        }
        return WasmFunctionParseError(message: "WebAssembly.Module doesn't validate: \(message)")
    }

    @inline(always)
    mutating func isSubtype(_ sub: WasmTypeInfo, _ sup: WasmTypeInfo, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool {
        if sub == sup {
            return true
        }
        if !sub.isRefType || !sup.isRefType {
            return false
        }
        if sub.isNullable && !sup.isNullable {
            return false
        }
        if sub.rttHandle == 0 && sup.rttHandle == 0 {
            let subH = sub.heapKind
            let supH = sup.heapKind
            if subH == supH {
                return true
            }
            switch subH {
            case WasmTypeKind.noneref.rawValue:
                return supH == WasmTypeKind.anyref.rawValue || supH == WasmTypeKind.eqref.rawValue
                    || supH == WasmTypeKind.i31ref.rawValue || supH == WasmTypeKind.structref.rawValue
                    || supH == WasmTypeKind.arrayref.rawValue
            case WasmTypeKind.nofuncref.rawValue:
                return supH == WasmTypeKind.funcref.rawValue
            case WasmTypeKind.noexternref.rawValue:
                return supH == WasmTypeKind.externref.rawValue
            case WasmTypeKind.noexnref.rawValue:
                return supH == WasmTypeKind.exnref.rawValue
            case WasmTypeKind.i31ref.rawValue, WasmTypeKind.structref.rawValue, WasmTypeKind.arrayref.rawValue:
                return supH == WasmTypeKind.eqref.rawValue || supH == WasmTypeKind.anyref.rawValue
            case WasmTypeKind.eqref.rawValue:
                return supH == WasmTypeKind.anyref.rawValue
            default:
                return false
            }
        }
        if sub.rttHandle == sup.rttHandle {
            return true
        }
        return sink.isSubtype(sub, sup)
    }

    @inline(never)
    private mutating func readFormatBuffer(length: Int, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Swift.String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(length)
        var i = 0
        while i < length {
            bytes.append(sink.formatBufferByte(i))
            i &+= 1
        }
        return Swift.String(decoding: bytes, as: UTF8.self)
    }

    @inline(never)
    mutating func formatType(_ type: WasmTypeInfo, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Swift.String {
        if type.isRefType {
            if type.rttHandle == 0 {
                let nullPrefix = type.isNullable ? "null " : ""
                let heapName: Swift.String
                switch type.heapKind {
                case WasmTypeKind.funcref.rawValue: heapName = "func"
                case WasmTypeKind.externref.rawValue: heapName = "extern"
                case WasmTypeKind.anyref.rawValue: heapName = "any"
                case WasmTypeKind.eqref.rawValue: heapName = "eq"
                case WasmTypeKind.i31ref.rawValue: heapName = "i31"
                case WasmTypeKind.structref.rawValue: heapName = "struct"
                case WasmTypeKind.arrayref.rawValue: heapName = "array"
                case WasmTypeKind.exnref.rawValue: heapName = "exn"
                case WasmTypeKind.noexnref.rawValue: heapName = "noexn"
                case WasmTypeKind.nofuncref.rawValue: heapName = "nofunc"
                case WasmTypeKind.noexternref.rawValue: heapName = "noextern"
                case WasmTypeKind.noneref.rawValue: heapName = "none"
                default: heapName = WasmTypeKind.name(of: type.heapKind)
                }
                return "(ref \(nullPrefix)\(heapName))"
            }
            let length = sink.formatError(0, 0, type.packU64())
            return readFormatBuffer(length: length, sink: &sink)
        }
        return WasmTypeKind.name(of: type.kind)
    }

    @inline(never)
    mutating func formatTypeKind(_ type: WasmTypeInfo) -> Swift.String {
        WasmTypeKind(rawValue: type.kind)?.displayName ?? ""
    }

    @inline(never)
    mutating func formatBlockSignature(_ signature: WasmBlockSignature, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Swift.String {
        let (header, payload) = signature.packForEvent()
        let length = sink.formatError(1, header, payload)
        return readFormatBuffer(length: length, sink: &sink)
    }

    @inline(never)
    mutating func formatOpcode(_ opcode: UInt8, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Swift.String {
        let length = sink.formatError(2, UInt32(opcode), 0)
        return readFormatBuffer(length: length, sink: &sink)
    }

    // MARK: - Local Initialization Tracking

    @inline(always)
    mutating func localIsInitialized(_ index: UInt32) -> Bool {
        let bitMask: UInt64 = 1 &<< (index & 63)
        if index < 64 {
            return (localInitFlagsInline & bitMask) != 0
        }
        return (localInitFlagsSpill[Int((index &- 64) >> 6)] & bitMask) != 0
    }

    @inline(always)
    mutating func setLocalInitializedFlag(_ index: UInt32) {
        let bitMask: UInt64 = 1 &<< (index & 63)
        if index < 64 {
            localInitFlagsInline |= bitMask
        } else {
            localInitFlagsSpill[Int((index &- 64) >> 6)] |= bitMask
        }
    }

    @inline(always)
    mutating func clearLocalInitializedFlag(_ index: UInt32) {
        let bitMask: UInt64 = 1 &<< (index & 63)
        if index < 64 {
            localInitFlagsInline &= ~bitMask
        } else {
            localInitFlagsSpill[Int((index &- 64) >> 6)] &= ~bitMask
        }
    }

    @inline(always)
    mutating func pushLocalInitialized(_ index: UInt32, type localType: WasmTypeInfo) {
        if !localType.isDefaultable && !localIsInitialized(index) {
            localInitStack.append(index)
            setLocalInitializedFlag(index)
        }
    }

    @inline(always)
    mutating func resetLocalInitStackToHeight(_ height: Int) {
        while localInitStack.count > height {
            clearLocalInitializedFlag(localInitStack.removeLast())
        }
    }

    @inline(always)
    mutating func checkLocalInitialized(
        _ index: UInt32,
        type localType: WasmTypeInfo,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if localType.isDefaultable {
            return
        }
        if !localIsInitialized(index) {
            throw validationFail("non-defaultable function local \(index) is accessed before initialization", sink: &sink)
        }
    }

    // MARK: - Top-Level Entry Methods

    private mutating func parse(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if !functionSignatureIsFunction {
            throw fail("type signature was not a function signature")
        }

        let argCount = contextInfo.functionSignatureArgumentCount
        let retCount = contextInfo.functionSignatureReturnCount
        let hasRetV128 = functionSignatureHasReturnedV128
        functionSignature = WasmBlockSignature(
            typeSignatureIndex: WasmBlockSignature.topLevelSignatureSentinel,
            argumentCount: argCount,
            returnCount: retCount,
            hasReturnedV128: hasRetV128
        )

        if functionSignatureHasV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onAddArguments(argumentCount: argCount, sink: &sink)

        guard let localGroupsCount = reader.parseVarUInt32() else {
            throw fail("can't get local groups count")
        }

        if argCount > 64 {
            // argCount > 64 <= maxFunctionParams, so subtracting 64 and adding 63 cannot overflow.
            let argSpillWords = Int(((argCount &- 64) &+ 63) >> 6)
            localInitFlagsSpill = UniqueArray(repeating: 0, count: argSpillWords)
        }
        locals.reserveCapacity(Int(argCount))
        var argIdx: UInt32 = 0
        while argIdx < argCount {
            let argType = sink.functionSignatureArgumentType(argIdx)
            locals.push(argType)
            if !argType.isDefaultable {
                setLocalInitializedFlag(argIdx)
            }
            // argIdx < argCount <= maxFunctionParams, so adding 1 cannot overflow.
            argIdx &+= 1
        }

        var totalNumberOfLocals = UInt64(argCount)
        var totalNonDefaultableLocals: UInt64 = 0
        var groupIdx: UInt32 = 0
        while groupIdx < localGroupsCount {
            guard let numberOfLocals = reader.parseVarUInt32() else {
                throw fail("can't get Function's number of locals in group \(groupIdx)")
            }
            // Both operands fit in UInt64 well below UInt64.max; checked against maxFunctionLocals immediately below.
            totalNumberOfLocals &+= UInt64(numberOfLocals)
            if totalNumberOfLocals > UInt64(contextInfo.maxFunctionLocals) {
                throw fail("Function's number of locals is too big \(totalNumberOfLocals) maximum \(contextInfo.maxFunctionLocals)")
            }
            guard let typeOfLocal = parseValueType(sink: &sink) else {
                throw fail("can't get Function local's type in group \(groupIdx)")
            }
            if !typeOfLocal.isDefaultable {
                // Bounded by localGroupsCount <= maxFunctionLocals.
                totalNonDefaultableLocals &+= 1
            }
            if typeOfLocal.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }

            locals.reserveCapacity(Int(totalNumberOfLocals))
            var k: UInt32 = 0
            while k < numberOfLocals {
                locals.push(typeOfLocal)
                // k < numberOfLocals <= maxFunctionLocals.
                k &+= 1
            }

            try consumer.onAddLocal(type: typeOfLocal, count: numberOfLocals)
            try consumer.flushIfNeeded(sink: &sink)
            // groupIdx < localGroupsCount <= UInt32.max.
            groupIdx &+= 1
        }

        if totalNonDefaultableLocals > 0 {
            localInitStack.reserveCapacity(Int(totalNonDefaultableLocals))
        }
        if totalNumberOfLocals > 64 {
            // totalNumberOfLocals > 64 <= maxFunctionLocals, so subtracting 64 and adding 63 cannot overflow.
            let spillWords = Int(((totalNumberOfLocals &- 64) &+ 63) >> 6)
            if spillWords > localInitFlagsSpill.count {
                localInitFlagsSpill.reserveCapacity(spillWords)
                while localInitFlagsSpill.count < spillWords {
                    localInitFlagsSpill.append(0)
                }
            }
        }

        try consumer.onDidFinishParsingLocals(
            totalNonDefaultableLocals: UInt32(truncatingIfNeeded: totalNonDefaultableLocals),
            bytecodeOffset: reader.offset
        )
        try consumer.flushIfNeeded(sink: &sink)

        try parseBody(consumer: &consumer, sink: &sink)
    }

    mutating func parseBody(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        controlStack.push(
            WasmControlEntry(
                blockKind: .topLevel,
                signature: functionSignature,
                enclosedStackBegin: 0,
                localInitStackHeight: 0,
                elseSaveStart: 0,
                elseSaveCount: 0
            )
        )
        try consumer.onAddTopLevel(signature: functionSignature)

        while !controlStack.isEmpty {
            currentOpcodeStartingOffset = reader.offset
            guard let op = reader.parseUInt8() else {
                throw fail("can't decode opcode")
            }
            currentOpcode = op
            currentExtOp = 0
            if dumpOpcodeStatistics {
                if !WasmOpcode.isValid(op) {
                    throw fail("invalid opcode \(op)")
                }
                sink.incrementOpcodeCount(op)
            }

            if unreachableBlocks != 0 {
                try parseUnreachableExpression(consumer: &consumer, sink: &sink)
            } else {
                switch op {
                case WasmOpcode.i32Const:
                    guard let constant = reader.parseVarInt32() else {
                        throw fail("can't parse 32-bit constant")
                    }
                    try consumer.onConst(
                        opcode: op,
                        rawBits: UInt64(UInt32(bitPattern: constant)),
                        startOffset: currentOpcodeStartingOffset,
                        endOffset: reader.offset
                    )
                    expressionStack.push(WasmTypedExpr(type: .i32))
                case WasmOpcode.i64Const:
                    guard let constant = reader.parseVarInt64() else {
                        throw fail("can't parse 64-bit constant")
                    }
                    try consumer.onConst(
                        opcode: op,
                        rawBits: UInt64(bitPattern: constant),
                        startOffset: currentOpcodeStartingOffset,
                        endOffset: reader.offset
                    )
                    expressionStack.push(WasmTypedExpr(type: .i64))
                case WasmOpcode.getLocal:
                    let index = try parseIndexForLocal(sink: &sink)
                    let localType = locals.readAt(Int(index))
                    try checkLocalInitialized(index, type: localType, sink: &sink)
                    try consumer.onGetLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
                    expressionStack.push(WasmTypedExpr(type: localType))
                case WasmOpcode.setLocal:
                    let index = try parseIndexForLocal(sink: &sink)
                    let localType = locals.readAt(Int(index))
                    pushLocalInitialized(index, type: localType)
                    let value = try popExpr("set_local")
                    if !isSubtype(value.type, localType, sink: &sink) {
                        throw validationFail(
                            "set_local to type \(formatType(value.type, sink: &sink)) expected \(formatType(localType, sink: &sink))",
                            sink: &sink
                        )
                    }
                    try consumer.onSetLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
                case WasmOpcode.teeLocal:
                    let index = try parseIndexForLocal(sink: &sink)
                    let localType = locals.readAt(Int(index))
                    pushLocalInitialized(index, type: localType)
                    if currentSliceCount == 0 {
                        throw throwEmptyStack("tee_local")
                    }
                    // currentSliceCount > 0 guarantees expressionStack.count >= 1.
                    let value = expressionStack.readAt(expressionStack.count &- 1)
                    if !isSubtype(value.type, localType, sink: &sink) {
                        throw validationFail(
                            "tee_local to type \(formatType(value.type, sink: &sink)) expected \(formatType(localType, sink: &sink))",
                            sink: &sink
                        )
                    }
                    try consumer.onTeeLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
                case 0x6A...0x78:
                    try binaryCase(returnType: .i32, lhsType: .i32, rhsType: .i32, consumer: &consumer, sink: &sink)
                case 0x7C...0x8A:
                    try binaryCase(returnType: .i64, lhsType: .i64, rhsType: .i64, consumer: &consumer, sink: &sink)
                case 0x45:
                    try unaryCompareCase(returnType: .i32, operandType: .i32, consumer: &consumer, sink: &sink)
                case 0x46...0x4F:
                    try binaryCompareCase(returnType: .i32, lhsType: .i32, rhsType: .i32, consumer: &consumer, sink: &sink)
                case 0x50:
                    try unaryCompareCase(returnType: .i32, operandType: .i64, consumer: &consumer, sink: &sink)
                case 0x51...0x5A:
                    try binaryCompareCase(returnType: .i32, lhsType: .i64, rhsType: .i64, consumer: &consumer, sink: &sink)
                case 0x28, 0x2C, 0x2D, 0x2E, 0x2F:
                    try parseLoad(memoryType: .i32, consumer: &consumer, sink: &sink)
                case 0x29, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35:
                    try parseLoad(memoryType: .i64, consumer: &consumer, sink: &sink)
                case 0x36, 0x3A, 0x3B:
                    try parseStore(memoryType: .i32, consumer: &consumer, sink: &sink)
                case 0x37, 0x3C, 0x3D, 0x3E:
                    try parseStore(memoryType: .i64, consumer: &consumer, sink: &sink)
                case WasmOpcode.block, WasmOpcode.loop, WasmOpcode.if, WasmOpcode.else,
                    WasmOpcode.try, WasmOpcode.catch, WasmOpcode.catchAll, WasmOpcode.tryTable,
                    WasmOpcode.delegate, WasmOpcode.throw, WasmOpcode.throwRef, WasmOpcode.rethrow,
                    WasmOpcode.br, WasmOpcode.brIf, WasmOpcode.brTable, WasmOpcode.return,
                    WasmOpcode.end, WasmOpcode.unreachable, WasmOpcode.drop, WasmOpcode.nop:
                    try parseControlOrExceptionExpression(consumer: &consumer, sink: &sink)
                case WasmOpcode.extSIMD:
                    try parseSIMDExpression(consumer: &consumer, sink: &sink)
                case WasmOpcode.extGC:
                    try parseGCExpression(consumer: &consumer, sink: &sink)
                case WasmOpcode.extAtomic:
                    try parseAtomicExpression(consumer: &consumer, sink: &sink)
                case WasmOpcode.ext1:
                    try parseExt1Expression(consumer: &consumer, sink: &sink)
                default:
                    try parseExpression(consumer: &consumer, sink: &sink)
                }
            }
            consumer.onDidParseOpcode(
                opcode: currentOpcode,
                extOpcode: currentExtOp,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                isReachable: unreachableBlocks == 0,
                stackHeight: expressionStack.count
            )
            try consumer.flushIfNeeded(sink: &sink)
        }

        if validateFunctionBodySize && reader.offset != reader.source.count {
            throw fail("function body size doesn't match the expected size")
        }
        try consumer.onEndTopLevel(endOffset: reader.offset, numCallProfiles: callProfileIndex, sink: &sink)
    }

    // MARK: - Control & Validation Helpers

    @inline(always)
    mutating func parentEntryBegin() -> Int {
        controlStack.lastEntry()?.enclosedStackBegin ?? 0
    }

    @inline(always)
    mutating func switchToBlock(kind: WasmBlockKind, signature: WasmBlockSignature, argumentCount: UInt32) {
        // argumentCount <= currentSliceCount <= expressionStack.count was validated by checkArgumentsAndWiden.
        let newBegin = expressionStack.count &- Int(argumentCount)
        let saveStart = UInt32(elseSaveStack.count)
        let saveCount: UInt32
        if kind == .if && argumentCount > 0 {
            saveCount = argumentCount
            saveElseStack(from: newBegin, to: expressionStack.count)
        } else {
            saveCount = 0
        }
        controlStack.push(
            WasmControlEntry(
                blockKind: kind,
                signature: signature,
                enclosedStackBegin: newBegin,
                localInitStackHeight: localInitStack.count,
                elseSaveStart: saveStart,
                elseSaveCount: saveCount
            )
        )
        currentStackBegin = newBegin
    }

    @inline(never)
    private mutating func saveElseStack(from start: Int, to end: Int) {
        elseSaveStack.reserveCapacity(elseSaveStack.count &+ (end &- start))
        var i = start
        while i < end {
            elseSaveStack.append(expressionStack.readAt(i))
            i &+= 1
        }
    }

    @inline(always)
    mutating func restoreElseSave(_ entry: WasmControlEntry) {
        if entry.elseSaveCount > 0 {
            restoreElseSaveSlow(start: Int(entry.elseSaveStart), count: Int(entry.elseSaveCount))
        }
    }

    @inline(never)
    private mutating func restoreElseSaveSlow(start: Int, count: Int) {
        expressionStack.reserveCapacity(expressionStack.count &+ count)
        var i = 0
        while i < count {
            expressionStack.push(elseSaveStack[start &+ i])
            i &+= 1
        }
        elseSaveStack.removeLast(count)
    }

    mutating func checkBranchTarget(
        _ target: WasmControlEntry,
        isConditional: Bool,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arity = target.branchTargetArity
        if arity == 0 {
            return
        }
        let sliceSize = currentSliceCount
        if sliceSize < Int(arity) {
            let prefix = target.isTopLevel ? "branch out of function" : "branch to block"
            let sigText = formatBlockSignature(target.signature, sink: &sink)
            throw validationFail(
                "\(prefix) on expression stack of size \(sliceSize), but block, \(sigText) expects \(arity) values",
                sink: &sink
            )
        }
        // sliceSize >= arity guarantees expressionStack.count >= arity.
        let base = expressionStack.count &- Int(arity)
        var i: UInt32 = 0
        while i < arity {
            let expectedType = target.branchTargetType(i, sink: &sink)
            let slotIndex = base &+ Int(i)
            let actualType = expressionStack.readAt(slotIndex).type
            if !isSubtype(actualType, expectedType, sink: &sink) {
                throw validationFail(
                    "branch's stack type is not a subtype of block's type branch target type. Stack value has type \(formatType(actualType, sink: &sink)) but branch target expects a value of \(formatType(expectedType, sink: &sink)) at index \(i)",
                    sink: &sink
                )
            }
            if isConditional {
                expressionStack.setTypeAt(slotIndex, expectedType)
            }
            // i < arity.
            i &+= 1
        }
    }

    mutating func checkArgumentsAndWiden(
        _ signature: WasmBlockSignature,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let argCount = signature.argumentCount
        let sliceSize = currentSliceCount
        if sliceSize < Int(argCount) {
            throw validationFail(
                "Too few values on stack for block. Block expects \(argCount), but only \(sliceSize) were present. Block has signature: \(formatBlockSignature(signature, sink: &sink))",
                sink: &sink
            )
        }
        // sliceSize >= argCount guarantees expressionStack.count >= argCount.
        let base = expressionStack.count &- Int(argCount)
        var i: UInt32 = 0
        while i < argCount {
            let expectedType = signature.argumentType(i, sink: &sink)
            let slotIndex = base &+ Int(i)
            let actualType = expressionStack.readAt(slotIndex).type
            if !isSubtype(actualType, expectedType, sink: &sink) {
                throw validationFail(
                    "Block expects the argument at index \(i) to be \(formatType(expectedType, sink: &sink)) but argument has type \(formatType(actualType, sink: &sink))",
                    sink: &sink
                )
            }
            expressionStack.setTypeAt(slotIndex, expectedType)
            // i < argCount.
            i &+= 1
        }
    }

    mutating func checkResultsAndWiden(
        _ signature: WasmBlockSignature,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let sliceSize = currentSliceCount
        if Int(signature.returnCount) != sliceSize {
            throw validationFail(
                " block with type: \(formatBlockSignature(signature, sink: &sink)) returns: \(signature.returnCount) but stack has: \(sliceSize) values",
                sink: &sink
            )
        }
        var i: UInt32 = 0
        while i < signature.returnCount {
            let expectedType = signature.returnType(i, sink: &sink)
            let slotIndex = currentStackBegin &+ Int(i)
            let actualType = expressionStack.readAt(slotIndex).type
            if !isSubtype(actualType, expectedType, sink: &sink) {
                throw validationFail(
                    "control flow returns with unexpected type. \(formatType(actualType, sink: &sink)) is not a \(formatType(expectedType, sink: &sink))",
                    sink: &sink
                )
            }
            expressionStack.setTypeAt(slotIndex, expectedType)
            // i < signature.returnCount.
            i &+= 1
        }
    }

    // MARK: - Immediate & Type Decoders

    mutating func parseHeapType(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Int32? {
        guard let heapType = reader.parseVarInt32() else {
            return nil
        }
        if heapType < 0 {
            return wasmIsValidHeapTypeKind(heapType) ? heapType : nil
        }
        guard UInt32(heapType) < contextInfo.typeCount else {
            return nil
        }
        return heapType
    }

    mutating func parseValueType(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmTypeInfo? {
        guard let kind = reader.parseInt7(), WasmTypeKind.isValidTypeKind(kind) else {
            return nil
        }
        let type: WasmTypeInfo
        if wasmIsValidHeapTypeKind(Int32(kind)) {
            type = WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: kind)
        } else if kind == WasmTypeKind.reference.rawValue || kind == WasmTypeKind.refNull.rawValue {
            guard let heapType = parseHeapType(sink: &sink) else {
                return nil
            }
            if heapType < 0 {
                type = WasmTypeInfo(abstractRef: kind, heapKind: Int8(truncatingIfNeeded: heapType))
            } else {
                type = WasmTypeInfo(concreteRef: kind, rttHandle: sink.rttCanonicalHandle(UInt32(heapType)))
            }
        } else {
            type = WasmTypeInfo(primitive: kind)
        }
        guard type.isValueType(useSIMD: useWasmSIMD) else {
            return nil
        }
        return type
    }

    mutating func parseBlockSignature(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> WasmBlockSignature {
        if let kindByte = reader.peekInt7(), WasmTypeKind.isValidTypeKind(kindByte) {
            if wasmIsValidHeapTypeKind(Int32(kindByte)) || kindByte == WasmTypeKind.reference.rawValue
                || kindByte == WasmTypeKind.refNull.rawValue
            {
                guard let resultType = parseValueType(sink: &sink) else {
                    throw fail("result type of block is not a valid ref type")
                }
                return WasmBlockSignature(singleType: resultType)
            }
            let type = WasmTypeInfo(primitive: kindByte)
            if !(type.isValueType(useSIMD: useWasmSIMD) || type.isVoid) {
                throw fail("result type of block: \(formatType(type, sink: &sink)) is not a value type or Void")
            }
            _ = reader.parseUInt8()
            return WasmBlockSignature(singleType: type)
        }

        guard let index = reader.parseVarInt64() else {
            throw fail("Block-like instruction doesn't return value type but can't decode type section index")
        }
        if index < 0 {
            throw fail("Block-like instruction signature index is negative")
        }
        if UInt64(index) >= UInt64(contextInfo.typeCount) {
            throw fail(
                "Block-like instruction signature index is out of bounds. Index: \(index) type index space: \(contextInfo.typeCount)"
            )
        }
        let typeSigIdx = UInt32(index)
        let summary = sink.rttSummary(typeSigIdx)
        if summary.kind != .Function {
            throw fail("Block-like instruction signature index does not refer to a function type definition")
        }
        return WasmBlockSignature(
            typeSignatureIndex: typeSigIdx,
            argumentCount: summary.countA,
            returnCount: summary.countB,
            hasReturnedV128: summary.hasReturnedV128 != 0
        )
    }

    mutating func parseBlockSignatureAndNotifySIMD(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> WasmBlockSignature {
        let signature = try parseBlockSignature(sink: &sink)
        if signature.hasReturnedV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }
        return signature
    }

    mutating func parseTableIndex(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let tableIndex = reader.parseVarUInt32() else {
            throw fail("can't parse table index")
        }
        if tableIndex >= contextInfo.tableCount {
            throw validationFail("table index \(tableIndex) is invalid, limit is \(contextInfo.tableCount)", sink: &sink)
        }
        return tableIndex
    }

    @inline(always)
    mutating func parseIndexForLocal(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let index = reader.parseVarUInt32() else {
            throw fail("can't get index for local")
        }
        if Int(index) >= locals.count {
            throw validationFail("attempt to use unknown local \(index), the number of locals is \(locals.count)", sink: &sink)
        }
        return index
    }

    mutating func parseIndexForGlobal(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let index = reader.parseVarUInt32() else {
            throw fail("can't get global's index")
        }
        if index >= contextInfo.globalCount {
            throw validationFail("\(index) of unknown global, limit is \(contextInfo.globalCount)", sink: &sink)
        }
        return index
    }

    mutating func parseFunctionIndex() throws(WasmFunctionParseError) -> UInt32 {
        guard let functionIndex = reader.parseVarUInt32() else {
            throw fail("can't parse function index")
        }
        if functionIndex >= contextInfo.functionIndexSpaceSize {
            throw fail("function index \(functionIndex) exceeds function index space \(contextInfo.functionIndexSpaceSize)")
        }
        return functionIndex
    }

    mutating func parseExceptionIndex(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let exceptionIndex = reader.parseVarUInt32() else {
            throw fail("can't parse exception index")
        }
        if exceptionIndex >= contextInfo.exceptionIndexSpaceSize {
            throw validationFail(
                "exception index \(exceptionIndex) is invalid, limit is \(contextInfo.exceptionIndexSpaceSize)",
                sink: &sink
            )
        }
        return exceptionIndex
    }

    mutating func parseBranchTarget(unreachableBlocks: UInt32 = 0) throws(WasmFunctionParseError) -> UInt32 {
        guard let target = reader.parseVarUInt32() else {
            throw fail("can't get br / br_if's target")
        }
        var stackSize = UInt64(controlStack.count)
        if unreachableBlocks != 0 {
            // unreachableBlocks >= 1, so subtracting 1 cannot underflow.
            stackSize &+= UInt64(unreachableBlocks &- 1)
        }
        if UInt64(target) >= stackSize {
            throw fail("br / br_if's target \(target) exceeds control stack size \(stackSize)")
        }
        return target
    }

    mutating func parseDelegateTarget(unreachableBlocks: UInt32) throws(WasmFunctionParseError) -> UInt32 {
        guard let target = reader.parseVarUInt32() else {
            throw fail("can't get delegate target")
        }
        let base = UInt64(controlStack.count)
        let extra = unreachableBlocks != 0 ? UInt64(unreachableBlocks &- 1) : 0
        let total = base &+ extra
        if total == 0 || total > UInt64(UInt32.max) &+ 1 {
            throw fail("invalid control stack size")
        }
        // total >= 1, so subtracting 1 cannot underflow.
        let effectiveSize = UInt32(total &- 1)
        if target >= effectiveSize {
            throw fail("delegate target \(target) exceeds control stack size \(effectiveSize)")
        }
        return target
    }

    mutating func parseElementIndex(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let elementIndex = reader.parseVarUInt32() else {
            throw fail("can't parse element index")
        }
        if elementIndex >= contextInfo.elementCount {
            throw validationFail("element index \(elementIndex) is invalid, limit is \(contextInfo.elementCount)", sink: &sink)
        }
        return elementIndex
    }

    mutating func parseDataSegmentIndex(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt32 {
        guard let dataSegmentIndex = reader.parseVarUInt32() else {
            throw fail("can't parse data segment index")
        }
        if dataSegmentIndex >= contextInfo.dataSegmentsCount {
            throw validationFail(
                "data segment index \(dataSegmentIndex) is invalid, limit is \(contextInfo.dataSegmentsCount)",
                sink: &sink
            )
        }
        return dataSegmentIndex
    }

    mutating func parseMemoryIndex(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) -> UInt8 {
        guard let memoryIndex = reader.parseVarUInt32() else {
            throw fail("can't get memory index")
        }
        if memoryIndex >= contextInfo.memoryCount {
            throw validationFail("memory index \(memoryIndex) is out of range", sink: &sink)
        }
        return UInt8(truncatingIfNeeded: memoryIndex)
    }

    @inline(always)
    mutating func parseMemoryIndexAndFixupAlignment(
        _ alignment: inout UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> UInt8 {
        if alignment < (1 << 6) {
            return 0
        }
        return try parseMemoryIndexAndFixupAlignmentSlow(&alignment, sink: &sink)
    }

    @inline(never)
    private mutating func parseMemoryIndexAndFixupAlignmentSlow(
        _ alignment: inout UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> UInt8 {
        if alignment >= (1 << 7) {
            throw fail("byte alignment immediate \(alignment) is too large")
        }
        alignment &= 0b111111
        return try parseMemoryIndex(sink: &sink)
    }

    @inline(always)
    mutating func parseMemoryOffset(
        memoryIndex: UInt8,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> UInt64 {
        if memoryIndex == 0 && !memory0Is64 {
            let savedOffset = reader.offset
            if let offset32 = reader.parseVarUInt32() {
                return UInt64(offset32)
            }
            reader.rewind(to: savedOffset)
        }
        return try parseMemoryOffsetSlow(memoryIndex: memoryIndex, sink: &sink)
    }

    @inline(never)
    private mutating func parseMemoryOffsetSlow(
        memoryIndex: UInt8,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> UInt64 {
        guard let offset = reader.parseVarUInt64() else {
            throw fail("can't get memory offset")
        }
        if !memoryIs64(memoryIndex, sink: &sink) && offset > UInt64(UInt32.max) {
            throw validationFail("memory offset \(offset) is out of range for an i32 memory", sink: &sink)
        }
        return offset
    }

    mutating func parseImmLaneIdx(_ laneCount: UInt8) throws(WasmFunctionParseError) -> UInt8 {
        guard let result = reader.parseUInt8() else {
            throw fail("Could not parse the lane index immediate byte.")
        }
        if result >= laneCount {
            throw fail("Lane index immediate is too large, saw \(laneCount), expected an ImmLaneIdx\(laneCount)")
        }
        return result
    }

    // MARK: - Scalar & Memory Helpers

    @inline(always)
    mutating func binaryCase(
        returnType: WasmTypeInfo,
        lhsType: WasmTypeInfo,
        rhsType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let right = try popExpr("binary right")
        let left = try popExpr("binary left")
        if left.type != lhsType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) left value type mismatch", sink: &sink)
        }
        if right.type != rhsType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) right value type mismatch", sink: &sink)
        }
        try consumer.onBinaryOp(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: returnType))
    }

    // Fused binary compare+branch/if updates m_currentOpcodeStartingOffset and m_currentOpcode
    // and invokes willParseOpcode()/didParseOpcode() before emitting the fused branch or if.
    @inline(always)
    mutating func binaryCompareCase(
        returnType: WasmTypeInfo,
        lhsType: WasmTypeInfo,
        rhsType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let right = try popExpr("binary right")
        let left = try popExpr("binary left")
        if left.type != lhsType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) left value type mismatch", sink: &sink)
        }
        if right.type != rhsType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) right value type mismatch", sink: &sink)
        }

        if shouldFuseBranchCompare, let nextOpcode = reader.peekUInt8(),
            nextOpcode == WasmOpcode.brIf || nextOpcode == WasmOpcode.if
        {
            try parseFusedBinaryCompare(nextOpcode: nextOpcode, consumer: &consumer, sink: &sink)
            return
        }

        try consumer.onBinaryOp(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: returnType))
    }

    @inline(never)
    private mutating func parseFusedBinaryCompare(
        nextOpcode: UInt8,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if nextOpcode == WasmOpcode.brIf {
            let brIfStartOffset = reader.offset
            _ = reader.parseUInt8()
            let target = try parseBranchTarget()
            // target < controlStack.count verified by parseBranchTarget.
            let targetEntry = controlStack.readAt(controlStack.count &- 1 &- Int(target))
            try checkBranchTarget(targetEntry, isConditional: true, sink: &sink)
            try consumer.onFusedBinaryBranchCompare(
                opcode: currentOpcode,
                targetDepth: target,
                branchStartOffset: brIfStartOffset,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            return
        }
        let ifStartOffset = reader.offset
        _ = reader.parseUInt8()
        let inlineSignature: WasmBlockSignature
        do {
            inlineSignature = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
        } catch {
            throw fail("can't get if's signature")
        }
        let argCount = inlineSignature.argumentCount
        try checkArgumentsAndWiden(inlineSignature, sink: &sink)
        try consumer.onFusedBinaryIfCompare(
            opcode: currentOpcode,
            signature: inlineSignature,
            ifStartOffset: ifStartOffset,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        switchToBlock(kind: .if, signature: inlineSignature, argumentCount: argCount)
    }

    @inline(always)
    mutating func unaryCase(
        returnType: WasmTypeInfo,
        operandType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let value = try popExpr("unary")
        if value.type != operandType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) value type mismatch", sink: &sink)
        }
        try consumer.onUnaryOp(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: returnType))
    }

    // Unlike binaryCompareCase, fused unary compare+branch/if does not advance
    // m_currentOpcodeStartingOffset/m_currentOpcode or emit extra willParseOpcode/didParseOpcode callbacks.
    mutating func unaryCompareCase(
        returnType: WasmTypeInfo,
        operandType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let value = try popExpr("unary")
        if value.type != operandType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) value type mismatch", sink: &sink)
        }

        if shouldFuseBranchCompare, let nextOpcode = reader.peekUInt8() {
            if nextOpcode == WasmOpcode.brIf {
                _ = reader.parseUInt8()
                let target = try parseBranchTarget()
                // target < controlStack.count verified by parseBranchTarget.
                let targetEntry = controlStack.readAt(controlStack.count &- 1 &- Int(target))
                try checkBranchTarget(targetEntry, isConditional: true, sink: &sink)
                try consumer.onFusedUnaryBranchCompare(
                    opcode: currentOpcode,
                    targetDepth: target,
                    startOffset: currentOpcodeStartingOffset,
                    endOffset: reader.offset
                )
                return
            }
            if nextOpcode == WasmOpcode.if {
                _ = reader.parseUInt8()
                let inlineSignature: WasmBlockSignature
                do {
                    inlineSignature = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
                } catch {
                    throw fail("can't get if's signature")
                }
                let argCount = inlineSignature.argumentCount
                try checkArgumentsAndWiden(inlineSignature, sink: &sink)
                try consumer.onFusedUnaryIfCompare(
                    opcode: currentOpcode,
                    signature: inlineSignature,
                    startOffset: currentOpcodeStartingOffset,
                    endOffset: reader.offset
                )
                switchToBlock(kind: .if, signature: inlineSignature, argumentCount: argCount)
                return
            }
        }

        try consumer.onUnaryOp(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: returnType))
    }

    @inline(always)
    mutating func parseLoad(
        memoryType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if contextInfo.memoryCount == 0 {
            throw validationFail("load instruction without memory", sink: &sink)
        }
        guard var alignment = reader.parseVarUInt32() else {
            throw fail("can't get load alignment")
        }
        let memoryIndex = try parseMemoryIndexAndFixupAlignment(&alignment, sink: &sink)
        let naturalLog2 = WasmOpcode.memoryLog2Alignment(currentOpcode)
        if alignment > naturalLog2 {
            throw fail("byte alignment \(UInt64(1) &<< alignment) exceeds load's natural alignment \(UInt64(1) &<< naturalLog2)")
        }
        let offset = try parseMemoryOffset(memoryIndex: memoryIndex, sink: &sink)
        let pointer = try popExpr("load pointer")
        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        if pointer.type.kind != expectedAddrKind {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) pointer type mismatch", sink: &sink)
        }
        try consumer.onLoad(
            opcode: currentOpcode,
            memoryIndex: memoryIndex,
            offset: offset,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: memoryType))
    }

    @inline(always)
    mutating func parseStore(
        memoryType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if contextInfo.memoryCount == 0 {
            throw validationFail("store instruction without memory", sink: &sink)
        }
        guard var alignment = reader.parseVarUInt32() else {
            throw fail("can't get store alignment")
        }
        let memoryIndex = try parseMemoryIndexAndFixupAlignment(&alignment, sink: &sink)
        let naturalLog2 = WasmOpcode.memoryLog2Alignment(currentOpcode)
        if alignment > naturalLog2 {
            throw fail("byte alignment \(UInt64(1) &<< alignment) exceeds store's natural alignment \(UInt64(1) &<< naturalLog2)")
        }
        let offset = try parseMemoryOffset(memoryIndex: memoryIndex, sink: &sink)
        let value = try popExpr("store value")
        let pointer = try popExpr("store pointer")
        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        if pointer.type.kind != expectedAddrKind {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) pointer type mismatch", sink: &sink)
        }
        if value.type != memoryType {
            throw validationFail("\(formatOpcode(currentOpcode, sink: &sink)) value type mismatch", sink: &sink)
        }
        try consumer.onStore(
            opcode: currentOpcode,
            memoryIndex: memoryIndex,
            offset: offset,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    mutating func parseTruncSaturated(
        _ extOp: UInt32,
        returnType: WasmTypeInfo,
        operandType: WasmTypeInfo,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let value = try popExpr("unary")
        if value.type != operandType {
            throw validationFail(
                "trunc-saturated value type mismatch. Expected: \(formatType(operandType, sink: &sink)) but expression stack has \(formatType(value.type, sink: &sink))",
                sink: &sink
            )
        }
        try consumer.onTruncSaturated(extOp: extOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: returnType))
    }

    mutating func parseNestedBlocksEagerly(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> Bool {
        while true {
            guard let kindByte = reader.peekInt7(), WasmTypeKind.isValidTypeKind(kindByte) else {
                return true
            }
            if wasmIsValidHeapTypeKind(Int32(kindByte)) || kindByte == WasmTypeKind.reference.rawValue
                || kindByte == WasmTypeKind.refNull.rawValue
            {
                return true
            }
            let type = WasmTypeInfo(primitive: kindByte)
            if !(type.isVoid || type.isValueType(useSIMD: useWasmSIMD)) {
                return true
            }
            _ = reader.parseUInt8()
            if type.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            let inlineSignature = WasmBlockSignature(singleType: type)
            try consumer.onBlock(
                signature: inlineSignature,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                nextByte: reader.peekUInt8()
            )
            switchToBlock(kind: .block, signature: inlineSignature, argumentCount: 0)
            try consumer.flushIfNeeded(sink: &sink)

            if reader.peekUInt8() == WasmOpcode.block {
                consumer.onDidParseOpcode(
                    opcode: WasmOpcode.block,
                    extOpcode: 0,
                    startOffset: currentOpcodeStartingOffset,
                    endOffset: reader.offset,
                    isReachable: true,
                    stackHeight: expressionStack.count
                )
                currentOpcodeStartingOffset = reader.offset
                _ = reader.parseUInt8()
                currentOpcode = WasmOpcode.block
                if dumpOpcodeStatistics {
                    sink.incrementOpcodeCount(WasmOpcode.block)
                }
                continue
            }
            return false
        }
    }

    // MARK: - Main Expression Dispatcher

    mutating func parseExpression(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        switch currentOpcode {
        // Non-compare binary ops
        case 0x6A...0x78:
            try binaryCase(returnType: .i32, lhsType: .i32, rhsType: .i32, consumer: &consumer, sink: &sink)
        case 0x7C...0x8A:
            try binaryCase(returnType: .i64, lhsType: .i64, rhsType: .i64, consumer: &consumer, sink: &sink)
        case 0x92...0x98:
            try binaryCase(returnType: .f32, lhsType: .f32, rhsType: .f32, consumer: &consumer, sink: &sink)
        case 0xA0...0xA6:
            try binaryCase(returnType: .f64, lhsType: .f64, rhsType: .f64, consumer: &consumer, sink: &sink)

        // Compare binary ops
        case 0x46...0x4F:
            try binaryCompareCase(returnType: .i32, lhsType: .i32, rhsType: .i32, consumer: &consumer, sink: &sink)
        case 0x51...0x5A:
            try binaryCompareCase(returnType: .i32, lhsType: .i64, rhsType: .i64, consumer: &consumer, sink: &sink)
        case 0x5B...0x60:
            try binaryCompareCase(returnType: .i32, lhsType: .f32, rhsType: .f32, consumer: &consumer, sink: &sink)
        case 0x61...0x66:
            try binaryCompareCase(returnType: .i32, lhsType: .f64, rhsType: .f64, consumer: &consumer, sink: &sink)

        // Compare unary ops
        case 0x45:
            try unaryCompareCase(returnType: .i32, operandType: .i32, consumer: &consumer, sink: &sink)
        case 0x50:
            try unaryCompareCase(returnType: .i32, operandType: .i64, consumer: &consumer, sink: &sink)

        // Non-compare unary ops
        case 0x67...0x69, 0xC0, 0xC1:
            try unaryCase(returnType: .i32, operandType: .i32, consumer: &consumer, sink: &sink)
        case 0x79...0x7B, 0xC2, 0xC3, 0xC4:
            try unaryCase(returnType: .i64, operandType: .i64, consumer: &consumer, sink: &sink)
        case 0x8B...0x91:
            try unaryCase(returnType: .f32, operandType: .f32, consumer: &consumer, sink: &sink)
        case 0x99...0x9F:
            try unaryCase(returnType: .f64, operandType: .f64, consumer: &consumer, sink: &sink)
        case 0xA7:
            try unaryCase(returnType: .i32, operandType: .i64, consumer: &consumer, sink: &sink)
        case 0xA8, 0xA9, 0xBC:
            try unaryCase(returnType: .i32, operandType: .f32, consumer: &consumer, sink: &sink)
        case 0xAA, 0xAB:
            try unaryCase(returnType: .i32, operandType: .f64, consumer: &consumer, sink: &sink)
        case 0xAC, 0xAD:
            try unaryCase(returnType: .i64, operandType: .i32, consumer: &consumer, sink: &sink)
        case 0xAE, 0xAF:
            try unaryCase(returnType: .i64, operandType: .f32, consumer: &consumer, sink: &sink)
        case 0xB0, 0xB1, 0xBD:
            try unaryCase(returnType: .i64, operandType: .f64, consumer: &consumer, sink: &sink)
        case 0xB2, 0xB3, 0xBE:
            try unaryCase(returnType: .f32, operandType: .i32, consumer: &consumer, sink: &sink)
        case 0xB4, 0xB5:
            try unaryCase(returnType: .f32, operandType: .i64, consumer: &consumer, sink: &sink)
        case 0xB6:
            try unaryCase(returnType: .f32, operandType: .f64, consumer: &consumer, sink: &sink)
        case 0xB7, 0xB8:
            try unaryCase(returnType: .f64, operandType: .i32, consumer: &consumer, sink: &sink)
        case 0xB9, 0xBA, 0xBF:
            try unaryCase(returnType: .f64, operandType: .i64, consumer: &consumer, sink: &sink)
        case 0xBB:
            try unaryCase(returnType: .f64, operandType: .f32, consumer: &consumer, sink: &sink)

        // Memory loads
        case 0x28, 0x2C, 0x2D, 0x2E, 0x2F:
            try parseLoad(memoryType: .i32, consumer: &consumer, sink: &sink)
        case 0x29, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35:
            try parseLoad(memoryType: .i64, consumer: &consumer, sink: &sink)
        case 0x2A:
            try parseLoad(memoryType: .f32, consumer: &consumer, sink: &sink)
        case 0x2B:
            try parseLoad(memoryType: .f64, consumer: &consumer, sink: &sink)

        // Memory stores
        case 0x36, 0x3A, 0x3B:
            try parseStore(memoryType: .i32, consumer: &consumer, sink: &sink)
        case 0x37, 0x3C, 0x3D, 0x3E:
            try parseStore(memoryType: .i64, consumer: &consumer, sink: &sink)
        case 0x38:
            try parseStore(memoryType: .f32, consumer: &consumer, sink: &sink)
        case 0x39:
            try parseStore(memoryType: .f64, consumer: &consumer, sink: &sink)

        // Constants
        case WasmOpcode.f32Const:
            guard let constant = reader.parseUInt32() else {
                throw fail("can't parse 32-bit floating-point constant")
            }
            try consumer.onConst(
                opcode: currentOpcode,
                rawBits: UInt64(constant),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .f32))

        case WasmOpcode.i32Const:
            guard let constant = reader.parseVarInt32() else {
                throw fail("can't parse 32-bit constant")
            }
            try consumer.onConst(
                opcode: currentOpcode,
                rawBits: UInt64(UInt32(bitPattern: constant)),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .i32))

        case WasmOpcode.f64Const:
            guard let constant = reader.parseUInt64() else {
                throw fail("can't parse 64-bit floating-point constant")
            }
            try consumer.onConst(
                opcode: currentOpcode,
                rawBits: constant,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .f64))

        case WasmOpcode.i64Const:
            guard let constant = reader.parseVarInt64() else {
                throw fail("can't parse 64-bit constant")
            }
            try consumer.onConst(
                opcode: currentOpcode,
                rawBits: UInt64(bitPattern: constant),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .i64))

        // Select
        case WasmOpcode.select:
            let condition = try popExpr("select condition")
            let zero = try popExpr("select zero")
            let nonZero = try popExpr("select non-zero")
            if nonZero.type.isRefType {
                throw fail("can't use ref-types with unannotated select")
            }
            if !condition.type.isI32 {
                throw validationFail("select condition must be i32, got \(formatType(condition.type, sink: &sink))", sink: &sink)
            }
            if nonZero.type != zero.type {
                throw validationFail(
                    "select result types must match, got \(formatType(nonZero.type, sink: &sink)) and \(formatType(zero.type, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onSelect(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: zero.type))

        case WasmOpcode.annotatedSelect:
            guard let arity = reader.parseVarUInt32() else {
                throw fail("select can't parse the size of annotation vector")
            }
            if arity != 1 {
                throw fail("select invalid result arity for")
            }
            guard let targetType = parseValueType(sink: &sink) else {
                throw fail("select can't parse annotations")
            }
            let condition = try popExpr("select condition")
            let zero = try popExpr("select zero")
            let nonZero = try popExpr("select non-zero")
            if !condition.type.isI32 {
                throw validationFail("select condition must be i32, got \(formatType(condition.type, sink: &sink))", sink: &sink)
            }
            if !isSubtype(nonZero.type, targetType, sink: &sink) {
                throw validationFail(
                    "select result types must match, got \(formatType(nonZero.type, sink: &sink)) and \(formatType(targetType, sink: &sink))",
                    sink: &sink
                )
            }
            if !isSubtype(zero.type, targetType, sink: &sink) {
                throw validationFail(
                    "select result types must match, got \(formatType(zero.type, sink: &sink)) and \(formatType(targetType, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onAnnotatedSelect(
                opcode: currentOpcode,
                targetType: targetType,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: targetType))

        // Locals & Globals
        case WasmOpcode.getLocal:
            let index = try parseIndexForLocal(sink: &sink)
            let localType = locals.readAt(Int(index))
            try checkLocalInitialized(index, type: localType, sink: &sink)
            try consumer.onGetLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: localType))

        case WasmOpcode.setLocal:
            let index = try parseIndexForLocal(sink: &sink)
            let localType = locals.readAt(Int(index))
            pushLocalInitialized(index, type: localType)
            let value = try popExpr("set_local")
            if !isSubtype(value.type, localType, sink: &sink) {
                throw validationFail(
                    "set_local to type \(formatType(value.type, sink: &sink)) expected \(formatType(localType, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onSetLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)

        case WasmOpcode.teeLocal:
            let index = try parseIndexForLocal(sink: &sink)
            let localType = locals.readAt(Int(index))
            pushLocalInitialized(index, type: localType)
            if expressionStack.count == currentStackBegin {
                throw fail("can't tee_local on empty expression stack")
            }
            let value = try popExpr("tee_local")
            if !isSubtype(value.type, localType, sink: &sink) {
                throw validationFail(
                    "set_local to type \(formatType(value.type, sink: &sink)) expected \(formatType(localType, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onTeeLocal(index: index, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: localType))

        case WasmOpcode.getGlobal:
            let index = try parseIndexForGlobal(sink: &sink)
            let globalInfo = sink.globalInfo(index)
            if globalInfo.type.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            try consumer.onGetGlobal(
                index: index,
                globalInfo: globalInfo,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: globalInfo.type))

        case WasmOpcode.setGlobal:
            let index = try parseIndexForGlobal(sink: &sink)
            let globalInfo = sink.globalInfo(index)
            if globalInfo.isMutable == 0 {
                throw validationFail("set_global \(index) is immutable", sink: &sink)
            }
            let value = try popExpr("set_global value")
            if !isSubtype(value.type, globalInfo.type, sink: &sink) {
                throw validationFail(
                    "set_global \(index) with type \(formatTypeKind(globalInfo.type)) with a variable of type \(formatTypeKind(value.type))",
                    sink: &sink
                )
            }
            if globalInfo.type.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            try consumer.onSetGlobal(
                index: index,
                globalInfo: globalInfo,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        // Table get / set
        case WasmOpcode.tableGet:
            let tableIndex = try parseTableIndex(sink: &sink)
            let index = try popExpr("table.get")
            let table = sink.tableInfo(tableIndex)
            let addrKind = table.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            if index.type.kind != addrKind {
                throw validationFail(
                    "table.get index to type \(formatType(index.type, sink: &sink)) expected \(addrKind == WasmTypeKind.i64.rawValue ? "I64" : "I32")",
                    sink: &sink
                )
            }
            try consumer.onTableGet(tableIndex: tableIndex, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: table.wasmType))

        case WasmOpcode.tableSet:
            let tableIndex = try parseTableIndex(sink: &sink)
            let value = try popExpr("table.set")
            let index = try popExpr("table.set")
            let table = sink.tableInfo(tableIndex)
            let addrKind = table.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            if index.type.kind != addrKind {
                throw validationFail(
                    "table.set index to type \(formatType(index.type, sink: &sink)) expected \(addrKind == WasmTypeKind.i64.rawValue ? "I64" : "I32")",
                    sink: &sink
                )
            }
            if !isSubtype(value.type, table.wasmType, sink: &sink) {
                throw validationFail(
                    "table.set value to type \(formatType(value.type, sink: &sink)) expected \(formatType(table.wasmType, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onTableSet(tableIndex: tableIndex, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)

        // Memory size / grow
        case WasmOpcode.growMemory:
            if contextInfo.memoryCount == 0 {
                throw fail("grow_memory is only valid if a memory is defined or imported")
            }
            let memoryIndex = try parseMemoryIndex(sink: &sink)
            let is64 = memoryIs64(memoryIndex, sink: &sink)
            let delta = try popExpr(
                is64 ? "expect an i64 argument to grow_memory on the stack" : "expect an i32 argument to grow_memory on the stack"
            )
            if is64 ? !delta.type.isI64 : !delta.type.isI32 {
                throw validationFail(
                    "grow_memory with non-\(is64 ? "i64" : "i32") delta argument has type: \(formatType(delta.type, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onGrowMemory(memoryIndex: memoryIndex, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: is64 ? .i64 : .i32))

        case WasmOpcode.currentMemory:
            if contextInfo.memoryCount == 0 {
                throw fail("current_memory is only valid if a memory is defined or imported")
            }
            let memoryIndex = try parseMemoryIndex(sink: &sink)
            let is64 = memoryIs64(memoryIndex, sink: &sink)
            try consumer.onCurrentMemory(memoryIndex: memoryIndex, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: is64 ? .i64 : .i32))

        // References
        case WasmOpcode.refNull:
            guard let heapType = parseHeapType(sink: &sink) else {
                throw fail("ref.null heaptype must be funcref, externref or type_idx")
            }
            let nullType: WasmTypeInfo =
                heapType >= 0
                ? WasmTypeInfo(concreteRef: WasmTypeKind.refNull.rawValue, rttHandle: sink.rttCanonicalHandle(UInt32(heapType)))
                : WasmTypeInfo(abstractRef: WasmTypeKind.refNull.rawValue, heapKind: Int8(truncatingIfNeeded: heapType))
            try consumer.onRefNull(nullType: nullType, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: nullType))

        case WasmOpcode.refIsNull:
            let value = try popExpr("ref.is_null")
            if !value.type.isRefType {
                throw validationFail("ref.is_null to type \(formatType(value.type, sink: &sink)) expected a reference type", sink: &sink)
            }
            try consumer.onRefIsNull(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: .i32))

        case WasmOpcode.refFunc:
            let functionIndex: UInt32
            do {
                functionIndex = try parseFunctionIndex()
            } catch {
                throw fail("can't get index for ref.func")
            }
            if !sink.functionIsDeclared(functionIndex) {
                throw validationFail("ref.func index \(functionIndex) isn't declared", sink: &sink)
            }
            let typeSigIdx = sink.functionTypeSignatureIndex(functionIndex)
            let rttHandle = sink.rttCanonicalHandle(typeSigIdx)
            try consumer.onRefFunc(functionIndex: functionIndex, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: WasmTypeInfo(concreteRef: WasmTypeKind.reference.rawValue, rttHandle: rttHandle)))

        case WasmOpcode.refAsNonNull:
            let ref = try popExpr("ref.as_non_null")
            if !ref.type.isRefType {
                throw validationFail(
                    "ref.as_non_null ref to type \(formatType(ref.type, sink: &sink)) expected a reference type",
                    sink: &sink
                )
            }
            try consumer.onRefAsNonNull(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: ref.type.nonNull()))

        case WasmOpcode.brOnNull:
            let target = try parseBranchTarget()
            let ref = try popExpr("br_on_null")
            if !ref.type.isRefType {
                throw validationFail("br_on_null ref to type \(formatType(ref.type, sink: &sink)) expected a reference type", sink: &sink)
            }
            // target < controlStack.count verified by parseBranchTarget.
            let targetEntry = controlStack.readAt(controlStack.count &- 1 &- Int(target))
            try checkBranchTarget(targetEntry, isConditional: true, sink: &sink)
            try consumer.onBrOnNull(targetDepth: target, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: ref.type.nonNull()))

        case WasmOpcode.brOnNonNull:
            let target = try parseBranchTarget()
            if expressionStack.count == currentStackBegin {
                throw fail("can't pop empty stack in br_on_non_null")
            }
            let ref = expressionStack.removeLast()
            expressionStack.push(WasmTypedExpr(type: ref.type.nonNull()))
            if !ref.type.isRefType {
                throw validationFail(
                    "br_on_non_null ref to type \(formatType(ref.type, sink: &sink)) expected a reference type",
                    sink: &sink
                )
            }
            // target < controlStack.count verified by parseBranchTarget.
            let targetEntry = controlStack.readAt(controlStack.count &- 1 &- Int(target))
            try checkBranchTarget(targetEntry, isConditional: true, sink: &sink)
            try consumer.onBrOnNonNull(targetDepth: target, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            _ = try popExpr("br_on_non_null")

        case WasmOpcode.refEq:
            let ref0 = try popExpr("ref.eq")
            let ref1 = try popExpr("ref.eq")
            if !isSubtype(ref0.type, .eqref, sink: &sink) {
                throw validationFail("ref.eq ref0 to type \(formatTypeKind(ref0.type)) expected Eqref", sink: &sink)
            }
            if !isSubtype(ref1.type, .eqref, sink: &sink) {
                throw validationFail("ref.eq ref1 to type \(formatTypeKind(ref1.type)) expected Eqref", sink: &sink)
            }
            try consumer.onRefEq(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: .i32))

        // Calls & Tail Calls
        case WasmOpcode.tailCall, WasmOpcode.call:
            try parseDirectCall(isTailCall: currentOpcode == WasmOpcode.tailCall, consumer: &consumer, sink: &sink)
        case WasmOpcode.tailCallIndirect, WasmOpcode.callIndirect:
            try parseIndirectCall(isTailCall: currentOpcode == WasmOpcode.tailCallIndirect, consumer: &consumer, sink: &sink)
        case WasmOpcode.tailCallRef, WasmOpcode.callRef:
            try parseRefCall(isTailCall: currentOpcode == WasmOpcode.tailCallRef, consumer: &consumer, sink: &sink)

        // Structured Control Flow & Exceptions
        case WasmOpcode.block, WasmOpcode.loop, WasmOpcode.if, WasmOpcode.else,
            WasmOpcode.try, WasmOpcode.catch, WasmOpcode.catchAll, WasmOpcode.tryTable,
            WasmOpcode.delegate, WasmOpcode.throw, WasmOpcode.throwRef, WasmOpcode.rethrow,
            WasmOpcode.br, WasmOpcode.brIf, WasmOpcode.brTable, WasmOpcode.return,
            WasmOpcode.end, WasmOpcode.unreachable, WasmOpcode.drop, WasmOpcode.nop:
            try parseControlOrExceptionExpression(consumer: &consumer, sink: &sink)

        // Extended opcode prefixes
        case WasmOpcode.ext1:
            try parseExt1Expression(consumer: &consumer, sink: &sink)
        case WasmOpcode.extGC:
            try parseGCExpression(consumer: &consumer, sink: &sink)
        case WasmOpcode.extAtomic:
            try parseAtomicExpression(consumer: &consumer, sink: &sink)
        case WasmOpcode.extSIMD:
            if !hasB3JIT {
                throw fail("wasm-simd is not supported")
            }
            try parseSIMDExpression(consumer: &consumer, sink: &sink)

        default:
            throw fail("invalid opcode \(currentOpcode)")
        }
    }

    // MARK: - Calls

    private mutating func parseDirectCall(
        isTailCall: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if isTailCall && !useWasmTailCalls {
            throw fail("wasm tail calls are not enabled")
        }
        let functionIndex = try parseFunctionIndex()
        let sigIdx = sink.functionTypeSignatureIndex(functionIndex)
        let summary = sink.rttSummary(sigIdx)
        let argCount = summary.countA
        if Int(argCount) > currentSliceCount {
            throw fail(
                "call function index \(functionIndex) has \(argCount) arguments, but the expression stack currently holds \(currentSliceCount) values"
            )
        }
        var i: UInt32 = 0
        while i < argCount {
            // i < argCount <= currentSliceCount <= expressionStack.count.
            let stackIndex = expressionStack.count &- Int(i) &- 1
            let expectedIndex = argCount &- i &- 1
            let argType = expressionStack.readAt(stackIndex).type
            let expectedType = sink.rttArgumentType(sigIdx, expectedIndex)
            if !isSubtype(argType, expectedType, sink: &sink) {
                throw validationFail(
                    "argument type mismatch in call, got \(formatType(argType, sink: &sink)), expected \(formatType(expectedType, sink: &sink))",
                    sink: &sink
                )
            }
            i &+= 1
        }
        expressionStack.removeLast(Int(argCount))

        let retCount = summary.countB
        if isTailCall {
            if retCount != functionSignature.returnCount {
                throw fail(
                    "tail call function index \(functionIndex) with return count \(retCount), but the caller's signature has \(functionSignature.returnCount) return values"
                )
            }
            var r: UInt32 = 0
            while r < retCount {
                let calleeRet = sink.rttReturnType(sigIdx, r)
                let callerRet = functionSignature.returnType(r, sink: &sink)
                if !isSubtype(calleeRet, callerRet, sink: &sink) {
                    throw validationFail(
                        "tail call function index \(functionIndex) return type mismatch: expected \(formatType(callerRet, sink: &sink)), got \(formatType(calleeRet, sink: &sink))",
                        sink: &sink
                    )
                }
                r &+= 1
            }
            let currentProfileIndex = callProfileIndex
            callProfileIndex &+= 1
            try consumer.onCall(
                callProfileIndex: currentProfileIndex,
                functionIndex: functionIndex,
                signatureIndex: sigIdx,
                rttHandle: summary.handle,
                argumentCount: argCount,
                returnCount: retCount,
                isTailCall: true,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                sink: &sink
            )
            unreachableBlocks = 1
            return
        }

        let currentProfileIndex = callProfileIndex
        callProfileIndex &+= 1
        try consumer.onCall(
            callProfileIndex: currentProfileIndex,
            functionIndex: functionIndex,
            signatureIndex: sigIdx,
            rttHandle: summary.handle,
            argumentCount: argCount,
            returnCount: retCount,
            isTailCall: false,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset,
            sink: &sink
        )
        expressionStack.reserveCapacity(expressionStack.count &+ Int(retCount))
        var r: UInt32 = 0
        while r < retCount {
            let returnType = sink.rttReturnType(sigIdx, r)
            if returnType.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            expressionStack.push(WasmTypedExpr(type: returnType))
            r &+= 1
        }
    }

    private mutating func parseIndirectCall(
        isTailCall: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if isTailCall && !useWasmTailCalls {
            throw fail("wasm tail calls are not enabled")
        }
        if contextInfo.tableCount == 0 {
            throw fail("call_indirect is only valid when a table is defined or imported")
        }
        guard let signatureIndex = reader.parseVarUInt32() else {
            throw fail("can't get call_indirect's signature index")
        }
        guard let tableIndex = reader.parseVarUInt32() else {
            throw fail("can't get call_indirect's table index")
        }
        if tableIndex >= contextInfo.tableCount {
            throw fail("call_indirect's table index \(tableIndex) invalid, limit is \(contextInfo.tableCount)")
        }
        if signatureIndex >= contextInfo.typeCount {
            throw fail("call_indirect's signature index \(signatureIndex) exceeds known signatures \(contextInfo.typeCount)")
        }
        let table = sink.tableInfo(tableIndex)
        if table.isFuncref == 0 {
            throw fail("call_indirect is only valid when a table has type funcref")
        }
        let summary = sink.rttSummary(signatureIndex)
        if summary.kind != .Function {
            throw validationFail("invalid type index (not a function signature) for call_indirect, got \(signatureIndex)", sink: &sink)
        }

        let argCount = summary.countA
        // argCount <= maxFunctionParams, so adding 1 cannot overflow.
        let totalArgs = Int(argCount) &+ 1
        if totalArgs > currentSliceCount {
            throw fail("call_indirect expects \(totalArgs) arguments, but the expression stack currently holds \(currentSliceCount) values")
        }
        let expectedAddrType: WasmTypeInfo = table.is64Bit != 0 ? .i64 : .i32
        // totalArgs >= 1 <= currentSliceCount <= expressionStack.count.
        let topType = expressionStack.readAt(expressionStack.count &- 1).type
        if topType != expectedAddrType {
            throw validationFail(
                "call_indirect index to type \(formatType(topType, sink: &sink)) expected \(formatType(expectedAddrType, sink: &sink))",
                sink: &sink
            )
        }
        var i: UInt32 = 1
        while Int(i) < totalArgs {
            let stackIndex = expressionStack.count &- Int(i) &- 1
            let expectedIndex = UInt32(totalArgs &- Int(i) &- 1)
            let argType = expressionStack.readAt(stackIndex).type
            let expectedType = sink.rttArgumentType(signatureIndex, expectedIndex)
            if !isSubtype(argType, expectedType, sink: &sink) {
                throw validationFail(
                    "argument type mismatch in call_indirect, got \(formatType(argType, sink: &sink)), expected \(formatType(expectedType, sink: &sink))",
                    sink: &sink
                )
            }
            i &+= 1
        }
        expressionStack.removeLast(totalArgs)

        let retCount = summary.countB
        if isTailCall {
            if retCount != functionSignature.returnCount {
                throw fail(
                    "tail call indirect function with return count \(retCount)_s, but the caller's signature has \(functionSignature.returnCount) return values"
                )
            }
            var r: UInt32 = 0
            while r < retCount {
                let calleeRet = sink.rttReturnType(signatureIndex, r)
                let callerRet = functionSignature.returnType(r, sink: &sink)
                if !isSubtype(calleeRet, callerRet, sink: &sink) {
                    throw validationFail(
                        "tail call indirect return type mismatch: expected \(formatType(callerRet, sink: &sink)), got \(formatType(calleeRet, sink: &sink))",
                        sink: &sink
                    )
                }
                r &+= 1
            }
            let currentProfileIndex = callProfileIndex
            callProfileIndex &+= 1
            try consumer.onCallIndirect(
                callProfileIndex: currentProfileIndex,
                signatureIndex: signatureIndex,
                tableIndex: tableIndex,
                rttHandle: summary.handle,
                argumentCount: argCount,
                returnCount: retCount,
                isTailCall: true,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                sink: &sink
            )
            unreachableBlocks = 1
            return
        }

        let currentProfileIndex = callProfileIndex
        callProfileIndex &+= 1
        try consumer.onCallIndirect(
            callProfileIndex: currentProfileIndex,
            signatureIndex: signatureIndex,
            tableIndex: tableIndex,
            rttHandle: summary.handle,
            argumentCount: argCount,
            returnCount: retCount,
            isTailCall: false,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset,
            sink: &sink
        )
        expressionStack.reserveCapacity(expressionStack.count &+ Int(retCount))
        var r: UInt32 = 0
        while r < retCount {
            let returnType = sink.rttReturnType(signatureIndex, r)
            if returnType.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            expressionStack.push(WasmTypedExpr(type: returnType))
            r &+= 1
        }
    }

    private mutating func parseRefCall(
        isTailCall: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if isTailCall && !useWasmTailCalls {
            throw fail("wasm tail calls are not enabled")
        }
        guard let rawTypeIndex = reader.parseVarUInt32() else {
            throw fail("can't get call_ref's signature index")
        }
        if rawTypeIndex >= contextInfo.typeCount {
            throw validationFail("call_ref index \(rawTypeIndex) is out of bounds", sink: &sink)
        }
        if expressionStack.count == currentStackBegin {
            throw fail("can't call_ref on empty expression stack")
        }
        let summary = sink.rttSummary(rawTypeIndex)
        if summary.kind != .Function {
            throw validationFail("invalid type index (not a function signature) for call_ref, got \(rawTypeIndex)", sink: &sink)
        }
        let calleeType = WasmTypeInfo(concreteRef: WasmTypeKind.refNull.rawValue, rttHandle: summary.handle)
        // Checked non-empty expression stack above, so expressionStack.count >= 1.
        let topType = expressionStack.readAt(expressionStack.count &- 1).type
        if !isSubtype(topType, calleeType, sink: &sink) {
            throw validationFail(
                "invalid type for call_ref value, expected \(formatType(calleeType, sink: &sink)) got \(formatType(topType, sink: &sink))",
                sink: &sink
            )
        }

        let argCount = summary.countA
        let totalArgs = Int(argCount) &+ 1
        if totalArgs > currentSliceCount {
            throw fail("call_ref expects \(totalArgs) arguments, but the expression stack currently holds \(currentSliceCount) values")
        }
        var i: UInt32 = 1
        while Int(i) < totalArgs {
            let stackIndex = expressionStack.count &- Int(i) &- 1
            let expectedIndex = UInt32(totalArgs &- Int(i) &- 1)
            let argType = expressionStack.readAt(stackIndex).type
            let expectedType = sink.rttArgumentType(rawTypeIndex, expectedIndex)
            if !isSubtype(argType, expectedType, sink: &sink) {
                throw validationFail(
                    "argument type mismatch in call_ref, got \(formatType(argType, sink: &sink)), expected \(formatType(expectedType, sink: &sink))",
                    sink: &sink
                )
            }
            i &+= 1
        }
        expressionStack.removeLast(totalArgs)

        let retCount = summary.countB
        if isTailCall {
            if retCount != functionSignature.returnCount {
                throw fail(
                    "tail call indirect function with return count \(retCount)_s, but the caller's signature has \(functionSignature.returnCount) return values"
                )
            }
            var r: UInt32 = 0
            while r < retCount {
                let calleeRet = sink.rttReturnType(rawTypeIndex, r)
                let callerRet = functionSignature.returnType(r, sink: &sink)
                if !isSubtype(calleeRet, callerRet, sink: &sink) {
                    throw validationFail(
                        "tail call ref return type mismatch: expected \(formatType(callerRet, sink: &sink)), got \(formatType(calleeRet, sink: &sink))",
                        sink: &sink
                    )
                }
                r &+= 1
            }
            let currentProfileIndex = callProfileIndex
            callProfileIndex &+= 1
            try consumer.onCallRef(
                callProfileIndex: currentProfileIndex,
                signatureIndex: rawTypeIndex,
                rttHandle: summary.handle,
                argumentCount: argCount,
                returnCount: retCount,
                isTailCall: true,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                sink: &sink
            )
            unreachableBlocks = 1
            return
        }

        let currentProfileIndex = callProfileIndex
        callProfileIndex &+= 1
        try consumer.onCallRef(
            callProfileIndex: currentProfileIndex,
            signatureIndex: rawTypeIndex,
            rttHandle: summary.handle,
            argumentCount: argCount,
            returnCount: retCount,
            isTailCall: false,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset,
            sink: &sink
        )
        expressionStack.reserveCapacity(expressionStack.count &+ Int(retCount))
        var r: UInt32 = 0
        while r < retCount {
            let returnType = sink.rttReturnType(rawTypeIndex, r)
            if returnType.isV128 {
                try notifyUsesSIMD(consumer: &consumer)
            }
            expressionStack.push(WasmTypedExpr(type: returnType))
            r &+= 1
        }
    }

    // MARK: - Control Flow & Exceptions

    private mutating func parseControlOrExceptionExpression(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        switch currentOpcode {
        case WasmOpcode.block:
            if !(try parseNestedBlocksEagerly(consumer: &consumer, sink: &sink)) {
                return
            }
            let sig: WasmBlockSignature
            do {
                sig = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get block's signature")
            }
            try checkArgumentsAndWiden(sig, sink: &sink)
            try consumer.onBlock(
                signature: sig,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                nextByte: reader.peekUInt8()
            )
            switchToBlock(kind: .block, signature: sig, argumentCount: sig.argumentCount)

        case WasmOpcode.loop:
            let sig: WasmBlockSignature
            do {
                sig = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get loop's signature")
            }
            try checkArgumentsAndWiden(sig, sink: &sink)
            let currentLoopIndex = loopIndex
            loopIndex &+= 1
            try consumer.onLoop(
                signature: sig,
                loopIndex: currentLoopIndex,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            switchToBlock(kind: .loop, signature: sig, argumentCount: sig.argumentCount)

        case WasmOpcode.if:
            let sig: WasmBlockSignature
            do {
                sig = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get if's signature")
            }
            let condition = try popExpr("if condition")
            if !condition.type.isI32 {
                throw validationFail("if condition must be i32, got \(formatType(condition.type, sink: &sink))", sink: &sink)
            }
            try checkArgumentsAndWiden(sig, sink: &sink)
            let argCount = sig.argumentCount
            try consumer.onIf(signature: sig, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            switchToBlock(kind: .if, signature: sig, argumentCount: argCount)

        case WasmOpcode.else:
            if controlStack.count == 1 {
                throw fail("can't use else block at the top-level of a function")
            }
            let topIndex = controlStack.count - 1
            let entry = controlStack.readAt(topIndex)
            if !entry.isIf {
                throw validationFail("else block isn't associated to an if", sink: &sink)
            }
            try checkResultsAndWiden(entry.signature, sink: &sink)
            try consumer.onElse(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            controlStack.withEntry(at: topIndex) {
                $0.blockKind = .else
                $0.elseSaveCount = 0
            }
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            restoreElseSave(entry)
            resetLocalInitStackToHeight(entry.localInitStackHeight)

        case WasmOpcode.try:
            sink.markUsesLegacyExceptions()
            let sig: WasmBlockSignature
            do {
                sig = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get try's signature")
            }
            try checkArgumentsAndWiden(sig, sink: &sink)
            try consumer.onTry(
                signature: sig,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                nextByte: reader.peekUInt8()
            )
            switchToBlock(kind: .try, signature: sig, argumentCount: sig.argumentCount)

        case WasmOpcode.catch:
            if controlStack.count == 1 {
                throw fail("can't use catch block at the top-level of a function")
            }
            let exceptionIndex = try parseExceptionIndex(sink: &sink)
            let exnSigIdx = sink.exceptionTypeSignatureIndex(exceptionIndex)
            let exnArgCount = sink.rttArgumentCount(exnSigIdx)
            let topIndex = controlStack.count - 1
            let entry = controlStack.readAt(topIndex)
            if !entry.isTryOrCatch {
                throw validationFail("catch block isn't associated to a try", sink: &sink)
            }
            try checkResultsAndWiden(entry.signature, sink: &sink)
            try consumer.onCatch(
                exceptionIndex: exceptionIndex,
                exceptionArgumentCount: exnArgCount,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            controlStack.withEntry(at: topIndex) { $0.blockKind = .catch }
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            expressionStack.reserveCapacity(expressionStack.count &+ Int(exnArgCount))
            var i: UInt32 = 0
            while i < exnArgCount {
                let argType = sink.rttArgumentType(exnSigIdx, i)
                if argType.isV128 {
                    try notifyUsesSIMD(consumer: &consumer)
                }
                expressionStack.push(WasmTypedExpr(type: argType))
                i &+= 1
            }
            resetLocalInitStackToHeight(entry.localInitStackHeight)

        case WasmOpcode.catchAll:
            if controlStack.count == 1 {
                throw fail("can't use catch block at the top-level of a function")
            }
            let topIndex = controlStack.count - 1
            let entry = controlStack.readAt(topIndex)
            if !entry.isTryOrCatch {
                throw validationFail("catch block isn't associated to a try", sink: &sink)
            }
            try checkResultsAndWiden(entry.signature, sink: &sink)
            try consumer.onCatchAll(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            controlStack.withEntry(at: topIndex) { $0.blockKind = .catchAll }
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            resetLocalInitStackToHeight(entry.localInitStackHeight)

        case WasmOpcode.tryTable:
            try parseTryTable(consumer: &consumer, sink: &sink)

        case WasmOpcode.delegate:
            if controlStack.count == 1 {
                throw fail("can't use delegate at the top-level of a function")
            }
            let target = try parseDelegateTarget(unreachableBlocks: 0)
            let entry = controlStack.removeLast()
            if !entry.isTry {
                throw validationFail("delegate isn't associated to a try", sink: &sink)
            }
            let targetEntry = controlStack.readAt(controlStack.count - 1 - Int(target))
            if !targetEntry.isTry && !targetEntry.isTopLevel {
                throw validationFail("delegate target isn't a try or the top level block", sink: &sink)
            }
            try checkResultsAndWiden(entry.signature, sink: &sink)
            try consumer.onDelegate(
                targetDepth: target,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset,
                nextByte: reader.peekUInt8()
            )
            currentStackBegin = parentEntryBegin()
            resetLocalInitStackToHeight(entry.localInitStackHeight)

        case WasmOpcode.throw:
            let exceptionIndex = try parseExceptionIndex(sink: &sink)
            let exnSigIdx = sink.exceptionTypeSignatureIndex(exceptionIndex)
            let exnArgCount = sink.rttArgumentCount(exnSigIdx)
            if currentSliceCount < Int(exnArgCount) {
                throw validationFail(
                    "Too few arguments on stack for the exception being thrown. The exception expects \(exnArgCount), but only \(currentSliceCount) were present.",
                    sink: &sink
                )
            }
            var throwStackSlots: UInt32 = 0
            var i: UInt32 = 0
            while i < exnArgCount {
                let stackIndex = expressionStack.count &- Int(i) &- 1
                let expectedIndex = exnArgCount &- i &- 1
                let argType = expressionStack.readAt(stackIndex).type
                let expectedType = sink.rttArgumentType(exnSigIdx, expectedIndex)
                if !isSubtype(argType, expectedType, sink: &sink) {
                    throw validationFail(
                        "The exception being thrown expects the argument at index \(i) to be \(formatType(expectedType, sink: &sink)) but argument has type \(formatType(argType, sink: &sink))",
                        sink: &sink
                    )
                }
                // exnArgCount <= maxFunctionParams, so adding 2 cannot overflow UInt32.
                throwStackSlots &+= expectedType.isV128 ? 2 : 1
                i &+= 1
            }
            expressionStack.removeLast(Int(exnArgCount))
            try consumer.onThrow(
                exceptionIndex: exceptionIndex,
                throwStackSlots: throwStackSlots,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            unreachableBlocks = 1

        case WasmOpcode.throwRef:
            let exnref = try popExpr("exception reference")
            if !isSubtype(exnref.type, .exnref, sink: &sink) {
                throw validationFail("throw_ref expected an exception reference", sink: &sink)
            }
            try consumer.onThrowRef(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            unreachableBlocks = 1

        case WasmOpcode.rethrow:
            let target = try parseBranchTarget()
            let targetEntry = controlStack.readAt(controlStack.count - 1 - Int(target))
            if !targetEntry.isAnyCatch {
                throw validationFail("rethrow doesn't refer to a catch block", sink: &sink)
            }
            try consumer.onRethrow(targetDepth: target, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            unreachableBlocks = 1

        case WasmOpcode.br, WasmOpcode.brIf:
            let isCond = (currentOpcode == WasmOpcode.brIf)
            let target = try parseBranchTarget()
            if isCond {
                let condition = try popExpr("br / br_if condition")
                if !condition.type.isI32 {
                    throw validationFail(
                        "conditional branch with non-i32 condition \(formatType(condition.type, sink: &sink))",
                        sink: &sink
                    )
                }
            } else {
                unreachableBlocks = 1
            }
            let targetEntry = controlStack.readAt(controlStack.count - 1 - Int(target))
            try checkBranchTarget(targetEntry, isConditional: isCond, sink: &sink)
            if isCond {
                try consumer.onBrIf(targetDepth: target, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            } else {
                try consumer.onBr(targetDepth: target, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            }

        case WasmOpcode.brTable:
            try parseBrTable(consumer: &consumer, sink: &sink)

        case WasmOpcode.return:
            let topLevel = controlStack.readAt(0)
            try checkBranchTarget(topLevel, isConditional: false, sink: &sink)
            try consumer.onReturn(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            unreachableBlocks = 1

        case WasmOpcode.end:
            let entry = controlStack.removeLast()
            if entry.isIf {
                try checkResultsAndWiden(entry.signature, sink: &sink)
                expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
                restoreElseSave(entry)
            }
            try checkResultsAndWiden(entry.signature, sink: &sink)
            try consumer.onEnd(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset, nextByte: reader.peekUInt8())
            currentStackBegin = parentEntryBegin()
            if !entry.isTopLevel {
                resetLocalInitStackToHeight(entry.localInitStackHeight)
            }

        case WasmOpcode.unreachable:
            try consumer.onUnreachable(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            unreachableBlocks = 1

        case WasmOpcode.drop:
            _ = try popExpr("can't drop on empty stack")
            try consumer.onDrop(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)

        case WasmOpcode.nop:
            try consumer.onNop(opcode: currentOpcode, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)

        default:
            preconditionFailure("unreachable control opcode \(currentOpcode)")
        }
    }

    private mutating func parseTryTable(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        sink.markUsesModernExceptions()
        let sig: WasmBlockSignature
        do {
            sig = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
        } catch {
            throw fail("can't get try_table's signature")
        }
        try checkArgumentsAndWiden(sig, sink: &sink)

        guard let numberOfCatches = reader.parseVarUInt32() else {
            throw fail("can't get the number of catch statements for try_table")
        }
        if numberOfCatches == UInt32.max {
            throw fail("try_table's number of catch targets is too big \(numberOfCatches)")
        }
        if numberOfCatches > UInt32.max / 32 {
            throw fail("can't allocate try_table target")
        }

        var catches = UniqueArray<UInt32>()
        if numberOfCatches > 0 && numberOfCatches <= 1024 * 1024 {
            catches.reserveCapacity(Int(numberOfCatches) * 3)
        }
        var i: UInt32 = 0
        while i < numberOfCatches {
            guard let catchOpcode = reader.parseUInt8() else {
                throw fail("can't read opcode of try_table catch at index \(i)")
            }
            if catchOpcode > 3 {
                throw fail("invalid opcode of try_table catch at index \(i),  opcode \(catchOpcode) is invalid")
            }
            var exceptionTag = UInt32.max
            if catchOpcode < 2 {
                do {
                    exceptionTag = try parseExceptionIndex(sink: &sink)
                } catch {
                    throw fail("can't read tag of try_table catch at index \(i)")
                }
                let exnSigIdx = sink.exceptionTypeSignatureIndex(exceptionTag)
                let exnArgCount = sink.rttArgumentCount(exnSigIdx)
                var a: UInt32 = 0
                while a < exnArgCount {
                    if sink.rttArgumentType(exnSigIdx, a).isV128 {
                        try notifyUsesSIMD(consumer: &consumer)
                    }
                    a &+= 1
                }
            }
            guard let exceptionLabel = reader.parseVarUInt32() else {
                throw fail("can't read label of try_table catch at index \(i)")
            }
            if Int(exceptionLabel) >= controlStack.count {
                throw fail("try_table's catch target \(exceptionLabel) exceeds control stack size \(controlStack.count)")
            }
            let controlIdx = UInt32(controlStack.count &- 1 &- Int(exceptionLabel))
            catches.append(UInt32(catchOpcode))
            catches.append(exceptionTag)
            catches.append(controlIdx)
            i &+= 1
        }

        // Validate each catch handler's delivered types against its target block.
        var c: UInt32 = 0
        while c < numberOfCatches {
            let base = Int(c) * 3
            let catchKind = catches[base]
            let tag = catches[base + 1]
            let controlIdx = Int(catches[base + 2])
            let target = controlStack.readAt(controlIdx)

            var delivered: [WasmTypeInfo] = []
            if catchKind == 0 || catchKind == 1 {
                let exnSigIdx = sink.exceptionTypeSignatureIndex(tag)
                let exnArgCount = sink.rttArgumentCount(exnSigIdx)
                delivered.reserveCapacity(Int(exnArgCount) &+ 1)
                var a: UInt32 = 0
                while a < exnArgCount {
                    delivered.append(sink.rttArgumentType(exnSigIdx, a))
                    a &+= 1
                }
            }
            if catchKind == 1 || catchKind == 3 {
                delivered.append(WasmTypeInfo(abstractRef: WasmTypeKind.reference.rawValue, heapKind: WasmTypeKind.exnref.rawValue))
            }
            if delivered.count != Int(target.branchTargetArity) {
                throw validationFail("", sink: &sink)
            }
            var t: UInt32 = 0
            while t < target.branchTargetArity {
                let expected = target.branchTargetType(t, sink: &sink)
                if !isSubtype(delivered[Int(t)], expected, sink: &sink) {
                    throw validationFail("try_table target type mismatch", sink: &sink)
                }
                t &+= 1
            }
            c &+= 1
        }

        try consumer.onTryTable(
            signature: sig,
            catches: catches.span,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset,
            nextByte: reader.peekUInt8(),
            sink: &sink
        )
        switchToBlock(kind: .tryTable, signature: sig, argumentCount: sig.argumentCount)
    }

    private mutating func parseBrTable(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        guard let numberOfTargets = reader.parseVarUInt32() else {
            throw fail("can't get the number of targets for br_table")
        }
        if numberOfTargets == UInt32.max {
            throw fail("br_table's number of targets is too big \(numberOfTargets)")
        }
        if numberOfTargets > UInt32.max / 8 {
            throw fail("can't allocate memory for \(numberOfTargets) br_table targets")
        }
        var targets = UniqueArray<UInt32>()
        if numberOfTargets > 0 && numberOfTargets <= 1024 * 1024 {
            targets.reserveCapacity(Int(numberOfTargets))
        }
        var firstError: Swift.String?
        var i: UInt32 = 0
        while i < numberOfTargets {
            guard let target = reader.parseVarUInt32() else {
                if firstError == nil {
                    firstError = "can't get \(i)th target for br_table"
                }
                if reader.isAtEnd {
                    break
                }
                targets.append(0)
                i &+= 1
                continue
            }
            if Int(target) >= controlStack.count {
                if firstError == nil {
                    firstError = "br_table's \(i)th target \(target) exceeds control stack size \(controlStack.count)"
                }
                targets.append(0)
                i &+= 1
                continue
            }
            targets.append(target)
            i &+= 1
        }
        if let firstError {
            throw fail(firstError)
        }

        guard let defaultTargetIndex = reader.parseVarUInt32() else {
            throw fail("can't get default target for br_table")
        }
        if Int(defaultTargetIndex) >= controlStack.count {
            throw fail("br_table's default target \(defaultTargetIndex) exceeds control stack size \(controlStack.count)")
        }
        let defaultTarget = controlStack.readAt(controlStack.count - 1 - Int(defaultTargetIndex))

        let condition = try popExpr("br_table condition")
        if !condition.type.isI32 {
            throw validationFail("br_table with non-i32 condition \(formatType(condition.type, sink: &sink))", sink: &sink)
        }

        var t: UInt32 = 0
        while t < numberOfTargets {
            let targetIdx = targets[Int(t)]
            let targetEntry = controlStack.readAt(controlStack.count - 1 - Int(targetIdx))
            if defaultTarget.branchTargetArity != targetEntry.branchTargetArity {
                throw validationFail(
                    "br_table target type size mismatch. Default has size: \(defaultTarget.branchTargetArity)but target: \(t) has size: \(targetEntry.branchTargetArity)",
                    sink: &sink
                )
            }
            try checkBranchTarget(targetEntry, isConditional: false, sink: &sink)
            t &+= 1
        }
        try checkBranchTarget(defaultTarget, isConditional: false, sink: &sink)

        try consumer.onBrTable(
            defaultTargetDepth: defaultTargetIndex,
            targets: targets.span,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset,
            sink: &sink
        )
        unreachableBlocks = 1
    }

    // MARK: - 0xFC Extended Opcodes (Bulk Memory, Tables, Saturating Trunc, Wide Arithmetic)

    private mutating func parseExt1Expression(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        guard let extOp = reader.parseVarUInt32() else {
            throw fail("can't parse 0xfc extended opcode")
        }
        currentExtOp = extOp

        switch extOp {
        case WasmExt1Opcode.i32TruncSatF32S, WasmExt1Opcode.i32TruncSatF32U:
            try parseTruncSaturated(extOp, returnType: .i32, operandType: .f32, consumer: &consumer, sink: &sink)
        case WasmExt1Opcode.i32TruncSatF64S, WasmExt1Opcode.i32TruncSatF64U:
            try parseTruncSaturated(extOp, returnType: .i32, operandType: .f64, consumer: &consumer, sink: &sink)
        case WasmExt1Opcode.i64TruncSatF32S, WasmExt1Opcode.i64TruncSatF32U:
            try parseTruncSaturated(extOp, returnType: .i64, operandType: .f32, consumer: &consumer, sink: &sink)
        case WasmExt1Opcode.i64TruncSatF64S, WasmExt1Opcode.i64TruncSatF64U:
            try parseTruncSaturated(extOp, returnType: .i64, operandType: .f64, consumer: &consumer, sink: &sink)

        case WasmExt1Opcode.tableInit:
            let elemIdx = try parseElementIndex(sink: &sink)
            let tableIdx = try parseTableIndex(sink: &sink)
            let elemType = sink.elementType(elemIdx)
            let table = sink.tableInfo(tableIdx)
            if !isSubtype(elemType, table.wasmType, sink: &sink) {
                throw validationFail(
                    "table.init requires table's type \"\(formatType(table.wasmType, sink: &sink))\" and element's type \"\(formatType(elemType, sink: &sink))\" are the same",
                    sink: &sink
                )
            }
            let length = try popExpr("table.init")
            let srcOffset = try popExpr("table.init")
            let dstOffset = try popExpr("table.init")
            let addrKind = table.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            if dstOffset.type.kind != addrKind {
                throw validationFail(
                    "table.init dst_offset to type \(formatType(dstOffset.type, sink: &sink)) expected \(addrKind == WasmTypeKind.i64.rawValue ? "I64" : "I32")",
                    sink: &sink
                )
            }
            if !srcOffset.type.isI32 {
                throw validationFail("table.init src_offset to type \(formatType(srcOffset.type, sink: &sink)) expected I32", sink: &sink)
            }
            if !length.type.isI32 {
                throw validationFail("table.init length to type \(formatType(length.type, sink: &sink)) expected I32", sink: &sink)
            }
            try consumer.onTableInit(
                extOp: extOp,
                elementIndex: elemIdx,
                tableIndex: tableIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.elemDrop:
            let elemIdx = try parseElementIndex(sink: &sink)
            try consumer.onElemDrop(
                extOp: extOp,
                elementIndex: elemIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.tableSize:
            let tableIdx = try parseTableIndex(sink: &sink)
            let table = sink.tableInfo(tableIdx)
            try consumer.onTableSize(
                extOp: extOp,
                tableIndex: tableIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: table.is64Bit != 0 ? .i64 : .i32))

        case WasmExt1Opcode.tableGrow:
            let tableIdx = try parseTableIndex(sink: &sink)
            let delta = try popExpr("table.grow")
            let fill = try popExpr("table.grow")
            let table = sink.tableInfo(tableIdx)
            if !isSubtype(fill.type, table.wasmType, sink: &sink) {
                throw validationFail(
                    "table.grow expects fill value of type \(formatType(table.wasmType, sink: &sink)) got \(formatType(fill.type, sink: &sink))",
                    sink: &sink
                )
            }
            let is64 = table.is64Bit != 0
            if delta.type.kind != (is64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "table.grow expects an \(is64 ? "i64" : "i32") delta value, got \(formatType(delta.type, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onTableGrow(
                extOp: extOp,
                tableIndex: tableIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: is64 ? .i64 : .i32))

        case WasmExt1Opcode.tableFill:
            let tableIdx = try parseTableIndex(sink: &sink)
            let count = try popExpr("table.fill")
            let fill = try popExpr("table.fill")
            let offset = try popExpr("table.fill")
            let table = sink.tableInfo(tableIdx)
            let addrKind = table.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            let addrName = table.is64Bit != 0 ? "I64" : "I32"
            if !isSubtype(fill.type, table.wasmType, sink: &sink) {
                throw validationFail(
                    "table.fill expects fill value of type \(formatType(table.wasmType, sink: &sink)) got \(formatType(fill.type, sink: &sink))",
                    sink: &sink
                )
            }
            if offset.type.kind != addrKind {
                throw validationFail(
                    "table.fill expects an \(addrName) offset value, got \(formatType(offset.type, sink: &sink))",
                    sink: &sink
                )
            }
            if count.type.kind != addrKind {
                throw validationFail(
                    "table.fill expects an \(addrName) count value, got \(formatType(count.type, sink: &sink))",
                    sink: &sink
                )
            }
            try consumer.onTableFill(
                extOp: extOp,
                tableIndex: tableIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.tableCopy:
            guard let dstIdx = reader.parseVarUInt32() else {
                throw fail("can't parse destination table index")
            }
            if dstIdx >= contextInfo.tableCount {
                throw validationFail("table index \(dstIdx) is invalid, limit is \(contextInfo.tableCount)", sink: &sink)
            }
            guard let srcIdx = reader.parseVarUInt32() else {
                throw fail("can't parse source table index")
            }
            if srcIdx >= contextInfo.tableCount {
                throw validationFail("table index \(srcIdx) is invalid, limit is \(contextInfo.tableCount)", sink: &sink)
            }
            let srcTable = sink.tableInfo(srcIdx)
            let dstTable = sink.tableInfo(dstIdx)
            if !isSubtype(srcTable.wasmType, dstTable.wasmType, sink: &sink) {
                throw validationFail(
                    "type mismatch at table.copy. got \(formatType(srcTable.wasmType, sink: &sink)) and \(formatType(dstTable.wasmType, sink: &sink))",
                    sink: &sink
                )
            }
            let length = try popExpr("table.copy")
            let srcOffset = try popExpr("table.copy")
            let dstOffset = try popExpr("table.copy")
            let dstAddrKind = dstTable.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            let srcAddrKind = srcTable.is64Bit != 0 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            if dstOffset.type.kind != dstAddrKind {
                throw validationFail(
                    "table.copy dst_offset to type \(formatType(dstOffset.type, sink: &sink)) expected \(dstTable.is64Bit != 0 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            if srcOffset.type.kind != srcAddrKind {
                throw validationFail(
                    "table.copy src_offset to type \(formatType(srcOffset.type, sink: &sink)) expected \(srcTable.is64Bit != 0 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            let lengthIs64 = (dstTable.is64Bit != 0 && srcTable.is64Bit != 0)
            if length.type.kind != (lengthIs64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "table.copy length to type \(formatType(length.type, sink: &sink)) expected \(lengthIs64 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            try consumer.onTableCopy(
                extOp: extOp,
                dstTableIndex: dstIdx,
                srcTableIndex: srcIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.memoryFill:
            if contextInfo.memoryCount == 0 {
                throw validationFail("memory must be present", sink: &sink)
            }
            let memIdx = try parseMemoryIndex(sink: &sink)
            let count = try popExpr("memory.fill")
            let targetValue = try popExpr("memory.fill")
            let dstAddress = try popExpr("memory.fill")
            let is64 = memoryIs64(memIdx, sink: &sink)
            let addrKind = is64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            let addrName = is64 ? "I64" : "I32"
            if dstAddress.type.kind != addrKind {
                throw validationFail(
                    "memory.fill dstAddress to type \(formatType(dstAddress.type, sink: &sink)) expected \(addrName)",
                    sink: &sink
                )
            }
            if !targetValue.type.isI32 {
                throw validationFail(
                    "memory.fill targetValue to type \(formatType(targetValue.type, sink: &sink)) expected I32",
                    sink: &sink
                )
            }
            if count.type.kind != addrKind {
                throw validationFail("memory.fill size to type \(formatType(count.type, sink: &sink)) expected \(addrName)", sink: &sink)
            }
            try consumer.onMemoryFill(
                extOp: extOp,
                memoryIndex: memIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.memoryCopy:
            let dstMem = try parseMemoryIndex(sink: &sink)
            let srcMem = try parseMemoryIndex(sink: &sink)
            if contextInfo.memoryCount == 0 {
                throw validationFail("memory must be present", sink: &sink)
            }
            let count = try popExpr("memory.copy")
            let srcAddress = try popExpr("memory.copy")
            let dstAddress = try popExpr("memory.copy")
            let dst64 = memoryIs64(dstMem, sink: &sink)
            let src64 = memoryIs64(srcMem, sink: &sink)
            if dstAddress.type.kind != (dst64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "memory.copy dstAddress to type \(formatType(dstAddress.type, sink: &sink)) expected \(dst64 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            if srcAddress.type.kind != (src64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "memory.copy targetValue to type \(formatType(srcAddress.type, sink: &sink)) expected \(src64 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            let count64 = dst64 && src64
            if count.type.kind != (count64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "memory.copy size to type \(formatType(count.type, sink: &sink)) expected \(count64 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            try consumer.onMemoryCopy(
                extOp: extOp,
                dstMemoryIndex: dstMem,
                srcMemoryIndex: srcMem,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.memoryInit:
            let dataIdx = try parseDataSegmentIndex(sink: &sink)
            let memIdx = try parseMemoryIndex(sink: &sink)
            if contextInfo.memoryCount == 0 {
                throw validationFail("memory must be present", sink: &sink)
            }
            let length = try popExpr("memory.init")
            let srcAddress = try popExpr("memory.init")
            let dstAddress = try popExpr("memory.init")
            let is64 = memoryIs64(memIdx, sink: &sink)
            if dstAddress.type.kind != (is64 ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue) {
                throw validationFail(
                    "memory.init dst address to type \(formatType(dstAddress.type, sink: &sink)) expected \(is64 ? "I64" : "I32")",
                    sink: &sink
                )
            }
            if !srcAddress.type.isI32 {
                throw validationFail(
                    "memory.init src address to type \(formatType(srcAddress.type, sink: &sink)) expected I32",
                    sink: &sink
                )
            }
            if !length.type.isI32 {
                throw validationFail("memory.init length to type \(formatType(length.type, sink: &sink)) expected I32", sink: &sink)
            }
            try consumer.onMemoryInit(
                extOp: extOp,
                dataIndex: dataIdx,
                memoryIndex: memIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.dataDrop:
            let dataIdx = try parseDataSegmentIndex(sink: &sink)
            try consumer.onDataDrop(
                extOp: extOp,
                dataIndex: dataIdx,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case WasmExt1Opcode.i64Add128, WasmExt1Opcode.i64Sub128:
            if !useWasmWideArithmetic {
                throw fail("wasm wide arithmetic is not enabled")
            }
            let rhsHi = try popExpr("i64.add128/sub128")
            let rhsLo = try popExpr("i64.add128/sub128")
            let lhsHi = try popExpr("i64.add128/sub128")
            let lhsLo = try popExpr("i64.add128/sub128")
            if !lhsLo.type.isI64 {
                throw validationFail("i64.add128/sub128 lhs_lo to type \(formatType(lhsLo.type, sink: &sink)) expected I64", sink: &sink)
            }
            if !lhsHi.type.isI64 {
                throw validationFail("i64.add128/sub128 lhs_hi to type \(formatType(lhsHi.type, sink: &sink)) expected I64", sink: &sink)
            }
            if !rhsLo.type.isI64 {
                throw validationFail("i64.add128/sub128 rhs_lo to type \(formatType(rhsLo.type, sink: &sink)) expected I64", sink: &sink)
            }
            if !rhsHi.type.isI64 {
                throw validationFail("i64.add128/sub128 rhs_hi to type \(formatType(rhsHi.type, sink: &sink)) expected I64", sink: &sink)
            }
            try consumer.onWideArithmetic(extOp: extOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: .i64))
            expressionStack.push(WasmTypedExpr(type: .i64))

        case WasmExt1Opcode.i64MulWideS, WasmExt1Opcode.i64MulWideU:
            if !useWasmWideArithmetic {
                throw fail("wasm wide arithmetic is not enabled")
            }
            let rhs = try popExpr("i64.mul_wide")
            let lhs = try popExpr("i64.mul_wide")
            if !lhs.type.isI64 {
                throw validationFail("i64.mul_wide lhs to type \(formatType(lhs.type, sink: &sink)) expected I64", sink: &sink)
            }
            if !rhs.type.isI64 {
                throw validationFail("i64.mul_wide rhs to type \(formatType(rhs.type, sink: &sink)) expected I64", sink: &sink)
            }
            try consumer.onWideArithmetic(extOp: extOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: .i64))
            expressionStack.push(WasmTypedExpr(type: .i64))

        default:
            throw fail("invalid 0xfc extended op \(extOp)")
        }
    }
}

extension JSC.Wasm.WasmFunctionSinkFacade {
    mutating func functionSignatureArgumentType(_ index: UInt32) -> JSC.Wasm.WasmTypeInfo { rttSlotType(UInt32.max, index, false) }
    mutating func functionSignatureReturnType(_ index: UInt32) -> JSC.Wasm.WasmTypeInfo { rttSlotType(UInt32.max, index, true) }
    mutating func rttKind(_ typeSigIdx: UInt32) -> JSC.Wasm.WasmFunctionRTTKind { rttSummary(typeSigIdx).kind }
    mutating func rttCanonicalHandle(_ typeSigIdx: UInt32) -> UInt32 { rttSummary(typeSigIdx).handle }
    mutating func rttHasReturnedV128(_ typeSigIdx: UInt32) -> Bool { rttSummary(typeSigIdx).hasReturnedV128 != 0 }
    mutating func rttArgumentCount(_ typeSigIdx: UInt32) -> UInt32 { rttSummary(typeSigIdx).countA }
    mutating func rttReturnCount(_ typeSigIdx: UInt32) -> UInt32 { rttSummary(typeSigIdx).countB }
    mutating func rttFieldCount(_ typeSigIdx: UInt32) -> UInt32 { rttSummary(typeSigIdx).countA }
    mutating func rttArgumentType(_ typeSigIdx: UInt32, _ idx: UInt32) -> JSC.Wasm.WasmTypeInfo { rttSlotType(typeSigIdx, idx, false) }
    mutating func rttReturnType(_ typeSigIdx: UInt32, _ idx: UInt32) -> JSC.Wasm.WasmTypeInfo { rttSlotType(typeSigIdx, idx, true) }
    mutating func rttArrayElementInfo(_ typeSigIdx: UInt32) -> JSC.Wasm.WasmFieldInfo { rttFieldInfo(typeSigIdx, UInt32.max) }
    mutating func functionTypeSignatureIndex(_ fnIdx: UInt32) -> UInt32 { indexSpaceQuery(0, fnIdx) }
    mutating func functionIsDeclared(_ fnIdx: UInt32) -> Bool { indexSpaceQuery(1, fnIdx) != 0 }
    mutating func exceptionTypeSignatureIndex(_ exnIdx: UInt32) -> UInt32 { indexSpaceQuery(2, exnIdx) }
    mutating func markUsesLegacyExceptions() { markUsesExceptions(false) }
    mutating func markUsesModernExceptions() { markUsesExceptions(true) }
    mutating func incrementOpcodeCount(_ opcode: UInt8) { incrementOpcodeCount(0, UInt32(opcode)) }
    mutating func incrementGCOpcodeCount(_ extOpcode: UInt32) { incrementOpcodeCount(0xFB, extOpcode) }
    mutating func incrementSIMDOpcodeCount(_ extOpcode: UInt32) { incrementOpcodeCount(0xFD, extOpcode) }
    mutating func incrementAtomicOpcodeCount(_ extOpcode: UInt32) { incrementOpcodeCount(0xFE, extOpcode) }
}

#endif // _pointerBitWidth(_64)
