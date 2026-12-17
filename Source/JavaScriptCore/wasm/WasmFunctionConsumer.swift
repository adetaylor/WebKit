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

// MARK: - WasmFunctionConsumer

/// Receives validated WebAssembly function-body operations from `WasmFunctionParser`.
///
/// Conforming types are non-copyable value types specialized at compile time so the
/// in-place interpreter compiles metadata directly in a single pass while JIT tiers
/// batch events through `WasmEventSinkConsumer`.
protocol WasmFunctionConsumer: ~Copyable {
    // MARK: Setup & Lifecycle

    mutating func onNotifyUsesSIMD() throws(WasmFunctionParseError)
    mutating func onAddArguments(argumentCount: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError)
    mutating func onAddLocal(type: WasmTypeInfo, count: UInt32) throws(WasmFunctionParseError)
    mutating func onDidFinishParsingLocals(totalNonDefaultableLocals: UInt32, bytecodeOffset: Int) throws(WasmFunctionParseError)
    mutating func onAddTopLevel(signature: WasmBlockSignature) throws(WasmFunctionParseError)
    mutating func onEndTopLevel(
        endOffset: Int,
        numCallProfiles: UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError)
    mutating func onDidParseOpcode(
        opcode: UInt8,
        extOpcode: UInt32,
        startOffset: Int,
        endOffset: Int,
        isReachable: Bool,
        stackHeight: Int
    )
    mutating func flushIfNeeded(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError)
    mutating func finish(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError)
    mutating func flushBeforeError(sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> Bool

    // MARK: Scalar, Constants, and Stack Ops

    mutating func onUnaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onBinaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onFusedUnaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onFusedUnaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onFusedBinaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        branchStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onFusedBinaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        ifStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onConst(opcode: UInt8, rawBits: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onSelect(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onAnnotatedSelect(
        opcode: UInt8,
        targetType: WasmTypeInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onDrop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onNop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)

    // MARK: Locals and Globals

    mutating func onGetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onSetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTeeLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onGetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onSetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)

    // MARK: Memory, Bulk Memory, and 0xFC Ops

    mutating func onLoad(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onStore(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onGrowMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onCurrentMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onMemoryFill(extOp: UInt32, memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onMemoryCopy(
        extOp: UInt32,
        dstMemoryIndex: UInt8,
        srcMemoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onMemoryInit(
        extOp: UInt32,
        dataIndex: UInt32,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onDataDrop(extOp: UInt32, dataIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTruncSaturated(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onWideArithmetic(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)

    // MARK: Tables

    mutating func onTableGet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableSet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableInit(
        extOp: UInt32,
        elementIndex: UInt32,
        tableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onElemDrop(extOp: UInt32, elementIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableSize(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableGrow(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableFill(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTableCopy(
        extOp: UInt32,
        dstTableIndex: UInt32,
        srcTableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)

    // MARK: Reference Ops

    mutating func onRefNull(nullType: WasmTypeInfo, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onRefIsNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onRefFunc(functionIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onRefAsNonNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onBrOnNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onBrOnNonNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onRefEq(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)

    // MARK: Calls and Tail Calls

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
    ) throws(WasmFunctionParseError)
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
    ) throws(WasmFunctionParseError)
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
    ) throws(WasmFunctionParseError)

    // MARK: Structured Control Flow and Exceptions

    mutating func onBlock(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError)
    mutating func onLoop(
        signature: WasmBlockSignature,
        loopIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onIf(signature: WasmBlockSignature, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onElse(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onEnd(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError)
    mutating func onBr(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onBrIf(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onBrTable(
        defaultTargetDepth: UInt32,
        targets: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError)
    mutating func onReturn(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTry(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError)
    mutating func onCatch(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onCatchAll(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onTryTable(
        signature: WasmBlockSignature,
        catches: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError)
    mutating func onDelegate(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError)
    mutating func onThrow(
        exceptionIndex: UInt32,
        throwStackSlots: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onThrowRef(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onRethrow(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)

    // MARK: Unreachable-Mode Control Transitions

    mutating func onUnreachableNoOp(
        opcode: UInt8,
        extOpcode: UInt32,
        isExtended: Bool,
        unreachableBlocks: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onElseToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onCatchToUnreachable(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onCatchAllToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onDelegateToUnreachable(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError)
    mutating func onEndToUnreachable(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError)

    // MARK: Atomics (0xFE)

    mutating func onAtomicLoad(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicStore(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicBinaryRMW(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicCompareExchange(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicWait(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicNotify(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onAtomicFence(extOp: UInt32, flags: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)

    // MARK: SIMD (0xFD)

    mutating func onSIMDConst(extOp: UInt32, low: UInt64, high: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onSIMDShuffle(
        extOp: UInt32,
        low: UInt64,
        high: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onSIMDOp(
        extOp: UInt32,
        stackDelta: Int32,
        imm1: UInt64,
        imm3: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)

    // MARK: GC (0xFB)

    mutating func onRefI31(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onI31Get(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayNew(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayNewFixed(
        extOp: UInt32,
        typeIndex: UInt32,
        elementCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onArrayNewData(
        extOp: UInt32,
        typeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onArrayNewElem(
        extOp: UInt32,
        typeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onArrayGet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArraySet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayLen(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayFill(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onArrayCopy(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        srcTypeIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onArrayInitElem(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onArrayInitData(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onStructNew(
        extOp: UInt32,
        typeIndex: UInt32,
        fieldCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onStructNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
    mutating func onStructGet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onStructSet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
    mutating func onRefTestOrCast(
        extOp: UInt32,
        allowNull: Bool,
        heapType: Int32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError)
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
    ) throws(WasmFunctionParseError)
    mutating func onConvertExternAny(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError)
}

// MARK: - WasmEventSinkConsumer

/// Batches validated operations into `WasmParsedEvent` records for C++ JIT consumers (BBQ/OMG).
struct WasmEventSinkConsumer: WasmFunctionConsumer, ~Copyable {
    internal static let flushThreshold = 28

    private static var baseOpcodeFlags: UInt16 {
        UInt16(JSC.Wasm.WasmEventFlagCallWill.rawValue | JSC.Wasm.WasmEventFlagCallDid.rawValue)
    }

    private static var extOpcodeFlags: UInt16 {
        UInt16(
            JSC.Wasm.WasmEventFlagCallWill.rawValue
                | JSC.Wasm.WasmEventFlagCallWillExt.rawValue
                | JSC.Wasm.WasmEventFlagCallDid.rawValue
        )
    }

    var eventBuffer: InlineArray<32, JSC.Wasm.WasmParsedEvent>
    var eventCount: Int
    var auxU32: UniqueArray<UInt32>
    var contextFailed: Bool

    @inline(always)
    init() {
        let emptyEvent = JSC.Wasm.WasmParsedEvent(kind: 0, flags: 0, imm0: 0, imm1: 0, imm2: 0, imm3: 0)
        self.eventBuffer = InlineArray(repeating: emptyEvent)
        self.eventCount = 0
        self.auxU32 = UniqueArray()
        self.contextFailed = false
    }

    // MARK: Event Batching & Flushing

    @inline(always)
    private mutating func emit(_ event: JSC.Wasm.WasmParsedEvent) {
        // flushThreshold (28) + at most 2 events per opcode guarantees eventCount < batchCapacity (32).
        eventBuffer[eventCount] = event
        eventCount &+= 1
    }

    @inline(always)
    private func makeOpcodeEvent(
        kind: JSC.Wasm.WasmEventKind,
        opcode: UInt8,
        extraFlags: UInt16 = WasmEventSinkConsumer.baseOpcodeFlags,
        imm0: UInt32 = 0,
        imm1: UInt64 = 0,
        startOffset: Int,
        endOffset: Int,
        imm3: UInt64 = 0
    ) -> JSC.Wasm.WasmParsedEvent {
        let packedOffsets =
            (UInt64(UInt32(truncatingIfNeeded: startOffset)) << 32)
            | UInt64(UInt32(truncatingIfNeeded: endOffset))
        return JSC.Wasm.WasmParsedEvent(
            kind: kind.rawValue,
            flags: UInt16(opcode) | extraFlags,
            imm0: imm0,
            imm1: imm1,
            imm2: packedOffsets,
            imm3: imm3
        )
    }

    // Event flushing is implemented in WasmFunctionParser.swift alongside the C++ entry point.

    // MARK: Setup & Lifecycle

    @inline(always)
    mutating func onNotifyUsesSIMD() throws(WasmFunctionParseError) {
        emit(JSC.Wasm.WasmParsedEvent(kind: JSC.Wasm.WasmEventKind.NotifyUsesSIMD.rawValue, flags: 0, imm0: 0, imm1: 0, imm2: 0, imm3: 0))
    }

    @inline(always)
    mutating func onAddArguments(argumentCount: UInt32, sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError) {
        emit(JSC.Wasm.WasmParsedEvent(kind: JSC.Wasm.WasmEventKind.AddArguments.rawValue, flags: 0, imm0: 0, imm1: 0, imm2: 0, imm3: 0))
    }

    @inline(always)
    mutating func onAddLocal(type: WasmTypeInfo, count: UInt32) throws(WasmFunctionParseError) {
        emit(
            JSC.Wasm.WasmParsedEvent(
                kind: JSC.Wasm.WasmEventKind.AddLocal.rawValue,
                flags: 0,
                imm0: count,
                imm1: type.packU64(),
                imm2: 0,
                imm3: 0
            )
        )
    }

    @inline(always)
    mutating func onDidFinishParsingLocals(totalNonDefaultableLocals: UInt32, bytecodeOffset: Int) throws(WasmFunctionParseError) {
        emit(
            JSC.Wasm.WasmParsedEvent(
                kind: JSC.Wasm.WasmEventKind.DidFinishParsingLocals.rawValue,
                flags: 0,
                imm0: totalNonDefaultableLocals,
                imm1: 0,
                imm2: UInt64(UInt32(truncatingIfNeeded: bytecodeOffset)),
                imm3: 0
            )
        )
    }

    @inline(always)
    mutating func onAddTopLevel(signature: WasmBlockSignature) throws(WasmFunctionParseError) {
        emit(JSC.Wasm.WasmParsedEvent(kind: JSC.Wasm.WasmEventKind.AddTopLevel.rawValue, flags: 0, imm0: 0, imm1: 0, imm2: 0, imm3: 0))
    }

    @inline(always)
    mutating func onEndTopLevel(
        endOffset: Int,
        numCallProfiles: UInt32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        emit(
            JSC.Wasm.WasmParsedEvent(
                kind: JSC.Wasm.WasmEventKind.EndTopLevel.rawValue,
                flags: 0,
                imm0: 0,
                imm1: 0,
                imm2: UInt64(UInt32(truncatingIfNeeded: endOffset)),
                imm3: 0
            )
        )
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
    }

    // MARK: Scalar, Constants, and Stack Ops

    @inline(always)
    mutating func onUnaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .UnaryOp, opcode: opcode, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onBinaryOp(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .BinaryOp, opcode: opcode, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onFusedUnaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .FusedUnaryBranchCompare,
                opcode: opcode,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onFusedUnaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .FusedUnaryIfCompare,
                opcode: opcode,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onFusedBinaryBranchCompare(
        opcode: UInt8,
        targetDepth: UInt32,
        branchStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .FusedBinaryBranchCompare,
                opcode: opcode,
                imm0: targetDepth,
                imm1: UInt64(UInt32(truncatingIfNeeded: branchStartOffset)),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onFusedBinaryIfCompare(
        opcode: UInt8,
        signature: WasmBlockSignature,
        ifStartOffset: Int,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .FusedBinaryIfCompare,
                opcode: opcode,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(UInt32(truncatingIfNeeded: ifStartOffset))
            )
        )
    }

    @inline(always)
    mutating func onConst(opcode: UInt8, rawBits: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Const, opcode: opcode, imm1: rawBits, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onSelect(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Select, opcode: opcode, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onAnnotatedSelect(
        opcode: UInt8,
        targetType: WasmTypeInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AnnotatedSelect,
                opcode: opcode,
                imm1: targetType.packU64(),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onDrop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Drop, opcode: opcode, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onNop(opcode: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Nop, opcode: opcode, startOffset: startOffset, endOffset: endOffset))
    }

    // MARK: Locals and Globals

    @inline(always)
    mutating func onGetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .GetLocal, opcode: WasmOpcode.getLocal, imm0: index, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onSetLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .SetLocal, opcode: WasmOpcode.setLocal, imm0: index, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onTeeLocal(index: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .TeeLocal, opcode: WasmOpcode.teeLocal, imm0: index, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onGetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .GetGlobal, opcode: WasmOpcode.getGlobal, imm0: index, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onSetGlobal(
        index: UInt32,
        globalInfo: JSC.Wasm.WasmGlobalInfo,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .SetGlobal, opcode: WasmOpcode.setGlobal, imm0: index, startOffset: startOffset, endOffset: endOffset))
    }

    // MARK: Memory, Bulk Memory, and 0xFC Ops

    @inline(always)
    mutating func onLoad(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .Load,
                opcode: opcode,
                imm0: UInt32(memoryIndex),
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onStore(
        opcode: UInt8,
        memoryIndex: UInt8,
        offset: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .Store,
                opcode: opcode,
                imm0: UInt32(memoryIndex),
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onGrowMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .GrowMemory,
                opcode: WasmOpcode.growMemory,
                imm0: UInt32(memoryIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onCurrentMemory(memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .CurrentMemory,
                opcode: WasmOpcode.currentMemory,
                imm0: UInt32(memoryIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onMemoryFill(extOp: UInt32, memoryIndex: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .MemoryFill,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(memoryIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onMemoryCopy(
        extOp: UInt32,
        dstMemoryIndex: UInt8,
        srcMemoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .MemoryCopy,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: (UInt64(dstMemoryIndex) << 8) | UInt64(srcMemoryIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onMemoryInit(
        extOp: UInt32,
        dataIndex: UInt32,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .MemoryInit,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: (UInt64(dataIndex) << 32) | UInt64(memoryIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onDataDrop(extOp: UInt32, dataIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .DataDrop,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(dataIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTruncSaturated(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TruncSaturated,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onWideArithmetic(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .WideArithmetic,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    // MARK: Tables

    @inline(always)
    mutating func onTableGet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableGet,
                opcode: WasmOpcode.tableGet,
                imm0: tableIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableSet(tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableSet,
                opcode: WasmOpcode.tableSet,
                imm0: tableIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableInit(
        extOp: UInt32,
        elementIndex: UInt32,
        tableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableInit,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: (UInt64(elementIndex) << 32) | UInt64(tableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onElemDrop(extOp: UInt32, elementIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ElemDrop,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(elementIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableSize(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableSize,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(tableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableGrow(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableGrow,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(tableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableFill(extOp: UInt32, tableIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableFill,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(tableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onTableCopy(
        extOp: UInt32,
        dstTableIndex: UInt32,
        srcTableIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .TableCopy,
                opcode: WasmOpcode.ext1,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: (UInt64(dstTableIndex) << 32) | UInt64(srcTableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    // MARK: Reference Ops

    @inline(always)
    mutating func onRefNull(nullType: WasmTypeInfo, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .RefNull,
                opcode: WasmOpcode.refNull,
                imm1: nullType.packU64(),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onRefIsNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .RefIsNull, opcode: WasmOpcode.refIsNull, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onRefFunc(functionIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .RefFunc,
                opcode: WasmOpcode.refFunc,
                imm0: functionIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onRefAsNonNull(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .RefAsNonNull, opcode: WasmOpcode.refAsNonNull, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onBrOnNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .BrOnNull,
                opcode: WasmOpcode.brOnNull,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onBrOnNonNull(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .BrOnNonNull,
                opcode: WasmOpcode.brOnNonNull,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onRefEq(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .RefEq, opcode: WasmOpcode.refEq, startOffset: startOffset, endOffset: endOffset))
    }

    // MARK: Calls and Tail Calls

    @inline(always)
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
        emit(
            makeOpcodeEvent(
                kind: isTailCall ? .TailCall : .Call,
                opcode: isTailCall ? WasmOpcode.tailCall : WasmOpcode.call,
                imm0: functionIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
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
        emit(
            makeOpcodeEvent(
                kind: isTailCall ? .TailCallIndirect : .CallIndirect,
                opcode: isTailCall ? WasmOpcode.tailCallIndirect : WasmOpcode.callIndirect,
                imm0: signatureIndex,
                imm1: UInt64(tableIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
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
        emit(
            makeOpcodeEvent(
                kind: isTailCall ? .TailCallRef : .CallRef,
                opcode: isTailCall ? WasmOpcode.tailCallRef : WasmOpcode.callRef,
                imm0: signatureIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    // MARK: Structured Control Flow and Exceptions

    @inline(always)
    mutating func onBlock(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .Block,
                opcode: WasmOpcode.block,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onLoop(
        signature: WasmBlockSignature,
        loopIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .Loop,
                opcode: WasmOpcode.loop,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onIf(signature: WasmBlockSignature, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .If,
                opcode: WasmOpcode.if,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onElse(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Else, opcode: WasmOpcode.else, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onEnd(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .End, opcode: WasmOpcode.end, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onBr(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Br, opcode: WasmOpcode.br, imm0: targetDepth, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onBrIf(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .BrIf, opcode: WasmOpcode.brIf, imm0: targetDepth, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onBrTable(
        defaultTargetDepth: UInt32,
        targets: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let numberOfTargets = targets.count
        if UInt64(auxU32.count) + UInt64(numberOfTargets) > UInt64(UInt32.max) || auxU32.count > 65_536 {
            try flush(sink: &sink)
        }
        let auxStart = UInt32(auxU32.count)
        if numberOfTargets <= 1024 * 1024 {
            auxU32.reserveCapacity(auxU32.count + numberOfTargets)
        }
        var i = 0
        while i < numberOfTargets {
            auxU32.append(targets[i])
            i += 1
        }
        emit(
            makeOpcodeEvent(
                kind: .BrTable,
                opcode: WasmOpcode.brTable,
                imm0: defaultTargetDepth,
                imm1: UInt64(auxStart),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(numberOfTargets)
            )
        )
    }

    @inline(always)
    mutating func onReturn(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Return, opcode: WasmOpcode.return, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Unreachable, opcode: WasmOpcode.unreachable, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onTry(
        signature: WasmBlockSignature,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        let (sigHeader, sigPayload) = signature.packForEvent()
        emit(
            makeOpcodeEvent(
                kind: .Try,
                opcode: WasmOpcode.try,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onCatch(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Catch, opcode: WasmOpcode.catch, imm0: exceptionIndex, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onCatchAll(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .CatchAll, opcode: WasmOpcode.catchAll, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onTryTable(
        signature: WasmBlockSignature,
        catches: Span<UInt32>,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let slotCount = catches.count
        let numberOfCatches = UInt32(slotCount / 3)
        if UInt64(auxU32.count) + UInt64(slotCount) > UInt64(UInt32.max) || auxU32.count > 65_536 {
            try flush(sink: &sink)
        }
        let auxStart = UInt32(auxU32.count)
        auxU32.reserveCapacity(auxU32.count + slotCount)
        var i = 0
        while i < slotCount {
            auxU32.append(catches[i])
            i += 1
        }
        let (sigHeader, sigPayload) = signature.packForEvent()
        let packedAux = (UInt64(auxStart) << 32) | UInt64(numberOfCatches)
        emit(
            makeOpcodeEvent(
                kind: .TryTable,
                opcode: WasmOpcode.tryTable,
                imm0: sigHeader,
                imm1: sigPayload,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: packedAux
            )
        )
    }

    @inline(always)
    mutating func onDelegate(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .Delegate,
                opcode: WasmOpcode.delegate,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onThrow(
        exceptionIndex: UInt32,
        throwStackSlots: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .Throw, opcode: WasmOpcode.throw, imm0: exceptionIndex, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onThrowRef(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .ThrowRef, opcode: WasmOpcode.throwRef, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onRethrow(targetDepth: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .Rethrow,
                opcode: WasmOpcode.rethrow,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    // MARK: Unreachable-Mode Control Transitions

    @inline(always)
    mutating func onUnreachableNoOp(
        opcode: UInt8,
        extOpcode: UInt32,
        isExtended: Bool,
        unreachableBlocks: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .UnreachableNoOp,
                opcode: opcode,
                extraFlags: isExtended ? Self.extOpcodeFlags : Self.baseOpcodeFlags,
                imm0: isExtended ? extOpcode : 0,
                imm1: UInt64(unreachableBlocks),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onElseToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .ElseToUnreachable, opcode: WasmOpcode.else, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onCatchToUnreachable(
        exceptionIndex: UInt32,
        exceptionArgumentCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .CatchToUnreachable,
                opcode: WasmOpcode.catch,
                imm0: exceptionIndex,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onCatchAllToUnreachable(startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .CatchAllToUnreachable, opcode: WasmOpcode.catchAll, startOffset: startOffset, endOffset: endOffset))
    }

    @inline(always)
    mutating func onDelegateToUnreachable(
        targetDepth: UInt32,
        startOffset: Int,
        endOffset: Int,
        nextByte: UInt8?
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .DelegateToUnreachable,
                opcode: WasmOpcode.delegate,
                imm0: targetDepth,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onEndToUnreachable(startOffset: Int, endOffset: Int, nextByte: UInt8?) throws(WasmFunctionParseError) {
        emit(makeOpcodeEvent(kind: .EndToUnreachable, opcode: WasmOpcode.end, startOffset: startOffset, endOffset: endOffset))
    }

    // MARK: Atomics (0xFE)

    @inline(always)
    mutating func onAtomicLoad(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicLoad,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicStore(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicStore,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicBinaryRMW(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicBinaryRMW,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicCompareExchange(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicCompareExchange,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicWait(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicWait,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicNotify(
        extOp: UInt32,
        offset: UInt64,
        memoryIndex: UInt8,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicNotify,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: offset,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(memoryIndex)
            )
        )
    }

    @inline(always)
    mutating func onAtomicFence(extOp: UInt32, flags: UInt8, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .AtomicFence,
                opcode: WasmOpcode.extAtomic,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(flags)
            )
        )
    }

    // MARK: SIMD (0xFD)

    @inline(always)
    mutating func onSIMDConst(extOp: UInt32, low: UInt64, high: UInt64, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .SIMDConst,
                opcode: WasmOpcode.extSIMD,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: low,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: high
            )
        )
    }

    @inline(always)
    mutating func onSIMDShuffle(
        extOp: UInt32,
        low: UInt64,
        high: UInt64,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .SIMDShuffle,
                opcode: WasmOpcode.extSIMD,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: low,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: high
            )
        )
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
        emit(
            makeOpcodeEvent(
                kind: .SIMDOp,
                opcode: WasmOpcode.extSIMD,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: imm1,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: imm3
            )
        )
    }

    // MARK: GC (0xFB)

    @inline(always)
    mutating func onRefI31(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .RefI31,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onI31Get(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .I31Get,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayNew(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayNew,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayNewDefault,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayNewFixed(
        extOp: UInt32,
        typeIndex: UInt32,
        elementCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayNewFixed,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(elementCount)
            )
        )
    }

    @inline(always)
    mutating func onArrayNewData(
        extOp: UInt32,
        typeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayNewData,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(dataIndex)
            )
        )
    }

    @inline(always)
    mutating func onArrayNewElem(
        extOp: UInt32,
        typeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayNewElem,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(elemIndex)
            )
        )
    }

    @inline(always)
    mutating func onArrayGet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayGet,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArraySet(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArraySet,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayLen(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayLen,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayFill(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayFill,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onArrayCopy(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        srcTypeIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayCopy,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(dstTypeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(srcTypeIndex)
            )
        )
    }

    @inline(always)
    mutating func onArrayInitElem(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        elemIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayInitElem,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(dstTypeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(elemIndex)
            )
        )
    }

    @inline(always)
    mutating func onArrayInitData(
        extOp: UInt32,
        dstTypeIndex: UInt32,
        dataIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ArrayInitData,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(dstTypeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(dataIndex)
            )
        )
    }

    @inline(always)
    mutating func onStructNew(
        extOp: UInt32,
        typeIndex: UInt32,
        fieldCount: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .StructNew,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onStructNewDefault(extOp: UInt32, typeIndex: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .StructNewDefault,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(typeIndex),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
    mutating func onStructGet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .StructGet,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(structTypeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(fieldIndex)
            )
        )
    }

    @inline(always)
    mutating func onStructSet(
        extOp: UInt32,
        structTypeIndex: UInt32,
        fieldIndex: UInt32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .StructSet,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(structTypeIndex),
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: UInt64(fieldIndex)
            )
        )
    }

    @inline(always)
    mutating func onRefTestOrCast(
        extOp: UInt32,
        allowNull: Bool,
        heapType: Int32,
        startOffset: Int,
        endOffset: Int
    ) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .RefTestOrCast,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: UInt64(bitPattern: Int64(heapType)),
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }

    @inline(always)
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
        let packedFlags: UInt64 = (hasNull1 ? 1 : 0) | (hasNull2 ? 2 : 0) | (isFail ? 4 : 0)
        let packedImm1: UInt64 = (UInt64(UInt32(bitPattern: heapType1)) &<< 32) | UInt64(targetDepth)
        let packedImm3: UInt64 = (UInt64(UInt32(bitPattern: heapType2)) &<< 32) | packedFlags
        emit(
            makeOpcodeEvent(
                kind: .BrOnCast,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                imm1: packedImm1,
                startOffset: startOffset,
                endOffset: endOffset,
                imm3: packedImm3
            )
        )
    }

    @inline(always)
    mutating func onConvertExternAny(extOp: UInt32, startOffset: Int, endOffset: Int) throws(WasmFunctionParseError) {
        emit(
            makeOpcodeEvent(
                kind: .ConvertExternAny,
                opcode: WasmOpcode.extGC,
                extraFlags: Self.extOpcodeFlags,
                imm0: extOp,
                startOffset: startOffset,
                endOffset: endOffset
            )
        )
    }
}

#endif // _pointerBitWidth(_64)
